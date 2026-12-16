package io.github.ccch1mneyyy.dsh_app.pet

import io.flutter.plugin.common.StandardMethodCodec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** S6.1 B01–B12: pure-Kotlin broker state machine, scheduler and MAX/reset boundaries. */
class ClipRequestBrokerTest {
    private class FakeScheduler : ClipScheduler {
        var now = 0L
        private var serial = 0L
        private val tasks = mutableListOf<Pair<Long, Pair<Long, () -> Unit>>>()

        override fun now(): Long = now

        override fun schedule(delayMs: Long, task: () -> Unit): ClipTimer {
            val id = ++serial
            val entry = (now + delayMs) to (id to task)
            tasks.add(entry)
            return object : ClipTimer {
                override fun cancel() {
                    tasks.remove(entry)
                }
            }
        }

        fun advance(ms: Long) {
            now += ms
            while (true) {
                val due = tasks.filter { it.first <= now }.minByOrNull { it.first } ?: break
                tasks.remove(due)
                due.second.second()
            }
        }

        val pendingCount: Int get() = tasks.size
    }

    private class Host {
        var canPlay = true
        val payloads = mutableListOf<Map<String, Any?>>()
        val callbacks = mutableListOf<(ClipRequestReply) -> Unit>()
        val tokenized = mutableListOf<Pair<PendingClipRequest, ActiveClip>>()
        val fallbacks = mutableListOf<PendingClipRequest>()
        val settled = mutableListOf<Pair<Long, ClipSettleOutcome>>()
        val diagnostics = mutableListOf<String>()
        val order = mutableListOf<String>()
        var publishCount = 0
        var sendThrows: Exception? = null
        var ownsProducer = true

        fun broker(scheduler: FakeScheduler, initialId: Long = 0L): ClipRequestBroker =
            ClipRequestBroker(
                scheduler = scheduler,
                sendRequest = { payload, reply ->
                    order += "send"
                    sendThrows?.let { throw it }
                    payloads += payload
                    callbacks += reply
                },
                canPlay = { canPlay },
                playTokenized = { snapshot, clip ->
                    order += "tokenized"
                    tokenized += snapshot to clip
                },
                playFallback = { snapshot ->
                    order += "fallback"
                    fallbacks += snapshot
                },
                publishStatus = { publishCount++; order += "publish" },
                settle = { id, outcome -> settled += id to outcome },
                ownsProducer = { ownsProducer },
                diagnose = { diagnostics += it },
                initialRequestId = initialId,
            )
    }

    private fun anim(name: String = "react-left", totalMs: Int = 2000): PetAnimation = PetAnimation(
        name = name,
        sheet = "sheet.png",
        frameW = 64,
        frameH = 64,
        cols = 1,
        box = PetBox(0f, 0f, 64f, 64f),
        frames = listOf(PetFrame(0, totalMs)),
        loop = false,
    )

    private fun ticket(): OverlayWindowOwner.Ticket {
        val owner = OverlayWindowOwner()
        owner.begin("host")
        return owner.claim(OverlayWindowOwner.Role.PET)!!
    }

    private fun spec(
        animation: PetAnimation = anim(),
        kind: ClipRequestKind = ClipRequestKind.TAP_LEFT,
        loaded: Any = Any(),
        packKey: String = "pet@medium",
        loadedKey: String = "pet@medium",
        ticket: OverlayWindowOwner.Ticket = ticket(),
    ) = ClipRequestSpec(
        kind = kind,
        animation = animation,
        ticket = ticket,
        loaded = loaded,
        loadedKey = loadedKey,
        packKey = packKey,
    )

    private fun grant(
        token: String = "ov-1-1",
        generation: Any = 2L,
    ): Map<String, Any?> = linkedMapOf("accept" to true, "clipToken" to token, "runGeneration" to generation)

    @Test
    fun b01_beginSendsExactFourKeyRequestAndCodecRoundTrips() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val animation = anim("react-right", 1999)
        val selected = spec(animation = animation, kind = ClipRequestKind.TAP_RIGHT)

        val pending = broker.begin(selected)
        assertNotNull(pending)
        assertEquals(BrokerPhase.PENDING, broker.phase)
        assertEquals(1L, pending!!.requestId)
        assertEquals(1, host.payloads.size)
        val payload = host.payloads.single()
        assertEquals(setOf("requestId", "kind", "animation", "durationMs"), payload.keys)
        assertEquals(1L, payload["requestId"])
        assertEquals("tapRight", payload["kind"])
        assertEquals("react-right", payload["animation"])
        assertEquals(1999L, payload["durationMs"])
        assertSame(animation, pending.animation)
        assertEquals(animation.totalMs, pending.durationMs)

