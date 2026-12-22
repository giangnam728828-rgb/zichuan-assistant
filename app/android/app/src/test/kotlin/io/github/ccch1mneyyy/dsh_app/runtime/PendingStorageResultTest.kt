package io.github.ccch1mneyyy.dsh_app.runtime

import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PendingStorageResultTest {
    private class RecordingResult : MethodChannel.Result {
        val successes = mutableListOf<Any?>()
        val errors = mutableListOf<String>()
        var notImplemented = 0

        override fun success(result: Any?) {
            successes.add(result)
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            errors.add(errorCode)
        }

        override fun notImplemented() {
            notImplemented++
        }
    }

    private val status: Map<String, Any?> = mapOf("granted" to true)
    private fun slot() = PendingStorageResult { status }

    @Test fun completionRepliesOnceAndClearsPending() {
        val slot = slot()
        val result = RecordingResult()
        slot.park(result)
        assertTrue(slot.hasPending())
        assertTrue(slot.complete())
        assertEquals(listOf<Any?>(status), result.successes)
        assertFalse(slot.hasPending())
        // A late permission callback or timeout cannot reply a second time.
        assertFalse(slot.complete())
        assertFalse(slot.fail("late", null))
        assertEquals(1, result.successes.size)
        assertTrue(result.errors.isEmpty())
    }

    @Test fun detachRepliesErrorInsteadOfLeavingFlutterHanging() {
        val slot = slot()
        val result = RecordingResult()
        slot.park(result)
        assertTrue(slot.fail("activity_lost", "detached"))
        assertEquals(listOf("activity_lost"), result.errors)
        assertTrue(result.successes.isEmpty())
        assertFalse(slot.hasPending())
        assertFalse(slot.complete())
        assertEquals(1, result.errors.size)
    }

    @Test fun aSecondRequestAnswersTheOldOneFirst() {
        val slot = slot()
        val first = RecordingResult()
        val second = RecordingResult()
        slot.park(first)
        slot.park(second)
        assertEquals(listOf<Any?>(status), first.successes)
        assertFalse(slot.hasPending() && first.successes.isEmpty())
        assertTrue(slot.hasPending())
        assertTrue(slot.complete())
        assertEquals(listOf<Any?>(status), second.successes)
        assertFalse(slot.hasPending())
    }

    @Test fun failureWithoutPendingDoesNothing() {
        val slot = slot()
        assertFalse(slot.fail("gone", null))
        assertFalse(slot.complete())
    }
}
