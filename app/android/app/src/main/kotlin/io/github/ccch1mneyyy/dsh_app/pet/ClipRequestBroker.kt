package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Native-side clip request/authorization broker (Rev.4.2 §7.2, §7.3, §8.1).
 *
 * Pure Kotlin so the state machine is JVM-testable: callers supply the scheduler, the
 * request transport and the playback/status/settle callbacks. All transitions are expected
 * to run on one serial execution context (the main looper in production).
 */
internal enum class ClipRequestKind(val wire: String) {
    TAP_LEFT("tapLeft"),
    TAP_RIGHT("tapRight");

    companion object {
        fun fromWire(value: String): ClipRequestKind? = entries.firstOrNull { it.wire == value }
    }
}

internal enum class ClipSettleOutcome(val wire: String) {
    STARTED("started"),
    FALLBACK("fallback"),
}

internal enum class BrokerPhase { IDLE, PENDING, RESOLVED }

/** Typed result of one `requestClip` call; never collapsed into a bare null. */
internal sealed interface ClipRequestReply {
    data class Success(val value: Any?) : ClipRequestReply
    data class Error(val code: String) : ClipRequestReply
    object NotImplemented : ClipRequestReply
    data class Thrown(val cause: Throwable? = null) : ClipRequestReply
}

/**
 * Native window lifecycle epoch (S7). Advances exactly once per `removeWindows()` boundary.
 * `Long.MAX_VALUE` is a terminal identity: it never wraps and never becomes playable again.
 */
internal class WindowEpoch(initial: Long = 0L) {
    private var current: Long = initial.coerceIn(0L, Long.MAX_VALUE)

    val value: Long get() = current
    val terminal: Boolean get() = current == Long.MAX_VALUE

    fun advance(): Long {
        if (current < Long.MAX_VALUE) current++
        return current
    }
}

/** The immutable animation/lifecycle selection passed to [ClipRequestBroker.begin]. */
internal data class ClipRequestSpec(
    val kind: ClipRequestKind,
    val animation: PetAnimation,
    val ticket: OverlayWindowOwner.Ticket?,
    val loaded: Any?,
    val loadedKey: String?,
    val packKey: String?,
    val windowEpoch: Long = 0L,
)

/**
 * The immutable pending snapshot. Keeps the exact animation object selected once by the caller
 * plus the lifecycle identities needed to re-validate before playback.
 */
internal data class PendingClipRequest(
    val requestId: Long,
    val kind: ClipRequestKind,
    val animation: PetAnimation,
    val durationMs: Long,
    val ticket: OverlayWindowOwner.Ticket?,
    val loaded: Any?,
    val loadedKey: String?,
    val packKey: String?,
    val windowEpoch: Long = 0L,
) {
    val animationName: String get() = animation.name
}

internal fun interface ClipTimer {
    fun cancel()
}

internal interface ClipScheduler {
    fun now(): Long
    fun schedule(delayMs: Long, task: () -> Unit): ClipTimer
}


/** Pure lifecycle validation for one pending snapshot; shared by PetOverlay and JVM tests. */
internal object ClipSnapshotGuard {
    fun canPlay(
        snapshot: PendingClipRequest,
        ticketAlive: Boolean,
        companionRendering: Boolean,
        loaded: Any?,
        loadedKey: String?,
        packKey: String?,
        pack: PetPack?,
        currentWindowEpoch: Long = snapshot.windowEpoch,
        windowEpochTerminal: Boolean = false,
    ): Boolean {
        if (!ticketAlive || companionRendering) return false
        if (windowEpochTerminal || currentWindowEpoch == Long.MAX_VALUE || snapshot.windowEpoch == Long.MAX_VALUE) return false
        if (snapshot.windowEpoch != currentWindowEpoch) return false
        if (loaded == null || loaded !== snapshot.loaded) return false
        if (loadedKey != snapshot.loadedKey) return false
        if (packKey != snapshot.packKey) return false
        if (pack == null) return false
        if (!(pack.reactions[snapshot.kind.wire]?.contains(snapshot.animationName) ?: false)) return false
        if (pack.animations[snapshot.animationName] !== snapshot.animation) return false
        if (snapshot.animation.totalMs != snapshot.durationMs) return false
        return true
    }
}

