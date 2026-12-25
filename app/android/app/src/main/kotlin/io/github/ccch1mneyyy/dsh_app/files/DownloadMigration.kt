package io.github.ccch1mneyyy.dsh_app.files

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.WRITE
import java.security.MessageDigest
import java.util.UUID

/**
 * Public output layout and safe, resumable migration of the older Download
 * folders to `Download/知川助手`.
 *
 * New writes go only to [NEW_SUBDIR]; the two legacy folders stay readable and
 * are never deleted or overwritten. Migration copies file by file with a
 * hidden temporary target, fsyncs and verifies size and SHA-256 before publishing
 * into `Download/知川助手` via a single atomic renameat2(RENAME_NOREPLACE) call
 * (fail-closed, never overwriting or falling back to a plain move), and records a
 * private ledger so output lists do not show a file twice. A killed process leaves
 * the source intact and the next batch resumes from the ledger.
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
    // Maximum atomic no-replace attempts per file before giving up (EEXIST retries only).
    const val MAX_PUBLISH_ATTEMPTS = 1000
    // Linux asm-generic errno values (identical on arm64 and x86_64).
    const val ERRNO_EEXIST = 17
    const val ERRNO_ENOSYS = 38
    const val ERRNO_EINVAL = 22
    const val ERRNO_EPERM = 1
    const val ERRNO_EACCES = 13
    const val ERRNO_EXDEV = 18
    const val ERRNO_EOPNOTSUPP = 95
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
        fun fromJson(raw: Any?): MigrationEntry? {
            if (raw !is JSONObject) return null
            fun string(key: String) = raw.optString(key, "")
            fun number(key: String) = raw.optLong(key, 0L)
            val source = string("sourcePath")
            val target = string("targetPath")
            if (source.isEmpty() || target.isEmpty()) return null
            return MigrationEntry(
                sourcePath = source,
                targetPath = target,
                sourceSize = number("sourceSize"),
                sourceMtime = number("sourceMtime"),
                targetSize = number("targetSize"),
                targetMtime = number("targetMtime"),
                sha256 = string("sha256"),
                migrationStatus = string("migrationStatus").ifEmpty { "failed" },
                lastError = if (raw.has("lastError") && !raw.isNull("lastError")) raw.optString("lastError") else null,
                updatedAt = number("updatedAt"),
            )
        }
    }
}

/** Private journal; a corrupt file degrades to an empty ledger (never hides old data). */
internal class DownloadLedger(private val file: File) {
    fun load(): Map<String, MigrationEntry> {
        val result = LinkedHashMap<String, MigrationEntry>()
        val text = try {
            if (file.isFile) file.readText(Charsets.UTF_8) else return result
        } catch (_: Exception) {
            return result
        }
        try {
            val root = JSONObject(text)
            val entries = root.optJSONArray("entries") ?: JSONArray()
            for (i in 0 until entries.length()) {
                val entry = MigrationEntry.fromJson(entries.opt(i)) ?: continue
                result[entry.sourcePath] = entry
            }
        } catch (_: Exception) {
            return emptyMap()
        }
        return result
    }

