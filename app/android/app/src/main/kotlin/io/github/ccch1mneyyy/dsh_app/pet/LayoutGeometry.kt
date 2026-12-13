package io.github.ccch1mneyyy.dsh_app.pet

/**
 * The native twin of Dart's `PetLayoutGeometry`. Same formulas, same inputs,
 * same outputs — a pack must not look different in the overlay than it does
 * inside the app.
 *
 * Everything is [Double] on purpose: the two ends are compared field by field
 * against shared fixtures, and Float would make 158.2 disagree with 158.2.
 */
data class LayoutGeometry(
    val layout: PetLayoutId,
    val scale: Double,
    val canvasLeft: Double,
    val canvasTop: Double,
    val canvasW: Double,
    val canvasH: Double,
    val contentLeft: Double,
    val contentTop: Double,
    val contentW: Double,
    val contentH: Double,
    val hitLeft: Double,
    val hitTop: Double,
    val hitW: Double,
    val hitH: Double,
    val footX: Double,
    val footY: Double,
) {
    val windowW: Double get() = canvasW
    val windowH: Double get() = canvasH

    /** Where the foot sits inside the canvas, 0..1. */
    val footXRatio: Double get() = if (canvasW <= 0) 0.0 else (footX - canvasLeft) / canvasW
    val footYRatio: Double get() = if (canvasH <= 0) 0.0 else (footY - canvasTop) / canvasH

    fun toMap(): Map<String, Any?> = linkedMapOf(
        "canvasH" to canvasH,
        "canvasLeft" to canvasLeft,
        "canvasTop" to canvasTop,
        "canvasW" to canvasW,
        "contentH" to contentH,
        "contentLeft" to contentLeft,
        "contentTop" to contentTop,
        "contentW" to contentW,
        "footX" to footX,
        "footY" to footY,
        "hitH" to hitH,
        "hitLeft" to hitLeft,
        "hitTop" to hitTop,
        "hitW" to hitW,
        "layout" to layout.wire,
        "scale" to scale,
    )

    companion object {
        /** Resolves [spec] so its anchor lands exactly on ([footX], [footY]). */
        fun resolve(
            spec: PetLayoutSpec,
            layout: PetLayoutId,
            targetHeightPx: Double,
            footX: Double,
            footY: Double,
        ): LayoutGeometry {
            val scale = if (spec.canvasH <= 0.0) 0.0 else targetHeightPx / spec.canvasH
            val left = footX - spec.anchorX * scale
            val top = footY - spec.baseline * scale
            return LayoutGeometry(
                layout = layout,
                scale = scale,
                canvasLeft = left,
                canvasTop = top,
                canvasW = spec.canvasW * scale,
                canvasH = spec.canvasH * scale,
                contentLeft = left + spec.contentBox.x * scale,
                contentTop = top + spec.contentBox.y * scale,
                contentW = spec.contentBox.w * scale,
                contentH = spec.contentBox.h * scale,
                hitLeft = left + spec.hitBox.x * scale,
                hitTop = top + spec.hitBox.y * scale,
                hitW = spec.hitBox.w * scale,
                hitH = spec.hitBox.h * scale,
                footX = footX,
                footY = footY,
            )
        }
    }
}
