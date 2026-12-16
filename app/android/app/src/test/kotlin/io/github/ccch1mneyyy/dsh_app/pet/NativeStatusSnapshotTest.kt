package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** S8.1: native statusVersion authority and always-present six-key status contract. */
class NativeStatusSnapshotTest {
    private fun anim(vararg ms: Int, loop: Boolean = false, name: String = "a") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        ms.mapIndexed { i, m -> PetFrame(i, m) }, loop,
    )

    private fun clip(token: String = "clip-1", generation: Long = 7L) = ActiveClip.of(token, generation)!!

    private val base = linkedMapOf<String, Any?>(
        "enabled" to true,
        "alwaysShow" to false,
        "permission" to "granted",
        "canDraw" to true,
        "accessibility" to false,
        "snoozed" to false,
        "userPaused" to false,
        "positionLocked" to false,
        "showing" to true,
        "why" to "shown",
        "errorCode" to null,
        "usable" to true,
        "pack" to "p@medium",
        "loadStage" to "loaded",
        "host" to "application",
        "addResult" to "ok",
        "service" to false,
        "sdk" to 35,
        "manufacturer" to "vivo",
    )

    @Test
    fun s8_firstSnapshotIsVersionZeroAndUnchangedRepeatKeepsVersion() {
        val snapshot = NativeStatusSnapshot()
        val first = snapshot.snapshot(base, windowEpoch = 0L, activeClipToken = null, clipClockRunning = false,
            companionRendering = false, windowAttached = true)
        assertEquals(0L, first["statusVersion"])
        val second = snapshot.snapshot(base, windowEpoch = 0L, activeClipToken = null, clipClockRunning = false,
            companionRendering = false, windowAttached = true)
        assertEquals(0L, second["statusVersion"])
        assertEquals(first, second)
        assertFalse(snapshot.terminal)
    }

    @Test
    fun s8_anyOldFieldChangeIncrementsVersionButVersionItselfNeverDoes() {
        for ((key, value) in listOf(
            "enabled" to false,
            "alwaysShow" to true,
            "permission" to "denied",
            "canDraw" to false,
            "accessibility" to true,
            "snoozed" to true,
            "userPaused" to true,
            "positionLocked" to true,
            "showing" to false,
            "why" to "paused",
            "errorCode" to "disabled",
            "usable" to false,
            "pack" to "q@large",
            "loadStage" to "loading",
            "host" to "accessibility",
            "addResult" to "failed",
            "service" to true,
            "sdk" to 36,
            "manufacturer" to "xiaomi",
        )) {
            val snapshot = NativeStatusSnapshot()
            val initial = snapshot.snapshot(base, 0L, null, false, false, true)
            assertEquals(0L, initial["statusVersion"])
            val changed = LinkedHashMap(base).apply { put(key, value) }
            val next = snapshot.snapshot(changed, 0L, null, false, false, true)
            assertEquals("changing $key must increment", 1L, next["statusVersion"])
            // Repeating the same map (which already carries the previous version in statusVersion)
            // is idempotent and never increments because of the version field itself.
            val again = snapshot.snapshot(changed, 0L, null, false, false, true)
            assertEquals(1L, again["statusVersion"])
            assertEquals(next, again)
        }
    }

    @Test
    fun s8_eachSixKeyFieldChangeIncrementsVersionIndependently() {
        data class State(
            val epoch: Long,
            val token: String?,
            val clock: Boolean,
            val companion: Boolean,
            val attached: Boolean,
        )
        val initial = State(0L, null, false, false, true)
        val changes = listOf(
            initial.copy(epoch = 1L),
            initial.copy(token = "clip-1"),
            initial.copy(clock = true),
            initial.copy(companion = true),
            initial.copy(attached = false),
        )
        val snapshot = NativeStatusSnapshot()
        var version = 0L
        snapshot.snapshot(base, 0L, null, false, false, true)
        for (change in changes) {
            val map = snapshot.snapshot(base, change.epoch, change.token, change.clock, change.companion, change.attached)
            version++
            assertEquals("change $change", version, map["statusVersion"])
            // Repeating the same six-key state never increments.
            val repeat = snapshot.snapshot(base, change.epoch, change.token, change.clock, change.companion, change.attached)
            assertEquals(version, repeat["statusVersion"])
            // Return to initial so each key is proven independently.
            snapshot.snapshot(base, 0L, null, false, false, true)
            version++
        }
    }

    @Test
    fun s8_sixKeysAreAlwaysPresentWithStrictTypesEvenWithoutCompanionEndpoint() {
        val snapshot = NativeStatusSnapshot()
        val map = snapshot.snapshot(base, windowEpoch = 0L, activeClipToken = null, clipClockRunning = false,
            companionRendering = false, windowAttached = false)
        assertTrue(map.keys.containsAll(setOf(
            "statusVersion", "windowEpoch", "activeClipToken", "clipClockRunning",
            "companionRendering", "windowAttached",
        )))
        assertTrue(map.containsKey("activeClipToken"))
        assertNull(map["activeClipToken"])
        assertTrue(map["statusVersion"] is Long)
        assertTrue(map["windowEpoch"] is Long)
        assertTrue(map["clipClockRunning"] is Boolean)
        assertTrue(map["companionRendering"] is Boolean)
        assertTrue(map["windowAttached"] is Boolean)
        assertEquals(false, map["companionRendering"])
        assertEquals(false, map["windowAttached"])
        // Dart's strict parser accepts 0..Long.MAX_VALUE for the counters and null|String token.
        assertTrue((map["statusVersion"] as Long) in 0L..Long.MAX_VALUE)
        assertTrue((map["windowEpoch"] as Long) in 0L..Long.MAX_VALUE)
    }

    @Test
    fun s8_windowEpochComesDirectlyFromWindowEpoch() {
        val epoch = WindowEpoch()
        val snapshot = NativeStatusSnapshot()
        assertEquals(0L, snapshot.snapshot(base, epoch.value, null, false, false, true)["windowEpoch"])
        epoch.advance()
        assertEquals(1L, snapshot.snapshot(base, epoch.value, null, false, false, true)["windowEpoch"])
        assertEquals(1L, snapshot.statusVersion)
        epoch.advance()
        assertEquals(2L, snapshot.snapshot(base, epoch.value, null, false, false, true)["windowEpoch"])
        assertEquals(2L, snapshot.statusVersion)
        assertEquals(Long.MAX_VALUE, WindowEpoch(Long.MAX_VALUE).advance())
    }

    @Test
    fun s8_maxVersionIsTerminalAndNeverOverflowsOrWraps() {
        val snapshot = NativeStatusSnapshot(Long.MAX_VALUE)
        assertTrue(snapshot.terminal)
        val first = snapshot.snapshot(base, 0L, null, false, false, true)
        assertEquals(Long.MAX_VALUE, first["statusVersion"])
        val changed = LinkedHashMap(base).apply { put("why", "paused") }
        val next = snapshot.snapshot(changed, 1L, "clip-1", true, true, false)
        assertEquals(Long.MAX_VALUE, next["statusVersion"])
        assertEquals("paused", next["why"])
        repeat(5) {
            val again = snapshot.snapshot(changed, 1L, "clip-1", true, true, false)
            assertEquals(Long.MAX_VALUE, again["statusVersion"])
            assertNotEquals(0L, again["statusVersion"])
            assertNotEquals(-1L, again["statusVersion"])
        }
        assertTrue(snapshot.terminal)
    }

    @Test
    fun s8_productionProjectionReadsRealPlayerIdentity() {
        val idle = anim(100, loop = true, name = "idle")
        val tap = anim(200, name = "tap")
        val player = PetPlayer(Random(2)).apply { setState(idle, emptyList(), null, 0) }
        val snapshot = NativeStatusSnapshot()

        // Tokenless reaction: no identity, clock false.
        player.react(tap, loop = false, now = 0)
        var status = snapshot.snapshot(base, 0L, player, nowMs = 50, companionRendering = false, windowAttached = true)
        assertTrue(status.containsKey("activeClipToken"))
        assertNull(status["activeClipToken"])
        assertEquals(false, status["clipClockRunning"])

        // Tokenized reaction: token from the player and clock running while advancing.
        player.react(tap, loop = false, now = 0, clip = clip("ov-1-2", 2))
        status = snapshot.snapshot(base, 0L, player, nowMs = 50, companionRendering = false, windowAttached = true)
        assertEquals("ov-1-2", status["activeClipToken"])
        assertEquals(true, status["clipClockRunning"])

        // A pure query at the same time does not churn the version.
        val repeat = snapshot.snapshot(base, 0L, player, nowMs = 50, companionRendering = false, windowAttached = true)
        assertEquals(status["statusVersion"], repeat["statusVersion"])
        assertEquals(status, repeat)
    }
}
