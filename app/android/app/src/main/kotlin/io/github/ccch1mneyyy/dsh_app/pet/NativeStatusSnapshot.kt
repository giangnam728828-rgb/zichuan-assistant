package io.github.ccch1mneyyy.dsh_app.pet

/**
 * Native status snapshot authority (S8): the single source for `statusVersion` and the complete
 * six-key clip status contract (`statusVersion`, `windowEpoch`, `activeClipToken`,
 * `clipClockRunning`, `companionRendering`, `windowAttached`).
 *
 * The version is derived from the full status content map excluding `statusVersion` itself:
 * any old-field or six-key change increments it monotonically, an unchanged repeat keeps the
 * version, and `Long.MAX_VALUE` is a terminal sentinel that never overflows or wraps.
 */
internal class NativeStatusSnapshot(
    initialVersion: Long = 0L,
) {
    private var version: Long = initialVersion.coerceIn(0L, Long.MAX_VALUE)
    private var lastContent: Map<String, Any?>? = null

    val statusVersion: Long get() = version
    val terminal: Boolean get() = version == Long.MAX_VALUE

    fun snapshot(
        base: Map<String, Any?>,
        windowEpoch: Long,
        activeClipToken: String?,
        clipClockRunning: Boolean,
        companionRendering: Boolean,
        windowAttached: Boolean,
    ): Map<String, Any?> {
        val content = LinkedHashMap<String, Any?>(base.size + 5)
        content.putAll(base)
        content.remove("statusVersion")
        content["windowEpoch"] = windowEpoch
        content["activeClipToken"] = activeClipToken
        content["clipClockRunning"] = clipClockRunning
        content["companionRendering"] = companionRendering
        content["windowAttached"] = windowAttached

        val previous = lastContent
        if (previous == null) {
            lastContent = LinkedHashMap(content)
        } else if (previous != content) {
            lastContent = LinkedHashMap(content)
            if (version < Long.MAX_VALUE) version++
        }

        val out = LinkedHashMap<String, Any?>(content.size + 1)
        out["statusVersion"] = version
        out.putAll(content)
        return out
    }

    /** Production entry: identity and clock come from the real [player] at monotonic [nowMs]. */
    fun snapshot(
        base: Map<String, Any?>,
        windowEpoch: Long,
        player: PetPlayer,
        nowMs: Long,
        companionRendering: Boolean,
        windowAttached: Boolean,
    ): Map<String, Any?> = snapshot(
        base = base,
        windowEpoch = windowEpoch,
        activeClipToken = player.activeClipToken,
        clipClockRunning = player.clipClockRunning(nowMs),
        companionRendering = companionRendering,
        windowAttached = windowAttached,
    )
}