    fun save(entries: Map<String, MigrationEntry>) {
        try {
            file.parentFile?.mkdirs()
            val array = JSONArray()
            for (entry in entries.values) array.put(entry.toJson())
            val text = JSONObject().put("version", 1).put("entries", array).toString()
            val temp = File(file.parentFile, ".${file.name}.${UUID.randomUUID()}.tmp")
            try {
                Files.write(temp.toPath(), text.toByteArray(Charsets.UTF_8), CREATE_NEW, WRITE)
                try {
                    Files.move(temp.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
                } catch (_: IOException) {
                    if (file.exists() && !file.delete()) throw IOException("cannot replace ledger")
                    if (!temp.renameTo(file)) throw IOException("cannot publish ledger")
                }
            } finally {
                temp.delete()
            }
        } catch (_: Exception) {
            // A ledger write failure must never stop a verified copy or delete a source.
        }
    }
}

internal data class MigrationBatch(
    val copied: Int = 0,
    val skippedSame: Int = 0,
    val failed: Int = 0,
    val abortedForStorage: Boolean = false,
    val abortedForPermission: Boolean = false,
)

internal class DownloadMigration(
    private val root: File,
    private val ledgerFile: File,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val downloadsRoot: String = "Download",
    private val publisher: AtomicNoReplacePublisher = NativeRenameNoReplacePublisher(),
) {
    private val downloads = File(root, downloadsRoot)
    private val newDir = File(downloads, DownloadOutputs.NEW_SUBDIR)
    private val ledger = DownloadLedger(ledgerFile)
    private val partJournal = PendingPartJournal.forLedger(root, ledgerFile, downloadsRoot)

    /**
     * Removes ONLY expired .part files proven owned by a valid private ownership
     * record. Never scans by prefix: missing, corrupt or path-invalid journal
     * state fails closed and deletes nothing.
     */
    fun cleanupStalePartFiles(ttlMs: Long = DownloadOutputs.PART_TTL_MS) {
        val snapshot = partJournal.load()
        if (!snapshot.valid || snapshot.records.isEmpty()) return
        val cutoff = nowMillis() - ttlMs
        for (record in snapshot.records.values.sortedBy { it.createdAt }) {
            val part = validatedOwnedPartFile(record.relativePath) ?: return
            val exists = Files.exists(part.toPath(), LinkOption.NOFOLLOW_LINKS)
            if (exists) {
                if (!isRealFile(part)) return
                if (record.createdAt >= cutoff || part.lastModified() >= cutoff) continue
                if (!part.delete() && Files.exists(part.toPath(), LinkOption.NOFOLLOW_LINKS)) continue
            }
            try {
                partJournal.remove(record.id)
            } catch (_: IOException) {
                return
            }
        }
    }

    /** Copies up to [limit] legacy files with verification; never deletes a source. */
    fun runBatch(limit: Int = DownloadOutputs.DEFAULT_BATCH): MigrationBatch {
        if (!isRealDir(newDir)) newDir.mkdirs()
        val entries = ledger.load().toMutableMap()
        cleanupStalePartFiles()
        var copied = 0
        var skippedSame = 0
        var failed = 0
        var abortedStorage = false
        var abortedPermission = false
        var processed = 0
        for (legacy in DownloadOutputs.LEGACY_SUBDIRS) {
            val legacyDir = File(downloads, legacy)
            if (!isRealDir(legacyDir)) continue
            val discovered = ArrayList<File>()
            walkFiles(legacyDir, DownloadOutputs.MAX_DEPTH) { file, _ -> discovered.add(file) }
            for (source in discovered) {
                if (processed >= limit) return MigrationBatch(copied, skippedSame, failed, abortedStorage, abortedPermission)
                val key = "$downloadsRoot/$legacy/${source.relativeTo(legacyDir).path}"
                val existing = entries[key]
                if (existing != null && existing.migrationStatus in setOf("copied", "skippedSame") &&
                    existing.sourceSize == source.length() && existing.sourceMtime == source.lastModified()
                ) {
                    val target = File(root, existing.targetPath)
                    if (isRealFile(target) && target.length() == existing.targetSize &&
                        target.lastModified() == existing.targetMtime
                    ) {
                        processed++
                        continue
                    }
                }
                processed++
                when (migrateOne(legacy, legacyDir, source, entries)) {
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
                ledger.save(entries)
                if (abortedStorage || abortedPermission) {
                    return MigrationBatch(copied, skippedSame, failed, abortedStorage, abortedPermission)
                }
            }
        }
        return MigrationBatch(copied, skippedSame, failed, abortedStorage, abortedPermission)
    }

    private enum class MigrateOutcome { COPIED, SAME, FAILED, NO_SPACE, NO_PERMISSION }

    private fun migrateOne(
        legacy: String,
        legacyDir: File,
        source: File,
        entries: MutableMap<String, MigrationEntry>,
    ): MigrateOutcome {
        val key = "$downloadsRoot/$legacy/${source.relativeTo(legacyDir).path}"
        val rel = source.relativeTo(legacyDir).path
        val targetDir = File(newDir, File(rel).parentPathOrEmpty())
        val sourceSize = source.length()
        val sourceMtime = source.lastModified()
        val sourceRelative = "$downloadsRoot/$legacy/$rel"

        fun record(status: String, target: File?, sha: String, error: String?) {
            val parentRel = File(rel).parentPathOrEmpty()
            val targetRel = if (target == null) rel else {
                val name = target.name
                if (parentRel.isEmpty()) name else "$parentRel/$name"
            }
            val entry = MigrationEntry(
                sourcePath = sourceRelative,
                targetPath = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/$targetRel",
                sourceSize = sourceSize,
                sourceMtime = sourceMtime,
                targetSize = if (target?.let(::isRealFile) == true) target.length() else 0,
                targetMtime = if (target?.let(::isRealFile) == true) target.lastModified() else 0,
                sha256 = sha,
                migrationStatus = status,
                lastError = error,
                updatedAt = nowMillis(),
            )
            entries[key] = entry
        }

        try {
            if (isRealDir(newDir) && !newDir.canonicalPath.startsWith(downloads.canonicalPath + File.separator)) {
                record("failed", null, "", "outside_downloads")
                return MigrateOutcome.FAILED
            }
            if (!targetDir.mkdirs() && !isRealDir(targetDir)) {
                record("failed", null, "", "mkdir_failed")
                return MigrateOutcome.NO_PERMISSION
            }
            if (!isRealDir(targetDir) || !targetDir.canonicalPath.startsWith(newDir.canonicalPath + File.separator) &&
                targetDir.canonicalPath != newDir.canonicalPath
            ) {
                record("failed", null, "", "outside_output_root")
                return MigrateOutcome.FAILED
            }
            val sameName = File(targetDir, source.name)
            if (isRealFile(sameName)) {
                val sourceHash = sha256(source)
                if (sourceSize == sameName.length() && sourceHash == sha256(sameName)) {
                    // Same content already present: no copy, no overwrite, no duplicate display.
                    record("skippedSame", sameName, sourceHash, null)
                    return MigrateOutcome.SAME
                }
            }
            val baseCandidate = LegacyDownloads.boundedName(source.name, "")
            if (!isStrictPublishBasename(baseCandidate)) {
                record("failed", null, "", "invalid_target_basename")
                return MigrateOutcome.FAILED
            }
            val sourceHash = sha256(source)
            val snapshot = partJournal.load()
            if (!snapshot.valid) {
                record("failed", null, "", "ownership_journal_invalid")
                return MigrateOutcome.FAILED
            }

            // On restart, recover a verified owned .part for this directory from the journal
            // before allocating a new one. Recovery reuses the exact .part inode.
            var partId: String? = null
            var part: File? = null
            for (owned in snapshot.records.values.sortedBy { it.id }) {
                if (owned.status != PendingPartJournal.STATUS_READY &&
                    owned.status != PendingPartJournal.STATUS_PUBLISH_FAILED
                ) continue
                val candidatePart = validatedOwnedPartFile(owned.relativePath) ?: run {
                    record("failed", null, "", "ownership_path_invalid")
                    return MigrateOutcome.FAILED
                }
                val parentCanonical = candidatePart.parentFile?.canonicalPath
                if (parentCanonical != targetDir.canonicalPath) continue
                if (isRealFile(candidatePart) && candidatePart.length() == sourceSize &&
                    sha256(candidatePart) == sourceHash
                ) {
                    partId = owned.id
                    part = candidatePart
                    break
                }
            }

            if (part == null || partId == null) {
                val newId = UUID.randomUUID().toString()
                val newPart = File(targetDir, "${DownloadOutputs.PART_PREFIX}${newId}${DownloadOutputs.PART_SUFFIX}")
                val relativePart = newPart.relativeTo(root).path.replace(File.separatorChar, '/')
                // Persist the ownership reservation durably BEFORE creating any public .part.
                partJournal.put(OwnedPartRecord(newId, relativePart, nowMillis(), PendingPartJournal.STATUS_RESERVED))
                partId = newId
                part = newPart
                var written = 0L
                FileChannel.open(part.toPath(), CREATE_NEW, WRITE).use { channel ->
                    FileInputStream(source).use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            val bb = ByteBuffer.wrap(buffer, 0, read)
                            while (bb.hasRemaining()) channel.write(bb)
                            written += read
                        }
                    }
                    channel.force(true)
                }
                if (written != sourceSize || sha256(part) != sourceHash) {
                    throw IOException("checksum_mismatch")
                }
                partJournal.updateStatus(partId, PendingPartJournal.STATUS_READY)
            } else {
                partJournal.updateStatus(partId, PendingPartJournal.STATUS_READY)
            }

            // Public target publishing only via atomic no-replace. Candidate names are pure
            // functions (no filesystem pre-check). Only stage=renameat2_noreplace EEXIST with
            // renamed=false retries, always reusing the SAME .part. All failures retain .part
            // and its ownership record; no unconditional part deletion exists.
            var lastResult: AtomicPublishResult? = null
            for (attempt in 1..DownloadOutputs.MAX_PUBLISH_ATTEMPTS) {
                val candidate = candidateNameFor(source.name, attempt)
                val result = publisher.publish(part, targetDir, candidate, sourceSize, sourceHash)
                lastResult = result
                if (result.ok) {
                    val published = File(targetDir, candidate)
                    if (!isRealFile(published) || published.length() != sourceSize ||
                        sha256(published) != sourceHash ||
                        Files.exists(part.toPath(), LinkOption.NOFOLLOW_LINKS)
                    ) {
                        record("failed", null, "", "published_verify_failed")
                        return MigrateOutcome.FAILED
                    }
                    // .part is confirmed gone at its original path -> clear ownership record.
                    partJournal.remove(partId)
                    record("copied", published, sourceHash, null)
                    return MigrateOutcome.COPIED
                }
                val retryableCollision = result.errno == DownloadOutputs.ERRNO_EEXIST &&
                    result.stage == "renameat2_noreplace" && !result.renamed
                if (retryableCollision) {
                    if (!isRealFile(part)) {
                        record("failed", null, "", "part_missing_after_eexist")
                        return MigrateOutcome.FAILED
                    }
                    continue
                }
                val retainedStatus = if (result.renamed) {
                    PendingPartJournal.STATUS_PUBLISH_UNCERTAIN
                } else {
                    PendingPartJournal.STATUS_PUBLISH_FAILED
                }
                try {
                    partJournal.updateStatus(partId, retainedStatus)
                } catch (_: IOException) {
                    // Reservation/ready record remains in journal either way.
                }
                val suffix = if (result.renamed) "_target_retained" else "_part_retained"
                record("failed", null, "", "${atomicErrorKind(result)}:errno=${result.errno}(${result.errnoName})" +
                    "@${result.stage}$suffix${detailSuffix(result.detail)}")
                return MigrateOutcome.FAILED
            }
            try {
                partJournal.updateStatus(partId, PendingPartJournal.STATUS_PUBLISH_FAILED)
            } catch (_: IOException) {
                // Existing ownership record is still retained on disk.
            }
            val exhausted = lastResult
            record(
                "failed",
                null,
                "",
                "too_many_atomic_collisions:${DownloadOutputs.MAX_PUBLISH_ATTEMPTS}:part_retained" +
                    (exhausted?.let { ":last_errno=${it.errno}(${it.errnoName})" } ?: ""),
            )
            return MigrateOutcome.FAILED
        } catch (error: SecurityException) {
            record("failed", null, "", "permission:${error.message}")
            return MigrateOutcome.NO_PERMISSION
        } catch (error: IOException) {
            val message = error.message.orEmpty()
            val noSpace = message.contains("No space", ignoreCase = true) || message.contains("ENOSPC", ignoreCase = true)
            record("failed", null, "", if (noSpace) "no_space" else "io:${message}")
            return if (noSpace) MigrateOutcome.NO_SPACE else MigrateOutcome.FAILED
        }
    }

