package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Which way a drag is going, with a dead zone and hysteresis so a small sideways wobble never
 * flips the pet's left / right drag animation (the app's `pet_drag_direction.dart`).
 *
 * [dx] is the gesture's cumulative horizontal travel in logical pixels (raw deltas divided by
 * density); dead zone and hysteresis are logical pixels too.
 */
object PetDragDirection {
    const val DEAD_ZONE = 12.0
    const val HYSTERESIS = 8.0

    /** -1 left, 0 none yet, 1 right. [current] is the direction showing now. */
    fun pick(dx: Double, current: Int, deadZone: Double = DEAD_ZONE, hysteresis: Double = HYSTERESIS): Int {
        if (current == 0) {
            if (dx >= deadZone) return 1
            if (dx <= -deadZone) return -1
            return 0
        }
        if (current > 0 && dx <= -hysteresis) return -1
        if (current < 0 && dx >= hysteresis) return 1
        return current
    }
}
