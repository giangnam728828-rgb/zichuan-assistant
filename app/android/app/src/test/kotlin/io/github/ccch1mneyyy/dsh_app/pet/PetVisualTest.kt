package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PetVisualTest {
    private val names = listOf(
        "idle_a", "blink_a", "tap_a", "clip_idle", "type_idle", "happy_in", "sad_in", "sparkle",
        "expr_neutral", "expr_happy", "expr_troubled", "expr_focused", "expr_shy", "expr_sleepy",
        "sweeping", "carrying", "notification", "sleeping", "waking", "attention",
    )

    private fun anim(name: String) = """"$name": {"sheet": "$name.png", "frameW": 324, "frameH": 560,
        "cols": 1, "box": {"x": 158, "y": 152, "w": 324, "h": 560},
        "frames": [{"i": 0, "ms": 1000}]}"""

    private val visual = """
        {
          "schemaVersion": 1,
          "defaultLayout": "standing",
          "presentation": {"startMs": 400},
          "layouts": {
            "standing": {"canvas": {"w": 640, "h": 720}, "anchor": {"x": 320, "baseline": 712},
                         "contentBox": {"x": 158, "y": 152, "w": 324, "h": 560},
                         "hitBox": {"x": 158, "y": 152, "w": 324, "h": 560}},
            "clipboard": {"canvas": {"w": 700, "h": 720}, "anchor": {"x": 350, "baseline": 712},
                          "contentBox": {"x": 120, "y": 140, "w": 400, "h": 572}},
            "typing": {"canvas": {"w": 900, "h": 720}, "anchor": {"x": 450, "baseline": 712},
                       "contentBox": {"x": 200, "y": 120, "w": 500, "h": 592}}
          },
          "clips": {
            "idleBreath": {"layout": "standing", "anim": "idle_a", "loop": true},
            "blink": {"layout": "standing", "anim": "blink_a", "loop": false, "ms": 180, "overlay": true},
            "tap": {"layout": "any", "anim": "tap_a", "loop": false, "ms": 600, "overlay": true},
            "clipboardLoop": {"layout": "clipboard", "anim": "clip_idle", "loop": true},
            "typingScene": {"layout": "typing", "anim": "type_idle", "loop": true},
            "successEntry": {"layout": "standing", "anim": "happy_in", "loop": false, "ms": 1200},
            "errorEntry": {"layout": "standing", "anim": "sad_in", "loop": false, "ms": 800},
            "sparkle": {"layout": "standing", "anim": "sparkle", "loop": false, "ms": 900, "overlay": true}
          },
          "expressions": {"neutral": "expr_neutral", "happy": "expr_happy", "troubled": "expr_troubled",
                          "focused": "expr_focused", "shy": "expr_shy", "sleepy": "expr_sleepy"}
        }
    """.trimIndent()

    private fun packJson(visualBlock: String? = visual) = """
        {"schema": 1, "id": "test-pet", "name": "知川", "pixelArt": true, "scale": 1,
         "canvas": {"w": 640, "h": 720}, "anchor": {"x": 320, "baseline": 712},
         "contentBox": {"x": 158, "y": 152, "w": 324, "h": 560},
         "animations": {${names.joinToString(",") { anim(it) }}},
         "states": {"idle": ["idle_a"]}
         ${if (visualBlock == null) "" else ", \"visual\": $visualBlock"}}
    """.trimIndent()

    @Test
    fun readsThreeIndependentLayouts() {
        val p = PetPack.parse(packJson())
        val v = p.visual
        assertNotNull(v)
        assertTrue(v!!.usable)
        assertEquals(640, v.layoutOf(PetLayoutId.STANDING)!!.canvasW)
        assertEquals(700, v.layoutOf(PetLayoutId.CLIPBOARD)!!.canvasW)
        assertEquals(900, v.layoutOf(PetLayoutId.TYPING)!!.canvasW)
        // Anchors are not shared: each layout keeps its own.
        assertEquals(320f, v.layoutOf(PetLayoutId.STANDING)!!.anchorX, 0f)
        assertEquals(450f, v.layoutOf(PetLayoutId.TYPING)!!.anchorX, 0f)
        assertEquals(592f, v.layoutOf(PetLayoutId.TYPING)!!.contentBox.h, 0f)
    }

    @Test
    fun readsClipsAndTheirLayouts() {
        val v = PetPack.parse(packJson()).visual!!
        assertEquals("type_idle", v.clipOf("typingScene")!!.anim)
        assertEquals(PetLayoutId.TYPING, v.clipOf("typingScene")!!.layout)
        assertNull(v.clipOf("tap")!!.layout) // any
        assertTrue(v.clipOf("blink")!!.overlay)
        assertFalse(v.clipOf("blink")!!.loop)
        assertEquals(180, v.clipOf("blink")!!.ms)
    }

    @Test
    fun aNewCharacterDoesNotRoamByDefault() {
        assertFalse(PetPack.parse(packJson()).roamEnabled)
        assertTrue(PetPack.parse(packJson()).visual!!.roam.not())
    }

    @Test
    fun oldPacksKeepRoamingAndHaveNoVisual() {
        val p = PetPack.parse(packJson(visualBlock = null))
        assertNull(p.visual)
        assertTrue(p.roamEnabled)
    }

    @Test
    fun unknownSchemaFallsBackToLegacy() {
        val p = PetPack.parse(packJson(visual.replace("\"schemaVersion\": 1", "\"schemaVersion\": 2")))
        assertNull(p.visual)
        assertTrue(p.roamEnabled)
    }

    @Test
    fun aMissingIdleClipIsNotUsable() {
        val without = visual.replace(
            Regex("""\s*"idleBreath": \{[^}]*\},"""),
            "",
        )
        assertNull(PetPack.parse(packJson(without)).visual)
    }

    @Test
    fun aClipThatNamesAMissingAnimationIsRejected() {
        val broken = visual.replace("\"anim\": \"type_idle\"", "\"anim\": \"nope\"")
        assertNull(PetPack.parse(packJson(broken)).visual)
    }
}
