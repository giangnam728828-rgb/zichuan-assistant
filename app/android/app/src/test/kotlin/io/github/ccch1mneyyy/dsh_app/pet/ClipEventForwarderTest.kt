package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** E3-Native stage 3: the pure sender gate for `onClipDone` (protocol + producer ownership). */
class ClipEventForwarderTest {
    private class Recorder {
        val sent = mutableListOf<Map<String, Any?>>()
        val diagnostics = mutableListOf<String>()
        var result = ClipChannelOutcome.SUCCESS_ENVELOPE
        var throwOnSend = false
        lateinit var forwarder: ClipEventForwarder

        fun build(owns: () -> Boolean = { true }): Recorder {
            forwarder = ClipEventForwarder(
                ownsProducer = owns,
                send = { event, done ->
                    if (throwOnSend) throw IllegalStateException("engine gone")
                    sent += event
                    done(result)
                },
                diagnose = diagnostics::add,
            )
            return this
        }
    }

    private fun event(token: String = "t-1", generation: Long = 3, reason: String = "natural") =
        linkedMapOf<String, Any?>("clipToken" to token, "runGeneration" to generation, "reason" to reason)

    @Test fun payloadHasExactlyTheFrozenFields() {
        val clip = ActiveClip.of("clip-9", 42)!!
        assertEquals(
            linkedMapOf<String, Any?>("clipToken" to "clip-9", "runGeneration" to 42L, "reason" to "natural"),
            ClipEventForwarder.payload(ClipEnd(clip, ClipEndReason.NATURAL)),
        )
        assertEquals(
            "cancelled",
            ClipEventForwarder.payload(ClipEnd(clip, ClipEndReason.CANCELLED))["reason"],
        )
        assertEquals(3, ClipEventForwarder.payload(ClipEnd(clip, ClipEndReason.NATURAL)).size)
    }

    @Test fun validEventFromTheOwnerIsSentOnce() {
        val r = Recorder().build()
        r.forwarder.forward(event())
        assertEquals(1, r.sent.size)
        assertEquals("t-1", r.sent[0]["clipToken"])
        assertTrue(r.diagnostics.isEmpty())
    }

    @Test fun anOldEngineCannotSend() {
        val r = Recorder().build(owns = { false })
        r.forwarder.forward(event())
        assertTrue(r.sent.isEmpty())
        assertEquals(listOf("clip_done_dropped:not_producer"), r.diagnostics)
    }

    @Test fun invalidTokenIsDropped() {
        for (value in listOf(null, "", 7)) {
            val r = Recorder().build()
            val e = event().toMutableMap()
            e["clipToken"] = value
            r.forwarder.forward(e)
            assertTrue(r.sent.isEmpty())
            assertEquals(listOf("clip_done_dropped:clip_token"), r.diagnostics)
        }
    }

    @Test fun invalidGenerationIsDropped() {
        for (value in listOf(null, 0L, -5L, "7", 0.5)) {
            val r = Recorder().build()
            val e = event().toMutableMap()
            e["runGeneration"] = value
            r.forwarder.forward(e)
            assertTrue(r.sent.isEmpty())
            assertEquals(listOf("clip_done_dropped:run_generation"), r.diagnostics)
        }
    }

    @Test fun invalidReasonIsDropped() {
        for (value in listOf(null, "", "timeout", "done")) {
            val r = Recorder().build()
            val e = event().toMutableMap()
            e["reason"] = value
            r.forwarder.forward(e)
            assertTrue(r.sent.isEmpty())
            assertEquals(listOf("clip_done_dropped:reason"), r.diagnostics)
        }
        assertNull(ClipEventForwarder.validate(event()))
    }

    @Test fun notImplementedIsOnlyADiagnostic() {
        val r = Recorder().build()
        r.result = ClipChannelOutcome.NOT_IMPLEMENTED
        r.forwarder.forward(event())
        assertEquals(1, r.sent.size)
        assertEquals(listOf("clip_done_undelivered:not_implemented"), r.diagnostics)
    }

    @Test fun aFailedSendNeverEscapes() {
        val r = Recorder().build()
        r.throwOnSend = true
        r.forwarder.forward(event())
        assertTrue(r.sent.isEmpty())
        assertEquals(listOf("clip_done_failed:IllegalStateException"), r.diagnostics)
    }

    @Test fun errorResultIsOnlyADiagnostic() {
        val r = Recorder().build()
        r.result = ClipChannelOutcome.ERROR_ENVELOPE
        r.forwarder.forward(event())
        assertEquals(listOf("clip_done_undelivered:error_envelope"), r.diagnostics)
    }

    @Test fun engineSwitchOldForwarderCannotSendAndNewEngineCan() {
        val producers = OverlayProducerOwner()
        val first = producers.attach()
        val second = producers.attach()
        val old = Recorder().build(owns = { producers.owns(first) })
        val current = Recorder().build(owns = { producers.owns(second) })

        old.forwarder.forward(event())
        assertTrue(old.sent.isEmpty())
        assertEquals(listOf("clip_done_dropped:not_producer"), old.diagnostics)

        current.forwarder.forward(event())
        assertEquals(1, current.sent.size)
        assertTrue(current.diagnostics.isEmpty())
    }

    @Test fun detachedProducerCannotSend() {
        val producers = OverlayProducerOwner()
        val token = producers.attach()
        val r = Recorder().build(owns = { producers.owns(token) })
        assertTrue(producers.detach(token))
        r.forwarder.forward(event())
        assertTrue(r.sent.isEmpty())
        assertEquals(listOf("clip_done_dropped:not_producer"), r.diagnostics)
    }

    @Test fun lateEventFromOldEngineIsDroppedAfterNewAttach() {
        val producers = OverlayProducerOwner()
        val oldToken = producers.attach()
        val late = Recorder().build(owns = { producers.owns(oldToken) })
        producers.attach()
        late.forwarder.forward(event())
        assertTrue(late.sent.isEmpty())
        assertEquals(listOf("clip_done_dropped:not_producer"), late.diagnostics)
    }
}
