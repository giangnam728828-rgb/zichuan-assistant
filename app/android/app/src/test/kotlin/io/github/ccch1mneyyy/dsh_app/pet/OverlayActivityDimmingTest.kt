package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Refs #426, PET-DESKTOP-1: the out-of-app pet no longer dims or freezes on ordinary idle — the
 * duplex pack keeps its colour and its 45–150 s idle pool. Only an explicit 用户暂停 dims/freezes.
 * Exercises the production policy with supplied time; no sleeping or Android stubs.
 */
class OverlayActivityDimmingTest {
    private val t0 = 1_000_000L
    private val tenSeconds = 10_000L

    private fun push(active: Boolean, state: String = if (active) "working" else "idle") =
        PetPush("whale-girl", state, 1, null, "s1", null, active, "medium")

    private fun ready(always: Boolean = false) = OverlayMachine().apply {
        enabled = true
        canHost = true
        hasPet = true
        alwaysShow = always
        onPush(push(false), t0)
        onForeground(false, t0)
    }

    @Test fun activeWorkAndPendingRequestsStayLitWithoutRepeatedPushes() {
        for (always in listOf(false, true)) {
            for (state in listOf("working", "thinking", "juggling", "notification")) {
                val machine = ready(always)
                machine.onPush(push(true, state), t0)
                machine.decide(t0)
                for (elapsed in listOf(tenSeconds, 90_000L, OverlayMachine.IDLE_COLLAPSE_MS + 1)) {
                    val decision = machine.decide(t0 + elapsed)
                    assertEquals("$always/$state/$elapsed", Visibility.SHOWN, decision.visibility)
                    assertFalse("$always/$state/$elapsed", decision.dimmed)
                    assertNull("active state has no idle-dimming deadline", decision.wakeAt)
                }
            }
        }
    }

    @Test fun idleStaysLitPastTenSecondsAndSchedulesNoDimDeadline() {
        val machine = ready()
        machine.onPush(push(active = true, state = "attention"), t0)
        machine.decide(t0)
        machine.onPush(push(false), t0 + 1)
        for (elapsed in listOf(1L, tenSeconds, 30_000L, 120_000L)) {
            val decision = machine.decide(t0 + 1 + elapsed)
            assertEquals("$elapsed", Visibility.SHOWN, decision.visibility)
            assertFalse("idle must not dim at $elapsed", decision.dimmed)
            // No ten-second dim wake-up: only the five-minute collapse remains.
            assertEquals("$elapsed", t0 + OverlayMachine.IDLE_COLLAPSE_MS, decision.wakeAt)
        }
    }

    @Test fun activityEndingDoesNotStartADimButTheCollapseStillRuns() {
        val machine = ready()
        machine.onPush(push(true), t0)
        machine.decide(t0)
        val endedAt = t0 + 90_000
        machine.onPush(push(false), endedAt)
        for (elapsed in listOf(1L, tenSeconds, 60_000L)) {
            val decision = machine.decide(endedAt + elapsed)
            assertEquals("$elapsed", Visibility.SHOWN, decision.visibility)
            assertFalse("$elapsed", decision.dimmed)
        }
        assertEquals(Visibility.SHOWN, machine.decide(t0 + OverlayMachine.IDLE_COLLAPSE_MS - 1).visibility)
        assertEquals(Visibility.HIDDEN, machine.decide(t0 + OverlayMachine.IDLE_COLLAPSE_MS).visibility)
    }

    @Test fun onlyUserPauseDimsAndFreezes() {
        val machine = ready(always = true)
        for (elapsed in listOf(0L, tenSeconds, 120_000L)) {
            assertFalse("$elapsed", machine.decide(t0 + elapsed).dimmed)
        }
        machine.userPaused = true
        val paused = machine.decide(t0 + 120_001)
        assertTrue(paused.dimmed)
        assertEquals(Visibility.SHOWN, paused.visibility)
        assertEquals(0.6f, OverlayMachine.DIM_ALPHA, 0f)
        machine.userPaused = false
        assertFalse(machine.decide(t0 + 120_002).dimmed)
    }

    @Test fun holdingKeepsAnInactivePetLitWithoutOverridingScreenOff() {
        val machine = ready()
        machine.holding = true
        machine.decide(t0)
        assertEquals(Visibility.SHOWN, machine.decide(t0 + 90_000).visibility)
        assertFalse(machine.decide(t0 + 90_000).dimmed)
        machine.interactive = false
        assertEquals(Visibility.PAUSED, machine.decide(t0 + 90_000).visibility)
    }

    @Test fun activeDoesNotOverridePhoneTaskScreenOffForegroundOrSnooze() {
        val machine = ready()
        machine.onPush(push(true), t0)
        machine.decide(t0)
        val later = t0 + 90_000
        machine.phoneTask = true
        assertEquals("phone task", machine.decide(later).why)
        assertEquals(Visibility.HIDDEN, machine.decide(later).visibility)
        machine.phoneTask = false
        machine.interactive = false
        assertEquals(Visibility.PAUSED, machine.decide(later).visibility)
        machine.interactive = true
        machine.onForeground(true, later)
        assertEquals(Visibility.HIDDEN, machine.decide(later).visibility)
        machine.onForeground(false, later)
        machine.snoozedUntil = later + 1_000
        assertEquals("snoozed", machine.decide(later).why)
        assertEquals(Visibility.HIDDEN, machine.decide(later).visibility)
    }
}
