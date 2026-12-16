package io.github.ccch1mneyyy.dsh_app.pet

/**
 * S7 Companion takeover commit boundary.
 *
 * Geometry computation and synchronous renderer construction happen before any takeover side
 * effect: a geometry miss or a renderer constructor failure leaves the pixel loop, the clip
 * broker and the running clip untouched. Only after the renderer constructor has fully returned
 * is the fixed commit sequence run:
 *
 * `stopLoop → broker.reset("companion") → drop player.endReaction() result → clips.reset()
 * → attach/start renderer → publishStatus`
 *
 * Pure Kotlin so the order and the failure boundary are JVM-tested with fake collaborators.
 */
internal sealed interface CompanionTakeoverResult<out R> {
    data class Committed<R>(val renderer: R) : CompanionTakeoverResult<R>
    object Unavailable : CompanionTakeoverResult<Nothing>
    data class Failed(val error: RuntimeException) : CompanionTakeoverResult<Nothing>
}

internal class CompanionTakeover<G : Any, R : Any>(
    private val active: () -> Boolean,
    private val computeGeometry: () -> G?,
    private val createRenderer: (G) -> R,
    private val stopLoop: () -> Unit,
    private val resetBroker: () -> Unit,
    private val discardEndReaction: () -> Unit,
    private val resetClips: () -> Unit,
    private val attachAndStart: (G, R) -> Unit,
    private val publishStatus: () -> Unit,
) {
    fun takeOver(): CompanionTakeoverResult<R> {
        if (active()) return CompanionTakeoverResult.Unavailable
        val geometry = computeGeometry() ?: return CompanionTakeoverResult.Unavailable
        val renderer = try {
            createRenderer(geometry)
        } catch (failure: RuntimeException) {
            return CompanionTakeoverResult.Failed(failure)
        }
        stopLoop()
        resetBroker()
        discardEndReaction()
        resetClips()
        attachAndStart(geometry, renderer)
        publishStatus()
        return CompanionTakeoverResult.Committed(renderer)
    }
}

/**
 * Fence for Companion renderer callbacks. It is independent of [WindowEpoch]: a Companion
 * takeover/exit advances the renderer epoch while the native pet window epoch stays as is.
 */
internal class CompanionCallbackFence {
    private var epoch = 0L

    val currentEpoch: Long get() = epoch

    fun advance(): Long = ++epoch

    fun isCurrent(capturedEpoch: Long, sameView: Boolean, ticketAlive: Boolean): Boolean =
        capturedEpoch == epoch && sameView && ticketAlive
}
