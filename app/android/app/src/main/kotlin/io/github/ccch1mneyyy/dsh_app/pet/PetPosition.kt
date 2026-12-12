package io.github.ccch1mneyyy.dsh_app.pet

import org.json.JSONObject
import kotlin.math.max

/**
 * The unified position model (VP §8). `floating` is a free 2-D spot on the
 * display's usable area; `perch` is the App's capsule, where only x belongs to
 * the person. The old `dockSide` / `dockY` keys stay readable and are migrated
 * once; nothing here snaps or coasts.
 */
internal data class PetUsableArea(
    val screenW: Int,
    val screenH: Int,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
    val displayId: Int = 0,
) {
    val width: Int get() = max(1, screenW - left - right)
    val height: Int get() = max(1, screenH - top - bottom)
    val version: String get() = "$displayId:${screenW}x$screenH:$left,$top,$right,$bottom"
}

internal data class PetPosition(
    val surface: String,
    val normalizedCenterX: Double,
    val normalizedCenterY: Double,
    val ySource: String,
    val restWidthDp: Float,
    val restHeightDp: Float,
    val displayId: Int,
    val safeAreaVersion: String,
    val origin: String,
    val migrationState: String,
    val updatedAt: Long,
) {
    fun toJson(): String = JSONObject(
        mapOf(
            "schemaVersion" to 1,
            "surface" to surface,
            "normalizedCenterX" to normalizedCenterX,
            "normalizedCenterY" to normalizedCenterY,
            "ySource" to ySource,
            "restWidthDp" to restWidthDp.toDouble(),
            "restHeightDp" to restHeightDp.toDouble(),
            "displayId" to displayId,
            "safeAreaVersion" to safeAreaVersion,
            "origin" to origin,
            "migrationState" to migrationState,
            "updatedAt" to updatedAt,
        ),
    ).toString()

    companion object {
        const val SURFACE_FLOATING = "floating"
        const val SURFACE_PERCH = "perch"
        const val MIGRATION_PENDING = "pending"
        const val MIGRATION_DONE = "done"
        const val Y_DERIVED = "derived"
        const val Y_USER = "user"
        const val ORIGIN_DEFAULT = "defaultValue"
        const val ORIGIN_DOCK = "dock"
        const val ORIGIN_PET_POSITION = "petPosition"
        const val ORIGIN_USER_DRAG = "userDrag"

        /** A corrupt or unknown-schema value is ignored, never half-read. */
        fun fromJson(raw: String?): PetPosition? {
            if (raw.isNullOrBlank()) return null
            return try {
                val o = JSONObject(raw)
                if (o.optInt("schemaVersion", 1) != 1) return null
                val surface = o.optString("surface").takeIf { it.isNotEmpty() } ?: return null
                if (surface != SURFACE_FLOATING && surface != SURFACE_PERCH) return null
                PetPosition(
                    surface = surface,
                    normalizedCenterX = o.optDouble("normalizedCenterX", Double.NaN).takeIf { it.isFinite() } ?: return null,
                    normalizedCenterY = o.optDouble("normalizedCenterY", Double.NaN).takeIf { it.isFinite() } ?: return null,
                    ySource = o.optString("ySource", Y_DERIVED),
                    restWidthDp = o.optDouble("restWidthDp", 30.0).toFloat(),
                    restHeightDp = o.optDouble("restHeightDp", 30.0).toFloat(),
                    displayId = o.optInt("displayId", 0),
                    safeAreaVersion = o.optString("safeAreaVersion", ""),
                    origin = o.optString("origin", ORIGIN_DEFAULT),
                    migrationState = o.optString("migrationState", MIGRATION_DONE),
                    updatedAt = o.optLong("updatedAt", 0L),
                )
            } catch (_: Exception) {
                null
            }
        }
    }
}

internal object PetPositionResolver {
    /** The old overlay's edge margin (`EDGE_DP`), kept only for migration. */
    const val EDGE_MARGIN = 8f

    fun centerX(p: PetPosition, area: PetUsableArea): Float =
        area.left + (p.normalizedCenterX * area.width).toFloat()

    fun centerY(p: PetPosition, area: PetUsableArea): Float =
        area.top + (p.normalizedCenterY * area.height).toFloat()

    /** Keeps the whole body inside the usable area; changes nothing else. */
    fun clamp(p: PetPosition, area: PetUsableArea, restW: Float, restH: Float): PetPosition {
        val cx = centerX(p, area).coerceIn(area.left + restW / 2, area.screenW - area.right - restW / 2)
        val cy = centerY(p, area).coerceIn(area.top + restH / 2, area.screenH - area.bottom - restH / 2)
        return p.copy(
            normalizedCenterX = ((cx - area.left) / area.width).toDouble().coerceIn(0.0, 1.0),
            normalizedCenterY = ((cy - area.top) / area.height).toDouble().coerceIn(0.0, 1.0),
            restWidthDp = restW,
            restHeightDp = restH,
            displayId = area.displayId,
            safeAreaVersion = area.version,
        )
    }

