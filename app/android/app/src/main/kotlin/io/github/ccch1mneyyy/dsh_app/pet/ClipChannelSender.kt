package io.github.ccch1mneyyy.dsh_app.pet

import io.flutter.plugin.common.MethodChannel

/**
 * One-way sender for the frozen `onClipDone` MethodChannel call. Every result other than
 * [ClipSendResult.SENT] is a diagnostic for the caller (the forwarder), never a reason to retry
 * or replay the clip.
 */
internal class ClipChannelSender(
    private val channel: MethodChannel,
    private val diagnose: (String) -> Unit = {},
) {
    fun send(event: Map<String, Any?>, result: (ClipSendResult) -> Unit) {
        try {
            channel.invokeMethod(ClipEventForwarder.METHOD, event, object : MethodChannel.Result {
                override fun success(value: Any?) = result(ClipSendResult.SENT)

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                    result(ClipSendResult.ERROR)

                override fun notImplemented() = result(ClipSendResult.NOT_IMPLEMENTED)
            })
        } catch (e: Exception) {
            diagnose("clip_done_channel_failed:${e.javaClass.simpleName}")
            result(ClipSendResult.ERROR)
        }
    }
}
