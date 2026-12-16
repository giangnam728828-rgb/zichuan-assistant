package io.github.ccch1mneyyy.dsh_app.pet

import io.flutter.plugin.common.MethodChannel

/**
 * One-way sender for the native → Dart events on `dsh/pet_overlay`. Every result other than
 * [ClipChannelOutcome.SUCCESS_ENVELOPE] is a diagnostic for the caller, never a reason to retry
 * or replay the clip. `SUCCESS_ENVELOPE` only means the platform returned a success envelope —
 * not that Dart handled it or that the clip is visibly playing.
 */
internal class ClipChannelSender(
    private val channel: MethodChannel,
    private val diagnose: (String) -> Unit = {},
) {
    /** Sends [payload] on [methodName] with an explicit method name (same channel). */
    fun send(methodName: String, payload: Map<String, Any?>, result: (ClipChannelOutcome) -> Unit) {
        try {
            channel.invokeMethod(methodName, payload, object : MethodChannel.Result {
                override fun success(value: Any?) = result(ClipChannelOutcome.SUCCESS_ENVELOPE)

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                    result(ClipChannelOutcome.ERROR_ENVELOPE)

                override fun notImplemented() = result(ClipChannelOutcome.NOT_IMPLEMENTED)
            })
        } catch (e: Exception) {
            val prefix = if (methodName == ClipEventForwarder.METHOD) "clip_done_channel_failed" else "clip_event_channel_failed"
            diagnose("$prefix:${e.javaClass.simpleName}")
            result(ClipChannelOutcome.ERROR_ENVELOPE)
        }
    }

    /** Frozen `onClipDone` event (exact three keys). */
    fun send(event: Map<String, Any?>, result: (ClipChannelOutcome) -> Unit) =
        send(ClipEventForwarder.METHOD, event, result)

    /** `onClipRequestSettled` outbound event (exact two keys). */
    fun sendSettled(event: Map<String, Any?>, result: (ClipChannelOutcome) -> Unit) =
        send(ClipSettleForwarder.METHOD, event, result)
}
