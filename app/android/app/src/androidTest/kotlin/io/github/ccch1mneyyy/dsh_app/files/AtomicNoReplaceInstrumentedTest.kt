package io.github.ccch1mneyyy.dsh_app.files

import android.test.AndroidTestCase
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.UUID

/**
 * Compile-verified device-side candidate smoke tests for ZA-B1-IMPLEMENT-001.
 *
 * NOT EXECUTED in ZA-B1-IMPLEMENT-001: no APK was installed, no ADB/device Probe was run.
 * Uses only the app-private cache directory; public Download/知川助手 FUSE verification
 * remains subject to separate ChatGPT review and explicit user device authorization.
 */
@Suppress("DEPRECATION")
class AtomicNoReplaceInstrumentedTest : AndroidTestCase() {

    private fun withPrivateDir(block: (File) -> Unit) {
        val dir = File(context.cacheDir, "za-b1-native-smoke-${UUID.randomUUID()}")
        assertTrue(dir.mkdirs())
        try {
            block(dir)
        } finally {
            dir.deleteRecursively()
        }
    }

    fun testNativePublisherLoadsAndPublishesInAppPrivateDir() = withPrivateDir { dir ->
        val publisher = NativeRenameNoReplacePublisher()
        val part = File(dir, ".part-src")
        part.writeText("device-private-candidate")
        val sha = MessageDigestHolder.sha256(part.readBytes())
        val result = publisher.publish(part, dir, "out.txt", part.length(), sha)
        assertTrue("native publish failed: $result", result.ok)
        assertEquals("device-private-candidate", File(dir, "out.txt").readText())
        assertFalse(part.exists())
    }

    fun testNativePublisherNeverOverwritesExistingTarget() = withPrivateDir { dir ->
        val target = File(dir, "out.txt").apply { writeText("existing") }
        val part = File(dir, ".part-src").apply { writeText("candidate") }
        val sha = MessageDigestHolder.sha256(part.readBytes())
        val result = NativeRenameNoReplacePublisher().publish(part, dir, "out.txt", part.length(), sha)
        assertFalse(result.ok)
        assertEquals(17, result.errno)
        assertEquals("existing", target.readText())
        assertTrue(part.isFile)
    }

    fun testNativePublisherRejectsInvalidBasename() = withPrivateDir { dir ->
        val part = File(dir, ".part-src").apply { writeText("x") }
        val result = NativeRenameNoReplacePublisher().publish(part, dir, "../bad", 1, MessageDigestHolder.sha256(byteArrayOf(1)))
        assertFalse(result.ok)
        assertFalse(File(dir.parentFile, "bad").exists())
        assertTrue(Files.isRegularFile(part.toPath(), LinkOption.NOFOLLOW_LINKS))
    }

    private object MessageDigestHolder {
        fun sha256(bytes: ByteArray): String =
            java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }
}