    /** Output list from the new and both legacy folders, with ledger deduplication. */
    fun listOutputs(depth: Int): List<Map<String, Any>> {
        val entries = ledger.load()
        val out = ArrayList<Map<String, Any>>()
        val limitedDepth = depth.coerceIn(1, DownloadOutputs.MAX_DEPTH)
        for (folder in DownloadOutputs.ALL_SUBDIRS) {
            val dir = File(downloads, folder)
            if (!isRealDir(dir)) continue
            walkFiles(dir, limitedDepth) { file, _ ->
                val rel = file.relativeTo(dir).path
                val key = "$downloadsRoot/$folder/$rel"
                if (folder != DownloadOutputs.NEW_SUBDIR && isAlreadyMigrated(key, file, entries)) return@walkFiles
                out += mapOf(
                    "path" to "${DownloadOutputs.GUEST_PATH}/$downloadsRoot/$folder/$rel",
                    "bytes" to file.length(),
                    "modified" to file.lastModified(),
                )
            }
        }
        return out.sortedByDescending { it["modified"] as Long }.take(DownloadOutputs.MAX_OUTPUTS)
    }

    private fun isAlreadyMigrated(key: String, source: File, entries: Map<String, MigrationEntry>): Boolean {
        val entry = entries[key] ?: return false
        if (entry.migrationStatus !in setOf("copied", "skippedSame")) return false
        if (entry.sourceSize != source.length() || entry.sourceMtime != source.lastModified()) return false
        val target = File(root, entry.targetPath)
        return isRealFile(target) && target.length() == entry.targetSize && target.lastModified() == entry.targetMtime
    }

