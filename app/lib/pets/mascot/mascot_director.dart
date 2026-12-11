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

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'mascot_actor.dart';
import 'mascot_behavior.dart';
import 'mascot_drag_resolver.dart';
import 'mascot_ids.dart';
import 'mascot_interaction.dart';
import 'mascot_snapshot.dart';
import 'mascot_trace.dart';
import 'mascot_viewport.dart';
import 'mascot_world.dart';

/// Why a drag transaction is being terminated by a lifecycle event
/// (v24.22 §4.3). All three roll back to the start position and set **no**
/// recovery gate — unlike a normal dragEnd / dragCancel.
enum DragTerminationReason { stop, dispose, lease }

/// Domain rejections the director owns for the offer entry point
/// (v24.22 §6, v24.8 P2-2). Runtime lifecycle rejections (disposed / stopped)
/// are deliberately absent: the director does not own that state.
enum DirectorOfferRejection { viewportUnbound, dragInProgress, paused }

/// Domain rejections for the drag entry point (v24.22 §6, v24.8 P2-2).
/// "Already dragging" is its own member here and maps to a different runtime
/// result than the offer entry's `dragInProgress`.
enum DirectorDragStartRejection { viewportUnbound, alreadyDragging, paused }

/// Why preparation could not produce a committable offer
/// (v24.22 §6, v24.14 P2-2).
enum DirectorOfferPreparationRejection { proposalGenerationFailed, targetComputationFailed, preparedDataInconsistent }

/// Commit-stage rejections (v24.22 §6, v24.15 P1-2). A sealed class rather than
/// an enum because it has to carry both a domain reason (an enum, which cannot
/// be extended) and a separate "prepared data invalid" outcome.
sealed class DirectorOfferCommitRejection {
  const DirectorOfferCommitRejection();
}

/// The commit-time re-check found a domain condition violated.
final class DirectorOfferDomainRejected extends DirectorOfferCommitRejection {
  const DirectorOfferDomainRejected(this.reason);

  final DirectorOfferRejection reason;
}

/// The commit-time integrity check found the prepared object unusable
/// (participants / targets / movement specs do not line up).
final class DirectorOfferPreparedDataInvalid extends DirectorOfferCommitRejection {
  const DirectorOfferPreparedDataInvalid();
}

/// Outcome of the pure preparation stage (v24.22 §6, v24.13 P2).
sealed class DirectorOfferPreparationResult {
  const DirectorOfferPreparationResult();
}

final class DirectorOfferPrepared extends DirectorOfferPreparationResult {
  const DirectorOfferPrepared(this.prepared);

  final PreparedInteractionOffer prepared;
}

final class DirectorOfferPreparationRejected extends DirectorOfferPreparationResult {
  const DirectorOfferPreparationRejected(this.reason);

  final DirectorOfferPreparationRejection reason;
}

/// Outcome of the commit stage (v24.22 §6, v24.12 P2-1). Deliberately NOT an
/// `InteractionOfferResult`: only the runtime can produce lifecycle rejections.
sealed class DirectorOfferCommitResult {
  const DirectorOfferCommitResult();
}

final class DirectorOfferCommitted extends DirectorOfferCommitResult {
  const DirectorOfferCommitted();
}

final class DirectorOfferCommitRejected extends DirectorOfferCommitResult {
  const DirectorOfferCommitRejected(this.rejection);

  final DirectorOfferCommitRejection rejection;
}

/// Outcome of creating a drag transaction (v24.22 §4.4, v24.12 P2-2): success
/// carries the generation that was actually committed.
sealed class DirectorDragStartCommitResult {
  const DirectorDragStartCommitResult();
}

final class DirectorDragStartCommitted extends DirectorDragStartCommitResult {
  const DirectorDragStartCommitted(this.generation);

  final int generation;
}

final class DirectorDragStartCommitRejected extends DirectorDragStartCommitResult {
  const DirectorDragStartCommitRejected(this.reason);

  final DirectorDragStartRejection reason;
}

/// The single trusted source of a commit (v24.22 §2 / §6 G5): the
/// pre-constructed session plus exactly one movement spec per participant.
///
/// `movementSpecs` is never empty and never nullable per actor — a participant
/// that is already standing on its target still gets a zero-length spec
/// (`etaMs == departMs`), otherwise it would have no ETA to wake on and no
/// arrival to register and the session would stay `approaching` forever.
class PreparedInteractionOffer {
  const PreparedInteractionOffer({required this.proposal, required this.movementSpecs});

  final MascotInteractionSession proposal;
  final Map<MascotActorId, MascotMovementSpec> movementSpecs;
}

/// An autonomous proposal request (v24.22 §8, v24.19 P1-2). Carries only what
/// the preparation stage consumes — targets, facings and the receiver are
/// computed there under one `nowMs`, so they cannot drift from the proposal.
class MascotPairCandidate {
  const MascotPairCandidate(this.initiatorId, this.actionId);

  final MascotActorId initiatorId;
  final String actionId;
}

/// How a drag transaction ended (P0-2 D4).
///
/// `landed` is the ordinary release: the actor keeps the release position and
/// the stage plays `drag_land` immediately. `flinging` means the release was a
/// flick and the runtime owns a short coasting move: the stage keeps the
/// `drag_lift` pose and plays `drag_land` exactly once when the coast finishes.
/// `stale` means the generation no longer owns a transaction.
enum MascotDragEndOutcome { landed, flinging, stale }

