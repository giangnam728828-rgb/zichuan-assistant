package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** S8.2: tokenized clip identity/clock semantics, pause freeze/resume and status version sync. */
class ClipClockSyncTest {
    private fun anim(vararg ms: Int, loop: Boolean = false, name: String = "a") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        ms.mapIndexed { i, m -> PetFrame(i, m) }, loop,
    )

    private fun clip(token: String = "ov-1-2", generation: Long = 2L) = ActiveClip.of(token, generation)!!

    private fun player(): PetPlayer = PetPlayer(Random(2)).apply {
        setState(anim(100, loop = true, name = "idle"), emptyList(), null, 0)
    }

    private val base = mapOf<String, Any?>("enabled" to true, "showing" to true)

    @Test
    fun s8_tokenlessReactionNeverReportsTokenizedIdentityOrClock() {
        val p = player()
        p.react(anim(200, name = "tap"), loop = false, now = 0)
        assertNull(p.activeClipToken)
        assertFalse(p.clipClockRunning(0))
        assertFalse(p.clipClockRunning(100))
        assertEquals(0, p.frame(50)!!.index)
        assertFalse(p.clipClockRunning(50))
    }

    @Test
    fun s8_tokenizedReportsTokenAndClockOnlyWhileAdvancing() {
        val p = player()
        val a = clip("ov-2-3", 3)
        val tap = anim(200, name = "tap")
        p.react(tap, loop = false, now = 0, clip = a)
        assertEquals("ov-2-3", p.activeClipToken)
        assertTrue(p.clipClockRunning(0))
        assertTrue(p.clipClockRunning(199))

        // Elapsed reaches total: not running even before the frame is handed to the host.
        assertFalse(p.clipClockRunning(200))
        val pendingFrame = p.frame(200)!!
        assertSame(a, pendingFrame.pending)
        assertEquals("ov-2-3", p.activeClipToken) // identity retained while awaiting confirmation
        assertFalse(p.clipClockRunning(200))

        // Natural confirmation clears identity and clock.
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, pendingFrame.index)?.reason)
        assertNull(p.activeClipToken)
        assertFalse(p.clipClockRunning(201))

        // Cancellation clears identity and clock.
        p.react(tap, loop = false, now = 300, clip = a)
        assertTrue(p.clipClockRunning(350))
        assertEquals(ClipEndReason.CANCELLED, p.endReaction()?.reason)
        assertNull(p.activeClipToken)
        assertFalse(p.clipClockRunning(350))

        // Replacement switches identity; old confirm cannot end the new clip.
        val b = clip("ov-4-5", 5)
        p.react(tap, loop = false, now = 400, clip = a)
        p.react(tap, loop = false, now = 410, clip = b)
        assertEquals("ov-4-5", p.activeClipToken)
        assertNull(p.confirmShown(a, tap, 0))
        assertTrue(p.clipClockRunning(420))
    }

    @Test
    fun s8_stopFreezesAtExactMonotonicTimeAndResumeContinuesWithoutJump() {
        val p = player()
        val a = clip()
        val tap = anim(100, 300, name = "tap")
        p.react(tap, loop = false, now = 0, clip = a)
        assertEquals(0, p.frame(50)!!.index)
        assertEquals(1, p.frame(120)!!.index)

        p.updateClock(true, 120)
        assertTrue(p.still)
        assertFalse(p.clipClockRunning(120))
        assertEquals(0, p.frame(5_000)!!.index) // still shows the first frame
        p.updateClock(true, 9_000) // repeated stop/freeze is idempotent
        assertFalse(p.clipClockRunning(9_000))

        p.updateClock(false, 10_000)
        assertFalse(p.still)
        assertTrue(p.clipClockRunning(10_000))
        // Resumed elapsed is exactly 120 ms: same frame and remaining time as an unpaused run at 120.
        val resumed = p.frame(10_000)!!
        assertEquals(1, resumed.index)
        assertEquals(280L, resumed.nextInMs)
        assertEquals(1, p.frame(10_050)!!.index)
        // 280 ms later it reaches the 400 ms total and pends on the last frame.
        val last = p.frame(10_280)!!
        assertEquals(1, last.index)
        assertSame(a, last.pending)
        assertFalse(p.clipClockRunning(10_280))
    }

    @Test
    fun s8_longPauseAndRepeatedClockUpdatesNeverAccumulateDrift() {
        val p = player()
        val a = clip()
        val tap = anim(250, name = "tap")
        p.react(tap, loop = false, now = 0, clip = a)
        p.updateClock(false, 0)
        p.updateClock(true, 250)
        p.updateClock(true, 100_000)
        p.updateClock(true, 500_000)
        p.updateClock(false, 1_000_250)
        p.updateClock(false, 1_000_300) // repeated resume does not add a second interval
        // Elapsed is 250 ms: one frame waiting 0? total is 250, so it is at total and pends.
        val frame = p.frame(1_000_250)!!
        assertEquals(0, frame.index)
        assertSame(a, frame.pending)
        assertFalse(p.clipClockRunning(1_000_250))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, 0)?.reason)
    }

    @Test
    fun s8_pendingDuringStillCannotConfirmAndCanConfirmAfterResume() {
        val p = player()
        val a = clip()
        val tap = anim(100, name = "tap")
        p.react(tap, loop = false, now = 0, clip = a)
        val pending = p.frame(100)!!
        assertSame(a, pending.pending)
        assertEquals("ov-1-2", p.activeClipToken)
        assertFalse(p.clipClockRunning(100))

        p.updateClock(true, 120)
        val stillFrame = p.frame(5_000)!!
        assertEquals(0, stillFrame.index)
        assertNull(stillFrame.pending)
        assertNull(p.confirmShown(a, tap, 0))
        assertEquals("ov-1-2", p.activeClipToken)
        assertFalse(p.clipClockRunning(5_000))

        p.updateClock(false, 5_100)
        val again = p.frame(5_100)!!
        assertSame(a, again.pending)
        assertEquals("ov-1-2", p.activeClipToken)
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, again.index)?.reason)
        assertNull(p.activeClipToken)
        assertFalse(p.clipClockRunning(5_100))
    }

    @Test
    fun s8_statusSnapshotTracksClockFreezeResumePendingAndNaturalEnd() {
        val p = player()
        val a = clip()
        val tap = anim(500, name = "tap")
        p.react(tap, loop = false, now = 0, clip = a)
        val snapshot = NativeStatusSnapshot()
        fun status(now: Long) = snapshot.snapshot(base, 0L, p, now, companionRendering = false, windowAttached = true)

        val playing = status(50)
        assertEquals("ov-1-2", playing["activeClipToken"])
        assertEquals(true, playing["clipClockRunning"])
        assertEquals(0L, playing["statusVersion"])

        p.updateClock(true, 100)
        val paused = status(5_000)
        assertEquals("ov-1-2", paused["activeClipToken"])
        assertEquals(false, paused["clipClockRunning"])
        assertEquals(1L, paused["statusVersion"])
        // Repeated queries during the pause keep the same version.
        assertEquals(1L, status(9_000)["statusVersion"])

        p.updateClock(false, 10_000)
        val resumed = status(10_000)
        assertEquals("ov-1-2", resumed["activeClipToken"])
        assertEquals(true, resumed["clipClockRunning"])
        assertEquals(2L, resumed["statusVersion"])
        // Elapsed at resume is 100 ms; the 500 ms clip repeats the pending path after 400 more.
        val pending = p.frame(10_400)!!
        assertSame(a, pending.pending)
        val waiting = status(10_400)
        assertEquals("ov-1-2", waiting["activeClipToken"])
        assertEquals(false, waiting["clipClockRunning"])
        assertEquals(3L, waiting["statusVersion"])

        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, pending.index)?.reason)
        val ended = status(10_401)
        assertNull(ended["activeClipToken"])
        assertEquals(false, ended["clipClockRunning"])
        assertEquals(4L, ended["statusVersion"])
    }

    @Test
    fun s8_statusSnapshotTracksCancelledAndTokenlessFallback() {
        val p = player()
        val snapshot = NativeStatusSnapshot()
        fun status(now: Long) = snapshot.snapshot(base, 0L, p, now, companionRendering = false, windowAttached = true)

        p.react(anim(300, name = "tap"), loop = false, now = 0, clip = clip())
        val playing = status(50)
        assertEquals("ov-1-2", playing["activeClipToken"])
        assertEquals(true, playing["clipClockRunning"])

        assertEquals(ClipEndReason.CANCELLED, p.endReaction()?.reason)
        val cancelled = status(60)
        assertNull(cancelled["activeClipToken"])
        assertEquals(false, cancelled["clipClockRunning"])
        assertNotEquals(playing["statusVersion"], cancelled["statusVersion"])

        // Fallback tokenless reaction leaves token null and clock false; version reflects the clock.
        p.react(anim(300, name = "tap"), loop = false, now = 100)
        val fallback = status(150)
        assertTrue(fallback.containsKey("activeClipToken"))
        assertNull(fallback["activeClipToken"])
        assertEquals(false, fallback["clipClockRunning"])
    }

    @Test
    fun s8_tokenlessOldTimingIsUnchangedByClockUpdates() {
        val p = player()
        val tap = anim(100, 200, name = "tap")
        p.react(tap, loop = false, now = 0)
        assertEquals(1, p.frame(150)!!.index)
        // Tokenless still keeps the old behaviour: first frame while still, and elapsed keeps
        // counting so the reaction drops after its own total.
        p.updateClock(true, 150)
        assertEquals(0, p.frame(160)!!.index)
        assertFalse(p.clipClockRunning(160))
        val baseFrame = p.frame(400)!!
        assertEquals("idle", baseFrame.anim.name)
        assertNull(baseFrame.pending)
        // Clock update/resume does not give a tokenless reaction a tokenized clock.
        p.react(tap, loop = false, now = 500)
        p.updateClock(false, 550)
        assertNull(p.activeClipToken)
        assertFalse(p.clipClockRunning(550))
    }
}
