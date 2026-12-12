package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PetPositionTest {
    private val area = PetUsableArea(screenW = 400, screenH = 800, left = 0, top = 24, right = 0, bottom = 48)

    @Test
    fun legacyDockMatchesEdgeSnap() {
        val p = PetPositionResolver.fromLegacyDock(
            left = false,
            yFraction = 0.62f,
            area = area,
            restW = 60f,
            restH = 80f,
            updatedAt = 7,
        )
        assertEquals(362.0 / 400.0, p.normalizedCenterX, 1e-6)
        assertEquals((423.84 + 40 - 24) / 728.0, p.normalizedCenterY, 1e-6)
        assertEquals(PetPosition.ORIGIN_DOCK, p.origin)
        assertEquals(PetPosition.Y_USER, p.ySource)
        assertEquals(PetPosition.SURFACE_FLOATING, p.surface)
    }

    @Test
    fun leftDockStartsAtTheMargin() {
        val p = PetPositionResolver.fromLegacyDock(true, 0.5f, area, 60f, 80f, 7)
        assertEquals((8 + 30) / 400.0, p.normalizedCenterX, 1e-6)
    }

    @Test
    fun clampKeepsTheBodyInside() {
        val p = PetPosition(
            surface = PetPosition.SURFACE_FLOATING,
            normalizedCenterX = 0.0,
            normalizedCenterY = 1.0,
            ySource = PetPosition.Y_USER,
            restWidthDp = 100f,
            restHeightDp = 100f,
            displayId = 0,
            safeAreaVersion = area.version,
            origin = PetPosition.ORIGIN_USER_DRAG,
            migrationState = PetPosition.MIGRATION_DONE,
            updatedAt = 1,
        )
        val c = PetPositionResolver.clamp(p, area, 100f, 100f)
        assertEquals(50.0 / 400.0, c.normalizedCenterX, 1e-6)
        assertEquals((800 - 48 - 50 - 24) / 728.0, c.normalizedCenterY, 1e-6)
    }

    @Test
    fun releaseStoresTheFreeSpot() {
        val p = PetPositionResolver.fromRelease(
            x = 170,
            y = 300,
            windowW = 60f,
            windowH = 80f,
            area = area,
            updatedAt = 11,
            restW = 60f,
            restH = 80f,
        )
        assertEquals(200.0 / 400.0, p.normalizedCenterX, 1e-6)
        assertEquals((340.0 - 24) / 728.0, p.normalizedCenterY, 1e-6)
        assertEquals(PetPosition.ORIGIN_USER_DRAG, p.origin)
        assertTrue(p.restWidthDp == 60f)
    }

    @Test
    fun aStoredPositionWinsOverDock() {
        val stored = PetPositionResolver.fromLegacyDock(false, 0.62f, area, 60f, 80f, 1)
            .copy(normalizedCenterX = 0.4, migrationState = PetPosition.MIGRATION_DONE)
        val m = PetPositionResolver.migrate(stored, "left", 0.1f, area, 60f, 80f, 2)
        assertEquals(0.4, m.normalizedCenterX, 1e-6)
    }

    @Test
    fun aMissingStoredValueMigratesTheDock() {
        val m = PetPositionResolver.migrate(null, "left", 0.1f, area, 60f, 80f, 2)
        assertEquals(PetPosition.ORIGIN_DOCK, m.origin)
        assertEquals(38.0 / 400.0, m.normalizedCenterX, 1e-6)
    }

    @Test
    fun placementUsesTheCentreWithoutRewritingIt() {
        val p = PetPositionResolver.fromRelease(170, 300, 60f, 80f, area, 11, 60f, 80f)
        val at = PetPositionResolver.windowFor(p, area, 60f, 80f)
        assertEquals(170, at.x)
        assertEquals(300, at.y)
        // windowFor is read-only: the stored value keeps its own size and stamp.
        assertEquals(11L, p.updatedAt)
        assertEquals(60f, p.restWidthDp, 0f)
    }

    @Test
    fun jsonRoundTrip() {
        val p = PetPositionResolver.fromRelease(170, 300, 60f, 80f, area, 11, 60f, 80f)
        val back = PetPosition.fromJson(p.toJson())
        assertNotNull(back)
        assertEquals(p, back)
    }

    @Test
    fun corruptOrUnknownJsonIsIgnored() {
        assertNull(PetPosition.fromJson(null))
        assertNull(PetPosition.fromJson(""))
        assertNull(PetPosition.fromJson("not json"))
        assertNull(PetPosition.fromJson("""{"schemaVersion": 99, "surface": "floating"}"""))
        assertNull(PetPosition.fromJson("""{"schemaVersion": 1, "surface": "sideways"}"""))
    }

    @Test
    fun pendingPerchIsNotReportedAsDone() {
        val p = PetPositionResolver.fromLegacyPerch(0.25, 0f, 30f, 40f, null, 1)
        assertEquals(PetPosition.MIGRATION_PENDING, p.migrationState)
        assertEquals(0.25, p.normalizedCenterX, 1e-6)
    }

}