    /** Pure candidate name generator (no filesystem exists() check). */
    private fun candidateNameFor(name: String, attempt: Int): String {
        val suffix = if (attempt == 1) "" else " ($attempt)"
        return LegacyDownloads.boundedName(name, suffix)
    }

    private fun atomicErrorKind(result: AtomicPublishResult): String = when (result.errno) {
        DownloadOutputs.ERRNO_ENOSYS, DownloadOutputs.ERRNO_EINVAL, DownloadOutputs.ERRNO_EOPNOTSUPP ->
            "atomic_no_replace_unsupported"
        DownloadOutputs.ERRNO_EPERM, DownloadOutputs.ERRNO_EACCES ->
            "atomic_no_replace_permission_or_platform_denied"
        DownloadOutputs.ERRNO_EXDEV ->
            "atomic_no_replace_cross_mount"
        NativeRenameNoReplacePublisher.BRIDGE_ERRNO ->
            "atomic_no_replace_bridge_unavailable"
        else -> "atomic_no_replace_failed"
    }

    private fun detailSuffix(detail: String): String =
        if (detail.isEmpty()) "" else ":detail=${detail.replace('\n', ' ').take(160)}"

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun File.parentPathOrEmpty(): String = parentFile?.path?.takeIf { it.isNotEmpty() } ?: ""

