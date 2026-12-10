// M3.1 §1.1 — where an actor must be drawn at an arbitrary instant.
//
// The runtime keeps `MascotActor.position` at the last director tick, and a
// tick can be seconds apart (absolute-time movement, sparse scheduling). The
// renderer must NOT use that sampled value while a move is in flight: it would
// stand still and then teleport on arrival.
//
// [MascotMovementSpec.positionAt] is already a pure function of absolute time,
// so the visual position is just that function. The behavior layer stays the
// only source of *where* the actor goes; this file only interpolates along the
// spec the director already committed.

import 'dart:ui' show Offset;

import 'mascot_actor.dart';

/// The position an actor's feet must occupy at [nowMs].
///
/// - no move: the last resolved position;
/// - inside a move: linear interpolation on the same absolute clock the
///   director used for path validation;
/// - at/after ETA: the exact target, so arrival never jumps.
Offset mascotVisualPosition(MascotActor actor, int nowMs) {
  final movement = actor.movement;
  if (movement == null) return actor.position;
  return movement.positionAt(nowMs);
}
