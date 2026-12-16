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

/** R4: real MethodChannel encoding + result mapping, with a fake messenger (no Flutter engine). */
class ClipChannelSenderTest {
    private class RecordingMessenger : BinaryMessenger {
        var throwOnSend = false
        var sendCalls = 0
        var channelName: String? = null
        var call: MethodCall? = null
        var reply: BinaryMessenger.BinaryReply? = null

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            sendCalls++
            if (throwOnSend) throw IllegalStateException("engine gone")
            channelName = channel
            val buf = message!!.duplicate().also { it.rewind() }
            call = StandardMethodCodec.INSTANCE.decodeMethodCall(buf)
            reply = callback
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
    }

    private fun event(reason: ClipEndReason = ClipEndReason.NATURAL): Map<String, Any?> =
        ClipEventForwarder.payload(ClipEnd(ActiveClip.of("clip-1", 7L)!!, reason))

    private fun sender(messenger: RecordingMessenger, diagnostics: MutableList<String>): ClipChannelSender =
        ClipChannelSender(MethodChannel(messenger, "dsh/pet_overlay"), diagnostics::add)

    @Test fun sendsOnClipDoneWithExactlyThreeFields() {
        val messenger = RecordingMessenger()
        val diagnostics = mutableListOf<String>()
        var result: ClipChannelOutcome? = null
        sender(messenger, diagnostics).send(event()) { result = it }
        assertEquals("dsh/pet_overlay", messenger.channelName)
        assertEquals("onClipDone", messenger.call?.method)
        @Suppress("UNCHECKED_CAST")
        val args = messenger.call?.arguments as Map<String, Any?>
        assertEquals(setOf("clipToken", "runGeneration", "reason"), args.keys)
        assertEquals("clip-1", args["clipToken"])
        assertEquals(7L, args["runGeneration"])
        assertEquals("natural", args["reason"])

        messenger.reply!!.reply(StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(null).also { it.rewind() })
        assertEquals(ClipChannelOutcome.SUCCESS_ENVELOPE, result)
        assertTrue(diagnostics.isEmpty())
    }

    @Test fun naturalReasonIsSent() {
        val messenger = RecordingMessenger()
        sender(messenger, mutableListOf()).send(event(ClipEndReason.NATURAL)) {}
        @Suppress("UNCHECKED_CAST")
        val args = messenger.call?.arguments as Map<String, Any?>
        assertEquals("natural", args["reason"])
    }

    @Test fun cancelledReasonIsSent() {
        val messenger = RecordingMessenger()
        sender(messenger, mutableListOf()).send(event(ClipEndReason.CANCELLED)) {}
        @Suppress("UNCHECKED_CAST")
        val args = messenger.call?.arguments as Map<String, Any?>
        assertEquals("cancelled", args["reason"])
    }

    @Test fun notImplementedIsMappedWithoutRetry() {
        val messenger = RecordingMessenger()
        var result: ClipChannelOutcome? = null
        sender(messenger, mutableListOf()).send(event()) { result = it }
        messenger.reply!!.reply(null)
        assertEquals(ClipChannelOutcome.NOT_IMPLEMENTED, result)
        assertEquals(1, messenger.sendCalls)
    }

    @Test fun errorEnvelopeIsMappedWithoutRetry() {
        val messenger = RecordingMessenger()
        var result: ClipChannelOutcome? = null
        sender(messenger, mutableListOf()).send(event()) { result = it }
        messenger.reply!!.reply(StandardMethodCodec.INSTANCE.encodeErrorEnvelope("code", "msg", null).also { it.rewind() })
        assertEquals(ClipChannelOutcome.ERROR_ENVELOPE, result)
        assertEquals(1, messenger.sendCalls)
    }

    @Test fun exceptionIsDiagnosedWithoutRetry() {
        val messenger = RecordingMessenger().apply { throwOnSend = true }
        val diagnostics = mutableListOf<String>()
        var result: ClipChannelOutcome? = null
        sender(messenger, diagnostics).send(event()) { result = it }
        assertEquals(ClipChannelOutcome.ERROR_ENVELOPE, result)
        assertEquals(listOf("clip_done_channel_failed:IllegalStateException"), diagnostics)
        assertEquals(1, messenger.sendCalls)
    }

    @Test fun senderDoesNotMutateOrRetryTheEvent() {
        val messenger = RecordingMessenger()
        val e = event()
        sender(messenger, mutableListOf()).send(e) {}
        assertEquals(1, messenger.sendCalls)
        assertNotNull(messenger.call)
        assertEquals(setOf("clipToken", "runGeneration", "reason"), e.keys)
    }
}
