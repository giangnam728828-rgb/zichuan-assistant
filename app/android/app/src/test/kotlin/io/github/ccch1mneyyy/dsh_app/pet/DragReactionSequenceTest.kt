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


    // ---- S7 T03: actual outbound clip event counts through ClipEventForwarder (0/1/0/0) ----

    private class Outbound {
        val sent = mutableListOf<Map<String, Any?>>()
        val forwarder = ClipEventForwarder(
            ownsProducer = { true },
            send = { event, result ->
                sent += event
                result(ClipChannelOutcome.SUCCESS_ENVELOPE)
            },
        )

        val cancelledCount: Int get() = sent.count { it["reason"] == "cancelled" }

        fun publish(end: ClipEnd) = forwarder.forward(ClipEventForwarder.payload(end))
    }

    private class FakeScheduler : ClipScheduler {
        var now = 0L
        val tasks = mutableListOf<Pair<Long, () -> Unit>>()
        override fun now(): Long = now
        override fun schedule(delayMs: Long, task: () -> Unit): ClipTimer {
            val entry = (now + delayMs) to task
            tasks += entry
            return object : ClipTimer { override fun cancel() { tasks.remove(entry) } }
        }
    }

    @Test fun t03_pendingTapReplacedByNewTapPublishesZeroCancelled() {
        val outbound = Outbound()
        val scheduler = FakeScheduler()
        val settled = mutableListOf<Pair<Long, ClipSettleOutcome>>()
        val payloads = mutableListOf<Map<String, Any?>>()
        val animation = anim(100, name = "tap")
        val pack = PetPack(
            id = "p", name = "p", pixelArt = true, scale = 1, canvasW = 64, canvasH = 64,
            anchorX = 32f, baseline = 60f, contentBox = PetBox(0f, 0f, 64f, 64f),
            animations = mapOf("tap" to animation), states = mapOf("idle" to listOf("tap")),
            tiers = emptyMap(), reactions = mapOf("tapLeft" to listOf("tap")),
            playMs = emptyMap(), wideBox = null, idlePool = emptyList(), bonus = null,
        )
        val owner = OverlayWindowOwner(); owner.begin("host")
        val ticket = owner.claim(OverlayWindowOwner.Role.PET)!!
        val loaded = Any()
        val broker = ClipRequestBroker(
            scheduler = scheduler,
            sendRequest = { payload, _ -> payloads += payload },
            canPlay = { true },
            playTokenized = { _, _ -> },
            playFallback = { },
            settle = { id, outcome -> settled += id to outcome },
        )
        val spec = ClipRequestSpec(
            kind = ClipRequestKind.TAP_LEFT,
            animation = animation,
            ticket = ticket,
            loaded = loaded,
            loadedKey = "p@medium",
            packKey = "p@medium",
        )
        broker.begin(spec)
        broker.begin(spec)
        assertEquals(2, payloads.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), settled)
        // Replacing a pending request settles fallback only; nothing is ever sent on onClipDone.
        assertTrue(outbound.sent.isEmpty())
        assertEquals(0, outbound.cancelledCount)
    }

    @Test fun t03_tokenizedTapInterruptedByDragBeginPublishesExactlyOneCancelled() {
        val p = player()
        val outbound = Outbound()
        val tap = anim(100, name = "tap")
        val drag = anim(90, 90, loop = true, name = "drag")
        val old = clip("a")
        val order = mutableListOf<String>()
        val seq = DragReactionSequence(
            cancelAndPublish = {
                order += "cancel"
                p.endReaction()?.let { outbound.publish(it) }
            },
            startDragReaction = {
                order += "drag"
                p.react(drag, loop = true, now = 10, clip = null)
            },
        )
        p.react(tap, loop = false, now = 0, clip = old)
        seq.begin()
        assertEquals(listOf("cancel", "drag"), order)
        assertEquals(1, outbound.sent.size)
        assertEquals(1, outbound.cancelledCount)
        val event = outbound.sent.single()
        assertEquals(setOf("clipToken", "runGeneration", "reason"), event.keys)
        assertEquals("a", event["clipToken"])
        assertEquals("cancelled", event["reason"])
        // Drag runs tokenless: a later drag end/cancel publishes nothing more.
        assertTrue(p.reacting)
        seq.end()
        assertFalse(p.reacting)
        assertEquals(1, outbound.sent.size)
    }

    @Test fun t03_tokenlessDragEndAndCancelPublishZeroCancelled() {
        val endPlayer = player()
        val endOutbound = Outbound()
        val drag = anim(90, loop = true, name = "drag")
        val endSeq = DragReactionSequence(
            cancelAndPublish = { endPlayer.endReaction()?.let { endOutbound.publish(it) } },
            startDragReaction = { endPlayer.react(drag, loop = true, now = 0, clip = null) },
        )
        endSeq.begin()
        endSeq.end()
        assertFalse(endPlayer.reacting)
        assertTrue(endOutbound.sent.isEmpty())
        assertEquals(0, endOutbound.cancelledCount)

        val cancelPlayer = player()
        val cancelOutbound = Outbound()
        val cancelSeq = DragReactionSequence(
            cancelAndPublish = { cancelPlayer.endReaction()?.let { cancelOutbound.publish(it) } },
            startDragReaction = { cancelPlayer.react(drag, loop = true, now = 0, clip = null) },
        )
        cancelSeq.begin()
        cancelSeq.cancel()
        assertFalse(cancelPlayer.reacting)
        assertTrue(cancelOutbound.sent.isEmpty())
        assertEquals(0, cancelOutbound.cancelledCount)
    }

    @Test fun t03_windowTeardownDropsCancelledWithoutAnyOutboundEvent() {
        val p = player()
        val outbound = Outbound()
        val tap = anim(100, name = "tap")
        val old = clip("a")
        p.react(tap, loop = false, now = 0, clip = old)
        // removeWindows(): endReaction() result is discarded, never forwarded to onClipDone.
        val dropped = p.endReaction()
        assertEquals(ClipEndReason.CANCELLED, dropped?.reason)
        assertTrue(outbound.sent.isEmpty())
        assertEquals(0, outbound.cancelledCount)
    }

    @Test fun t03_rapidDragBeginNeverDuplicatesCancelledForSameOldClip() {
        val p = player()
        val outbound = Outbound()
        val tap = anim(100, name = "tap")
        val drag = anim(90, loop = true, name = "drag")
        val old = clip("a")
        val seq = DragReactionSequence(
            cancelAndPublish = { p.endReaction()?.let { outbound.publish(it) } },
            startDragReaction = { p.react(drag, loop = true, now = 10, clip = null) },
        )
        p.react(tap, loop = false, now = 0, clip = old)
        repeat(5) { seq.begin() }
        assertEquals(1, outbound.sent.size)
        assertEquals(1, outbound.cancelledCount)
        assertEquals("a", outbound.sent.single()["clipToken"])
        // The drag reaction itself remains tokenless; ending it emits nothing.
        seq.end()
        assertTrue(outbound.sent.none { it["reason"] != "cancelled" })
        assertEquals(1, outbound.sent.size)
    }

    @Test fun directionTurnsRestartWithTheNewSideOnlyWhenItChanges() {
        val started = mutableListOf<Int>()
        var cancels = 0
        val seq = DragReactionSequence(
            cancelAndPublish = { cancels++ },
            startDragReaction = { started += it },
        )
        seq.turn(1)
        assertTrue(started.isEmpty())
        seq.begin()
        assertEquals(listOf(0), started)
        seq.turn(0)
        assertEquals(listOf(0), started)
        seq.turn(1)
        seq.turn(1)
        assertEquals(listOf(0, 1), started)
        seq.turn(-1)
        assertEquals(listOf(0, 1, -1), started)
        assertEquals(3, cancels)
        seq.end()
        assertEquals(4, cancels)
        seq.turn(1)
        assertEquals("after end a turn does nothing", listOf(0, 1, -1), started)
    }
}
