package io.github.ccch1mneyyy.dsh_app.pet

/**
 * The minimal drag reaction order: cancel (and optionally publish) whatever reaction is running
 * before the drag's own tokenless reaction starts. `end`/`cancel` close that drag reaction the
 * same way; teardown never goes through this path (it drops the end silently).
 */
internal class DragReactionSequence(
    private val cancelAndPublish: () -> Unit,
    private val startDragReaction: () -> Unit,
) {
    fun begin() {
        cancelAndPublish()
        startDragReaction()
    }

    fun end() = cancelAndPublish()

    fun cancel() = cancelAndPublish()
}
