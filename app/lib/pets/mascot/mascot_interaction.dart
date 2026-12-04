// Pair interaction coordination (MASCOT-01 §4.4). An interaction is a
// session with two named participants, two explicit meeting targets and two
// facings — never "two GIFs playing at once". The coordinator owns the
// phases (approach → perform → release), interrupt handling and the
// return-to-independent-activity handoff; the director executes state
// changes, the behavior controller only proposes.

import 'dart:ui' show Offset;

import 'mascot_actor.dart';
import 'mascot_ids.dart';
import 'mascot_world.dart';

/// Lifecycle of one pair interaction.
enum MascotInteractionPhase {
  /// Targets assigned, both actors walking towards their spots.
  approaching,

  /// Both arrived, the pair action is playing.
  performing,

  /// Interrupted (busy work arrived, user paused, user dragged someone).
  cancelled,

  /// Played out fully; actors return to independent idle.
  done;

  String get wire => name;

  static MascotInteractionPhase parse(String name) => MascotInteractionPhase.values.firstWhere(
    (p) => p.name == name,
    orElse: () => throw FormatException('unknown mascot interaction phase: $name'),
  );
}

/// One immutable interaction record. Both participants and both target
/// positions are part of the data — a snapshot of an interaction always
/// says who meets whom, where, facing which way.
class MascotInteractionSession {
  const MascotInteractionSession({
    required this.initiator,
    required this.receiver,
    required this.actionId,
    required this.initiatorTarget,
    required this.receiverTarget,
    required this.initiatorFacing,
    required this.receiverFacing,
    required this.startedMs,
    required this.phase,
  });

  final MascotActorId initiator;
  final MascotActorId receiver;
  final String actionId;

  /// Meeting spots for each participant (world coordinates).
  final Offset initiatorTarget;
  final Offset receiverTarget;

  /// Facings at the meeting spots (towards each other).
  final MascotFacing initiatorFacing;
  final MascotFacing receiverFacing;

  final int startedMs;
  final MascotInteractionPhase phase;

  /// Whether both participants have reached their spots by [positions].
  bool bothArrived(Map<MascotActorId, Offset> positions, {double epsilon = 1.0}) =>
      (positions[initiator]! - initiatorTarget).distance <= epsilon &&
      (positions[receiver]! - receiverTarget).distance <= epsilon;

  /// Whether the performing action has run its duration by [nowMs].
  bool performanceElapsed(int nowMs) => nowMs - startedMs >= (MascotActions.pairDurationMs[actionId] ?? 3200);

  MascotInteractionSession withPhase(MascotInteractionPhase phase) => MascotInteractionSession(
    initiator: initiator,
    receiver: receiver,
    actionId: actionId,
    initiatorTarget: initiatorTarget,
    receiverTarget: receiverTarget,
    initiatorFacing: initiatorFacing,
    receiverFacing: receiverFacing,
    startedMs: startedMs,
    phase: phase,
  );

  @override
  bool operator ==(Object other) =>
      other is MascotInteractionSession &&
      other.initiator == initiator &&
      other.receiver == receiver &&
      other.actionId == actionId &&
      other.initiatorTarget == initiatorTarget &&
      other.receiverTarget == receiverTarget &&
      other.initiatorFacing == initiatorFacing &&
      other.receiverFacing == receiverFacing &&
      other.startedMs == startedMs &&
      other.phase == phase;

  @override
  int get hashCode => Object.hash(
    initiator,
    receiver,
    actionId,
    initiatorTarget,
    receiverTarget,
    initiatorFacing,
    receiverFacing,
    startedMs,
    phase,
  );
}

/// Owns the single active interaction session. One at a time: a second
/// proposal is refused while one runs (两人不能同时演两场互动).
class MascotInteractionCoordinator {
  MascotInteractionSession? _session;

  /// The running session, or null. The terminal phases (cancelled/done) are
  /// returned by [end]/[interrupt] and then cleared — [active] is false then.
  MascotInteractionSession? get session => _session;
  bool get active =>
      _session != null && _session!.phase == MascotInteractionPhase.approaching ||
      _session != null && _session!.phase == MascotInteractionPhase.performing;

