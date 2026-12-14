package io.github.ccch1mneyyy.dsh_app.pet

/** How one `onClipDone` send ended. Only SENT means Dart heard it. */
enum class ClipSendResult { SENT, NOT_IMPLEMENTED, ERROR }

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
    private val send: (Map<String, Any?>, (ClipSendResult) -> Unit) -> Unit,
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
                if (result != ClipSendResult.SENT) diagnose("clip_done_undelivered:${result.name.lowercase()}")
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
