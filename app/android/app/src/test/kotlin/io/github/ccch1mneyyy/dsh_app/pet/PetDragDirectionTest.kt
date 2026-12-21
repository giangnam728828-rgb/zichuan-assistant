package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Test

/** The drag dead zone and hysteresis, the same rule as the app's `pet_drag_direction.dart`. */
class PetDragDirectionTest {
    @Test fun deadZoneThenHysteresis() {
        assertEquals(0, PetDragDirection.pick(0.0, 0))
        assertEquals(0, PetDragDirection.pick(11.9, 0))
        assertEquals(1, PetDragDirection.pick(12.0, 0))
        assertEquals(-1, PetDragDirection.pick(-12.0, 0))
        assertEquals(1, PetDragDirection.pick(5.0, 1))
        assertEquals(1, PetDragDirection.pick(-7.9, 1))
        assertEquals(-1, PetDragDirection.pick(-8.0, 1))
        assertEquals(-1, PetDragDirection.pick(7.9, -1))
        assertEquals(1, PetDragDirection.pick(8.0, -1))
    }

    @Test fun turnKeepsTheSideUntilTheDeadZoneIsPassedTheOtherWay() {
        assertEquals(0, PetDragDirection.pick(6.0, 0))
        assertEquals(-1, PetDragDirection.pick(-15.0, 1))
        assertEquals(-1, PetDragDirection.pick(-3.0, -1))
        assertEquals(1, PetDragDirection.pick(12.0, -1))
    }
}
