package io.github.ccch1mneyyy.dsh_app.pet

/**
 * How one native → Dart send ended. `SUCCESS_ENVELOPE` only means the platform returned a
 * success envelope: it does not prove Dart consumed the event or that a clip is playing.
 */
enum class ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }

/**
 * The native → Dart end-event gate. Pure Kotlin so the rules that matter are JVM-tested:
 *
 * - only a valid `{clipToken, runGeneration, reason}` goes out;
 * - only the engine that still owns the producer may send;
 * - a failed send (no engine, Dart not implemented, an exception) is a diagnostic, never a
 *   reason to replay the clip or invent a second natural end.
 */
class ClipEventForwarder(
    private val ownsProducer: () -> Boolean,
    private val send: (Map<String, Any?>, (ClipChannelOutcome) -> Unit) -> Unit,
    private val diagnose: (String) -> Unit = {},
) {
    fun forward(event: Map<String, Any?>) {
        val problem = validate(event)
        if (problem != null) {
            diagnose("clip_done_dropped:$problem")
            return
        }
        if (!ownsProducer()) {
            diagnose("clip_done_dropped:not_producer")
            return
        }
        try {
            send(event) { result ->
                if (result != ClipChannelOutcome.SUCCESS_ENVELOPE) diagnose("clip_done_undelivered:${result.name.lowercase()}")
            }
        } catch (e: Exception) {
            diagnose("clip_done_failed:${e.javaClass.simpleName}")
        }
    }

    companion object {
        const val METHOD = "onClipDone"

        /** The frozen wire shape; the only place an event is built. */
        fun payload(end: ClipEnd): Map<String, Any?> = linkedMapOf(
            "clipToken" to end.clipToken,
            "runGeneration" to end.runGeneration,
            "reason" to end.reason.wire,
        )

        /** Null when [event] may be sent; otherwise the field that is wrong. */
        fun validate(event: Map<String, Any?>): String? {
            if (event.keys != FIELDS) return "shape"
            val token = event["clipToken"]
            if (token !is String || !ActiveClip.isValidToken(token)) return "clip_token"
            val generation = when (val raw = event["runGeneration"]) {
                is Byte -> raw.toLong()
                is Short -> raw.toLong()
                is Int -> raw.toLong()
                is Long -> raw
                else -> null
            }
            if (generation == null || generation <= 0L) return "run_generation"
            val reason = event["reason"]
            if (reason !is String || ClipEndReason.entries.none { it.wire == reason }) return "reason"
            return null
        }

        private val FIELDS = setOf("clipToken", "runGeneration", "reason")
    }
}

/**
 * Native → Dart `onClipRequestSettled` outbound gate: exact two-key `{requestId, outcome}`,
 * producer ownership checked before sending, failures diagnosed without retry.
 */
internal class ClipSettleForwarder(
    private val ownsProducer: () -> Boolean,
    private val send: (Map<String, Any?>, (ClipChannelOutcome) -> Unit) -> Unit,
    private val diagnose: (String) -> Unit = {},
) {
    fun forward(event: Map<String, Any?>) {
        val problem = validate(event)
        if (problem != null) {
            diagnose("clip_settle_dropped:$problem")
            return
        }
        if (!ownsProducer()) {
            diagnose("clip_settle_dropped:not_producer")
            return
        }
        try {
            send(event) { result ->
                if (result != ClipChannelOutcome.SUCCESS_ENVELOPE) diagnose("clip_settle_undelivered:${result.name.lowercase()}")
            }
        } catch (e: Exception) {
            diagnose("clip_settle_failed:${e.javaClass.simpleName}")
        }
    }

    companion object {
        const val METHOD = "onClipRequestSettled"

        fun payload(requestId: Long, outcome: ClipSettleOutcome): Map<String, Any?> = linkedMapOf(
            "requestId" to requestId,
            "outcome" to outcome.wire,
        )

        fun validate(event: Map<String, Any?>): String? {
            if (event.keys != FIELDS) return "shape"
            val requestId = when (val raw = event["requestId"]) {
                is Byte -> raw.toLong()
                is Short -> raw.toLong()
                is Int -> raw.toLong()
                is Long -> raw
                else -> null
            }
            if (requestId == null || requestId <= 0L) return "request_id"
            val outcome = event["outcome"]
            if (outcome !is String || ClipSettleOutcome.entries.none { it.wire == outcome }) return "outcome"
            return null
        }

        private val FIELDS = setOf("requestId", "outcome")
    }
}
