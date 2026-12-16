package io.github.ccch1mneyyy.dsh_app.pet

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** S6.4 integration: broker ↔ typed requestClip ↔ real channel codec ↔ settle outbound gate. */
class ClipNativeWiringTest {
    private class Messenger : BinaryMessenger {
        val sent = mutableListOf<MethodCall>()
        val replies = mutableListOf<BinaryMessenger.BinaryReply?>()

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            assertEquals("dsh/pet_overlay", channel)
            val buf = message!!.duplicate().also { it.rewind() }
            sent += StandardMethodCodec.INSTANCE.decodeMethodCall(buf)
            replies += callback
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit

        fun success(index: Int, value: Any?) {
            replies[index]!!.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(value).also { it.rewind() })
        }

        fun error(index: Int, code: String) {
            replies[index]!!.reply(StandardMethodCodec.INSTANCE.encodeErrorEnvelope(code, null, null).also { it.rewind() })
        }
    }

    private class Harness {
        val messenger = Messenger()
        val channel = MethodChannel(messenger, "dsh/pet_overlay")
        class FakeSched : ClipScheduler {
            var now = 0L
            val tasks = mutableListOf<Pair<Long, () -> Unit>>()
            override fun now() = now
            override fun schedule(delayMs: Long, task: () -> Unit): ClipTimer {
                val entry = (now + delayMs) to task
                tasks += entry
                return object : ClipTimer {
                    override fun cancel() { tasks.remove(entry) }
                }
            }
            fun advance(ms: Long) {
                now += ms
                val due = tasks.filter { it.first <= now }
                tasks.removeAll(due)
                due.forEach { it.second() }
            }
        }
        val scheduler = FakeSched()
        val owners = OverlayProducerOwner()
        val token = owners.attach()
        val diagnostics = mutableListOf<String>()
        val tokenized = mutableListOf<PendingClipRequest>()
        val fallbacks = mutableListOf<PendingClipRequest>()
        val sender = ClipChannelSender(channel, diagnostics::add)
        val settleForwarder = ClipSettleForwarder(
            ownsProducer = { owners.owns(token) },
            send = { event, result -> sender.sendSettled(event, result) },
            diagnose = diagnostics::add,
        )
        val requestCaller = ClipRequestCaller(
            channel = channel,
            ownsProducer = { owners.owns(token) },
            diagnose = diagnostics::add,
        )
        val broker = ClipRequestBroker(
            scheduler = scheduler,
            sendRequest = { payload, reply -> requestCaller.request(payload, reply) },
            canPlay = { true },
            playTokenized = { snapshot, _ -> tokenized += snapshot },
            playFallback = { snapshot -> fallbacks += snapshot },
            publishStatus = {},
            settle = { id, outcome -> settleForwarder.forward(ClipSettleForwarder.payload(id, outcome)) },
            ownsProducer = { owners.owns(token) },
            diagnose = diagnostics::add,
        )
    }

    private fun anim(name: String = "react-left", ms: Int = 2000) = PetAnimation(
        name, "sheet.png", 64, 64, 1, PetBox(0f, 0f, 64f, 64f), listOf(PetFrame(0, ms)), false,
    )

    private fun ticket(): OverlayWindowOwner.Ticket {
        val o = OverlayWindowOwner(); o.begin("host")
        return o.claim(OverlayWindowOwner.Role.PET)!!
    }

    private fun spec(animation: PetAnimation = anim()) = ClipRequestSpec(
        kind = ClipRequestKind.TAP_LEFT,
        animation = animation,
        ticket = ticket(),
        loaded = Any(),
        loadedKey = "p@medium",
        packKey = "p@medium",
    )

    @Test
    fun requestClipGrantFlowsThroughTypedChannelAndSettlesStartedOnSameChannel() {
        val h = Harness()
        val animation = anim()
        val pending = h.broker.begin(spec(animation))!!
        assertEquals(1, h.messenger.sent.size)
        val request = h.messenger.sent[0]
        assertEquals("requestClip", request.method)
        @Suppress("UNCHECKED_CAST")
        val args = request.arguments as Map<String, Any?>
        assertEquals(setOf("requestId", "kind", "animation", "durationMs"), args.keys)
        assertEquals(1L, args["requestId"])

        h.messenger.success(0, mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 2L))
        assertSame(pending.animation, h.tokenized.single().animation)
        assertEquals("grant does not send another requestClip", listOf("requestClip", "onClipRequestSettled"), h.messenger.sent.map { it.method })

        // Settle is sent on the same channel by the dedicated outbound method.
        val settle = h.messenger.sent.last()
        assertEquals("onClipRequestSettled", settle.method)
        @Suppress("UNCHECKED_CAST")
        val settleArgs = settle.arguments as Map<String, Any?>
        assertEquals(setOf("requestId", "outcome"), settleArgs.keys)
        assertEquals(1L, settleArgs["requestId"])
        assertEquals("started", settleArgs["outcome"])
        assertEquals(BrokerPhase.RESOLVED, h.broker.phase)
    }

    @Test
    fun rejectAndErrorEnvelopeFallBackOnceUsingSameAnimationAndSettleFallback() {
        val reject = Harness()
        val anim1 = anim("left")
        reject.broker.begin(spec(anim1))
        reject.messenger.success(0, mapOf("accept" to false))
        assertSame(anim1, reject.fallbacks.single().animation)
        assertEquals("reject sends settle only", listOf("requestClip", "onClipRequestSettled"), reject.messenger.sent.map { it.method })
        assertEquals("onClipRequestSettled", reject.messenger.sent.last().method)
        @Suppress("UNCHECKED_CAST")
        assertEquals("fallback", (reject.messenger.sent.last().arguments as Map<String, Any?>)["outcome"])

        val error = Harness()
        val anim2 = anim("right")
        error.broker.begin(spec(anim2))
        error.messenger.error(0, "invalid_clip_request")
        assertSame(anim2, error.fallbacks.single().animation)
        assertTrue(error.diagnostics.any { it == "clip_fallback:error:invalid_clip_request" })
        assertEquals(1, error.fallbacks.size)
        assertEquals("fallback", (error.messenger.sent.last().arguments as Map<String, Any?>)["outcome"])
    }

    @Test
    fun timeoutSettlesFallbackThroughChannelAndNeverRetries() {
        val h = Harness()
        val animation = anim()
        h.broker.begin(spec(animation))
        h.scheduler.advance(150)
        assertSame(animation, h.fallbacks.single().animation)
        assertEquals(2, h.messenger.sent.size)
        assertEquals("onClipRequestSettled", h.messenger.sent.last().method)
        @Suppress("UNCHECKED_CAST")
        assertEquals("fallback", (h.messenger.sent.last().arguments as Map<String, Any?>)["outcome"])
        assertTrue(h.diagnostics.any { it == "clip_fallback:timeout" })
        h.scheduler.advance(1000)
        assertEquals(2, h.messenger.sent.size)
        assertEquals(1, h.fallbacks.size)
    }

    @Test
    fun oldEngineProducerCannotSendRequestOrLateSettle() {
        val h = Harness()
        val oldToken = h.token
        val newToken = h.owners.attach() // old token no longer owns the producer
        assertTrue(!h.owners.owns(oldToken))
        assertTrue(h.owners.owns(newToken))

        // Old request path: no channel send, explicit fallback error reply.
        var reply: ClipRequestReply? = null
        h.requestCaller.request(mapOf("requestId" to 1L)) { reply = it }
        assertEquals(ClipRequestReply.Error("not_producer"), reply)
        assertEquals(0, h.messenger.sent.size)

        // Old settle path: zero send.
        h.settleForwarder.forward(ClipSettleForwarder.payload(1L, ClipSettleOutcome.STARTED))
        assertEquals(0, h.messenger.sent.size)
        assertTrue(h.diagnostics.contains("clip_settle_dropped:not_producer"))
        assertTrue(h.diagnostics.contains("clip_request_dropped:not_producer"))
    }

    @Test
    fun resetRemovesPendingAndLateGrantFromOldPendingIsIgnored() {
        val h = Harness()
        h.broker.begin(spec())
        val reply = h.messenger.replies.single()!!
        h.broker.reset("removeWindows")
        assertEquals(2, h.messenger.sent.size)
        assertEquals("onClipRequestSettled", h.messenger.sent.last().method)
        assertEquals(0, h.tokenized.size)
        reply.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(
            mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 1L),
        ).also { it.rewind() })
        assertEquals(0, h.tokenized.size)
        assertEquals(2, h.messenger.sent.size)
    }
}
