package io.github.ccch1mneyyy.dsh_app.files

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import java.nio.file.attribute.BasicFileAttributes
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

/** Verifiable (st_dev, st_ino) identity of a regular file; never derived from mtime/size/SHA. */
internal data class PartFileIdentity(val deviceId: String, val inode: String)

/**
 * Obtains device id and inode via BasicFileAttributes.fileKey() with NOFOLLOW_LINKS.
 * Returns null when identity is unavailable or path is not a non-symlink regular file.
 */
internal fun readPartFileIdentity(file: File): PartFileIdentity? {
    val attrs = try {
        Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
    } catch (_: Exception) {
        return null
    }
    if (!attrs.isRegularFile) return null
    val key = attrs.fileKey() ?: return null
    val m = Regex("""dev\s*[=:]\s*([0-9a-fA-F]+)\s*[,;\s]\s*ino\s*[=:]\s*([0-9a-fA-F]+)""").find(key.toString())
        ?: return null
    val dev = m.groupValues[1]
    val ino = m.groupValues[2]
    if (dev.isEmpty() || ino.isEmpty()) return null
    return PartFileIdentity(dev, ino)
}

/**
 * Fault-injection hooks at the journal persist syscall boundary. Production passes default
 * (null) hooks -> strict real syscalls. A non-null hook replaces ONLY that single syscall step.
 */
internal class JournalPersistHooks(
    val moveAtomic: ((from: Path, to: Path) -> Unit)? = null,
    val fsyncTempFile: ((channel: FileChannel) -> Unit)? = null,
    val fsyncDirectory: ((dir: File) -> Unit)? = null,
)