    private fun isRealDir(file: File): Boolean =
        Files.isDirectory(file.toPath(), LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(file.toPath())

    /**
     * Resolves a journal relativePath to a concrete File ONLY after strict lexical
     * containment under Download/<NEW_SUBDIR>/ and non-symlink directory checks.
     * Returns null on any validation failure (caller must fail closed).
     */
    private fun validatedOwnedPartFile(relativePath: String): File? {
        if (relativePath.isEmpty() || relativePath.startsWith("/") || relativePath.contains('\\') ||
            relativePath.contains('\u0000') || relativePath.contains("//")
        ) return null
        val segments = relativePath.split('/')
        if (segments.size < 3 || segments[0] != downloadsRoot || segments[1] != DownloadOutputs.NEW_SUBDIR) return null
        if (segments.any { it.isEmpty() || it == "." || it == ".." }) return null
        val name = segments.last()
        if (!name.startsWith(DownloadOutputs.PART_PREFIX) || !name.endsWith(DownloadOutputs.PART_SUFFIX)) return null
        if (!isStrictPublishBasename(name)) return null
        val newDirCanonical = try {
            newDir.canonicalPath
        } catch (_: IOException) {
            return null
        }
        val candidate = File(root, relativePath)
        val canonical = try {
            candidate.canonicalPath
        } catch (_: IOException) {
            return null
        }
        if (!canonical.startsWith(newDirCanonical + File.separator)) return null
        var cur = root
        for (seg in segments.dropLast(1)) {
            cur = File(cur, seg)
            if (Files.isSymbolicLink(cur.toPath())) return null
            if (Files.exists(cur.toPath(), LinkOption.NOFOLLOW_LINKS) && !isRealDir(cur)) return null
        }
        return candidate
    }

    private fun isRealFile(file: File): Boolean =
        Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(file.toPath())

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

internal data class OwnedPartRecord(
    val id: String,
    val relativePath: String,
    val createdAt: Long,
    val status: String,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("relativePath", relativePath)
        put("createdAt", createdAt)
        put("status", status)
    }

    companion object {
        fun fromJson(raw: Any?): OwnedPartRecord? {
            if (raw !is JSONObject) return null
            val id = raw.optString("id", "")
            val path = raw.optString("relativePath", "")
            val created = raw.optLong("createdAt", 0L)
            val status = raw.optString("status", "")
            if (!id.matches(Regex("^[A-Za-z0-9-]{16,64}$"))) return null
            if (path.isEmpty() || created <= 0L) return null
            if (status !in PendingPartJournal.ALL_STATUSES) return null
            return OwnedPartRecord(id, path, created, status)
        }
    }
}

/**
 * Minimal private ownership journal for public .part files. Persisted atomically
 * next to the private migration ledger (never in public Download), with file
 * fsync before atomic rename and best-effort directory fsync.
 *
 * Ownership rules:
 * - Missing journal file = valid empty journal (fresh install / nothing reserved).
 * - Corrupt JSON, non-regular/symlink journal, invalid fields, or duplicate
 *   ids/paths => valid=false; callers must fail closed and never delete by prefix.
 */
internal class PendingPartJournal private constructor(
    private val journalFile: File,
    private val downloadsRoot: String,
) {
    class Snapshot(val records: Map<String, OwnedPartRecord>, val valid: Boolean, val error: String? = null)

    fun journalFileForInspection(): File = journalFile

    private fun lock(): Any {
        val key = try {
            journalFile.canonicalPath
        } catch (_: IOException) {
            journalFile.absolutePath
        }
        return locks.getOrPut(key) { Any() }
    }

    fun load(): Snapshot = synchronized(lock()) {
        if (!Files.exists(journalFile.toPath(), LinkOption.NOFOLLOW_LINKS)) return Snapshot(emptyMap(), true)
        if (Files.isSymbolicLink(journalFile.toPath()) ||
            !Files.isRegularFile(journalFile.toPath(), LinkOption.NOFOLLOW_LINKS)
        ) {
            return Snapshot(emptyMap(), false, "journal_not_regular_file")
        }
        try {
            val rootJson = JSONObject(journalFile.readText(Charsets.UTF_8))
            if (rootJson.optInt("version", -1) != 1) {
                return Snapshot(emptyMap(), false, "journal_version_unsupported")
            }
            val arr = rootJson.optJSONArray("entries")
                ?: return Snapshot(emptyMap(), false, "journal_entries_missing")
            val map = LinkedHashMap<String, OwnedPartRecord>()
            val paths = HashSet<String>()
            val prefix = "$downloadsRoot/${DownloadOutputs.NEW_SUBDIR}/"
            for (i in 0 until arr.length()) {
                val record = OwnedPartRecord.fromJson(arr.opt(i))
                    ?: return Snapshot(emptyMap(), false, "journal_record_malformed")
                if (map.containsKey(record.id) || !paths.add(record.relativePath)) {
                    return Snapshot(emptyMap(), false, "journal_duplicate_identity")
                }
                if (!record.relativePath.startsWith(prefix) || record.relativePath.contains('\\') ||
                    record.relativePath.contains('\u0000')
                ) {
                    return Snapshot(emptyMap(), false, "journal_record_path_prefix_invalid")
                }
                val segs = record.relativePath.removePrefix(prefix).split('/')
                if (segs.isEmpty() || segs.any { it.isEmpty() || it == "." || it == ".." || it.contains('\\') }) {
                    return Snapshot(emptyMap(), false, "journal_record_path_segments_invalid")
                }
                map[record.id] = record
            }
            Snapshot(map, true)
        } catch (e: Exception) {
            Snapshot(emptyMap(), false, "journal_parse_failed:${e.javaClass.simpleName}")
        }
    }

    @Throws(IOException::class)
    fun put(record: OwnedPartRecord) = synchronized(lock()) {
        val current = load()
        if (!current.valid) throw IOException("ownership journal invalid: ${current.error}")
        if (current.records.containsKey(record.id) || current.records.values.any { it.relativePath == record.relativePath }) {
            throw IOException("ownership record already exists")
        }
        persist(current.records + (record.id to record))
    }

    @Throws(IOException::class)
    fun updateStatus(id: String, status: String) = synchronized(lock()) {
        require(status in ALL_STATUSES) { "unsupported status $status" }
        val current = load()
        if (!current.valid) throw IOException("ownership journal invalid: ${current.error}")
        val existing = current.records[id] ?: throw IOException("ownership record missing for $id")
        if (existing.status == status) return@synchronized
        persist(current.records + (id to existing.copy(status = status)))
    }

    @Throws(IOException::class)
    fun remove(id: String) = synchronized(lock()) {
        val current = load()
        if (!current.valid) throw IOException("ownership journal invalid: ${current.error}")
        if (!current.records.containsKey(id)) return@synchronized
        persist(current.records - id)
    }

    @Throws(IOException::class)
    private fun persist(records: Map<String, OwnedPartRecord>) {
        val parent = journalFile.parentFile ?: throw IOException("journal has no parent")
        if (!parent.mkdirs() && !Files.isDirectory(parent.toPath(), LinkOption.NOFOLLOW_LINKS)) {
            throw IOException("cannot create private journal parent")
        }
        if (Files.isSymbolicLink(parent.toPath())) throw IOException("journal parent is symlink")
        val array = JSONArray()
        for (entry in records.values.sortedBy { it.id }) array.put(entry.toJson())
        val text = JSONObject().put("version", 1).put("entries", array).toString()
        val temp = File(parent, ".${journalFile.name}.${UUID.randomUUID()}.tmp")
        try {
            FileChannel.open(temp.toPath(), CREATE_NEW, WRITE).use { channel ->
                val bytes = text.toByteArray(Charsets.UTF_8)
                val bb = java.nio.ByteBuffer.wrap(bytes)
                while (bb.hasRemaining()) channel.write(bb)
                channel.force(true)
            }
            try {
                Files.move(temp.toPath(), journalFile.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            } catch (_: java.nio.file.AtomicMoveNotSupportedException) {
                Files.move(temp.toPath(), journalFile.toPath(), REPLACE_EXISTING)
            }
            fsyncDirectoryQuietly(parent)
        } finally {
            temp.delete()
        }
    }

    private fun fsyncDirectoryQuietly(dir: File) {
        try {
            FileChannel.open(dir.toPath(), java.nio.file.StandardOpenOption.READ).use { it.force(true) }
        } catch (_: Exception) {
            // Some filesystems disallow directory channels; file fsync + atomic move already done.
        }
    }

    companion object {
        const val STATUS_RESERVED = "reserved"
        const val STATUS_READY = "ready"
        const val STATUS_PUBLISH_FAILED = "publish_failed"
        const val STATUS_PUBLISH_UNCERTAIN = "publish_uncertain"
        val ALL_STATUSES = setOf(STATUS_RESERVED, STATUS_READY, STATUS_PUBLISH_FAILED, STATUS_PUBLISH_UNCERTAIN)
        private val locks = java.util.concurrent.ConcurrentHashMap<String, Any>()

        fun forLedger(root: File, ledgerFile: File, downloadsRoot: String = "Download"): PendingPartJournal =
            PendingPartJournal(journalFileFor(ledgerFile), downloadsRoot)

        fun journalFileFor(ledgerFile: File): File =
            File(ledgerFile.parentFile ?: ledgerFile, "${ledgerFile.name}.owned-parts.json")
    }
}
