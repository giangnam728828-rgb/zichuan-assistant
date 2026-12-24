package io.github.ccch1mneyyy.dsh_app.files

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.WRITE
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Public output layout and safe, resumable migration of the older Download
 * folders to `Download/知川助手`.
 *
 * Safety invariants (ZA-B1-VERIFY-FIX-001):
 * - Migration is COPY only: legacy files in `Download/DSH-Go` and `Download/DSH`
 *   are never deleted, overwritten, truncated, moved or renamed.
 * - Deduplication and legacy hiding require matching size AND SHA-256 of BOTH
 *   source and target against a structurally valid ledger; on any doubt we show
 *   the legacy file (never hide on uncertainty).
 * - Part files are owned only when recorded in a private pending-part journal
 *   BEFORE the public temporary file is created; unknown `.part` files are kept.
 * - Part data is fsynced (`FileChannel.force(true)`), re-hashed, then published
 *   with a same-directory atomic, non-overwriting POSIX hard link (`link(2)`).
 *   If that primitive is unavailable, we fail closed (never fall back to a plain
 *   Files.move) and keep the source and owned `.part` evidence.
 * - Every path component under `Download/知川助手` is checked for symlinks and
 *   canonical containment before it is read, written or cleaned.
 * - Ledger writes fsync + atomically replace; NEVER delete the old ledger first.
 */
internal object DownloadOutputs {
    const val NEW_SUBDIR = "知川助手"
    val LEGACY_SUBDIRS = listOf("DSH-Go", "DSH")
    val ALL_SUBDIRS = listOf(NEW_SUBDIR) + LEGACY_SUBDIRS
    const val MAX_OUTPUTS = 500
    const val GUEST_PATH = "/sdcard"
    const val PART_PREFIX = ".zichuan-migrate-"
    const val PART_SUFFIX = ".part"
    const val MAX_DEPTH = 8
    const val DEFAULT_BATCH = 20
    const val PART_TTL_MS = 10 * 60 * 1000L
    const val LEDGER_VERSION = 1
}

private val SHA256_REGEX = Regex("^[0-9a-f]{64}$")
private val PART_NAME_REGEX = Regex("^\\.zichuan-migrate-[A-Za-z0-9-]+\\.part$")
private val VALID_STATUSES = setOf("copied", "skippedSame", "failed")
private val VALID_PART_STATES = setOf("reserved", "writing", "ready", "failed")

private fun isSafeRelativeSegmentPath(rel: String): Boolean {
    if (rel.isEmpty() || rel.startsWith("/") || rel.endsWith("/")) return false
    if (rel.contains('\\') || rel.any { it.code < 32 || it.code == 127 }) return false
    return rel.split('/').none { it.isEmpty() || it == "." || it == ".." }
}

private fun sha256Hex(bytes: ByteArray): String =
    bytes.joinToString("") { "%02x".format(it) }

private fun sha256Of(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    FileInputStream(file).use { input ->
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            digest.update(buffer, 0, read)
        }
    }
    return sha256Hex(digest.digest())
}

private fun isRealDir(file: File): Boolean =
    Files.isDirectory(file.toPath(), LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(file.toPath())

private fun isRealFile(file: File): Boolean =
    Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(file.toPath())

private fun defaultAtomicReplace(from: File, to: File) {
    try {
        Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    } catch (_: AtomicMoveNotSupportedException) {
        // Same-filesystem POSIX rename(2) with REPLACE_EXISTING never unlinks the
        // destination first. We NEVER delete the old file before moving.
        Files.move(from.toPath(), to.toPath(), StandardCopyOption.REPLACE_EXISTING)
    }
}

private fun writePrivateFileAtomically(file: File, text: String, moveFn: (File, File) -> Unit): Boolean {
    return try {
        val parent = file.parentFile ?: return false
        if (parent.exists() && !isRealDir(parent)) return false
        if (!parent.isDirectory && !parent.mkdirs()) return false
        val temp = File(parent, ".${file.name}.${UUID.randomUUID()}.tmp")
        try {
            val bytes = text.toByteArray(Charsets.UTF_8)
            FileOutputStream(temp).use { out ->
                out.write(bytes)
                out.flush()
                out.fd.sync()
            }
            if (temp.length() != bytes.size.toLong()) return false
            moveFn(temp, file)
            true
        } catch (crash: SimulatedMigrationCrashException) {
            throw crash
        } finally {
            // Only our private temporary ledger copy, never the destination file.
            if (temp.exists()) try {
                Files.deleteIfExists(temp.toPath())
            } catch (_: Exception) {
            }
        }
    } catch (crash: SimulatedMigrationCrashException) {
        throw crash
    } catch (_: Exception) {
        false
    }
}

internal data class MigrationEntry(
    val sourcePath: String,
    val targetPath: String,
    val sourceSize: Long,
    val sourceMtime: Long,
    val targetSize: Long,
    val targetMtime: Long,
    val sha256: String,
    val migrationStatus: String,
    val lastError: String? = null,
    val updatedAt: Long = 0,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("sourcePath", sourcePath)
        put("targetPath", targetPath)
        put("sourceSize", sourceSize)
        put("sourceMtime", sourceMtime)
        put("targetSize", targetSize)
        put("targetMtime", targetMtime)
        put("sha256", sha256)
        put("migrationStatus", migrationStatus)
        if (lastError != null) put("lastError", lastError)
        put("updatedAt", updatedAt)
    }

    companion object {
        /** Strict structural validation; any anomaly returns null. */
        fun fromJson(raw: Any?, downloadsRoot: String = "Download"): MigrationEntry? {
            if (raw !is JSONObject) return null
            fun string(key: String): String? {
                val v = raw.opt(key)
                return v as? String
            }
            fun nonNegLong(key: String): Long? {
                val v = raw.opt(key)
                val n: Long = if (v is Int) v.toLong() else if (v is Long) v else return null
                return if (n >= 0L) n else null
            }
            val source = string("sourcePath") ?: return null
            val target = string("targetPath") ?: return null
            val sha = string("sha256") ?: return null
            val status = string("migrationStatus") ?: return null
            val sourceSize = nonNegLong("sourceSize") ?: return null
            val sourceMtime = nonNegLong("sourceMtime") ?: return null
            val targetSize = nonNegLong("targetSize") ?: return null
            val targetMtime = nonNegLong("targetMtime") ?: return null
            val updatedAt = nonNegLong("updatedAt") ?: return null

            if (status !in VALID_STATUSES) return null
            if (status == "failed") {
                if (sha.isNotEmpty() && !SHA256_REGEX.matches(sha)) return null
            } else if (!SHA256_REGEX.matches(sha)) {
                return null
            }
            val prefix = "$downloadsRoot/"
            if (!source.startsWith(prefix) || !target.startsWith(prefix)) return null
            val srcSegs = source.removePrefix(prefix).split('/')
            if (srcSegs.size < 2 || srcSegs.first() !in DownloadOutputs.LEGACY_SUBDIRS) return null
            if (!isSafeRelativeSegmentPath(srcSegs.drop(1).joinToString("/"))) return null

            val dstSegs = target.removePrefix(prefix).split('/')
            if (dstSegs.size < 2 || dstSegs.first() != DownloadOutputs.NEW_SUBDIR) return null
            if (!isSafeRelativeSegmentPath(dstSegs.drop(1).joinToString("/"))) return null

            return MigrationEntry(
                sourcePath = source,
                targetPath = target,
                sourceSize = sourceSize,
                sourceMtime = sourceMtime,
                targetSize = targetSize,
                targetMtime = targetMtime,
                sha256 = sha,
                migrationStatus = status,
                lastError = if (raw.has("lastError") && !raw.isNull("lastError")) raw.optString("lastError") else null,
                updatedAt = updatedAt,
            )
        }
    }
}

