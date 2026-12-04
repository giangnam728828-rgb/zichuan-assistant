// Snapshot model + wire codec (MASCOT-01 §4.5). One snapshot is the single
// source both surfaces consume: the in-app stage and the floating overlay
// adapter render the SAME object. The overlay path serializes it with
// [MascotSnapshotCodec]; the Android side may ignore unknown keys today and
// adopt the payload in MASCOT-02 — the codec round-trip is the contract.

import 'dart:ui' show Offset;

import 'mascot_actor.dart';
import 'mascot_behavior.dart';
import 'mascot_ids.dart';
import 'mascot_interaction.dart';

/// Immutable view of the whole duo at one moment.
///
/// M2-1 §4.2: three identifiers are carried, and they are NOT interchangeable:
///   * [sequence] / [workSeq] — business-state version (workSeq). Only the
///     Dart side uses it to reject a stale `PetState`; it never orders
///     snapshots.
///   * [snapshotSeq] — bumped by the publisher on every real publish; this is
///     what consumers compare to decide "is this newer?".
///   * [runtimeEpoch] — random per runtime lifetime; a different epoch makes
///     every older snapshot/预告 void at once.
class MascotSnapshot {
  /// Not `const` any more (v24.22 §6, v24.3 P2-2 / v24.4 P2-2): the actor map
  /// is defensively copied and wrapped unmodifiable at the construction
  /// boundary, and `Map.unmodifiable` is not a const expression.
  MascotSnapshot({
    required this.sequence,
    required this.work,
    required Map<MascotActorId, MascotActor> actors,
    this.interaction,
    required this.capturedMs,
    this.snapshotSeq = 0,
    this.runtimeEpoch = 0,
  }) : actors = Map<MascotActorId, MascotActor>.unmodifiable(actors);

  /// Latest accepted work-state sequence (business version).
  ///
  /// Kept under its M1 name so the v1 wire codec and existing tests stay
  /// byte-compatible; [workSeq] is the explicit alias new code should read.
  final int sequence;
  final MascotWorkState work;

  /// Per-actor state. Always an unmodifiable copy: a consumer cannot mutate a
  /// published snapshot through `lastSnapshot.actors`, and mutating the map the
  /// producer passed in afterwards cannot reach this snapshot either.
  final Map<MascotActorId, MascotActor> actors;

  /// The interaction in progress, if any (approaching/performing only).
  final MascotInteractionSession? interaction;

  /// Clock stamp when the director produced this snapshot.
  final int capturedMs;

  /// Publish counter within one runtime lifetime (0 = not published yet).
  final int snapshotSeq;

  /// Runtime lifetime identifier; changes whenever the runtime is rebuilt.
  final int runtimeEpoch;

  /// Business-state version (explicit name for [sequence]).
  int get workSeq => sequence;

  MascotActor actor(MascotActorId id) => actors[id]!;

  /// A copy stamped with the publisher's numbering (immutable value object).
  MascotSnapshot withVersion({required int snapshotSeq, required int runtimeEpoch}) => MascotSnapshot(
    sequence: sequence,
    work: work,
    actors: actors,
    interaction: interaction,
    capturedMs: capturedMs,
    snapshotSeq: snapshotSeq,
    runtimeEpoch: runtimeEpoch,
  );
}

/// A surface that consumes duo state. Both renderers implement this; the
/// director hands the SAME snapshot object to every adapter, so the two
/// surfaces can never drift apart in behavior.
abstract class MascotSurfaceAdapter {
  void render(MascotSnapshot snapshot);
}

/// Wire format version. Bump when the map shape changes and teach the
/// decoder to refuse older/newer payloads explicitly.
const mascotSnapshotWireVersion = 1;

/// Encodes a snapshot into plain JSON-safe maps, and back. Numbers are kept
/// finite and bounded; unknown versions/actors/actions throw FormatException
/// so a corrupt payload cannot silently render garbage.
class MascotSnapshotCodec {
  const MascotSnapshotCodec._();

  static Map<String, Object?> encode(MascotSnapshot s) => <String, Object?>{
    'v': mascotSnapshotWireVersion,
    'seq': s.sequence,
    'work': s.work.phase.wire,
    'capturedMs': s.capturedMs,
    'actors': <String, Object?>{for (final entry in s.actors.entries) entry.key.wire: _encodeActor(entry.value)},
    if (s.interaction != null) 'pair': _encodeInteraction(s.interaction!),
  };

