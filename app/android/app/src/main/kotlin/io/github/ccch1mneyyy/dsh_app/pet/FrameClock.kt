package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.random.Random

/** Which frame of an animation shows at a given time, by the pack's per-frame times. */
object FrameClock {
    /** Index into [PetAnimation.frames] at [elapsedMs] since the animation started. */
    fun frameAt(anim: PetAnimation, elapsedMs: Long): Int {
        val total = anim.totalMs
        if (total <= 0) return 0
        if (!anim.loop && elapsedMs >= total) return anim.frames.lastIndex
        var t = if (elapsedMs < 0) 0 else elapsedMs % total
        for ((i, f) in anim.frames.withIndex()) {
            if (t < f.ms) return i
            t -= f.ms
        }
        return anim.frames.lastIndex
    }

    /** Elapsed time of the next frame change after [elapsedMs]; null when a one-shot is done. */
    fun nextBoundary(anim: PetAnimation, elapsedMs: Long): Long? {
        val total = anim.totalMs
        if (total <= 0) return null
        val e = elapsedMs.coerceAtLeast(0)
        if (!anim.loop && e >= total) return null
        val cycle = e / total
        var t = cycle * total
        for (f in anim.frames) {
            t += f.ms
            if (t > e) return t
        }
        return (cycle + 1) * total
    }

    /** Milliseconds until the picture next changes, or null. Frames that repeat a cell don't count. */
    fun nextChange(anim: PetAnimation, elapsedMs: Long): Long? {
        val now = frameAt(anim, elapsedMs)
        var t = elapsedMs
        repeat(anim.frames.size) {
            val b = nextBoundary(anim, t) ?: return null
            if (anim.frames[frameAt(anim, b)].cell != anim.frames[now].cell) return b - elapsedMs
            t = b
        }
        return nextBoundary(anim, elapsedMs)?.minus(elapsedMs)
    }
}

/**
 * When idle plays something: a still frame, and every 8–15 s one idle
 * action from the pool, picked by weight. Saves power without the stutter of a lower frame rate.
 */
class IdleRhythm(private val random: Random = Random.Default) {
    fun nextDelayMs(): Long = MIN_GAP_MS + random.nextLong(MAX_GAP_MS - MIN_GAP_MS + 1)

    fun pick(pool: List<PetIdleItem>): PetIdleItem? {
        if (pool.isEmpty()) return null
        var r = random.nextInt(pool.sumOf { it.weight })
        for (item in pool) {
            if (r < item.weight) return item
            r -= item.weight
        }
        return pool.last()
    }

    companion object {
        const val MIN_GAP_MS = 8_000L
        const val MAX_GAP_MS = 15_000L
    }
}

/**
 * What the out-of-app pet shows over time, for one state at a time:
 *
 * - **calm** states (idle, sleeping): the still first frame of the primary, and every
 *   [IdleRhythm] gap one action from [calmPool] for its time;
 * - other states: their animation at full speed (a [PetBonus] replaces it now and then);
 * - a reaction (drag, a tap) plays on top and then gives the state back;
 * - [still] (system animations off): first frame of whatever would play, nothing scheduled.
 *
 * [frame] says what to draw now and how long until the picture changes, so the caller only
 * wakes up then.
 */
class PetPlayer(private val random: Random = Random.Default) {
    /**
     * [pending] is non-null once a tokenized one-shot has reached its last frame but the host has
     * not confirmed that frame is actually on screen. [Frame.nextInMs] is null then: the host
     * confirms with [confirmShown] and draws the next base frame itself.
     */
    data class Frame(
        val anim: PetAnimation,
        val index: Int,
        val nextInMs: Long?,
        val pending: ActiveClip? = null,
    )

    private val rhythm = IdleRhythm(random)
    private var primary: PetAnimation? = null
    private var calm = false
    private var calmPool: List<PetIdleItem> = emptyList()
    /** Continuous idle rotation (`idlePool.continuous`): full cycles handed over by weight. */
    private var idleLoopPool: List<PetIdleItem> = emptyList()
    private var idleLoopLast: String? = null
    private var playing: PetAnimation? = null
    private var playStart = 0L
    private var playUntil = Long.MAX_VALUE
    private var nextPlayAt = Long.MAX_VALUE
    private var reaction: PetAnimation? = null
    private var reactionStart = 0L
    private var reactionLoops = false

    /** Identity of the current reaction, if Dart gave one. Tokenless reactions keep the old timing. */
    private var reactionClip: ActiveClip? = null