/**
 * Private ledger. A missing/corrupt/unknown-version/invalid-entry ledger returns
 * an empty map so every legacy source stays visible (fail-open). Saving never
 * deletes the old ledger before publishing the new one.
 */
internal class DownloadLedger(
    private val file: File,
    private val downloadsRoot: String = "Download",
    private val moveFn: (File, File) -> Unit = { from, to -> defaultAtomicReplace(from, to) },
) {
    @Volatile
    var lastLoadWasValid: Boolean = true
        private set

    fun load(): Map<String, MigrationEntry> {
        if (!file.exists()) {
            lastLoadWasValid = true
            return emptyMap()
        }
        if (!isRealFile(file)) {
            lastLoadWasValid = false
            return emptyMap()
        }
        val text = try {
            file.readText(Charsets.UTF_8)
        } catch (_: Exception) {
            lastLoadWasValid = false
            return emptyMap()
        }
        return try {
            val root = JSONObject(text)
            val version = root.opt("version")
            if ((version !is Int && version !is Long) || root.getLong("version") != DownloadOutputs.LEDGER_VERSION.toLong()) {
                lastLoadWasValid = false
                return emptyMap()
            }
            val entries = root.opt("entries") as? JSONArray ?: run {
                lastLoadWasValid = false
                return emptyMap()
            }
            val result = LinkedHashMap<String, MigrationEntry>()
            for (i in 0 until entries.length()) {
                val entry = MigrationEntry.fromJson(entries.opt(i), downloadsRoot) ?: run {
                    lastLoadWasValid = false
                    return emptyMap()
                }
                if (result.put(entry.sourcePath, entry) != null) {
                    // Ambiguous duplicate source entry: fail open entirely.
                    lastLoadWasValid = false
                    return emptyMap()
                }
            }
            lastLoadWasValid = true
            result
        } catch (_: Exception) {
            lastLoadWasValid = false
            emptyMap()
        }
    }

    /** Returns true on verified durable replacement; false (old file intact) on failure. */
    fun save(entries: Map<String, MigrationEntry>): Boolean {
        val array = JSONArray()
        for (entry in entries.values.sortedBy { it.sourcePath }) array.put(entry.toJson())
        val text = JSONObject().put("version", DownloadOutputs.LEDGER_VERSION).put("entries", array).toString()
        return writePrivateFileAtomically(file, text, moveFn)
    }
}

internal data class PendingPartRecord(
    val partName: String,
    val randomId: String,
    val targetRelPath: String,
    val createdAt: Long,
    val state: String,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("partName", partName)
        .put("randomId", randomId)
        .put("targetRelPath", targetRelPath)
        .put("createdAt", createdAt)
        .put("state", state)

    companion object {
        fun isValid(r: PendingPartRecord, downloadsRoot: String, expectedNewDirName: String): Boolean {
            if (!PART_NAME_REGEX.matches(r.partName)) return false
            if (File(r.partName).name != r.partName) return false
            if (r.partName != "${DownloadOutputs.PART_PREFIX}${r.randomId}${DownloadOutputs.PART_SUFFIX}") return false
            if (r.randomId.isEmpty() || r.randomId.contains('/') || r.randomId.contains("..")) return false
            if (r.createdAt < 0 || r.state !in VALID_PART_STATES) return false
            val expectedPrefix = "$downloadsRoot/$expectedNewDirName/"
            if (!r.targetRelPath.startsWith(expectedPrefix)) return false
            val sub = r.targetRelPath.removePrefix(expectedPrefix)
            return isSafeRelativeSegmentPath(sub)
        }

        fun fromJson(raw: Any?): PendingPartRecord? {
            if (raw !is JSONObject) return null
            val partName = raw.opt("partName") as? String ?: return null
            val randomId = raw.opt("randomId") as? String ?: return null
            val targetRelPath = raw.opt("targetRelPath") as? String ?: return null
            val state = raw.opt("state") as? String ?: return null
            val cv = raw.opt("createdAt")
            val createdAt: Long = if (cv is Int) cv.toLong() else if (cv is Long) cv else return null
            return PendingPartRecord(partName, randomId, targetRelPath, createdAt, state)
        }
    }
}

/**
 * Private ownership journal for public `.part` files. If this file is corrupt or
 * fails its own write, NO public part file is treated as owned.
 */
