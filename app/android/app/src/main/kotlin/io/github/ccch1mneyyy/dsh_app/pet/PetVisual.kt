package io.github.ccch1mneyyy.dsh_app.pet

/**
 * The optional `visual` block of `pack.json` (DESKTOP_PET_VISUAL_PROTOCOL.md §9).
 *
 * Dart evaluates `stateMapping`; this side only reads the geometry and the
 * clips it is told to play, so the two ends can never invent different frame
 * mappings. A missing or broken block returns null and the pack keeps the
 * legacy renderer.
 */
enum class PetLayoutId(val wire: String) {
    STANDING("standing"),
    CLIPBOARD("clipboard"),
    TYPING("typing");

    companion object {
        fun of(name: String?): PetLayoutId? = entries.firstOrNull { it.wire == name }
    }
}

data class PetLayoutSpec(
    val canvasW: Int,
    val canvasH: Int,
    val anchorX: Float,
    val baseline: Float,
    val contentBox: PetBox,
    val hitBox: PetBox,
)

data class PetClipSpec(
    /** Null means `any`: usable on every layout (tap, blink, sparkle). */
    val layout: PetLayoutId?,
    val anim: String,
    val loop: Boolean,
    val ms: Int?,
    val overlay: Boolean,
)

class PetVisual(
    val schemaVersion: Int,
    val defaultLayout: PetLayoutId,
    val startMs: Int,
    val layouts: Map<PetLayoutId, PetLayoutSpec>,
    val clips: Map<String, PetClipSpec>,
    val roam: Boolean,
) {
    val usable: Boolean
        get() = layouts.containsKey(PetLayoutId.STANDING) && clips.containsKey(IDLE_BREATH)

    fun layoutOf(id: PetLayoutId?): PetLayoutSpec? = layouts[id] ?: layouts[defaultLayout]

    fun clipOf(name: String?): PetClipSpec? = name?.let { clips[it] }

    companion object {
        const val SUPPORTED_SCHEMA = 1
        const val IDLE_BREATH = "idleBreath"
        const val DEFAULT_START_MS = 400

        /** null: no block, or unusable; either way the legacy renderer stays. */
        fun parse(raw: Any?, animations: Set<String>): PetVisual? {
            val root = raw as? Map<*, *> ?: return null
            if (root.isEmpty()) return null
            val schema = (root["schemaVersion"] as? Number)?.toInt() ?: SUPPORTED_SCHEMA
            if (schema != SUPPORTED_SCHEMA) return null

            val layouts = LinkedHashMap<PetLayoutId, PetLayoutSpec>()
            val rawLayouts = root["layouts"] as? Map<*, *> ?: return null
            for ((key, value) in rawLayouts) {
                val id = PetLayoutId.of(key as? String) ?: return null
                layouts[id] = layout(value) ?: return null
            }
            if (!layouts.containsKey(PetLayoutId.STANDING)) return null

            val clips = LinkedHashMap<String, PetClipSpec>()
            val rawClips = root["clips"] as? Map<*, *> ?: return null
            for ((key, value) in rawClips) {
                val name = key as? String ?: return null
                val m = value as? Map<*, *> ?: return null
                val anim = (m["anim"] as? String)?.takeIf { it in animations } ?: return null
                val layoutName = m["layout"] as? String
                val layout = when {
                    layoutName == null || layoutName == "any" -> null
                    else -> PetLayoutId.of(layoutName) ?: return null
                }
                if (layout != null && !layouts.containsKey(layout)) return null
                val ms = (m["ms"] as? Number)?.toInt()
                if (ms != null && ms <= 0) return null
                clips[name] = PetClipSpec(
                    layout = layout,
                    anim = anim,
                    loop = m["loop"] != false,
                    ms = ms,
                    overlay = m["overlay"] == true,
                )
            }
            val idle = clips[IDLE_BREATH] ?: return null
            if (idle.layout != PetLayoutId.STANDING) return null

            val presentation = root["presentation"] as? Map<*, *>
            val startMs = ((presentation?.get("startMs") as? Number)?.toInt() ?: DEFAULT_START_MS).coerceIn(80, 5000)
            return PetVisual(
                schemaVersion = schema,
                defaultLayout = PetLayoutId.of(root["defaultLayout"] as? String) ?: PetLayoutId.STANDING,
                startMs = startMs,
                layouts = layouts,
                clips = clips,
                roam = root["roam"] == true,
            )
        }

        private fun layout(raw: Any?): PetLayoutSpec? {
            val m = raw as? Map<*, *> ?: return null
            val canvas = m["canvas"] as? Map<*, *> ?: return null
            val w = (canvas["w"] as? Number)?.toInt()?.takeIf { it > 0 } ?: return null
            val h = (canvas["h"] as? Number)?.toInt()?.takeIf { it > 0 } ?: return null
            val anchor = m["anchor"] as? Map<*, *> ?: return null
            val ax = (anchor["x"] as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: return null
            val baseline = (anchor["baseline"] as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: return null
            val content = box(m["contentBox"]) ?: return null
            val hit = box(m["hitBox"]) ?: content
            return PetLayoutSpec(
                canvasW = w,
                canvasH = h,
                anchorX = ax.coerceIn(0f, w.toFloat()),
                baseline = baseline.coerceIn(0f, h.toFloat()),
                contentBox = content,
                hitBox = hit,
            )
        }

        private fun box(raw: Any?): PetBox? {
            val m = raw as? Map<*, *> ?: return null
            val x = (m["x"] as? Number)?.toFloat() ?: return null
            val y = (m["y"] as? Number)?.toFloat() ?: return null
            val w = (m["w"] as? Number)?.toFloat()?.takeIf { it > 0 } ?: return null
            val h = (m["h"] as? Number)?.toFloat()?.takeIf { it > 0 } ?: return null
            return PetBox(x, y, w, h)
        }
    }
}
