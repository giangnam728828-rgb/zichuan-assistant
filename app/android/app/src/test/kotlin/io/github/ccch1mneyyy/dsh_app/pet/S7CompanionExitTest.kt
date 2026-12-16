package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** S7 T06/T08/T09: Companion exit, new clip identity, repeated operations and boundaries. */
class S7CompanionExitTest {
    private class FakeScheduler : ClipScheduler {
        var now = 0L
        private val tasks = mutableListOf<Pair<Long, () -> Unit>>()
        override fun now(): Long = now
        override fun schedule(delayMs: Long, task: () -> Unit): ClipTimer {
            val entry = (now + delayMs) to task
            tasks += entry
            return object : ClipTimer { override fun cancel() { tasks.remove(entry) } }
        }
        fun advance(ms: Long) {
            now += ms
            val due = tasks.filter { it.first <= now }
            tasks.removeAll(due)
            due.forEach { it.second() }
        }
        val pendingCount: Int get() = tasks.size
    }

    private fun anim(name: String, ms: Int = 100, loop: Boolean = false) = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        listOf(PetFrame(0, ms)), loop,
    )

    private inner class Harness {
        val scheduler = FakeScheduler()
        val payloads = mutableListOf<Map<String, Any?>>()
        val callbacks = mutableListOf<(ClipRequestReply) -> Unit>()
        val tokenized = mutableListOf<Pair<PendingClipRequest, ActiveClip>>()
        val fallbacks = mutableListOf<PendingClipRequest>()
        val settled = mutableListOf<Pair<Long, ClipSettleOutcome>>()
        val sentEvents = mutableListOf<Map<String, Any?>>()
        val forwarder = ClipEventForwarder(
            ownsProducer = { true },
            send = { event, result ->
                sentEvents += event
                result(ClipChannelOutcome.SUCCESS_ENVELOPE)
            },
        )
        val pack: PetPack = PetPack(
            id = "p", name = "p", pixelArt = true, scale = 1, canvasW = 64, canvasH = 64,
            anchorX = 32f, baseline = 60f, contentBox = PetBox(0f, 0f, 64f, 64f),
            animations = mapOf("idle" to anim("idle", loop = true), "tap" to anim("tap")),
            states = mapOf("idle" to listOf("idle")),
            tiers = emptyMap(), reactions = mapOf("tapLeft" to listOf("tap")),
            playMs = emptyMap(), wideBox = null, idlePool = emptyList(), bonus = null,
        )
        val idle = pack.animations["idle"]!!
        val tap = pack.animations["tap"]!!
        val player = PetPlayer(Random(2)).apply { setState(idle, emptyList(), null, 0) }
        val owner = OverlayWindowOwner().apply { begin("host") }
        val ticket = owner.claim(OverlayWindowOwner.Role.PET)!!
        val loaded = Any()
        val broker = ClipRequestBroker(
            scheduler = scheduler,
            sendRequest = { payload, reply ->
                payloads += payload
                callbacks += reply
            },
            canPlay = { true },
            playTokenized = { snapshot, clip -> tokenized += snapshot to clip },
            playFallback = { snapshot -> fallbacks += snapshot },
            settle = { id, outcome -> settled += id to outcome },
        )
        val windowEpoch = WindowEpoch()
        val fence = CompanionCallbackFence()
        var companionView: String? = null
        var loopRunning = true
        var clipResets = 0
        val order = mutableListOf<String>()

        fun spec() = ClipRequestSpec(
            kind = ClipRequestKind.TAP_LEFT,
            animation = tap,
            ticket = ticket,
            loaded = loaded,
            loadedKey = "p@medium",
            packKey = "p@medium",
            windowEpoch = windowEpoch.value,
        )

        fun beginPending(): PendingClipRequest = requireNotNull(broker.begin(spec()))

        fun takeover(): CompanionTakeover<String, String> = CompanionTakeover(
            active = { companionView != null },
            computeGeometry = { "geometry" },
            createRenderer = { "renderer" },
            stopLoop = { order += "stopLoop"; loopRunning = false },
            resetBroker = { order += "resetBroker"; broker.reset("companion") },
            discardEndReaction = { order += "endReaction"; player.endReaction() },
            resetClips = { order += "clips.reset"; clipResets++ },
            attachAndStart = { _, renderer ->
                order += "attach"
                fence.advance()
                companionView = renderer
            },
            publishStatus = { order += "publishStatus" },
        )

        /** Mirrors stopCompanion's active guard and Companion fence; pixel state is base idle. */
        fun exitCompanion(): Boolean {
            if (companionView == null) return false
            companionView = null
            fence.advance()
            return true
        }
    }

    private fun grant(token: String, generation: Long = 2L) =
        ClipRequestReply.Success(mapOf("accept" to true, "clipToken" to token, "runGeneration" to generation))

    @Test
    fun t06_companionExitDoesNotRestoreOldClipAndNewTapUsesNewRequestAndToken() {
        val h = Harness()
        // Pre-takeover: tokenized clip playing and pending request.
        h.player.react(h.tap, false, 0, ActiveClip.of("old-token", 1)!!)
        h.beginPending()
        val oldReply = h.callbacks.single()
        assertEquals(1L, h.broker.pending!!.requestId)
        val oldCapturedEpoch = h.fence.currentEpoch

        assertTrue(h.takeover().takeOver() is CompanionTakeoverResult.Committed)
        assertTrue(h.companionView != null)
        assertEquals(1, h.settled.size)
        assertFalse(h.player.reacting)
        // The old clip is gone; the player fell back to the base state, not the old animation.
        assertSame(h.idle, h.player.frame(999)!!.anim)
        assertNull(h.player.frame(999)!!.pending)

        // Companion exits: fence advances, pixel path shows base state, old clip is never written back.
        val newCapturedEpoch = h.fence.currentEpoch
        assertTrue(h.exitCompanion())
        assertNull(h.companionView)
        assertNotEquals(newCapturedEpoch, h.fence.currentEpoch)
        assertFalse(h.fence.isCurrent(oldCapturedEpoch, true, true))
        assertFalse(h.fence.isCurrent(newCapturedEpoch, true, true))
        assertFalse(h.player.reacting)
        assertSame(h.idle, h.player.frame(1200)!!.anim)
        assertNull(h.player.frame(1200)!!.pending)
        assertEquals("companion start/stop never advances windowEpoch", 0L, h.windowEpoch.value)
        assertTrue(h.sentEvents.isEmpty())
        // Repeated exit is a no-op: no new fence/events/settle.
        assertFalse(h.exitCompanion())
        assertEquals(1, h.settled.size)

        // New tap after exit starts a new request with a new requestId.
        val fresh = h.beginPending()
        assertEquals(2L, fresh.requestId)
        assertEquals(listOf(1L, 2L), h.payloads.map { it["requestId"] })
        // Old request reply arrives late and cannot affect the new pending request.
        oldReply(grant("old-token", 1))
        assertEquals(0, h.tokenized.size)
        assertEquals(2L, h.broker.pending!!.requestId)
        // New Grant carries a new clip identity and plays.
        h.callbacks.last()(grant("ov-new", 7))
        assertEquals(1, h.tokenized.size)
        val played = h.tokenized.single()
        assertEquals(2L, played.first.requestId)
        assertEquals("ov-new", played.second.clipToken)
        assertEquals(7L, played.second.runGeneration)
        assertNotEquals("old-token", played.second.clipToken)
        assertEquals(
            listOf(1L to ClipSettleOutcome.FALLBACK, 2L to ClipSettleOutcome.STARTED),
            h.settled,
        )
        assertEquals(0L, h.windowEpoch.value)
        assertTrue(h.sentEvents.isEmpty())
    }

    @Test
    fun t08_repeatedResetAndRepeatedStartAreIdempotent() {
        val h = Harness()
        h.player.react(h.tap, false, 0, ActiveClip.of("old", 1)!!)
        h.beginPending()
        val reply = h.callbacks.single()

        // Repeated broker reset settles FALLBACK at most once, cancels timer, plays nothing.
        h.broker.reset("companion")
        h.broker.reset("companion")
        h.broker.reset("removeWindows")
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), h.settled)
        assertEquals(0, h.scheduler.pendingCount)
        assertEquals(0, h.fallbacks.size)
        assertEquals(0, h.tokenized.size)
        reply(grant("old", 1))
        assertEquals(0, h.tokenized.size)
        assertEquals(1, h.settled.size)

        // Start takeover; a repeated start request while active does nothing.
        assertTrue(h.takeover().takeOver() is CompanionTakeoverResult.Committed)
        val orderAfterFirst = h.order.toList()
        val settledAfterFirst = h.settled.size
        val resetsAfterFirst = h.clipResets
        val second = h.takeover().takeOver()
        assertTrue(second is CompanionTakeoverResult.Unavailable)
        assertEquals(orderAfterFirst, h.order)
        assertEquals(settledAfterFirst, h.settled.size)
        assertEquals(resetsAfterFirst, h.clipResets)
        assertTrue(h.sentEvents.isEmpty())
        // requestId is never reset by broker reset or takeover.
        assertEquals(1L, h.broker.nextRequestId)
        h.companionView = null // allow a future tap in this harness
        val next = h.beginPending()
        assertEquals(2L, next.requestId)
    }

    @Test
    fun t08_oldRendererCallbackAndOldReplyAfterStopCannotAffectNewRequest() {
        val h = Harness()
        h.beginPending()
        val oldReply = h.callbacks.single()
        val oldRendererEpoch = h.fence.currentEpoch
        h.takeover().takeOver()
        val activeRendererEpoch = h.fence.currentEpoch
        assertTrue(h.fence.isCurrent(activeRendererEpoch, true, true))

        // Stop fences the active renderer callback; old renderer was already fenced by takeover.
        assertTrue(h.exitCompanion())
        assertFalse(h.fence.isCurrent(activeRendererEpoch, true, true))
        assertFalse(h.fence.isCurrent(oldRendererEpoch, true, true))

        // Late reply, old timeout, and late renderer failure all leave the state untouched.
        oldReply(grant("old", 1))
        h.scheduler.advance(1000)
        assertEquals(1, h.settled.size)
        assertEquals(0, h.tokenized.size)
        assertEquals(0, h.fallbacks.size)
        assertTrue(h.sentEvents.isEmpty())

        // A new request after stop works normally and is the only one that can play.
        val fresh = h.beginPending()
        assertEquals(2L, fresh.requestId)
        h.callbacks.last()(grant("ov-fresh", 9))
        assertEquals(1, h.tokenized.size)
        assertEquals("ov-fresh", h.tokenized.single().second.clipToken)
        assertEquals(2L, h.tokenized.single().first.requestId)
        assertEquals(0L, h.windowEpoch.value)
    }

    @Test
    fun t09_boundariesAndRepeatedExecutionStayMonotonic() {
        val epoch = WindowEpoch(Long.MAX_VALUE - 1)
        assertEquals(Long.MAX_VALUE - 1, epoch.value)
        assertEquals(Long.MAX_VALUE, epoch.advance())
        assertTrue(epoch.terminal)
        // Extended values never wrap or become reusable.
        repeat(10) { assertEquals(Long.MAX_VALUE, epoch.advance()) }
        assertEquals(Long.MAX_VALUE, epoch.value)

        val h = Harness()
        h.beginPending()
        val reply = h.callbacks.single()
        // Repeated reset is idempotent and never plays; requestId continues afterwards.
        repeat(3) { h.broker.reset("repeat") }
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), h.settled)
        reply(grant("late", 1))
        assertEquals(0, h.tokenized.size)
        assertEquals(0, h.fallbacks.size)
        h.scheduler.advance(1000)
        assertEquals(1, h.settled.size)
        assertEquals(1L, h.broker.nextRequestId)

        // Companion start/exit keeps windowEpoch as a separate identity.
        assertTrue(h.takeover().takeOver() is CompanionTakeoverResult.Committed)
        assertTrue(h.exitCompanion())
        assertFalse(h.exitCompanion())
        assertEquals(0L, h.windowEpoch.value)
        assertTrue(h.fence.currentEpoch > 0L)
        assertTrue(h.sentEvents.isEmpty())
        assertEquals(1, h.settled.size)
    }
}