internal class PendingPartJournal(
    private val file: File,
    private val downloadsRoot: String = "Download",
    private val expectedNewDirName: String = DownloadOutputs.NEW_SUBDIR,
    private val moveFn: (File, File) -> Unit = { from, to -> defaultAtomicReplace(from, to) },
) {
    /** Returns list (empty when absent) or null when corrupt/invalid -> caller must not delete. */
    fun load(): List<PendingPartRecord>? {
        if (!file.exists()) return emptyList()
        if (!isRealFile(file)) return null
        return try {
            val root = JSONObject(file.readText(Charsets.UTF_8))
            val version = root.opt("version")
            if ((version !is Int && version !is Long) || root.getLong("version") != DownloadOutputs.LEDGER_VERSION.toLong()) return null
            val arr = root.opt("parts") as? JSONArray ?: return null
            val out = ArrayList<PendingPartRecord>(arr.length())
            val seen = HashSet<String>()
            for (i in 0 until arr.length()) {
                val r = PendingPartRecord.fromJson(arr.opt(i)) ?: return null
                if (!PendingPartRecord.isValid(r, downloadsRoot, expectedNewDirName)) return null
                if (!seen.add(r.partName)) return null
                out.add(r)
            }
            out
        } catch (_: Exception) {
            null
        }
    }

    fun save(records: List<PendingPartRecord>): Boolean {
        if (records.any { !PendingPartRecord.isValid(it, downloadsRoot, expectedNewDirName) }) return false
        val arr = JSONArray()
        for (r in records.sortedBy { it.partName }) arr.put(r.toJson())
        val text = JSONObject().put("version", DownloadOutputs.LEDGER_VERSION).put("parts", arr).toString()
        return writePrivateFileAtomically(file, text, moveFn)
    }
}

/** Testable seams; defaults are the strict production implementations. */

/**
 * Strictly non-overwriting, same-directory ATOMIC publish on Android/Linux
 * target filesystems (ext4, f2fs, and the emulated FUSE view of `/sdcard`):
 *
 * - Uses POSIX `link(2)` via `Files.createLink(to, from)` on an already fsynced
 *   `.part` inode in the same directory. `link(2)` atomically creates `to` only
 *   when `to` does not exist; when `to` exists the kernel fails atomically with
 *   EEXIST (`FileAlreadyExistsException`), never truncating, renaming or
 *   replacing the existing directory entry (unlike `rename(2)` / `ATOMIC_MOVE`).
 * - Two concurrent publishers racing for the same `to` are serialized by the
 *   kernel: at most one `link(2)` succeeds and the loser gets EEXIST, so it must
 *   choose a unique suffix or fail; neither can overwrite the other.
 * - Only AFTER the link succeeds do we unlink our own temporary directory entry
 *   `from`; the published inode and its directory entry are untouched.
 * - When `link(2)` is unsupported or denied (EOPNOTSUPP, EXDEV, EPERM, EACCES,
 *   or any other I/O / security failure), we throw
 *   [AtomicPublishUnavailableException] and DO NOT fall back to a plain
 *   `Files.move()`, `REPLACE_EXISTING`, or copy-then-expose: atomic no-replace
 *   cannot be proven, so we fail closed and keep the legacy source plus the
 *   owned `.part` evidence for TTL-aware recovery.
 *
 * [createLink] defaults to `Files.createLink` in production; the seam exists so
 * JVM tests can inject OS-level "hard-link unsupported / operation not
 * permitted" failures into this exact production helper.
 */
internal fun publishPartAtomicallyNoReplace(
    from: File,
    to: File,
    createLink: (java.nio.file.Path, java.nio.file.Path) -> Unit = { target, existing -> Files.createLink(target, existing) },
) {
    try {
        createLink(to.toPath(), from.toPath())
    } catch (exists: FileAlreadyExistsException) {
        throw exists // atomic conflict: caller must pick a unique suffix or fail
    } catch (e: Exception) {
        throw AtomicPublishUnavailableException(
            "atomic_no_replace_unavailable:${e.javaClass.simpleName}:${e.message}",
            e,
        )
    }
    try {
        Files.deleteIfExists(from.toPath())
    } catch (_: Exception) {
        // Target name is linked; leftover temp directory entry is our own inode and non-destructive.
    }
}

internal data class MigrationHooks(
    val onStage: (stage: String, detail: Map<String, Any?>) -> Unit = { _, _ -> },
    val forceChannel: (FileChannel) -> Unit = { channel -> channel.force(true) },
    /** Same-directory atomic, strictly non-overwriting publish. Never fall back to overwrite. */
    val publishAtomicNoReplace: (File, File) -> Unit = { from, to ->
        publishPartAtomicallyNoReplace(from, to)
    },
    val ledgerMove: ((File, File) -> Unit)? = null,
    val partJournalMove: ((File, File) -> Unit)? = null,
    /** Optional free-space probe returning usable bytes for target dir; null -> rely on ENOSPC. */
    val usableSpaceBytes: ((File) -> Long)? = null,
)

internal data class MigrationBatch(
    val copied: Int = 0,
    val skippedSame: Int = 0,
    val failed: Int = 0,
    val abortedForStorage: Boolean = false,
    val abortedForPermission: Boolean = false,
    val ledgerSaveFailed: Int = 0,
)

