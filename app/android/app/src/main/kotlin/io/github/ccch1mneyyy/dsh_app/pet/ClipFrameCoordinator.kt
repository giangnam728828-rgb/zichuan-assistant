package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Turns [PetPlayer] frames into what the host draws, and closes the gap between "the player has a
 * last frame" and "that frame is really on screen".
 *
 * Pure Kotlin on purpose: [PetOverlay] is an Android singleton, so the decisions worth testing
 * (confirm once, draw the base frame after a confirmed clip, retry a failed picture a bounded
 * number of times, never report from a dead window) live here with injectable host calls.
 */
class ClipFrameCoordinator(
    private val player: PetPlayer,
    private val host: Host,
    private val diagnose: (String) -> Unit = {},
) {
    interface Host {
        fun now(): Long

        /** The pet window (and its ticket) is still the one this frame belongs to. */
        fun isAlive(): Boolean

        /** Draws one frame; false when its sheet is not ready (or the view refused it). */
        fun show(anim: PetAnimation, index: Int): Boolean

        /** Asks for [anim]'s sheet; [onReady] runs on the main thread if the decode arrives. */
        fun requestSheet(anim: PetAnimation, onReady: () -> Unit)

        /** A picture is on screen: fit the window and follow a bubble. */
        fun onShown()

        /** A sheet arrived outside the retry loop; the host may draw again. */
        fun onSheetReady()

        /** One pending wake-up; replaces any earlier one so a single callback stays live. */
        fun schedule(delayMs: Long, task: () -> Unit)

        /** Drops the pending wake-up (window teardown, loop stop). */
        fun cancelSchedule()

        /** A tokenized clip ended; the host forwards it to Dart, or drops it on teardown. */
        fun onClipEnd(end: ClipEnd)
    }

    private var pendingClip: ActiveClip? = null
    private var pendingAttempts = 0
    private var sheetRequested = false

    private var baseAnim: PetAnimation? = null
    private var baseAttempts = 0
    private var baseSheetRequested = false
    private var baseExhausted = false
    private var baseRetryScheduled = false
    private var baseRetryToken = 0L

    /** A running loop's next frame. An external tick also clears an exhausted base retry. */
    fun tick() {
        if (baseExhausted) resetBaseExhausted()
        render(schedule = true)
    }

    /** One picture for a paused/dimmed/just-attached window; no follow-up frame is scheduled. */
    fun drawStill() {
        if (baseExhausted) resetBaseExhausted()
        render(schedule = false)
    }

    /** Window teardown: forget the pending instance and its retries without reporting anything. */
    fun reset() {
        pendingClip = null
        pendingAttempts = 0
        sheetRequested = false
        clearBaseState(cancelPending = false)
        host.cancelSchedule()
    }

    private fun render(schedule: Boolean) {
        if (!host.isAlive()) return
        val f = player.frame(host.now()) ?: return
        if (!host.show(f.anim, f.index)) {
            val pending = f.pending
            if (pending != null) pendingShowFailed(f, pending, schedule)
            else baseShowFailed(f.anim, schedule)
            return
        }
        pendingClip = null
        pendingAttempts = 0
        sheetRequested = false
        clearBaseState(cancelPending = true)
        host.onShown()
        val pending = f.pending
        if (pending == null) {
            if (schedule) f.nextInMs?.let { host.schedule(it) { tick() } }
            return
        }
        // The picture is up, but the window may have gone in the same turn: never report from it.
        if (!host.isAlive()) return
        val end = player.confirmShown(pending, f.anim, f.index)
        if (end != null) host.onClipEnd(end)
        // The pending frame scheduled nothing; draw the base state now instead of freezing on it.
        // Base frames never carry pending, so this second pass cannot recurse.
        drawBase(schedule)
    }

    /** Draws the base frame once; a failed sheet enters the bounded base retry path. */
    private fun drawBase(schedule: Boolean) {
        if (!host.isAlive()) return
        val base = player.frame(host.now()) ?: return
        if (base.pending != null) return
        if (!host.show(base.anim, base.index)) {
            baseShowFailed(base.anim, schedule)
            return
        }
        clearBaseState(cancelPending = true)
        host.onShown()
        if (schedule) base.nextInMs?.let { host.schedule(it) { tick() } }
    }

    private fun pendingShowFailed(f: PetPlayer.Frame, pending: ActiveClip, schedule: Boolean) {
        if (pendingClip != pending) {
            pendingClip = pending
            pendingAttempts = 0
            sheetRequested = false
            clearBaseState(cancelPending = true)
        }
        // One request per instance: request() may never call back, so retries cannot depend on it.
        if (!sheetRequested) {
            sheetRequested = true
            host.requestSheet(f.anim) { /* the timed retries below own the recovery */ }
        }
        pendingAttempts++
        if (pendingAttempts >= PENDING_RETRY_LIMIT) {
            diagnose(
                "clip_pending_abandoned token=${pending.clipToken} " +
                    "generation=${pending.runGeneration} attempts=$pendingAttempts",
            )
            // A picture that never decoded is not a user cancel: drop the CANCELLED it returns.
            player.endReaction()
            pendingClip = null
            pendingAttempts = 0
            sheetRequested = false
            drawBase(schedule)
            return
        }
        if (schedule) host.schedule(PENDING_RETRY_MS) { retryTick() }
    }

    /**
     * Base frame failed to show. The sheet request is kept as a fast path, while the timed
     * retries below own recovery when that request never calls back. LIMIT counts total failed
     * show attempts including this one; exhausting it stops automatic retries, but any external
     * tick/drawStill or a new base animation starts a fresh cycle.
     */
    private fun baseShowFailed(anim: PetAnimation, schedule: Boolean) {
        if (baseAnim !== anim) {
            if (baseRetryScheduled) host.cancelSchedule()
            baseAnim = anim
            baseAttempts = 0
            baseSheetRequested = false
            baseExhausted = false
            baseRetryScheduled = false
            baseRetryToken++
        }
        if (!baseSheetRequested) {
            baseSheetRequested = true
            host.requestSheet(anim) { if (host.isAlive()) host.onSheetReady() }
        }
        if (!schedule) return
        if (baseExhausted) return
        baseAttempts++
        if (baseAttempts >= BASE_RETRY_LIMIT) {
            baseExhausted = true
            baseRetryScheduled = false
            baseRetryToken++
            diagnose("clip_base_abandoned attempts=$baseAttempts")
            return
        }
        if (baseRetryScheduled) return
        baseRetryScheduled = true
        val token = ++baseRetryToken
        host.schedule(BASE_RETRY_MS) {
            if (token == baseRetryToken) {
                baseRetryScheduled = false
                retryTick()
            }
        }
    }

    /** Internal scheduled wake-up: does not reset an exhausted retry cycle. */
    private fun retryTick() = render(schedule = true)

    private fun resetBaseExhausted() {
        baseAnim = null
        baseAttempts = 0
        baseSheetRequested = false
        baseExhausted = false
        baseRetryScheduled = false
        baseRetryToken++
    }

    private fun clearBaseState(cancelPending: Boolean) {
        baseAnim = null
        baseAttempts = 0
        baseSheetRequested = false
        baseExhausted = false
        baseRetryToken++
        if (baseRetryScheduled) {
            baseRetryScheduled = false
            if (cancelPending) host.cancelSchedule()
        }
    }

    companion object {
        /** A failed pending picture is retried at this interval… */
        const val PENDING_RETRY_MS = 100L

        /** …at most this many total attempts (initial failure included): 20 attempts ≈ 1.9 s. */
        const val PENDING_RETRY_LIMIT = 20

        /** A failed base frame is retried at this interval… */
        const val BASE_RETRY_MS = 100L

        /** …at most this many total attempts (initial failure included). */
        const val BASE_RETRY_LIMIT = 20
    }
}
