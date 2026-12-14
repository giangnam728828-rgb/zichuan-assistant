package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * R1: a sheet callback captured at request time must not run for a window that has been torn
 * down or rebuilt, even when the rebuilt window shares the same loaded pack object.
 */
class SheetRequestGateTest {
    private class Host

    private fun install(owner: OverlayWindowOwner, host: Any): OverlayWindowOwner.Ticket {
        assertTrue(owner.begin(host))
        val ticket = owner.claim(OverlayWindowOwner.Role.PET)!!
        assertTrue(owner.install(ticket, { true }, {}))
        return ticket
    }

    @Test fun sameWindowSameLoadedIsAccepted() {
        val owner = OverlayWindowOwner("gate-same")
        val loaded = Any()
        val ticket = install(owner, Host())
        assertTrue(SheetRequestGate(ticket, loaded).accepts(owner, ticket, loaded))
    }

    @Test fun oldTicketAfterTeardownIsRejected() {
        val owner = OverlayWindowOwner("gate-teardown")
        val loaded = Any()
        val ticket = install(owner, Host())
        owner.retire()
        assertFalse(SheetRequestGate(ticket, loaded).accepts(owner, ticket, loaded))
    }

    @Test fun oldTicketAfterNewWindowIsRejectedEvenWithSameLoaded() {
        val owner = OverlayWindowOwner("gate-new-window")
        val loaded = Any()
        val old = install(owner, Host())
        owner.retire()
        val next = install(owner, Host())
        assertFalse(SheetRequestGate(old, loaded).accepts(owner, next, loaded))
    }

    @Test fun nullCurrentTicketIsRejected() {
        val owner = OverlayWindowOwner("gate-null")
        val loaded = Any()
        val ticket = install(owner, Host())
        assertFalse(SheetRequestGate(ticket, loaded).accepts(owner, null, loaded))
    }

    @Test fun newTicketWithSameLoadedIsAccepted() {
        val owner = OverlayWindowOwner("gate-next")
        val loaded = Any()
        val old = install(owner, Host())
        owner.retire()
        val next = install(owner, Host())
        assertTrue(SheetRequestGate(next, loaded).accepts(owner, next, loaded))
        assertFalse(SheetRequestGate(old, loaded).accepts(owner, next, loaded))
    }
}