internal class DownloadMigration(
    private val root: File,
    ledgerFile: File,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val downloadsRoot: String = "Download",
    private val permissionGranted: () -> Boolean = { true },
    private val hooks: MigrationHooks = MigrationHooks(),
    pendingPartsFile: File = File(ledgerFile.parentFile, ledgerFile.name + ".parts.json"),
) {
    private val downloads = File(root, downloadsRoot)
    private val newDir = File(downloads, DownloadOutputs.NEW_SUBDIR)
    private val ledger = DownloadLedger(
        file = ledgerFile,
        downloadsRoot = downloadsRoot,
        moveFn = hooks.ledgerMove ?: { from, to -> defaultAtomicReplace(from, to) },
    )
    private val partJournal = PendingPartJournal(
        file = pendingPartsFile,
        downloadsRoot = downloadsRoot,
        expectedNewDirName = DownloadOutputs.NEW_SUBDIR,
        moveFn = hooks.partJournalMove ?: { from, to -> defaultAtomicReplace(from, to) },
    )

    /** Ownership record count (read-only diagnostic helper for tests). */
    internal fun ownedPartRecordCount(): Int = partJournal.load()?.size ?: -1

    /**
     * Resolve a relative subpath under `newDir` with strict component-by-component
     * checks (ZA-B1-VERIFY-FIX-002 P2):
     * - strict segment validation: no absolute path, `..`, `.`, backslash,
     *   empty segment or control character;
     * - NO symlink at ANY component, including intermediate directories, even
     *   when the canonical path would still be inside `newDir`;
     * - every existing component must be a real directory (or real regular file
     *   for the leaf when [expectRegularFile]), and the canonical path of EVERY
     *   component must remain inside `newDir`;
     * - [allowMissingDirectories] permits not-yet-created directory components
     *   for nested migration target creation, while still rejecting any symlink,
     *   non-directory or canonical escape on every existing component.
     * Returns null on any anomaly so callers fail open.
     */
    private fun resolveSafeNewSubpath(
        rel: String,
        expectRegularFile: Boolean,
        allowMissingDirectories: Boolean = false,
    ): File? {
        if (!isSafeRelativeSegmentPath(rel)) return null
        val segments = rel.split('/')
        val newCanonical = try {
            newDir.canonicalPath
        } catch (_: Exception) {
            return null
        }
        if (!isRealDir(newDir)) return null
        var current = newDir
        var missingFrom = -1
        for ((index, segment) in segments.withIndex()) {
            val child = File(current, segment)
            val path = child.toPath()
            val exists = Files.exists(path, LinkOption.NOFOLLOW_LINKS)
            if (missingFrom >= 0) {
                // Nothing may exist below a missing ancestor (would indicate an unexpected
                // race or symlinked path); never follow or adopt it.
                if (exists) return null
            } else {
                if (Files.isSymbolicLink(path)) return null
                val isLast = index == segments.lastIndex
                if (expectRegularFile && isLast) {
                    if (!exists || !isRealFile(child)) return null
                } else {
                    if (exists && !isRealDir(child)) return null
                    if (!exists) {
                        if (!allowMissingDirectories || expectRegularFile) return null
                        missingFrom = index
                    }
                }
            }
            val canonical = try {
                child.canonicalPath
            } catch (_: Exception) {
                return null
            }
            if (canonical != newCanonical && !canonical.startsWith(newCanonical + File.separator)) return null
            current = child
        }
        return current
    }

    /**
     * Deletes ONLY public temporary files proven to be owned by this migrator via
     * the private pending-part journal, past TTL, non-symlink regular files inside
     * newDir — including nested target directories located from the ownership
     * record's `targetRelPath` parent (ZA-B1-VERIFY-FIX-002 P2).
     * Files with matching name prefix but no ownership record are NEVER deleted;
     * corrupt ownership journal -> nothing is deleted.
     */
    fun cleanupStalePartFiles(ttlMs: Long = DownloadOutputs.PART_TTL_MS) {
        if (!isRealDir(newDir)) return
        val records = partJournal.load() ?: return // corrupt ownership journal: keep everything
        val cutoff = nowMillis() - ttlMs
        val kept = ArrayList<PendingPartRecord>()
        var changed = false
        val expectedPrefix = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/"
        for (record in records) {
            // 4.2.2: re-validate targetRelPath strictly before deriving its parent directory.
            if (!PendingPartRecord.isValid(record, downloadsRoot, DownloadOutputs.NEW_SUBDIR) ||
                !PART_NAME_REGEX.matches(record.partName) ||
                !record.targetRelPath.startsWith(expectedPrefix) ||
                !isSafeRelativeSegmentPath(record.targetRelPath.removePrefix(expectedPrefix))
            ) {
                kept.add(record)
                continue
            }
            if (record.createdAt > cutoff) {
                kept.add(record) // younger than TTL: keep
                continue
            }
            try {
                // 4.2.1 + 4.2.3: locate ownership .part in its target parent directory,
                // checking every component for symlinks, non-directories and canonical escape.
                val relFile = record.targetRelPath.removePrefix(expectedPrefix)
                val parentRel = File(relFile).parent?.replace(File.separatorChar, '/')?.takeIf { it.isNotEmpty() }
                val targetParentDir = if (parentRel == null) {
                    newDir
                } else {
                    resolveSafeNewSubpath(parentRel, expectRegularFile = false) ?: run {
                        kept.add(record) // never follow or delete through a symlink / unsafe component
                        continue
                    }
                }
                val part = File(targetParentDir, record.partName)
                if (!part.exists() && !Files.isSymbolicLink(part.toPath())) {
                    // No leftover public file; ownership record can be retired.
                    changed = true
                    continue
                }
                if (Files.isSymbolicLink(part.toPath()) || !isRealFile(part)) {
                    kept.add(record) // never follow or delete symlinks / non-regular files
                    continue
                }
                if (part.lastModified() > cutoff) {
                    kept.add(record) // still fresh on disk (may be actively written)
                    continue
                }
                val parentCanonical = part.canonicalFile.parentFile?.canonicalPath
                val expectedParentCanonical = targetParentDir.canonicalPath
                if (parentCanonical == null || parentCanonical != expectedParentCanonical) {
                    kept.add(record)
                    continue
                }
                Files.deleteIfExists(part.toPath())
                if (!part.exists()) changed = true else kept.add(record)
            } catch (_: Exception) {
                kept.add(record) // 4.2.6: cleanup failure retains the ownership record for retry
            }
        }
        if (changed) partJournal.save(kept)
    }

    /** Copies up to min(limit, 20) legacy files per batch; never deletes or overwrites a source. */
    fun runBatch(limit: Int = DownloadOutputs.DEFAULT_BATCH): MigrationBatch {
        val effectiveLimit = minOf(limit, DownloadOutputs.DEFAULT_BATCH).coerceAtLeast(0)
        if (!permissionGranted()) {
            return MigrationBatch(abortedForPermission = true)
        }
        try {
            if (!newDir.exists() && !newDir.mkdirs()) {
                return MigrationBatch(abortedForPermission = true)
            }
        } catch (_: Exception) {
            return MigrationBatch(abortedForPermission = true)
        }
        if (!isRealDir(newDir)) return MigrationBatch(abortedForPermission = true)
        val entries = ledger.load().toMutableMap()
        cleanupStalePartFiles()
        var copied = 0
        var skippedSame = 0
        var failed = 0
        var abortedStorage = false
        var abortedPermission = false
        var ledgerSaveFailed = 0
        var attempted = 0

        for (legacy in DownloadOutputs.LEGACY_SUBDIRS) {
            if (attempted >= effectiveLimit) break
            val legacyDir = File(downloads, legacy)
            if (!isRealDir(legacyDir)) continue
            val discovered = ArrayList<File>()
            walkFiles(legacyDir, DownloadOutputs.MAX_DEPTH) { file, _ -> discovered.add(file) }
            for (source in discovered) {
                if (attempted >= effectiveLimit) break
                if (!permissionGranted()) {
                    abortedPermission = true
                    break
                }
                val rel = source.relativeTo(legacyDir).path.replace(File.separatorChar, '/')
                val key = "$downloadsRoot/$legacy/$rel"
                if (existingVerifiedEntryMatches(key, source, entries)) {
                    continue // already verified by content digest; does not eat the copy budget
                }
                attempted++
                val outcome = migrateOne(legacy, source, entries)
                when (outcome.first) {
                    MigrateOutcome.COPIED -> copied++
                    MigrateOutcome.SAME -> skippedSame++
                    MigrateOutcome.FAILED -> failed++
                    MigrateOutcome.NO_SPACE -> {
                        failed++
                        abortedStorage = true
                    }
                    MigrateOutcome.NO_PERMISSION -> {
                        failed++
                        abortedPermission = true
                    }
                }
                if (!outcome.second) ledgerSaveFailed++
                if (abortedStorage || abortedPermission) break
            }
            if (abortedStorage || abortedPermission) break
        }
        return MigrationBatch(copied, skippedSame, failed, abortedStorage, abortedPermission, ledgerSaveFailed)
    }

    /** Fast-path skip in runBatch: still verifies SHA-256 of source, target and ledger entry. */
    private fun existingVerifiedEntryMatches(
        key: String,
        source: File,
        entries: Map<String, MigrationEntry>,
    ): Boolean {
        if (!ledger.lastLoadWasValid) return false
        val entry = entries[key] ?: return false
        if (entry.migrationStatus !in setOf("copied", "skippedSame")) return false
        return try {
            if (!isRealFile(source) || source.length() != entry.sourceSize) return false
            val target = resolveVerifiedTarget(entry.targetPath) ?: return false
            if (target.length() != entry.targetSize || target.length() != entry.sourceSize) return false
            val sourceSha = sha256Of(source)
            sourceSha == entry.sha256 && sha256Of(target) == entry.sha256
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Resolve ledger targetPath safely inside newDir: rejects traversal, canonical
     * escape, and ANY symlink component on the path (including intermediate
     * directories that would still canonicalize inside newDir).
     */
    private fun resolveVerifiedTarget(targetPath: String): File? {
        val prefix = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/"
        if (!targetPath.startsWith(prefix)) return null
        return resolveSafeNewSubpath(targetPath.removePrefix(prefix), expectRegularFile = true)
    }

    private enum class MigrateOutcome { COPIED, SAME, FAILED, NO_SPACE, NO_PERMISSION }

    private fun migrateOne(
        legacy: String,
        source: File,
        entries: MutableMap<String, MigrationEntry>,
    ): Pair<MigrateOutcome, Boolean> {
        val legacyDirFile = File(downloads, legacy)
        val rel = try {
            val legacyCanonical = legacyDirFile.canonicalPath
            val srcCanonical = source.canonicalPath
            if (!srcCanonical.startsWith(legacyCanonical + File.separator)) return Pair(MigrateOutcome.FAILED, true)
            if (Files.isSymbolicLink(source.toPath()) || !isRealFile(source)) return Pair(MigrateOutcome.FAILED, true)
            source.relativeTo(legacyDirFile).path.replace(File.separatorChar, '/')
        } catch (_: Exception) {
            return Pair(MigrateOutcome.FAILED, true)
        }
        if (!isSafeRelativeSegmentPath(rel)) return Pair(MigrateOutcome.FAILED, true)

        val sourceKey = "$downloadsRoot/$legacy/$rel"
        val sourceSize: Long
        val sourceHash: String
        val sourceMtime: Long
        try {
            if (!source.canRead()) {
                val e = buildEntry(sourceKey, rel, source.length(), source.lastModified(), "failed", null, "", "unreadable_source")
                val ok = ledger.save(entries.apply { put(sourceKey, e) })
                return Pair(MigrateOutcome.FAILED, ok)
            }
            sourceSize = source.length()
            sourceHash = sha256Of(source)
            sourceMtime = source.lastModified()
        } catch (se: SecurityException) {
            val entry = buildEntry(sourceKey, rel, sourceSizeOfSafe(source), sourceMtimeOfSafe(source), "failed", null, "", "permission:${se.message}")
            val ok = ledger.save(entries.apply { put(sourceKey, entry) })
            return Pair(MigrateOutcome.NO_PERMISSION, ok)
        } catch (io: IOException) {
            val entry = buildEntry(sourceKey, rel, sourceSizeOfSafe(source), sourceMtimeOfSafe(source), "failed", null, "", "io:${io.message}")
            val ok = ledger.save(entries.apply { put(sourceKey, entry) })
            return Pair(MigrateOutcome.FAILED, ok)
        }

        fun recordAndSave(status: String, target: File?, error: String?): Boolean {
            val entry = buildEntry(sourceKey, rel, sourceSize, sourceMtime, status, target, sourceHash, error)
            entries[sourceKey] = entry
            val saved = ledger.save(entries)
            if (saved) hooks.onStage("after_ledger_save", mapOf("status" to status, "sourceKey" to sourceKey))
            return saved
        }

        val targetDir: File = try {
            val relParent = File(rel).parent?.replace(File.separatorChar, '/')?.takeIf { it.isNotEmpty() }
            if (relParent == null) {
                newDir
            } else {
                // Component-by-component check: reject any symlink parent even if
                // canonicalPath stays inside newDir; allow the final leaf dir to be created.
                resolveSafeNewSubpath(relParent, expectRegularFile = false, allowMissingDirectories = true)
                    ?: run {
                        recordAndSave("failed", null, "unsafe_target_parent")
                        return Pair(MigrateOutcome.FAILED, true)
                    }
            }
        } catch (_: Exception) {
            recordAndSave("failed", null, "target_dir_check_failed")
            return Pair(MigrateOutcome.FAILED, true)
        }

        return try {
            if (targetDir.exists()) {
                if (!isRealDir(targetDir)) {
                    val saved = recordAndSave("failed", null, "target_parent_occupied")
                    return Pair(MigrateOutcome.NO_PERMISSION, saved)
                }
            } else if (!targetDir.mkdirs() && !isRealDir(targetDir)) {
                val saved = recordAndSave("failed", null, "mkdir_failed")
                return Pair(MigrateOutcome.NO_PERMISSION, saved)
            }

            // Same-name check plus same-stem numbered copies (for idempotent crash resume).
            val identical = findIdenticalTarget(targetDir, source.name, sourceSize, sourceHash)
            if (identical != null) {
                val ok = recordAndSave("skippedSame", identical, null)
                return Pair(MigrateOutcome.SAME, ok)
            }

            val usable = hooks.usableSpaceBytes?.invoke(targetDir)
            if (usable != null && usable < sourceSize) {
                val ok = recordAndSave("failed", null, "no_space_precheck")
                return Pair(MigrateOutcome.NO_SPACE, ok)
            }

            val randomId = UUID.randomUUID().toString()
            val partName = "${DownloadOutputs.PART_PREFIX}${randomId}${DownloadOutputs.PART_SUFFIX}"
            val relFile = File(rel)
            val parentRel = relFile.parent?.replace(File.separatorChar, '/')?.takeIf { it.isNotEmpty() }
            val desiredName = relFile.name
            val desiredTargetRel = if (parentRel != null) "$parentRel/$desiredName" else desiredName
            val journalTargetFullRel = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/$desiredTargetRel"
            val part = File(targetDir, partName)

            // 3.3.1: Persist private ownership BEFORE creating the public temp file.
            val priorParts = partJournal.load()
            if (priorParts == null) {
                val ok = recordAndSave("failed", null, "part_journal_unavailable")
                return Pair(MigrateOutcome.FAILED, ok)
            }
            val reserved = PendingPartRecord(
                partName = partName,
                randomId = randomId,
                targetRelPath = journalTargetFullRel,
                createdAt = nowMillis(),
                state = "reserved",
            )
            if (!partJournal.save(priorParts.filter { it.partName != partName } + reserved)) {
                val ok = recordAndSave("failed", null, "part_journal_write_failed")
                return Pair(MigrateOutcome.FAILED, ok)
            }

            hooks.onStage("after_part_reserved_before_create", mapOf("part" to part, "source" to source))

            var written = 0L
            val buffer = ByteArray(64 * 1024)
            FileChannel.open(part.toPath(), CREATE_NEW, WRITE).use { channel ->
                partJournal.save(priorParts.filter { it.partName != partName } + reserved.copy(state = "writing"))
                FileInputStream(source).use { input ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        val bb = ByteBuffer.wrap(buffer, 0, read)
                        while (bb.hasRemaining()) {
                            channel.write(bb)
                        }
                        written += read
                        hooks.onStage("during_copy", mapOf("part" to part, "written" to written, "sourceSize" to sourceSize))
                    }
                }
                // Explicit file-level fsync BEFORE final hash check and publish.
                hooks.forceChannel(channel)
                hooks.onStage("after_fsync", mapOf("part" to part, "written" to written))
            }
            if (written != sourceSize) throw IOException("written_size_mismatch:$written!=$sourceSize")
            if (sha256Of(part) != sourceHash) throw IOException("part_sha256_mismatch")
            partJournal.save(priorParts.filter { it.partName != partName } + reserved.copy(state = "ready"))

            hooks.onStage("after_ready_before_publish", mapOf("part" to part))

            // 3.1.4: Same-directory atomic non-overwrite publish. NEVER fall back to overwrite.
            val baseName = LegacyDownloads.boundedName(source.name, "")
            var chosen: File? = null
            var n = 1
            while (n <= 1000) {
                val suffix = if (n == 1) "" else " ($n)"
                val candidate = File(targetDir, LegacyDownloads.boundedName(baseName, suffix))
                try {
                    hooks.publishAtomicNoReplace(part, candidate)
                    chosen = candidate
                    break
                } catch (_: FileAlreadyExistsException) {
                    n++
                } catch (e: AtomicMoveNotSupportedException) {
                    throw AtomicPublishUnavailableException("atomic_move_not_supported", e)
                } catch (e: UnsupportedOperationException) {
                    throw AtomicPublishUnavailableException("atomic_move_unsupported_op", e)
                }
            }
            val published = chosen ?: throw AtomicPublishUnavailableException("publish_retries_exhausted", null)

            // 3.1.5: Verify published regular file size and SHA-256 before Ledger update.
            if (!isRealFile(published) || published.length() != sourceSize || sha256Of(published) != sourceHash) {
                throw IOException("published_verification_failed")
            }

            hooks.onStage("after_publish_before_ledger", mapOf("published" to published))

            val saved = recordAndSave("copied", published, null)
            val afterParts = partJournal.load()
            if (afterParts != null) partJournal.save(afterParts.filter { it.partName != partName })
            Pair(MigrateOutcome.COPIED, saved)
        } catch (crash: SimulatedMigrationCrashException) {
            // Simulated process crash: stop immediately, do not write failure status or clean
            // up part evidence; source file on disk is never touched.
            throw crash
        } catch (se: SecurityException) {
            val saved = recordAndSave("failed", null, "permission:${se.message}")
            Pair(MigrateOutcome.NO_PERMISSION, saved)
        } catch (error: Exception) {
            val msg = error.message.orEmpty()
            val isPermission = error is SecurityException
            val noSpace = msg.contains("No space", ignoreCase = true) || msg.contains("ENOSPC", ignoreCase = true)
            val saved = recordAndSave("failed", null, when {
                error is AtomicPublishUnavailableException -> "atomic_publish_failed:$msg"
                noSpace -> "no_space:$msg"
                else -> "io:$msg"
            })
            Pair(if (noSpace) MigrateOutcome.NO_SPACE else if (isPermission) MigrateOutcome.NO_PERMISSION else MigrateOutcome.FAILED, saved)
        }
    }


    private fun sourceSizeOfSafe(file: File): Long = try {
        if (isRealFile(file)) file.length().coerceAtLeast(0L) else 0L
    } catch (_: Exception) {
        0L
    }

    private fun sourceMtimeOfSafe(file: File): Long = try {
        if (isRealFile(file)) file.lastModified().coerceAtLeast(0L) else 0L
    } catch (_: Exception) {
        0L
    }

    private fun buildEntry(
        sourceKey: String,
        rel: String,
        sourceSize: Long,
        sourceMtime: Long,
        status: String,
        target: File?,
        sha: String,
        error: String?,
    ): MigrationEntry {
        val targetRel = if (target != null) {
            try {
                target.relativeTo(newDir).path.replace(File.separatorChar, '/')
            } catch (_: Exception) {
                rel
            }
        } else rel
        return MigrationEntry(
            sourcePath = sourceKey,
            targetPath = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/$targetRel",
            sourceSize = sourceSize.coerceAtLeast(0L),
            sourceMtime = sourceMtime.coerceAtLeast(0L),
            targetSize = if (target != null && isRealFile(target)) target.length() else 0L,
            targetMtime = if (target != null && isRealFile(target)) target.lastModified() else 0L,
            sha256 = sha,
            migrationStatus = status,
            lastError = error,
            updatedAt = nowMillis(),
        )
    }

    /** Reuses `name` or a numbered `name (k).ext` only when its bytes match (idempotent resume). */
    private fun findIdenticalTarget(targetDir: File, preferredName: String, sourceSize: Long, sourceHash: String): File? {
        val sameName = File(targetDir, preferredName)
        if (isRealFile(sameName) && sameName.length() == sourceSize) {
            try {
                if (sha256Of(sameName) == sourceHash) return sameName
            } catch (_: Exception) {
            }
        }
        val dot = preferredName.lastIndexOf('.').takeIf { it > 0 } ?: preferredName.length
        val stem = preferredName.substring(0, dot)
        val ext = preferredName.substring(dot)
        val children = targetDir.listFiles() ?: return null
        var checked = 0
        for (child in children) {
            if (child.name.startsWith(".") || child.name == preferredName) continue
            if (!child.name.startsWith("$stem (") || !child.name.endsWith(ext)) continue
            if (++checked > 200) break
            try {
                if (isRealFile(child) && child.length() == sourceSize && sha256Of(child) == sourceHash) return child
            } catch (_: Exception) {
            }
        }
        return null
    }

    /** Output list from the new and both legacy folders, with verified ledger deduplication. */
    fun listOutputs(depth: Int): List<Map<String, Any>> {
        val entries = ledger.load()
        val ledgerValid = ledger.lastLoadWasValid
        val out = ArrayList<Map<String, Any>>()
        val limitedDepth = depth.coerceIn(1, DownloadOutputs.MAX_DEPTH)
        for (folder in DownloadOutputs.ALL_SUBDIRS) {
            val dir = File(downloads, folder)
            if (!isRealDir(dir)) continue
            walkFiles(dir, limitedDepth) { file, _ ->
                val rel = file.relativeTo(dir).path.replace(File.separatorChar, '/')
                val key = "$downloadsRoot/$folder/$rel"
                if (folder != DownloadOutputs.NEW_SUBDIR && isAlreadyMigrated(folder, key, file, entries, ledgerValid)) {
                    return@walkFiles
                }
                out += mapOf(
                    "path" to "${DownloadOutputs.GUEST_PATH}/$downloadsRoot/$folder/$rel",
                    "bytes" to file.length(),
                    "modified" to file.lastModified(),
                )
            }
        }
        return out.sortedByDescending { it["modified"] as Long }.take(DownloadOutputs.MAX_OUTPUTS)
    }

    /**
     * Hide a legacy entry ONLY when ledger is valid, source/target paths are in the
     * allowed roots, target is a real regular file, and SHA-256 of source and target
     * BOTH equal the ledger sha256. Any error -> show legacy file (never hide on doubt).
     */
    private fun isAlreadyMigrated(
        folder: String,
        key: String,
        source: File,
        entries: Map<String, MigrationEntry>,
        ledgerValid: Boolean,
    ): Boolean {
        if (!ledgerValid || folder !in DownloadOutputs.LEGACY_SUBDIRS) return false
        return try {
            val entry = entries[key] ?: return false
            if (entry.migrationStatus !in setOf("copied", "skippedSame")) return false
            val expectedPrefix = "$downloadsRoot/$folder/"
            if (!key.startsWith(expectedPrefix) || entry.sourcePath != key) return false
            if (!isRealFile(source) || source.length() != entry.sourceSize) return false
            val target = resolveVerifiedTarget(entry.targetPath) ?: return false
            if (!isRealFile(target)) return false
            if (target.length() != entry.targetSize || target.length() != source.length()) return false
            val sourceSha = sha256Of(source)
            if (sourceSha != entry.sha256) return false
            sha256Of(target) == entry.sha256
        } catch (_: Exception) {
            false
        }
    }

    /** Depth-first regular files only; never follows a symlinked file or directory. */
    private fun walkFiles(dir: File, depth: Int, visit: (File, Int) -> Unit) {
        val children = dir.listFiles() ?: return
        for (child in children.sortedBy { it.name }) {
            if (child.name.startsWith(".")) continue
            val path = child.toPath()
            if (Files.isSymbolicLink(path)) continue
            if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
                if (depth > 1 && isRealDir(child)) walkFiles(child, depth - 1, visit)
            } else if (Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) {
                visit(child, depth)
            }
        }
    }
}