    /** A tokenless gesture reaction (drag) holds its last frame until [endReaction]. */
    private var reactionHoldLast = false

    /** Rotation pool of the current non-calm state (thinking / working). */
    private var rotationPool: List<PetIdleItem> = emptyList()
    private var rotationAvoidRepeat = true
    private var rotationAnim: PetAnimation? = null
    private var rotationStart = 0L
    private var rotationUntil = 0L
    private var rotationLast: String? = null

    /** Ordered one-shot chain of the current state (attention's success chain). */
    private var sequence: List<PetAnimation> = emptyList()
    private var sequenceIndex = 0
    private var sequenceStart = 0L

    /** One-shot bonus of a looping state: plays once, then the main loop. */
    private var onceAnim: PetAnimation? = null
    private var onceStart = 0L

    /** The bonus the new state rolled (used when its body begins). */
    private var stateBonus: PetBonus? = null

    /** A transition waiting for the running animation's loop boundary. */
    private var waitingAnim: PetAnimation? = null
    private var waitingStart = 0L
    private var waitingUntil = 0L
    private var pendingTransition: PetAnimation? = null

    /** The transition playing now. */
    private var transitionAnim: PetAnimation? = null
    private var transitionStart = 0L

    /** Set only by [frame] when the tokenized last frame was handed to the host. */
    private var reactionPending: ActiveClip? = null

    /** When [still] was first seen during a tokenized reaction; elapsed is frozen until it ends. */
    private var reactionStillAt: Long? = null
    private var reactionFrozenMs = 0L

    var still = false

    /**
     * Explicit clock update at monotonic [now]: freezes the tokenized reaction when the host
     * loop stops and resumes it without counting the paused interval. Repeated calls in the same
     * state are idempotent. Tokenless reactions keep their old timing untouched.
     */
    fun updateClock(stillNow: Boolean, now: Long) {
        if (stillNow) {
            still = true
            if (reactionClip != null && reactionStillAt == null) reactionStillAt = now
        } else {
            val frozenAt = reactionStillAt
            if (reactionClip != null && frozenAt != null) {
                reactionFrozenMs += (now - frozenAt).coerceAtLeast(0)
            }
            reactionStillAt = null
            still = false
        }
    }

    /**
     * Starts [primary] for a state; [calmPool] non-null makes it a calm state.
     * [idleLoop] non-null (and non-empty) plays idle continuously: [primary]'s full
     * loop first, then another [PetIdleItem] by weight at each cycle boundary,
     * never the same twice in a row. Other states ignore it and keep [bonus].
     */
    /**
     * Starts a state. [calmPool] non-null makes it a calm state. [idleLoop] plays idle
     * continuously; [rotationPool] rotates a non-calm state's loops at each loop boundary;
     * [sequence] plays one-shot animations in order; [bonus] is its occasional alternative.
     * [transition] plays once before the state's own body; with [waitBoundary] the animation
     * showing now first reaches its loop boundary (its shared neutral pose).
     */
    fun setState(
        primary: PetAnimation,
        calmPool: List<PetIdleItem>?,
        bonus: PetBonus?,
        now: Long,
        idleLoop: List<PetIdleItem>? = null,
        rotationPool: List<PetIdleItem>? = null,
        rotationAvoidRepeat: Boolean = true,
        sequence: List<PetAnimation>? = null,
        transition: PetAnimation? = null,
        waitBoundary: Boolean = false,
    ) {
        var boundaryAt = now
        val oldAnim = playing ?: this.primary
        if (waitBoundary && transition != null && oldAnim != null) {
            val total = oldAnim.totalMs.coerceAtLeast(1)
            val elapsed = (now - playStart).coerceAtLeast(0)
            val remaining = if (oldAnim.loop) total - elapsed % total else (total - elapsed).coerceAtLeast(0)
            boundaryAt = now + remaining
            waitingAnim = oldAnim
            waitingStart = playStart
            waitingUntil = boundaryAt
        } else {
            waitingAnim = null
        }
        this.primary = primary
        calm = calmPool != null
        this.calmPool = calmPool.orEmpty()
        idleLoopPool = if (!calm && idleLoop != null && idleLoop.isNotEmpty()) idleLoop else emptyList()
        this.rotationPool = if (!calm && rotationPool != null && rotationPool.isNotEmpty()) rotationPool else emptyList()
        this.rotationAvoidRepeat = rotationAvoidRepeat
        this.sequence = if (!calm && sequence != null) sequence else emptyList()
        stateBonus = bonus
        pendingTransition = transition
        transitionAnim = null
        rotationAnim = null
        rotationLast = null
        onceAnim = null
        if (waitingAnim != null) return
        if (transition != null) {
            pendingTransition = null
            startTransition(transition, now)
            playing = null
            playStart = now
            playUntil = Long.MAX_VALUE
            return
        }
        beginBody(now)
    }

