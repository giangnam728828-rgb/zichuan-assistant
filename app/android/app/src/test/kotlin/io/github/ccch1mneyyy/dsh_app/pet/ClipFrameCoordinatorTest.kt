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

        override fun now(): Long = now
        override fun isAlive(): Boolean = alive

        override fun show(anim: PetAnimation, index: Int): Boolean {
            if (!alive) return false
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
        }

        override fun onShown() = Unit
        override fun onSheetReady() = Unit

        override fun schedule(delayMs: Long, task: () -> Unit) {
            tasks.addLast(delayMs to task)
        }

        override fun cancelSchedule() {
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
}
