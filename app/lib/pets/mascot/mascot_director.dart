// The director (MASCOT-01 §4.4/§4.5): the single brain that owns actor
// state, integrates movement, drives the interaction coordinator and hands
// the SAME snapshot to every surface adapter. Surfaces render; they never
// decide. All randomness and all time come in through the constructor and
// tick arguments, so behavior is fully reproducible in tests.

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'mascot_actor.dart';
import 'mascot_behavior.dart';
import 'mascot_ids.dart';
import 'mascot_interaction.dart';
import 'mascot_snapshot.dart';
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
  }) : prefs = prefs,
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

  late Map<MascotActorId, MascotActor> _actors;
  MascotWorkState _work = const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 0);
  int _lastTickMs = -1;

  /// Latest accepted work sequence (mirrored into every snapshot).
  int get sequence => _work.sequence;
  MascotWorkPhase get workPhase => _work.phase;
  MascotActor actor(MascotActorId id) => _actors[id]!;

  /// Applies a new work state. Returns false when the event is stale (an
  /// older sequence must never override a newer state — 状态同步防污染).
  bool applyWork(MascotWorkState next) {
    if (next.sequence <= _work.sequence) return false;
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
            lastActionMs: _lastTickMs < 0 ? null : _lastTickMs,
          );
        }
      }
    }
    return true;
  }

  /// User paused the mascot (设置开关 / 通知动作). No more autonomous
  /// behavior at all; a running interaction is stopped in place.
  void setPaused(bool paused) {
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
      for (final id in MascotActorId.values) {
        _actors[id] = _stopInPlace(_actors[id]!);
      }
    }
  }

  /// External stop for one actor (drag released somewhere, future gestures).
  /// Places the actor, drops its target, back to idle.
  void stopActor(MascotActorId id, Offset position) {
    final a = _actors[id]!;
    _actors[id] = a.copyWith(
      position: world.clamp(position),
      targetPosition: null,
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

  /// Advances the world to [nowMs] and returns the snapshot every adapter
  /// should render. Callers drive the clock; the director never schedules.
  MascotSnapshot tick(int nowMs) {
    final dt = _lastTickMs < 0 ? 0 : (nowMs - _lastTickMs).clamp(0, 250); // ms, capped
    _lastTickMs = nowMs;

    if (!prefs.paused) {
      _integrateMovement(nowMs, dt);
      _progressInteraction(nowMs);
      _planAndApply(nowMs);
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
  );

  // -- internals ------------------------------------------------------------

  /// Linear movement towards targets; runs stay faster via [MascotActor.speed].
  void _integrateMovement(int nowMs, int dtMs) {
    if (dtMs <= 0) return;
    for (final id in MascotActorId.values) {
      final a = _actors[id]!;
      final target = a.targetPosition;
      if (target == null || a.state != MascotActorState.moving) continue;
      final step = a.speed * dtMs / 1000.0;
      final delta = target - a.position;
      final dist = delta.distance;
      if (dist <= step || dist < 0.5) {
        // 到站即站定（回 idle）；若这正是双人会面的最后一步，紧随其后的
        // _applyPerformingPose 会把双方切进互动姿态。
        _actors[id] = a.copyWith(position: target, targetPosition: null, state: MascotActorState.idle);
        coordinator.onArrived(id, _positions(), nowMs: nowMs);
        _applyPerformingPose(nowMs);
      } else {
        final moved = a.position + delta / dist * step;
        _actors[id] = a.copyWith(position: moved, facing: MascotFacing.towards(a.position, target));
      }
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
    final inSession = coordinator.active;
    for (final d in plan.decisions) {
      if (inSession) break; // session drives both actors this tick
      final a = _actors[d.actor]!;

      // Pair initiation is a proposal — the coordinator validates it.
      final wanted = d.initiatePair;
      if (wanted != null) {
        final session = coordinator.begin(
          initiator: a,
          receiver: _actors[d.actor.opposite]!,
          actionId: wanted,
          world: world,
          nowMs: nowMs,
        );
        if (session != null) {
          _assignSession(session, nowMs);
          return; // both actors now belong to the session
        }
        // Refused (too close/edge case): fall back to observing the other.
        _actors[d.actor] = a.copyWith(
          currentAction: MascotActions.idleLookAround,
          state: MascotActorState.idle,
          facing: MascotFacing.towards(a.position, _actors[d.actor.opposite]!.position),
          lastActionMs: d.markActionTime ? nowMs : null,
        );
        continue;
      }

      var next = a;
      if (d.clearTarget) next = next.copyWith(targetPosition: null);
      if (d.targetPosition != null) {
        next = next.copyWith(
          targetPosition: d.targetPosition,
          facing: MascotFacing.towards(a.position, d.targetPosition!),
        );
      }
      if (d.action != null) next = next.copyWith(currentAction: d.action);
      if (d.facing != null) next = next.copyWith(facing: d.facing);
      if (d.state != null) next = next.copyWith(state: d.state);
      if (d.markActionTime) next = next.copyWith(lastActionMs: nowMs);
      _actors[d.actor] = next;
    }
  }

  /// Both actors start walking to their meeting spots.
  void _assignSession(MascotInteractionSession s, int nowMs) {
    final initiator = _actors[s.initiator]!;
    final receiver = _actors[s.receiver]!;
    _actors[s.initiator] = initiator.copyWith(
      targetPosition: s.initiatorTarget,
      facing: MascotFacing.towards(initiator.position, s.initiatorTarget),
      currentAction: MascotActions.moveWalk,
      state: MascotActorState.moving,
      lastActionMs: nowMs,
    );
    _actors[s.receiver] = receiver.copyWith(
      targetPosition: s.receiverTarget,
      facing: MascotFacing.towards(receiver.position, s.receiverTarget),
      currentAction: MascotActions.moveWalk,
      state: MascotActorState.moving,
      lastActionMs: nowMs,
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
      facing: s.initiatorFacing,
      currentAction: s.actionId,
      state: MascotActorState.interacting,
    );
    _actors[s.receiver] = rec.copyWith(
      position: s.receiverTarget,
      targetPosition: null,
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
      a.copyWith(targetPosition: null, state: MascotActorState.idle, currentAction: _quietActionFor(a));

  String _quietActionFor(MascotActor a) =>
      a.id == MascotActorId.a ? MascotActions.idleSit : MascotActions.idleLookAround;

  Map<MascotActorId, Offset> _positions() => {for (final e in _actors.entries) e.key: e.value.position};
}
