package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** S7 T01/T02/T09: internal windowEpoch, snapshot isolation, late epoch callbacks and MAX bound. */
class S7WindowEpochTest {
    private class FakeScheduler : ClipScheduler {
        var now = 0L
        private var serial = 0L
        private val tasks = mutableListOf<Pair<Long, Pair<Long, () -> Unit>>>()

        override fun now(): Long = now

        override fun schedule(delayMs: Long, task: () -> Unit): ClipTimer {
            val id = ++serial
            val entry = (now + delayMs) to (id to task)
            tasks.add(entry)
            return object : ClipTimer {
                override fun cancel() { tasks.remove(entry) }
            }
        }

        fun advance(ms: Long) {
            now += ms
            while (true) {
                val due = tasks.filter { it.first <= now }.minByOrNull { it.first } ?: break
                tasks.remove(due)
                due.second.second()
            }
        }

        val pendingCount: Int get() = tasks.size
    }

    private fun anim(name: String = "react-left", ms: Int = 2000) = PetAnimation(
        name = name,
        sheet = "sheet.png",
        frameW = 64,
        frameH = 64,
        cols = 1,
        box = PetBox(0f, 0f, 64f, 64f),
        frames = listOf(PetFrame(0, ms)),
        loop = false,
    )

    private fun pack(animations: Map<String, PetAnimation> = mapOf("react-left" to anim(), "react-right" to anim("react-right"))) =
        PetPack(
            id = "p",
            name = "p",
            pixelArt = true,
            scale = 1,
            canvasW = 64,
            canvasH = 64,
            anchorX = 32f,
            baseline = 60f,
            contentBox = PetBox(0f, 0f, 64f, 64f),
            animations = animations,
            states = mapOf("idle" to listOf("react-left")),
            tiers = emptyMap(),
            reactions = mapOf("tapLeft" to listOf("react-left"), "tapRight" to listOf("react-right")),
            playMs = emptyMap(),
            wideBox = null,
            idlePool = emptyList(),
            bonus = null,
        )

    private fun ticket(): OverlayWindowOwner.Ticket {
        val owner = OverlayWindowOwner()
        owner.begin("host")
        return owner.claim(OverlayWindowOwner.Role.PET)!!
    }

    private inner class BrokerHost(initialWindowEpoch: Long = 0L) {
        val epoch = WindowEpoch(initialWindowEpoch)
        val scheduler = FakeScheduler()
        val payloads = mutableListOf<Map<String, Any?>>()
        val callbacks = mutableListOf<(ClipRequestReply) -> Unit>()
        val tokenized = mutableListOf<Pair<PendingClipRequest, ActiveClip>>()
        val fallbacks = mutableListOf<PendingClipRequest>()
        val settled = mutableListOf<Pair<Long, ClipSettleOutcome>>()
        val diagnostics = mutableListOf<String>()
        var packed: PetPack? = pack()
        var loaded: Any? = Any()
        var loadedKey: String? = "p@medium"
        var packKey: String? = "p@medium"
        var ticketAlive = true

        val broker = ClipRequestBroker(
            scheduler = scheduler,
            sendRequest = { payload, reply ->
                payloads += payload
                callbacks += reply
            },
            canPlay = { snapshot ->
                ClipSnapshotGuard.canPlay(
                    snapshot = snapshot,
                    ticketAlive = ticketAlive,
                    companionRendering = false,
                    loaded = loaded,
                    loadedKey = loadedKey,
                    packKey = packKey,
                    pack = packed,
                    currentWindowEpoch = epoch.value,
                    windowEpochTerminal = epoch.terminal,
                )
            },
            playTokenized = { snapshot, clip -> tokenized += snapshot to clip },
            playFallback = { snapshot -> fallbacks += snapshot },
            publishStatus = {},
            settle = { id, outcome -> settled += id to outcome },
            diagnose = { diagnostics += it },
        )
    }

    private fun spec(host: BrokerHost, animation: PetAnimation = anim(), loaded: Any? = host.loaded) = ClipRequestSpec(
        kind = ClipRequestKind.TAP_LEFT,
        animation = animation,
        ticket = ticket(),
        loaded = loaded,
        loadedKey = host.loadedKey,
        packKey = host.packKey,
        windowEpoch = host.epoch.value,
    )

