package io.github.ccch1mneyyy.dsh_app.pet

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/**
 * S8.3: production status projection vs the shared Native/Dart six-key sample.
 * Both this test and Dart's s8_native_status_test.dart read the exact same file:
 * app/test/fixtures/native_status_sample.json.
 */
class S8NativeStatusWiringTest {
    private fun anim(ms: Int, loop: Boolean = false, name: String = "tap") = PetAnimation(
        name, "$name.png", 8, 8, 10, PetBox(0f, 0f, 8f, 8f),
        listOf(PetFrame(0, ms)), loop,
    )

    private fun fixtureFile(): File {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        repeat(8) {
            val direct = File(dir, "test/fixtures/native_status_sample.json")
            if (direct.isFile) return direct
            val nested = File(dir, "app/test/fixtures/native_status_sample.json")
            if (nested.isFile) return nested
            dir = dir?.parentFile
        }
        error("shared fixture app/test/fixtures/native_status_sample.json not found from ${System.getProperty("user.dir")}")
    }

    /** Minimal flat-object parser: the shared sample has one key per line. */
    private fun parseFlatJson(text: String): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val regex = Regex("^\\s*\"([^\"]+)\"\\s*:\\s*(.*)$")
        for (line in text.lines()) {
            val match = regex.matchEntire(line) ?: continue
            val key = match.groupValues[1]
            var raw = match.groupValues[2].trim()
            if (raw.endsWith(",")) raw = raw.dropLast(1).trim()
            if (raw.endsWith("}")) raw = raw.dropLast(1).trim()
            if (raw.endsWith(",")) raw = raw.dropLast(1).trim()
            out[key] = when {
                raw == "null" -> null
                raw == "true" -> true
                raw == "false" -> false
                raw.startsWith("\"") && raw.endsWith("\"") -> raw.substring(1, raw.length - 1)
                else -> raw.toLongOrNull() ?: error("unsupported fixture value for $key: $raw")
            }
        }
        return out
    }

    private val sixKeys = setOf(
        "statusVersion", "windowEpoch", "activeClipToken",
        "clipClockRunning", "companionRendering", "windowAttached",
    )

    @Test
    fun s8_sharedFixtureHasStrictSixKeyContractTypes() {
        val path = fixtureFile()
        assertTrue(path.canonicalPath.endsWith("app/test/fixtures/native_status_sample.json"))
        val sample = parseFlatJson(path.readText())
        assertTrue(sample.keys.containsAll(sixKeys))
        assertTrue(sample["statusVersion"] is Long)
        assertTrue(sample["windowEpoch"] is Long)
        assertTrue(sample["activeClipToken"] is String)
        assertTrue(sample["clipClockRunning"] is Boolean)
        assertTrue(sample["companionRendering"] is Boolean)
        assertTrue(sample["windowAttached"] is Boolean)
    }

    @Test
    fun s8_productionSnapshotReproducesSharedFixtureExactly() {
        val sample = parseFlatJson(fixtureFile().readText())
        val base = LinkedHashMap<String, Any?>()
        for ((k, v) in sample) if (k !in sixKeys) base[k] = v

        val epoch = WindowEpoch()
        repeat(3) { epoch.advance() }
        assertEquals(3L, epoch.value)

        val idle = anim(1000, loop = true, name = "idle")
        val tap = anim(2000, name = "tap")
        val player = PetPlayer(Random(2)).apply { setState(idle, emptyList(), null, 1000) }
        val clip = ActiveClip.of("ov-7-1", 1)!!
        player.react(tap, loop = false, now = 1000, clip = clip)
        assertEquals("ov-7-1", player.activeClipToken)
        assertTrue(player.clipClockRunning(1050))

        // Production projection + production version authority.
        val snapshot = NativeStatusSnapshot(initialVersion = 7L)
        val produced = snapshot.snapshot(
            base = base,
            windowEpoch = epoch.value,
            player = player,
            nowMs = 1050,
            companionRendering = false,
            windowAttached = true,
        )
        assertEquals(sample, produced)
        assertEquals(7L, produced["statusVersion"])
        assertEquals(3L, produced["windowEpoch"])
        assertEquals("ov-7-1", produced["activeClipToken"])
        assertEquals(true, produced["clipClockRunning"])
    }

    @Test
    fun s8_productionSnapshotIncludesAllSixKeysWhenCompanionIsAbsentAndTokenIsNull() {
        val snapshot = NativeStatusSnapshot()
        val base = parseFlatJson(fixtureFile().readText()).filterKeys { it !in sixKeys }
        val produced = snapshot.snapshot(
            base = base,
            windowEpoch = 0L,
            activeClipToken = null,
            clipClockRunning = false,
            companionRendering = false,
            windowAttached = false,
        )
        assertTrue(produced.keys.containsAll(sixKeys))
        assertTrue(produced.containsKey("activeClipToken"))
        assertEquals(null, produced["activeClipToken"])
        assertEquals(false, produced["companionRendering"])
        assertEquals(false, produced["windowAttached"])
    }
}