    private fun startTransition(anim: PetAnimation, at: Long) {
        transitionAnim = anim
        transitionStart = at
        pendingTransition = null
    }

    /** Sets up the state's own loop / sequence / bonus / still frame from [now]. */
    private fun beginBody(now: Long) {
        sequenceIndex = 0
        sequenceStart = now
        onceAnim = null
        idleLoopLast = null
        playing = null
        if (calm) {
            playing = null
            nextPlayAt = now + rhythm.nextDelayMs()
            return
        }
        initBase(now)
        val bonus = stateBonus
        if (bonus != null && bonus.anims.isNotEmpty() && random.nextFloat() < bonus.chance) {
            val chosen = bonus.anims[random.nextInt(bonus.anims.size)]
            // Legacy looping bonus with no loop machinery keeps playing for the whole state.
            if (chosen.loop && sequence.isEmpty() && rotationPool.isEmpty() && idleLoopPool.isEmpty()) {
                playing = chosen
                playStart = now
                playUntil = Long.MAX_VALUE
            } else {
                onceAnim = chosen
                onceStart = now
            }
        }
    }

    /** Sets up the state's own loop / sequence / still frame from [now]. */
    private fun initBase(now: Long) {
        val p = primary ?: return
        when {
            sequence.isNotEmpty() -> {
                sequenceIndex = 0
                sequenceStart = now
            }
            rotationPool.isNotEmpty() -> {
                val first = pickRotation(null)
                rotationAnim = first?.anim ?: p
                rotationLast = rotationAnim?.name
                rotationStart = now
                rotationUntil = now + (rotationAnim?.totalMs ?: 1L).coerceAtLeast(1)
            }
            idleLoopPool.isNotEmpty() -> {
                val baseMs = idleLoopPool.firstOrNull { it.anim.name == p.name }?.ms?.takeIf { it > 0 } ?: p.totalMs
                playing = p
                playStart = now
                playUntil = now + baseMs.coerceAtLeast(1)
                idleLoopLast = p.name
            }
            else -> {
                playing = p
                playStart = now
                playUntil = Long.MAX_VALUE
            }
        }
    }

    /** A rotation pick by weight, never [lastName] when another exists. */
    private fun pickRotation(lastName: String?): PetIdleItem? {
        val pool = rotationPool
        if (pool.isEmpty()) return null
        val candidates = if (rotationAvoidRepeat) pool.filter { it.anim.name != lastName }.ifEmpty { pool } else pool
        val total = candidates.sumOf { it.weight }
        if (total <= 0) return candidates.first()
        var r = random.nextInt(total)
        for (item in candidates) {
            if (r < item.weight) return item
            r -= item.weight
        }
        return candidates.last()
    }

    /** The next continuous-idle action: by weight, never [lastName] when another exists. */
    private fun nextIdleLoop(lastName: String?): PetIdleItem? {
        val pool = idleLoopPool
        if (pool.isEmpty()) return null
        val candidates = pool.filter { it.anim.name != lastName }.ifEmpty { pool }
        val total = candidates.sumOf { it.weight }
        if (total <= 0) return candidates.first()
        var r = random.nextInt(total)
        for (item in candidates) {
            if (r < item.weight) return item
            r -= item.weight
        }
        return candidates.last()
    }

    /**
     * Plays [anim] over the state. [clip] is Dart's identity for this instance: null keeps the old
     * tokenless timing, a valid identity adds the pending/confirm lifecycle for one-shots.
     */
    fun react(anim: PetAnimation, loop: Boolean, now: Long, clip: ActiveClip? = null, holdLast: Boolean = false) {
        reaction = anim
        reactionStart = now
        reactionLoops = loop
        reactionClip = clip
        reactionHoldLast = holdLast && clip == null
        reactionPending = null
        // A tokenized reaction created while the host is still starts frozen at now so the
        // paused period before the loop resumes is not counted.
        reactionStillAt = if (clip != null && still) now else null
        reactionFrozenMs = 0
    }

