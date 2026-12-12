package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Gates snapshots by producer and revision (VP §7.4/§7.5).
 *
 * - A producer token that is not the current one is refused: an old Flutter
 *   engine must not keep drawing.
 * - Within one producer, a snapshot whose `presentationRevision` is not newer
 *   than the last accepted is dropped (equal = duplicate, lower = out of order).
 * - A legacy snapshot without a revision is accepted until the producer has
 *   sent one with a revision; afterwards it would be stale by definition.
 * - Attaching a new producer resets both, so a reconnected engine starts clean.
 */
internal class PresentationGate {
    private var producer = 0L
    private var lastRevision = -1L
    private var hasRevision = false

    fun attach(token: Long) {
        producer = token
        lastRevision = -1L
        hasRevision = false
    }

    fun detach(token: Long) {
        if (producer != token) return
        producer = 0L
        lastRevision = -1L
        hasRevision = false
    }

    fun owns(token: Long): Boolean = producer != 0L && producer == token

    fun accept(token: Long, revision: Long?): Boolean {
        if (!owns(token)) return false
        if (revision == null) return !hasRevision
        if (revision <= lastRevision) return false
        lastRevision = revision
        hasRevision = true
        return true
    }

    val currentProducer: Long get() = producer
    val currentRevision: Long get() = lastRevision
}
