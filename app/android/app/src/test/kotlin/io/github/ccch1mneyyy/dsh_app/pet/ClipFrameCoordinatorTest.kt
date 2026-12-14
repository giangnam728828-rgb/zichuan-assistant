package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** E3-Native stage 2: host coordination, last-frame confirmation and bounded retries (N22–N28). */
class ClipFrameCoordinatorTest {
    private fun anim(vararg ms: Int, loop: Boolean = false, name: String = "a") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        ms.mapIndexed { i, m -> PetFrame(i, m) }, loop,
    )

    private fun clip(token: String) = ActiveClip.of(token, 1)!!

    private class FakeHost(var now: Long = 0) : ClipFrameCoordinator.Host {
        val shows = mutableListOf<String>()
        val ends = mutableListOf<ClipEnd>()
        val delays = mutableListOf<Long>()
        val sheetRequests = mutableListOf<String>()
        private val tasks = ArrayDeque<Pair<Long, () -> Unit>>()
        var alive = true
        var pendingFailuresLeft = 0
        var dieAfterPendingShow = false
        var baseName = "idle"
        var baseFailuresLeft = 0
        var baseShowCalls = 0
        var cancelCalls = 0
        var onSheetReadyAction: (() -> Unit)? = null
        val sheetCallbacks = mutableListOf<() -> Unit>()

        override fun now(): Long = now
        override fun isAlive(): Boolean = alive

        override fun show(anim: PetAnimation, index: Int): Boolean {
            if (!alive) return false
            if (anim.name == baseName) {
                baseShowCalls++
                if (baseFailuresLeft > 0) {
                    baseFailuresLeft--
                    return false
                }
            }
            val last = index == anim.frames.lastIndex
            if (anim.name == "tap" && last && pendingFailuresLeft > 0 && now >= anim.totalMs) {
                pendingFailuresLeft--
                return false
            }
            shows += "${anim.name}#$index"
            if (anim.name == "tap" && last && dieAfterPendingShow && now >= anim.totalMs) alive = false
            return true
        }

        override fun requestSheet(anim: PetAnimation, onReady: () -> Unit) {
            sheetRequests += anim.name
            sheetCallbacks += onReady
        }

        override fun onShown() = Unit
        override fun onSheetReady() {
            onSheetReadyAction?.invoke()
        }

        override fun schedule(delayMs: Long, task: () -> Unit) {
            tasks.addLast(delayMs to task)
        }

        override fun cancelSchedule() {
            cancelCalls++
            tasks.clear()
        }

        override fun onClipEnd(end: ClipEnd) {
            ends += end
        }

        fun runNext() {
            val (delay, task) = tasks.removeFirst()
            delays += delay
            now += delay
            task()
        }

        fun queued() = tasks.size
    }

    private class World(
        val player: PetPlayer,
        val host: FakeHost,
        val diagnostics: MutableList<String>,
        val coordinator: ClipFrameCoordinator,
    )

    private fun world(): World {
        val p = PetPlayer(Random(2))
        p.setState(anim(100, loop = true, name = "idle"), emptyList(), null, now = 0)
        val host = FakeHost()
        val diagnostics = mutableListOf<String>()
        val c = ClipFrameCoordinator(p, host, diagnostics::add)
        return World(p, host, diagnostics, c)
    }

    // N22: a confirmed last frame is reported once, then the base state is drawn immediately.
    @Test fun n22ConfirmThenDrawTheBaseFrame() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        val a = clip("a")
        w.player.react(tap, loop = false, now = 0, clip = a)
        w.coordinator.tick()
        w.host.runNext()
        w.host.runNext()
        assertEquals(listOf("tap#0", "tap#1", "tap#1", "idle#0"), w.host.shows)
        assertEquals(1, w.host.ends.size)
        assertEquals(a, w.host.ends[0].clip)
        assertEquals(ClipEndReason.NATURAL, w.host.ends[0].reason)
        assertEquals(1, w.host.queued())
        assertTrue(w.host.delays.last() > 0L)
    }

    // N23: a later tick cannot repeat the end event.
    @Test fun n23NoSecondEventOnLaterTicks() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        assertEquals(1, w.host.ends.size)
        w.coordinator.tick()
        w.coordinator.tick()
        assertEquals(1, w.host.ends.size)
    }

    // N24: a failed pending picture is neither confirmed nor reported; 100 ms later it retries.
    @Test fun n24FailedShowWaitsThenRetries() {
        val w = world()
        val tap = anim(100, name = "tap")
        val a = clip("a")
        w.player.react(tap, loop = false, now = 0, clip = a)
        w.host.pendingFailuresLeft = 1
        w.coordinator.tick()
        w.host.runNext()
        assertEquals(0, w.host.ends.size)
        assertEquals(100L, w.host.delays.last())
        w.host.runNext()
        assertEquals(1, w.host.ends.size)
        assertEquals(a, w.host.ends[0].clip)
        assertEquals("idle#0", w.host.shows.last())
    }

    // N25: after 20 failed attempts the pending clip is abandoned silently and the base frame returns.
    @Test fun n25RetryCeilingAbandonsSilently() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.host.pendingFailuresLeft = 100
        w.coordinator.tick()
        repeat(20) { w.host.runNext() }
        assertEquals(0, w.host.ends.size)
        assertEquals("idle#0", w.host.shows.last())
        assertEquals(1, w.diagnostics.size)
        assertTrue(w.diagnostics.single().contains("clip_pending_abandoned"))
        assertTrue(w.diagnostics.single().contains("attempts=20"))
        assertEquals(1, w.host.queued())
        assertTrue(w.host.delays.last() > 0L)
        assertTrue(!w.player.reacting)
    }

    // N26: a window that dies in the same turn as the last frame is shown never reports.
    @Test fun n26DeadTicketNeverReports() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.host.dieAfterPendingShow = true
        w.host.now = 200
        w.coordinator.tick()
        assertEquals(0, w.host.ends.size)
        assertEquals(0, w.host.queued())
        assertEquals("tap#1", w.host.shows.last())
    }

    // N27: cancelling the old clip before the drag pose yields CANCELLED; the coordinator reports nothing.
    @Test fun n27CancelOldClipBeforeNewDrag() {
        val w = world()
        val tap = anim(100, name = "tap")
        val drag = anim(90, 90, loop = true, name = "drag")
        val a = clip("a")
        w.player.react(tap, loop = false, now = 0, clip = a)
        w.coordinator.tick()
        val cancelled = w.player.endReaction()
        assertEquals(ClipEndReason.CANCELLED, cancelled?.reason)
        assertEquals(a, cancelled?.clip)
        w.player.react(drag, loop = true, now = 10, clip = clip("drag"))
        w.coordinator.tick()
        assertEquals("drag#0", w.host.shows.last())
        assertEquals(0, w.host.ends.size)
        assertNull(w.player.confirmShown(a, tap, 0))
        assertEquals(ClipEndReason.CANCELLED, w.player.endReaction()?.reason)
    }

    // N28: rapid taps replace silently; setState keeps the current reaction; only the live one ends.
    @Test fun n28ReplacementAndSetStateKeepTheLiveClip() {
        val w = world()
        val tap = anim(100, name = "tap")
        val a = clip("a")
        val b = clip("b")
        w.player.react(tap, loop = false, now = 0, clip = a)
        w.coordinator.tick()
        w.host.now = 10
        w.player.react(tap, loop = false, now = 10, clip = b)
        w.player.setState(anim(100, loop = true, name = "working"), null, null, now = 20)
        w.coordinator.tick()
        w.host.now = 110
        w.coordinator.tick()
        assertEquals(1, w.host.ends.size)
        assertEquals(b, w.host.ends[0].clip)
        assertNull(w.player.confirmShown(a, tap, 0))
        assertEquals("working#0", w.host.shows.last())
    }

    // N29: reset clears the pending retry counter; a new clip starts again at attempt 1.
    @Test fun n29ResetClearsPendingRetryCounter() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.host.pendingFailuresLeft = 100
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        repeat(4) { w.host.runNext() }
        w.player.endReaction()
        w.coordinator.reset()
        assertEquals(0, w.host.queued())
        assertTrue(w.diagnostics.isEmpty())

        w.player.react(tap, loop = false, now = w.host.now, clip = clip("b"))
        w.coordinator.tick()
        repeat(19) { w.host.runNext() }
        assertTrue(w.diagnostics.isEmpty())
        w.host.runNext()
        assertEquals(1, w.diagnostics.size)
        assertTrue(w.diagnostics.single().contains("attempts=20"))
        assertTrue(w.host.ends.isEmpty())
    }

    // N29b: reset also clears the base retry counter.
    @Test fun n29bResetClearsBaseRetryCounter() {
        val w = world()
        w.host.baseFailuresLeft = 100
        w.coordinator.tick()
        repeat(4) { w.host.runNext() }
        w.coordinator.reset()
        assertEquals(0, w.host.queued())

        w.host.baseFailuresLeft = 100
        w.coordinator.tick()
        repeat(18) { w.host.runNext() }
        assertTrue(w.diagnostics.isEmpty())
        w.host.runNext()
        assertEquals(1, w.diagnostics.size)
        assertTrue(w.diagnostics.single().contains("clip_base_abandoned attempts=20"))
        assertEquals(0, w.host.queued())
    }

    // N30: reset cancels a pending scheduled tick.
    @Test fun n30ResetCancelsScheduledTick() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.host.pendingFailuresLeft = 1
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        assertEquals(1, w.host.queued())
        w.player.endReaction()
        w.coordinator.reset()
        assertEquals(0, w.host.queued())
        assertTrue(w.host.cancelCalls >= 1)
        assertTrue(w.host.ends.isEmpty())
    }

    @Test fun n30bDoubleResetLeavesNoResidue() {
        val w = world()
        w.coordinator.reset()
        w.coordinator.reset()
        assertEquals(0, w.host.queued())
        assertTrue(w.host.ends.isEmpty())
        assertTrue(w.diagnostics.isEmpty())
    }

    // N31: switching animation while pending drops the old clip without a stale event.
    @Test fun n31PendingSurvivesAnimationSwitchWithoutOldEvent() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        val other = anim(50, name = "other")
        val a = clip("a")
        w.host.pendingFailuresLeft = 100
        w.player.react(tap, loop = false, now = 0, clip = a)
        w.coordinator.tick()
        w.host.runNext()
        w.host.runNext()
        assertTrue(w.host.ends.isEmpty())

        w.player.react(other, loop = false, now = w.host.now, clip = clip("b"))
        w.coordinator.tick()
        assertEquals("other#0", w.host.shows.last())
        assertTrue(w.host.ends.isEmpty())
        assertNull(w.player.confirmShown(a, tap, 1))
    }

    // N32: host death while pending sends nothing, draws nothing and schedules nothing.
    @Test fun n32HostDeathDuringPendingSendsNothing() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.host.pendingFailuresLeft = 100
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        val showsBefore = w.host.shows.size
        w.host.alive = false
        w.host.runNext()
        assertEquals(showsBefore, w.host.shows.size)
        assertTrue(w.host.ends.isEmpty())
        assertEquals(0, w.host.queued())
    }

    // N33: after a confirmed pending frame, a failed base frame retries at most 20 total attempts.
    @Test fun n33BaseFailureAfterPendingRetriesBounded() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        w.host.baseFailuresLeft = 100
        w.host.runNext()
        assertEquals(1, w.host.ends.size)
        repeat(19) { w.host.runNext() }
        assertEquals(20, w.host.baseShowCalls)
        assertEquals(1, w.host.ends.size)
        assertEquals(1, w.diagnostics.size)
        assertTrue(w.diagnostics.single().contains("clip_base_abandoned attempts=20"))
        assertEquals(0, w.host.queued())

        // An explicit external draw is a recovery entry after exhaustion.
        w.host.baseFailuresLeft = 0
        w.coordinator.tick()
        assertEquals("idle#0", w.host.shows.last())
        assertEquals(1, w.host.queued())
        assertEquals(1, w.host.ends.size)
    }

    // N33b: the sheet-ready callback is a recovery entry after base retries are exhausted.
    @Test fun n33bSheetCallbackRecoversAfterBaseExhaustion() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        w.host.baseFailuresLeft = 100
        w.host.runNext()
        repeat(19) { w.host.runNext() }
        assertEquals(0, w.host.queued())
        assertEquals(1, w.diagnostics.size)

        w.host.baseFailuresLeft = 0
        w.host.onSheetReadyAction = { w.coordinator.tick() }
        w.host.sheetCallbacks.last().invoke()
        assertEquals("idle#0", w.host.shows.last())
        assertEquals(1, w.host.queued())
    }

    // N34: a base sheet that arrives after a failure still recovers the drawing loop.
    @Test fun n34BaseFailureRecoversWhenSheetArrives() {
        val w = world()
        val tap = anim(100, 100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        w.host.runNext()
        w.host.baseFailuresLeft = 1
        w.host.runNext()
        assertEquals(1, w.host.queued())
        w.host.baseFailuresLeft = 0
        w.host.runNext()
        assertEquals("idle#0", w.host.shows.last())
        assertEquals(2, w.host.baseShowCalls)
        assertEquals(1, w.host.ends.size)
        assertEquals(1, w.host.queued())
    }

    // N35: drawStill keeps its one-shot semantics: a failed base frame does not auto-schedule.
    @Test fun n35DrawStillFailureDoesNotSchedule() {
        val w = world()
        w.host.baseFailuresLeft = 1
        w.coordinator.drawStill()
        assertEquals(0, w.host.queued())
        assertEquals(1, w.host.baseShowCalls)
        assertTrue(w.host.ends.isEmpty())

        w.coordinator.drawStill()
        assertEquals("idle#0", w.host.shows.last())
        assertEquals(0, w.host.queued())
        assertEquals(2, w.host.baseShowCalls)
    }

    // N36: a late scheduled tick after host death draws nothing and reports nothing.
    @Test fun n36LateTickAfterDeathDrawsNothing() {
        val w = world()
        val tap = anim(100, name = "tap")
        w.player.react(tap, loop = false, now = 0, clip = clip("a"))
        w.coordinator.tick()
        val showsBefore = w.host.shows.size
        w.host.alive = false
        w.host.runNext()
        assertEquals(showsBefore, w.host.shows.size)
        assertTrue(w.host.ends.isEmpty())
        assertEquals(0, w.host.queued())
    }

    // N37: a sheet-triggered tick and the pending timer never queue two retries.
    @Test fun n37SheetTickAndTimerDoNotDuplicateSchedule() {
        val w = world()
        w.host.baseFailuresLeft = 100
        w.coordinator.tick()
        assertEquals(1, w.host.queued())
        w.coordinator.tick()
        assertEquals(1, w.host.queued())
        w.host.runNext()
        assertEquals(1, w.host.queued())
        assertTrue(w.diagnostics.isEmpty())
    }

    // N38: a new base animation starts its own retry budget.
    @Test fun n38BaseAnimationChangeResetsCounter() {
        val w = world()
        w.host.baseFailuresLeft = 100
        w.coordinator.tick()
        repeat(4) { w.host.runNext() }
        assertEquals(1, w.host.queued())

        val next = anim(100, loop = true, name = "idle2")
        w.player.setState(next, emptyList(), null, now = w.host.now)
        w.host.baseName = "idle2"
        w.host.baseFailuresLeft = 100
        w.coordinator.tick()
        repeat(18) { w.host.runNext() }
        assertTrue(w.diagnostics.isEmpty())
        w.host.runNext()
        assertEquals(1, w.diagnostics.size)
        assertTrue(w.diagnostics.single().contains("clip_base_abandoned attempts=20"))
    }
}
