// The director (MASCOT-01 §4.4/§4.5, M2-1 §4.3): the single brain that owns
// actor state, resolves movement in **absolute time**, drives the interaction
// coordinator and hands the SAME snapshot to every surface adapter. Surfaces
// render; they never decide. All randomness and all time come in through the
// constructor and tick arguments, so behavior is fully reproducible in tests.
//
// M2-1 change: the old `dt = (now - last).clamp(0, 250)` integration is gone.
// A move is a [MascotMovementSpec] (from/to/departMs/etaMs) and the position at
// any instant is a pure function of the clock. That is what makes sparse
// scheduling possible: one tick after a 3-second walk lands exactly on target,
// and renderers interpolate between ticks without asking for frames.

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'mascot_actor.dart';
import 'mascot_behavior.dart';
import 'mascot_ids.dart';
import 'mascot_interaction.dart';
import 'mascot_snapshot.dart';
import 'mascot_viewport.dart';
import 'mascot_world.dart';

/// Dual-companion runtime. One instance per presentation context is NOT how
/// this is used — the point is one shared director feeding N adapters
/// (in-app stage + overlay), so both surfaces show one story.
class MascotDirector {
  MascotDirector({
    required this.world,
    MascotAutonomyPrefs prefs = const MascotAutonomyPrefs(),
    math.Random? random,
    MascotInteractionCoordinator? coordinator,
    MascotPlanner planner = planMascotBehavior,
    Offset? positionA,
    Offset? positionB,
    this.runtimeEpoch = 0,
    bool allowPairWithoutViewport = false,
  }) : prefs = prefs,
       allowPairWithoutViewport = allowPairWithoutViewport,
       random = random ?? math.Random(7),
       planner = planner,
       coordinator = coordinator ?? MascotInteractionCoordinator() {
    final bounds = world.bounds;
    _actors = {
      // Initial stand spots: A left-of-center, B right-of-center, both
      // clamped walkable; B faces towards A and vice versa.
      MascotActorId.a: MascotActor(
        id: MascotActorId.a,
        personality: MascotPersonality.gentle,
        position: positionA ?? world.clamp(Offset(bounds.center.dx - MascotWorld.pairSpacing, bounds.center.dy)),
        facing: MascotFacing.right,
        currentAction: MascotActions.idleBreathe,
        state: MascotActorState.idle,
        activityPreference: MascotActivityPreference.rest,
      ),
      MascotActorId.b: MascotActor(
        id: MascotActorId.b,
        personality: MascotPersonality.lively,
        position: positionB ?? world.clamp(Offset(bounds.center.dx + MascotWorld.pairSpacing, bounds.center.dy)),
        facing: MascotFacing.left,
        currentAction: MascotActions.idleLookAround,
        state: MascotActorState.idle,
        activityPreference: MascotActivityPreference.wander,
      ),
    };
  }

  final MascotWorld world;
  MascotAutonomyPrefs prefs;
  final math.Random random;
  final MascotInteractionCoordinator coordinator;
  final MascotPlanner planner;

  /// Pure-logic escape hatch (M2-1 review P1-4). Production leaves this false:
  /// without a bound [MascotViewport] there is no real-screen proof that two
  /// draw boxes fit, so a pair proposal must be refused rather than validated
  /// against the logic-side `meetingSpots()` margin. Logic-only tests opt in
  /// explicitly — it is never the production default.
  final bool allowPairWithoutViewport;

  /// Identifies this director's lifetime (M2-1 §4.2). Supplied by the runtime;
  /// carried into every snapshot so a restarted runtime invalidates old data.
  final int runtimeEpoch;

