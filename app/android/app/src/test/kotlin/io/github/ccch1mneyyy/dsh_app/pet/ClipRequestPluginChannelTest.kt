package io.github.ccch1mneyyy.dsh_app.pet

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** S6.2 B01–B04/B10: real StandardMethodCodec round trips and the dedicated Plugin channel paths. */
class ClipRequestPluginChannelTest {
    private class RecordingMessenger : BinaryMessenger {
        var throwOnSend: Exception? = null
        var sendCalls = 0
        var channelName: String? = null
        var call: MethodCall? = null
        var reply: BinaryMessenger.BinaryReply? = null

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            sendCalls++
            throwOnSend?.let { throw it }
            channelName = channel
            val buf = message!!.duplicate().also { it.rewind() }
            call = StandardMethodCodec.INSTANCE.decodeMethodCall(buf)
            reply = callback
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
    }

    private fun caller(
        messenger: RecordingMessenger,
        owns: Boolean = true,
        diagnostics: MutableList<String> = mutableListOf(),
    ) = ClipRequestCaller(
        channel = MethodChannel(messenger, "dsh/pet_overlay"),
        ownsProducer = { owns },
        diagnose = diagnostics::add,
    )

    private fun requestPayload(): Map<String, Any?> = linkedMapOf(
        "requestId" to 17L,
        "kind" to "tapLeft",
        "animation" to "react-left",
        "durationMs" to 2000L,
    )

    @Test
    fun b01_requestClipUsesDedicatedMethodAndExactFourKeysThroughCodec() {
        val messenger = RecordingMessenger()
        var result: ClipRequestReply? = null
        caller(messenger).request(requestPayload()) { result = it }
        assertEquals("dsh/pet_overlay", messenger.channelName)
        assertEquals("requestClip", messenger.call?.method)
        @Suppress("UNCHECKED_CAST")
        val args = messenger.call?.arguments as Map<String, Any?>
        assertEquals(setOf("requestId", "kind", "animation", "durationMs"), args.keys)
        assertEquals(17L, args["requestId"])
        assertEquals("tapLeft", args["kind"])
        assertEquals("react-left", args["animation"])
        assertEquals(2000L, args["durationMs"])

        messenger.reply!!.reply(
            StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(mapOf("accept" to false)).also { it.rewind() },
        )
        assertEquals(ClipRequestReply.Success(mapOf("accept" to false)), result)
    }

    @Test
    fun b02_successMapAndNullArePreservedDistinctly() {
        val messenger = RecordingMessenger()
        var result: ClipRequestReply? = null
        caller(messenger).request(requestPayload()) { result = it }
        val grant = mapOf("accept" to true, "clipToken" to "ov-1-1", "runGeneration" to 2L)
        messenger.reply!!.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(grant).also { it.rewind() })
        assertEquals(ClipRequestReply.Success(grant), result)

