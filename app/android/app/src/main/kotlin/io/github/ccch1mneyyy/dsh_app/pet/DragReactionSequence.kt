package io.github.ccch1mneyyy.dsh_app.pet

/**
 * The drag reaction order: cancel (and optionally publish) whatever reaction is running before
 * the drag's own tokenless reaction starts. [begin] starts the gesture (direction 0: no side yet,
 * or the pack's plain `drag`); [direction] restarts it with the side the gesture turned to;
 * [end]/[cancel] close it the same way. Teardown never goes through this path (it drops the end
 * silently).
 */
internal class DragReactionSequence(
    private val cancelAndPublish: () -> Unit,
    private val startDragReaction: (Int) -> Unit,
) {
    private var active = false
    private var direction = Int.MIN_VALUE

    fun begin() {
        cancelAndPublish()
        active = true
        direction = 0
        startDragReaction(0)
    }

    /** This gesture's side changed (-1 left, 0 none, 1 right); restarts its clip. */
    fun turn(dir: Int) {
        if (!active || dir == direction) return
        cancelAndPublish()
        direction = dir
        startDragReaction(dir)
    }

    fun end() {
        active = false
        direction = Int.MIN_VALUE
        cancelAndPublish()
    }

    fun cancel() = end()
}
