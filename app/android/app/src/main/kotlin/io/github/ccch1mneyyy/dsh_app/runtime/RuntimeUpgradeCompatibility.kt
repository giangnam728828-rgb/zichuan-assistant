package io.github.ccch1mneyyy.dsh_app.runtime

import io.github.ccch1mneyyy.dsh_app.files.GuestFiles
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import org.json.JSONObject

/**
 * Decide whether this APK's engine may replace the one inside an existing rootfs.
 *
 * "baseId" is the identity of the base the runtime was built against: Ubuntu base
 * archive, the exact .deb set and the Python build. It changes whenever any of
 * them changes, so most new engines must not touch a system built from another
 * identity. The one reviewed exception is an explicit migration in
 * runtime/compatibility/approved-base-transitions.json, which the build turns
 * into `upgrade.compatibleFromBaseIds` after checking ABI, Ubuntu and Python.
 *
 * Only the engine paths move; /usr, /var/lib/dpkg, /opt/python and /root are the
 * user's. A failed check leaves everything as it was.
 */
internal fun checkEngineCompatibility(
    baseDir: File, raw: JSONObject, version: String, abi: String,
    payloadTree: File = File(baseDir, "staging"),
    onLog: (String) -> Unit = {},
): EngineUpgradeSpec {
    fun reject(reason: String, detail: String): Nothing {
        onLog("[dsh-app] runtime compatibility: rejected: $detail")
        throw RuntimeUpgradeBlocked(reason)
    }

    val rootfs = File(baseDir, "rootfs")
    if (Files.isSymbolicLink(rootfs.toPath()) || File(baseDir, "home.carry").exists()) {
        reject("legacy_interrupted", "an older swap left rootfs or the user's home in limbo")
    }
    val next = parseUpgrade(raw)
    val shipped = readRuntimeInfo(payloadTree)
    if (parseUpgrade(shipped) != next || shipped.optString("runtimeVersion") != version) {
        reject("manifest", "staging/runtime.json does not describe this APK's payload")
    }
    val base = baseCompatibility(raw, shipped)
    val previous = readRuntimeInfo(rootfs)
    if (File(baseDir, "rootfs.old").exists()) {
        // Legacy activation wrote this marker after restoring home and syncing data,
        // before deleting rootfs.old. A matching marker leaves only retired-tree cleanup.
        val committed = runCatching { File(baseDir, "rootfs.version").readText() }.getOrNull()
        if (committed.isNullOrEmpty() || committed != previous.optString("runtimeVersion")) {
            reject("legacy_interrupted", "rootfs.old is present without a matching ready marker")
        }
        File(baseDir, "rootfs.old").deleteRecursivelySafely()
    }
    if (previous.optString("abi") != abi || shipped.optString("abi") != abi) {
        reject("base", "abi is ${previous.optString("abi")}/${shipped.optString("abi")}, expected $abi")
    }
    // Ubuntu identity is checked for every upgrade, not only for a migration:
    // the engine links against this distribution's loader and libraries.
    val installed = osIdentity(rootfs)
    val expectedOs = base?.osRelease ?: osIdentity(payloadTree)
    if (installed != expectedOs) {
        reject("base", "installed Ubuntu ${installed.joinToString(" ")} != ${expectedOs.joinToString(" ")}")
    }
    // An engine is linked against one Python build's headers and ABI; a different
    // interpreter means this is no longer the base the engine was built for.
    val expectedPython = base?.python3Sha256
    if (expectedPython != null && !matchesPython(rootfs, expectedPython)) {
        reject("base", "installed Python digest differs from the base this engine was built for")
    }
    if (previous.has("upgrade")) {
        val previousBaseId = parseUpgrade(previous).baseId
        if (previousBaseId == next.baseId) {
            onLog("[dsh-app] runtime compatibility: same base ${next.baseId.take(16)}…")
        } else if (!approvedTransition(previousBaseId, next, base, rootfs, installed, onLog)) {
            reject(
                "base",
                "baseId $previousBaseId is not an approved predecessor of ${next.baseId} " +
                    "(abi=$abi, installed Ubuntu ${installed.joinToString(" ")}, " +
                    "approved=${next.compatibleFromBaseIds.size})",
            )
        }
    } else {
        // One-time adoption of old bundles. Do not infer compatibility just
        // from rNN or Node versions. Keep Python and all user pip packages.
        if (previous.optString("ubuntuVersion") != next.ubuntuVersion) {
            reject("base", "installed ubuntuVersion ${previous.optString("ubuntuVersion")} != ${next.ubuntuVersion}")
        }
        if (!(if (base != null) matchesPython(rootfs, base.python3Sha256) else samePython(rootfs, payloadTree))) {
            reject("base", "installed Python differs from the base this engine was built for")
        }
    }
    return next
}

