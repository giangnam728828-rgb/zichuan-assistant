package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PresentationGateTest {
    @Test
    fun outOfOrderAndDuplicateRevisionsAreDropped() {
        val gate = PresentationGate()
        gate.attach(7)
        assertTrue(gate.accept(7, 1))
        assertTrue(gate.accept(7, 2))
        assertFalse("equal is a duplicate", gate.accept(7, 2))
        assertFalse("older is out of order", gate.accept(7, 1))
        assertTrue(gate.accept(7, 3))
        assertEquals(3, gate.currentRevision)
    }

    @Test
    fun anOldProducerCannotPush() {
        val gate = PresentationGate()
        gate.attach(7)
        assertTrue(gate.accept(7, 1))
        gate.attach(8)
        assertFalse("old engine", gate.accept(7, 2))
        assertTrue("new engine starts clean", gate.accept(8, 1))
    }

    @Test
    fun detachDisablesTheProducer() {
        val gate = PresentationGate()
        gate.attach(7)
        gate.detach(7)
        assertFalse(gate.owns(7))
        assertFalse(gate.accept(7, 1))
        gate.detach(7) // idempotent
        assertEquals(0L, gate.currentProducer)
    }

    @Test
    fun aLegacyPayloadIsAcceptedUntilARevisionedOneArrives() {
        val gate = PresentationGate()
        gate.attach(7)
        assertTrue(gate.accept(7, null))
        assertTrue("still legacy", gate.accept(7, null))
        assertTrue(gate.accept(7, 1))
        assertFalse("a revisionless payload would be stale now", gate.accept(7, null))
    }

    @Test
    fun aReconnectResetsTheRevisionWindow() {
        val gate = PresentationGate()
        gate.attach(7)
        gate.accept(7, 42)
        gate.attach(9)
        assertTrue(gate.accept(9, 1))
    }
}