    private fun grant(token: String = "ov-1-1", generation: Long = 2L) =
        ClipRequestReply.Success(mapOf("accept" to true, "clipToken" to token, "runGeneration" to generation))

    @Test
    fun t01_epochStartsAtZeroAndAdvancesExactlyOncePerBoundary() {
        val epoch = WindowEpoch()
        assertEquals(0L, epoch.value)
        assertFalse(epoch.terminal)
        assertEquals(1L, epoch.advance())
        assertEquals(2L, epoch.advance())
        // Two independent boundary calls advance twice: no missed or duplicate increments inside one call.
        val before = epoch.value
        val first = epoch.advance()
        val second = epoch.advance()
        assertEquals(before + 1, first)
        assertEquals(before + 2, second)
    }

    @Test
    fun t01_epochSaturatesAtLongMaxWithoutWrapAndStaysTerminal() {
        val epoch = WindowEpoch(Long.MAX_VALUE - 2)
        assertEquals(Long.MAX_VALUE - 1, epoch.advance())
        assertFalse(epoch.terminal)
        assertEquals(Long.MAX_VALUE, epoch.advance())
        assertTrue(epoch.terminal)
        // MAX is terminal: further boundaries never overflow back to negative/zero.
        repeat(5) { assertEquals(Long.MAX_VALUE, epoch.advance()) }
        assertEquals(Long.MAX_VALUE, epoch.value)
        assertTrue(epoch.terminal)

        val already = WindowEpoch(Long.MAX_VALUE)
        assertTrue(already.terminal)
        assertEquals(Long.MAX_VALUE, already.advance())
    }

    @Test
    fun t01_snapshotGuardChecksCurrentEpochAndTerminalIdentity() {
        val host = BrokerHost()
        val animation = anim()
        val loaded = host.loaded
        val p = pack(mapOf("react-left" to animation, "react-right" to anim("react-right")))
        val snapshot = PendingClipRequest(
            requestId = 1L,
            kind = ClipRequestKind.TAP_LEFT,
            animation = animation,
            durationMs = animation.totalMs,
            ticket = ticket(),
            loaded = loaded,
            loadedKey = "p@medium",
            packKey = "p@medium",
            windowEpoch = 4L,
        )
        fun canPlay(current: Long, terminal: Boolean = false, snap: PendingClipRequest = snapshot) =
            ClipSnapshotGuard.canPlay(
                snapshot = snap,
                ticketAlive = true,
                companionRendering = false,
                loaded = loaded,
                loadedKey = "p@medium",
                packKey = "p@medium",
                pack = p,
                currentWindowEpoch = current,
                windowEpochTerminal = terminal,
            )

        assertTrue(canPlay(4L))
        assertFalse(canPlay(3L))
        assertFalse(canPlay(5L))
        assertFalse(canPlay(4L, terminal = true))
        // A snapshot captured at MAX can never be a playable identity.
        assertFalse(canPlay(Long.MAX_VALUE))
        assertFalse(canPlay(Long.MAX_VALUE, terminal = true))
        assertTrue(host.epoch.value == 0L)
    }

    @Test
    fun t01_samePackIdReloadWithNewLoadedObjectRejectsOldSnapshotAndAcceptsNewEpoch() {
        val host = BrokerHost()
        val pack = pack()
        val oldLoaded = Any()
        val newLoaded = Any()
        host.packed = pack
        host.loaded = oldLoaded
        val snapshot = PendingClipRequest(
            requestId = 1L,
            kind = ClipRequestKind.TAP_LEFT,
            animation = pack.animations["react-left"]!!,
            durationMs = pack.animations["react-left"]!!.totalMs,
            ticket = ticket(),
            loaded = oldLoaded,
            loadedKey = "p@medium",
            packKey = "p@medium",
            windowEpoch = host.epoch.value,
        )

        // Reload succeeded with the same packKey string but a new loaded object and a new window epoch.
        host.loaded = newLoaded
        host.epoch.advance()
        fun canPlay(snap: PendingClipRequest) = ClipSnapshotGuard.canPlay(
            snapshot = snap,
            ticketAlive = true,
            companionRendering = false,
            loaded = host.loaded,
            loadedKey = host.loadedKey,
            packKey = host.packKey,
            pack = pack,
            currentWindowEpoch = host.epoch.value,
            windowEpochTerminal = host.epoch.terminal,
        )
        assertFalse("old loaded identity rejected even with same packKey", canPlay(snapshot))
        assertFalse("new epoch alone rejects old snapshot", canPlay(snapshot.copy(loaded = newLoaded)))

        val fresh = snapshot.copy(requestId = 2L, loaded = newLoaded, windowEpoch = host.epoch.value)
        assertTrue("new snapshot in the new window epoch is valid", canPlay(fresh))
    }

