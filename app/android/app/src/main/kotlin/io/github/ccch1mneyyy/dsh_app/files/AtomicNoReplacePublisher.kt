package io.github.ccch1mneyyy.dsh_app.files

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption

/**
 * Structured result of one atomic no-replace publish attempt. [ok] is the only
 * success signal: native has already fsync'd .part, verified size/SHA-256, run
 * renameat2(RENAME_NOREPLACE), verified the published inode/bytes and fsync'd the
 * directory. Negative [errno] (-1) denotes a JNI bridge/library failure, never a
 * kernel errno, and is never treated as a filename conflict.
 */
internal data class AtomicPublishResult(
    val errno: Int,
    val errnoName: String,
    val stage: String,
    val renamed: Boolean,
    val detail: String = "",
) {
    val ok: Boolean get() = errno == 0 && stage == "ok" && renamed
}

internal fun interface AtomicNoReplacePublisher {
    fun publish(part: File, targetDir: File, targetName: String, expectedSize: Long, expectedSha256: String): AtomicPublishResult
}

internal object NativeAtomicPublishBridge {
    @JvmStatic
    external fun renameNoReplace(
        parentDirUtf8: ByteArray,
        sourceNameUtf8: ByteArray,
        targetNameUtf8: ByteArray,
        expectedSize: Long,
        expectedSha256Ascii: ByteArray,
    ): Array<String>
}

internal object AtomicPublishNativeLoader {
    const val LIB_NAME = "za_atomic_publish"
    const val HOST_LIB_PROPERTY = "za.atomicpublish.hostLibPath"

    private val loadResult: Result<Unit> by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        runCatching {
            val hostPath = System.getProperty(HOST_LIB_PROPERTY)
            if (!hostPath.isNullOrEmpty()) System.load(hostPath) else System.loadLibrary(LIB_NAME)
        }
    }

    fun error(): Throwable? = loadResult.exceptionOrNull()
}

/** Strict component name shared by Kotlin pre-check and native validator. */
internal fun isStrictPublishBasename(name: String): Boolean {
    if (name.isEmpty() || name == "." || name == "..") return false
    if (name.toByteArray(Charsets.UTF_8).size > 255) return false
    for (ch in name) {
        val code = ch.code
        if (ch == '/' || ch == '\\' || code < 0x20 || code == 0x7f) return false
    }
    return true
}

/**
 * Production default publisher. Calls kernel renameat2(RENAME_NOREPLACE) through
 * the native bridge on the same parent dirfd. Any load failure, linkage error or
 * bridge exception returns a fail-closed result; it never falls back to move/link.
 */
internal class NativeRenameNoReplacePublisher(
    private val ensureLibraryLoaded: () -> Throwable? = { AtomicPublishNativeLoader.error() },
) : AtomicNoReplacePublisher {
    override fun publish(
        part: File,
        targetDir: File,
        targetName: String,
        expectedSize: Long,
        expectedSha256: String,
    ): AtomicPublishResult {
        val precheck = precheck(part, targetDir, targetName, expectedSize, expectedSha256)
        if (precheck != null) return precheck

        val loadError: Throwable? = try {
            ensureLibraryLoaded()
        } catch (t: Throwable) {
            t
        }
        if (loadError != null) {
            return AtomicPublishResult(
                BRIDGE_ERRNO, "BRIDGE_LOAD_FAILURE", "native_bridge_load", false, safeMessage(loadError),
            )
        }

        return try {
            val raw = NativeAtomicPublishBridge.renameNoReplace(
                targetDir.path.toByteArray(Charsets.UTF_8),
                part.name.toByteArray(Charsets.UTF_8),
                targetName.toByteArray(Charsets.UTF_8),
                expectedSize,
                expectedSha256.toByteArray(Charsets.US_ASCII),
            )
            if (raw.size < 5) {
                AtomicPublishResult(BRIDGE_ERRNO, "BRIDGE_BAD_RESULT", "native_bridge_parse", false, "short result array")
            } else {
                val errno = raw[0].toIntOrNull()
                if (errno == null) {
                    AtomicPublishResult(BRIDGE_ERRNO, "BRIDGE_BAD_RESULT", "native_bridge_parse", false, "non-integer errno")
                } else {
                    AtomicPublishResult(errno, raw[1], raw[2], raw[3] == "1", raw[4])
                }
            }
        } catch (t: Throwable) {
            AtomicPublishResult(BRIDGE_ERRNO, "BRIDGE_CALL_FAILURE", "native_bridge_call", false, safeMessage(t))
        }
    }

    private fun precheck(
        part: File,
        targetDir: File,
        targetName: String,
        expectedSize: Long,
        expectedSha256: String,
    ): AtomicPublishResult? {
        if (!isStrictPublishBasename(part.name) || !isStrictPublishBasename(targetName)) {
            return AtomicPublishResult(22, "EINVAL", "validate_target_name", false, "invalid basename")
        }
        if (expectedSize < 0 || expectedSha256.length != 64 ||
            expectedSha256.any { !(it in '0'..'9' || it in 'a'..'f') }
        ) {
            return AtomicPublishResult(22, "EINVAL", "validate_params", false, "invalid expected size or sha256")
        }
        if (!Files.isRegularFile(part.toPath(), LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(part.toPath())) {
            return AtomicPublishResult(22, "EINVAL", "verify_source_type", false, "source part is not a regular file")
        }
        try {
            val partParent = part.parentFile?.canonicalPath
            val dirCanonical = targetDir.canonicalPath
            if (partParent == null || partParent != dirCanonical) {
                return AtomicPublishResult(18, "EXDEV", "precheck_same_directory", false, "source part and target must share directory")
            }
        } catch (e: IOException) {
            return AtomicPublishResult(5, "EIO", "precheck_parent_canonical", false, safeMessage(e))
        }
        return null
    }

    private fun safeMessage(t: Throwable): String = (t.message ?: t.javaClass.simpleName).replace('\n', ' ').take(240)

    companion object {
        const val BRIDGE_ERRNO = -1
    }
}