  late Map<MascotActorId, MascotActor> _actors;
  MascotWorkState _work = const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 0);
  int _lastNowMs = -1;
  int? _nextCheckMs;

  /// Surface geometry currently bound (null = no surface yet). Only the
  /// runtime sets this; it lets the director validate pair spots against the
  /// REAL draw boxes instead of the logic-side margin (review P1-4).
  MascotViewport? _viewport;

  /// When the behaviour pass next wants a tick (null = nothing scheduled).
  int? get nextCheckMs => _nextCheckMs;

  MascotViewport? get viewport => _viewport;

  /// Binds the surface used for screen-space pair validation. Does not touch
  /// actor state; geometry application is the runtime's job.
  void setViewport(MascotViewport? next) => _viewport = next;

  /// Latest accepted work sequence (mirrored into every snapshot).
  int get sequence => _work.sequence;
  MascotWorkPhase get workPhase => _work.phase;
  MascotActor actor(MascotActorId id) => _actors[id]!;

  /// Applies a new work state. Returns false when the event is stale (an
  /// older sequence must never override a newer state — 状态同步防污染).
  bool applyWork(MascotWorkState next, {int? nowMs}) {
    if (next.sequence <= _work.sequence) return false;
    // M2-1 review P1-2: resolve the absolute-time landing point BEFORE any
    // interruption clears movement, otherwise actors freeze at the last
    // sampled position instead of where they really were when the event came.
    final resolvedAt = nowMs ?? (_lastNowMs >= 0 ? _lastNowMs : null);
    if (resolvedAt != null) resolveTo(resolvedAt);
    final wasBusy = _work.phase.busy;
    _work = next;
    // A busy phase interrupts a running interaction: 工作时不能继续拥抱.
    if ((next.phase.busy || next.phase == MascotWorkPhase.sleeping) && coordinator.active) {
      _releaseInterrupted(coordinator.interrupt());
    }
    if (wasBusy && !next.phase.busy) {
      // Falling back to idle: wake actors out of their work poses.
      for (final id in MascotActorId.values) {
        final a = _actors[id]!;
        if (a.state == MascotActorState.working || a.state == MascotActorState.reacting) {
          _actors[id] = a.copyWith(
            state: MascotActorState.idle,
            currentAction: a.id == MascotActorId.a ? MascotActions.idleSit : MascotActions.idleLookAround,
            lastActionMs: _lastNowMs < 0 ? null : _lastNowMs,
          );
        }
      }
    }
    return true;
  }

  /// User paused the mascot (设置开关 / 通知动作). No more autonomous
  /// behavior at all; a running interaction is stopped in place.
  ///
  /// [nowMs] lets the caller resolve the exact landing point before freezing
  /// (M2-1 §4.3: never freeze on a stale stepped value).
  void setPaused(bool paused, {int? nowMs}) {
    if (nowMs != null) resolveTo(nowMs);
    prefs = MascotAutonomyPrefs(
      wander: prefs.wander,
      playful: prefs.playful,
      affection: prefs.affection,
      paceScale: prefs.paceScale,
      paused: paused,
    );
    if (paused && coordinator.active) {
      _releaseInterrupted(coordinator.interrupt());
    }
    if (paused) {
      _nextCheckMs = null;
      for (final id in MascotActorId.values) {
        _actors[id] = _stopInPlace(_actors[id]!);
      }
    }
  }

  /// External stop for one actor (drag released somewhere, future gestures).
  /// Places the actor, drops its target, back to idle.
  void stopActor(MascotActorId id, Offset position) {
    final a = _actors[id]!;
    // Never invent a position: when no legal point exists keep the actor where
    // it is (review P2-1).
    final placed = world.nearestWalkable(position);
    _actors[id] = a.copyWith(
      position: placed ?? a.position,
      targetPosition: null,
      movement: null,
      state: MascotActorState.idle,
      currentAction: _quietActionFor(a),
    );
    if (coordinator.active) _releaseInterrupted(coordinator.interrupt());
  }

  /// Stamps "just acted" for one actor: a user gesture (tap, drag) resets
  /// that actor's idle cooldown so it does not twitch right after reacting.
  void stampAction(MascotActorId id, int nowMs) {
    _actors[id] = _actors[id]!.copyWith(lastActionMs: nowMs);
  }

  /// Resolves every actor's position to [nowMs] without changing behaviour.
  ///
  /// Call this **before** any state change that depends on where the actor
  /// really is (pause / drag / surface rebind), so no stale stepped value is
  /// ever used (§4.3).
  void resolveTo(int nowMs) {
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      final m = a.movement;
      if (m == null) continue;
      _actors[id] = a.copyWith(position: m.positionAt(nowMs));
    }
  }

  /// The actor's position resolved at [nowMs] (does not mutate state).
  Offset resolvedPosition(MascotActorId id, int nowMs) {
    final a = _actors[id]!;
    return a.movement?.positionAt(nowMs) ?? a.position;
  }

  /// Re-applies the (already updated) world restrictions to the actors.
  ///
  /// M2-1 §5.5 six-step rebind, the director half: resolve landing points,
  /// interrupt an in-flight interaction, clamp every actor into the new
  /// walkable area, drop targets that fell into a forbidden zone, and rebuild
  /// the remaining moves from the resolved position so nobody teleports.
  void applySurfaceChange(int nowMs, {bool interruptInteraction = true}) {
    resolveTo(nowMs);
    if (interruptInteraction && coordinator.active) _releaseInterrupted(coordinator.interrupt());
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      final p = world.nearestWalkable(a.position) ?? a.position;
      var target = a.targetPosition;
      var movement = a.movement;
      if (target != null && !world.accepts(target)) {
        target = null;
        movement = null;
      }
      if (movement != null && target != null) {
        movement = MascotMovementSpec(
          from: p,
          to: target,
          departMs: nowMs,
          etaMs: MascotMovementSpec.etaFor(from: p, to: target, departMs: nowMs, speed: a.speed),
        );
      }
      _actors[id] = a.copyWith(
        position: p,
        targetPosition: target,
        movement: movement,
        state: target == null && a.state == MascotActorState.moving ? MascotActorState.idle : a.state,
        currentAction: target == null && a.state == MascotActorState.moving ? _quietActionFor(a) : a.currentAction,
      );
    }
    // A still-running interaction must not keep targets that the (possibly new)
    // surface can no longer hold (review P1-1.4).
    final session = coordinator.session;
    final viewport = _viewport;
    if (session != null && viewport != null && !viewport.pairFits(session.initiatorTarget, session.receiverTarget)) {
      _releaseInterrupted(coordinator.interrupt());
    }
  }

  /// Advances the world to [nowMs] and returns the snapshot every adapter
  /// should render. Callers drive the clock; the director never schedules.
  MascotSnapshot tick(int nowMs) {
    _lastNowMs = nowMs;
    if (!prefs.paused) {
      _resolveArrivals(nowMs);
      _resolveMovingPositions(nowMs);
      _progressInteraction(nowMs);
      _planAndApply(nowMs);
    } else {
      _resolveMovingPositions(nowMs);
    }
    return snapshot(nowMs);
  }

  /// Builds the immutable snapshot without advancing anything.
  MascotSnapshot snapshot(int nowMs) => MascotSnapshot(
    sequence: _work.sequence,
    work: _work,
    actors: Map.of(_actors),
    interaction:
        coordinator.session?.phase == MascotInteractionPhase.approaching ||
            coordinator.session?.phase == MascotInteractionPhase.performing
        ? coordinator.session
        : null,
    capturedMs: nowMs,
    runtimeEpoch: runtimeEpoch,
  );

  // -- internals ------------------------------------------------------------

  /// Actors whose move has reached (or passed) its ETA land exactly on target,
  /// clear their move and report arrival to the coordinator.
  void _resolveArrivals(int nowMs) {
    final arrived = <MascotActorId>[];
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      final m = a.movement;
      if (m == null || nowMs < m.etaMs) continue;
      _actors[id] = a.copyWith(position: m.to, targetPosition: null, movement: null, state: MascotActorState.idle);
      arrived.add(id);
    }
    if (arrived.isEmpty) return;
    for (final id in arrived) {
      coordinator.onArrived(id, _positions(), nowMs: nowMs);
    }
    _applyPerformingPose(nowMs);
  }

  /// Actors still in flight get their position resolved for this tick, so the
  /// behaviour pass always plans from real coordinates.
  void _resolveMovingPositions(int nowMs) {
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      final m = a.movement;
      if (m == null || nowMs >= m.etaMs) continue;
      _actors[id] = a.copyWith(position: m.positionAt(nowMs));
    }
  }

  /// Ends a performing interaction whose duration ran out; actors return to
  /// independent idle exactly where they stand (互动结束不瞬移).
  void _progressInteraction(int nowMs) {
    final finished = coordinator.endIfElapsed(nowMs: nowMs);
    if (finished != null) {
      for (final id in MascotActorId.values) {
        final a = _actors[id]!;
        if (a.state == MascotActorState.interacting) {
          _actors[id] = a.copyWith(
            state: MascotActorState.idle,
            currentAction: _quietActionFor(a),
            lastActionMs: nowMs,
          );
        }
      }
    }
  }

  /// Behavior pass. Actors inside an active session are left to the session.
  void _planAndApply(int nowMs) {
    final plan = planner(
      MascotBehaviorContext(
        world: world,
        actors: Map.of(_actors),
        work: _work,
        prefs: prefs,
        nowMs: nowMs,
        random: random,
      ),
    );
    _nextCheckMs = plan.nextCheckMs;
    final inSession = coordinator.active;
    for (final d in plan.decisions) {
      if (inSession) break; // session drives both actors this tick
      final a = _actors[d.actor]!;

      // Pair initiation is a proposal — the coordinator validates it.
      final wanted = d.initiatePair;
      if (wanted != null) {
        final other = _actors[d.actor.opposite]!;
        final vp = _viewport;
        if (vp == null && !allowPairWithoutViewport) {
          // No real surface: logic spacing is NOT a screen-collision proof.
          _actors[d.actor] = _observeOther(a, other, d.markActionTime, nowMs);
          continue;
        }
        ({Offset a, Offset b})? planned;
        if (vp != null) {
          // Real screen boxes decide whether the pair physically fits (P1-4).
          planned = vp.meetingSpotsFor(a.position, other.position);
          if (planned == null) {
            _actors[d.actor] = _observeOther(a, other, d.markActionTime, nowMs);
            continue;
          }
        }
        final session = coordinator.begin(
          initiator: a,
          receiver: other,
          actionId: wanted,
          world: world,
          nowMs: nowMs,
          spots: planned,
        );
        if (session != null) {
          if (vp != null && !vp.pairFits(session.initiatorTarget, session.receiverTarget)) {
            // Defensive re-check: logic-side spots never override screen truth.
            coordinator.interrupt();
            _actors[d.actor] = _observeOther(a, other, d.markActionTime, nowMs);
            continue;
          }
          _assignSession(session, nowMs);
          return; // both actors now belong to the session
        }
        // Refused (too close/edge case): fall back to observing the other.
        _actors[d.actor] = _observeOther(a, other, d.markActionTime, nowMs);
        continue;
      }

      var next = a;
      if (d.action != null) next = next.copyWith(currentAction: d.action);
      if (d.state != null) next = next.copyWith(state: d.state);
      if (d.facing != null) next = next.copyWith(facing: d.facing);
      if (d.markActionTime) next = next.copyWith(lastActionMs: nowMs);
      if (d.clearTarget) next = next.copyWith(targetPosition: null, movement: null);
      if (d.targetPosition != null) {
        next = next.copyWith(
          targetPosition: d.targetPosition,
          facing: MascotFacing.towards(a.position, d.targetPosition!),
        );
      }
      next = _withMoveFor(next, nowMs);
      _actors[d.actor] = next;
    }
  }

  /// Ensures `movement` matches `targetPosition`/`state` after a decision.
  MascotActor _withMoveFor(MascotActor a, int nowMs) {
    final to = a.targetPosition;
    if (to == null) {
      return a.movement == null ? a : a.copyWith(movement: null);
    }
    if (a.state != MascotActorState.moving) {
      return a.movement == null ? a : a.copyWith(movement: null);
    }
    final from = a.position;
    return a.copyWith(
      movement: MascotMovementSpec(
        from: from,
        to: to,
        departMs: nowMs,
        etaMs: MascotMovementSpec.etaFor(from: from, to: to, departMs: nowMs, speed: a.speed),
      ),
    );
  }

  /// Both actors start walking to their meeting spots.
  void _assignSession(MascotInteractionSession s, int nowMs) {
    final initiator = _actors[s.initiator]!;
    final receiver = _actors[s.receiver]!;
    _actors[s.initiator] = _withMoveFor(
      initiator.copyWith(
        targetPosition: s.initiatorTarget,
        facing: MascotFacing.towards(initiator.position, s.initiatorTarget),
        currentAction: MascotActions.moveWalk,
        state: MascotActorState.moving,
        lastActionMs: nowMs,
      ),
      nowMs,
    );
    _actors[s.receiver] = _withMoveFor(
      receiver.copyWith(
        targetPosition: s.receiverTarget,
        facing: MascotFacing.towards(receiver.position, s.receiverTarget),
        currentAction: MascotActions.moveWalk,
        state: MascotActorState.moving,
        lastActionMs: nowMs,
      ),
      nowMs,
    );
  }

  /// Both arrived: switch into the pair pose with session facings.
  void _applyPerformingPose(int nowMs) {
    final s = coordinator.session;
    if (s == null || s.phase != MascotInteractionPhase.performing) return;
    final ini = _actors[s.initiator]!;
    final rec = _actors[s.receiver]!;
    _actors[s.initiator] = ini.copyWith(
      position: s.initiatorTarget,
      targetPosition: null,
      movement: null,
      facing: s.initiatorFacing,
      currentAction: s.actionId,
      state: MascotActorState.interacting,
    );
    _actors[s.receiver] = rec.copyWith(
      position: s.receiverTarget,
      targetPosition: null,
      movement: null,
      facing: s.receiverFacing,
      currentAction: s.actionId,
      state: MascotActorState.interacting,
    );
  }

  /// After an interrupt: whoever was walking/interacting stops where they
  /// are and resumes a quiet independent pose.
  void _releaseInterrupted(MascotInteractionSession? stopped) {
    if (stopped == null) return;
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      if (a.state == MascotActorState.interacting || a.state == MascotActorState.moving) {
        _actors[id] = _stopInPlace(a);
      }
    }
  }

  MascotActor _stopInPlace(MascotActor a) =>
      a.copyWith(targetPosition: null, movement: null, state: MascotActorState.idle, currentAction: _quietActionFor(a));

  String _quietActionFor(MascotActor a) =>
      a.id == MascotActorId.a ? MascotActions.idleSit : MascotActions.idleLookAround;

  /// Fallback when a pair proposal is refused: look at the other actor.
  MascotActor _observeOther(MascotActor a, MascotActor other, bool markActionTime, int nowMs) => a.copyWith(
    currentAction: MascotActions.idleLookAround,
    state: MascotActorState.idle,
    facing: MascotFacing.towards(a.position, other.position),
    lastActionMs: markActionTime ? nowMs : null,
  );

  Map<MascotActorId, Offset> _positions() => {for (final e in _actors.entries) e.key: e.value.position};
}
