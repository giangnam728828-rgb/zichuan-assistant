package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** S7 T04/T05/T07: Companion takeover commit boundary, fixed order and failure protection. */
class S7CompanionTakeoverTest {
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

    private inner class Harness(
        var geometry: String? = "geometry",
        var throwOnCreate: RuntimeException? = null,
    ) {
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
        val idle: PetAnimation = pack.animations["idle"]!!
        val tap: PetAnimation = pack.animations["tap"]!!
        val player = PetPlayer(Random(2)).apply { setState(idle, emptyList(), null, 0) }
        val owner = OverlayWindowOwner().apply { begin("host") }
        val ticket = owner.claim(OverlayWindowOwner.Role.PET)!!
        val loaded = Any()
        var canPlay = true
        val broker = ClipRequestBroker(
            scheduler = scheduler,
            sendRequest = { payload, reply ->
                payloads += payload
                callbacks += reply
            },
            canPlay = { canPlay },
            playTokenized = { snapshot, clip -> tokenized += snapshot to clip },
            playFallback = { snapshot -> fallbacks += snapshot },
            settle = { id, outcome -> settled += id to outcome },
        )

        val order = mutableListOf<String>()
        var loopRunning = true
        var companionView: String? = null
        val statusSnapshots = mutableListOf<Boolean>()
        var clipResets = 0
        var droppedReason: ClipEndReason? = null
        var createAttempts = 0
        val windowEpoch = WindowEpoch()
        val companionFence = CompanionCallbackFence()

        init {
            player.react(tap, loop = false, now = 0, clip = ActiveClip.of("old", 1)!!)
        }

        fun beginPending() {
            val snapshot = broker.begin(
                ClipRequestSpec(
                    kind = ClipRequestKind.TAP_LEFT,
                    animation = tap,
                    ticket = ticket,
                    loaded = loaded,
                    loadedKey = "p@medium",
                    packKey = "p@medium",
                    windowEpoch = windowEpoch.value,
                ),
            )
            requireNotNull(snapshot)
        }

        fun takeover(): CompanionTakeover<String, String> = CompanionTakeover(
            active = { companionView != null },
            computeGeometry = { geometry },
            createRenderer = { g ->
                createAttempts++
                throwOnCreate?.let { throw it }
                "renderer:$g"
            },
            stopLoop = {
                order += "stopLoop"
                loopRunning = false
            },
            resetBroker = {
                order += "resetBroker"
                broker.reset("companion")
            },
            discardEndReaction = {
                order += "endReaction"
                // Production drops the returned end; it is never forwarded to onClipDone.
                droppedReason = player.endReaction()?.reason
            },
            resetClips = {
                order += "clips.reset"
                clipResets++
            },
            attachAndStart = { g, renderer ->
                order += "attach"
                companionFence.advance()
                companionView = "$renderer@$g"
            },
            publishStatus = {
                order += "publishStatus"
                statusSnapshots += (companionView != null)
            },
        )
    }

    private fun grant(token: String = "ov-1-1", generation: Long = 2L) =
        ClipRequestReply.Success(mapOf("accept" to true, "clipToken" to token, "runGeneration" to generation))

