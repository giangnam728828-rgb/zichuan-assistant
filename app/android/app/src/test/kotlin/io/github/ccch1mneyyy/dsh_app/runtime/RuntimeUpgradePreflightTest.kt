package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/** The read-only gate that runs before a 550 MB extraction, not after it. */
class RuntimeUpgradePreflightTest {
    private val base = Files.createTempDirectory("upgrade-preflight").toFile()
    private val abi = "arm64-v8a"
    private val newId = "a".repeat(64)
    private val oldId = "b".repeat(64)

    @After fun cleanup() { base.deleteRecursively() }

    private fun write(path: String, text: String) = File(base, path).apply { parentFile!!.mkdirs(); writeText(text) }
    private fun pythonSha(text: String) = MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    private fun info(version: String, id: String) = JSONObject()
        .put("runtimeVersion", version).put("abi", abi).put("ubuntuVersion", "24.04.5")
        .put("upgrade", JSONObject().put("schema", 1).put("baseId", id)
            .put("ubuntuVersion", "24.04.5").put("paths", JSONArray(ENGINE_PATHS)))
    private fun next(id: String = newId, approved: List<String> = emptyList()) = info("new", id).apply {
        put("baseCompatibility", JSONObject().put("schema", 1)
            .put("osRelease", JSONObject().put("ID", "ubuntu").put("VERSION_ID", "24.04"))
            .put("python3Sha256", pythonSha("python")))
        getJSONObject("upgrade").put("compatibleFromBaseIds", JSONArray(approved))
    }

    private fun installed(id: String = newId, python: String = "python", version: String? = "old") {
        write("rootfs/etc/dsh-app/runtime.json", info("old", id).toString())
        write("rootfs/etc/os-release", "ID=ubuntu\nVERSION_ID=\"24.04\"\n")
        write("rootfs/opt/python/bin/python3", python)
        write("rootfs/var/lib/dpkg/status", "user packages")
        if (version != null) write("rootfs.version", version)
    }

    private fun preflight(raw: JSONObject) = preflightEngineCompatibility(base, raw, abi)

    @Test fun anApprovedOldBasePassesAndNothingIsWritten() {
        installed(id = oldId)
        val before = File(base, "rootfs/var/lib/dpkg/status").readText()
        val spec = preflight(next(approved = listOf(oldId)))
        assertEquals(newId, spec!!.baseId)
        assertEquals("old", File(base, "rootfs.version").readText())
        assertEquals(before, File(base, "rootfs/var/lib/dpkg/status").readText())
        assertFalse(File(base, "staging").exists())
        assertFalse(File(base, "engine.upgrade").exists())
    }

    @Test fun unknownBasesAndChangedPythonAreRejectedBeforeExtraction() {
        installed(id = "c".repeat(64))
        val error = assertThrows(RuntimeUpgradeBlocked::class.java) { preflight(next(approved = listOf(oldId))) }
        assertEquals("runtime_upgrade_blocked:base", error.message)

        installed(id = oldId, python = "different")
        assertThrows(RuntimeUpgradeBlocked::class.java) { preflight(next(approved = listOf(oldId))) }
        assertEquals("old", File(base, "rootfs.version").readText())
    }

    @Test fun differentUbuntuIsRejectedBeforeExtraction() {
        installed(id = oldId)
        write("rootfs/etc/os-release", "ID=debian\nVERSION_ID=\"24.04\"\n")
        assertThrows(RuntimeUpgradeBlocked::class.java) { preflight(next(approved = listOf(oldId))) }
    }

    @Test fun firstInstallsAndInterruptedTreesAreLeftToTheRealPath() {
        assertNull(preflight(next()))
        installed(version = null)
        assertNull(preflight(next()))
        write("home.carry/workspace/project", "carried")
        assertNull(preflight(next()))
        assertTrue(File(base, "home.carry/workspace/project").isFile)
    }

    @Test fun anythingItCannotReadIsLeftToTheRealPath() {
        // A repair install still has to run: the shortcut may not invent a refusal
        // for a manifest or an installed tree it cannot parse.
        installed(id = oldId)
        assertNull(preflight(JSONObject()))
        File(base, "rootfs/etc/dsh-app/runtime.json").delete()
        assertNull(preflight(next(approved = listOf(oldId))))
        assertEquals("old", File(base, "rootfs.version").readText())
    }
}