internal class DownloadMigration(
    private val root: File,
    private val ledgerFile: File,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val downloadsRoot: String = "Download",
    private val publisher: AtomicNoReplacePublisher = NativeRenameNoReplacePublisher(),
    private val journalHooks: JournalPersistHooks = JournalPersistHooks(),
    private val partIdSupplier: () -> String = { UUID.randomUUID().toString() },
    private val identityReader: (File) -> PartFileIdentity? = ::readPartFileIdentity,
    private val cleanupBeforeDeleteHook: (() -> Unit)? = null,
) {
    private val downloads = File(root, downloadsRoot)
    private val newDir = File(downloads, DownloadOutputs.NEW_SUBDIR)
    private val ledger = DownloadLedger(ledgerFile)
    private val partJournal = PendingPartJournal.forLedger(root, ledgerFile, downloadsRoot, journalHooks)

    /**
     * Removes ONLY expired .part files proven owned by a valid private ownership
     * record AND verified by exact (deviceId, inode) file identity match. Never scans
     * by prefix: missing identity, mismatched identity, uncertain status, or invalid
     * journal/path state fails closed and deletes nothing. Runs under the shared
     * per-journal mutex coordinated with recovery and publishing.
     */
    fun cleanupStalePartFiles(ttlMs: Long = DownloadOutputs.PART_TTL_MS) {
        val cutoff = nowMillis() - ttlMs
        synchronized(partJournal.lockMonitor()) {
            val snapshot = partJournal.load()
            if (!snapshot.valid || snapshot.records.isEmpty()) return
            val activeIds = partJournal.activeIds()
            for (record in snapshot.records.values.sortedBy { it.createdAt }) {
                if (record.id in activeIds) continue
                val part = validatedOwnedPartFile(record.relativePath) ?: continue
                val exists = Files.exists(part.toPath(), LinkOption.NOFOLLOW_LINKS)
                if (!exists) {
                    // Only metadata pruning when original .part path is absent; touches zero files.
                    try {
                        partJournal.remove(record.id)
                    } catch (_: IOException) {
                        return
                    }
                    continue
                }
                // File is present at original path: refuse to touch uncertain or unproven files.
                if (record.status == PendingPartJournal.STATUS_PUBLISH_UNCERTAIN) continue
                if (record.deviceId.isNullOrBlank() || record.inode.isNullOrBlank()) continue
                if (!isRealFile(part)) continue
                val currentIdentity = identityReader(part) ?: continue
                if (currentIdentity.deviceId != record.deviceId || currentIdentity.inode != record.inode) continue
                if (record.createdAt >= cutoff || part.lastModified() >= cutoff) continue
                val recheck = identityReader(part) ?: continue
                if (recheck.deviceId != record.deviceId || recheck.inode != record.inode) continue
                try {
                    cleanupBeforeDeleteHook?.invoke()
                } catch (_: Exception) {
                    continue
                }
                if (!part.delete() && Files.exists(part.toPath(), LinkOption.NOFOLLOW_LINKS)) continue
                try {
                    partJournal.remove(record.id)
                } catch (_: IOException) {
                    return
                }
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
            val sourceHash = sha256(source)
            val sameName = File(targetDir, source.name)
            if (isRealFile(sameName)) {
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
            // Also reconcile already-published numbered candidates ("doc (2).txt" etc.) before
            // allocating a new .part, so a restart after an uncertain rename never publishes a
            // second identical numbered copy ("doc (3).txt").
            for (attempt in 2..DownloadOutputs.MAX_PUBLISH_ATTEMPTS) {
                val numbered = File(targetDir, candidateNameFor(source.name, attempt))
                if (isRealFile(numbered) && numbered.length() == sourceSize && sha256(numbered) == sourceHash) {
                    record("skippedSame", numbered, sourceHash, null)
                    return MigrateOutcome.SAME
                }
            }

            // Mutual exclusion shared with cleanupStalePartFiles for the same journal: prevents
            // cleanup from deleting a .part while it is being recovered or published.
            synchronized(partJournal.lockMonitor()) {
                val snapshot = partJournal.load()
                if (!snapshot.valid) {
                    record("failed", null, "", "ownership_journal_invalid")
                    return MigrateOutcome.FAILED
                }

                // Recover a retained owned .part ONLY when status is recoverable AND current
                // device/inode identity matches the persisted identity credential.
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
                    if (!Files.exists(candidatePart.toPath(), LinkOption.NOFOLLOW_LINKS)) continue
                    if (!isRealFile(candidatePart)) {
                        record("failed", null, "", "part_not_regular_no_touch")
                        return MigrateOutcome.FAILED
                    }
                    val currentIdentity = identityReader(candidatePart)
                    if (owned.deviceId.isNullOrBlank() || owned.inode.isNullOrBlank() || currentIdentity == null ||
                        currentIdentity.deviceId != owned.deviceId || currentIdentity.inode != owned.inode
                    ) {
                        record("failed", null, "", "part_identity_mismatch_or_missing_no_touch")
                        return MigrateOutcome.FAILED
                    }
                    if (candidatePart.length() == sourceSize && sha256(candidatePart) == sourceHash) {
                        partId = owned.id
                        part = candidatePart
                        break
                    }
                }

                if (part == null || partId == null) {
                    val newId = partIdSupplier()
                    val newPart = File(targetDir, "${DownloadOutputs.PART_PREFIX}${newId}${DownloadOutputs.PART_SUFFIX}")
                    val relativePart = newPart.relativeTo(root).path.replace(File.separatorChar, '/')
                    // 1) Durably persist RESERVED reservation strictly BEFORE creating any .part.
                    try {
                        partJournal.put(OwnedPartRecord(newId, relativePart, nowMillis(), PendingPartJournal.STATUS_RESERVED))
                    } catch (e: IOException) {
                        record("failed", null, "", "journal_reserved_persist_failed:${errText(e.message)}")
                        return MigrateOutcome.FAILED
                    }
                    partId = newId
                    part = newPart
                    try {
                        var written = 0L
                        FileChannel.open(part.toPath(), CREATE_NEW, WRITE).use { channel ->
                            // 2) Capture file identity immediately after CREATE_NEW and persist it before READY.
                            val ident = identityReader(part)
                            if (ident == null || ident.deviceId.isBlank() || ident.inode.isBlank()) {
                                throw IOException("identity_unavailable_after_create_new")
                            }
                            partJournal.attachIdentity(newId, ident)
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
                        val writtenIdentity = identityReader(part)
                        if (writtenIdentity == null || partJournal.load().records[newId]?.let {
                                it.deviceId != writtenIdentity.deviceId || it.inode != writtenIdentity.inode
                            } != false
                        ) {
                            throw IOException("identity_changed_after_write")
                        }
                        partJournal.updateStatus(newId, PendingPartJournal.STATUS_READY)
                    } catch (collision: FileAlreadyExistsException) {
                        // Never delete/mutate the pre-existing file at this path. Remove our unproven
                        // RESERVED record best-effort; if removal fails it still has null identity
                        // so cleanup/recovery can never claim the existing file.
                        try {
                            partJournal.remove(newId)
                        } catch (_: IOException) {
                            // Leftover RESERVED record has deviceId=null/inode=null -> never authorizes deletion.
                        }
                        record("failed", null, "", "part_create_new_collision_no_touch")
                        return MigrateOutcome.FAILED
                    } catch (prepareError: Exception) {
                        // Retain scene; never delete source, target, or .part to fake rollback. If identity was not
                        // persisted, record stays RESERVED without identity and cleanup refuses to touch it.
                        record(
                            "failed",
                            null,
                            "",
                            "part_prepare_persist_or_io_failed:${prepareError.javaClass.simpleName}:${errText(prepareError.message)}",
                        )
                        return MigrateOutcome.FAILED
                    }
                } else {
                    partJournal.updateStatus(partId, PendingPartJournal.STATUS_READY)
                }

                val publishPartId = partId ?: run {
                    record("failed", null, "", "missing_part_id_internal")
                    return MigrateOutcome.FAILED
                }
                val publishPart = part ?: run {
                    record("failed", null, "", "missing_part_internal")
                    return MigrateOutcome.FAILED
                }
                // Public target publishing only via atomic no-replace. Only stage=renameat2_noreplace
                // EEXIST with renamed=false retries, reusing the SAME verified .part.
                val activeIds = partJournal.activeIds()
                activeIds.add(publishPartId)
                try {
                    var lastResult: AtomicPublishResult? = null
                    for (attempt in 1..DownloadOutputs.MAX_PUBLISH_ATTEMPTS) {
                        // Never publish when identity credential is missing or file was replaced.
                        val recBeforePublish = partJournal.load().let { it.records[publishPartId] }
                        val identBeforePublish = identityReader(publishPart)
                        if (recBeforePublish == null || recBeforePublish.deviceId.isNullOrBlank() ||
                            recBeforePublish.inode.isNullOrBlank() || identBeforePublish == null ||
                            identBeforePublish.deviceId != recBeforePublish.deviceId ||
                            identBeforePublish.inode != recBeforePublish.inode || !isRealFile(publishPart)
                        ) {
                            record("failed", null, "", "part_identity_unverified_before_publish_no_move")
                            return MigrateOutcome.FAILED
                        }
                        val candidate = candidateNameFor(source.name, attempt)
                        val result = publisher.publish(publishPart, targetDir, candidate, sourceSize, sourceHash)
                        lastResult = result
                        if (result.ok) {
                            val published = File(targetDir, candidate)
                            if (!isRealFile(published) || published.length() != sourceSize ||
                                sha256(published) != sourceHash ||
                                Files.exists(publishPart.toPath(), LinkOption.NOFOLLOW_LINKS)
                            ) {
                                record("failed", null, "", "published_verify_failed")
                                return MigrateOutcome.FAILED
                            }
                            partJournal.remove(publishPartId)
                            record("copied", published, sourceHash, null)
                            return MigrateOutcome.COPIED
                        }
                        val retryableCollision = result.errno == DownloadOutputs.ERRNO_EEXIST &&
                            result.stage == "renameat2_noreplace" && !result.renamed
                        if (retryableCollision) {
                            if (!isStrictPublishBasename(candidate)) {
                                record("failed", null, "", "invalid_candidate_name")
                                return MigrateOutcome.FAILED
                            }
                            // If the candidate already contains identical content (competitor won with the same
                            // payload), converge without creating a second copy. Clean our own .part and journal
                            // record ONLY after verifying the current .part identity matches our record.
                            val candidateTarget = File(targetDir, candidate)
                            if (isRealFile(candidateTarget) && candidateTarget.length() == sourceSize &&
                                sha256(candidateTarget) == sourceHash
                            ) {
                                val recNow = partJournal.load().records[publishPartId]
                                val identNow = identityReader(publishPart)
                                if (recNow == null || recNow.deviceId.isNullOrBlank() || recNow.inode.isNullOrBlank() ||
                                    identNow == null || identNow.deviceId != recNow.deviceId ||
                                    identNow.inode != recNow.inode || !isRealFile(publishPart)
                                ) {
                                    record("failed", null, "", "eexist_part_identity_unverified_no_cleanup")
                                    return MigrateOutcome.FAILED
                                }
                                Files.delete(publishPart.toPath())
                                if (Files.exists(publishPart.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                                    record("failed", null, "", "eexist_part_cleanup_unconfirmed_no_record_removal")
                                    return MigrateOutcome.FAILED
                                }
                                partJournal.remove(publishPartId)
                                record("skippedSame", candidateTarget, sourceHash, null)
                                return MigrateOutcome.SAME
                            }
                            continue
                        }
                        val retainedStatus = if (result.renamed) {
                            PendingPartJournal.STATUS_PUBLISH_UNCERTAIN
                        } else {
                            PendingPartJournal.STATUS_PUBLISH_FAILED
                        }
                        try {
                            partJournal.updateStatus(publishPartId, retainedStatus)
                        } catch (_: IOException) {
                            // Prior persisted status/identity record remains on disk; nothing is deleted.
                        }
                        val suffix = if (result.renamed) "_target_retained" else "_part_retained"
                        record("failed", null, "", "${atomicErrorKind(result)}:errno=${result.errno}(${result.errnoName})" +
                            "@${result.stage}$suffix${detailSuffix(result.detail)}")
                        return MigrateOutcome.FAILED
                    }
                    try {
                        partJournal.updateStatus(publishPartId, PendingPartJournal.STATUS_PUBLISH_FAILED)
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
                } finally {
                    activeIds.remove(publishPartId)
                }
            }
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

    private fun errText(message: String?): String =
        (message ?: "error").replace('\n', ' ').take(120)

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
    val deviceId: String? = null,
    val inode: String? = null,
) {
    fun hasValidIdentity(): Boolean = !deviceId.isNullOrBlank() && !inode.isNullOrBlank()

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("relativePath", relativePath)
        put("createdAt", createdAt)
        put("status", status)
        put("deviceId", deviceId ?: JSONObject.NULL)
        put("inode", inode ?: JSONObject.NULL)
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
            val dev = if (raw.has("deviceId") && !raw.isNull("deviceId")) raw.optString("deviceId", "").ifBlank { null } else null
            val ino = if (raw.has("inode") && !raw.isNull("inode")) raw.optString("inode", "").ifBlank { null } else null
            return OwnedPartRecord(id, path, created, status, dev, ino)
        }
    }
}

/**
 * Minimal private ownership journal for public .part files. Persisted strictly next
 * to the private migration ledger (never in public Download): temp file fsync MUST
 * succeed, atomic move is mandatory (NO silent fallback to plain REPLACE_EXISTING),
 * and post-move directory fsync MUST succeed (errors propagate to caller).
 *
 * Ownership rules:
 * - Missing journal file = valid empty journal (fresh install / nothing reserved).
 * - Corrupt JSON, non-regular/symlink journal, invalid fields, or duplicate
 *   ids/paths => valid=false; callers must fail closed and never delete by prefix.
 * - Missing or mismatched (deviceId, inode) identity credentials disable file deletion
 *   and recovery even when the journal itself parses cleanly (fail closed).
 */
internal class PendingPartJournal private constructor(
    private val journalFile: File,
    private val downloadsRoot: String,
    private val hooks: JournalPersistHooks = JournalPersistHooks(),
) {
    class Snapshot(val records: Map<String, OwnedPartRecord>, val valid: Boolean, val error: String? = null)

    fun journalFileForInspection(): File = journalFile

    private fun canonicalLockKey(): String = try {
        journalFile.canonicalPath
    } catch (_: IOException) {
        journalFile.absolutePath
    }

    private fun lock(): Any = locks.getOrPut(canonicalLockKey()) { Any() }

    /** Shared process-wide mutex key for this journal (used by cleanup and recovery/publish). */
    fun lockMonitor(): Any = lock()

    /** Caller must hold lockMonitor(). Tracks record ids actively being recovered/published. */
    fun activeIds(): MutableSet<String> = activeSets.getOrPut(canonicalLockKey()) { HashSet() }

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
    fun attachIdentity(id: String, identity: PartFileIdentity) = synchronized(lock()) {
        if (identity.deviceId.isBlank() || identity.inode.isBlank()) throw IOException("blank identity credential")
        val current = load()
        if (!current.valid) throw IOException("ownership journal invalid: ${current.error}")
        val existing = current.records[id] ?: throw IOException("ownership record missing for $id")
        persist(
            current.records + (id to existing.copy(deviceId = identity.deviceId, inode = identity.inode)),
        )
    }

    @Throws(IOException::class)
    fun updateStatus(id: String, status: String) = synchronized(lock()) {
        require(status in ALL_STATUSES) { "unsupported status $status" }
        val current = load()
        if (!current.valid) throw IOException("ownership journal invalid: ${current.error}")
        val existing = current.records[id] ?: throw IOException("ownership record missing for $id")
        if (status in IDENTITY_REQUIRED_STATUSES && !existing.hasValidIdentity()) {
            throw IOException("refuse status $status without valid device/inode identity")
        }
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
            try {
                FileChannel.open(temp.toPath(), CREATE_NEW, WRITE).use { channel ->
                    val bytes = text.toByteArray(Charsets.UTF_8)
                    val bb = java.nio.ByteBuffer.wrap(bytes)
                    while (bb.hasRemaining()) channel.write(bb)
                    if (hooks.fsyncTempFile != null) hooks.fsyncTempFile.invoke(channel) else channel.force(true)
                }
            } catch (e: Exception) {
                throw asIo("journal temp write/fsync failed", e)
            }
            try {
                // Atomic replace ONLY: AtomicMoveNotSupportedException or any move error MUST fail closed.
                if (hooks.moveAtomic != null) {
                    hooks.moveAtomic.invoke(temp.toPath(), journalFile.toPath())
                } else {
                    Files.move(temp.toPath(), journalFile.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
                }
            } catch (e: Exception) {
                throw asIo("journal atomic replace failed", e)
            }
            try {
                if (hooks.fsyncDirectory != null) hooks.fsyncDirectory.invoke(parent) else defaultFsyncDirectory(parent)
            } catch (e: Exception) {
                throw asIo("journal directory fsync failed", e)
            }
        } finally {
            // Clean ONLY our own private temp journal file (never user data, never public .part).
            try {
                Files.deleteIfExists(temp.toPath())
            } catch (_: Exception) {
                // Best-effort temp removal; persistence error above already propagates.
            }
        }
    }

    private fun asIo(message: String, cause: Exception): IOException =
        if (cause is IOException) IOException("$message: ${cause.message}", cause)
        else IOException("$message: $cause", cause)

    companion object {
        const val STATUS_RESERVED = "reserved"
        const val STATUS_READY = "ready"
        const val STATUS_PUBLISH_FAILED = "publish_failed"
        const val STATUS_PUBLISH_UNCERTAIN = "publish_uncertain"
        val ALL_STATUSES = setOf(STATUS_RESERVED, STATUS_READY, STATUS_PUBLISH_FAILED, STATUS_PUBLISH_UNCERTAIN)
        val IDENTITY_REQUIRED_STATUSES = setOf(STATUS_READY, STATUS_PUBLISH_FAILED, STATUS_PUBLISH_UNCERTAIN)
        private val locks = java.util.concurrent.ConcurrentHashMap<String, Any>()
        private val activeSets = java.util.concurrent.ConcurrentHashMap<String, MutableSet<String>>()

        fun defaultAtomicMove(from: Path, to: Path) {
            Files.move(from, to, ATOMIC_MOVE, REPLACE_EXISTING)
        }

        fun defaultFsyncDirectory(dir: File) {
            FileChannel.open(dir.toPath(), READ).use { channel ->
                channel.force(true)
            }
        }

        fun forLedger(
            root: File,
            ledgerFile: File,
            downloadsRoot: String = "Download",
            hooks: JournalPersistHooks = JournalPersistHooks(),
        ): PendingPartJournal = PendingPartJournal(journalFileFor(ledgerFile), downloadsRoot, hooks)

        fun journalFileFor(ledgerFile: File): File =
            File(ledgerFile.parentFile ?: ledgerFile, "${ledgerFile.name}.owned-parts.json")
    }
}
