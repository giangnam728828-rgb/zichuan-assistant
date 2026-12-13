package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

/**
 * Same `layout_geometry/cases.json` as the Dart test. The expected numbers
 * came from an independent Python evaluation of the protocol formulas, so a
 * pass here means the native side matches the spec, not merely Dart.
 */
class LayoutGeometryTest {
    private val root: File = listOf(
        File("test/fixtures/layout_geometry"),
        File("app/test/fixtures/layout_geometry"),
        File("../test/fixtures/layout_geometry"),
        File("../../test/fixtures/layout_geometry"),
        File("../../../test/fixtures/layout_geometry"),
        File("../../../../test/fixtures/layout_geometry"),
    ).firstOrNull { it.isDirectory }
        ?: error("layout_geometry fixtures not found from ${File(".").absolutePath}")

    private val fixture: Map<*, *> =
        Json.parse(File(root, "cases.json").readText()) as Map<*, *>

    private val foot: List<*> = fixture["foot"] as List<*>
    private val footX = (foot[0] as Number).toDouble()
    private val footY = (foot[1] as Number).toDouble()
    private val cases: List<*> = fixture["cases"] as List<*>

    private fun specOf(raw: Map<*, *>): PetLayoutSpec {
        val cb = raw["contentBox"] as List<*>
        val hb = raw["hitBox"] as List<*>
        fun n(v: Any?) = (v as Number).toDouble().toFloat()
        return PetLayoutSpec(
            canvasW = (raw["canvasW"] as Number).toDouble(),
            canvasH = (raw["canvasH"] as Number).toDouble(),
            anchorX = (raw["anchorX"] as Number).toDouble(),
            baseline = (raw["baseline"] as Number).toDouble(),
            contentBox = PetBox(n(cb[0]), n(cb[1]), n(cb[2]), n(cb[3])),
            hitBox = PetBox(n(hb[0]), n(hb[1]), n(hb[2]), n(hb[3])),
        )
    }

    @Test
    fun theFixtureHasTwelveCasesOverThreeLayouts() {
        assertEquals(12, cases.size)
        assertEquals(
            setOf("standing", "clipboard", "typing"),
            cases.map { (it as Map<*, *>)["layout"] }.toSet(),
        )
    }

    @Test
    fun everyCaseMatchesTheSpec() {
        for (raw in cases) {
            val c = raw as Map<*, *>
            val name = "${c["layout"]} @ ${c["targetHeightPx"]}px"
            val geom = LayoutGeometry.resolve(
                spec = specOf(c["spec"] as Map<*, *>),
                layout = PetLayoutId.of(c["layout"] as String)!!,
                targetHeightPx = (c["targetHeightPx"] as Number).toDouble(),
                footX = footX,
                footY = footY,
            )
            val actual = geom.toMap()
            val expected = c["expect"] as Map<*, *>
            assertEquals("$name: key sets", expected.keys.map { it.toString() }.toSet(), actual.keys.toSet())
            for (key in expected.keys) {
                val e = expected[key]
                val a = actual[key.toString()]
                if (e is Number) {
                    assertTrue(
                        "$name.$key: $a != $e",
                        abs((a as Number).toDouble() - e.toDouble()) < 1e-5,
                    )
                } else {
                    assertEquals("$name.$key", e, a)
                }
            }
        }
    }

    @Test
    fun theFootStaysPutWhenTheLayoutChanges() {
        val standing = PetLayoutSpec(
            canvasW = 640.0, canvasH = 720.0, anchorX = 320.0, baseline = 712.0,
            contentBox = PetBox(158f, 152f, 324f, 560f),
            hitBox = PetBox(190f, 300f, 260f, 412f),
        )
        val typing = PetLayoutSpec(
            canvasW = 900.0, canvasH = 700.0, anchorX = 450.0, baseline = 690.0,
            contentBox = PetBox(60f, 60f, 780f, 630f),
            hitBox = PetBox(90f, 200f, 720f, 490f),
        )

        val a = LayoutGeometry.resolve(standing, PetLayoutId.STANDING, 240.0, footX, footY)
        val b = LayoutGeometry.resolve(typing, PetLayoutId.TYPING, 240.0, footX, footY)

        assertEquals(footX, a.footX, 0.0)
        assertEquals(footY, a.footY, 0.0)
        assertEquals(footX, b.footX, 0.0)
        assertEquals(footY, b.footY, 0.0)
        assertNotEquals(a.canvasLeft, b.canvasLeft)
    }

    @Test
    fun theFootSitsOnTheAnchorInsideItsCanvas() {
        val spec = PetLayoutSpec(
            canvasW = 640.0, canvasH = 720.0, anchorX = 320.0, baseline = 712.0,
            contentBox = PetBox(158f, 152f, 324f, 560f),
            hitBox = PetBox(190f, 300f, 260f, 412f),
        )
        val g = LayoutGeometry.resolve(spec, PetLayoutId.STANDING, 300.0, footX, footY)
        assertEquals(320.0 / 640.0, g.footXRatio, 1e-9)
        assertEquals(712.0 / 720.0, g.footYRatio, 1e-9)
        assertEquals(g.canvasW, g.windowW, 0.0)
        assertEquals(g.canvasH, g.windowH, 0.0)
    }

    @Test
    fun aDegenerateCanvasCollapsesInsteadOfDividingByZero() {
        val spec = PetLayoutSpec(
            canvasW = 640.0, canvasH = 0.0, anchorX = 0.0, baseline = 0.0,
            contentBox = PetBox(0f, 0f, 1f, 1f),
            hitBox = PetBox(0f, 0f, 1f, 1f),
        )
        val g = LayoutGeometry.resolve(spec, PetLayoutId.STANDING, 240.0, footX, footY)
        assertEquals(0.0, g.scale, 0.0)
        assertEquals(0.0, g.footXRatio, 0.0)
        assertEquals(0.0, g.footYRatio, 0.0)
    }
}
