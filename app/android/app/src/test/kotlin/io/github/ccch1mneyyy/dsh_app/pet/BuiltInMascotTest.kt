package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.Inflater
import kotlin.math.abs

/**
 * 内置桌宠「知川桌宠」(`app/assets/pets/zichuan-mascot/`)：Kotlin 的 [PetPack.parse] 读得动
 * 它的 pack.json，[PetSprites] 读得动并解得出它的 idle.png（单元测试编译的是 android.jar，
 * 没有 javax.imageio，所以 PNG 在这里手写解码）。
 */
class BuiltInMascotTest {
    private val dir: File = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "app/assets/pets/zichuan-mascot") }
        .firstOrNull { File(it, "pack.json").isFile }
        ?: error("assets/pets/zichuan-mascot not found from ${File(".").absolutePath}")

    private val pack: PetPack = PetPack.parse(File(dir, "pack.json").readText())

    /** The sheet's size and alpha, decoded by hand: plain non-interlaced 8-bit RGBA or a palette. */
    private class Sheet(val width: Int, val height: Int, private val alpha: ByteArray) {
        fun alpha(x: Int, y: Int): Int = alpha[y * width + x].toInt() and 0xff

        companion object {
            fun read(file: File): Sheet {
                val d = file.readBytes()
                fun int(at: Int) = ((d[at].toInt() and 0xff) shl 24) or ((d[at + 1].toInt() and 0xff) shl 16) or
                    ((d[at + 2].toInt() and 0xff) shl 8) or (d[at + 3].toInt() and 0xff)
                var w = 0
                var h = 0
                var depth = 0
                var color = 0
                var trns = ByteArray(0)
                val idat = ByteArrayOutputStream()
                var i = 8
                while (i < d.size) {
                    val n = int(i)
                    when (String(d, i + 4, 4, Charsets.US_ASCII)) {
                        "IHDR" -> {
                            w = int(i + 8)
                            h = int(i + 12)
                            depth = d[i + 16].toInt()
                            color = d[i + 17].toInt()
                            check((color == 3 || (color == 6 && depth == 8)) && d[i + 20].toInt() == 0) {
                                "${file.name}: not a plain palette or 8-bit RGBA PNG"
                            }
                        }
                        "tRNS" -> trns = d.copyOfRange(i + 8, i + 8 + n)
                        "IDAT" -> idat.write(d, i + 8, n)
                    }
                    i += 12 + n
                }
                val stride = if (color == 6) w * 4 else (w * depth + 7) / 8
                val bpp = if (color == 6) 4 else 1
                val raw = ByteArray(h * (stride + 1))
                Inflater().run {
                    setInput(idat.toByteArray())
                    var got = 0
                    while (got < raw.size && !finished()) got += inflate(raw, got, raw.size - got)
                    end()
                }
                val out = ByteArray(w * h)
                var prev = ByteArray(stride)
                for (y in 0 until h) {
                    val row = raw.copyOfRange(y * (stride + 1) + 1, (y + 1) * (stride + 1))
                    val filter = raw[y * (stride + 1)].toInt()
                    for (x in 0 until stride) {
                        val a = if (x >= bpp) row[x - bpp].toInt() and 0xff else 0
                        val b = prev[x].toInt() and 0xff
                        val c = if (x >= bpp) prev[x - bpp].toInt() and 0xff else 0
                        val add = when (filter) {
                            1 -> a
                            2 -> b
                            3 -> (a + b) / 2
                            4 -> {
                                val p = a + b - c
                                val pa = abs(p - a)
                                val pb = abs(p - b)
                                val pc = abs(p - c)
                                if (pa <= pb && pa <= pc) a else if (pb <= pc) b else c
                            }
                            else -> 0
                        }
                        row[x] = ((row[x].toInt() and 0xff) + add).toByte()
                    }
                    for (x in 0 until w) {
                        out[y * w + x] = if (color == 6) {
                            row[x * 4 + 3]
                        } else {
                            val index = if (depth == 8) {
                                row[x].toInt() and 0xff
                            } else {
                                val perByte = 8 / depth
                                val shift = 8 - depth * (x % perByte + 1)
                                ((row[x / perByte].toInt() and 0xff) shr shift) and ((1 shl depth) - 1)
                            }
                            if (index < trns.size) trns[index] else 0xff.toByte()
                        }
                    }
                    prev = row
                }
                return Sheet(w, h, out)
            }
        }
    }

    private val animNames = listOf(
        "idle", "click", "drag_follow", "thinking", "working", "success", "error",
        "acknowledge", "welcome", "idle_b_double_blink", "idle_c_daydream_sway",
        "click_b_wink", "thinking_b_deep_pause", "working_b_inspect", "success_b_gentle_relief",
        "trans_idle_to_thinking", "error_b_confused", "drag_follow_b_lean",
        "trans_thinking_to_working", "trans_working_to_success",
    )

    @Test fun parsesTheShippedManifest() {
        assertEquals(dir.name, pack.id)
        assertEquals("zichuan-mascot", pack.id)
        assertEquals("知川桌宠", pack.name)
        assertFalse(pack.pixelArt)
        assertFalse(pack.crisp)
        assertEquals(1, pack.scale)
        assertEquals(256, pack.canvasW)
        assertEquals(256, pack.canvasH)
        assertEquals(128f, pack.anchorX, 0.001f)
        assertEquals(236f, pack.baseline, 0.001f)
        assertEquals(PetBox(55f, 21f, 146f, 215f), pack.contentBox)
        assertEquals(animNames, pack.animations.keys.toList())
        assertEquals(
            mapOf(
                "idle" to listOf("idle"),
                "thinking" to listOf("thinking", "thinking_b_deep_pause"),
                "working" to listOf("working", "working_b_inspect"),
                "attention" to listOf("success", "success_b_gentle_relief"),
                "error" to listOf("error", "error_b_confused"),
                "waking" to listOf("welcome"),
            ),
            pack.states,
        )
        assertEquals(
            mapOf(
                "tapLeft" to listOf("click", "click_b_wink"),
                "tapRight" to listOf("click", "click_b_wink"),
                "tickle" to listOf("click", "click_b_wink"),
                "drag" to listOf("drag_follow"),
            ),
            pack.reactions,
        )
        assertTrue(pack.tiers.isEmpty())
        assertTrue(pack.bonus == null)
        assertTrue(pack.idleContinuous)
        assertEquals(listOf("idle", "idle_b_double_blink", "idle_c_daydream_sway"), pack.idlePool.map { it.anim.name })
        assertEquals(listOf(4000L, 4000L, 4400L), pack.idlePool.map { it.ms })
        assertEquals(listOf(60, 25, 15), pack.idlePool.map { it.weight })
        val visual = pack.visual
        assertNotNull("visual block was read", visual)
        assertEquals(1, visual!!.schemaVersion)
        assertEquals(PetLayoutId.STANDING, visual.defaultLayout)
        assertTrue(visual.usable)
        val standing = visual.layouts[PetLayoutId.STANDING]
        assertNotNull("standing layout", standing)
        assertEquals(256.0, standing!!.canvasW, 0.001)
        assertEquals(256.0, standing.canvasH, 0.001)
        assertEquals(128.0, standing.anchorX, 0.001)
        assertEquals(236.0, standing.baseline, 0.001)
        val breath = visual.clips[PetVisual.IDLE_BREATH]
        assertNotNull("idleBreath clip", breath)
        assertEquals("idle", breath!!.anim)
        assertEquals(PetLayoutId.STANDING, breath.layout)
        assertFalse(breath.overlay)
        assertEquals("click", visual.clips["tap"]?.anim)
        assertFalse(visual.clips["tap"]!!.loop)
        assertEquals("success", visual.clips["successEntry"]?.anim)
        assertFalse(visual.clips["successEntry"]!!.loop)
        assertEquals("error", visual.clips["errorEntry"]?.anim)
        assertFalse(visual.clips["errorEntry"]!!.loop)
        assertFalse(visual.roam)
        assertFalse(pack.roamEnabled)
    }

    @Test fun eachAnimationIsItsManifestFrameGrid() {
        // name -> (frames, cell ms, loop)
        val expected = mapOf(
            "idle" to Triple(40, 100, true),
            "click" to Triple(18, 67, false),
            "drag_follow" to Triple(16, 83, true),
            "thinking" to Triple(32, 100, true),
            "working" to Triple(24, 100, true),
            "success" to Triple(20, 83, false),
            "error" to Triple(20, 100, false),
            "acknowledge" to Triple(14, 83, false),
            "welcome" to Triple(18, 83, false),
            "idle_b_double_blink" to Triple(40, 100, true),
            "idle_c_daydream_sway" to Triple(44, 100, true),
            "click_b_wink" to Triple(16, 83, false),
            "thinking_b_deep_pause" to Triple(32, 100, true),
            "working_b_inspect" to Triple(28, 100, true),
            "success_b_gentle_relief" to Triple(18, 83, false),
            "trans_idle_to_thinking" to Triple(10, 83, false),
            "error_b_confused" to Triple(20, 100, false),
            "drag_follow_b_lean" to Triple(16, 83, true),
            "trans_thinking_to_working" to Triple(10, 83, false),
            "trans_working_to_success" to Triple(10, 83, false),
        )
        assertEquals(expected.keys, pack.animations.keys)
        for ((name, spec) in expected) {
            val a = pack.animations.getValue(name)
            val (count, ms, loop) = spec
            assertEquals("$name.png", a.sheet)
            assertEquals(3, a.cols)
            assertEquals(name, a.cells, count)
            assertEquals((count + 2) / 3, a.rows)
            assertEquals(count, a.frames.size)
            assertEquals((0 until count).toList(), a.frames.map { it.cell })
            assertTrue(a.frames.all { it.ms == ms })
            assertEquals(count.toLong() * ms, a.totalMs)
            assertEquals(loop, a.loop)
            assertEquals(256, a.frameW)
            assertEquals(256, a.frameH)
            assertEquals((a.box.w * pack.scale).toInt(), a.frameW)
            assertEquals((a.box.h * pack.scale).toInt(), a.frameH)
            assertEquals(PetBox(0f, 0f, 256f, 256f), a.box)
        }
    }

    @Test fun mappedStatesPlayTheirOwnAnimationsAndTheRestFallBackToIdle() {
        val idle = pack.animations.getValue("idle")
        assertEquals("thinking", pack.primary("thinking", 0).name)
        assertEquals("working", pack.primary("working", 0).name)
        assertEquals("error", pack.primary("error", 0).name)
        assertEquals("success", pack.primary("attention", 0).name)
        assertEquals("welcome", pack.primary("waking", 0).name)
        for (state in listOf("idle", "notification", "juggling", "sweeping", "carrying", "sleeping", "roam")) {
            assertEquals(state, idle, pack.primary(state, 0))
            assertEquals(state, idle, pack.primary(state, 3))
        }
        assertNull(pack.bonusOf("idle", 0))
        val thinkBonus = pack.bonusOf("thinking", 0)
        assertNotNull(thinkBonus)
        assertEquals(listOf("thinking_b_deep_pause"), thinkBonus!!.anims.map { it.name })
        assertEquals(1f / 3, thinkBonus.chance, 1e-6f)
        assertNull(pack.bonusOf("working", 0)?.takeIf { it.anims.isEmpty() })
        assertEquals(listOf("working_b_inspect"), pack.bonusOf("working", 0)!!.anims.map { it.name })
        assertEquals(listOf("success_b_gentle_relief"), pack.bonusOf("attention", 0)!!.anims.map { it.name })
        assertEquals(listOf("error_b_confused"), pack.bonusOf("error", 0)!!.anims.map { it.name })
        assertNull(pack.bonusOf("sleeping", 0))
        assertEquals("click", pack.reaction("tapLeft")?.name)
        assertEquals("click", pack.reaction("tapRight")?.name)
        assertEquals("click", pack.reaction("tickle")?.name)
        assertEquals("drag_follow", pack.reaction("drag")?.name)
        assertNull(pack.reaction("annoyed"))
        assertEquals(setOf("click", "click_b_wink"), pack.reactions.getValue("tapLeft").mapNotNull { pack.animations[it]?.name }.toSet())
        assertEquals(
            setOf(
                "idle", "idle_b_double_blink", "idle_c_daydream_sway",
                "thinking", "thinking_b_deep_pause", "working", "working_b_inspect",
                "error", "error_b_confused", "success", "success_b_gentle_relief",
                "welcome", "click", "click_b_wink", "drag_follow",
            ),
            pack.usedAnimations(),
        )
        for (inactive in listOf("acknowledge", "trans_idle_to_thinking", "trans_thinking_to_working", "trans_working_to_success", "drag_follow_b_lean")) {
            assertFalse(inactive, inactive in pack.usedAnimations())
        }
        assertEquals(PetBox(0f, 0f, 256f, 256f), pack.windowBox())
    }

    @Test fun theHitBoxIsTheBody() {
        val idle = pack.animations.getValue("idle")
        assertEquals(PetBox(58f, 21f, 140f, 215f), pack.hitBoxFor(idle))
        assertEquals(PetBox(55f, 21f, 146f, 215f), pack.wideBox)
        assertEquals(PetBox(58f, 21f, 140f, 215f), pack.hitBoxFor(pack.animations.getValue("success")))
    }

    @Test fun everySheetIsThereAndFitsEverySizeTheOverlayDraws() {
        for (anim in pack.animations.values) {
            val file = File(dir, anim.sheet)
            assertTrue("assets/pets/zichuan-mascot/${anim.sheet}", file.isFile)
            val sheet = Sheet.read(file)
            assertEquals(anim.cols * anim.frameW, sheet.width)
            assertEquals(anim.rows * anim.frameH, sheet.height)
            for (cell in anim.frames.map { it.cell }.toSet()) {
                val ox = (cell % anim.cols) * anim.frameW
                val oy = (cell / anim.cols) * anim.frameH
                var opaque = 0
                for (y in 0 until anim.frameH) for (x in 0 until anim.frameW) {
                    if (sheet.alpha(ox + x, oy + y) >= 128) opaque++
                }
                assertTrue("${anim.name} cell $cell draws a body ($opaque px)", opaque > anim.frameW * anim.frameH / 8)
            }
            assertEquals("${anim.name} top-left corner is transparent", 0, sheet.alpha(0, 0))
            assertEquals("${anim.name} bottom-right corner is transparent", 0, sheet.alpha(sheet.width - 1, sheet.height - 1))
            for (size in PetSize.values()) {
                for (density in listOf(1.5f, 2.0f, 2.75f, 3.5f)) {
                    val k = pack.screenScale(size, density)
                    assertTrue("${anim.name} $size@$density scale", k > 0f)
                    val r = PetSprites.perLogicalFor(pack.scale, k, anim, PetSprites.SHEET_BYTES)
                    assertTrue("${anim.name} $size@$density r=$r", r in 1..pack.scale)
                }
            }
            // The largest decoded sheet stays within the 16 MiB LRU budget on its own.
            val decoded = 4L * anim.cols * anim.frameW * anim.rows * anim.frameH
            assertTrue("${anim.name} $decoded bytes", decoded <= 16L * 1024 * 1024)
        }
        for (dp in listOf(PetSize.CUSTOM_MIN, 30f, 60f, PetSize.CUSTOM_MAX)) {
            val k = pack.screenScale("custom:$dp", 2.75f)
            assertTrue("custom:$dp", k > 0f)
        }
    }

    @Test fun screenScaleMatchesTheAppTargetForEverySizeAndCustomHeight() {
        for (density in listOf(1.5f, 2.0f, 2.625f, 2.75f, 3.0f, 3.5f)) {
            for ((size, dp) in listOf(PetSize.SMALL to 22f, PetSize.MEDIUM to 30f, PetSize.LARGE to 64f)) {
                assertEquals("$size@$density", dp, pack.contentBox.h * pack.screenScale(size, density) / density, 0.01f)
            }
            for (dp in listOf(15f, 22f, 30f, 64f, 90f)) {
                assertEquals("custom:$dp@$density", dp, pack.contentBox.h * pack.screenScale("custom:$dp", density) / density, 0.01f)
            }
        }
    }

    @Test fun theBodyStandsOnTheCanvasWithoutBeingCut() {
        val idle = pack.animations.getValue("idle")
        // The cell starts at the canvas top and ends at its bottom: nothing is cropped.
        assertEquals(0f, idle.box.y, 0.001f)
        assertEquals(pack.canvasH.toFloat(), idle.box.bottom, 0.001f)
        assertTrue(idle.box.x >= 0f)
        assertTrue(idle.box.right <= pack.canvasW.toFloat())
        // The baseline is inside the canvas, so the feet are drawn.
        assertTrue(pack.baseline <= pack.canvasH)
        assertTrue(pack.baseline > 0f)
    }

    @Test fun theShippedPackIsWhatTheAppWouldAskFor() {
        // What PetSprites.sourceFor opens first: `assets/pets/<id>/pack.json` next to the sheets.
        val expected = "assets/pets/${pack.id}/pack.json"
        assertTrue(expected, File(dir, "pack.json").isFile)
        for (a in pack.animations.values) {
            assertNotNull(a.sheet, File(dir, a.sheet).takeIf { it.isFile })
            // A sheet name never leaves its folder.
            assertFalse(a.sheet, a.sheet.contains('/') || a.sheet.contains('\\') || a.sheet.startsWith('.'))
        }
    }
}