        val decoded = StandardMethodCodec.INSTANCE.decodeEnvelope(
            StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(payload).also { it.rewind() },
        ) as Map<*, *>
        assertEquals(payload, decoded)
    }

    @Test
    fun b01_invalidAnimationSpecIsNotSent() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        assertNull(broker.begin(spec(animation = anim(" ", 2000))))
        assertNull(broker.begin(spec(animation = anim("x".repeat(129), 2000))))
        assertNull(broker.begin(spec(animation = anim("react-left", 0))))
        assertNull(broker.begin(spec(animation = anim("react-left", 600001))))
        assertEquals(0, host.payloads.size)
        assertEquals(0, host.settled.size)
    }

    @Test
    fun b02_validGrantPlaysOriginalAnimationPublishesAndSettlesStartedOnce() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val animation = anim()
        val pending = broker.begin(spec(animation = animation))!!
        host.callbacks.last()(ClipRequestReply.Success(grant("ov-2-3", 7)))

        assertEquals(1, host.tokenized.size)
        assertSame(pending, host.tokenized.single().first)
        assertSame(animation, host.tokenized.single().first.animation)
        assertEquals("ov-2-3", host.tokenized.single().second.clipToken)
        assertEquals(7L, host.tokenized.single().second.runGeneration)
        assertEquals(1, host.publishCount)
        assertEquals(listOf(1L to ClipSettleOutcome.STARTED), host.settled)
        assertEquals(listOf("send", "tokenized", "publish"), host.order)
        assertEquals(BrokerPhase.RESOLVED, broker.phase)
        assertEquals("grant must cancel the timeout", 0, scheduler.pendingCount)
    }

    @Test
    fun b02_invalidGrantVariantsFallbackWithoutTokenizedPlay() {
        val cases = listOf<Any?>(
            mapOf("accept" to true, "clipToken" to "ov-1-1"),
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 2L, "extra" to 1),
            mapOf("accept" to true, "clipToken" to " ", "runGeneration" to 2L),
            mapOf("accept" to true, "clipToken" to "\u00a0", "runGeneration" to 2L),
            mapOf("accept" to true, "clipToken" to "x".repeat(257), "runGeneration" to 2L),
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 0),
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to -1),
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 2.0),
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to "2"),
            null,
            "not a map",
        )
        for (value in cases) {
            val scheduler = FakeScheduler()
            val host = Host()
            val broker = host.broker(scheduler)
            val pending = broker.begin(spec())!!
            host.callbacks.last()(ClipRequestReply.Success(value))
            assertEquals("invalid grant must not play tokenized: $value", 0, host.tokenized.size)
            assertEquals("once: $value", listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
            assertEquals("fallback once: $value", 1, host.fallbacks.size)
            assertSame(pending.animation, host.fallbacks.single().animation)
            assertEquals(BrokerPhase.RESOLVED, broker.phase)
        }
    }

    @Test
    fun b02_integerEncodingsAcceptedAndGenerationBoundary() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        host.callbacks.last()(ClipRequestReply.Success(grant("ov-1-1", 2)))
        assertEquals(1, host.tokenized.size)

        val scheduler2 = FakeScheduler()
        val host2 = Host()
        val broker2 = host2.broker(scheduler2)
        broker2.begin(spec())
        host2.callbacks.last()(ClipRequestReply.Success(grant("ov-1-1", Long.MAX_VALUE)))
        assertEquals(1, host2.tokenized.size)
        assertEquals(Long.MAX_VALUE, host2.tokenized.single().second.runGeneration)
    }

    @Test
    fun b03_rejectIsExactSingleKeyOnly() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        host.callbacks.last()(ClipRequestReply.Success(mapOf("accept" to false)))
        assertEquals(0, host.tokenized.size)
        assertEquals(1, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)

        val hostExtra = Host()
        val brokerExtra = hostExtra.broker(FakeScheduler())
        brokerExtra.begin(spec())
        hostExtra.callbacks.last()(
            ClipRequestReply.Success(mapOf("accept" to false, "reason" to "no")),
        )
        assertEquals(0, hostExtra.tokenized.size)
        assertEquals(1, hostExtra.fallbacks.size)
        assertTrue(hostExtra.diagnostics.any { it == "clip_fallback:reject_shape" })
    }

    @Test
    fun b07_lateGrantAfterTimeoutIsIgnored() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        val reply = host.callbacks.single()
        scheduler.advance(150)
        assertEquals(1, host.fallbacks.size)
        assertEquals(1, host.settled.size)

        reply(ClipRequestReply.Success(grant()))
        assertEquals(0, host.tokenized.size)
        assertEquals(1, host.settled.size)
        assertTrue(host.diagnostics.any { it.startsWith("clip_reply_late:") })
    }

    @Test
    fun b08_duplicateGrantIsIdempotent() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        val reply = host.callbacks.single()
        reply(ClipRequestReply.Success(grant()))
        reply(ClipRequestReply.Success(grant()))
        assertEquals(1, host.tokenized.size)
        assertEquals(1, host.publishCount)
        assertEquals(1, host.settled.size)
    }

    @Test
    fun b09_oldRequestReplyCannotPolluteNewPending() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val firstAnim = anim("left")
        val secondAnim = anim("right")
        broker.begin(spec(animation = firstAnim))
        val oldReply = host.callbacks[0]
        val second = broker.begin(spec(animation = secondAnim))!!
        assertEquals(2L, second.requestId)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)

        oldReply(ClipRequestReply.Success(grant("ov-old", 1)))
        assertEquals(0, host.tokenized.size)
        assertEquals(BrokerPhase.PENDING, broker.phase)
        assertEquals(2L, broker.pending!!.requestId)

        host.callbacks[1](ClipRequestReply.Success(grant("ov-new", 2)))
        assertEquals(1, host.tokenized.size)
        assertSame(secondAnim, host.tokenized.single().first.animation)
        assertEquals("ov-new", host.tokenized.single().second.clipToken)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK, 2L to ClipSettleOutcome.STARTED), host.settled)
    }

    @Test
    fun b10_errorNotImplementedAndThrownAreDistinctAndSafe() {
        val replies = listOf(
            ClipRequestReply.Error("invalid_clip_request") to "clip_fallback:error:invalid_clip_request",
            ClipRequestReply.NotImplemented to "clip_fallback:not_implemented",
            ClipRequestReply.Thrown(IllegalStateException("boom")) to "clip_fallback:call_exception:IllegalStateException",
        )
        for ((reply, expectedDiagnostic) in replies) {
            val scheduler = FakeScheduler()
            val host = Host()
            val broker = host.broker(scheduler)
            val animation = anim()
            broker.begin(spec(animation = animation))
            host.callbacks.single()(reply)
            assertEquals(0, host.tokenized.size)
            assertEquals(1, host.fallbacks.size)
            assertSame(animation, host.fallbacks.single().animation)
            assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
            assertTrue("expected $expectedDiagnostic in ${host.diagnostics}", host.diagnostics.contains(expectedDiagnostic))
        }
        // Synchronous send exception also falls back safely.
        val host = Host()
        host.sendThrows = IllegalStateException("sync")
        val broker = host.broker(FakeScheduler())
        broker.begin(spec())
        assertEquals(1, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertTrue(host.diagnostics.any { it.startsWith("clip_fallback:send_exception:") })
    }

    @Test
    fun b05_requestIdMaxAllocatesOnceThenTokenlessOnlyAndResetKeepsCounter() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler, initialId = Long.MAX_VALUE - 1)
        val pending = broker.begin(spec())!!
        assertEquals(Long.MAX_VALUE, pending.requestId)
        assertEquals(Long.MAX_VALUE, host.payloads.single()["requestId"])

        // MAX request can be granted normally.
        host.callbacks.single()(ClipRequestReply.Success(grant()))
        assertEquals(1, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)

        // Later clicks never send requestClip; tokenless once when snapshot is valid.
        val before = host.payloads.size
        assertNull(broker.begin(spec()))
        assertNull(broker.begin(spec()))
        assertEquals(before, host.payloads.size)
        assertEquals(2, host.fallbacks.size)
    }

    @Test
    fun b05_maxPendingReplacementSettlesOldWithoutItsTokenlessPlay() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler, initialId = Long.MAX_VALUE - 1)
        val old = broker.begin(spec(animation = anim("left")))!!
        assertEquals(Long.MAX_VALUE, old.requestId)
        val oldReply = host.callbacks.single()

        val next = broker.begin(spec(animation = anim("right")))
        assertNull(next)
        assertEquals(1, host.payloads.size)
        assertEquals(listOf(Long.MAX_VALUE to ClipSettleOutcome.FALLBACK), host.settled)
        assertEquals(1, host.fallbacks.size)
        assertEquals("right", host.fallbacks.single().animation.name)

        oldReply(ClipRequestReply.Success(grant()))
        assertEquals(0, host.tokenized.size)
    }

    @Test
    fun b11_resetCancelsTimerSettlesOnceIgnoresLateGrantAndKeepsRequestId() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        val reply = host.callbacks.single()
        assertEquals(1, scheduler.pendingCount)

        broker.reset("removeWindows")
        assertEquals(0, scheduler.pendingCount)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertEquals(0, host.fallbacks.size)
        assertEquals(0, host.tokenized.size)
        assertEquals(BrokerPhase.RESOLVED, broker.phase)

        broker.reset("removeWindows")
        assertEquals("repeated reset is idempotent", 1, host.settled.size)
        reply(ClipRequestReply.Success(grant()))
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(1, host.settled.size)

        val next = broker.begin(spec())!!
        assertEquals(2L, next.requestId)
        assertEquals(2, host.payloads.size)
    }

    @Test
    fun b11_resetAfterResolvedIsIdempotent() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        host.callbacks.single()(ClipRequestReply.Success(grant()))
        broker.reset("detached")
        broker.reset("detached")
        assertEquals(1, host.tokenized.size)
        assertEquals(1, host.settled.size)
    }

    @Test
    fun b06_timeoutFiresAt150msExactlyOnceWithOriginalAnimation() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val animation = anim("react-left", 2500)
        broker.begin(spec(animation = animation))
        scheduler.advance(149)
        assertEquals(0, host.fallbacks.size)
        scheduler.advance(1)
        assertEquals(1, host.fallbacks.size)
        assertSame(animation, host.fallbacks.single().animation)
        assertEquals(2500L, host.fallbacks.single().durationMs)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertEquals(0, host.tokenized.size)

        scheduler.advance(500)
        assertEquals(1, host.settled.size)
        assertEquals(1, host.fallbacks.size)
    }

    @Test
    fun b06_oldTimerCannotAffectNextPending() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        broker.begin(spec())
        val firstTimer = scheduler.pendingCount
        assertEquals(1, firstTimer)
        // Replace: old timer must be cancelled, new timer only one.
        broker.begin(spec())
        assertEquals(1, scheduler.pendingCount)
        scheduler.advance(149)
        assertEquals(0, host.fallbacks.size)
        scheduler.advance(1)
        assertEquals("only the second request times out", 1, host.fallbacks.size)
        assertEquals(2L, host.fallbacks.single().requestId)
    }

    @Test
    fun b12_grantAndFallbackUseSameAnimationSnapshotButNeverPlayWhenLifecycleInvalid() {
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val animation = anim()
        val loaded = Any()
        val ticket = ticket()
        val pending = broker.begin(spec(animation = animation, loaded = loaded, ticket = ticket))!!
        assertSame(animation, pending.animation)
        assertSame(loaded, pending.loaded)
        assertSame(ticket, pending.ticket)
        assertEquals("pet@medium", pending.loadedKey)
        assertEquals("pet@medium", pending.packKey)

        // Grant while snapshot is no longer playable: no tokenized play, no tokenless, fallback settle.
        host.canPlay = false
        host.callbacks.single()(ClipRequestReply.Success(grant()))
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)

        // Timeout while snapshot invalid: settle fallback only, no play.
        val host2 = Host()
        val broker2 = host2.broker(FakeScheduler())
        broker2.begin(spec(animation = anim("fallback")))
        host2.canPlay = false
        val scheduler2 = FakeScheduler()
        // (use a fresh harness with an accessible scheduler)
        val host3 = Host()
        val s3 = FakeScheduler()
        val broker3 = host3.broker(s3)
        val fallbackAnim = anim("fallback")
        broker3.begin(spec(animation = fallbackAnim))
        host3.canPlay = false
        s3.advance(150)
        assertEquals(0, host3.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host3.settled)
        assertSame(fallbackAnim, broker3.pending?.animation ?: fallbackAnim)
    }

    @Test
    fun b12_requestClipOwnershipGatePreventsSending() {
        val scheduler = FakeScheduler()
        val host = Host()
        host.ownsProducer = false
        val broker = host.broker(scheduler)
        broker.begin(spec())
        assertEquals(0, host.payloads.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertTrue(host.diagnostics.contains("clip_fallback:not_producer"))
    }

    private fun pack(animations: Map<String, PetAnimation> = mapOf("react-left" to anim("react-left"), "react-right" to anim("react-right"))): PetPack =
        PetPack(
            id = "p",
            name = "p",
            pixelArt = true,
            scale = 1,
            canvasW = 64,
            canvasH = 64,
            anchorX = 32f,
            baseline = 60f,
            contentBox = PetBox(16f, 16f, 32f, 32f),
            animations = animations,
            states = mapOf("idle" to listOf("react-left")),
            tiers = emptyMap(),
            reactions = mapOf("tapLeft" to listOf("react-left"), "tapRight" to listOf("react-right")),
            playMs = emptyMap(),
            wideBox = null,
            idlePool = emptyList(),
            bonus = null,
        )

    @Test
    fun b12_snapshotGuardRequiresTicketLoadedKeysPackAnimationIdentityAndDuration() {
        val animation = anim()
        val loaded = Any()
        val ticket = ticket()
        val pack = pack(mapOf("react-left" to animation, "react-right" to anim("react-right")))
        val snapshot = PendingClipRequest(
            requestId = 1L,
            kind = ClipRequestKind.TAP_LEFT,
            animation = animation,
            durationMs = animation.totalMs,
            ticket = ticket,
            loaded = loaded,
            loadedKey = "p@medium",
            packKey = "p@medium",
        )
        fun valid(
            ticketAlive: Boolean = true,
            companion: Boolean = false,
            currentLoaded: Any? = loaded,
            currentLoadedKey: String? = "p@medium",
            currentPackKey: String? = "p@medium",
            currentPack: PetPack? = pack,
            snap: PendingClipRequest = snapshot,
        ) = ClipSnapshotGuard.canPlay(snap, ticketAlive, companion, currentLoaded, currentLoadedKey, currentPackKey, currentPack)

        assertTrue(valid())
        assertFalse("dead ticket", valid(ticketAlive = false))
        assertFalse("companion takeover", valid(companion = true))
        assertFalse("loaded object replaced", valid(currentLoaded = Any()))
        assertFalse("loaded missing", valid(currentLoaded = null))
        assertFalse("loadedKey changed", valid(currentLoadedKey = "p@large"))
        assertFalse("packKey changed", valid(currentPackKey = "p@large"))
        assertFalse("pack missing", valid(currentPack = null))

        val replacementPack = pack(mapOf("react-left" to anim("react-left"), "react-right" to anim("react-right")))
        assertFalse("new pack animation object identity differs", valid(currentPack = replacementPack))

        val wrongDuration = snapshot.copy(durationMs = 1999L)
        assertFalse("duration mismatch", valid(snap = wrongDuration))

        val wrongKind = snapshot.copy(kind = ClipRequestKind.TAP_RIGHT)
        assertFalse("animation not in kind reactions", valid(snap = wrongKind))

        val otherPack = pack(mapOf("react-left" to anim("react-left")))
        val notInPack = snapshot.copy(animation = anim("react-other"))
        assertFalse("missing animation", valid(snap = notInPack, currentPack = otherPack))
    }

    @Test
    fun b12_randomChoiceIsMadeOnceAndCarriedIntoRequestGrantAndFallback() {
        val pack = PetPack(
            id = "p", name = "p", pixelArt = true, scale = 1, canvasW = 64, canvasH = 64,
            anchorX = 32f, baseline = 60f, contentBox = PetBox(0f, 0f, 64f, 64f),
            animations = mapOf(
                "a1" to anim("a1", 1111),
                "a2" to anim("a2", 2222),
            ),
            states = mapOf("idle" to listOf("a1")),
            tiers = emptyMap(),
            reactions = mapOf("tapLeft" to listOf("a1", "a2")),
            playMs = mapOf("a1" to 99L),
            wideBox = null,
            idlePool = emptyList(),
            bonus = null,
        )
        val selected = pack.reaction("tapLeft", kotlin.random.Random(7))!!
        val scheduler = FakeScheduler()
        val host = Host()
        val broker = host.broker(scheduler)
        val pending = broker.begin(spec(animation = selected, kind = ClipRequestKind.TAP_LEFT))!!
        assertSame(selected, pending.animation)
        assertEquals(selected.totalMs, host.payloads.single()["durationMs"])
        assertEquals(selected.name, host.payloads.single()["animation"])
        host.callbacks.single()(ClipRequestReply.Success(grant()))
        assertSame(selected, host.tokenized.single().first.animation)
        assertEquals(selected.totalMs, host.tokenized.single().first.durationMs)

        val host2 = Host()
        val broker2 = host2.broker(FakeScheduler())
        val pending2 = broker2.begin(spec(animation = selected))!!
        host2.callbacks.single()(ClipRequestReply.Success(mapOf("accept" to false)))
        assertSame(selected, host2.fallbacks.single().animation)
        assertSame(pending2.animation, host2.fallbacks.single().animation)
    }
}
