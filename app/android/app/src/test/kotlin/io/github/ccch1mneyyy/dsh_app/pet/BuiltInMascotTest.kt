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
        "idle_breath_blink", "idle_look_around", "idle_soft_sway",
        "thinking_cheek_focus", "thinking_look_up", "thinking_side_glance", "thinking_deep_pause",
        "working_tablet_type", "working_tablet_review", "working_tablet_confirm",
        "success_celebrate", "success_small_nod", "error_oops", "error_confused_recover",
        "click_wave_hello", "click_wink_nod", "drag_follow_left", "drag_follow_right",
        "wake_up_stretch", "trans_idle_to_thinking", "trans_thinking_to_working",
        "trans_working_to_success", "trans_working_to_idle", "acknowledge_gentle",
    )

    private val overlayLabels = listOf("知川桌宠" to "导入的宠物", "Zichuan Mascot" to "Imported pet")

    @Test fun overlayLocalizesOnlyTheShippedId() {
        for ((mascot, fallback) in overlayLabels) {
            for (name in listOf(pack.name, "", "Other name")) {
                assertEquals(mascot, overlayPetName(pack.id, name, mascot, fallback))
            }
            val userId = "user-${pack.id}"
            for (name in listOf("小栗", "知川桌宠", "Zichuan Mascot", "${pack.id} Jr.")) {
                assertEquals(name, overlayPetName(userId, name, mascot, fallback))
            }
            for (name in listOf("", "  ", userId, pack.id, " $userId\t")) {
                assertEquals(fallback, overlayPetName(userId, name, mascot, fallback))
            }
        }
    }

    @Test fun overlayTrimsImportedLabelsLikeDart() {
        val id = "user-orchid"
        for ((mascot, fallback) in overlayLabels) {
            for (name in listOf("\uFEFF", "\u0085$id", "\uFEFF${pack.id}\u0085")) {
                assertEquals(fallback, overlayPetName(id, name, mascot, fallback))
            }
            assertEquals("星 光", overlayPetName(id, "\uFEFF 星 光\u3000\u0085", mascot, fallback))
            assertEquals("星\uFEFF光", overlayPetName(id, " 星\uFEFF光 ", mascot, fallback))
        }
    }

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
                "idle" to listOf("idle_breath_blink", "idle_look_around", "idle_soft_sway"),
                "thinking" to listOf("thinking_cheek_focus"),
                "working" to listOf("working_tablet_type"),
                "attention" to listOf("success_celebrate", "success_small_nod"),
                "error" to listOf("error_oops", "error_confused_recover"),
                "waking" to listOf("wake_up_stretch"),
            ),
            pack.states,
        )
        assertEquals(
            mapOf(
                "tapLeft" to listOf("click_wave_hello", "click_wink_nod"),
                "tapRight" to listOf("click_wave_hello", "click_wink_nod"),
                "tickle" to listOf("click_wave_hello", "click_wink_nod"),
                "dragLeft" to listOf("drag_follow_left"),
                "dragRight" to listOf("drag_follow_right"),
                "drag" to listOf("drag_follow_left"),
                "acknowledge" to listOf("acknowledge_gentle"),
            ),
            pack.reactions,
        )
        assertTrue(pack.tiers.isEmpty())
        assertEquals(listOf("working_tablet_confirm"), pack.bonusOf("working", 0)!!.anims.map { it.name })
        assertEquals(0.34f, pack.bonusOf("working", 0)!!.chance, 1e-6f)
        assertEquals(listOf("error_confused_recover"), pack.bonusOf("error", 0)!!.anims.map { it.name })
        assertTrue(pack.idleContinuous)
        assertEquals(listOf("idle_breath_blink", "idle_look_around", "idle_soft_sway"), pack.idlePool.map { it.anim.name })
        assertEquals(listOf(3900L, 3900L, 3900L), pack.idlePool.map { it.ms })
        assertEquals(listOf(40, 35, 25), pack.idlePool.map { it.weight })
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
        assertEquals("idle_breath_blink", breath!!.anim)
        assertEquals(PetLayoutId.STANDING, breath.layout)
        assertFalse(breath.overlay)
        assertEquals("click_wave_hello", visual.clips["tap"]?.anim)
        assertFalse(visual.clips["tap"]!!.loop)
        assertEquals("success_celebrate", visual.clips["successEntry"]?.anim)
        assertFalse(visual.clips["successEntry"]!!.loop)
        assertEquals("error_oops", visual.clips["errorEntry"]?.anim)
        assertFalse(visual.clips["errorEntry"]!!.loop)
        assertTrue(visual.clips.values.none { it.anim.startsWith("trans_") })
        assertFalse(visual.roam)
        assertFalse(pack.roamEnabled)
        // V3 extensions: rotation pools, transitions and the success chain.
        assertEquals(
            listOf("thinking_cheek_focus", "thinking_look_up", "thinking_side_glance", "thinking_deep_pause"),
            pack.rotationOf("thinking")!!.anims.map { it.anim.name },
        )
        assertEquals(listOf("working_tablet_type", "working_tablet_review"), pack.rotationOf("working")!!.anims.map { it.anim.name })
        assertEquals("trans_idle_to_thinking", pack.transitionFor("idle", "thinking")?.name)
        assertEquals("trans_thinking_to_working", pack.transitionFor("thinking", "working")?.name)
        assertEquals("trans_working_to_success", pack.transitionFor("working", "attention")?.name)
        assertEquals("trans_working_to_idle", pack.transitionFor("working", "idle")?.name)
        assertNull(pack.transitionFor("idle", "idle"))
        assertEquals(listOf("success_celebrate", "success_small_nod"), pack.sequenceOf("attention").map { it.name })
        assertEquals(669, pack.animations.values.sumOf { it.frames.size })
    }

    @Test fun eachAnimationIsItsManifestFrameGrid() {
        // name -> (frames, cell ms, loop)
        val expected = mapOf(
            "idle_breath_blink" to Triple(39, 100, true),
            "idle_look_around" to Triple(39, 100, true),
            "idle_soft_sway" to Triple(39, 100, true),
            "thinking_cheek_focus" to Triple(38, 100, true),
            "thinking_look_up" to Triple(38, 100, true),
            "thinking_side_glance" to Triple(38, 100, true),
            "thinking_deep_pause" to Triple(38, 100, true),
            "working_tablet_type" to Triple(30, 91, true),
            "working_tablet_review" to Triple(30, 91, true),
            "working_tablet_confirm" to Triple(30, 91, false),
            "success_celebrate" to Triple(25, 83, false),
            "success_small_nod" to Triple(25, 83, false),
            "error_oops" to Triple(25, 83, false),
            "error_confused_recover" to Triple(25, 83, false),
            "click_wave_hello" to Triple(21, 83, false),
            "click_wink_nod" to Triple(21, 83, false),
            "drag_follow_left" to Triple(26, 83, false),
            "drag_follow_right" to Triple(26, 83, false),
            "wake_up_stretch" to Triple(30, 83, false),
            "trans_idle_to_thinking" to Triple(16, 77, false),
            "trans_thinking_to_working" to Triple(16, 77, false),
            "trans_working_to_success" to Triple(16, 77, false),
            "trans_working_to_idle" to Triple(16, 77, false),
            "acknowledge_gentle" to Triple(22, 77, false),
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
        val idle = pack.animations.getValue("idle_breath_blink")
        assertEquals("thinking_cheek_focus", pack.primary("thinking", 0).name)
        assertEquals("working_tablet_type", pack.primary("working", 0).name)
        assertEquals("error_oops", pack.primary("error", 0).name)
        assertEquals("success_celebrate", pack.primary("attention", 0).name)
        assertEquals("wake_up_stretch", pack.primary("waking", 0).name)
        for (state in listOf("notification", "juggling", "sweeping", "carrying", "sleeping", "roam")) {
            assertEquals(state, idle, pack.primary(state, 0))
            assertEquals(state, idle, pack.primary(state, 3))
        }
        assertNull(pack.bonusOf("idle", 0))
        assertNull(pack.bonusOf("thinking", 0))
        assertEquals(listOf("working_tablet_confirm"), pack.bonusOf("working", 0)!!.anims.map { it.name })
        assertEquals(0.34f, pack.bonusOf("working", 0)!!.chance, 1e-6f)
        assertNull(pack.bonusOf("attention", 0))
        assertEquals(listOf("error_confused_recover"), pack.bonusOf("error", 0)!!.anims.map { it.name })
        assertEquals(0.5f, pack.bonusOf("error", 0)!!.chance, 1e-6f)
        assertNull(pack.bonusOf("sleeping", 0))
        assertEquals("click_wave_hello", pack.reaction("tapLeft")?.name)
        assertEquals("click_wave_hello", pack.reaction("tapRight")?.name)
        assertEquals("click_wave_hello", pack.reaction("tickle")?.name)
        assertEquals("drag_follow_left", pack.reaction("drag")?.name)
        assertEquals("drag_follow_left", pack.reaction("dragLeft")?.name)
        assertEquals("drag_follow_right", pack.reaction("dragRight")?.name)
        assertEquals("acknowledge_gentle", pack.reaction("acknowledge")?.name)
        assertNull(pack.reaction("annoyed"))
        assertEquals(setOf("click_wave_hello", "click_wink_nod"), pack.reactions.getValue("tapLeft").mapNotNull { pack.animations[it]?.name }.toSet())
        // Every V3 animation has a live use (reactions, pools, transitions, sequences, bonus).
        assertEquals(pack.animations.keys, pack.usedAnimations())
        assertEquals(PetBox(0f, 0f, 256f, 256f), pack.windowBox())
    }

    @Test fun theHitBoxIsTheBody() {
        val idle = pack.animations.getValue("idle_breath_blink")
        assertEquals(PetBox(58f, 21f, 140f, 215f), pack.hitBoxFor(idle))
        assertEquals(PetBox(55f, 21f, 146f, 215f), pack.wideBox)
        assertEquals(PetBox(58f, 21f, 140f, 215f), pack.hitBoxFor(pack.animations.getValue("success_celebrate")))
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
        val idle = pack.animations.getValue("idle_breath_blink")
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