/// Diagnostic summary of one constrained drag sample (P0-2 D6).
class MascotDragMoveReport {
  const MascotDragMoveReport({
    required this.accepted,
    required this.blocked,
    required this.slidBounds,
    required this.slidForbidden,
    required this.slidOtherActor,
    required this.pushedOther,
    required this.iterations,
    required this.requestedDx,
    required this.requestedDy,
    required this.appliedDx,
    required this.appliedDy,
  });

  /// The sample changed at least one actor's position.
  final bool accepted;

  /// Nothing could be applied: the only state that may look "stuck".
  final bool blocked;

  final bool slidBounds;
  final bool slidForbidden;
  final bool slidOtherActor;
  final bool pushedOther;
  final int iterations;

  /// Requested and applied displacement, in **logical** units (trace only;
  /// never per frame unless a recording is running).
  final double requestedDx;
  final double requestedDy;
  final double appliedDx;
  final double appliedDy;

  Map<String, Object?> toTraceData({required String phase}) => <String, Object?>{
    'phase': phase,
    'accepted': accepted,
    'blocked': blocked,
    'slidBounds': slidBounds,
    'slidForbidden': slidForbidden,
    'slidOther': slidOtherActor,
    'pushed': pushedOther,
    'iterations': iterations,
    'requestedDx': requestedDx,
    'requestedDy': requestedDy,
    'appliedDx': appliedDx,
    'appliedDy': appliedDy,
  };
}

/// P0-2 D4 fling policy, in **surface pixels** on purpose: a flick is a screen
/// gesture, so its threshold must not change when the logical frame is squeezed
/// into a different band width. The director converts the travelled distance to
/// logical units through the viewport exactly once, when it builds the move.
const double kMascotFlingMinSpeedPxPerSec = 900;
const double kMascotFlingMaxSpeedPxPerSec = 3600;
const double kMascotFlingTravelSeconds = 0.14;
const double kMascotFlingMaxDistancePx = 180;
const double kMascotFlingMinDistancePx = 6;
const int kMascotFlingMinDurationMs = 90;
const int kMascotFlingMaxDurationMs = 420;

/// One drag transaction. The director stores only the generation, never a
/// `DragToken` (v24.22 §4.1 P2): the token type belongs to the runtime's
/// library and the director must not depend on it.
class _DragSession {
  _DragSession({
    required this.generation,
    required this.actorId,
    required this.startPositionA,
    required this.startPositionB,
    required this.lastAcceptedPosition,
  });

  final int generation;
  final MascotActorId actorId;

  /// Coordinates captured right after `resolveTo`, before any clean-up — the
  /// unambiguous rollback source for cancel / stop / dispose (§4.1 step 5).
  final Offset startPositionA;
  final Offset startPositionB;

