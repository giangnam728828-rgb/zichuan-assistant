package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context

/**
 * 后台保活租约（V5.0.5 · P0 · 5）。
 *
 * The council and the team keep working in the background, and Android only promises that to a
 * process with a foreground service. Whether that service has to be up is decided here: whoever is
 * working holds a named lease, the last one to leave drops it, and [DshService] starts or stops the
 * foreground hold accordingly. Names are all this keeps — no run state, so a repeated hold or
 * release can never leave the service pinned.
 */
object ActiveWork {

    private val ledger = ActiveWorkLedger()

    /** Names currently held, for the notification and the diagnostics. */
    fun names(): List<String> = ledger.names()

    fun isEmpty(): Boolean = ledger.isEmpty()

    /**
     * Takes ([active] = true) or drops a lease. Only a change talks to the service, so a resumed run
     * re-holding the same name sends nothing.
     */
    fun update(context: Context, name: String, active: Boolean) {
        val name2 = name.trim().take(80)
        if (name2.isEmpty()) return
        // 后台起前台服务会被系统拒绝（Android 12+ 的 FGS 启动限制）：拒绝就是
        // 不保活，绝不能让一次租约把 App 崩掉。
        when (ledger.set(name2, active)) {
            true -> runCatching { DshService.beginHold(context) }
            false -> runCatching { DshService.endHold(context) }
            null -> Unit
        }
    }

    /** The app is going away: nothing may keep the process up for work that no longer exists. */
    fun releaseAll(context: Context) {
        ledger.clear()
        runCatching { DshService.endHold(context) }
    }

    /** Line about the hold for the runtime log (no user content, names only). */
    fun describe(): String =
        if (ledger.isEmpty()) "active work: none" else "active work: ${ledger.names().joinToString(",")}"
}

/**
 * The lease table itself. Plain Kotlin, so the counting rules are unit-tested on the JVM without an
 * Android runtime; [ActiveWork] is only the part that needs a Context.
 */
class ActiveWorkLedger {

    private val names = LinkedHashSet<String>()

    /**
     * Returns true when a lease was added and something is now held, false when a lease was dropped
     * and nothing is held any more, and null when the call changed nothing.
     */
    @Synchronized
    fun set(name: String, active: Boolean): Boolean? {
        val changed = if (active) names.add(name) else names.remove(name)
        if (!changed) return null
        return names.isNotEmpty()
    }

    @Synchronized
    fun names(): List<String> = names.toList()

    @Synchronized
    fun isEmpty(): Boolean = names.isEmpty()

    @Synchronized
    fun clear() = names.clear()
}