    /**
     * Stops the reaction now. A tokenized reaction returns one [ClipEnd] with [ClipEndReason.CANCELLED]
     * for the caller to send or drop; a tokenless one returns null and behaves as before.
     */
    fun endReaction(): ClipEnd? {
        val ended = if (reaction != null) reactionClip?.let { ClipEnd(it, ClipEndReason.CANCELLED) } else null
        reaction = null
        reactionClip = null
        reactionHoldLast = false
        reactionPending = null
        reactionStillAt = null
        reactionFrozenMs = 0
        return ended
    }

    /**
     * Confirms that [index] of [anim] — the tokenized reaction's last frame — is actually on screen.
     * Returns the one natural end for that instance, or null when anything does not match: a stale
     * identity, another animation, a non-last frame, still mode, or a second confirmation.
     */
    fun confirmShown(clip: ActiveClip, anim: PetAnimation, index: Int): ClipEnd? {
        val r = reaction ?: return null
        if (still) return null
        if (reactionClip != clip) return null
        if (reactionPending != clip) return null
        if (reactionLoops) return null
        if (r !== anim) return null
        if (index != r.frames.lastIndex) return null
        reaction = null
        reactionClip = null
        reactionHoldLast = false
        reactionPending = null
        reactionStillAt = null
        reactionFrozenMs = 0
        return ClipEnd(clip, ClipEndReason.NATURAL)
    }

    val reacting: Boolean get() = reaction != null

    /** Token of the tokenized reaction still on screen (including pending last frame); null otherwise. */
    val activeClipToken: String? get() = if (reaction != null) reactionClip?.clipToken else null

    /**
     * True only while a tokenized one-shot is actively advancing: not still/paused, not waiting
     * for the host to confirm the last frame, and not past its total duration. A tokenless
     * reaction, a paused clock, or a finished/cancelled clip is false.
     */
    fun clipClockRunning(now: Long): Boolean {
        val clip = reactionClip ?: return false
        val r = reaction ?: return false
        if (still || reactionLoops || reactionPending == clip) return false
        return clipElapsedReadOnly(now) < r.totalMs
    }

    /** Side-effect-free elapsed read used by status; the render path still owns clock mutation. */
    private fun clipElapsedReadOnly(now: Long): Long {
        val frozenAt = reactionStillAt
        if (still) return ((frozenAt ?: now) - reactionStart - reactionFrozenMs).coerceAtLeast(0)
        val extra = if (frozenAt != null) (now - frozenAt).coerceAtLeast(0) else 0L
        return (now - reactionStart - reactionFrozenMs - extra).coerceAtLeast(0)
    }

    /** Elapsed time of a tokenized reaction; still time does not count and does not jump on resume. */
    private fun clipElapsed(now: Long): Long {
        val frozenAt = reactionStillAt
        if (still) {
            if (frozenAt == null) reactionStillAt = now
            return ((frozenAt ?: now) - reactionStart - reactionFrozenMs).coerceAtLeast(0)
        }
        if (frozenAt != null) {
            reactionFrozenMs += (now - frozenAt).coerceAtLeast(0)
            reactionStillAt = null
        }
        return (now - reactionStart - reactionFrozenMs).coerceAtLeast(0)
    }