internal class AtomicPublishUnavailableException(message: String, cause: Throwable?) : IOException(message, cause)
internal class SimulatedMigrationCrashException(stage: String) : RuntimeException("simulated crash at $stage")

/**
 * Non-blocking, single-flight, rate-limited migration scheduler (no background loop).
 * Pure JVM so tests can drive time and completion deterministically.
 */
internal class MigrationScheduler(
    private val minIntervalMs: Long = 30_000L,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val launch: (onFinished: () -> Unit) -> Unit,
) {
    private val running = AtomicBoolean(false)
    @Volatile
    private var lastStartedAt: Long = Long.MIN_VALUE

    fun isRunning(): Boolean = running.get()

    fun trigger(permissionGranted: Boolean): Boolean {
        if (!permissionGranted) return false
        if (running.get()) return false
        if (!running.compareAndSet(false, true)) return false
        val now = nowMillis()
        val last = lastStartedAt
        if (last != Long.MIN_VALUE && now - last < minIntervalMs) {
            running.set(false)
            return false
        }
        lastStartedAt = now
        return try {
            launch { running.set(false) }
            true
        } catch (_: Throwable) {
            running.set(false)
            false
        }
    }
}

/**
 * Pure-JVM save logic shared by MediaStore and legacy fallback. Kept free of
 * Android framework imports so local JVM tests can exercise the real logic with
 * a fake gateway (this is a seam test, not MediaStore on-device evidence).
 */
