// M3.1 §1.1 — the visual position is a pure function of the movement spec.
import 'dart:ui' show Offset;

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_visual_position.dart';
import 'package:flutter_test/flutter_test.dart';

MascotActor _actor({MascotMovementSpec? movement, Offset position = const Offset(10, 20)}) => MascotActor(
  id: MascotActorId.a,
  personality: MascotPersonality.gentle,
  position: position,
  targetPosition: movement?.to,
  facing: MascotFacing.right,
  currentAction: MascotActions.moveWalk,
  state: movement == null ? MascotActorState.idle : MascotActorState.moving,
  activityPreference: MascotActivityPreference.rest,
  movement: movement,
);

MascotMovementSpec _move() => const MascotMovementSpec(
  from: Offset(100, 300),
  to: Offset(500, 300),
  departMs: 1000,
  etaMs: 3000,
);

void main() {
  test('without a move the resolved position is used as-is', () {
    expect(mascotVisualPosition(_actor(), 5000), const Offset(10, 20));
  });

  test('a move interpolates linearly on the absolute clock', () {
    final actor = _actor(movement: _move());
    expect(mascotVisualPosition(actor, 0), const Offset(100, 300), reason: 'before departure clamps to from');
    expect(mascotVisualPosition(actor, 1000), const Offset(100, 300));
    expect(mascotVisualPosition(actor, 1500), const Offset(200, 300));
    expect(mascotVisualPosition(actor, 2000), const Offset(300, 300));
    expect(mascotVisualPosition(actor, 3000), const Offset(500, 300));
  });

  test('arrival is exact and never overshoots', () {
    final actor = _actor(movement: _move());
    expect(mascotVisualPosition(actor, 3001), const Offset(500, 300));
    expect(mascotVisualPosition(actor, 999999), const Offset(500, 300));
  });

  test('a zero-length move reports the target immediately', () {
    final actor = _actor(
      movement: const MascotMovementSpec(
        from: Offset(7, 8),
        to: Offset(7, 8),
        departMs: 100,
        etaMs: 100,
      ),
    );
    expect(mascotVisualPosition(actor, 0), const Offset(7, 8));
    expect(mascotVisualPosition(actor, 100), const Offset(7, 8));
  });
}