  /// Last position that passed path validation (dragEnd keeps this).
  Offset lastAcceptedPosition;
}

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

  /// Recovery gate (v24.22 §4.1): autonomous planning stays off for **that
  /// actor** until this instant. **Only [tick] clears it**; the comparison is
  /// strict (`resolvedAt < deadline`), so an expired-but-not-yet-cleared value
  /// is treated as expired.
  ///
  /// PET-CHAT-UX-1: the gate is per actor. Dragging A must not freeze B's
  /// independent planning for 800 ms; only A's own recovery is gated.
  final Map<MascotActorId, int> _plannerNotBeforeMs = {};

  /// Gate delay after a drag transaction ends normally (dragEnd / cancel).
  /// Bounded, positive, and identical for both — stop / dispose / lease set no
  /// gate at all (v24.22 §4.1 P2-3, §4.3).
  static const int plannerRecoveryDelayMs = 800;

  /// The active drag transaction, if any.
  _DragSession? _dragSession;

  /// Short-retry backoff after a refused autonomous proposal (frozen
  /// constraint 12): a refusal must stay observable and must not be retried at
  /// full speed, but it must not stall autonomy forever either.
  static const int _retryBaseMs = 400;
  static const int _retryCapMs = 4000;
  int _retryDelayMs = _retryBaseMs;

  /// Read-only view of the recovery gate for the runtime's scheduler
  /// (v24.22 §4.1 P2-2): the runtime times it but never changes it.
  int? get plannerRecoveryDeadlineMs {
    int? due;
    for (final t in _plannerNotBeforeMs.values) {
      if (due == null || t < due) due = t;
    }
    return due;
  }

  /// Whether a drag transaction currently holds the planning lock.
  bool get dragSessionActive => _dragSession != null;

  /// Generation of the active drag transaction (null when none).
  int? get activeDragGeneration => _dragSession?.generation;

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

  /// Controlled read-only query: is a pair interaction session running?
  ///
  /// v24.22 §6 — the coordinator itself stays an internal detail of the
  /// director; callers (runtime, tests) ask this instead of reaching into
  /// `coordinator.active`.
  bool get hasActiveInteraction => coordinator.active;

  /// When a performing pair action ends, or null when nothing is performing
  /// (v24.22 §6). The runtime's scheduler needs this to wake up for the end of
  /// the action, and it must not reach into the coordinator to get it.
  int? interactionDeadlineMs() {
    final s = coordinator.session;
    if (s == null || s.phase != MascotInteractionPhase.performing) return null;
    return s.startedMs + (MascotActions.pairDurationMs[s.actionId] ?? 3200);
  }

  // -- domain rules (v24.22 §6, v24.8/v24.9) --------------------------------

  /// The ONE implementation of the offer domain rules (v24.22 §6, v24.9 P2-1).
  /// The pre-check and the commit-time re-check both call this, so the two can
  /// never drift apart.
  DirectorOfferRejection? _checkOfferDomainRules() {
    if (_viewport == null && !allowPairWithoutViewport) return DirectorOfferRejection.viewportUnbound;
    if (_dragSession != null) return DirectorOfferRejection.dragInProgress;
    if (prefs.paused) return DirectorOfferRejection.paused;
    return null;
  }

  /// Read-only domain pre-check for the offer entry (v24.22 §6, v24.7 P2-1).
  /// Creates no session, mutates no actor, publishes nothing.
  DirectorOfferRejection? validateInteractionOffer() => _checkOfferDomainRules();

  /// The ONE implementation of the drag domain rules.
  ///
  /// Unlike the offer rules this ignores [allowPairWithoutViewport]: a drag
  /// needs the surface transform itself (`surfacePx → logical`), so there is no
  /// pure-logic escape hatch for it.
  DirectorDragStartRejection? _checkDragDomainRules() {
    if (_viewport == null) return DirectorDragStartRejection.viewportUnbound;
    if (_dragSession != null) return DirectorDragStartRejection.alreadyDragging;
    if (prefs.paused) return DirectorDragStartRejection.paused;
    return null;
  }

  /// Read-only domain pre-check for the drag entry (v24.22 §6, v24.7 P2-1).
  DirectorDragStartRejection? validateDragStart() => _checkDragDomainRules();

  // -- offer pipeline (v24.22 §2 / §6) --------------------------------------

  /// Pure preparation stage (v24.22 §6, v24.16 P1): computes the proposal and
  /// the movement specs from resolved positions and writes **nothing**.
  ///
  /// No `resolveTo`, no actor write, no session install — [commitInteractionOffer]
  /// is what changes state. `nowMs` is supplied by the caller so preparation and
  /// the surrounding tick share one time base.
  DirectorOfferPreparationResult prepareOffer({
    required MascotActorId initiatorId,
    required String actionId,
    required int nowMs,
  }) {
    // v24.21 P2-1: the initiator must exist first, otherwise the `id != initiatorId`
    // filter below could mistake it for the receiver.
    if (!_actors.containsKey(initiatorId)) {
      return const DirectorOfferPreparationRejected(DirectorOfferPreparationRejection.targetComputationFailed);
    }
    // v24.20 P2-1: exactly one other actor, taken from this director's own actor
    // set — never from iteration order and never from a caller-supplied id.
    final others = _actors.keys.where((id) => id != initiatorId).toList();
    if (others.length != 1) {
      return const DirectorOfferPreparationRejected(DirectorOfferPreparationRejection.targetComputationFailed);
    }
    final receiverId = others.single;

    // Pure reads: `resolvedPosition` samples the in-flight move, writes nothing.
    final resolvedA = resolvedPosition(initiatorId, nowMs);
    final resolvedB = resolvedPosition(receiverId, nowMs);

    final proposal = _proposeSession(
      initiatorId: initiatorId,
      receiverId: receiverId,
      actionId: actionId,
      initiatorPosition: resolvedA,
      receiverPosition: resolvedB,
      nowMs: nowMs,
    );
    if (proposal == null) {
      return const DirectorOfferPreparationRejected(DirectorOfferPreparationRejection.proposalGenerationFailed);
    }

    final prepared = PreparedInteractionOffer(
      proposal: proposal,
      movementSpecs: _prepareMoveSpecs(nowMs, proposal, resolvedA, resolvedB),
    );
    // Preparation-stage self-check (v24.22 §6, v24.14 P2-2): what we are about
    // to hand to commit must already agree with its own proposal.
    if (!_preparedMatchesProposal(prepared)) {
      return const DirectorOfferPreparationRejected(DirectorOfferPreparationRejection.preparedDataInconsistent);
    }
    return DirectorOfferPrepared(prepared);
  }

  /// Builds the not-yet-installed session (v24.22 §2: "纯计算，不写 Coordinator").
  MascotInteractionSession? _proposeSession({
    required MascotActorId initiatorId,
    required MascotActorId receiverId,
    required String actionId,
    required Offset initiatorPosition,
    required Offset receiverPosition,
    required int nowMs,
  }) {
    if (!MascotActions.isPair(actionId)) return null;
    if (coordinator.active) return null;
    final initiator = _actors[initiatorId]!;
    final receiver = _actors[receiverId]!;
    if (!MascotInteractionCoordinator.interruptible(initiator)) return null;
    if (!MascotInteractionCoordinator.interruptible(receiver)) return null;

    final vp = _viewport;
    final Offset left;
    final Offset right;
    if (vp != null) {
      final planned = vp.meetingSpotsFor(initiatorPosition, receiverPosition);
      if (planned == null) return null;
      left = planned.a;
      right = planned.b;
    } else {
      if (!allowPairWithoutViewport) return null;
      final proposed = world.meetingSpots(initiatorPosition, receiverPosition);
      if (proposed == null) return null;
      left = proposed.a;
      right = proposed.b;
    }

    // Shared pure assignment — the very same function [MascotInteractionCoordinator.begin]
    // uses, so a prepared proposal and a begun session can never disagree.
    final assigned = MascotInteractionCoordinator.assignTargets(
      initiatorPosition: initiatorPosition,
      receiverPosition: receiverPosition,
      spotA: left,
      spotB: right,
    );
    final session = MascotInteractionSession(
      initiator: initiatorId,
      receiver: receiverId,
      actionId: actionId,
      initiatorTarget: assigned.initiatorTarget,
      receiverTarget: assigned.receiverTarget,
      initiatorFacing: MascotFacing.towards(assigned.initiatorTarget, assigned.receiverTarget),
      receiverFacing: MascotFacing.towards(assigned.receiverTarget, assigned.initiatorTarget),
      startedMs: nowMs,
      phase: MascotInteractionPhase.approaching,
    );
    // Screen truth decides; the logic-side margin never overrides it (P1-4).
    if (vp != null && !vp.pairFits(session.initiatorTarget, session.receiverTarget)) return null;
    return session;
  }

  /// One movement spec per participant, never nullable (v24.22 §2): an actor
  /// already standing on its target still gets a zero-length spec
  /// (`etaMs == departMs`), so it has an ETA to wake on and an arrival to
  /// register — otherwise the session would stay `approaching` forever.
  Map<MascotActorId, MascotMovementSpec> _prepareMoveSpecs(
    int nowMs,
    MascotInteractionSession proposal,
    Offset resolvedA,
    Offset resolvedB,
  ) {
    final initiator = _actors[proposal.initiator]!;
    final receiver = _actors[proposal.receiver]!;
    return <MascotActorId, MascotMovementSpec>{
      proposal.initiator: MascotMovementSpec(
        from: resolvedA,
        to: proposal.initiatorTarget,
        departMs: nowMs,
        etaMs: MascotMovementSpec.etaFor(
          from: resolvedA,
          to: proposal.initiatorTarget,
          departMs: nowMs,
          speed: initiator.speed,
        ),
      ),
      proposal.receiver: MascotMovementSpec(
        from: resolvedB,
        to: proposal.receiverTarget,
        departMs: nowMs,
        etaMs: MascotMovementSpec.etaFor(
          from: resolvedB,
          to: proposal.receiverTarget,
          departMs: nowMs,
          speed: receiver.speed,
        ),
      ),
    };
  }

  /// Data integrity of a prepared offer (v24.22 §2 / §6 G5): the spec set must
  /// be exactly the two participants, and each spec must point at that
  /// participant's own proposal target — no missing actor, no extra actor, no
  /// swapped targets.
  bool _preparedMatchesProposal(PreparedInteractionOffer prepared) {
    final p = prepared.proposal;
    if (p.initiator == p.receiver) return false;
    final specs = prepared.movementSpecs;
    if (specs.length != 2) return false;
    final initiatorSpec = specs[p.initiator];
    final receiverSpec = specs[p.receiver];
    if (initiatorSpec == null || receiverSpec == null) return false;
    if (initiatorSpec.to != p.initiatorTarget) return false;
    if (receiverSpec.to != p.receiverTarget) return false;
    return true;
  }

  /// The single production entry for committing an interaction offer
  /// (v24.22 §6, v24.13 P1): re-checks the domain rules, verifies the prepared
  /// data, then calls [_commitProposal] exactly once.
  ///
  /// A rejection returns before [_commitProposal], so a refused offer leaves
  /// actor / session / movement / scheduling state untouched.
  DirectorOfferCommitResult commitInteractionOffer({required PreparedInteractionOffer prepared}) {
    final domain = _checkOfferDomainRules();
    if (domain != null) return DirectorOfferCommitRejected(DirectorOfferDomainRejected(domain));
    if (!_preparedMatchesProposal(prepared)) {
      return const DirectorOfferCommitRejected(DirectorOfferPreparedDataInvalid());
    }
    _commitProposal(prepared);
    return const DirectorOfferCommitted();
  }

  /// Library-private bottom-layer commit (v24.22 §2, v24.18 P1-1): installs the
  /// prepared session and writes the actors. Positionally parameterised on
  /// purpose — the public entry takes named parameters, this one does not.
  ///
  /// Does NOT re-run the domain rules (already covered by
  /// [commitInteractionOffer]) and does NOT re-assign targets: the prepared
  /// session's targets are the single source of truth.
  void _commitProposal(PreparedInteractionOffer prepared) {
    final proposal = prepared.proposal;
    // Defensive: never write actors for a session that could not be installed,
    // so a failure can never leave a half-applied offer behind.
    if (coordinator.commitPreparedSession(proposal) == null) return;
    for (final id in <MascotActorId>[proposal.initiator, proposal.receiver]) {
      final spec = prepared.movementSpecs[id]!;
      _actors[id] = _actors[id]!.copyWith(
        position: spec.from,
        targetPosition: spec.to,
        movement: spec,
        facing: MascotFacing.towards(spec.from, spec.to),
        currentAction: MascotActions.moveWalk,
        state: MascotActorState.moving,
        lastActionMs: proposal.startedMs,
      );
    }
  }

  /// Test-only entry (v24.22 §6, v24.17 P2 / v24.19 P2-2): a thin wrapper that
  /// delegates **completely** to the real entry, so what tests exercise is the
  /// production path — including its single domain re-check.
  ///
  /// `@visibleForTesting` is a static-analysis convention, not a runtime access
  /// control; production code must have no call site here.
  @visibleForTesting
  DirectorOfferCommitResult commitProposalForTest(PreparedInteractionOffer prepared) {
    return commitInteractionOffer(prepared: prepared);
  }

  // -- drag transaction (v24.22 §4.1 / §4.3 / §4.5) -----------------------

  /// Places both actors before the first tick (the chat stage knows the real
  /// floor, the director's default is the logical centre).
  ///
  /// Only legal before the first tick and while no drag/interaction is active:
  /// afterwards it is a no-op, so a page re-entering an already-running runtime
  /// can never teleport the pets. Positions are clamped to legal ground.
  void seedInitialPositions({required Offset a, required Offset b}) {
    if (_lastNowMs >= 0 || _dragSession != null || coordinator.active) return;
    final pa = world.nearestWalkable(a) ?? _actors[MascotActorId.a]!.position;
    final pb = world.nearestWalkable(b) ?? _actors[MascotActorId.b]!.position;
    _actors[MascotActorId.a] = _actors[MascotActorId.a]!.copyWith(
      position: pa,
      targetPosition: null,
      movement: null,
      state: MascotActorState.idle,
      facing: MascotFacing.towards(pa, pb),
    );
    _actors[MascotActorId.b] = _actors[MascotActorId.b]!.copyWith(
      position: pb,
      targetPosition: null,
      movement: null,
      state: MascotActorState.idle,
      facing: MascotFacing.towards(pb, pa),
    );
  }

  /// The single entry that creates a drag transaction (v24.22 §4.1, v24.10
  /// P2-2): re-checks the domain rules, then performs the six steps atomically.
  ///
  /// A rejection returns before any state change, so a refused second commit
  /// leaves the **existing** transaction, its token and its position intact
  /// (v24.12 P2-2).
  DirectorDragStartCommitResult commitDragStart({
    required int generation,
    required MascotActorId actorId,
    required int nowMs,
  }) {
    final domain = _checkDragDomainRules();
    if (domain != null) return DirectorDragStartCommitRejected(domain);

    // 1. Both actors resolved to the same instant.
    resolveTo(nowMs);
    // 2. Interrupt a running interaction.
    if (coordinator.active) _releaseInterrupted(coordinator.interrupt());
    // 3+4. ONLY the dragged actor drops its target/movement and settles into a
    // static pose. PET-CHAT-UX-1: resetting the other actor too froze B's
    // action/state/movement whenever A was grabbed. B keeps its independent
    // pose and any in-flight move (tick still resolves it while the drag lock
    // holds the planner).
    _actors[actorId] = _applyStaticWorkPose(_actors[actorId]!);
    // 5. Start coordinates captured right after resolveTo; the clean-up above
    // must never modify this snapshot, it is the rollback source.
    // 6. Establish the transaction (planning lock now held).
    _dragSession = _DragSession(
      generation: generation,
      actorId: actorId,
      startPositionA: _actors[MascotActorId.a]!.position,
      startPositionB: _actors[MascotActorId.b]!.position,
      lastAcceptedPosition: _actors[actorId]!.position,
    );
    _nextCheckMs = null;
    return DirectorDragStartCommitted(generation);
  }

  /// Terminates the active drag transaction for a lifecycle event
  /// (v24.22 §6, v24.5 P1-1): rolls both actors back to the captured start
  /// positions, clears targets/movement, restores the static work pose and
  /// drops the transaction (which also invalidates the active generation, so
  /// late callbacks can no longer pass validation).
  ///
  /// Runs no planner, sets **no** recovery gate and publishes nothing — stop /
  /// dispose / lease switch all reuse this one operation.
  void terminateDragForLifecycle({required DragTerminationReason reason}) {
    final s = _dragSession;
    if (s == null) return;
    _actors[MascotActorId.a] = _actors[MascotActorId.a]!.copyWith(position: s.startPositionA);
    _actors[MascotActorId.b] = _actors[MascotActorId.b]!.copyWith(position: s.startPositionB);
    for (final id in MascotActorId.values) {
      _actors[id] = _applyStaticWorkPose(_actors[id]!);
    }
    _dragSession = null;
  }

  /// Applies one constrained drag sample (P0-2 D1/D3).
  ///
  /// Returns whether the sample changed anything. A sample that pushes into a
  /// wall but keeps its tangential component returns true with the actor one
  /// axis further along; `false` now means **no legal movement exists at all**
  /// in either axis, which is the only case allowed to look frozen.
  ///
  /// [nowMs] is the instant the sample is resolved at; the director needs it to
  /// re-anchor a pushed actor's move (D3). Tests may omit it and inherit the
  /// last tick.
  bool dragUpdate({required int generation, required Offset logical, int? nowMs}) {
    final s = _dragSession;
    if (s == null || s.generation != generation) {
      MascotTrace.instance.instant(
        'drag.update.rejected',
        generation: generation,
        data: () => {'reason': s == null ? 'noSession' : 'generationMismatch'},
      );
      return false;
    }
    final span = MascotTrace.instance.begin(
      'drag.validate',
      actor: s.actorId.wire,
      generation: generation,
      data: () => {'phase': 'update'},
    );
    final report = _resolveDragMove(s, logical, nowMs: nowMs ?? _resolvedNow(), phase: 'update');
    span.end(data: () => report.toTraceData(phase: 'update'));
    return report.accepted;
  }

  /// Ends the transaction, keeping the last accepted position, and sets the
  /// recovery gate (v24.22 §4.3).
  ///
  /// P0-2 D4: when [flingVelocityPxPerSec] reaches the flick threshold the
  /// release becomes a **coasting move** instead of an instant landing, and the
  /// return value tells the caller so (`MascotDragEndOutcome.flinging`). The
  /// coast is a normal absolute-time [MascotMovementSpec], resolved here through
  /// the same collision kernel, so it cannot cross a wall, a control or the
  /// other actor and it needs no extra timer.
  MascotDragEndOutcome dragEnd({
    required int generation,
    required Offset logical,
    required int nowMs,
    Offset flingVelocityPxPerSec = Offset.zero,
  }) {
    final s = _dragSession;
    if (s == null || s.generation != generation) {
      MascotTrace.instance.instant(
        'drag.end.rejected',
        generation: generation,
        data: () => {'reason': s == null ? 'noSession' : 'generationMismatch'},
      );
      return MascotDragEndOutcome.stale;
    }
    final span = MascotTrace.instance.begin(
      'drag.validate',
      actor: s.actorId.wire,
      generation: generation,
      data: () => {'phase': 'end'},
    );
    final report = _resolveDragMove(s, logical, nowMs: nowMs, phase: 'end');
    span.end(data: () => report.toTraceData(phase: 'end'));
    _dragSession = null;
    _plannerNotBeforeMs[s.actorId] = nowMs + plannerRecoveryDelayMs;
    if (_tryStartFling(s.actorId, flingVelocityPxPerSec, nowMs)) {
      MascotTrace.instance.instant(
        'drag.fling.start',
        actor: s.actorId.wire,
        generation: generation,
        data: () => _flingTrace ?? const {},
      );
      return MascotDragEndOutcome.flinging;
    }
    return MascotDragEndOutcome.landed;
  }

  /// Cancels the transaction: the dragged actor goes back to its start
  /// position. Only the coordinate is restored — the session and movement specs
  /// interrupted at dragStart are **not** revived (v24.22 §4.3).
  bool dragCancel({required int generation, required int nowMs}) {
    final s = _dragSession;
    if (s == null || s.generation != generation) return false;
    final start = s.actorId == MascotActorId.a ? s.startPositionA : s.startPositionB;
    _actors[s.actorId] = _actors[s.actorId]!.copyWith(position: start);
    _dragSession = null;
    _plannerNotBeforeMs[s.actorId] = nowMs + plannerRecoveryDelayMs;
    return true;
  }

  /// The drag kernel (P0-2 D1/D3): one swept resolution per sample, in surface
  /// pixels, with the world's `accepts()` as the final authority.
  ///
  /// `lastAcceptedPosition` is updated only with a position that really passed,
  /// so a refused sample can never poison the next one.
  MascotDragMoveReport _resolveDragMove(
    _DragSession s,
    Offset requestedLogical, {
    required int nowMs,
    required String phase,
  }) {
    final vp = _viewport;
    final actor = _actors[s.actorId]!;
    final other = _actors[s.actorId.opposite]!;
    final requestedDelta = requestedLogical - actor.position;
    if (vp == null) {
      // No surface: nothing can be validated, so nothing may move.
      return MascotDragMoveReport(
        accepted: false,
        blocked: true,
        slidBounds: false,
        slidForbidden: false,
        slidOtherActor: false,
        pushedOther: false,
        iterations: 0,
        requestedDx: requestedDelta.dx,
        requestedDy: requestedDelta.dy,
        appliedDx: 0,
        appliedDy: 0,
      );
    }

    final fromFoot = vp.toSurface(actor.position);
    final targetFoot = vp.toSurface(requestedLogical);
    final resolver = MascotDragResolver(
      bounds: vp.legalFootBounds,
      drawWidthPx: vp.drawWidthPx,
      drawHeightPx: vp.drawHeightPx,
      forbidden: vp.physicalForbidden,
      otherRect: vp.actorRectAt(other.position),
      canPushTo: (foot) => world.accepts(vp.toLogical(foot)),
    );
    final resolution = resolver.resolve(from: fromFoot, target: targetFoot);

    // The geometry kernel and the logical kernel must agree; `accepts()` is the
    // only legal authority, so a disagreement walks back toward the start
    // instead of shipping a half-legal pose.
    var foot = resolution.foot;
    for (var i = 0; i < 4 && !world.accepts(vp.toLogical(foot)); i++) {
      foot = Offset((foot.dx + fromFoot.dx) / 2, (foot.dy + fromFoot.dy) / 2);
    }
    final legal = world.accepts(vp.toLogical(foot));
    if (!legal) foot = fromFoot;

    final next = vp.toLogical(foot);
    final applied = next - actor.position;
    var accepted = applied.distance > 0.01;
    if (accepted) {
      _actors[s.actorId] = actor.copyWith(position: next);
      s.lastAcceptedPosition = next;
    }

    // D3: the pushed actor moves in the SAME logical result as the dragged one —
    // one commit, one publish, no frame of penetration.
    var pushed = false;
    final otherFoot = resolution.otherFoot;
    if (otherFoot != null) {
      pushed = _applyPush(s.actorId.opposite, vp.toLogical(otherFoot), nowMs);
    }
    accepted = accepted || pushed;

    return MascotDragMoveReport(
      accepted: accepted,
      blocked: !accepted,
      slidBounds: resolution.slidBounds,
      slidForbidden: resolution.slidForbidden,
      slidOtherActor: resolution.slidOtherActor,
      pushedOther: pushed,
      iterations: resolution.iterations,
      requestedDx: requestedDelta.dx,
      requestedDy: requestedDelta.dy,
      appliedDx: applied.dx,
      appliedDy: applied.dy,
    );
  }

  /// Soft push (P0-2 D3): moves the other actor to [next] and re-anchors any
  /// in-flight move so the next tick cannot snap it back.
  ///
  /// Work phase, action, facing and personality are untouched: a push is a
  /// position event, not a mood event. The move keeps its **remaining travel
  /// time** and its original target, only re-based on the pushed position.
  bool _applyPush(MascotActorId id, Offset next, int nowMs) {
    final a = _actors[id]!;
    if (!world.accepts(next)) return false;
    final target = a.targetPosition;
    var movement = a.movement;
    if (movement != null) {
      if (target == null) {
        movement = null;
      } else {
        final remaining = movement.etaMs - nowMs;
        movement = MascotMovementSpec(
          from: next,
          to: target,
          departMs: nowMs,
          etaMs: nowMs + (remaining > 0 ? remaining : 0),
        );
      }
    }
    _actors[id] = a.copyWith(position: next, movement: movement);
    return true;
  }

  /// P0-2 D4: turns a fast release into a bounded coasting move.
  ///
  /// The requested travel is `speed × kMascotFlingTravelSeconds`, capped, and
  /// then **cut at the first contact** through the same kernel: a flick can
  /// never tunnel through a wall, a control rect or the other actor. Returns
  /// false when the flick is too slow, would be stopped immediately, or the
  /// surface is gone — those releases are ordinary landings.
  bool _tryStartFling(MascotActorId id, Offset velocityPx, int nowMs) {
    final vp = _viewport;
    if (vp == null) return false;
    final speed = velocityPx.distance;
    if (!(speed >= kMascotFlingMinSpeedPxPerSec)) return false;
    final actor = _actors[id]!;
    final other = _actors[id.opposite]!;
    final cappedSpeed = math.min(speed, kMascotFlingMaxSpeedPxPerSec);
    final direction = velocityPx / speed;
    final distancePx = math.min(cappedSpeed * kMascotFlingTravelSeconds, kMascotFlingMaxDistancePx);
    final fromFoot = vp.toSurface(actor.position);
    final straight = fromFoot + direction * distancePx;
    final resolver = MascotDragResolver(
      bounds: vp.legalFootBounds,
      drawWidthPx: vp.drawWidthPx,
      drawHeightPx: vp.drawHeightPx,
      forbidden: vp.physicalForbidden,
      otherRect: vp.actorRectAt(other.position),
    );
    final fraction = resolver.firstHitFraction(from: fromFoot, to: straight);
    final endFoot = fromFoot + (straight - fromFoot) * fraction;
    final travelled = (endFoot - fromFoot).distance;
    if (travelled < kMascotFlingMinDistancePx) {
      _flingTrace = const {'started': false, 'reason': 'noRoom'};
      return false;
    }
    final end = vp.toLogical(endFoot);
    if (!world.accepts(end)) return false;
    final durationMs = (travelled / cappedSpeed * 1000).round().clamp(
      kMascotFlingMinDurationMs,
      kMascotFlingMaxDurationMs,
    );
    _actors[id] = actor.copyWith(
      targetPosition: end,
      movement: MascotMovementSpec(from: actor.position, to: end, departMs: nowMs, etaMs: nowMs + durationMs),
      state: MascotActorState.moving,
      facing: MascotFacing.towards(actor.position, end),
    );
    _flingTrace = <String, Object?>{
      'started': true,
      'speedPx': speed.round(),
      'travelledPx': travelled.round(),
      'durationMs': durationMs,
      'cut': fraction < 1.0,
    };
    return true;
  }

  /// Time base for a sample that did not receive one: the last tick, never a
  /// wall clock (the director owns no clock).
  int _resolvedNow() => _lastNowMs >= 0 ? _lastNowMs : 0;

  /// Last fling diagnostic payload (trace only, null when no flick was tried).
  Map<String, Object?>? _flingTrace;

  /// Stops a running interaction (v24.22 §6): returns false when there is none.
  ///
  /// Steps ①–⑤ live here; publishing and re-scheduling belong to the runtime.
  bool stopInteraction(int nowMs) {
    // ①② One time base, both actors resolved to it.
    resolveTo(nowMs);
    // ③ Interrupt the session.
    if (coordinator.interrupt() == null) return false;
    // ④⑤ Both actors drop target/movement and take the static pose of the
    // current work phase — the full six-phase table, never a busy/non-busy
    // split (error / celebrating / sleeping are not busy but have their own
    // poses and must not be flattened back to idle).
    for (final id in MascotActorId.values) {
      _actors[id] = _applyStaticWorkPose(_actors[id]!);
    }
    return true;
  }

  /// Applies the static work pose for the current [MascotWorkPhase]
  /// (v24.22 §4.1 six-phase table, v23 P2).
  ///
  /// Deliberately **not** a busy/non-busy split: error / celebrating / sleeping
  /// are not busy but each has its own static pose, and collapsing them to idle
  /// was an actual defect. Clears target and movement (the actor stops where it
  /// stands) and never touches `position`.
  MascotActor _applyStaticWorkPose(MascotActor a) {
    final (MascotActorState state, String action) = switch (_work.phase) {
      MascotWorkPhase.thinking || MascotWorkPhase.working => (
        MascotActorState.working,
        a.id == MascotActorId.a ? a.personality.focusAction : a.personality.activeAction,
      ),
      MascotWorkPhase.notification => (MascotActorState.reacting, MascotActions.workWait),
      MascotWorkPhase.error => (MascotActorState.reacting, MascotActions.reactError),
      MascotWorkPhase.celebrating => (MascotActorState.reacting, MascotActions.reactSuccess),
      MascotWorkPhase.sleeping => (MascotActorState.sleeping, MascotActions.idleSit),
      MascotWorkPhase.idle => (MascotActorState.idle, _quietActionFor(a)),
    };
    // state + action + clean-up land as ONE copyWith, so no half-updated actor
    // can ever be observed.
    return a.copyWith(state: state, currentAction: action, targetPosition: null, movement: null);
  }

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

    // v24.22 §4.1 (v24 P2-1): "gate valid" is a strict time comparison, not a
    // `!= null` test — an expired gate that no tick has cleared yet must not
    // keep the static branch alive. `resolvedAt == null` means there is no time
    // base at all, so neither branch can be evaluated.
    final recoveryGateActive =
        resolvedAt != null && _plannerNotBeforeMs.values.any((t) => resolvedAt < t);
    final useStaticSync = resolvedAt != null && (_dragSession != null || recoveryGateActive);

    if (useStaticSync) {
      // v23 P1: work expression wins over a running pair interaction, otherwise
      // the arrival pose would overwrite the work pose a moment later.
      if (coordinator.active) coordinator.interrupt();
      // Keeps the resolved position; only expression changes. No planner, no
      // movement spec, no position write.
      for (final id in MascotActorId.values) {
        _actors[id] = _applyStaticWorkPose(_actors[id]!);
      }
      // The gate is NOT cleared here: expiry belongs to [tick] alone.
      return true;
    }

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
      // v24.22 §4.5: an active drag transaction must not survive a pause — the
      // gesture may never deliver onPanEnd/onPanCancel, which would leave the
      // planning lock held forever. Coordinates keep the last accepted position
      // (原地停止), no old movement/session is restored, and NO gate is set.
      _dragSession = null;
      _plannerNotBeforeMs.clear();
      for (final id in MascotActorId.values) {
        _actors[id] = _stopInPlace(_actors[id]!);
      }
    }
    // setPaused(false) deliberately does not revive any drag transaction.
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
  ///
  /// Priority is fixed (v24.22 §4.1): pause > drag lock > business events >
  /// recovery gate > autonomous planning. Business events sit **before** the
  /// gate check on purpose — arrival registration and a performing session must
  /// keep advancing even while planning is gated.
  MascotSnapshot tick(int nowMs) {
    _lastNowMs = nowMs;
    // 1. Pause outranks everything.
    if (prefs.paused) {
      _resolveMovingPositions(nowMs);
      return snapshot(nowMs);
    }
    // 2. Drag lock: the dragged actor is frozen and nothing is planned. The
    // other actor is NOT reset: its in-flight move and arrival still advance
    // (PET-CHAT-UX-1 — dragging A must not freeze B's life).
    if (_dragSession != null) {
      _resolveArrivals(nowMs);
      _resolveMovingPositions(nowMs);
      _nextCheckMs = null;
      return snapshot(nowMs);
    }
    // 3. Business events — never skipped, not even by an expired gate.
    _resolveArrivals(nowMs);
    _resolveMovingPositions(nowMs);
    _progressInteraction(nowMs);
    // 4. The gate only holds back autonomous planning for the actor it was
    // set for. Expiry is cleared here and nowhere else.
    _plannerNotBeforeMs.removeWhere((_, deadline) => nowMs >= deadline);
    final gated = _plannerNotBeforeMs.keys.toSet();
    if (gated.length == MascotActorId.values.length) {
      _nextCheckMs = null;
      return snapshot(nowMs);
    }
    // 5. Autonomous planning last.
    _planAndApply(nowMs, skip: gated);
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
      // M3.2-A: the dock instant — the ETA boundary the 500 ms window is
      // measured around. Diagnostic only.
      MascotTrace.instance.instant(
        'move.arrived',
        actor: id.wire,
        data: () => {'etaMs': m.etaMs, 'fromDx': m.from.dx, 'fromDy': m.from.dy, 'toDx': m.to.dx, 'toDy': m.to.dy},
      );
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
  ///
  /// [skip] contains actors whose own drag-recovery gate is still valid: their
  /// decisions are ignored, while the other actor keeps planning. Pair
  /// proposals are held back while anyone is gated, so a proposal can never
  /// drag the recovering actor into a session.
  void _planAndApply(int nowMs, {Set<MascotActorId> skip = const {}}) {
    final plan = planner(
      MascotBehaviorContext(
        world: MascotWorldView(world),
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
      if (skip.contains(d.actor)) continue;
      if (skip.isNotEmpty && d.initiatePair != null) continue;
      final a = _actors[d.actor]!;

      // Pair initiation is a proposal — the director prepares, validates and
      // commits it through the one offer pipeline (v24.22 §8).
      final wanted = d.initiatePair;
      if (wanted != null) {
        // v24.19 P1-2: this tick's proposal request, carrying only what the
        // preparation stage actually consumes.
        final candidate = MascotPairCandidate(d.actor, wanted);
        final preparation = prepareOffer(
          initiatorId: candidate.initiatorId,
          actionId: candidate.actionId,
          nowMs: nowMs,
        );
        if (preparation is DirectorOfferPreparationRejected) {
          // Autonomous path (v24.17 P2): end THIS proposal's processing only —
          // the tick still produces its snapshot and returns normally, and no
          // runtime lifecycle result is created for a director-internal failure.
          return;
        }
        final prepared = (preparation as DirectorOfferPrepared).prepared;
        final committed = commitInteractionOffer(prepared: prepared);
        if (committed is DirectorOfferCommitted) {
          _retryDelayMs = _retryBaseMs;
          return; // both actors now belong to the session
        }
        // 拒绝 = 候选丢弃: keep the current legal state, do NOT settle the
        // cooldown as if it had succeeded, and retry soon with a capped backoff.
        _retryDelayMs = math.min(_retryDelayMs * 2, _retryCapMs);
        final retry = nowMs + _retryDelayMs;
        if (_nextCheckMs == null || retry < _nextCheckMs!) _nextCheckMs = retry;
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

  Map<MascotActorId, Offset> _positions() => {for (final e in _actors.entries) e.key: e.value.position};
}
