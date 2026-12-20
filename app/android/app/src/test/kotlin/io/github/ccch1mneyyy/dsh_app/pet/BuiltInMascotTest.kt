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

    @Test fun parsesTheShippedManifest() {
        // The id is the folder name, as PetSprites.sourceFor asks for it.
        assertEquals(dir.name, pack.id)
        assertEquals("zichuan-mascot", pack.id)
        assertEquals("知川桌宠", pack.name)
        // Smooth art: not pixel art, one sheet pixel per canvas pixel.
        assertFalse(pack.pixelArt)
        assertFalse(pack.crisp)
        assertEquals(1, pack.scale)
        assertEquals(144, pack.canvasW)
        assertEquals(144, pack.canvasH)
        assertEquals(72f, pack.anchorX, 0.001f)
        assertEquals(142f, pack.baseline, 0.001f)
        assertEquals(PetBox(36f, 1f, 72f, 141f), pack.contentBox)
        // Only idle: nothing to pick from, nothing to merge.
        assertEquals(listOf("idle"), pack.animations.keys.toList())
        assertEquals(listOf("idle"), pack.states["idle"])
        assertTrue(pack.reactions.isEmpty())
        assertTrue(pack.tiers.isEmpty())
        assertTrue(pack.idlePool.isEmpty())
        // A minimal `visual` block: standing layout, idleBreath on it, no roam.
        val visual = pack.visual
        assertNotNull("visual block was read (a broken one would be null)", visual)
        assertEquals(1, visual!!.schemaVersion)
        assertEquals(PetLayoutId.STANDING, visual.defaultLayout)
        assertTrue(visual.usable)
        val standing = visual.layouts[PetLayoutId.STANDING]
        assertNotNull("standing layout", standing)
        assertEquals(144.0, standing!!.canvasW, 0.001)
        assertEquals(144.0, standing.canvasH, 0.001)
        assertEquals(72.0, standing.anchorX, 0.001)
        assertEquals(142.0, standing.baseline, 0.001)
        val breath = visual.clips[PetVisual.IDLE_BREATH]
        assertNotNull("idleBreath clip", breath)
        assertEquals("idle", breath!!.anim)
        assertEquals(PetLayoutId.STANDING, breath.layout)
        assertFalse(breath.overlay)
        // It does not roam: the overlay leaves it where it was put.
        assertFalse(visual.roam)
        assertFalse(pack.roamEnabled)
    }

    @Test fun theIdleAnimationIsOneCellOfTheStatedSize() {
        val a = pack.animations.getValue("idle")
        assertEquals("idle.png", a.sheet)
        assertEquals(1, a.cols)
        assertEquals(1, a.cells)
        assertEquals(1, a.rows)
        assertEquals(1, a.frames.size)
        assertEquals(0, a.frames.first().cell)
        assertEquals(100, a.frames.first().ms)
        assertEquals(100L, a.totalMs)
        assertTrue(a.loop)
        // A cell is its box at the pack's scale: what parse insists on, restated.
        assertEquals((a.box.w * pack.scale).toInt(), a.frameW)
        assertEquals((a.box.h * pack.scale).toInt(), a.frameH)
        assertEquals(PetBox(28f, 0f, 88f, 144f), a.box)
    }

    @Test fun everyStateAndReactionFallsBackToIdle() {
        val idle = pack.animations.getValue("idle")
        for (state in PetPack.STATES) {
            assertEquals(state, idle, pack.primary(state, 0))
            assertEquals(state, idle, pack.primary(state, 3))
            assertNull("$state bonus", pack.bonusOf(state, 0))
        }
        for (kind in listOf("tapLeft", "tapRight", "tickle", "annoyed", "drag")) {
            assertNull(kind, pack.reaction(kind))
        }
        // Only idle is ever drawn.
        assertEquals(setOf("idle"), pack.usedAnimations())
        // The window at rest covers the idle cell: nothing to grow to.
        assertTrue(pack.windowBox().w >= idle.box.w)
        assertTrue(pack.windowBox().h >= idle.box.h)
    }

    @Test fun theHitBoxIsTheBody() {
        val idle = pack.animations.getValue("idle")
        assertEquals(pack.contentBox, pack.hitBoxFor(idle))
    }

    @Test fun theSheetIsThereAndFitsEverySizeTheOverlayDraws() {
        val idle = pack.animations.getValue("idle")
        val file = File(dir, idle.sheet)
        assertTrue("assets/pets/zichuan-mascot/${idle.sheet}", file.isFile)
        val sheet = Sheet.read(file)
        // The cell sits inside the sheet.
        assertEquals(idle.frameW, sheet.width)
        assertEquals(idle.frameH, sheet.height)
        // It decodes to something: opaque body, and transparent corners (no black or white fill).
        var opaque = 0
        for (y in 0 until sheet.height) for (x in 0 until sheet.width) {
            if (sheet.alpha(x, y) >= 128) opaque++
        }
        assertTrue("the sheet draws a body", opaque > sheet.width * sheet.height / 4)
        assertEquals("top-left corner is transparent", 0, sheet.alpha(0, 0))
        assertEquals("bottom-right corner is transparent", 0, sheet.alpha(sheet.width - 1, sheet.height - 1))

        // At every size and density the overlay picks a decode that fits its budget.
        for (size in PetSize.values()) {
            for (density in listOf(1.5f, 2.0f, 2.75f, 3.5f)) {
                val k = pack.screenScale(size, density)
                assertTrue("$size@$density scale", k > 0f)
                val r = PetSprites.perLogicalFor(pack.scale, k, idle, PetSprites.SHEET_BYTES)
                assertTrue("$size@$density r=$r", r in 1..pack.scale)
            }
        }
        // 自定义's range, as the app's slider allows it.
        for (dp in listOf(PetSize.CUSTOM_MIN, 30f, 60f, PetSize.CUSTOM_MAX)) {
            val k = pack.screenScale("custom:$dp", 2.75f)
            assertTrue("custom:$dp", k > 0f)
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
