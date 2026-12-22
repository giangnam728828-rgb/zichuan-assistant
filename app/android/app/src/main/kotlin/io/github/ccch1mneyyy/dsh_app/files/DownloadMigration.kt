package io.github.ccch1mneyyy.dsh_app.files

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.nio.file.FileAlreadyExistsException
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
 * hidden temporary target, verifies size and SHA-256 before publishing, and
 * records a private ledger so output lists do not show a file twice. A killed
 * process leaves the source intact and the next batch resumes from the ledger.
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
) {
    private val downloads = File(root, downloadsRoot)
    private val newDir = File(downloads, DownloadOutputs.NEW_SUBDIR)
    private val ledger = DownloadLedger(ledgerFile)

    /** Removes only our own abandoned partial files past the TTL. */
    fun cleanupStalePartFiles(ttlMs: Long = DownloadOutputs.PART_TTL_MS) {
        if (!isRealDir(newDir)) return
        val cutoff = nowMillis() - ttlMs
        fun clean(dir: File, depth: Int) {
            val children = dir.listFiles() ?: return
            for (child in children) {
                if (Files.isSymbolicLink(child.toPath())) continue
                if (Files.isDirectory(child.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                    if (depth > 1 && isRealDir(child)) clean(child, depth - 1)
                } else if (child.name.startsWith(DownloadOutputs.PART_PREFIX) &&
                    child.name.endsWith(DownloadOutputs.PART_SUFFIX) && child.lastModified() < cutoff
                ) {
                    child.delete()
                }
            }
        }
        clean(newDir, DownloadOutputs.MAX_DEPTH)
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
            if (!targetDir.exists() && !targetDir.mkdirs()) {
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
            val finalName = uniqueName(targetDir, LegacyDownloads.boundedName(source.name, ""))
            val part = File(targetDir, "${DownloadOutputs.PART_PREFIX}${UUID.randomUUID()}${DownloadOutputs.PART_SUFFIX}")
            val sourceHash = sha256(source)
            var written = 0L
            try {
                Files.newOutputStream(part.toPath(), CREATE_NEW, WRITE).use { output ->
                    FileInputStream(source).use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            written += read
                        }
                        output.flush()
                    }
                }
                if (written != sourceSize || sha256(part) != sourceHash) {
                    throw IOException("checksum_mismatch")
                }
                val published = try {
                    Files.move(part.toPath(), finalName.toPath())
                    finalName
                } catch (_: FileAlreadyExistsException) {
                    val retry = uniqueName(targetDir, LegacyDownloads.boundedName(source.name, ""))
                    Files.move(part.toPath(), retry.toPath())
                    retry
                }
                record("copied", published, sourceHash, null)
                return MigrateOutcome.COPIED
            } finally {
                part.delete()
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

    private fun uniqueName(dir: File, name: String): File {
        var n = 1
        while (true) {
            val suffix = if (n == 1) "" else " ($n)"
            val candidate = LegacyDownloads.boundedName(name, suffix)
            val file = File(dir, candidate)
            if (!file.exists() && !Files.isSymbolicLink(file.toPath())) return file
            if (n > 1000) throw IOException("too many collisions")
            n++
        }
    }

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
