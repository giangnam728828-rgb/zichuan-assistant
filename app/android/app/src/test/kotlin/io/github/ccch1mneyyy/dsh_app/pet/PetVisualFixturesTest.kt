package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

/**
 * Reads the same `app/test/fixtures/pet_visual` JSON files as the Dart
 * `pet_visual_fixtures_test`. The expected files are the single source of
 * truth for both ends; Kotlin only checks the part it actually owns —
 * geometry, clips and the pack-level flags. `stateMapping` is Dart's job
 * (VP §9.5), so it is deliberately absent from the comparison here.
 */
class PetVisualFixturesTest {
    private val animations = setOf(
        "idle_a", "blink_a", "tap_a", "clipboard_loop", "typing_loop",
        "success_a", "error_a", "sparkle_a", "sweep_a", "notify_a",
    )

    /** Gradle's working directory differs between IDE and CLI; probe both. */
    private val root: File = listOf(
        File("test/fixtures/pet_visual"),
        File("app/test/fixtures/pet_visual"),
        File("../test/fixtures/pet_visual"),
        File("../../test/fixtures/pet_visual"),
        File("../../../test/fixtures/pet_visual"),
        File("../../../../test/fixtures/pet_visual"),
    ).firstOrNull { it.isDirectory }
        ?: error("pet_visual fixtures not found from ${File(".").absolutePath}")

    private val ownedKeys = setOf(
        "ok", "schemaVersion", "defaultLayout", "startMs", "roam", "layouts", "clips",
    )

    private fun parse(name: String): PetVisual? =
        PetVisual.parse(Json.parse(File(root, name).readText()), animations)

    private fun normalise(v: PetVisual?): Map<String, Any?> {
        if (v == null) return linkedMapOf("ok" to false)
        return linkedMapOf(
            "ok" to true,
            "schemaVersion" to v.schemaVersion,
            "defaultLayout" to v.defaultLayout.wire,
            "startMs" to v.startMs,
            "roam" to v.roam,
            "layouts" to v.layouts.entries.associate { (id, s) ->
                id.wire to linkedMapOf<String, Any?>(
                    "canvasW" to s.canvasW,
                    "canvasH" to s.canvasH,
                    "anchorX" to s.anchorX,
                    "baseline" to s.baseline,
                    "contentBox" to listOf(
                        s.contentBox.x.toDouble(), s.contentBox.y.toDouble(),
                        s.contentBox.w.toDouble(), s.contentBox.h.toDouble(),
                    ),
                    "hitBox" to listOf(
                        s.hitBox.x.toDouble(), s.hitBox.y.toDouble(),
                        s.hitBox.w.toDouble(), s.hitBox.h.toDouble(),
                    ),
                )
            },
            "clips" to v.clips.entries.associate { (name, c) ->
                name to linkedMapOf<String, Any?>(
                    "anim" to c.anim,
                    "layout" to c.layout?.wire,
                    "loop" to c.loop,
                    "ms" to c.ms,
                    "overlay" to c.overlay,
                )
            },
        )
    }

    private fun expectDeep(actual: Any?, expected: Any?, path: String) {
        if (expected is Number && actual is Number) {
            // Canvas and anchor travel as Double and match to ~1e-9; boxes are
            // the renderer's Float and land around 1e-5. Float's mantissa is
            // the reason this tolerance exists, not a semantic difference.
            val delta = abs(actual.toDouble() - expected.toDouble())
            assertTrue("$path: $actual != $expected", delta < 1e-4)
            return
        }
        if (expected is Map<*, *>) {
            assertTrue("$path: not an object but $actual", actual is Map<*, *>)
            val a = actual as Map<*, *>
            assertEquals(
                "$path: key sets differ",
                expected.keys.map { it.toString() }.toSet(),
                a.keys.map { it.toString() }.toSet(),
            )
            for (key in expected.keys) expectDeep(a[key], expected[key], "$path.$key")
            return
        }
        if (expected is List<*>) {
            assertTrue("$path: not an array but $actual", actual is List<*>)
            val a = actual as List<*>
            assertEquals("$path: length", expected.size, a.size)
            for (i in expected.indices) expectDeep(a[i], expected[i], "$path[$i]")
            return
        }
        assertEquals(path, expected, actual)
    }

    @Test
    fun theFixtureSetIsTheAgreedOne() {
        val names = root.listFiles().orEmpty()
            .filter { it.isFile && it.name.endsWith(".json") }
            .map { it.name }
            .sorted()
        assertEquals(
            listOf(
                "fractional.json", "full_three_layouts.json", "minimal.json",
                "missing_optional.json", "schema_2.json", "string_number.json",
                "unknown_clip.json", "unknown_layout.json", "wrong_types.json",
                "zero_size_box.json",
            ),
            names,
        )
    }

    @Test
    fun everyFixtureMatchesTheAgreedShape() {
        val files = root.listFiles().orEmpty()
            .filter { it.isFile && it.name.endsWith(".json") }
            .sortedBy { it.name }
        assertTrue("no fixtures found in $root", files.isNotEmpty())

        for (file in files) {
            val expected = Json.parse(File(root, "expected/${file.name}").readText()) as Map<*, *>
            val actual = normalise(parse(file.name))
            for (key in ownedKeys) {
                expectDeep(actual[key], expected[key], "${file.name}.$key")
            }
        }
    }

    @Test
    fun aFractionalMillisecondRoundsInsteadOfTruncating() {
        val v = parse("fractional.json")!!
        assertEquals(401, v.startMs)
        assertEquals(401, v.clips["idleBreath"]!!.ms)
        // 133.5 is the tie where `toInt()` and `round()` disagree.
        assertEquals(134, v.clips["tap"]!!.ms)
    }

    @Test
    fun aFractionalCanvasKeepsItsDecimals() {
        val v = parse("fractional.json")!!
        val s = v.layouts[PetLayoutId.STANDING]!!
        assertEquals(640.6, s.canvasW, 1e-9)
        assertEquals(720.4, s.canvasH, 1e-9)
        assertEquals(320.5, s.anchorX, 1e-9)
        assertEquals(712.25, s.baseline, 1e-9)
    }

    @Test
    fun aNumberWrittenAsAStringIsNotANumber() {
        assertTrue("the whole block must be refused", parse("string_number.json") == null)
    }

    @Test
    fun anUnknownLayoutIsRefusedAsAWhole() {
        assertTrue(parse("unknown_layout.json") == null)
    }

    @Test
    fun anUnknownClipIsRefusedAsAWhole() {
        assertTrue(parse("unknown_clip.json") == null)
    }

    @Test
    fun anUnsupportedSchemaIsRefusedAsAWhole() {
        assertTrue(parse("schema_2.json") == null)
    }

    @Test
    fun roamMustBeARealBoolean() {
        assertEquals(false, parse("wrong_types.json")!!.roam)
    }

    @Test
    fun anOldPackWithoutAVisualBlockIsUntouched() {
        assertTrue(PetVisual.parse(null, animations) == null)
    }
}
