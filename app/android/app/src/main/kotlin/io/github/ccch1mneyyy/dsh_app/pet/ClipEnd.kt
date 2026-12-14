package io.github.ccch1mneyyy.dsh_app.pet

/**
 * One played clip's identity, owned by Dart: the token names the clip, the generation names the
 * task run it belongs to. Native code only stores, compares and echoes it back — it never invents
 * a token ([of] returns null for anything that is not already a valid identity).
 */
class ActiveClip private constructor(
    val clipToken: String,
    val runGeneration: Long,
) {
    companion object {
        /** Token rule shared by identity creation and event validation; the value is never normalized. */
        fun isValidToken(token: String?): Boolean = !token.isNullOrBlank()

        /** The identity, or null when either field is absent: no identity, no lifecycle. */
        fun of(clipToken: String?, runGeneration: Long): ActiveClip? =
            if (!isValidToken(clipToken) || runGeneration <= 0L) null
            else ActiveClip(clipToken!!, runGeneration)
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ActiveClip) return false
        return clipToken == other.clipToken && runGeneration == other.runGeneration
    }

    override fun hashCode(): Int = 31 * clipToken.hashCode() + runGeneration.hashCode()

    override fun toString(): String = "ActiveClip($clipToken#$runGeneration)"
}

/** Why a tokenized clip stopped. Native only ever reports these two. */
enum class ClipEndReason(val wire: String) {
    NATURAL("natural"),
    CANCELLED("cancelled"),
}

/** A tokenized clip that finished naturally or was cancelled; [clip] is frozen at that moment. */
data class ClipEnd(val clip: ActiveClip, val reason: ClipEndReason) {
    val clipToken: String get() = clip.clipToken
    val runGeneration: Long get() = clip.runGeneration
}