    /**
     * `dockSide` + `dockY`, exactly `EdgeSnap.position` (EdgeSnap.kt:79-85):
     * an 8 dp margin, then a fraction of the usable height.
     */
    fun fromLegacyDock(
        left: Boolean,
        yFraction: Float,
        area: PetUsableArea,
        restW: Float,
        restH: Float,
        updatedAt: Long,
        margin: Float = EDGE_MARGIN,
    ): PetPosition {
        val x = if (left) area.left + margin else area.screenW - area.right - margin - restW
        val lo = area.top + margin
        val hi = area.screenH - area.bottom - margin - restH
        val y = lo + if (hi <= lo) 0f else (hi - lo) * yFraction.coerceIn(0f, 1f)
        return PetPosition(
            surface = PetPosition.SURFACE_FLOATING,
            normalizedCenterX = ((x + restW / 2 - area.left) / area.width).toDouble().coerceIn(0.0, 1.0),
            normalizedCenterY = ((y + restH / 2 - area.top) / area.height).toDouble().coerceIn(0.0, 1.0),
            ySource = PetPosition.Y_USER,
            restWidthDp = restW,
            restHeightDp = restH,
            displayId = area.displayId,
            safeAreaVersion = area.version,
            origin = PetPosition.ORIGIN_DOCK,
            migrationState = PetPosition.MIGRATION_DONE,
            updatedAt = updatedAt,
        )
    }

    /** `pet.position` was a foot share; with the anchor offset it becomes a centre share. */
    fun fromLegacyPerch(
        footShare: Double,
        perchWidth: Float,
        restW: Float,
        restH: Float,
        anchorOffsetPx: Float?,
        updatedAt: Long,
        safeAreaVersion: String = "perch",
    ): PetPosition {
        val share = footShare.coerceIn(0.0, 1.0)
        val center = if (anchorOffsetPx == null || perchWidth <= 0f) {
            share
        } else {
            ((share * perchWidth + anchorOffsetPx) / perchWidth).coerceIn(0.0, 1.0)
        }
        return PetPosition(
            surface = PetPosition.SURFACE_PERCH,
            normalizedCenterX = center,
            normalizedCenterY = 0.5,
            ySource = PetPosition.Y_DERIVED,
            restWidthDp = restW,
            restHeightDp = restH,
            displayId = 0,
            safeAreaVersion = safeAreaVersion,
            origin = PetPosition.ORIGIN_PET_POSITION,
            migrationState = if (anchorOffsetPx == null || perchWidth <= 0f) {
                PetPosition.MIGRATION_PENDING
            } else {
                PetPosition.MIGRATION_DONE
            },
            updatedAt = updatedAt,
        )
    }

    /** The free spot the person released at, in window coordinates for [area]. */
    fun toWindow(p: PetPosition, area: PetUsableArea, windowW: Float, windowH: Float): WindowPos {
        val c = clamp(p, area, windowW, windowH)
        val x = centerX(c, area) - windowW / 2
        val y = centerY(c, area) - windowH / 2
        return WindowPos(x.toInt(), y.toInt())
    }

    /** [toWindow] without rewriting the stored value: placement must not migrate. */
    fun windowFor(p: PetPosition, area: PetUsableArea, windowW: Float, windowH: Float): WindowPos {
        val minX = area.left + windowW / 2
        val maxX = area.screenW - area.right - windowW / 2
        val minY = area.top + windowH / 2
        val maxY = area.screenH - area.bottom - windowH / 2
        val cx = if (maxX <= minX) (area.left + area.screenW - area.right) / 2f else centerX(p, area).coerceIn(minX, maxX)
        val cy = if (maxY <= minY) (area.top + area.screenH - area.bottom) / 2f else centerY(p, area).coerceIn(minY, maxY)
        return WindowPos((cx - windowW / 2).toInt(), (cy - windowH / 2).toInt())
    }

    /** A release, in window coordinates, becomes the committed free position. */
    fun fromRelease(
        x: Int,
        y: Int,
        windowW: Float,
        windowH: Float,
        area: PetUsableArea,
        updatedAt: Long,
        restW: Float,
        restH: Float,
    ): PetPosition {
        val cx = (x + windowW / 2).coerceIn(area.left + restW / 2, area.screenW - area.right - restW / 2)
        val cy = (y + windowH / 2).coerceIn(area.top + restH / 2, area.screenH - area.bottom - restH / 2)
        return PetPosition(
            surface = PetPosition.SURFACE_FLOATING,
            normalizedCenterX = ((cx - area.left) / area.width).toDouble().coerceIn(0.0, 1.0),
            normalizedCenterY = ((cy - area.top) / area.height).toDouble().coerceIn(0.0, 1.0),
            ySource = PetPosition.Y_USER,
            restWidthDp = restW,
            restHeightDp = restH,
            displayId = area.displayId,
            safeAreaVersion = area.version,
            origin = PetPosition.ORIGIN_USER_DRAG,
            migrationState = PetPosition.MIGRATION_DONE,
            updatedAt = updatedAt,
        )
    }

    /** One-shot migration: a stored value wins; else dock; else the default. */
    fun migrate(
        stored: PetPosition?,
        dockSide: String?,
        dockY: Float?,
        area: PetUsableArea,
        restW: Float,
        restH: Float,
        updatedAt: Long,
    ): PetPosition {
        if (stored != null) return clamp(stored, area, restW, restH)
        if (dockSide != null) {
            return fromLegacyDock(
                left = dockSide == "left",
                yFraction = dockY ?: 0.62f,
                area = area,
                restW = restW,
                restH = restH,
                updatedAt = updatedAt,
            )
        }
        return fromLegacyDock(
            left = false,
            yFraction = 0.62f,
            area = area,
            restW = restW,
            restH = restH,
            updatedAt = updatedAt,
        ).copy(origin = PetPosition.ORIGIN_DEFAULT)
    }
}
