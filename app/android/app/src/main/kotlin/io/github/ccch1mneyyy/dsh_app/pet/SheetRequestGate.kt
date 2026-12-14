package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Binds an asynchronous sheet request to the window ticket and loaded pack that issued it.
 * A callback may only run while that exact ticket is still owned and the same loaded pack is
 * current: teardown, a rebuilt window (new generation/ticket) or a pack reload all reject it.
 */
internal class SheetRequestGate(
    private val ticket: OverlayWindowOwner.Ticket?,
    private val loaded: Any?,
) {
    fun accepts(
        owner: OverlayWindowOwner,
        currentTicket: OverlayWindowOwner.Ticket?,
        currentLoaded: Any?,
    ): Boolean =
        owner.owns(currentTicket) &&
            owner.owns(ticket) &&
            loaded === currentLoaded
}