  static MascotSnapshot decode(Map<String, Object?> m) {
    final v = m['v'];
    if (v != mascotSnapshotWireVersion) {
      throw FormatException('mascot snapshot wire version mismatch: $v');
    }
    final seq = _int(m['seq'], 'seq');
    final work = MascotWorkState(phase: MascotWorkPhase.parse(_string(m['work'], 'work')), sequence: seq);
    final actorsRaw = m['actors'];
    if (actorsRaw is! Map<String, Object?>) throw const FormatException('mascot snapshot: missing actors');
    final actors = <MascotActorId, MascotActor>{};
    for (final id in MascotActorId.values) {
      final raw = actorsRaw[id.wire];
      if (raw is! Map<String, Object?>) throw FormatException('mascot snapshot: missing actor ${id.wire}');
      actors[id] = _decodeActor(id, raw);
    }
    final pairRaw = m['pair'];
    final interaction = pairRaw == null ? null : _decodeInteraction(pairRaw);
    return MascotSnapshot(
      sequence: seq,
      work: work,
      actors: actors,
      interaction: interaction,
      capturedMs: _int(m['capturedMs'], 'capturedMs'),
    );
  }

  static Map<String, Object?> _encodeActor(MascotActor a) => <String, Object?>{
    'x': a.position.dx,
    'y': a.position.dy,
    'tx': a.targetPosition?.dx,
    'ty': a.targetPosition?.dy,
    'facing': a.facing.wire,
    'action': a.currentAction,
    'state': a.state.wire,
    'pref': a.activityPreference.wire,
    'personality': a.personality.name,
    'lastActionMs': a.lastActionMs,
  };

  static MascotActor _decodeActor(MascotActorId id, Map<String, Object?> m) {
    final tx = m['tx'];
    final ty = m['ty'];
    return MascotActor(
      id: id,
      personality: MascotPersonality.forActor(id),
      position: Offset(_double(m['x'], 'x'), _double(m['y'], 'y')),
      targetPosition: tx == null || ty == null ? null : Offset(_double(tx, 'tx'), _double(ty, 'ty')),
      facing: MascotFacing.parse(_string(m['facing'], 'facing')),
      currentAction: MascotActions.all.contains(_string(m['action'], 'action'))
          ? _string(m['action'], 'action')
          : throw FormatException('mascot snapshot: unknown action ${m['action']}'),
      state: MascotActorState.parse(_string(m['state'], 'state')),
      activityPreference: MascotActivityPreference.parse(_string(m['pref'], 'pref')),
      lastActionMs: m['lastActionMs'] == null ? null : _int(m['lastActionMs'], 'lastActionMs'),
    );
  }

  static Map<String, Object?> _encodeInteraction(MascotInteractionSession s) => <String, Object?>{
    'initiator': s.initiator.wire,
    'receiver': s.receiver.wire,
    'action': s.actionId,
    'initiatorX': s.initiatorTarget.dx,
    'initiatorY': s.initiatorTarget.dy,
    'receiverX': s.receiverTarget.dx,
    'receiverY': s.receiverTarget.dy,
    'initiatorFacing': s.initiatorFacing.wire,
    'receiverFacing': s.receiverFacing.wire,
    'startedMs': s.startedMs,
    'phase': s.phase.wire,
  };

  static MascotInteractionSession _decodeInteraction(Object raw) {
    if (raw is! Map<String, Object?>) throw const FormatException('mascot snapshot: bad pair payload');
    final action = _string(raw['action'], 'pair.action');
    if (!MascotActions.isPair(action))
      throw FormatException('mascot snapshot: pair action $action is not a pair action');
    return MascotInteractionSession(
      initiator: MascotActorId.parse(_string(raw['initiator'], 'pair.initiator')),
      receiver: MascotActorId.parse(_string(raw['receiver'], 'pair.receiver')),
      actionId: action,
      initiatorTarget: Offset(
        _double(raw['initiatorX'], 'pair.initiatorX'),
        _double(raw['initiatorY'], 'pair.initiatorY'),
      ),
      receiverTarget: Offset(_double(raw['receiverX'], 'pair.receiverX'), _double(raw['receiverY'], 'pair.receiverY')),
      initiatorFacing: MascotFacing.parse(_string(raw['initiatorFacing'], 'pair.initiatorFacing')),
      receiverFacing: MascotFacing.parse(_string(raw['receiverFacing'], 'pair.receiverFacing')),
      startedMs: _int(raw['startedMs'], 'pair.startedMs'),
      phase: MascotInteractionPhase.parse(_string(raw['phase'], 'pair.phase')),
    );
  }

  static String _string(Object? v, String field) {
    if (v is! String || v.isEmpty) throw FormatException('mascot snapshot: bad $field');
    return v;
  }

  static int _int(Object? v, String field) {
    if (v is! int) throw FormatException('mascot snapshot: bad $field');
    return v;
  }

  static double _double(Object? v, String field) {
    final d = switch (v) {
      double d => d,
      int i => i.toDouble(),
      _ => null,
    };
    if (d == null || d.isNaN || d.isInfinite) throw FormatException('mascot snapshot: bad $field');
    return d;
  }
}