    @Test
    fun t02_oldEpochGrantAndFallbackCannotPlayAndDoNotAffectNewPending() {
        val host = BrokerHost()
        val oldAnim = anim()
        host.broker.begin(spec(host, oldAnim))
        val oldReply = host.callbacks.single()
        assertEquals(0L, host.broker.pending!!.windowEpoch)

        // Lifecycle boundary: epoch advances, broker reset settles old pending once as FALLBACK.
        host.epoch.advance()
        host.broker.reset("removeWindows")
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertEquals("reset never plays tokenless fallback", 0, host.fallbacks.size)
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.scheduler.pendingCount)

        // New pending in the new epoch.
        val newAnim = host.packed!!.animations["react-left"]!!
        host.broker.begin(spec(host, newAnim))
        assertEquals(2L, host.broker.pending!!.requestId)

        // Old epoch callback arrives late and must be ignored completely.
        oldReply(grant("ov-old", 1))
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(2L, host.broker.pending!!.requestId)
        assertSame(newAnim, host.broker.pending!!.animation)
        assertTrue(host.diagnostics.any { it == "clip_reply_late:1" })

        // The new request can still be granted in the current epoch.
        host.callbacks.last()(grant("ov-new", 2))
        assertEquals(1, host.tokenized.size)
        assertEquals("ov-new", host.tokenized.single().second.clipToken)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK, 2L to ClipSettleOutcome.STARTED), host.settled)
        // requestId continues across reset/reload boundaries.
        assertEquals(2L, host.broker.nextRequestId)
    }

    @Test
    fun t02_epochNRequestGrantedAfterBoundaryIsRejectedWithoutPlayback() {
        val host = BrokerHost()
        host.broker.begin(spec(host))
        val reply = host.callbacks.single()
        // The window generation advances without a broker reset (simulates stale callback after new epoch).
        host.epoch.advance()
        reply(grant("ov-1-1", 2))
        assertEquals(0, host.tokenized.size)
        assertEquals("snapshot_invalid fallback does not play tokenless", 0, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        assertEquals(BrokerPhase.RESOLVED, host.broker.phase)
    }

    @Test
    fun t02_timeoutInOldEpochNeverPlaysTokenlessAndStillSettlesFallbackOnce() {
        val host = BrokerHost()
        host.broker.begin(spec(host))
        host.epoch.advance()
        host.scheduler.advance(150)
        assertEquals(0, host.fallbacks.size)
        assertEquals(0, host.tokenized.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)
        host.scheduler.advance(1000)
        assertEquals(1, host.settled.size)
    }

    @Test
    fun t09_saturatedEpochNeverRestoresOldSnapshotOrNewIdentityAsPlayable() {
        val host = BrokerHost(initialWindowEpoch = Long.MAX_VALUE - 1)
        host.broker.begin(spec(host))
        val oldReply = host.callbacks.single()
        assertEquals(Long.MAX_VALUE - 1, host.broker.pending!!.windowEpoch)

        host.epoch.advance()
        assertTrue(host.epoch.terminal)
        assertEquals(Long.MAX_VALUE, host.epoch.value)
        // No overflow or wrap on repeated boundaries.
        host.epoch.advance()
        assertEquals(Long.MAX_VALUE, host.epoch.value)

        // Old MAX-1 snapshot rejected even though a reply is valid.
        oldReply(grant("ov-max", 3))
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(listOf(1L to ClipSettleOutcome.FALLBACK), host.settled)

        // A new request captured at the terminal MAX epoch is never playable either.
        host.broker.begin(spec(host))
        assertEquals(Long.MAX_VALUE, host.broker.pending!!.windowEpoch)
        host.callbacks.last()(grant("ov-terminal", 4))
        assertEquals(0, host.tokenized.size)
        assertEquals(0, host.fallbacks.size)
        assertEquals(2, host.settled.size)
        assertTrue(host.settled.all { it.second == ClipSettleOutcome.FALLBACK })
    }
}