    fun frame(now: Long): Frame? {
        reaction?.let { r ->
            val clip = reactionClip
            if (clip != null) {
                val e = clipElapsed(now)
                if (!reactionLoops && e >= r.totalMs) {
                    // Still shows the first frame and never claims the last one was presented.
                    if (still) return Frame(r, 0, null)
                    reactionPending = clip
                    return Frame(r, r.frames.lastIndex, null, clip)
                }
                if (still) return Frame(r, 0, null)
                val next = FrameClock.nextChange(r, e)
                val end = if (reactionLoops) null else r.totalMs - e
                return Frame(r, FrameClock.frameAt(r, e), listOfNotNull(next, end).minOrNull())
            }
            // Tokenless: exactly the timing this player always had.
            val e = now - reactionStart
            if (reactionLoops || e < r.totalMs) {
                if (still) return Frame(r, 0, null)
                val next = FrameClock.nextChange(r, e)
                val end = if (reactionLoops) null else r.totalMs - e
                return Frame(r, FrameClock.frameAt(r, e), listOfNotNull(next, end).minOrNull())
            }
            // A gesture reaction (drag) holds its last frame until the hold ends.
            if (reactionHoldLast && !reactionLoops && e >= r.totalMs) {
                if (still) return Frame(r, 0, null)
                return Frame(r, r.frames.lastIndex, null)
            }
            reaction = null
        }
        val p = primary ?: return null
        // Waiting for the showing animation's loop boundary before a transition plays.
        waitingAnim?.let { a ->
            if (now < waitingUntil) {
                if (still) return Frame(a, 0, null)
                val e = (now - waitingStart).coerceAtLeast(0)
                val next = FrameClock.nextChange(a, e)
                return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(next, waitingUntil - now).minOrNull())
            }
            waitingAnim = null
            val tr = pendingTransition
            pendingTransition = null
            if (tr != null) startTransition(tr, waitingUntil) else beginBody(waitingUntil)
        }
        // The transition clip playing now; its end starts the state's own body.
        transitionAnim?.let { tr ->
            val e = (now - transitionStart).coerceAtLeast(0)
            if (e >= tr.totalMs) {
                transitionAnim = null
                beginBody(transitionStart + tr.totalMs)
            } else {
                if (still) return Frame(tr, 0, null)
                val next = FrameClock.nextChange(tr, e)
                val end = tr.totalMs - e
                return Frame(tr, FrameClock.frameAt(tr, e), listOfNotNull(next, end).minOrNull())
            }
        }
        if (!calm) {
            onceAnim?.let { a ->
                val e = (now - onceStart).coerceAtLeast(0)
                if (e >= a.totalMs) {
                    onceAnim = null
                } else {
                    if (still) return Frame(a, 0, null)
                    val next = FrameClock.nextChange(a, e)
                    val end = a.totalMs - e
                    return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(next, end).minOrNull())
                }
            }
            if (sequence.isNotEmpty()) {
                if (still) return Frame(sequence.first(), 0, null)
                var idx = sequenceIndex.coerceIn(0, sequence.lastIndex)
                var a = sequence[idx]
                while (true) {
                    val e = now - sequenceStart
                    if (e < a.totalMs) {
                        val next = FrameClock.nextChange(a, e)
                        val end = a.totalMs - e
                        return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(next, end).minOrNull())
                    }
                    if (idx >= sequence.lastIndex) return Frame(a, a.frames.lastIndex, null)
                    sequenceStart += a.totalMs
                    idx++
                    sequenceIndex = idx
                    a = sequence[idx]
                }
            }
            if (rotationPool.isNotEmpty()) {
                if (now >= rotationUntil) {
                    val nextItem = pickRotation(rotationLast)
                    if (nextItem != null) {
                        rotationAnim = nextItem.anim
                        rotationLast = nextItem.anim.name
                        rotationStart = now
                        rotationUntil = now + nextItem.anim.totalMs.coerceAtLeast(1)
                    }
                }
                val a = rotationAnim ?: p
                if (still) return Frame(a, 0, null)
                val e = (now - rotationStart).coerceAtLeast(0)
                val next = FrameClock.nextChange(a, e)
                val end = (rotationUntil - now).takeIf { it > 0 }
                return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(next, end).minOrNull())
            }
            if (idleLoopPool.isNotEmpty()) {
                if (still) return Frame(p, 0, null)
                var a = playing ?: p
                if (now >= playUntil) {
                    val next = nextIdleLoop(idleLoopLast)
                    if (next != null) {
                        playing = next.anim
                        idleLoopLast = next.anim.name
                        playStart = now
                        val ms = next.ms.takeIf { it > 0 } ?: next.anim.totalMs
                        playUntil = now + ms.coerceAtLeast(1)
                        a = next.anim
                    }
                }
                val e = (now - playStart).coerceAtLeast(0)
                val next = FrameClock.nextChange(a, e)
                val end = (playUntil - now).takeIf { it > 0 }
                return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(next, end).minOrNull())
            }
            val a = playing ?: p
            if (still) return Frame(a, 0, null)
            val e = now - playStart
            return Frame(a, FrameClock.frameAt(a, e), FrameClock.nextChange(a, e))
        }
        if (still) return Frame(p, 0, null)
        playing?.let { a ->
            if (now < playUntil) {
                val e = now - playStart
                val next = listOfNotNull(FrameClock.nextChange(a, e), playUntil - now).minOrNull()
                return Frame(a, FrameClock.frameAt(a, e), next)
            }
            playing = null
            nextPlayAt = now + rhythm.nextDelayMs()
        }
        if (now >= nextPlayAt) {
            val item = rhythm.pick(calmPool)
            if (item != null) {
                playing = item.anim
                playStart = now
                playUntil = now + item.ms
                return frame(now)
            }
            nextPlayAt = now + rhythm.nextDelayMs()
        }
        return Frame(p, 0, nextPlayAt - now)
    }
}