    @Test
    fun t04_successfulTakeoverRunsFixedOrderAndClearsPendingWithoutCancelledOrFallbackPlay() {
        val h = Harness()
        h.beginPending()
        assertEquals(1, h.payloads.size)
        assertEquals(1, h.scheduler.pendingCount)
        val oldReply = h.callbacks.single()
        assertTrue(h.player.reacting)

        val result = h.takeover().takeOver()
        assertTrue(result is CompanionTakeoverResult.Committed)
        assertEquals("renderer:geometry", (result as CompanionTakeoverResult.Committed).renderer)

        assertEquals(
            listOf("stopLoop", "resetBroker", "endReaction", "clips.reset", "attach", "publishStatus"),
            h.order,
        )
        // publishStatus observes the committed Companion state, not the pre-assignment state.
        assertEquals(listOf(true), h.statusSnapshots)
        assertEquals("renderer:geometry@geometry", h.companionView)

        // Pending cleared: timer cancelled, settled FALLBACK exactly once, no tokenized/tokenless play.
        assertEquals(BrokerPhase.RESOLVED, h.broker.phase)
        assertNull(h.broker.pending)
        assertEquals(0, h.scheduler.pendingCount)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), h.settled)
        assertEquals(0, h.tokenized.size)
        assertEquals(0, h.fallbacks.size)

        // Old tokenized reaction ended but its CANCELLED end was dropped: zero outbound events.
        assertEquals(ClipEndReason.CANCELLED, h.droppedReason)
        assertFalse(h.player.reacting)
        assertTrue(h.sentEvents.isEmpty())
        assertFalse(h.loopRunning)
        assertEquals(1, h.clipResets)
        assertEquals(0L, h.windowEpoch.value)
        assertEquals(1L, h.companionFence.currentEpoch)

        // Late grant and old timeout cannot revive the cleared request or emit another settle.
        oldReply(grant("ov-old", 1))
        h.scheduler.advance(1000)
        assertEquals(0, h.tokenized.size)
        assertEquals(0, h.fallbacks.size)
        assertEquals(1, h.settled.size)
        assertTrue(h.sentEvents.isEmpty())
        assertEquals(1L, h.broker.nextRequestId)

        // A second start while active is a no-op: no repeated takeover, settle or event.
        val second = h.takeover().takeOver()
        assertTrue(second is CompanionTakeoverResult.Unavailable)
        assertEquals(6, h.order.size)
        assertEquals(1, h.settled.size)
        assertTrue(h.sentEvents.isEmpty())
    }

    @Test
    fun t05_geometryNullDoesNotTouchBrokerPlayerLoopOrCompanion() {
        val h = Harness(geometry = null)
        h.beginPending()
        val reply = h.callbacks.single()

        val result = h.takeover().takeOver()
        assertTrue(result is CompanionTakeoverResult.Unavailable)
        assertEquals(0, h.createAttempts)

        // Nothing was committed and the pre-existing clip / pending request continue untouched.
        assertTrue(h.order.isEmpty())
        assertTrue(h.loopRunning)
        assertTrue(h.player.reacting)
        assertNull(h.droppedReason)
        assertNull(h.companionView)
        assertTrue(h.statusSnapshots.isEmpty())
        assertTrue(h.settled.isEmpty())
        assertEquals(0, h.clipResets)
        assertEquals(BrokerPhase.PENDING, h.broker.phase)
        assertEquals(1L, h.broker.pending!!.requestId)
        assertEquals(1, h.scheduler.pendingCount)
        assertTrue(h.sentEvents.isEmpty())
        assertEquals(0L, h.companionFence.currentEpoch)
        assertEquals(0L, h.windowEpoch.value)

        // The pending request can still finish normally after the failed start attempt.
        reply(grant("ov-pending", 2))
        assertEquals(1, h.tokenized.size)
        assertEquals("ov-pending", h.tokenized.single().second.clipToken)
    }

    @Test
    fun t05_rendererConstructionThrowsLeavesEverythingIntact() {
        val h = Harness(throwOnCreate = IllegalStateException("webview unavailable"))
        h.beginPending()
        val oldReply = h.callbacks.single()

        val result = h.takeover().takeOver()
        assertTrue(result is CompanionTakeoverResult.Failed)
        assertEquals(IllegalStateException::class.java, (result as CompanionTakeoverResult.Failed).error.javaClass)
        assertEquals(1, h.createAttempts)

        assertTrue(h.order.isEmpty())
        assertTrue(h.loopRunning)
        assertTrue(h.player.reacting)
        assertNull(h.droppedReason)
        assertNull(h.companionView)
        assertTrue(h.statusSnapshots.isEmpty())
        assertTrue(h.settled.isEmpty())
        assertEquals(0, h.clipResets)
        assertEquals(BrokerPhase.PENDING, h.broker.phase)
        assertEquals(1L, h.broker.pending!!.requestId)
        assertEquals(1, h.scheduler.pendingCount)
        assertTrue(h.sentEvents.isEmpty())
        assertEquals(0L, h.companionFence.currentEpoch)
        assertEquals(0L, h.windowEpoch.value)

        // The pending request still resolves normally (the failed start did not reset it).
        oldReply(grant("ov-ok", 3))
        assertEquals(1, h.tokenized.size)
        assertEquals("ov-ok", h.tokenized.single().second.clipToken)
    }

    @Test
    fun t07_takeoverFencesOldRendererCallbacksAndKeepsEpochsSeparate() {
        val h = Harness()
        val oldCaptured = h.companionFence.currentEpoch
        h.beginPending()
        h.takeover().takeOver()
        val newCaptured = h.companionFence.currentEpoch

        // The takeover advanced the Companion renderer fence only; windowEpoch is untouched.
        assertTrue(newCaptured > oldCaptured)
        assertEquals(0L, h.windowEpoch.value)
        assertEquals(1L, newCaptured)
        assertFalse(h.companionFence.isCurrent(oldCaptured, sameView = true, ticketAlive = true))
        assertTrue(h.companionFence.isCurrent(newCaptured, sameView = true, ticketAlive = true))
        assertFalse(h.companionFence.isCurrent(newCaptured, sameView = false, ticketAlive = true))
        assertFalse(h.companionFence.isCurrent(newCaptured, sameView = true, ticketAlive = false))

        // A post-takeover failure stops the renderer and fences its callbacks too.
        h.companionFence.advance()
        assertFalse(h.companionFence.isCurrent(newCaptured, sameView = true, ticketAlive = true))
        assertEquals(0L, h.windowEpoch.value)

        // Old timeout and old reply stay inert after the takeover.
        h.scheduler.advance(500)
        assertEquals(1, h.settled.size)
        assertEquals(0, h.tokenized.size)
        assertEquals(0, h.fallbacks.size)
        assertTrue(h.sentEvents.isEmpty())
    }
}