  /// Tries to start an interaction. Returns the created session or null with
  /// a reason — the director logs it and both actors simply carry on.
  /// [spots] lets the caller supply meeting spots that were already validated
  /// against the **real screen boxes** (M2-1 review P1-4). When omitted the
  /// coordinator falls back to the logic-side [MascotWorld.meetingSpots], which
  /// only knows the behaviour margin, not the draw size.
  MascotInteractionSession? begin({
    required MascotActor initiator,
    required MascotActor receiver,
    required String actionId,
    required MascotWorld world,
    required int nowMs,
    ({Offset a, Offset b})? spots,
  }) {
    // 参与者必须存在且是两个人；动作必须是双人动作。
    if (initiator.id == receiver.id) return null;
    if (!MascotActions.isPair(actionId)) return null;
    // 只在双方都可被打扰时发起（正在互动/睡眠/移动目标中的不接）。
    if (!interruptible(initiator) || !interruptible(receiver)) return null;
    if (active) return null;

    // Caller-supplied (already screen-validated) spots win; otherwise fall back
    // to the logic-side proposal. Kept as two branches so the record types do
    // not get widened to a plain Record by `??`.
    final Offset left;
    final Offset right;
    if (spots != null) {
      left = spots.a;
      right = spots.b;
    } else {
      final proposed = world.meetingSpots(initiator.position, receiver.position);
      if (proposed == null) return null; // 表面太小，摆不下两个人
      left = proposed.a;
      right = proposed.b;
    }
    final assigned = assignTargets(
      initiatorPosition: initiator.position,
      receiverPosition: receiver.position,
      spotA: left,
      spotB: right,
    );

    _session = MascotInteractionSession(
      initiator: initiator.id,
      receiver: receiver.id,
      actionId: actionId,
      initiatorTarget: assigned.initiatorTarget,
      receiverTarget: assigned.receiverTarget,
      initiatorFacing: MascotFacing.towards(assigned.initiatorTarget, assigned.receiverTarget),
      receiverFacing: MascotFacing.towards(assigned.receiverTarget, assigned.initiatorTarget),
      startedMs: nowMs,
      phase: MascotInteractionPhase.approaching,
    );
    return _session;
  }

  /// Pure target assignment (v24.22 §2): decides which candidate spot belongs to
  /// the initiator and which to the receiver, from the two candidate spots and
  /// the two **already resolved** positions.
  ///
  /// Writes nothing and reads no actor state — the caller passes positions in,
  /// so the preparation stage can use `resolvedPosition(id, nowMs)` instead of
  /// the actor's stored `position` (which is stale while a move is in flight).
  /// [begin] and the director's preparation stage share this one implementation,
  /// so a proposal and a committed session can never disagree about who walks
  /// where.
  static ({Offset initiatorTarget, Offset receiverTarget}) assignTargets({
    required Offset initiatorPosition,
    required Offset receiverPosition,
    required Offset spotA,
    required Offset spotB,
  }) {
    final direct = (initiatorPosition - spotA).distance + (receiverPosition - spotB).distance;
    final swapped = (initiatorPosition - spotB).distance + (receiverPosition - spotA).distance;
    return direct <= swapped
        ? (initiatorTarget: spotA, receiverTarget: spotB)
        : (initiatorTarget: spotB, receiverTarget: spotA);
  }

  /// Commits a session the director has already prepared and validated
  /// (v24.22 §2 / §6 G5) — the commit half of the offer pipeline.
  ///
  /// This is deliberately NOT a setter: it only ever installs a brand-new
  /// `approaching` session while none is running, so no caller can swap out or
  /// rewrite an active interaction through it. It also does **not** re-run the
  /// target assignment — the prepared session's targets are the single source of
  /// truth and must arrive already decided, otherwise preparation and commit
  /// could compute two different answers.
  ///
  /// Returns the installed session, or null when the session is not installable.
  MascotInteractionSession? commitPreparedSession(MascotInteractionSession prepared) {
    if (prepared.initiator == prepared.receiver) return null;
    if (!MascotActions.isPair(prepared.actionId)) return null;
    if (prepared.phase != MascotInteractionPhase.approaching) return null;
    if (active) return null;
    _session = prepared;
    return _session;
  }

  /// An actor reached its meeting spot. When both are there the session
  /// moves into [MascotInteractionPhase.performing] and [startedMs] is
  /// re-stamped so the duration counts from the actual start of the action.
  MascotInteractionSession? onArrived(MascotActorId id, Map<MascotActorId, Offset> positions, {required int nowMs}) {
    final s = _session;
    if (s == null || s.phase != MascotInteractionPhase.approaching) return null;
    if (id != s.initiator && id != s.receiver) return null;
    if (!s.bothArrived(positions)) return null;
    _session = MascotInteractionSession(
      initiator: s.initiator,
      receiver: s.receiver,
      actionId: s.actionId,
      initiatorTarget: s.initiatorTarget,
      receiverTarget: s.receiverTarget,
      initiatorFacing: s.initiatorFacing,
      receiverFacing: s.receiverFacing,
      startedMs: nowMs,
      phase: MascotInteractionPhase.performing,
    );
    return _session;
  }

  /// The performing action ran out: finish cleanly and release.
  MascotInteractionSession? endIfElapsed({required int nowMs}) {
    final s = _session;
    if (s == null || s.phase != MascotInteractionPhase.performing) return null;
    if (!s.performanceElapsed(nowMs)) return null;
    final finished = s.withPhase(MascotInteractionPhase.done);
    _session = null;
    return finished;
  }

  /// Hard stop (busy work, pause, drag): session cancelled, actors keep
  /// wherever they currently stand.
  MascotInteractionSession? interrupt() {
    final s = _session;
    if (s == null) return null;
    final stopped = s.withPhase(MascotInteractionPhase.cancelled);
    _session = null;
    return stopped;
  }

  /// Interactions may only be proposed for actors that can be disturbed.
  static bool interruptible(MascotActor actor) =>
      actor.state == MascotActorState.idle || actor.state == MascotActorState.working;
}