internal class ClipRequestBroker(
    private val scheduler: ClipScheduler,
    private val sendRequest: (Map<String, Any?>, (ClipRequestReply) -> Unit) -> Unit,
    private val canPlay: (PendingClipRequest) -> Boolean,
    private val playTokenized: (PendingClipRequest, ActiveClip) -> Unit,
    private val playFallback: (PendingClipRequest) -> Unit,
    private val publishStatus: () -> Unit = {},
    private val settle: (Long, ClipSettleOutcome) -> Unit = { _, _ -> },
    private val ownsProducer: () -> Boolean = { true },
    private val diagnose: (String) -> Unit = {},
    initialRequestId: Long = 0L,
) {
    var phase: BrokerPhase = BrokerPhase.IDLE
        private set
    var pending: PendingClipRequest? = null
        private set
    var resolvedRequestId: Long? = null
        private set
    var resolvedOutcome: ClipSettleOutcome? = null
        private set

    private var requestCounter = initialRequestId.coerceIn(0L, Long.MAX_VALUE)
    private var timerSerial = 0L
    private var timer: ClipTimer? = null
    private var timerPending: PendingClipRequest? = null

    /** Next requestId this broker would allocate (diagnostics/tests). */
    val nextRequestId: Long get() = requestCounter

    fun begin(spec: ClipRequestSpec): PendingClipRequest? {
        val duration = spec.animation.totalMs
        if (!validAnimation(spec.animation.name, duration)) {
            diagnose("clip_request_invalid_animation")
            return null
        }

        // Any previous pending is superseded: fallback settlement only, no tokenless play for it.
        val old = pending
        if (old != null) {
            cancelTimer()
            pending = null
            phase = BrokerPhase.RESOLVED
            resolvedRequestId = old.requestId
            resolvedOutcome = ClipSettleOutcome.FALLBACK
            diagnose("clip_request_replaced:${old.requestId}")
            settle(old.requestId, ClipSettleOutcome.FALLBACK)
        }

        if (requestCounter >= Long.MAX_VALUE) {
            // requestId saturated: no more requestClip; at most one tokenless fallback.
            val snapshot = PendingClipRequest(0L, spec.kind, spec.animation, duration, spec.ticket, spec.loaded, spec.loadedKey, spec.packKey, spec.windowEpoch)
            phase = BrokerPhase.IDLE
            pending = null
            diagnose("clip_request_id_exhausted")
            if (canPlay(snapshot)) playFallback(snapshot)
            return null
        }

        val requestId = ++requestCounter
        val snapshot = PendingClipRequest(
            requestId = requestId,
            kind = spec.kind,
            animation = spec.animation,
            durationMs = duration,
            ticket = spec.ticket,
            loaded = spec.loaded,
            loadedKey = spec.loadedKey,
            packKey = spec.packKey,
            windowEpoch = spec.windowEpoch,
        )
        pending = snapshot
        phase = BrokerPhase.PENDING
        resolvedRequestId = null
        resolvedOutcome = null
        armTimeout(snapshot)

        if (!ownsProducer()) {
            finishFallback(snapshot, "not_producer", allowPlay = false)
            return snapshot
        }

        val payload = linkedMapOf<String, Any?>(
            "requestId" to requestId,
            "kind" to spec.kind.wire,
            "animation" to spec.animation.name,
            "durationMs" to duration,
        )
        try {
            sendRequest(payload) { reply -> onReply(requestId, reply) }
        } catch (e: Exception) {
            finishFallback(snapshot, "send_exception:${e.javaClass.simpleName}")
        }
        return snapshot
    }

    /** Handles one typed reply for [requestId]; stale or duplicate replies are ignored. */
    fun onReply(requestId: Long, reply: ClipRequestReply) {
        val current = pending
        if (phase != BrokerPhase.PENDING || current == null || current.requestId != requestId) {
            diagnose("clip_reply_late:$requestId")
            return
        }
        when (reply) {
            is ClipRequestReply.Success -> when (val parsed = parseSuccess(reply.value)) {
                is ParsedReply.Grant -> {
                    if (!canPlay(current)) {
                        finishFallback(current, "snapshot_invalid", allowPlay = false)
                        return
                    }
                    cancelTimer()
                    pending = null
                    phase = BrokerPhase.RESOLVED
                    resolvedRequestId = current.requestId
                    resolvedOutcome = ClipSettleOutcome.STARTED
                    diagnose("clip_grant_accepted:${current.requestId}")
                    playTokenized(current, parsed.clip)
                    publishStatus()
                    settle(current.requestId, ClipSettleOutcome.STARTED)
                }
                is ParsedReply.Reject -> finishFallback(current, "reject")
                is ParsedReply.Invalid -> finishFallback(current, parsed.reason)
            }
            is ClipRequestReply.Error -> finishFallback(current, "error:${reply.code}")
            ClipRequestReply.NotImplemented -> finishFallback(current, "not_implemented")
            is ClipRequestReply.Thrown -> finishFallback(current, "call_exception:${reply.cause?.javaClass?.simpleName ?: "unknown"}")
        }
    }

    /**
     * Unified lifecycle reset: cancel the pending timer, settle fallback at most once, ignore
     * late grants, never start tokenless playback and never emit CANCELLED. requestId continues.
     */
    fun reset(reason: String) {
        val old = pending ?: return
        cancelTimer()
        pending = null
        phase = BrokerPhase.RESOLVED
        resolvedRequestId = old.requestId
        resolvedOutcome = ClipSettleOutcome.FALLBACK
        diagnose("clip_reset:$reason:${old.requestId}")
        settle(old.requestId, ClipSettleOutcome.FALLBACK)
    }

    private fun armTimeout(snapshot: PendingClipRequest) {
        cancelTimer()
        val serial = ++timerSerial
        timerPending = snapshot
        val handle = scheduler.schedule(REQUEST_TIMEOUT_MS) {
            if (serial == timerSerial && pending === snapshot && phase == BrokerPhase.PENDING) {
                timer = null
                timerPending = null
                finishFallback(snapshot, "timeout")
            }
        }
        timer = handle
    }

    private fun cancelTimer() {
        timerSerial++
        timer?.cancel()
        timer = null
        timerPending = null
    }

    private fun finishFallback(snapshot: PendingClipRequest, reason: String, allowPlay: Boolean = true) {
        if (pending !== snapshot || phase != BrokerPhase.PENDING) return
        cancelTimer()
        pending = null
        phase = BrokerPhase.RESOLVED
        resolvedRequestId = snapshot.requestId
        resolvedOutcome = ClipSettleOutcome.FALLBACK
        diagnose("clip_fallback:$reason")
        settle(snapshot.requestId, ClipSettleOutcome.FALLBACK)
        if (allowPlay && canPlay(snapshot)) playFallback(snapshot)
    }

    private sealed interface ParsedReply {
        data class Grant(val clip: ActiveClip) : ParsedReply
        object Reject : ParsedReply
        data class Invalid(val reason: String) : ParsedReply
    }

    private fun parseSuccess(value: Any?): ParsedReply {
        val map = value as? Map<*, *> ?: return ParsedReply.Invalid(if (value == null) "reply_null" else "reply_not_map")
        val accept = map["accept"] as? Boolean ?: return ParsedReply.Invalid("grant_accept")
        if (!accept) {
            if (map.size != 1 || !map.containsKey("accept")) return ParsedReply.Invalid("reject_shape")
            return ParsedReply.Reject
        }
        if (map.size != 3 || !map.containsKey("accept") || !map.containsKey("clipToken") || !map.containsKey("runGeneration")) {
            return ParsedReply.Invalid("grant_shape")
        }
        val token = map["clipToken"] as? String ?: return ParsedReply.Invalid("grant_token")
        if (!validToken(token)) return ParsedReply.Invalid("grant_token")
        val generation = integerValue(map["runGeneration"]) ?: return ParsedReply.Invalid("grant_generation")
        if (generation < 1L) return ParsedReply.Invalid("grant_generation")
        val clip = ActiveClip.of(token, generation) ?: return ParsedReply.Invalid("grant_identity")
        return ParsedReply.Grant(clip)
    }

    private fun validAnimation(name: String, durationMs: Long): Boolean {
        if (name.isEmpty() || name.length > 128 || name.all { it.isWhitespace() }) return false
        return durationMs in 1L..600_000L
    }

    private fun validToken(token: String): Boolean {
        if (token.isEmpty() || token.length > 256) return false
        return token.none { isUnicodeWhitespace(it) }
    }

    private fun isUnicodeWhitespace(c: Char): Boolean {
        val code = c.code
        return code <= 0x20 && (code == 0x20 || code in 0x09..0x0D) ||
            code == 0x85 || code == 0xA0 || code == 0x1680 ||
            code in 0x2000..0x200A || code == 0x2028 || code == 0x2029 ||
            code == 0x202F || code == 0x205F || code == 0x3000 || code == 0xFEFF
    }

    private fun integerValue(raw: Any?): Long? = when (raw) {
        is Byte -> raw.toLong()
        is Short -> raw.toLong()
        is Int -> raw.toLong()
        is Long -> raw
        else -> null
    }

    companion object {
        const val REQUEST_TIMEOUT_MS = 150L
    }
}
