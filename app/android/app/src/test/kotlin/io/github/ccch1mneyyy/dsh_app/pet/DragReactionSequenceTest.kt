package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** R5: drag order and event counts, using the real PetPlayer (drag itself stays tokenless). */
class DragReactionSequenceTest {
    private fun anim(vararg ms: Int, loop: Boolean = false, name: String = "a") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        ms.mapIndexed { i, m -> PetFrame(i, m) }, loop,
    )

    private fun clip(token: String) = ActiveClip.of(token, 1)!!

    private fun player(): PetPlayer = PetPlayer(Random(2)).apply {
        setState(anim(100, loop = true, name = "idle"), emptyList(), null, 0)
    }

    @Test fun beginCancelsOldClipBeforeStartingDrag() {
        val p = player()
        val tap = anim(100, name = "tap")
        val drag = anim(90, 90, loop = true, name = "drag")
        val old = clip("a")
        val order = mutableListOf<String>()
        val ends = mutableListOf<ClipEnd>()
        val seq = DragReactionSequence(
            cancelAndPublish = { order += "cancel"; p.endReaction()?.let(ends::add) },
            startDragReaction = { order += "drag"; p.react(drag, loop = true, now = 10, clip = null) },
        )
        p.react(tap, loop = false, now = 0, clip = old)
        seq.begin()
        assertEquals(listOf("cancel", "drag"), order)
        assertEquals(listOf(ClipEnd(old, ClipEndReason.CANCELLED)), ends)
        assertTrue(p.reacting)
    }

    @Test fun beginWithNoOldClipPublishesNothing() {
        val p = player()
        val drag = anim(90, loop = true, name = "drag")
        val ends = mutableListOf<ClipEnd>()
        val seq = DragReactionSequence(
            cancelAndPublish = { p.endReaction()?.let(ends::add) },
            startDragReaction = { p.react(drag, loop = true, now = 0, clip = null) },
        )
        seq.begin()
        assertTrue(ends.isEmpty())
        assertTrue(p.reacting)
    }

    @Test fun endRunsOnceAndTokenlessDragPublishesNothing() {
        val p = player()
        val drag = anim(90, loop = true, name = "drag")
        val ends = mutableListOf<ClipEnd>()
        var cancels = 0
        val seq = DragReactionSequence(
            cancelAndPublish = { cancels++; p.endReaction()?.let(ends::add) },
            startDragReaction = { p.react(drag, loop = true, now = 0, clip = null) },
        )
        seq.begin()
        seq.end()
        assertEquals(2, cancels)
        assertTrue(ends.isEmpty())
        assertFalse(p.reacting)
    }

    @Test fun cancelRunsOnceAndTokenlessDragPublishesNothing() {
        val p = player()
        val drag = anim(90, loop = true, name = "drag")
        val ends = mutableListOf<ClipEnd>()
        var cancels = 0
        val seq = DragReactionSequence(
            cancelAndPublish = { cancels++; p.endReaction()?.let(ends::add) },
            startDragReaction = { p.react(drag, loop = true, now = 0, clip = null) },
        )
        seq.begin()
        seq.cancel()
        assertEquals(2, cancels)
        assertTrue(ends.isEmpty())
        assertFalse(p.reacting)
    }

    @Test fun rapidBeginDoesNotRepeatCancelled() {
        val p = player()
        val tap = anim(100, name = "tap")
        val drag = anim(90, loop = true, name = "drag")
        val old = clip("a")
        val ends = mutableListOf<ClipEnd>()
        val order = mutableListOf<String>()
        val seq = DragReactionSequence(
            cancelAndPublish = { order += "cancel"; p.endReaction()?.let(ends::add) },
            startDragReaction = { order += "drag"; p.react(drag, loop = true, now = 10, clip = null) },
        )
        p.react(tap, loop = false, now = 0, clip = old)
        seq.begin()
        seq.begin()
        assertEquals(listOf("cancel", "drag", "cancel", "drag"), order)
        assertEquals(listOf(ClipEnd(old, ClipEndReason.CANCELLED)), ends)
    }

    @Test fun teardownDropsCancelledWithoutPublishing() {
        val p = player()
        val tap = anim(100, name = "tap")
        val old = clip("a")
        val published = mutableListOf<ClipEnd>()
        p.react(tap, loop = false, now = 0, clip = old)
        val dropped = p.endReaction()
        assertEquals(ClipEndReason.CANCELLED, dropped?.reason)
        assertTrue(published.isEmpty())
    }
}
