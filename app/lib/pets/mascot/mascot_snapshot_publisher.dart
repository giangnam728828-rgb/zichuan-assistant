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
  void Function(MascotSnapshot snapshot)? overlayPush;

  int _seq = 0;
  MascotSnapshot? _last;
  String? _lastKey;

  /// Number of real publishes so far in this runtime lifetime.
  int get snapshotSeq => _seq;

  /// The last published snapshot (with its stamped sequence), or null.
  MascotSnapshot? get last => _last;

  void addListener(void Function(MascotSnapshot) fn) => _listeners.add(fn);

  void removeListener(void Function(MascotSnapshot) fn) => _listeners.remove(fn);

  /// Publishes [raw] if it differs from the previous one, otherwise returns
  /// the previous snapshot untouched (no counter bump, no fan-out).
  ///
  /// [force] publishes even when the content key is unchanged (used for the
  /// very first snapshot of a lifetime).
  MascotSnapshot publish(MascotSnapshot raw, {bool force = false}) {
    final key = contentKey(raw);
    if (!force && _lastKey == key && _last != null) return _last!;
    _seq += 1;
    final stamped = raw.withVersion(snapshotSeq: _seq, runtimeEpoch: runtimeEpoch);
    _last = stamped;
    _lastKey = key;
    for (final listener in List<void Function(MascotSnapshot)>.of(_listeners)) {
      listener(stamped);
    }
    overlayPush?.call(stamped);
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
