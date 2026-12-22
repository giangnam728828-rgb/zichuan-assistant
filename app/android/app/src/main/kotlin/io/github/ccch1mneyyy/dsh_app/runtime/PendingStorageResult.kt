package io.github.ccch1mneyyy.dsh_app.runtime

import io.flutter.plugin.common.MethodChannel

/**
 * One pending `requestStorage` reply. A second request answers the previous one
 * with the current status first, and completion/failure reply at most once so
 * a lifecycle detach or timeout can never leave Flutter waiting or reply twice.
 */
internal class PendingStorageResult(private val status: () -> Map<String, Any?>) {
    private var pending: MethodChannel.Result? = null

    @Synchronized
    fun park(result: MethodChannel.Result) {
        val previous = pending
        pending = result
        if (previous != null && previous !== result) {
            try {
                previous.success(status())
            } catch (_: RuntimeException) {
            }
        }
    }

    @Synchronized
    fun complete(): Boolean {
        val result = pending ?: return false
        pending = null
        try {
            result.success(status())
        } catch (_: RuntimeException) {
        }
        return true
    }

    @Synchronized
    fun fail(code: String, message: String?): Boolean {
        val result = pending ?: return false
        pending = null
        try {
            result.error(code, message, null)
        } catch (_: RuntimeException) {
        }
        return true
    }

    @Synchronized
    fun hasPending(): Boolean = pending != null
}