internal interface MediaStoreSaveGateway {
    fun insert(displayName: String, mime: String, relativePath: String): String?
    fun writeTo(handle: String, source: File): Long
    fun sha256Of(handle: String): String
    fun publishPendingToZero(handle: String): Boolean
    fun actualDisplayName(handle: String): String?
    fun delete(handle: String): Boolean
}

internal class DownloadSaveException(val code: String, message: String) : IOException(message)

internal object DownloadSaveLogic {
    const val NEW_SUBDIR = DownloadOutputs.NEW_SUBDIR

    fun saveToMediaStoreViaGateway(
        source: File,
        requestedName: String,
        mime: String,
        gateway: MediaStoreSaveGateway,
        downloadsSubdir: String = "Download/$NEW_SUBDIR",
        hooks: MigrationHooks = MigrationHooks(),
    ): String {
        if (!source.isFile || Files.isSymbolicLink(source.toPath())) {
            throw DownloadSaveException("missing", "source is not a regular file")
        }
        val handle = gateway.insert(requestedName, mime, downloadsSubdir)
            ?: throw DownloadSaveException("failed", "MediaStore refused insert")
        try {
            val sourceSha = sha256Of(source)
            val written = gateway.writeTo(handle, source)
            hooks.onStage("media_store_written_before_publish", mapOf("written" to written))
            if (written != source.length()) throw DownloadSaveException("failed", "MediaStore size mismatch: $written")
            if (gateway.sha256Of(handle) != sourceSha) throw DownloadSaveException("failed", "MediaStore SHA-256 mismatch")
            if (!gateway.publishPendingToZero(handle)) throw DownloadSaveException("failed", "cannot publish MediaStore file")
            val shown = gateway.actualDisplayName(handle)
            if (shown.isNullOrBlank() || shown.contains('/') || shown.contains('\\') || shown == "." || shown == "..") {
                throw DownloadSaveException("failed", "MediaStore did not return a valid DISPLAY_NAME")
            }
            return "$downloadsSubdir/$shown"
        } catch (e: Exception) {
            // Only this insert's handle is ever deleted; failure to delete never masks the cause.
            try {
                gateway.delete(handle)
            } catch (_: Exception) {
            }
            throw e
        }
    }

