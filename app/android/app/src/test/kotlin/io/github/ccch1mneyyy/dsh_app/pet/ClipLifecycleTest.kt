package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/**
 * E3-Native stage 1: the player's clip identity and pending/confirm lifecycle (N1–N21).
 * Tokenless cases pin the old timing so a new state machine cannot rewrite it.
 */
class ClipLifecycleTest {
    private fun anim(vararg ms: Int, loop: Boolean = false, name: String = "a") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        ms.mapIndexed { i, m -> PetFrame(i, m) }, loop,
    )

    private fun clip(token: String = "clip-1", generation: Long = 7L) =
        ActiveClip.of(token, generation)!!

    private fun playerWithIdle(): Pair<PetPlayer, PetAnimation> {
        val idle = anim(100, loop = true, name = "idle")
        val p = PetPlayer(Random(2))
        p.setState(idle, emptyList(), null, now = 0)
        return p to idle
    }

    // N1: reaching totalMs hands the last frame over as pending; frame() itself never reports NATURAL.
    @Test fun n01TokenizedOneShotPendsOnTheLastFrame() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, 100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        val before = p.frame(199)!!
        assertEquals(1, before.index)
        assertNull(before.pending)
        val last = p.frame(200)!!
        assertEquals(1, last.index)
        assertSame(a, last.pending)
        assertNull(last.nextInMs)
    }

    // N2: the confirming host gets exactly one natural end, then the base frame comes back.
    @Test fun n02ConfirmReturnsOneNaturalEnd() {
        val (p, idle) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        val last = p.frame(100)!!
        val end = p.confirmShown(a, tap, last.index)
        assertEquals(ClipEndReason.NATURAL, end?.reason)
        assertEquals(a, end?.clip)
        val base = p.frame(101)!!
        assertSame(idle, base.anim)
        assertNull(base.pending)
        assertFalse(p.reacting)
    }

    // N3: confirming the same instance again is a no-op.
    @Test fun n03RepeatedConfirmIsRejected() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        val last = p.frame(100)!!
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, last.index)?.reason)
        assertNull(p.confirmShown(a, tap, last.index))
    }

    // N4: an explicit stop reports CANCELLED exactly once.
    @Test fun n04EndReactionReturnsCancelled() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.frame(40)
        assertEquals(ClipEndReason.CANCELLED, p.endReaction()?.reason)
        assertNull(p.endReaction())
    }

    // N5: cancel at totalMs - 1 wins; no natural end can follow.
    @Test fun n05CancelBeatsNaturalEnd() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.frame(99)
        assertEquals(ClipEndReason.CANCELLED, p.endReaction()?.reason)
        assertNull(p.frame(100)!!.pending)
        assertNull(p.confirmShown(a, tap, 0))
    }

    // N6: a replacement discards the old instance silently; only the new one can end.
    @Test fun n06ReplacementSilencesTheOldClip() {
        val (p, _) = playerWithIdle()
        val tapA = anim(100, name = "tapA")
        val tapB = anim(100, name = "tapB")
        val a = clip("a")
        val b = clip("b")
        p.react(tapA, loop = false, now = 0, clip = a)
        p.frame(40)
        p.react(tapB, loop = false, now = 50, clip = b)
        assertSame(tapB, p.frame(60)!!.anim)
        val last = p.frame(150)!!
        assertEquals(b, last.pending)
        assertNull(p.confirmShown(a, tapA, 0))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(b, tapB, last.index)?.reason)
    }

    // N7: loops never finish on their own.
    @Test fun n07LoopNeverPendsOrEndsNaturally() {
        val (p, _) = playerWithIdle()
        val drag = anim(90, 90, loop = true, name = "drag")
        val a = clip()
        p.react(drag, loop = true, now = 0, clip = a)
        var now = 0L
        repeat(20) {
            now += 97
            val f = p.frame(now)!!
            assertSame(drag, f.anim)
            assertNull(f.pending)
        }
        assertEquals(ClipEndReason.CANCELLED, p.endReaction()?.reason)
    }

    // N8: the tokenless path still drops the reaction and returns the base frame in the same call.
    @Test fun n08TokenlessOneShotKeepsOldTiming() {
        val (p, idle) = playerWithIdle()
        val tap = anim(100, 100, name = "tap")
        p.react(tap, loop = false, now = 0)
        assertNull(p.frame(199)!!.pending)
        val base = p.frame(200)!!
        assertSame(idle, base.anim)
        assertNull(base.pending)
    }

    // N9: a state change neither ends the reaction nor creates an end event.
    @Test fun n09SetStateDoesNotEndTheReaction() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.setState(anim(100, loop = true, name = "working"), null, null, now = 50)
        assertTrue(p.reacting)
        val last = p.frame(100)!!
        assertEquals(a, last.pending)
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, last.index)?.reason)
    }

    // N10: nothing is pending one millisecond before the clip ends.
    @Test fun n10NoPendingBeforeTheEnd() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, 200, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        val f = p.frame(299)!!
        assertEquals(1, f.index)
        assertNull(f.pending)
    }

    // N11: pending persists across draws until the host confirms.
    @Test fun n11PendingWaitsForTheHost() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        assertEquals(a, p.frame(100)!!.pending)
        assertEquals(a, p.frame(900)!!.pending)
        assertTrue(p.reacting)
    }

    // N12: a non-last index is not a confirmation.
    @Test fun n12WrongIndexIsRejected() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, 100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.frame(200)
        assertNull(p.confirmShown(a, tap, 0))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, 1)?.reason)
    }

    // N13: another animation object with the same content is not this reaction.
    @Test fun n13WrongAnimationIsRejected() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val sameLooking = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.frame(100)
        assertNull(p.confirmShown(a, sameLooking, 0))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, 0)?.reason)
    }

    // N14: a cancelled instance cannot be confirmed afterwards.
    @Test fun n14ConfirmAfterCancelIsRejected() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.endReaction()
        assertNull(p.confirmShown(a, tap, 0))
    }

    // N15: after a replacement, the old identity cannot confirm the new instance.
    @Test fun n15StaleIdentityCannotConfirmNewClip() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip("a")
        val b = clip("b")
        p.react(tap, loop = false, now = 0, clip = a)
        p.react(tap, loop = false, now = 10, clip = b)
        p.frame(110)
        assertNull(p.confirmShown(a, tap, 0))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(b, tap, 0)?.reason)
    }

    // N16: the tokenless end is still silent.
    @Test fun n16TokenlessEndReturnsNull() {
        val (p, _) = playerWithIdle()
        p.react(anim(100, name = "tap"), loop = false, now = 0)
        assertNull(p.endReaction())
    }

    // N17: still freezes elapsed and resume continues from the same point, with no jump.
    @Test fun n17StillFreezesAndResumesWithoutJump() {
        val (p, _) = playerWithIdle()
        val tap = anim(500, 500, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        p.frame(450)
        p.still = true
        assertEquals(0, p.frame(450)!!.index)
        assertEquals(0, p.frame(5_000)!!.index)
        p.still = false
        val resumed = p.frame(5_001)!!
        assertEquals(0, resumed.index)
        assertEquals(50L, resumed.nextInMs)
        assertEquals(1, p.frame(5_051)!!.index)
        assertEquals(a, p.frame(5_551)!!.pending)
    }

    // N18: a pending last frame cannot be confirmed while still; it can after animations return.
    @Test fun n18PendingIsNotConfirmedDuringStill() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val a = clip()
        p.react(tap, loop = false, now = 0, clip = a)
        assertEquals(a, p.frame(100)!!.pending)
        p.still = true
        val stillFrame = p.frame(120)!!
        assertEquals(0, stillFrame.index)
        assertNull(stillFrame.pending)
        assertNull(p.confirmShown(a, tap, 0))
        p.still = false
        assertEquals(a, p.frame(130)!!.pending)
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(a, tap, 0)?.reason)
    }

    // N19: same token, different run generation is a different instance.
    @Test fun n19GenerationIsPartOfTheIdentity() {
        val (p, _) = playerWithIdle()
        val tap = anim(100, name = "tap")
        val old = clip("same", 1)
        val next = clip("same", 2)
        p.react(tap, loop = false, now = 0, clip = old)
        p.frame(100)
        assertNull(p.confirmShown(next, tap, 0))
        assertEquals(ClipEndReason.NATURAL, p.confirmShown(old, tap, 0)?.reason)
    }

    // N20: invalid fields never become an identity.
    @Test fun n20InvalidIdentitiesAreRejected() {
        assertNull(ActiveClip.of(null, 1))
        assertNull(ActiveClip.of("", 1))
        assertNull(ActiveClip.of("a", 0))
        assertNull(ActiveClip.of("a", -1))
        assertEquals("a", ActiveClip.of("a", 1)!!.clipToken)
    }

    // N21: tokenless still keeps today's timing, including dropping the reaction after its time.
    @Test fun n21TokenlessStillKeepsOldBehaviour() {
        val (p, idle) = playerWithIdle()
        val tap = anim(100, name = "tap")
        p.react(tap, loop = false, now = 0)
        p.still = true
        assertEquals(0, p.frame(50)!!.index)
        val base = p.frame(150)!!
        assertSame(idle, base.anim)
        assertNull(base.pending)
    }
}