        val messenger2 = RecordingMessenger()
        var nullResult: ClipRequestReply? = null
        caller(messenger2).request(requestPayload()) { nullResult = it }
        messenger2.reply!!.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(null).also { it.rewind() })
        assertEquals(ClipRequestReply.Success(null), nullResult)
    }

    @Test
    fun b10_errorEnvelopeKeepsErrorCode() {
        val messenger = RecordingMessenger()
        var result: ClipRequestReply? = null
        caller(messenger).request(requestPayload()) { result = it }
        messenger.reply!!.reply(
            StandardMethodCodec.INSTANCE.encodeErrorEnvelope("invalid_clip_request", "bad", null).also { it.rewind() },
        )
        assertEquals(ClipRequestReply.Error("invalid_clip_request"), result)
    }

    @Test
    fun b10_notImplementedIsDistinctFromNullSuccess() {
        val messenger = RecordingMessenger()
        var result: ClipRequestReply? = null
        caller(messenger).request(requestPayload()) { result = it }
        messenger.reply!!.reply(null)
        assertEquals(ClipRequestReply.NotImplemented, result)
    }

    @Test
    fun b10_synchronousInvokeExceptionIsCapturedAsThrown() {
        val messenger = RecordingMessenger().apply { throwOnSend = IllegalStateException("engine gone") }
        val diagnostics = mutableListOf<String>()
        var result: ClipRequestReply? = null
        caller(messenger, diagnostics = diagnostics).request(requestPayload()) { result = it }
        assertTrue(result is ClipRequestReply.Thrown)
        assertEquals(IllegalStateException::class.java, (result as ClipRequestReply.Thrown).cause?.javaClass)
        assertTrue(diagnostics.any { it == "clip_request_call_exception:IllegalStateException" })
    }

    @Test
    fun b04_requestClipOwnershipGatePreventsSendingToAnotherEngine() {
        val messenger = RecordingMessenger()
        val diagnostics = mutableListOf<String>()
        var result: ClipRequestReply? = null
        caller(messenger, owns = false, diagnostics = diagnostics).request(requestPayload()) { result = it }
        assertEquals(0, messenger.sendCalls)
        assertEquals(ClipRequestReply.Error("not_producer"), result)
        assertTrue(diagnostics.any { it == "clip_request_dropped:not_producer" })
    }

    @Test
    fun b04_senderSendsSettleOnExplicitMethodWithExactTwoKeys() {
        val messenger = RecordingMessenger()
        var outcome: ClipChannelOutcome? = null
        val sender = ClipChannelSender(MethodChannel(messenger, "dsh/pet_overlay"))
        sender.sendSettled(ClipSettleForwarder.payload(9L, ClipSettleOutcome.FALLBACK)) { outcome = it }
        assertEquals("dsh/pet_overlay", messenger.channelName)
        assertEquals("onClipRequestSettled", messenger.call?.method)
        @Suppress("UNCHECKED_CAST")
        val args = messenger.call?.arguments as Map<String, Any?>
        assertEquals(setOf("requestId", "outcome"), args.keys)
        assertEquals(9L, args["requestId"])
        assertEquals("fallback", args["outcome"])
        messenger.reply!!.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(null).also { it.rewind() })
        assertEquals(ClipChannelOutcome.SUCCESS_ENVELOPE, outcome)
    }

    @Test
    fun b04_settleForwarderChecksProducerOwnershipAndDoesNotSendForOldEngine() {
        var sends = 0
        val diagnostics = mutableListOf<String>()
        val forwarder = ClipSettleForwarder(
            ownsProducer = { false },
            send = { _, _ -> sends++ },
            diagnose = diagnostics::add,
        )
        forwarder.forward(ClipSettleForwarder.payload(1L, ClipSettleOutcome.STARTED))
        assertEquals(0, sends)
        assertTrue(diagnostics.contains("clip_settle_dropped:not_producer"))
    }

    @Test
    fun b04_settleForwarderValidatesExactShapeAndDiagnosesFailuresWithoutRetry() {
        val invalid = listOf<Map<String, Any?>>(
            mapOf("requestId" to 1L),
            mapOf("requestId" to 1L, "outcome" to "started", "extra" to 1),
            mapOf("requestId" to 0L, "outcome" to "started"),
            mapOf("requestId" to "1", "outcome" to "started"),
            mapOf("requestId" to 1L, "outcome" to "ok"),
            mapOf("requestId" to 1L, "outcome" to 1L),
        )
        for (event in invalid) {
            var sends = 0
            val diagnostics = mutableListOf<String>()
            ClipSettleForwarder(ownsProducer = { true }, send = { _, _ -> sends++ }, diagnose = diagnostics::add).forward(event)
            assertEquals("event=$event", 0, sends)
            assertTrue("event=$event diagnostics=$diagnostics", diagnostics.any { it.startsWith("clip_settle_dropped:") })
        }

        val diagnostics = mutableListOf<String>()
        var calls = 0
        val forwarder = ClipSettleForwarder(
            ownsProducer = { true },
            send = { _, result ->
                calls++
                result(ClipChannelOutcome.ERROR_ENVELOPE)
            },
            diagnose = diagnostics::add,
        )
        forwarder.forward(ClipSettleForwarder.payload(2L, ClipSettleOutcome.STARTED))
        assertEquals(1, calls)
        assertTrue(diagnostics.contains("clip_settle_undelivered:error_envelope"))
    }

    @Test
    fun b04_senderSettleResultMappingDistinguishesAllOutcomesAndException() {
        val m1 = RecordingMessenger()
        var r1: ClipChannelOutcome? = null
        ClipChannelSender(MethodChannel(m1, "dsh/pet_overlay")).sendSettled(ClipSettleForwarder.payload(1, ClipSettleOutcome.STARTED)) { r1 = it }
        m1.reply!!.reply(null)
        assertEquals(ClipChannelOutcome.NOT_IMPLEMENTED, r1)

        val m2 = RecordingMessenger()
        var r2: ClipChannelOutcome? = null
        ClipChannelSender(MethodChannel(m2, "dsh/pet_overlay")).sendSettled(ClipSettleForwarder.payload(1, ClipSettleOutcome.STARTED)) { r2 = it }
        m2.reply!!.reply(StandardMethodCodec.INSTANCE.encodeErrorEnvelope("boom", null, null).also { it.rewind() })
        assertEquals(ClipChannelOutcome.ERROR_ENVELOPE, r2)

        val m3 = RecordingMessenger().apply { throwOnSend = IllegalStateException("gone") }
        val diagnostics = mutableListOf<String>()
        var r3: ClipChannelOutcome? = null
        ClipChannelSender(MethodChannel(m3, "dsh/pet_overlay"), diagnostics::add)
            .sendSettled(ClipSettleForwarder.payload(1, ClipSettleOutcome.STARTED)) { r3 = it }
        assertEquals(ClipChannelOutcome.ERROR_ENVELOPE, r3)
        assertNotNull(m3)
        assertTrue(diagnostics.any { it == "clip_event_channel_failed:IllegalStateException" })
    }
}