    fun saveToLegacyDirectory(
        source: File,
        downloadsPublicDir: File,
        subdir: String = NEW_SUBDIR,
        name: String,
        onScanned: (File) -> Unit = {},
        copyExclusive: (java.io.InputStream, File, String) -> File = { input, dir, n ->
            LegacyDownloads.copy(input, dir, n)
        },
    ): File {
        if (!source.isFile) throw DownloadSaveException("missing", "no such file")
        if (downloadsPublicDir.exists() && (!isRealDir(downloadsPublicDir) || !downloadsPublicDir.isDirectory)) {
            throw DownloadSaveException("failed", "public downloads dir is not a real directory")
        }
        if (!downloadsPublicDir.isDirectory && !downloadsPublicDir.mkdirs()) {
            throw DownloadSaveException("permission", "cannot create public downloads dir")
        }
        val dir = File(downloadsPublicDir, subdir)
        if (dir.exists() && (!isRealDir(dir) || !dir.isDirectory)) {
            throw DownloadSaveException("failed", "target dir is not a real directory")
        }
        if (!dir.isDirectory && !dir.mkdirs()) throw DownloadSaveException("permission", "cannot create subdir")
        val publicCanonical = downloadsPublicDir.canonicalPath
        val dirCanonical = dir.canonicalPath
        if (dirCanonical != publicCanonical + File.separator + subdir || !dirCanonical.startsWith(publicCanonical + File.separator)) {
            throw DownloadSaveException("failed", "target dir outside public downloads")
        }
        val target: File = try {
            source.inputStream().use { copyExclusive(it, dir, name) }
        } catch (e: Exception) {
            throw DownloadSaveException("failed", "exclusive copy failed: ${e.message}")
        }
        try {
            val sourceSha = sha256Of(source)
            if (!isRealFile(target) || target.length() != source.length() || sha256Of(target) != sourceSha) {
                throw DownloadSaveException("failed", "saved file verification failed")
            }
            onScanned(target)
            return target
        } catch (e: Exception) {
            // Only the file we just created in this call may be removed on verification failure.
            try {
                Files.deleteIfExists(target.toPath())
            } catch (_: Exception) {
            }
            throw e
        }
    }
}
