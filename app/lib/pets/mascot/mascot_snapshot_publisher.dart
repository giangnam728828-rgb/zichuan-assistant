// Snapshot numbering, de-duplication and fan-out (M2-1 §4.2 / §7.3).
//
// The publisher is the ONLY place that assigns `snapshotSeq`: it bumps the
// counter once per *real* publish, stamps the immutable snapshot with
// (snapshotSeq, runtimeEpoch), and hands the same instance to every surface.
//
// Why a custom content key instead of `==`: [MascotSnapshot] has no value
// equality (M1 fact), and the sampled `position` changes on every tick while
// walking — comparing objects or positions would either be wrong or publish
// every frame. The key therefore covers everything that is a *decision*
// (work phase, per-actor state/action/facing/target/movement params,
// interaction phase and targets) and deliberately ignores `capturedMs`, the
// sampled position and the publish counter.

import 'mascot_ids.dart';
import 'mascot_snapshot.dart';

class MascotSnapshotPublisher {
  MascotSnapshotPublisher({required this.runtimeEpoch});

  /// The runtime lifetime this publisher belongs to.
  final int runtimeEpoch;

  final List<void Function(MascotSnapshot)> _listeners = [];

  /// Optional sink for the overlay channel (wired in a later sub-stage).
  ///
  /// Private since v24.22 §6 (v24.4 P2-1): registration goes through the
  /// controlled setter below so a disposed publisher cannot be re-armed.
  void Function(MascotSnapshot snapshot)? _overlayPush;

  /// Controlled registration of the overlay sink. Writing after disposal is
  /// refused — a disposed publisher must not be able to retain a new callback.
  set overlayPush(void Function(MascotSnapshot snapshot)? fn) {
    if (_disposed) return;
    _overlayPush = fn;
  }

  /// This publisher's own lifetime flag (v24.22 §6, v24.3 P2-1). It is NOT the
  /// runtime's `_disposed`: the publisher cannot read a runtime private field,
  /// so it has to own the state itself.
  bool _disposed = false;

  int _seq = 0;
  MascotSnapshot? _last;
  String? _lastKey;

  /// Number of real publishes so far in this runtime lifetime.
  int get snapshotSeq => _seq;

  /// The last published snapshot (with its stamped sequence), or null.
  MascotSnapshot? get last => _last;

  void addListener(void Function(MascotSnapshot) fn) {
    if (_disposed) return;
    _listeners.add(fn);
  }

  void removeListener(void Function(MascotSnapshot) fn) {
    if (_disposed) return;
    _listeners.remove(fn);
  }

  /// Disposes this publisher: drops every listener AND the overlay sink, then
  /// refuses any further registration or publish. Idempotent.
  ///
  /// v24.22 §6 (v24.5 P2-1): the sink is cleared by writing the private field
  /// directly — going through the setter would return early (it checks
  /// `_disposed`, which is already true here) and leave the callback retained.
  void clearListeners() {
    if (_disposed) return;
    _disposed = true;
    _listeners.clear();
    _overlayPush = null;
  }

  /// Publishes [raw] if it differs from the previous one, otherwise returns
  /// the previous snapshot untouched (no counter bump, no fan-out).
  ///
  /// [force] publishes even when the content key is unchanged (used for the
  /// very first snapshot of a lifetime, and for drag position updates —
  /// v24.22 §4.2: position is deliberately not part of [contentKey], so a drag
  /// that only moves an actor must force the publish to reach the stage).
  ///
  /// Returns null once disposed. A listener that disposes the publisher
  /// mid-fan-out stops the remaining callbacks immediately.
  MascotSnapshot? publish(MascotSnapshot raw, {bool force = false}) {
    if (_disposed) return null;
    final key = contentKey(raw);
    if (!force && _lastKey == key && _last != null) return _last;
    _seq += 1;
    final stamped = raw.withVersion(snapshotSeq: _seq, runtimeEpoch: runtimeEpoch);
    _last = stamped;
    _lastKey = key;
    for (final listener in List<void Function(MascotSnapshot)>.of(_listeners)) {
      // Re-check per callback: a listener may dispose this publisher, and the
      // already-copied list must not keep delivering after that.
      if (_disposed) break;
      listener(stamped);
    }
    if (!_disposed) _overlayPush?.call(stamped);
    return stamped;
  }

  /// Everything that constitutes a new *decision*; excludes capturedMs,
  /// sampled positions and the publish counter (see file header).
  static String contentKey(MascotSnapshot s) {
    final b = StringBuffer()
      ..write(s.work.phase.wire)
      ..write('#')
      ..write(s.work.sequence);
    for (final id in MascotActorId.values) {
      final a = s.actors[id];
      if (a == null) {
        b.write('|$id:missing');
        continue;
      }
      b
        ..write('|')
        ..write(id.wire)
        ..write(':')
        ..write(a.state.wire)
        ..write('/')
        ..write(a.currentAction)
        ..write('/')
        ..write(a.facing.wire)
        ..write('/')
        ..write(a.activityPreference.wire)
        ..write('/t=')
        ..write(a.targetPosition?.dx)
        ..write(',')
        ..write(a.targetPosition?.dy)
        ..write('/m=')
        ..write(a.movement?.from.dx)
        ..write(',')
        ..write(a.movement?.from.dy)
        ..write('>')
        ..write(a.movement?.to.dx)
        ..write(',')
        ..write(a.movement?.to.dy)
        ..write('@')
        ..write(a.movement?.departMs)
        ..write('..')
        ..write(a.movement?.etaMs);
    }
    final pair = s.interaction;
    if (pair == null) {
      b.write('|pair:none');
    } else {
      b
        ..write('|pair:')
        ..write(pair.phase.wire)
        ..write('/')
        ..write(pair.actionId)
        ..write('/')
        ..write(pair.initiator.wire)
        ..write('>')
        ..write(pair.receiver.wire)
        ..write('/')
        ..write(pair.initiatorTarget.dx)
        ..write(',')
        ..write(pair.initiatorTarget.dy)
        ..write('/')
        ..write(pair.receiverTarget.dx)
        ..write(',')
        ..write(pair.receiverTarget.dy)
        ..write('/')
        ..write(pair.startedMs);
    }
    return b.toString();
  }
}
