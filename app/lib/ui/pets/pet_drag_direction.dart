/// Which way a drag is going, with a dead zone and hysteresis so a small
/// sideways wobble never flips the pet's left / right drag animation.
///
/// Are used in logical pixels; the Kotlin overlay divides raw touch deltas by
/// density and runs the same rule (`PetDragDirection.kt`).
library;

/// [dx] is the drag's cumulative horizontal displacement from where it went
/// down; [current] is the direction shown now (-1 left, 0 none yet, 1 right).
///
/// The first direction needs [deadZone]; turning round needs the finger to
/// cross back past the centre by [hysteresis].
int petDragDirection(double dx, int current, {double deadZone = 12, double hysteresis = 8}) {
  if (current == 0) {
    if (dx >= deadZone) return 1;
    if (dx <= -deadZone) return -1;
    return 0;
  }
  if (current > 0 && dx <= -hysteresis) return -1;
  if (current < 0 && dx >= hysteresis) return 1;
  return current;
}