/**
 * Read-only form of the same checks, run before a 550 MB extraction instead of
 * after it. It only looks at an already installed runtime; first installs,
 * interrupted transactions and unmarked trees are left to the real path, which
 * also owns every write. Anything it cannot parse is left to that path too, so a
 * recoverable install can never be turned into a failure by the shortcut.
 */
internal fun preflightEngineCompatibility(
    baseDir: File, raw: JSONObject, abi: String, onLog: (String) -> Unit = {},
): EngineUpgradeSpec? {
    val rootfs = File(baseDir, "rootfs")
    if (!Files.exists(rootfs.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) return null
    if (Files.isSymbolicLink(rootfs.toPath())) return null
    if (File(baseDir, "home.carry").exists() || File(baseDir, "rootfs.old").exists()) return null
    // No ready marker means a first activation was interrupted; resume owns that case.
    if (!File(baseDir, "rootfs.version").isFile) return null

    fun reject(detail: String): Nothing {
        onLog("[dsh-app] runtime compatibility: rejected before extraction: $detail")
        throw RuntimeUpgradeBlocked("base")
    }

    // Preflight is an optimisation, never a new gate: if anything here cannot be
    // read, the authoritative path below decides. Only a positively proven
    // incompatibility (base / ABI / Ubuntu / Python / baseId) may stop the install
    // here, because that refusal is exactly what the real path would produce --
    // it just happens before a 554 MB extraction instead of after it.
    val next = try { parseUpgrade(raw) } catch (_: RuntimeUpgradeBlocked) { return null }
    val base = if (raw.has("baseCompatibility")) {
        try { parseBaseCompatibility(raw) } catch (_: RuntimeUpgradeBlocked) { return null }
    } else null
    val previous = try { readRuntimeInfo(rootfs) } catch (_: RuntimeUpgradeBlocked) { return null }
    if (previous.optString("abi") != abi) {
        reject("abi is ${previous.optString("abi")}, expected $abi")
    }
    val installed = osIdentity(rootfs)
    if (base != null && installed != base.osRelease) {
        reject("installed Ubuntu ${installed.joinToString(" ")} != ${base.osRelease.joinToString(" ")}")
    }
    val expectedPython = base?.python3Sha256
    if (expectedPython != null && !matchesPython(rootfs, expectedPython)) {
        reject("installed Python digest differs from the base this engine was built for ($expectedPython)")
    }
    if (previous.has("upgrade")) {
        val previousBaseId = try { parseUpgrade(previous).baseId } catch (_: RuntimeUpgradeBlocked) { return null }
        if (previousBaseId != next.baseId) {
            if (!approvedTransition(previousBaseId, next, base, rootfs, installed, onLog)) {
                reject("baseId $previousBaseId is not an approved predecessor of ${next.baseId}")
            }
        }
    } else if (previous.optString("ubuntuVersion") != next.ubuntuVersion) {
        reject("installed ubuntuVersion ${previous.optString("ubuntuVersion")} != ${next.ubuntuVersion}")
    }
    onLog("[dsh-app] runtime compatibility: preflight passed; extracting payload")
    return next
}

/** Both layers have been extracted; verify their shared base identity before the first activation. */
internal fun checkLayeredFirstInstall(tree: File, raw: JSONObject, version: String, abi: String) {
    val shipped = readRuntimeInfo(tree)
    if (parseUpgrade(shipped) != parseUpgrade(raw) || shipped.optString("runtimeVersion") != version) {
        throw RuntimeUpgradeBlocked("manifest")
    }
    val base = parseBaseCompatibility(raw)
    if (parseBaseCompatibility(shipped) != base) throw RuntimeUpgradeBlocked("manifest")
    if (shipped.optString("abi") != abi || osIdentity(tree) != base.osRelease) {
        throw RuntimeUpgradeBlocked("base")
    }
    val pythonMatches = if (base.python3Sha256 != null) matchesPython(tree, base.python3Sha256)
        else !Files.exists(File(tree, "opt/python/bin/python3").toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
    if (!pythonMatches) throw RuntimeUpgradeBlocked("base")
}

private data class BaseCompatibility(val osRelease: List<String>, val python3Sha256: String?)

/**
 * The compatibility descriptor must exist once a build publishes one, and the
 * payload must describe the same base as the APK. Older APKs have none; their
 * installs keep the previous behaviour instead of being called corrupt.
 */
private fun baseCompatibility(raw: JSONObject, shipped: JSONObject): BaseCompatibility? {
    if (!raw.has("baseCompatibility")) return null
    val base = parseBaseCompatibility(raw)
    if (parseBaseCompatibility(shipped) != base) throw RuntimeUpgradeBlocked("manifest")
    return base
}

private fun parseBaseCompatibility(raw: JSONObject): BaseCompatibility = try {
    val base = raw.getJSONObject("baseCompatibility")
    if (base.getInt("schema") != 1 || !base.has("python3Sha256")) throw RuntimeUpgradeBlocked("manifest")
    val os = base.getJSONObject("osRelease")
    val python = if (base.isNull("python3Sha256")) null else base.getString("python3Sha256")
    if (python != null && !python.matches(Regex("[0-9a-f]{64}"))) throw RuntimeUpgradeBlocked("manifest")
    BaseCompatibility(listOf(os.getString("ID"), os.getString("VERSION_ID")), python)
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

/**
 * An explicit, reviewed old -> new migration. Every condition must hold: the id
 * is listed exactly, the installed Ubuntu matches what the new base declares, and
 * the installed Python is the same binary the new base was built with. Anything
 * else keeps the block in place.
 */
private fun approvedTransition(
    previousBaseId: String, next: EngineUpgradeSpec, base: BaseCompatibility?,
    rootfs: File, installed: List<String>, onLog: (String) -> Unit,
): Boolean {
    if (previousBaseId !in next.compatibleFromBaseIds) return false
    if (base == null || base.python3Sha256 == null) return false
    if (installed != base.osRelease) return false
    if (!matchesPython(rootfs, base.python3Sha256)) return false
    onLog("[dsh-app] runtime compatibility: approved transition")
    onLog("[dsh-app] runtime compatibility: fromBaseId=$previousBaseId")
    onLog("[dsh-app] runtime compatibility: toBaseId=${next.baseId}")
    onLog("[dsh-app] runtime compatibility: osRelease=${installed.joinToString(" ")}")
    onLog("[dsh-app] runtime compatibility: python: matched")
    return true
}

private fun readRuntimeInfo(tree: File): JSONObject = try {
    // An existing image may still hold a tawc backup token before any new launch.
    val file = File(tree, "etc/dsh-app/runtime.json").takeIf { it.isFile }
        ?: GuestFiles.resolve(tree, "/etc/dsh-app/runtime.json", PhoneStorage.GUEST_PATH)
        ?: throw RuntimeUpgradeBlocked("manifest")
    JSONObject(file.readText())
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

private fun parseUpgrade(json: JSONObject): EngineUpgradeSpec = try {
    val upgrade = json.getJSONObject("upgrade")
    if (upgrade.getInt("schema") != 1) throw RuntimeUpgradeBlocked("manifest")
    val paths = upgrade.getJSONArray("paths")
    val approved = if (!upgrade.has("compatibleFromBaseIds")) emptyList()
    else upgrade.getJSONArray("compatibleFromBaseIds").let { array ->
        List(array.length()) { array.getString(it) }
    }
    EngineUpgradeSpec(upgrade.getString("baseId"), upgrade.getString("ubuntuVersion"),
        List(paths.length()) { paths.getString(it) }, approved).also { it.validate() }
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("manifest")
}

private fun osIdentity(tree: File): List<String> = try {
    val file = File(tree, "etc/os-release").takeIf { it.isFile }
        ?: io.github.ccch1mneyyy.dsh_app.files.GuestFiles.resolve(
            tree, "/etc/os-release", PhoneStorage.GUEST_PATH,
        )
        ?: throw RuntimeUpgradeBlocked("base")
    val rows = file.readLines()
    listOf("ID", "VERSION_ID").map { key ->
        rows.single { it.startsWith("$key=") }.substringAfter('=').trim().trim('"', '\'')
    }
} catch (_: Exception) {
    throw RuntimeUpgradeBlocked("base")
}

private fun pythonDigest(tree: File): List<Byte> {
    val hash = MessageDigest.getInstance("SHA-256")
    File(tree, "opt/python/bin/python3").inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            hash.update(buffer, 0, count)
        }
    }
    return hash.digest().toList()
}

private fun samePython(old: File, next: File): Boolean = try {
    pythonDigest(old) == pythonDigest(next)
} catch (_: Exception) { false }

private fun matchesPython(tree: File, expected: String?): Boolean = try {
    expected != null && pythonDigest(tree).joinToString("") { "%02x".format(it) } == expected
} catch (_: Exception) { false }
