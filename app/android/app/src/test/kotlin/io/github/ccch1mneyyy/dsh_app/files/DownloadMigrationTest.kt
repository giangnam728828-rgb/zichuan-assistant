package io.github.ccch1mneyyy.dsh_app.files

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.BasicFileAttributes
import java.security.MessageDigest
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class DownloadMigrationTest {
    private fun withRoot(block: (File, File, () -> DownloadMigration) -> Unit) {
        val base = kotlin.io.path.createTempDirectory("download-migration").toFile()
        try {
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/access-migration/downloads.json")
            val migration = { DownloadMigration(root, ledger, nowMillis = { 1_700_000_000_000L }) }
            block(root, ledger, migration)
        } finally {
            base.deleteRecursively()
        }
    }

    private fun File.download(folder: String): File = File(this, "Download/$folder").apply { mkdirs() }

    private fun File.write(name: String, text: String, mtime: Long = 1_000L): File {
        val f = File(this, name)
        f.parentFile?.mkdirs()
        f.writeText(text, Charsets.UTF_8)
        f.setLastModified(mtime)
        return f
    }

    @Test fun freshInstallCreatesTheNewOutputFolderAndMigratesNothing() = withRoot { root, _, migration ->
        val batch = migration().runBatch()
        assertEquals(0, batch.copied)
        assertEquals(0, batch.failed)
        assertTrue(File(root, "Download/${DownloadOutputs.NEW_SUBDIR}").isDirectory)
    }

    @Test fun migratesDshGoAndDshKeepingSourcesAndRecordingTheLedger() = withRoot { root, ledger, migration ->
        val go = root.download("DSH-Go")
        val old = root.download("DSH")
        go.write("a.pdf", "A", 10)
        go.write("nested/b.png", "B", 20)
        old.write("c.txt", "C", 30)
        val batch = migration().runBatch()
        assertEquals(3, batch.copied)
        assertEquals(0, batch.failed)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        assertEquals("A", File(out, "a.pdf").readText())
        assertEquals("B", File(out, "nested/b.png").readText())
        assertEquals("C", File(out, "c.txt").readText())
        // Sources stay intact: nothing deleted.
        assertEquals("A", File(go, "a.pdf").readText())
        assertEquals("C", File(old, "c.txt").readText())
        val entries = DownloadLedger(ledger).load()
        assertEquals(3, entries.size)
        assertTrue(entries.values.all { it.migrationStatus == "copied" && it.sha256.length == 64 })
        // No duplicate display after a verified migration.
        val listed = migration().listOutputs(3)
        assertEquals(3, listed.size)
        assertTrue(listed.all { (it["path"] as String).startsWith("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/") })
    }

    @Test fun newAndLegacyCoexistWithIdenticalOrConflictingNames() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        out.write("same.txt", "identical", 50)
        go.write("same.txt", "identical", 10)
        go.write("diff.txt", "old content", 11)
        out.write("diff.txt", "new content", 51)
        val batch = migration().runBatch()
        assertEquals(1, batch.copied)
        assertEquals(1, batch.skippedSame)
        assertEquals("new content", File(out, "diff.txt").readText())
        assertEquals("old content", File(out, "diff (2).txt").readText())
        assertEquals("old content", File(go, "diff.txt").readText())
        // Both distinct files appear once; the identical legacy copy is hidden.
        val paths = migration().listOutputs(3).map { it["path"] as String }.toSet()
        assertEquals(
            setOf(
                "/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/same.txt",
                "/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/diff.txt",
                "/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/diff (2).txt",
            ),
            paths,
        )
    }

    @Test fun boundsUtf8NamesAndEmojiWithoutSplittingCodePoints() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        val longName = "界".repeat(83) + ".txt"
        val rocket = "\uD83D\uDE80".repeat(62) + ".zip"
        go.write(longName, "long", 10)
        go.write(rocket, "rocket", 11)
        assertEquals(2, migration().runBatch().copied)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        for (file in out.listFiles()!!) {
            assertTrue(file.name.toByteArray(Charsets.UTF_8).size <= 255)
            assertEquals(file.name, file.name.toByteArray(Charsets.UTF_8).toString(Charsets.UTF_8))
        }
        assertEquals("long", File(out, "界".repeat(83) + ".txt").readText())
    }

    @Test fun interruptionAndResumeContinueFromTheLedgerAndCleanPartialFiles() = withRoot { root, ledger, migration ->
        val go = root.download("DSH-Go")
        go.write("one.txt", "1", 10)
        go.write("two.txt", "2", 11)
        go.write("three.txt", "3", 12)
        // A previous killed process left a partial file and no ledger.
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val orphan = File(out, "${DownloadOutputs.PART_PREFIX}abandoned${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("half")
            setLastModified(1L)
        }
        // FIX-001: orphan belongs to this migration only via a persisted ownership record (no prefix inference).
        // FIX-002: TTL deletion also requires matching device/inode file identity credentials.
        val orphanIdentity = readPartFileIdentity(orphan)!!
        PendingPartJournal.forLedger(root, ledger).put(
            OwnedPartRecord(
                id = "00000000-0000-4000-8000-00000000ab01",
                relativePath = orphan.relativeTo(root).path.replace(File.separatorChar, '/'),
                createdAt = 1L,
                status = PendingPartJournal.STATUS_READY,
                deviceId = orphanIdentity.deviceId,
                inode = orphanIdentity.inode,
            ),
        )
        val first = migration().runBatch(limit = 1)
        assertEquals(1, first.copied)
        assertFalse(orphan.exists())
        assertEquals(1, downloadMigrations(ledger))
        assertEquals(2, migration().runBatch().copied)
        assertEquals(0, migration().runBatch().copied)
        assertEquals(3, out.listFiles()!!.size)
        assertEquals(3, downloadMigrations(ledger))
    }

    private fun downloadMigrations(ledger: File): Int = DownloadLedger(ledger).load().size

    @Test fun aFailedTargetDirectoryDoesNotDamageTheSource() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        go.write("nested/file.txt", "keep", 10)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        File(out, "nested").apply { writeText("occupied", Charsets.UTF_8); setLastModified(1L) }
        val batch = migration().runBatch()
        assertEquals(1, batch.failed)
        assertEquals("keep", File(go, "nested/file.txt").readText())
        assertEquals("occupied", File(out, "nested").readText())
    }

    @Test fun symlinksAreNeverFollowedOrListed() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        val outside = File(root, "secret.txt").apply { writeText("private") }
        val outsideDir = File(root, "secret-dir").apply { mkdirs(); File(this, "hidden.txt").writeText("private") }
        go.write("real.txt", "ok", 10)
        Files.createSymbolicLink(File(go, "link.txt").toPath(), outside.toPath())
        Files.createSymbolicLink(File(go, "link-dir").toPath(), outsideDir.toPath())
        assertEquals(1, migration().runBatch().copied)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        assertEquals(listOf("real.txt"), out.listFiles()!!.map { it.name })
        val paths = migration().listOutputs(3).map { it["path"] as String }
        assertEquals(listOf("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/real.txt"), paths)
    }

    @Test fun corruptOrLostLedgerRevealsLegacyFilesInsteadOfHidingThem() = withRoot { root, ledger, migration ->
        val go = root.download("DSH-Go")
        go.write("keep.txt", "data", 10)
        assertEquals(1, migration().runBatch().copied)
        ledger.writeText("{corrupt")
        val paths = migration().listOutputs(3).map { it["path"] as String }
        assertTrue(paths.contains("/sdcard/Download/DSH-Go/keep.txt"))
        assertTrue(paths.contains("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/keep.txt"))
        assertEquals(1, migration().runBatch().skippedSame)
        assertNotNull(DownloadLedger(ledger).load()["Download/DSH-Go/keep.txt"])
    }

    @Test fun aLaterEditToTheLegacySourceBringsItBackIntoTheList() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        go.write("note.txt", "first", 10)
        assertEquals(1, migration().runBatch().copied)
        assertEquals(1, migration().listOutputs(3).size)
        val source = File(go, "note.txt").apply { writeText("edited longer"); setLastModified(99) }
        assertTrue(source.length() != 5L)
        val paths = migration().listOutputs(3).map { it["path"] as String }
        assertTrue(paths.contains("/sdcard/Download/DSH-Go/note.txt"))
        assertTrue(paths.contains("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/note.txt"))
    }

    @Test fun outputListSortsByModifiedSkipsHiddenAndCapsAt500() = withRoot { root, _, migration ->
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val go = root.download("DSH-Go")
        out.write(".hidden", "no", 9_999_000)
        go.write("legacy.txt", "L", 100_000)
        for (i in 1..505) out.write("f$i.txt", "x", 1_000_000L + i * 1000L)
        val listed = migration().listOutputs(3)
        assertEquals(500, listed.size)
        assertFalse(listed.any { (it["path"] as String).endsWith("/.hidden") })
        val modified = listed.map { it["modified"] as Long }
        assertEquals(modified.sortedDescending(), modified)
        // Most recent 500 of 506 visible files.
        assertEquals(1_505_000L, modified.first())
        assertEquals(1_006_000L, modified.last())
    }

    // -------------------------------------------------------------------------
    // ZA-B1-IMPLEMENT-001: atomic renameat2(RENAME_NOREPLACE) publisher matrix
    // -------------------------------------------------------------------------

    private fun withTempDir(block: (File) -> Unit) {
        val base = kotlin.io.path.createTempDirectory("atomic-publish-test").toFile()
        try {
            block(base)
        } finally {
            base.deleteRecursively()
        }
    }

    private fun withPublisherMigration(publisher: AtomicNoReplacePublisher, block: (File, File, () -> DownloadMigration) -> Unit) {
        val base = kotlin.io.path.createTempDirectory("download-migration-pub").toFile()
        try {
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/access-migration/downloads.json")
            val migration = { DownloadMigration(root, ledger, nowMillis = { 1_700_000_000_000L }, publisher = publisher) }
            block(root, ledger, migration)
        } finally {
            base.deleteRecursively()
        }
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun sha256File(file: File): String = sha256Hex(file.readBytes())

    private fun fileKey(file: File): Any? =
        Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS).fileKey()

    private fun assertSourceUnchanged(source: File, expectedBytes: ByteArray, expectedMtime: Long, expectedSha: String) {
        assertTrue("legacy source must still exist: ${source.path}", source.isFile && !Files.isSymbolicLink(source.toPath()))
        assertArrayEquals(expectedBytes, source.readBytes())
        assertEquals(expectedSha, sha256File(source))
        assertEquals(expectedMtime, source.lastModified())
    }

    @Test fun defaultMigrationWiringUsesRealNativePublisherViaJni() = withRoot { root, ledger, migration ->
        val defaultInstance = migration()
        val field = DownloadMigration::class.java.getDeclaredField("publisher").apply { isAccessible = true }
        assertTrue(field.get(defaultInstance) is NativeRenameNoReplacePublisher)
        val go = root.download("DSH-Go")
        val payload = ByteArray(70_000) { ((it * 31) and 0xff).toByte() }
        go.write("binary.dat", "ignored", 10)
        File(go, "binary.dat").writeBytes(payload)
        File(go, "binary.dat").setLastModified(10L)
        val batch = defaultInstance.runBatch()
        assertEquals(1, batch.copied)
        assertEquals(0, batch.failed)
        val published = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}/binary.dat")
        assertArrayEquals(payload, published.readBytes())
        assertEquals(DownloadLedger(ledger).load()["Download/DSH-Go/binary.dat"]?.sha256, sha256Hex(payload))
        assertArrayEquals(payload, File(go, "binary.dat").readBytes())
    }

    @Test fun nativePublisherRealJniPublishAndEexistKeepsPartReusable() = withTempDir { dir ->
        val publisher = NativeRenameNoReplacePublisher()
        val part = File(dir, ".zichuan-migrate-test1.part")
        val bytes = ByteArray(4097) { (it % 251).toByte() }
        part.writeBytes(bytes)
        val partKey = fileKey(part)
        val sha = sha256Hex(bytes)

        val first = publisher.publish(part, dir, "target.bin", bytes.size.toLong(), sha)
        assertTrue("expected real publish ok: $first", first.ok)
        assertEquals("ok", first.stage)
        val target = File(dir, "target.bin")
        assertArrayEquals(bytes, target.readBytes())
        // Target is the exact same inode that .part had before rename.
        assertEquals(partKey, fileKey(target))
        assertFalse(part.exists())

        val secondPart = File(dir, ".zichuan-migrate-test2.part")
        val loserBytes = "loser-independent-bytes".toByteArray(Charsets.UTF_8)
        secondPart.writeBytes(loserBytes)
        val targetShaBefore = sha256File(target)
        val collision = publisher.publish(secondPart, dir, "target.bin", loserBytes.size.toLong(), sha256Hex(loserBytes))
        assertFalse(collision.ok)
        assertEquals(DownloadOutputs.ERRNO_EEXIST, collision.errno)
        assertEquals("EEXIST", collision.errnoName)
        assertEquals("renameat2_noreplace", collision.stage)
        assertFalse(collision.renamed)
        assertEquals(targetShaBefore, sha256File(target))
        assertTrue("part must remain for next candidate", secondPart.isFile)
        assertArrayEquals(loserBytes, secondPart.readBytes())

        val retry = publisher.publish(secondPart, dir, "target (2).bin", loserBytes.size.toLong(), sha256Hex(loserBytes))
        assertTrue("retry with fresh candidate must succeed: $retry", retry.ok)
        assertArrayEquals(loserBytes, File(dir, "target (2).bin").readBytes())
        assertEquals(targetShaBefore, sha256File(target))
    }

    @Test fun nativePublisherRejectsSymlinkDirInvalidBasenameAndSymlinkSource() = withTempDir { dir ->
        val publisher = NativeRenameNoReplacePublisher()
        val outside = File(dir, "outside-secret.txt").apply { writeText("secret-data"); setLastModified(123L) }
        val outsideSha = sha256File(outside)
        val symTarget = File(dir, "sym-target")
        Files.createSymbolicLink(symTarget.toPath(), outside.toPath())
        val realDirTarget = File(dir, "dir-target").apply { mkdirs() }

        val part = File(dir, ".part-a").apply { writeText("part-payload") }
        val partSha = sha256File(part)

        val rs = publisher.publish(part, dir, "sym-target", part.length(), partSha)
        assertFalse(rs.ok)
        assertTrue(rs.errno != 0)
        assertTrue(Files.isSymbolicLink(symTarget.toPath()))
        assertEquals("secret-data", outside.readText())
        assertEquals(outsideSha, sha256File(outside))

        val rd = publisher.publish(part, dir, "dir-target", part.length(), partSha)
        assertFalse(rd.ok)
        assertTrue(rd.errno != 0)
        assertTrue(realDirTarget.isDirectory)
        assertEquals("part-payload", part.readText())

        val badNames = listOf("", ".", "..", "a/b", "../escape", "back\\slash", "line\nbreak", "tab\tname", "ctrl\u0001", "nul\u0000byte", "del\u007f")
        for (bad in badNames) {
            val r = publisher.publish(part, dir, bad, part.length(), partSha)
            assertFalse("must reject bad name: $bad", r.ok)
            assertEquals(22, r.errno)
            assertEquals("validate_target_name", r.stage)
            assertFalse(r.renamed)
        }
        assertEquals("part-payload", part.readText())

        val symPart = File(dir, "sym-source.part")
        Files.createSymbolicLink(symPart.toPath(), outside.toPath())
        val rsrc = publisher.publish(symPart, dir, "never-created", outside.length(), outsideSha)
        assertFalse(rsrc.ok)
        assertTrue(rsrc.errno != 0)
        assertFalse(File(dir, "never-created").exists())
        assertEquals("secret-data", outside.readText())
        assertEquals(outsideSha, sha256File(outside))
    }

    @Test fun nativePublisherPerComponentO_NOFOLLOWBlocksSymlinkParentDirectory() = withTempDir { dir ->
        val realSub = File(dir, "real-sub").apply { mkdirs() }
        val linkSub = File(dir, "link-sub")
        Files.createSymbolicLink(linkSub.toPath(), realSub.toPath())
        val part = File(realSub, ".part-in-real").apply { writeText("inside") }
        val sha = sha256Hex(part.readBytes())
        val publisher = NativeRenameNoReplacePublisher()

        // Kotlin canonical precheck would pass (same canonical dir), native O_NOFOLLOW walk must catch linkSub.
        val r = publisher.publish(part, linkSub, "escaped-target.txt", part.length(), sha)
        assertFalse("symlink component in parent path must be rejected", r.ok)
        assertTrue("expected ELOOP or ENOTDIR from O_NOFOLLOW|O_DIRECTORY, got $r", r.errno == 40 || r.errno == 20)
        assertEquals("open_parent_walk", r.stage)
        assertFalse(File(realSub, "escaped-target.txt").exists())
        assertEquals("inside", part.readText())

        // Cross-directory part also rejected.
        val otherDir = File(dir, "other").apply { mkdirs() }
        val otherPart = File(otherDir, ".part-other").apply { writeText("other") }
        val cross = publisher.publish(otherPart, realSub, "cross.txt", otherPart.length(), sha256Hex(otherPart.readBytes()))
        assertFalse(cross.ok)
        assertEquals(otherPart.readText(), "other")
        assertFalse(File(realSub, "cross.txt").exists())
    }

    @Test fun nativePublisherConcurrentDifferentPartsOnlyOneDirectWinnerBothContentsPreserved() = withTempDir { dir ->
        val publisher = NativeRenameNoReplacePublisher()
        val directWins = AtomicInteger(0)
        val directEexists = AtomicInteger(0)

        repeat(20) { round ->
            val bytesA = "$round-A".toByteArray()
            val bytesB = "$round-B-different-length".toByteArray()
            val p1 = File(dir, ".p1-$round.part").apply { writeBytes(bytesA) }
            val p2 = File(dir, ".p2-$round.part").apply { writeBytes(bytesB) }
            val barrier = CyclicBarrier(2)
            val results = arrayOfNulls<AtomicPublishResult>(2)
            val threads = listOf(
                Thread {
                    barrier.await(5, TimeUnit.SECONDS)
                    results[0] = publisher.publish(p1, dir, "race-target-$round.bin", bytesA.size.toLong(), sha256Hex(bytesA))
                },
                Thread {
                    barrier.await(5, TimeUnit.SECONDS)
                    results[1] = publisher.publish(p2, dir, "race-target-$round.bin", bytesB.size.toLong(), sha256Hex(bytesB))
                },
            )
            threads.forEach { it.start() }
            threads.forEach { it.join(10_000) }
            val rA = results[0] ?: error("missing thread result A")
            val rB = results[1] ?: error("missing thread result B")
            if (rA.ok) directWins.incrementAndGet() else directEexists.incrementAndGet()
            if (rB.ok) directWins.incrementAndGet() else directEexists.incrementAndGet()
            assertEquals(round + 1, directWins.get())

            // Loser retries with a fresh candidate name and keeps its own bytes.
            val loserPart = if (rA.ok) p2 else p1
            val loserBytes = if (rA.ok) bytesB else bytesA
            val winnerTarget = File(dir, "race-target-$round.bin")
            val winnerBytes = if (rA.ok) bytesA else bytesB
            assertArrayEquals(winnerBytes, winnerTarget.readBytes())
            val loserTargetName = "race-loser-$round.bin"
            assertTrue(publisher.publish(loserPart, dir, loserTargetName, loserBytes.size.toLong(), sha256Hex(loserBytes)).ok)
            assertArrayEquals(loserBytes, File(dir, loserTargetName).readBytes())
            assertArrayEquals(winnerBytes, winnerTarget.readBytes())
        }
        assertEquals(20, directWins.get())
        assertEquals(20, directEexists.get())
    }

    @Test fun nativeLibraryLoadFailureFailsClosedWithoutCrashOrFallback() = withPublisherMigration(
        NativeRenameNoReplacePublisher(ensureLibraryLoaded = { throw UnsatisfiedLinkError("simulated native library missing") }),
    ) { root, ledger, migration ->
        val go = root.download("DSH-Go")
        val src = go.write("keep.txt", "legacy-content", 4321L)
        val sha = sha256File(src)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val existing = out.write("existing.txt", "do-not-touch", 4322L)
        val existingSha = sha256File(existing)
        val existingMtime = existing.lastModified()

        val batch = migration().runBatch()
        assertEquals(0, batch.copied)
        assertEquals(1, batch.failed)
        assertSourceUnchanged(src, "legacy-content".toByteArray(), 4321L, sha)
        assertEquals("do-not-touch", File(out, "existing.txt").readText())
        assertEquals(existingSha, sha256File(existing))
        assertEquals(existingMtime, existing.lastModified())
        assertFalse(File(out, "keep.txt").exists())

        val part = assertPartRetained(out, "legacy-content".toByteArray(), sha)
        val partMtime = part.lastModified()
        assertEquals(partMtime, part.lastModified())
        assertJournalSingleRecordFor(root, ledger, part, PendingPartJournal.STATUS_PUBLISH_FAILED)
        val entry = DownloadLedger(ledger).load()["Download/DSH-Go/keep.txt"]
        assertEquals("failed", entry?.migrationStatus)
        assertTrue(entry?.lastError.orEmpty().contains("atomic_no_replace_bridge_unavailable"))
        assertTrue(entry?.lastError.orEmpty().contains("native_bridge_load"))
        assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/keep.txt") })
        assertEquals(partMtime, part.lastModified())
        recordFailureEvidence("native_load_failure", root, ledger, src, out, existing, org.json.JSONObject()
            .put("errno", -1).put("stage", "native_bridge_load").put("partMtime", partMtime)
            .put("targetMtimeUnchanged", existing.lastModified() == existingMtime))
    }
    @Test fun atomicCollisionSequenceUsesKernelEexistAndRetriesSamePart() {
        val spy = RecordingNativePublisher()
        withPublisherMigration(spy) { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            out.write("doc.txt", "existing-A", 50L)
            out.write("doc (2).txt", "existing-B", 51L)
            val src = go.write("doc.txt", "new-source", 77L)
            val sha = sha256File(src)
            val mtime = src.lastModified()

            val batch = migration().runBatch()
            assertEquals(1, batch.copied)
            assertEquals(0, batch.failed)
            assertEquals(listOf("doc.txt", "doc (2).txt", "doc (3).txt"), spy.candidates)
            assertEquals(3, spy.partKeys.size)
            assertTrue("all retries must reuse the same .part inode", spy.partKeys.toSet().size == 1)
            assertEquals("existing-A", File(out, "doc.txt").readText())
            assertEquals("existing-B", File(out, "doc (2).txt").readText())
            assertEquals("new-source", File(out, "doc (3).txt").readText())
            assertSourceUnchanged(src, "new-source".toByteArray(), mtime, sha)
            assertEquals("Download/知川助手/doc (3).txt", DownloadLedger(ledger).load()["Download/DSH-Go/doc.txt"]?.targetPath)
            assertTrue(out.listFiles()!!.none { it.name.endsWith(".part") })
        }
    }

    private inner class RecordingNativePublisher(
        private val delegate: AtomicNoReplacePublisher = NativeRenameNoReplacePublisher(),
        private val onCall: ((Int) -> Unit)? = null,
    ) : AtomicNoReplacePublisher {
        val candidates = java.util.Collections.synchronizedList(mutableListOf<String>())
        val partKeys = java.util.Collections.synchronizedList(mutableListOf<Any?>())
        val calls = AtomicInteger(0)
        override fun publish(part: File, targetDir: File, targetName: String, expectedSize: Long, expectedSha256: String): AtomicPublishResult {
            val n = calls.incrementAndGet()
            candidates += targetName
            partKeys += fileKey(part)
            onCall?.invoke(n)
            return delegate.publish(part, targetDir, targetName, expectedSize, expectedSha256)
        }
    }

    @Test fun twoMigrationInstancesConcurrentSameNameLoserRetriesWithoutOverwrite() {
        // Both instances race on the very first publish call of the same candidate name, using real native rename.
        val barrier = CyclicBarrier(2)
        val pub1 = RecordingNativePublisher(onCall = { n -> if (n == 1) barrier.await(10, TimeUnit.SECONDS) })
        val pub2 = RecordingNativePublisher(onCall = { n -> if (n == 1) barrier.await(10, TimeUnit.SECONDS) })
        withPublisherMigration(pub1) { root, ledger1, _ ->
            val ledger2 = File(ledger1.parentFile, "downloads-second.json")
            val mig1 = DownloadMigration(root, ledger1, nowMillis = { 1_700_000_000_000L }, publisher = pub1)
            val mig2 = DownloadMigration(root, ledger2, nowMillis = { 1_700_000_000_000L }, publisher = pub2)
            val go = root.download("DSH-Go")
            go.write("shared.txt", "shared-payload", 100L)
            val results = arrayOfNulls<MigrationBatch>(2)
            val t1 = Thread { results[0] = mig1.runBatch() }
            val t2 = Thread { results[1] = mig2.runBatch() }
            t1.start(); t2.start()
            t1.join(30_000); t2.join(30_000)
            assertNotNull(results[0]); assertNotNull(results[1])
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val visible = out.listFiles()!!.filter { it.isFile && it.name.startsWith("shared") }.sortedBy { it.name }
            // At least one atomic winner published shared.txt; no pre-existing target was overwritten.
            assertTrue(visible.any { it.name == "shared.txt" && it.readText() == "shared-payload" })
            for (f in visible) assertEquals("shared-payload", f.readText())
            assertEquals("shared-payload", File(go, "shared.txt").readText())
            assertTrue(File(go, "shared.txt").isFile)
            // Ledger files never mark an unverified/missing target as copied with wrong bytes.
            for (l in listOf(ledger1, ledger2)) {
                for (entry in DownloadLedger(l).load().values) {
                    if (entry.migrationStatus == "copied") assertTrue(File(root, entry.targetPath).readText() == "shared-payload")
                }
            }
        }
    }

    @Test fun nonEexistErrnoMatrixFailsClosedOnceWithoutRetryAndKeepsSourceAndExistingTarget() {
        val errors = listOf(
            Triple(22, "EINVAL", "renameat2_noreplace"),
            Triple(38, "ENOSYS", "renameat2_noreplace"),
            Triple(1, "EPERM", "renameat2_noreplace"),
            Triple(13, "EACCES", "renameat2_noreplace"),
            Triple(18, "EXDEV", "renameat2_noreplace"),
            Triple(95, "EOPNOTSUPP", "renameat2_noreplace"),
            Triple(5, "EIO", "fsync_source"),
            Triple(25, "ENOTTY", "renameat2_noreplace"),
            Triple(14, "EFAULT", "renameat2_noreplace"),
            Triple(116, "ESTALE", "renameat2_noreplace"),
            Triple(133, "UNKNOWN_133", "unknown_native_stage"),
            Triple(-1, "BRIDGE_LOAD_FAILURE", "native_bridge_load"),
            Triple(-1, "BRIDGE_CALL_FAILURE", "native_bridge_call"),
        )
        for ((errno, name, stage) in errors) {
            var callCount = 0
            val fake = AtomicNoReplacePublisher { _, _, _, _, _ ->
                callCount++
                AtomicPublishResult(errno, name, stage, false, "injected")
            }
            withPublisherMigration(fake) { root, ledger, migration ->
                val go = root.download("DSH-Go")
                val out = root.download(DownloadOutputs.NEW_SUBDIR)
                val existing = out.write("fixed.txt", "pre-existing-winner", 999L)
                val existingSha = sha256File(existing)
                val src = go.write("fixed.txt", "source-data", 777L)
                val sha = sha256File(src)

                val batch = migration().runBatch()
                assertEquals("errno=$errno stage=$stage should fail once", 1, batch.failed)
                assertEquals(0, batch.copied)
                assertEquals("errno=$errno stage=$stage must not be retried", 1, callCount)
                assertSourceUnchanged(src, "source-data".toByteArray(), 777L, sha)
                assertEquals("pre-existing-winner", existing.readText())
                assertEquals(existingSha, sha256File(existing))
                assertEquals(999L, existing.lastModified())
                assertFalse(File(out, "fixed (2).txt").exists())

                val part = assertPartRetained(out, "source-data".toByteArray(), sha)
                val partMtime = part.lastModified()
                assertJournalSingleRecordFor(root, ledger, part, PendingPartJournal.STATUS_PUBLISH_FAILED)
                val entry = DownloadLedger(ledger).load()["Download/DSH-Go/fixed.txt"]
                assertEquals("failed", entry?.migrationStatus)
                val errText = entry?.lastError.orEmpty()
                assertTrue("lastError must preserve errno/stage: $errText", errText.contains("errno=$errno($name)") && errText.contains(stage))
                assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/fixed.txt") })
                assertEquals(partMtime, part.lastModified())
                recordFailureEvidence("errno_matrix_${errno}_${name}_${stage}", root, ledger, src, out, existing, org.json.JSONObject()
                    .put("errno", errno).put("errnoName", name).put("stage", stage)
                    .put("callCount", callCount).put("partMtime", partMtime).put("targetMtime", existing.lastModified()))
            }
        }
    }
    @Test fun eexistThenSuccessRetriesSamePartAndCopiesOnlyOnce() {
        var calls = 0
        val real = NativeRenameNoReplacePublisher()
        val injected = AtomicNoReplacePublisher { part, dir, name, size, sha ->
            calls++
            if (calls <= 2) AtomicPublishResult(17, "EEXIST", "renameat2_noreplace", false, "synthetic race loser")
            else real.publish(part, dir, name, size, sha)
        }
        withPublisherMigration(injected) { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            out.write("item.txt", "competitor", 10L)
            val src = go.write("item.txt", "mine", 11L)
            val batch = migration().runBatch()
            assertEquals(1, batch.copied)
            assertEquals(3, calls)
            assertEquals("competitor", File(out, "item.txt").readText())
            assertEquals("mine", File(out, "item (3).txt").readText())
            assertEquals("mine", src.readText())
            assertTrue(DownloadLedger(ledger).load().values.single().migrationStatus == "copied")
        }
    }

    @Test fun directoryFsyncFailureAfterRealRenameRetainsTargetAndSourceAndRecovers() {
        val real = NativeRenameNoReplacePublisher()
        // Performs the REAL renameat2 on disk, then simulates a post-rename directory fsync failure report.
        val postPublishFsSyncFail = AtomicNoReplacePublisher { part, dir, name, size, sha ->
            val r = real.publish(part, dir, name, size, sha)
            if (!r.ok) r else AtomicPublishResult(5, "EIO", "fsync_directory_post_publish", true, "simulated post-publish fsync failure")
        }
        withPublisherMigration(postPublishFsSyncFail) { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val src = go.write("doc.txt", "durable-payload", 555L)
            val sha = sha256File(src)
            val batch = migration().runBatch()
            assertEquals(1, batch.failed)
            assertEquals(0, batch.copied)
            val published = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}/doc.txt")
            assertTrue("published target must not be deleted to fake rollback", published.isFile)
            assertEquals("durable-payload", published.readText())
            assertEquals(sha, sha256File(published))
            val publishedMtime = published.lastModified()
            assertSourceUnchanged(src, "durable-payload".toByteArray(), 555L, sha)
            val outDir = published.parentFile!!
            assertTrue("after real rename, .part path no longer exists at original name",
                outDir.listFiles()!!.none { it.name.endsWith(".part") })
            val journal = PendingPartJournal.forLedger(root, ledger)
            val snap = journal.load()
            assertTrue(snap.valid)
            assertEquals(1, snap.records.size)
            assertEquals(PendingPartJournal.STATUS_PUBLISH_UNCERTAIN, snap.records.values.single().status)
            assertTrue(snap.records.values.single().relativePath.endsWith(".part"))
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/doc.txt"]
            assertEquals("failed", entry?.migrationStatus)
            assertTrue(entry?.lastError.orEmpty().contains("fsync_directory_post_publish"))
            assertTrue(entry?.lastError.orEmpty().contains("_target_retained"))
            // Ledger evidence incomplete -> legacy source must remain visible in listOutputs.
            assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/doc.txt") })
            assertEquals(publishedMtime, published.lastModified())
            recordFailureEvidence("post_publish_directory_fsync_uncertain_at_failure", root, ledger, src, outDir, published, org.json.JSONObject()
                .put("errno", 5).put("stage", "fsync_directory_post_publish").put("renamed", true)
                .put("publishedMtime", publishedMtime).put("snapshotMoment", "immediately_after_failure_before_reconcile"))

            // Restart/next round with a fresh default migration: reconciles via skippedSame, no duplicate target.
            val fresh = DownloadMigration(root, ledger, nowMillis = { 1_700_000_100_000L })
            val second = fresh.runBatch()
            assertEquals(0, second.copied)
            assertEquals(1, second.skippedSame)
            assertEquals(0, second.failed)
            val outFiles = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}").listFiles()!!.filter { it.name == "doc.txt" }
            assertEquals(1, outFiles.size)
            assertEquals("durable-payload", outFiles[0].readText())
            assertEquals(publishedMtime, outFiles[0].lastModified())
            assertSourceUnchanged(src, "durable-payload".toByteArray(), 555L, sha)
            assertTrue(fresh.listOutputs(3).none { (it["path"] as String).endsWith("/DSH-Go/doc.txt") })
            // .part is already absent (renamed); metadata cleanup drops journal record without touching target.
            fresh.cleanupStalePartFiles()
            assertTrue(journal.load().records.isEmpty())
            assertEquals(publishedMtime, published.lastModified())
            assertEquals(sha, sha256File(published))
            recordFailureEvidence("post_publish_directory_fsync_uncertain", root, ledger, src, outDir, published, org.json.JSONObject()
                .put("errno", 5).put("stage", "fsync_directory_post_publish").put("renamed", true)
                .put("publishedMtime", publishedMtime).put("uncertainJournalStatus", PendingPartJournal.STATUS_PUBLISH_UNCERTAIN))
        }
    }
    @Test fun ledgerSaveFailureAfterRealPublishKeepsTargetSourceAndListShowsLegacyUntilRecovered() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val privateDir = File(base, "private").apply { mkdirs() }
            val ledgerFile = File(privateDir, "downloads.json")
            // Non-empty directory at ledger path makes both ATOMIC_MOVE replace and delete fallback fail,
            // while the private directory (and ownership journal file) remains writable.
            ledgerFile.mkdirs()
            File(ledgerFile, "blocker").writeText("keep")
            val go = root.download("DSH-Go")
            val src = go.write("a.txt", "A-payload", 1000L)
            val sha = sha256File(src)

            val mig1 = DownloadMigration(root, ledgerFile, nowMillis = { 1_700_000_000_000L })
            val first = mig1.runBatch()
            assertEquals(1, first.copied)
            assertEquals(0, first.failed)
            assertTrue(ledgerFile.isDirectory)
            assertTrue(DownloadLedger(ledgerFile).load().isEmpty())
            val published = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}/a.txt")
            assertTrue(published.isFile)
            assertEquals("A-payload", published.readText())
            assertEquals(sha, sha256File(published))
            val publishedMtime = published.lastModified()
            assertSourceUnchanged(src, "A-payload".toByteArray(), 1000L, sha)
            assertTrue(published.parentFile!!.listFiles()!!.none { it.name.endsWith(".part") })
            assertTrue(PendingPartJournal.forLedger(root, ledgerFile).load().records.isEmpty())
            // New reader with no ledger evidence still lists the legacy source.
            assertTrue(mig1.listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/a.txt") })

            // Remove the blocker and run a fresh migration round: must not overwrite target or delete source.
            assertTrue(File(ledgerFile, "blocker").delete())
            assertTrue(ledgerFile.delete())
            val mig2 = DownloadMigration(root, ledgerFile, nowMillis = { 1_700_000_100_000L })
            val second = mig2.runBatch()
            assertEquals(0, second.copied)
            assertEquals(1, second.skippedSame)
            assertEquals("A-payload", published.readText())
            assertEquals(sha, sha256File(published))
            assertEquals(publishedMtime, published.lastModified())
            assertSourceUnchanged(src, "A-payload".toByteArray(), 1000L, sha)
            assertFalse(mig2.listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/a.txt") })
            recordFailureEvidence("ledger_save_failure_after_publish", root, ledgerFile, src, published.parentFile!!, published,
                org.json.JSONObject().put("publishedMtime", publishedMtime)
                    .put("ledgerStateAfterRecovery", if (ledgerFile.isFile) "saved_file" else "other"))
        }
    }
    @Test fun stalePartCleanupKeepsForeignSymlinkAndFreshParts() = withRoot { root, ledger, migration ->
        root.download("DSH-Go")
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val now = 1_700_000_000_000L
        val journal = PendingPartJournal.forLedger(root, ledger)
        val oldTime = now - DownloadOutputs.PART_TTL_MS - 10_000L

        val staleOwned = File(out, "${DownloadOutputs.PART_PREFIX}stale${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("stale"); setLastModified(oldTime)
        }
        val staleOwnedId = readPartFileIdentity(staleOwned)!!
        journal.put(OwnedPartRecord("00000000-0000-4000-8000-000000000001", staleOwned.relativeTo(root).path.replace(File.separatorChar, '/'), oldTime, PendingPartJournal.STATUS_READY, staleOwnedId.deviceId, staleOwnedId.inode))

        val ownedFresh = File(out, "${DownloadOutputs.PART_PREFIX}freshowned${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("fresh-owned"); setLastModified(now - 1000L)
        }
        val ownedFreshId = readPartFileIdentity(ownedFresh)!!
        journal.put(OwnedPartRecord("00000000-0000-4000-8000-000000000002", ownedFresh.relativeTo(root).path.replace(File.separatorChar, '/'), now - 1000L, PendingPartJournal.STATUS_READY, ownedFreshId.deviceId, ownedFreshId.inode))

        val foreignStale = File(out, "${DownloadOutputs.PART_PREFIX}foreignstale${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("foreign-stale"); setLastModified(oldTime)
        }
        val foreignStaleSha = sha256File(foreignStale)
        val foreignFresh = File(out, "${DownloadOutputs.PART_PREFIX}foreign${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("foreign"); setLastModified(now - 1000L)
        }
        val unrelated = File(out, "user-important.part").apply {
            writeText("user"); setLastModified(1L)
        }
        val outsideTarget = File(root, "outside-keep.txt").apply { writeText("outside") }
        val partLink = File(out, "${DownloadOutputs.PART_PREFIX}link${DownloadOutputs.PART_SUFFIX}")
        Files.createSymbolicLink(partLink.toPath(), outsideTarget.toPath())

        migration().cleanupStalePartFiles()
        migration().runBatch()

        assertFalse("journal-proven expired owned part cleaned", staleOwned.exists())
        assertTrue("fresh owned part preserved", ownedFresh.isFile)
        assertEquals("fresh-owned", ownedFresh.readText())
        assertTrue("stale foreign same-prefix part WITHOUT journal record must never be deleted", foreignStale.isFile)
        assertEquals("foreign-stale", foreignStale.readText())
        assertEquals(foreignStaleSha, sha256File(foreignStale))
        assertEquals(oldTime, foreignStale.lastModified())
        assertTrue("fresh foreign part preserved", foreignFresh.isFile)
        assertEquals("foreign", foreignFresh.readText())
        assertTrue("non-journal .part name preserved", unrelated.isFile)
        assertTrue("part symlink itself untouched", Files.isSymbolicLink(partLink.toPath()))
        assertEquals("outside", outsideTarget.readText())
        assertEquals(1, journal.load().records.size)
        assertTrue(journal.load().records.values.single().relativePath.endsWith("freshowned${DownloadOutputs.PART_SUFFIX}"))
    }
    @Test fun alwaysEexistStopsAt1000AttemptsWithoutFallbackMove() {
        val attempts = AtomicInteger(0)
        val fake = AtomicNoReplacePublisher { _, _, _, _, _ ->
            attempts.incrementAndGet()
            AtomicPublishResult(17, "EEXIST", "renameat2_noreplace", false, "busy name")
        }
        withPublisherMigration(fake) { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val existing = out.write("hot.txt", "untouched", 10L)
            val existingSha = sha256File(existing)
            val src = go.write("hot.txt", "legacy", 20L)
            val sha = sha256File(src)
            val batch = migration().runBatch()
            assertEquals(0, batch.copied)
            assertEquals(1, batch.failed)
            assertEquals(DownloadOutputs.MAX_PUBLISH_ATTEMPTS, attempts.get())
            assertEquals(1000, attempts.get())
            assertEquals("untouched", existing.readText())
            assertEquals(existingSha, sha256File(existing))
            assertEquals(10L, existing.lastModified())
            assertFalse(File(out, "hot (2).txt").exists())
            assertFalse(File(out, "hot (1001).txt").exists())
            assertSourceUnchanged(src, "legacy".toByteArray(), 20L, sha)
            val part = assertPartRetained(out, "legacy".toByteArray(), sha)
            val partMtime = part.lastModified()
            assertJournalSingleRecordFor(root, ledger, part, PendingPartJournal.STATUS_PUBLISH_FAILED)
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/hot.txt"]
            assertEquals("failed", entry?.migrationStatus)
            assertTrue(entry?.lastError.orEmpty().contains("too_many_atomic_collisions:1000"))
            assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/hot.txt") })
            assertEquals(partMtime, part.lastModified())
            recordFailureEvidence("eexist_1000_exhausted", root, ledger, src, out, existing, org.json.JSONObject()
                .put("errno", 17).put("attempts", attempts.get()).put("partMtime", partMtime)
                .put("targetMtime", existing.lastModified()))
        }
    }
    @Test fun publicPublishPathHasNoPlainMoveLinkReplaceOrExistsNamePrecheck() {
        // Locate DownloadMigration.kt relative to module working directory or its parents.
        val relCandidates = listOf(
            "src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt",
            "app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt",
            "android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt",
            "app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt",
        )
        var cur: File? = File(System.getProperty("user.dir")).canonicalFile
        var sourceFile: File? = null
        while (cur != null && sourceFile == null) {
            sourceFile = relCandidates.map { File(cur, it) }.firstOrNull { it.isFile }
            cur = cur.parentFile
        }
        assertNotNull("DownloadMigration.kt must be locatable for static source guard", sourceFile)
        val text = sourceFile!!.readText(Charsets.UTF_8)
        val start = text.indexOf("private fun migrateOne(")
        val end = text.indexOf("/** Output list from the new and both legacy folders", start)
        assertTrue(start >= 0 && end > start)
        val publishBody = text.substring(start, end)
        for (forbidden in listOf("Files.move", "renameTo", "createLink", "link(", "REPLACE_EXISTING", "ATOMIC_MOVE", "uniqueName", ".exists()", "copy-then-expose")) {
            assertFalse("public publish body must not contain $forbidden", publishBody.contains(forbidden))
        }
        assertTrue(publishBody.contains("publisher.publish("))
        assertTrue(text.contains("private val publisher: AtomicNoReplacePublisher = NativeRenameNoReplacePublisher()"))

        // Default constructor really wires NativeRenameNoReplacePublisher (verified behaviorally too).
        withTempDir { dir ->
            val m = DownloadMigration(File(dir, "r"), File(dir, "l.json"))
            val f = DownloadMigration::class.java.getDeclaredField("publisher").apply { isAccessible = true }
            assertTrue(f.get(m) is NativeRenameNoReplacePublisher)
        }
    }


    // -------------------------------------------------------------------------
    // ZA-B1-IMPLEMENT-001-FIX-001: owned-part lifecycle, journal and strict EEXIST tests
    // -------------------------------------------------------------------------

    private fun jsonFileSnapshot(file: File): org.json.JSONObject {
        val exists = Files.exists(file.toPath(), LinkOption.NOFOLLOW_LINKS)
        val obj = org.json.JSONObject()
            .put("path", file.absolutePath)
            .put("exists", exists)
            .put("isSymlink", Files.isSymbolicLink(file.toPath()))
        val identity = if (exists && isRealRegular(file)) readPartFileIdentity(file) else null
        obj.put("deviceId", identity?.deviceId ?: org.json.JSONObject.NULL)
        obj.put("inode", identity?.inode ?: org.json.JSONObject.NULL)
        if (exists && isRealRegular(file)) {
            val bytes = file.readBytes()
            obj.put("size", bytes.size)
            obj.put("sha256", sha256Hex(bytes))
            obj.put("mtime", file.lastModified())
            obj.put("bytesBase64", java.util.Base64.getEncoder().encodeToString(bytes))
        }
        return obj
    }

    private fun isRealRegular(file: File): Boolean =
        Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(file.toPath())

    @Synchronized
    private fun recordFailureEvidence(
        scenario: String,
        root: File,
        ledger: File,
        source: File,
        partDir: File,
        target: File,
        extra: org.json.JSONObject = org.json.JSONObject(),
    ) {
        val dir = File(System.getProperty("za.fix001.evidenceDir") ?: "build/za-b1-fix001-evidence").apply { mkdirs() }
        val safeName = scenario.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val partFiles = partDir.listFiles().orEmpty()
            .filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) }
            .sortedBy { it.name }
        val partsArr = org.json.JSONArray()
        partFiles.forEach { partsArr.put(jsonFileSnapshot(it)) }
        val journal = PendingPartJournal.forLedger(root, ledger)
        val journalFile = journal.journalFileForInspection()
        val snap = journal.load()
        val recArr = org.json.JSONArray()
        snap.records.values.sortedBy { it.id }.forEach { recArr.put(it.toJson()) }
        val payload = org.json.JSONObject()
            .put("scenario", scenario)
            .put("source", jsonFileSnapshot(source))
            .put("parts", partsArr)
            .put("partCount", partFiles.size)
            .put("target", jsonFileSnapshot(target))
            .put("ownershipJournal", org.json.JSONObject()
                .put("file", journalFile.absolutePath)
                .put("exists", journalFile.isFile)
                .put("valid", snap.valid)
                .put("error", snap.error ?: org.json.JSONObject.NULL)
                .put("records", recArr)
                .put("rawJson", if (journalFile.isFile && !Files.isSymbolicLink(journalFile.toPath())) journalFile.readText(Charsets.UTF_8) else org.json.JSONObject.NULL))
            .put("ledgerEntries", org.json.JSONArray().apply {
                DownloadLedger(ledger).load().values.forEach { put(it.toJson()) }
            })
            .put("extra", extra)
        File(dir, "$safeName.json").writeText(payload.toString(2), Charsets.UTF_8)
    }

    private fun assertPartRetained(out: File, expectedBytes: ByteArray, expectedSha: String): File {
        val parts = out.listFiles()!!.filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) }
        assertEquals("exactly one owned .part must be retained in $out", 1, parts.size)
        val part = parts[0]
        assertTrue(isRealRegular(part))
        assertArrayEquals("retained .part bytes must equal source bytes", expectedBytes, part.readBytes())
        assertEquals("retained .part SHA-256 must match source", expectedSha, sha256File(part))
        return part
    }

    private fun assertJournalSingleRecordFor(root: File, ledger: File, part: File, expectedStatus: String): OwnedPartRecord {
        val snap = PendingPartJournal.forLedger(root, ledger).load()
        assertTrue("ownership journal must be valid", snap.valid)
        assertEquals(1, snap.records.size)
        val rec = snap.records.values.single()
        assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}/${part.name}", rec.relativePath)
        assertEquals(expectedStatus, rec.status)
        assertTrue(rec.createdAt > 0L)
        assertTrue(rec.id.length >= 16)
        return rec
    }

    @Test fun eexistOutsideRenameStageOrRenamedTrueNeverRetries() {
        val nonRenameStages = listOf(
            Triple(17, "EEXIST", "validate_target_name"),
            Triple(17, "EEXIST", "fsync_source"),
            Triple(17, "EEXIST", "native_bridge_call"),
            Triple(17, "EEXIST", "precheck_same_directory"),
            Triple(17, "EEXIST", "renameat2_noreplace_renamed_flag_true"),
        )
        for ((errno, name, stageLabel) in nonRenameStages) {
            var calls = 0
            val isRenamedFlagCase = stageLabel == "renameat2_noreplace_renamed_flag_true"
            val stage = if (isRenamedFlagCase) "renameat2_noreplace" else stageLabel
            val renamedFlag = isRenamedFlagCase
            val fake = AtomicNoReplacePublisher { _, _, _, _, _ ->
                calls++
                AtomicPublishResult(errno, name, stage, renamedFlag, "injected EEXIST outside retry contract")
            }
            withPublisherMigration(fake) { root, ledger, migration ->
                val go = root.download("DSH-Go")
                val out = root.download(DownloadOutputs.NEW_SUBDIR)
                val existing = out.write("doc.txt", "winner-bytes", 888L)
                val existingSha = sha256File(existing)
                val src = go.write("doc.txt", "my-source", 666L)
                val sha = sha256File(src)
                val batch = migration().runBatch()
                assertEquals(1, batch.failed)
                assertEquals(0, batch.copied)
                assertEquals("EEXIST at stage=$stage renamed=$renamedFlag must not retry", 1, calls)
                assertSourceUnchanged(src, "my-source".toByteArray(), 666L, sha)
                assertEquals("winner-bytes", existing.readText())
                assertEquals(existingSha, sha256File(existing))
                assertEquals(888L, existing.lastModified())
                val part = assertPartRetained(out, "my-source".toByteArray(), sha)
                val partMtime = part.lastModified()
                val expectedStatus = if (renamedFlag) PendingPartJournal.STATUS_PUBLISH_UNCERTAIN else PendingPartJournal.STATUS_PUBLISH_FAILED
                assertJournalSingleRecordFor(root, ledger, part, expectedStatus)
                assertEquals(partMtime, part.lastModified())
                recordFailureEvidence("eexist_non_retry_${stageLabel}", root, ledger, src, out, existing, org.json.JSONObject()
                    .put("errno", 17).put("stage", stage).put("renamed", renamedFlag).put("callCount", calls)
                    .put("partMtime", partMtime).put("targetMtime", existing.lastModified()))
            }
        }

        // Real rename already happened (renamed=true), and post-publish stage reports EEXIST: still never retry or delete target.
        val real = NativeRenameNoReplacePublisher()
        var realCalls = 0
        val afterRenameEexist = AtomicNoReplacePublisher { part, dir, name, size, sha ->
            realCalls++
            val r = real.publish(part, dir, name, size, sha)
            if (!r.ok) r else AtomicPublishResult(17, "EEXIST", "fsync_directory_post_publish", true, "post-rename EEXIST report")
        }
        withPublisherMigration(afterRenameEexist) { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val src = go.write("renamed.txt", "published-bytes", 777L)
            val sha = sha256File(src)
            val batch = migration().runBatch()
            assertEquals(1, batch.failed)
            assertEquals(1, realCalls)
            val published = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}/renamed.txt")
            assertTrue(published.isFile)
            assertArrayEquals("published-bytes".toByteArray(), published.readBytes())
            assertEquals(sha, sha256File(published))
            val publishedMtime = published.lastModified()
            assertSourceUnchanged(src, "published-bytes".toByteArray(), 777L, sha)
            assertTrue(published.parentFile!!.listFiles()!!.none { it.name.endsWith(".part") })
            val journalRecord = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(PendingPartJournal.STATUS_PUBLISH_UNCERTAIN, journalRecord.status)
            recordFailureEvidence("eexist_post_publish_fsync_stage_renamed_true", root, ledger, src, published.parentFile!!, published,
                org.json.JSONObject().put("errno", 17).put("stage", "fsync_directory_post_publish").put("renamed", true)
                    .put("callCount", realCalls).put("publishedMtime", publishedMtime))
        }
    }

    @Test fun restartRecoversRetainedPartByOwnershipJournalAndReusesSameInode() {
        var failCalls = 0
        val failPublisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
            failCalls++
            AtomicPublishResult(5, "EIO", "renameat2_noreplace", false, "injected transient failure")
        }
        val baseNow = 1_700_000_000_000L
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/access-migration/downloads.json")
            val go = root.download("DSH-Go")
            val src = go.write("recover.txt", "recover-payload-bytes", 333L)
            val sha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)

            val mig1 = DownloadMigration(root, ledger, nowMillis = { baseNow }, publisher = failPublisher)
            val b1 = mig1.runBatch()
            assertEquals(1, b1.failed)
            assertEquals(1, failCalls)
            val partBefore = assertPartRetained(out, "recover-payload-bytes".toByteArray(), sha)
            val partKeyBefore = fileKey(partBefore)
            val partMtimeBefore = partBefore.lastModified()
            assertJournalSingleRecordFor(root, ledger, partBefore, PendingPartJournal.STATUS_PUBLISH_FAILED)
            recordFailureEvidence("restart_recovery_phase1_failure_retains_part", root, ledger, src, out, File(out, "recover.txt"),
                org.json.JSONObject().put("partKey", partKeyBefore.toString()).put("partMtime", partMtimeBefore))

            // Simulate process restart: brand-new DownloadMigration instance, later clock (still inside TTL).
            val retriedNames = java.util.Collections.synchronizedList(mutableListOf<String>())
            val realPub = NativeRenameNoReplacePublisher()
            val retryPub = AtomicNoReplacePublisher { part, dir, name, size, s ->
                retriedNames += part.name
                // Before invoking syscall, ownership journal on disk must already reference this part.
                val snapAtCall = PendingPartJournal.forLedger(root, ledger).load()
                assertTrue(snapAtCall.valid && snapAtCall.records.values.any { it.relativePath.endsWith(part.name) })
                realPub.publish(part, dir, name, size, s)
            }
            val mig2 = DownloadMigration(root, ledger, nowMillis = { baseNow + 60_000L }, publisher = retryPub)
            mig2.cleanupStalePartFiles()
            assertTrue("non-expired owned part must survive restart TTL pass", partBefore.isFile)
            val b2 = mig2.runBatch()
            assertEquals(1, b2.copied)
            assertEquals(0, b2.failed)
            assertEquals(1, retriedNames.size)
            assertEquals("restart must recover and reuse the SAME .part file", partBefore.name, retriedNames.single())
            val published = File(out, "recover.txt")
            assertTrue(published.isFile)
            assertEquals("same inode proves original .part was published, not rewritten", partKeyBefore, fileKey(published))
            assertArrayEquals("recover-payload-bytes".toByteArray(), published.readBytes())
            assertEquals(sha, sha256File(published))
            assertSourceUnchanged(src, "recover-payload-bytes".toByteArray(), 333L, sha)
            assertFalse("original .part path must be gone after rename", Files.exists(partBefore.toPath(), LinkOption.NOFOLLOW_LINKS))
            assertTrue("ownership record must be removed only after confirming .part is gone",
                PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            recordFailureEvidence("restart_recovery_phase2_recovered_success", root, ledger, src, out, published,
                org.json.JSONObject().put("reusedPartName", retriedNames.single()).put("sameInode", true)
                    .put("publishedMtime", published.lastModified()).put("journalRecordsAfter", 0))
        }
    }

    @Test fun corruptMissingOrUnsafeOwnershipJournalFailsClosedAndDeletesNothing() {
        // Case A: corrupt journal JSON -> zero deletion and runBatch refuses to create new .part.
        withRoot { root, ledger, migration ->
            val go = root.download("DSH-Go")
            val src = go.write("doc.txt", "source-safe", 111L)
            val sha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val stale = File(out, "${DownloadOutputs.PART_PREFIX}corruptcase${DownloadOutputs.PART_SUFFIX}").apply {
                writeText("uncertain-part"); setLastModified(1L)
            }
            val staleSha = sha256File(stale)
            val journalFile = PendingPartJournal.journalFileFor(ledger)
            journalFile.parentFile!!.mkdirs()
            journalFile.writeText("{corrupt-json", Charsets.UTF_8)
            val journalMtime = journalFile.lastModified()

            migration().cleanupStalePartFiles()
            assertTrue(stale.isFile)
            assertEquals("uncertain-part", stale.readText())
            assertEquals(staleSha, sha256File(stale))
            assertEquals(1L, stale.lastModified())
            val batch = migration().runBatch()
            assertEquals(0, batch.copied)
            assertEquals(1, batch.failed)
            assertSourceUnchanged(src, "source-safe".toByteArray(), 111L, sha)
            assertEquals(1, out.listFiles()!!.count { it.name.endsWith(".part") })
            assertEquals(staleSha, sha256File(stale))
            assertEquals(1L, stale.lastModified())
            assertEquals(journalMtime, journalFile.lastModified())
            assertEquals("{corrupt-json", journalFile.readText(Charsets.UTF_8))
            assertEquals("ownership_journal_invalid", DownloadLedger(ledger).load()["Download/DSH-Go/doc.txt"]?.lastError)
            recordFailureEvidence("corrupt_journal_fail_closed", root, ledger, src, out, File(out, "doc.txt"),
                org.json.JSONObject().put("journalRaw", journalFile.readText()).put("deletionsCount", 0))
        }

        // Case B: missing journal file -> stale same-prefix .part files are NOT inferred as ours and survive.
        withRoot { root, ledger, migration ->
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val prefixFile = File(out, "${DownloadOutputs.PART_PREFIX}nojournal${DownloadOutputs.PART_SUFFIX}").apply {
                writeText("no-journal-proof"); setLastModified(1L)
            }
            assertFalse(PendingPartJournal.journalFileFor(ledger).exists())
            migration().cleanupStalePartFiles()
            assertTrue(prefixFile.isFile)
            assertEquals("no-journal-proof", prefixFile.readText())
            assertEquals(1L, prefixFile.lastModified())
        }

        // Case C: valid JSON syntax but unsafe relativePath (escape / wrong subtree) -> whole journal invalid, zero deletion.
        for (badPath in listOf(
            "Download/${DownloadOutputs.NEW_SUBDIR}/../escape.part",
            "Download/DSH-Go/victim.part",
            "/Download/${DownloadOutputs.NEW_SUBDIR}/abs.part",
        )) {
            withRoot { root, ledger, _ ->
                val migration = DownloadMigration(root, ledger, nowMillis = { 1_700_000_000_000L })
                val out = root.download(DownloadOutputs.NEW_SUBDIR)
                val realPart = File(out, "${DownloadOutputs.PART_PREFIX}validname${DownloadOutputs.PART_SUFFIX}").apply {
                    writeText("real-part-bytes"); setLastModified(1L)
                }
                val outsideFile = root.download("DSH-Go").write("victim.part", "victim-bytes", 1L)
                val outsideSha = sha256File(outsideFile)
                val recJson = org.json.JSONObject()
                    .put("id", "00000000-0000-4000-8000-00000000c001")
                    .put("relativePath", badPath)
                    .put("createdAt", 1L)
                    .put("status", "ready")
                val raw = org.json.JSONObject().put("version", 1).put("entries", org.json.JSONArray().put(recJson)).toString()
                val jf = PendingPartJournal.journalFileFor(ledger)
                jf.parentFile!!.mkdirs()
                jf.writeText(raw)
                assertFalse(PendingPartJournal.forLedger(root, ledger).load().valid)
                migration.cleanupStalePartFiles()
                assertTrue(realPart.isFile && realPart.readText() == "real-part-bytes")
                assertTrue(outsideFile.isFile && sha256File(outsideFile) == outsideSha)
                assertEquals(raw, jf.readText())
                recordFailureEvidence("unsafe_journal_path_${badPath.hashCode().toString().replace("-", "n")}", root, ledger,
                    outsideFile, out, outsideFile, org.json.JSONObject().put("badPath", badPath).put("deletionsCount", 0))
            }
        }

        // Case D: lexical path looks inside NEW_SUBDIR but parent directory component is a symlink -> physical check rejects.
        withRoot { root, ledger, migration ->
            val outsideDir = File(root, "outside-real-dir").apply { mkdirs() }
            val outsidePart = File(outsideDir, "${DownloadOutputs.PART_PREFIX}throughlink${DownloadOutputs.PART_SUFFIX}").apply {
                writeText("outside-part-content"); setLastModified(1L)
            }
            val outsideSha = sha256File(outsidePart)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            Files.createSymbolicLink(File(out, "sub").toPath(), outsideDir.toPath())
            val rel = "Download/${DownloadOutputs.NEW_SUBDIR}/sub/${outsidePart.name}"
            val recJson = org.json.JSONObject()
                .put("id", "00000000-0000-4000-8000-00000000d001")
                .put("relativePath", rel)
                .put("createdAt", 1L)
                .put("status", "ready")
            val jf = PendingPartJournal.journalFileFor(ledger)
            jf.parentFile!!.mkdirs()
            jf.writeText(org.json.JSONObject().put("version", 1).put("entries", org.json.JSONArray().put(recJson)).toString())
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().valid)
            migration().cleanupStalePartFiles()
            assertTrue("symlink parent path must never be traversed to delete", outsidePart.isFile)
            assertEquals(outsideSha, sha256File(outsidePart))
            assertEquals(1L, outsidePart.lastModified())
        }
    }

    @Test fun journalReservationPersistedBeforePartCreationAndFailureBlocksPartCreation() {
        // 1. During publish call (before native rename), journal on disk already holds this .part in ready state.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/access-migration/downloads.json")
            var checked = 0
            val real = NativeRenameNoReplacePublisher()
            val checking = AtomicNoReplacePublisher { part, dir, name, size, sha ->
                val snap = PendingPartJournal.forLedger(root, ledger).load()
                assertTrue(snap.valid)
                val rec = snap.records.values.single { it.relativePath.endsWith("/" + part.name) }
                assertEquals(PendingPartJournal.STATUS_READY, rec.status)
                assertTrue(part.isFile)
                checked++
                real.publish(part, dir, name, size, sha)
            }
            val src = root.download("DSH-Go").write("pre.txt", "persist-before-part", 42L)
            val m = DownloadMigration(root, ledger, nowMillis = { 1_700_000_000_000L }, publisher = checking)
            assertEquals(1, m.runBatch().copied)
            assertEquals(1, checked)
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            assertTrue(src.isFile)
        }

        // 2. If journal path is unusable (directory at journal file path), fail BEFORE creating any .part.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/access-migration/downloads.json")
            val jf = PendingPartJournal.journalFileFor(ledger)
            jf.mkdirs() // directory blocks atomic move of journal temp file
            val go = root.download("DSH-Go")
            val src = go.write("blocked.txt", "source-must-not-be-touched", 321L)
            val sha = sha256File(src)
            var publishCalls = 0
            val pub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                publishCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            }
            val mig = DownloadMigration(root, ledger, nowMillis = { 1_700_000_000_000L }, publisher = pub)
            val batch = mig.runBatch()
            assertEquals(1, batch.failed)
            assertEquals(0, batch.copied)
            assertEquals("publisher must never run when journal reservation failed", 0, publishCalls)
            assertSourceUnchanged(src, "source-must-not-be-touched".toByteArray(), 321L, sha)
            val out = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}")
            assertTrue(out.listFiles().orEmpty().none { it.name.endsWith(".part") })
            assertFalse(File(out, "blocked.txt").exists())
        }
    }

    // -------------------------------------------------------------------------
    // ZA-B1-IMPLEMENT-001-FIX-002: file identity, strict journal persistence,
    // EEXIST duplicate suppression and cleanup/recovery mutual exclusion
    // -------------------------------------------------------------------------

    private fun recordFix002Evidence(
        scenario: String,
        root: File,
        ledger: File,
        source: File,
        partDir: File,
        target: File,
        extra: org.json.JSONObject = org.json.JSONObject(),
    ) {
        val dir = File(System.getProperty("za.fix002.evidenceDir") ?: "build/za-b1-fix002-evidence").apply { mkdirs() }
        val safeName = scenario.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val partFiles = partDir.listFiles().orEmpty()
            .filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) }
            .sortedBy { it.name }
        val partsArr = org.json.JSONArray()
        partFiles.forEach { partsArr.put(jsonFileSnapshot(it)) }
        val journal = PendingPartJournal.forLedger(root, ledger)
        val journalFile = journal.journalFileForInspection()
        val snap = journal.load()
        val recArr = org.json.JSONArray()
        snap.records.values.sortedBy { it.id }.forEach { recArr.put(it.toJson()) }
        val payload = org.json.JSONObject()
            .put("taskId", "ZA-B1-IMPLEMENT-001-FIX-002")
            .put("scenario", scenario)
            .put("source", jsonFileSnapshot(source))
            .put("parts", partsArr)
            .put("partCount", partFiles.size)
            .put("target", jsonFileSnapshot(target))
            .put("ownershipJournal", org.json.JSONObject()
                .put("file", journalFile.absolutePath)
                .put("exists", journalFile.isFile)
                .put("valid", snap.valid)
                .put("error", snap.error ?: org.json.JSONObject.NULL)
                .put("records", recArr)
                .put("rawJson", if (journalFile.isFile && !Files.isSymbolicLink(journalFile.toPath())) journalFile.readText(Charsets.UTF_8) else org.json.JSONObject.NULL))
            .put("ledgerEntries", org.json.JSONArray().apply {
                DownloadLedger(ledger).load().values.forEach { put(it.toJson()) }
            })
            .put("extra", extra)
        File(dir, "$safeName.json").writeText(payload.toString(2), Charsets.UTF_8)
    }

    @Test fun ttlAndRecoveryRefuseToTouchReplacedFileAtRegisteredPath() {
        val baseNow = 1_700_000_000_000L
        // Sub-case A: replacement file has DIFFERENT bytes and inode.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "payload-abc", 100L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            var seedCalls = 0
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                seedCalls++
                AtomicPublishResult(5, "EIO", "renameat2_noreplace", false, "seed failure")
            }
            assertEquals(1, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
            val partPath = assertPartRetained(out, "payload-abc".toByteArray(), srcSha)
            val recBefore = assertJournalSingleRecordFor(root, ledger, partPath, PendingPartJournal.STATUS_PUBLISH_FAILED)
            val origId = readPartFileIdentity(partPath)!!
            assertEquals(origId.deviceId, recBefore.deviceId)
            assertEquals(origId.inode, recBefore.inode)

            // Allocate staging inode BEFORE unlinking old .part so inode numbers must differ.
            val staging = File(out, "staging-new-inode.tmp").apply { writeText("user-replacement-bytes"); setLastModified(baseNow) }
            assertTrue(partPath.delete())
            Files.move(staging.toPath(), partPath.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
            val replacement = File(out, partPath.name)
            val repId = readPartFileIdentity(replacement)!!
            assertNotEquals(origId.inode, repId.inode)
            val repSha = sha256File(replacement)

            val lateClock = { baseNow + DownloadOutputs.PART_TTL_MS + 500_000L }
            var mig2PubCalls = 0
            val mig2Pub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                mig2PubCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            }
            val mig2 = DownloadMigration(root, ledger, lateClock, publisher = mig2Pub)
            mig2.cleanupStalePartFiles()
            assertTrue("TTL must not delete file whose inode changed", replacement.isFile)
            assertEquals(repSha, sha256File(replacement))
            assertEquals(repId.inode, readPartFileIdentity(replacement)!!.inode)
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            val b2 = mig2.runBatch()
            assertEquals(0, b2.copied)
            assertEquals(1, b2.failed)
            assertEquals("recovery must refuse mismatched inode and never call publisher", 0, mig2PubCalls)
            assertEquals(repSha, sha256File(replacement))
            assertEquals("user-replacement-bytes", replacement.readText())
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "payload-abc".toByteArray(), 100L, srcSha)
            recordFix002Evidence("ttl_replaced_different_inode_fail_closed", root, ledger, src, out, File(out, "doc.txt"),
                org.json.JSONObject().put("journalDeviceId", recBefore.deviceId).put("journalInode", recBefore.inode)
                    .put("currentDeviceId", repId.deviceId).put("currentInode", repId.inode).put("mig2PublisherCalls", mig2PubCalls))
        }

        // Sub-case B: replacement file has IDENTICAL bytes and IDENTICAL mtime, only different inode/device.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "payload-same", 100L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                AtomicPublishResult(5, "EIO", "renameat2_noreplace", false, "seed failure")
            }
            assertEquals(1, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
            val partBefore = assertPartRetained(out, "payload-same".toByteArray(), srcSha)
            val origMtime = partBefore.lastModified()
            val origIdent = readPartFileIdentity(partBefore)!!
            val recBefore = assertJournalSingleRecordFor(root, ledger, partBefore, PendingPartJournal.STATUS_PUBLISH_FAILED)

            val staging = File(out, "staging-same-bytes.tmp").apply { writeBytes("payload-same".toByteArray()); setLastModified(origMtime) }
            assertTrue(partBefore.delete())
            Files.move(staging.toPath(), partBefore.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
            val replaced = File(out, partBefore.name)
            val newIdent = readPartFileIdentity(replaced)!!
            assertNotEquals(origIdent.inode, newIdent.inode)
            assertEquals(origMtime, replaced.lastModified())
            assertEquals(srcSha, sha256File(replaced))

            val lateClock = { baseNow + DownloadOutputs.PART_TTL_MS + 500_000L }
            var mig2PubCalls = 0
            val mig2 = DownloadMigration(root, ledger, lateClock, publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                mig2PubCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            })
            mig2.cleanupStalePartFiles()
            assertTrue("same SHA and mtime must never substitute for inode identity", replaced.isFile)
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            assertEquals(1, mig2.runBatch().failed)
            assertEquals(0, mig2PubCalls)
            assertTrue(replaced.isFile)
            assertEquals(srcSha, sha256File(replaced))
            assertEquals(origMtime, replaced.lastModified())
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "payload-same".toByteArray(), 100L, srcSha)
            recordFix002Evidence("ttl_replaced_same_sha_same_mtime_different_inode_rejected", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject()
                    .put("journalDeviceId", recBefore.deviceId).put("journalInode", recBefore.inode)
                    .put("currentDeviceId", newIdent.deviceId).put("currentInode", newIdent.inode)
                    .put("shaAndMtimeIdentical", true).put("mig2PublisherCalls", mig2PubCalls))
        }
    }

    @Test fun createNewCollisionAndInterruptedReservedNeverMisownExistingFile() {
        val baseNow = 1_700_000_000_000L
        val fixedId = "11111111-2222-4333-8444-555555555555"
        val partName = "${DownloadOutputs.PART_PREFIX}${fixedId}${DownloadOutputs.PART_SUFFIX}"

        // Sub-case 1: normal compensation removes RESERVED record and leaves pre-existing file completely intact.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "source-doc", 100L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val preExisting = File(out, partName).apply { writeText("pre-existing-user-part-name"); setLastModified(7777L) }
            val preId = readPartFileIdentity(preExisting)!!
            val preSha = sha256File(preExisting)
            var pubCalls = 0
            val pub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                pubCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            }
            val mig = DownloadMigration(root, ledger, { baseNow }, publisher = pub, partIdSupplier = { fixedId })
            val b = mig.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.copied)
            assertEquals(0, pubCalls)
            assertEquals("pre-existing-user-part-name", preExisting.readText())
            assertEquals(preSha, sha256File(preExisting))
            assertEquals(7777L, preExisting.lastModified())
            assertEquals(preId.inode, readPartFileIdentity(preExisting)!!.inode)
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "source-doc".toByteArray(), 100L, srcSha)
            recordFix002Evidence("create_new_file_already_exists_reserved_removed_file_untouched", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("preExistingInode", preId.inode).put("pubCalls", pubCalls))
        }

        // Sub-case 2: RESERVED persisted, then crash/compensation failure before record removal -> leftover RESERVED
        // has no identity and must NEVER authorize deleting a pre-existing file even past TTL.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "source-doc-2", 101L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val preExisting = File(out, partName).apply { writeText("victim-bytes-2"); setLastModified(8888L) }
            val preId = readPartFileIdentity(preExisting)!!
            val preSha = sha256File(preExisting)
            val moveCalls = AtomicInteger(0)
            val hooks = JournalPersistHooks(moveAtomic = { from, to ->
                if (moveCalls.incrementAndGet() == 2) {
                    // Compensation remove of RESERVED fails before atomic replace -> RESERVED stays on disk.
                    throw IOException("EOPNOTSUPP: injected compensation atomic move failure")
                }
                PendingPartJournal.defaultAtomicMove(from, to)
            })
            var pubCalls = 0
            val pub = AtomicNoReplacePublisher { _, _, _, _, _ ->
                pubCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            }
            val mig = DownloadMigration(root, ledger, { baseNow }, publisher = pub,
                journalHooks = hooks, partIdSupplier = { fixedId })
            assertEquals(1, mig.runBatch().failed)
            val late = baseNow + DownloadOutputs.PART_TTL_MS * 10
            val snap = PendingPartJournal.forLedger(root, ledger).load()
            assertTrue(snap.valid)
            assertEquals(1, snap.records.size)
            val leftRec = snap.records.values.single()
            assertEquals(PendingPartJournal.STATUS_RESERVED, leftRec.status)
            assertFalse(leftRec.hasValidIdentity())
            // Even well past TTL, cleanup must not delete or unrecord a file for an identity-less RESERVED record.
            DownloadMigration(root, ledger, { late }).cleanupStalePartFiles()
            assertTrue(preExisting.isFile)
            assertEquals(preSha, sha256File(preExisting))
            assertEquals(8888L, preExisting.lastModified())
            assertEquals(preId.inode, readPartFileIdentity(preExisting)!!.inode)
            assertEquals(0, pubCalls)
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "source-doc-2".toByteArray(), 101L, srcSha)
            recordFix002Evidence("interrupted_reserved_without_identity_survives_past_ttl", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("recordStatus", leftRec.status)
                    .put("recordHasIdentity", leftRec.hasValidIdentity()).put("movePersistCalls", moveCalls.get())
                    .put("preExistingInode", preId.inode).put("pubCalls", pubCalls))
        }
    }

    @Test fun missingIdentityCredentialAfterCreationFailsClosedWithZeroDeletion() {
        val baseNow = 1_700_000_000_000L
        // Sub-case A: credential removed from journal entry after file was created.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "cred-test-bytes", 110L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ -> AtomicPublishResult(5, "EIO", "renameat2_noreplace", false) }
            assertEquals(1, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
            val part = assertPartRetained(out, "cred-test-bytes".toByteArray(), srcSha)
            val idOnDisk = readPartFileIdentity(part)!!

            // Rewrite journal JSON dropping deviceId/inode fields while keeping valid JSON syntax.
            val jf = PendingPartJournal.journalFileFor(ledger)
            val raw = org.json.JSONObject(jf.readText(Charsets.UTF_8))
            val arr = raw.getJSONArray("entries")
            for (i in 0 until arr.length()) {
                val entryObj = arr.getJSONObject(i)
                entryObj.remove("deviceId")
                entryObj.remove("inode")
            }
            jf.writeText(raw.toString(), Charsets.UTF_8)
            val loaded = PendingPartJournal.forLedger(root, ledger).load()
            assertTrue(loaded.valid)
            assertFalse(loaded.records.values.single().hasValidIdentity())

            val late = baseNow + DownloadOutputs.PART_TTL_MS + 100_000L
            var pubCalls = 0
            val m2 = DownloadMigration(root, ledger, { late }, publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                pubCalls++
                AtomicPublishResult(0, "OK", "ok", true)
            })
            m2.cleanupStalePartFiles()
            assertTrue("missing identity credential must block TTL deletion even past TTL", part.isFile)
            assertEquals(srcSha, sha256File(part))
            assertEquals(idOnDisk.inode, readPartFileIdentity(part)!!.inode)
            assertEquals(1, m2.runBatch().failed)
            assertEquals(0, pubCalls)
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "cred-test-bytes".toByteArray(), 110L, srcSha)
            recordFix002Evidence("missing_identity_credential_in_journal_cleanup_zero_delete", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("actualDiskDeviceId", idOnDisk.deviceId)
                    .put("actualDiskInode", idOnDisk.inode).put("journalRecordHasIdentity", false).put("pubCalls", pubCalls))
        }

        // Sub-case B: identity unavailable right after CREATE_NEW (identityReader returns null).
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "unavailable-id-test", 111L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            var pubCalls = 0
            val mig = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                },
                identityReader = { null },
            )
            assertEquals(1, mig.runBatch().failed)
            assertEquals(0, pubCalls)
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "unavailable-id-test".toByteArray(), 111L, srcSha)
            // A physically created hidden file has NO persisted identity in journal; fail closed keeps it forever.
            val parts = out.listFiles()!!.filter { it.name.endsWith(".part") }
            assertEquals(1, parts.size)
            val rec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(PendingPartJournal.STATUS_RESERVED, rec.status)
            assertFalse(rec.hasValidIdentity())
            mig.cleanupStalePartFiles(ttlMs = 0L)
            assertTrue("unproven part must never be deleted when identity unavailable", parts[0].isFile)
            recordFix002Evidence("identity_unavailable_immediately_after_create_new_no_delete_no_publish", root, ledger, src,
                out, File(out, "doc.txt"), org.json.JSONObject().put("partsCount", parts.size)
                    .put("journalStatus", rec.status).put("journalHasIdentity", false).put("pubCalls", pubCalls))
        }
    }

    @Test fun inodeOrDeviceMismatchInJournalRejectsRecoveryAndPublish() {
        val baseNow = 1_700_000_000_000L
        for ((label, mutate) in listOf<Pair<String, (org.json.JSONObject) -> Unit>>(
            "inode_mismatch" to { o -> o.put("inode", if (o.optString("inode") == "1") "2" else "1") },
            "device_id_mismatch" to { o -> o.put("deviceId", if (o.optString("deviceId") == "aa") "ab" else "aa") },
        )) {
            withTempDir { base ->
                val root = File(base, "storage").apply { mkdirs() }
                val ledger = File(base, "private/downloads.json")
                val src = root.download("DSH-Go").write("doc.txt", "identity-check-payload", 120L)
                val srcSha = sha256File(src)
                val out = root.download(DownloadOutputs.NEW_SUBDIR)
                val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ -> AtomicPublishResult(5, "EIO", "renameat2_noreplace", false) }
                assertEquals(1, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
                val part = assertPartRetained(out, "identity-check-payload".toByteArray(), srcSha)
                val partSha = sha256File(part)
                val partMtime = part.lastModified()
                val diskId = readPartFileIdentity(part)!!

                val jf = PendingPartJournal.journalFileFor(ledger)
                val raw = org.json.JSONObject(jf.readText(Charsets.UTF_8))
                mutate(raw.getJSONArray("entries").getJSONObject(0))
                jf.writeText(raw.toString(), Charsets.UTF_8)
                val tamperedRec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()

                var pubCalls = 0
                val late = baseNow + DownloadOutputs.PART_TTL_MS + 100_000L
                val m2 = DownloadMigration(root, ledger, { late }, publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                })
                m2.cleanupStalePartFiles()
                assertTrue(part.isFile)
                assertEquals(1, m2.runBatch().failed)
                assertEquals(0, pubCalls)
                assertEquals(partSha, sha256File(part))
                assertEquals(partMtime, part.lastModified())
                assertEquals(diskId.inode, readPartFileIdentity(part)!!.inode)
                assertEquals(diskId.deviceId, readPartFileIdentity(part)!!.deviceId)
                assertFalse(File(out, "doc.txt").exists())
                assertSourceUnchanged(src, "identity-check-payload".toByteArray(), 120L, srcSha)
                recordFix002Evidence("recovery_rejects_$label", root, ledger, src, out, File(out, "doc.txt"),
                    org.json.JSONObject().put("mismatchType", label).put("journalDeviceId", tamperedRec.deviceId)
                        .put("journalInode", tamperedRec.inode).put("actualDeviceId", diskId.deviceId)
                        .put("actualInode", diskId.inode).put("pubCalls", pubCalls))
            }
        }
    }

    @Test fun journalAtomicReplaceFailureNeverCreatesPartAndNeverFallsBackToPlainReplace() {
        val baseNow = 1_700_000_000_000L
        // Case A: ATOMIC_MOVE unsupported -> must fail closed, NOT fall back to REPLACE_EXISTING move.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "atomic-replace-required", 200L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val jf = PendingPartJournal.journalFileFor(ledger)
            var moveHookCalls = 0
            val hooks = JournalPersistHooks(moveAtomic = { _, _ ->
                moveHookCalls++
                throw IOException("EOPNOTSUPP: injected ATOMIC_MOVE unsupported")
            })
            var pubCalls = 0
            val m = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                }, journalHooks = hooks)
            val b = m.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.copied)
            assertEquals(1, moveHookCalls)
            assertEquals(0, pubCalls)
            // If production had fallen back to plain REPLACE_EXISTING, jf would now exist. It must NOT exist.
            assertFalse("no non-atomic REPLACE_EXISTING fallback may be used", jf.exists())
            assertTrue(out.listFiles().orEmpty().none { it.name.endsWith(".part") })
            assertTrue(out.listFiles().orEmpty().none { it.name.endsWith(".tmp") })
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "atomic-replace-required".toByteArray(), 200L, srcSha)
            recordFix002Evidence("journal_atomic_move_unsupported_fail_closed_no_part", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("moveHookCalls", moveHookCalls)
                    .put("journalFileExists", jf.exists()).put("pubCalls", pubCalls))
        }

        // Case B: existing valid journal must not be overwritten or corrupted when atomic replace throws IOException.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val otherPartRel = "Download/${DownloadOutputs.NEW_SUBDIR}/.zichuan-migrate-other.part"
            PendingPartJournal.forLedger(root, ledger).put(
                OwnedPartRecord("00000000-0000-4000-8000-00000000beef", otherPartRel, baseNow, PendingPartJournal.STATUS_RESERVED),
            )
            val jf = PendingPartJournal.journalFileFor(ledger)
            val oldBytes = jf.readBytes()
            val oldMtime = jf.lastModified()
            val src = root.download("DSH-Go").write("doc.txt", "atomic-move-io-error", 201L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val hooks = JournalPersistHooks(moveAtomic = { _, _ -> throw IOException("injected EIO on atomic rename") })
            var pubCalls = 0
            val m = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                }, journalHooks = hooks)
            assertEquals(1, m.runBatch().failed)
            assertEquals(0, pubCalls)
            assertArrayEquals(oldBytes, jf.readBytes())
            assertEquals(oldMtime, jf.lastModified())
            assertTrue(out.listFiles().orEmpty().none { it.name.endsWith(".part") })
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "atomic-move-io-error".toByteArray(), 201L, srcSha)
            recordFix002Evidence("journal_atomic_move_io_error_preserves_old_journal_no_part", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("journalShaBefore", sha256Hex(oldBytes))
                    .put("journalShaAfter", sha256File(jf)).put("journalMtimeUnchanged", jf.lastModified() == oldMtime)
                    .put("pubCalls", pubCalls))
        }
    }

    @Test fun journalDirectoryFsyncFailurePropagatesAndBlocksUnprovenPartPublish() {
        val baseNow = 1_700_000_000_000L
        // Sub-case A: directory fsync fails during initial RESERVED persist -> no public .part ever created.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "dir-fsync-fail-reserved", 202L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            var dirSyncCalls = 0
            val hooks = JournalPersistHooks(fsyncDirectory = { dir ->
                dirSyncCalls++
                throw IOException("simulated directory fsync EIO failure")
            })
            var pubCalls = 0
            val m = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                }, journalHooks = hooks)
            val b = m.runBatch()
            assertEquals(1, b.failed)
            assertEquals(1, dirSyncCalls)
            assertEquals(0, pubCalls)
            assertTrue("no public .part may be created when RESERVED directory fsync failed",
                out.listFiles().orEmpty().none { it.name.endsWith(".part") })
            assertFalse(File(out, "doc.txt").exists())
            assertSourceUnchanged(src, "dir-fsync-fail-reserved".toByteArray(), 202L, srcSha)
            // Any leftover journal entry has status reserved without identity -> cleanup never touches files.
            m.cleanupStalePartFiles(ttlMs = 0L)
            assertTrue(out.listFiles().orEmpty().none { it.name.endsWith(".part") })
            assertSourceUnchanged(src, "dir-fsync-fail-reserved".toByteArray(), 202L, srcSha)
            recordFix002Evidence("journal_dir_fsync_failure_on_reserved_blocks_part_creation", root, ledger, src, out,
                File(out, "doc.txt"), org.json.JSONObject().put("dirSyncCalls", dirSyncCalls).put("pubCalls", pubCalls)
                    .put("partCount", out.listFiles().orEmpty().count { it.name.endsWith(".part") }))
        }

        // Sub-case B: RESERVED fsync and identity fsync succeed, but READY status directory fsync fails ->
        // publish is never attempted; retained scene stays consistent and identity-protected.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "ready-fsync-fail-payload", 203L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val dirSyncCalls = AtomicInteger(0)
            val hooks = JournalPersistHooks(fsyncDirectory = { dir ->
                if (dirSyncCalls.incrementAndGet() == 3) throw IOException("simulated directory fsync EIO on READY update")
                else PendingPartJournal.defaultFsyncDirectory(dir)
            })
            var pubCalls = 0
            val m = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                }, journalHooks = hooks)
            assertEquals(1, m.runBatch().failed)
            assertEquals(3, dirSyncCalls.get())
            assertEquals(0, pubCalls)
            assertFalse(File(out, "doc.txt").exists())
            val part = assertPartRetained(out, "ready-fsync-fail-payload".toByteArray(), srcSha)
            val partKeyBefore = readPartFileIdentity(part)!!
            val snap = PendingPartJournal.forLedger(root, ledger).load()
            assertEquals(1, snap.records.size)
            val rec = snap.records.values.single()
            // Note: atomic move replaces journal before dir fsync; the failure was reported to caller so
            // migrateOne must stop BEFORE publisher runs. Persisted identity from step 2 is intact either way.
            assertTrue(rec.status in setOf(PendingPartJournal.STATUS_RESERVED, PendingPartJournal.STATUS_READY))
            assertTrue("identity was already persisted with successful fsync in step 2", rec.hasValidIdentity())
            assertEquals(rec.inode, partKeyBefore.inode)
            assertEquals(rec.deviceId, partKeyBefore.deviceId)
            m.cleanupStalePartFiles()
            assertTrue("non-expired retained part must survive", part.isFile)
            assertSourceUnchanged(src, "ready-fsync-fail-payload".toByteArray(), 203L, srcSha)
            assertFalse(File(out, "doc.txt").exists())
            recordFix002Evidence("journal_dir_fsync_failure_on_ready_blocks_publish_phase1_scene_retained", root, ledger,
                src, out, File(out, "doc.txt"), org.json.JSONObject().put("dirSyncCalls", dirSyncCalls.get())
                    .put("journalStatusOnDisk", rec.status).put("journalDeviceId", rec.deviceId)
                    .put("journalInode", rec.inode).put("pubCalls", pubCalls).put("partInode", partKeyBefore.inode))

            // A fresh restart recovers ONLY by verified identity and publishes the exact same .part inode once.
            val fresh = DownloadMigration(root, ledger, { baseNow + 60_000L })
            val bFresh = fresh.runBatch()
            assertEquals(1, bFresh.copied)
            assertEquals(0, bFresh.failed)
            val published = File(out, "doc.txt")
            assertTrue(published.isFile)
            assertEquals("identity-proven .part reused by inode, not rewritten", partKeyBefore.inode, readPartFileIdentity(published)!!.inode)
            assertEquals(srcSha, sha256File(published))
            assertEquals(0, out.listFiles()!!.count { it.name.endsWith(".part") })
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            assertSourceUnchanged(src, "ready-fsync-fail-payload".toByteArray(), 203L, srcSha)
            recordFix002Evidence("journal_dir_fsync_failure_on_ready_phase2_identity_recovery_succeeds", root, ledger,
                src, out, published, org.json.JSONObject().put("reusedInode", partKeyBefore.inode)
                    .put("publishedInode", readPartFileIdentity(published)?.inode).put("journalRecordsAfter", 0))
        }
    }

    @Test fun eexistCompetitorSameContentConvergesToSingleCopyAndCleansVerifiedPartOnly() {
        val baseNow = 1_700_000_000_000L
        // Case 1: competitor publishes identical bytes at candidate -> one copy only, no second candidate, source kept.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val srcBytes = "identical-competitor-payload".toByteArray()
            val src = root.download("DSH-Go").write("same.txt", "placeholder", 1L)
            src.writeBytes(srcBytes); src.setLastModified(555L)
            val srcSha = sha256Hex(srcBytes)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val real = NativeRenameNoReplacePublisher()
            var calls = 0
            var competitorTargetKey: PartFileIdentity? = null
            val injected = AtomicNoReplacePublisher { part, dir, name, size, sha ->
                calls++
                if (calls == 1) {
                    val compStaging = File(dir, "competitor-staging.bin")
                    compStaging.writeBytes(srcBytes)
                    compStaging.setLastModified(777L)
                    Files.move(compStaging.toPath(), File(dir, name).toPath(), java.nio.file.StandardCopyOption.ATOMIC_MOVE)
                    competitorTargetKey = readPartFileIdentity(File(dir, name))
                }
                real.publish(part, dir, name, size, sha)
            }
            val mig = DownloadMigration(root, ledger, { baseNow }, publisher = injected)
            val b = mig.runBatch()
            assertEquals("competitor identical content must converge via skippedSame, not copied", 0, b.copied)
            assertEquals(1, b.skippedSame)
            assertEquals(0, b.failed)
            assertEquals("must NOT continue to doc (2) or second target creation", 1, calls)
            val target = File(out, "same.txt")
            assertTrue(target.isFile)
            assertFalse(File(out, "same (2).txt").exists())
            assertEquals(competitorTargetKey, readPartFileIdentity(target))
            assertEquals(777L, target.lastModified())
            assertEquals(srcSha, sha256File(target))
            val publicFiles = out.listFiles()!!.filter { !it.name.startsWith(".") && it.isFile }
            assertEquals(1, publicFiles.size)
            assertEquals(0, out.listFiles()!!.count { it.name.endsWith(".part") })
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/same.txt"]
            assertEquals("skippedSame", entry?.migrationStatus)
            assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}/same.txt", entry?.targetPath)
            val listed = mig.listOutputs(3).map { it["path"] as String }
            assertEquals(listOf("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/same.txt"), listed)
            assertSourceUnchanged(src, srcBytes, 555L, srcSha)
            recordFix002Evidence("eexist_competitor_identical_content_single_copy_converged", root, ledger, src, out,
                target, org.json.JSONObject().put("publisherCalls", calls).put("competitorTargetUnchangedInode", true)
                    .put("ledgerStatus", entry?.migrationStatus))
        }

        // Case 2: competitor same content, BUT our .part was replaced (identity mismatch) -> refuse .part cleanup!
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val srcBytes = "identical-competitor-payload".toByteArray()
            val src = root.download("DSH-Go").write("same.txt", srcBytes.decodeToString(), 555L)
            val srcSha = sha256Hex(srcBytes)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val real = NativeRenameNoReplacePublisher()
            var calls = 0
            var swappedIn = false
            val injected = AtomicNoReplacePublisher { part, dir, name, size, sha ->
                calls++
                if (!swappedIn) {
                    swappedIn = true
                    // Competitor puts identical content at candidate target...
                    val compStaging = File(dir, "competitor-staging.bin")
                    compStaging.writeBytes(srcBytes)
                    compStaging.setLastModified(777L)
                    Files.move(compStaging.toPath(), File(dir, name).toPath(), java.nio.file.StandardCopyOption.ATOMIC_MOVE)
                    // ...and a foreign actor swaps our .part inode on disk before EEXIST is handled.
                    val evilStaging = File(dir, "evil-swap-staging.bin")
                    evilStaging.writeBytes("foreign-replacement-not-ours".toByteArray())
                    Files.move(evilStaging.toPath(), part.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                }
                real.publish(part, dir, name, size, sha)
            }
            val mig = DownloadMigration(root, ledger, { baseNow }, publisher = injected)
            val b = mig.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.skippedSame)
            assertEquals(1, calls)
            val target = File(out, "same.txt")
            assertEquals(srcSha, sha256File(target))
            assertEquals(777L, target.lastModified())
            val parts = out.listFiles()!!.filter { it.name.endsWith(".part") }
            assertEquals("replacement .part must NOT be deleted when its identity is unverified", 1, parts.size)
            assertEquals("foreign-replacement-not-ours", parts[0].readText())
            val jrec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertNotEquals(readPartFileIdentity(parts[0])!!.inode, jrec.inode)
            assertSourceUnchanged(src, srcBytes, 555L, srcSha)
            recordFix002Evidence("eexist_competitor_same_content_part_identity_mismatch_refuses_cleanup", root, ledger, src,
                out, target, org.json.JSONObject().put("journalInode", jrec.inode)
                    .put("actualPartInode", readPartFileIdentity(parts[0])!!.inode)
                    .put("publisherCalls", calls).put("refusalError", DownloadLedger(ledger).load().values.first().lastError))
        }
    }

    @Test fun numberedTargetAfterPostPublishUncertainFailureRestartNeverCreatesThirdCopy() {
        val baseNow = 1_700_000_000_000L
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "my-doc-payload", 100L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val otherDoc = out.write("doc.txt", "other-preexisting-doc", 50L)
            val otherSha = sha256File(otherDoc)

            val real = NativeRenameNoReplacePublisher()
            var calls = 0
            val failDirSyncAfterRename = AtomicNoReplacePublisher { part, dir, name, size, sha ->
                calls++
                val r = real.publish(part, dir, name, size, sha)
                if (!r.ok) r else AtomicPublishResult(5, "EIO", "fsync_directory_post_publish", true, "injected post-rename dir fsync failure")
            }
            val mig1 = DownloadMigration(root, ledger, { baseNow }, publisher = failDirSyncAfterRename)
            val b1 = mig1.runBatch()
            assertEquals(0, b1.copied)
            assertEquals(1, b1.failed)
            assertEquals("attempt1 doc.txt EEXIST (different content), attempt2 doc (2).txt real rename", 2, calls)
            val numbered = File(out, "doc (2).txt")
            assertTrue(numbered.isFile)
            assertEquals("my-doc-payload", numbered.readText())
            val numberedMtime = numbered.lastModified()
            assertFalse(File(out, "doc (3).txt").exists())
            assertEquals(otherSha, sha256File(otherDoc))
            assertTrue(out.listFiles()!!.none { it.name.endsWith(".part") })
            val snap1 = PendingPartJournal.forLedger(root, ledger).load()
            assertEquals(1, snap1.records.size)
            assertEquals(PendingPartJournal.STATUS_PUBLISH_UNCERTAIN, snap1.records.values.single().status)
            assertTrue("publish_uncertain record retains creation identity credentials", snap1.records.values.single().hasValidIdentity())
            assertSourceUnchanged(src, "my-doc-payload".toByteArray(), 100L, srcSha)
            recordFix002Evidence("numbered_doc2_post_publish_uncertain_phase1", root, ledger, src, out, numbered,
                org.json.JSONObject().put("calls", calls).put("uncertainRecordDeviceId", snap1.records.values.single().deviceId)
                    .put("uncertainRecordInode", snap1.records.values.single().inode)
                    .put("publishedDeviceId", readPartFileIdentity(numbered)?.deviceId)
                    .put("publishedInode", readPartFileIdentity(numbered)?.inode))

            // Restart with a brand-new migration instance and the REAL default publisher (no fault injection).
            val mig2 = DownloadMigration(root, ledger, nowMillis = { baseNow + 30_000L })
            val b2 = mig2.runBatch()
            assertEquals(0, b2.copied)
            assertEquals("must reconcile doc (2).txt as skippedSame instead of publishing doc (3).txt", 1, b2.skippedSame)
            assertEquals(0, b2.failed)
            assertFalse("doc (3).txt must never be generated", File(out, "doc (3).txt").exists())
            assertEquals(setOf("doc.txt", "doc (2).txt"), out.listFiles()!!.filter { !it.name.startsWith(".") }.map { it.name }.toSet())
            assertEquals("my-doc-payload", numbered.readText())
            assertEquals(numberedMtime, numbered.lastModified())
            assertEquals(otherSha, sha256File(otherDoc))
            assertEquals(50L, otherDoc.lastModified())
            assertTrue(PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/doc.txt"]
            assertEquals("skippedSame", entry?.migrationStatus)
            assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}/doc (2).txt", entry?.targetPath)
            val listed = mig2.listOutputs(3).map { it["path"] as String }.toSet()
            assertEquals(setOf(
                "/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/doc.txt",
                "/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/doc (2).txt",
            ), listed)
            assertSourceUnchanged(src, "my-doc-payload".toByteArray(), 100L, srcSha)
            recordFix002Evidence("numbered_doc2_post_publish_uncertain_phase2_restart_converged", root, ledger, src, out,
                numbered, org.json.JSONObject().put("copiedAfterRestart", b2.copied).put("skippedSameAfterRestart", b2.skippedSame)
                    .put("doc3Exists", File(out, "doc (3).txt").exists()).put("doc2MtimeUnchanged", numbered.lastModified() == numberedMtime)
                    .put("journalRecordsAfter", PendingPartJournal.forLedger(root, ledger).load().records.size))
        }
    }

    @Test fun cleanupAndRecoveryConcurrentlyNeverDeleteInUsePartOrCreateDuplicateTarget() {
        val baseNow = 1_700_000_000_000L
        val oldTime = baseNow - DownloadOutputs.PART_TTL_MS - 200_000L

        // Sub-case A: recovery thread is actively publishing an EXPIRED .part (latch-held) when cleanup runs concurrently.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "concurrent-recovery-payload", 10L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ -> AtomicPublishResult(5, "EIO", "renameat2_noreplace", false) }
            assertEquals(1, DownloadMigration(root, ledger, { oldTime }, publisher = seedPub).runBatch().failed)
            val part = assertPartRetained(out, "concurrent-recovery-payload".toByteArray(), srcSha)
            // Create an unregistered same-prefix stale .part AFTER the single-part assertion to verify it survives.
            val foreignPart = File(out, "${DownloadOutputs.PART_PREFIX}foreignother${DownloadOutputs.PART_SUFFIX}").apply {
                writeText("foreign-other-must-survive"); setLastModified(oldTime)
            }
            val foreignSha = sha256File(foreignPart)
            // Make both record createdAt (from oldTime clock) and file mtime expired.
            assertTrue(part.setLastModified(oldTime))
            val partIdent = readPartFileIdentity(part)!!
            val foreignPartSnapshotId = readPartFileIdentity(foreignPart)!!

            val publishEntered = java.util.concurrent.CountDownLatch(1)
            val allowPublish = java.util.concurrent.CountDownLatch(1)
            val real = NativeRenameNoReplacePublisher()
            val blockingPub = AtomicNoReplacePublisher { p, dir, name, size, sha ->
                // Still expired at publish time; must be protected by mutex + activeIds + identity checks.
                p.setLastModified(oldTime)
                publishEntered.countDown()
                assertTrue(allowPublish.await(10, TimeUnit.SECONDS))
                real.publish(p, dir, name, size, sha)
            }
            val migRecover = DownloadMigration(root, ledger, { baseNow }, publisher = blockingPub)
            val migCleanup = DownloadMigration(root, ledger, { baseNow })

            val recoverResult = arrayOfNulls<Any>(1)
            val method = DownloadMigration::class.java.getDeclaredMethod(
                "migrateOne", String::class.java, File::class.java, File::class.java, java.util.Map::class.java,
            ).apply { isAccessible = true }
            val recoveryThread = Thread {
                recoverResult[0] = method.invoke(migRecover, "DSH-Go", root.download("DSH-Go"), src, mutableMapOf<String, MigrationEntry>())
            }
            recoveryThread.start()
            assertTrue("recovery must reach publish latch", publishEntered.await(10, TimeUnit.SECONDS))

            val cleanupFinished = java.util.concurrent.CountDownLatch(1)
            val cleanupThread = Thread {
                migCleanup.cleanupStalePartFiles()
                cleanupFinished.countDown()
            }
            cleanupThread.start()
            // Give cleanup an opportunity to run while publish is held at the latch.
            cleanupFinished.await(500, TimeUnit.MILLISECONDS)
            assertTrue("cleanup must NEVER delete .part that is actively being recovered/published", part.isFile)
            assertEquals(partIdent.inode, readPartFileIdentity(part)!!.inode)

            allowPublish.countDown()
            recoveryThread.join(15_000)
            cleanupThread.join(15_000)
            assertFalse("recovery thread must terminate", recoveryThread.isAlive)
            assertFalse("cleanup thread must terminate", cleanupThread.isAlive)
            assertEquals("COPIED", recoverResult[0].toString())

            val publicFiles = out.listFiles()!!.filter { !it.name.startsWith(".") && it.isFile }
            assertEquals("exactly one public target must exist", 1, publicFiles.size)
            assertEquals("doc.txt", publicFiles[0].name)
            assertEquals(srcSha, sha256File(publicFiles[0]))
            assertFalse(File(out, "doc (2).txt").exists())
            assertEquals("foreign-other-must-survive", foreignPart.readText())
            assertEquals(foreignSha, sha256File(foreignPart))
            assertEquals(foreignPartSnapshotId.inode, readPartFileIdentity(foreignPart)!!.inode)
            assertEquals(oldTime, foreignPart.lastModified())
            assertTrue("only recovered part's journal record removed; unowned file never recorded",
                PendingPartJournal.forLedger(root, ledger).load().records.isEmpty())
            assertSourceUnchanged(src, "concurrent-recovery-payload".toByteArray(), 10L, srcSha)
            // Ledger convergence after restart runBatch (skippedSame, still one target).
            val bNext = migCleanup.runBatch()
            assertEquals(0, bNext.copied)
            assertEquals(1, bNext.skippedSame)
            assertSourceUnchanged(src, "concurrent-recovery-payload".toByteArray(), 10L, srcSha)
            recordFix002Evidence("concurrency_recovery_inflight_expired_part_cleanup_blocked_one_target", root, ledger, src,
                out, publicFiles[0], org.json.JSONObject().put("recoverOutcome", recoverResult[0].toString())
                    .put("publishedDeviceId", readPartFileIdentity(publicFiles[0])?.deviceId)
                    .put("publishedInode", readPartFileIdentity(publicFiles[0])?.inode)
                    .put("publicTargetCount", publicFiles.size))
        }

        // Sub-case B: cleanup enters mutex FIRST on the same expired record while recovery starts concurrently.
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "concurrent-reverse-order", 11L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ -> AtomicPublishResult(5, "EIO", "renameat2_noreplace", false) }
            assertEquals(1, DownloadMigration(root, ledger, { oldTime }, publisher = seedPub).runBatch().failed)
            val seededPart = assertPartRetained(out, "concurrent-reverse-order".toByteArray(), srcSha)
            assertTrue(seededPart.setLastModified(oldTime))

            val cleanupInHook = java.util.concurrent.CountDownLatch(1)
            val releaseCleanup = java.util.concurrent.CountDownLatch(1)
            val migCleanup = DownloadMigration(root, ledger, { baseNow }, cleanupBeforeDeleteHook = {
                cleanupInHook.countDown()
                assertTrue(releaseCleanup.await(10, TimeUnit.SECONDS))
            })
            val publishCalls = AtomicInteger(0)
            val real = NativeRenameNoReplacePublisher()
            val migRecover = DownloadMigration(root, ledger, { baseNow }, publisher = AtomicNoReplacePublisher { p, d, n, s, sh ->
                publishCalls.incrementAndGet()
                real.publish(p, d, n, s, sh)
            })
            val results = arrayOfNulls<Any>(2)
            val method = DownloadMigration::class.java.getDeclaredMethod(
                "migrateOne", String::class.java, File::class.java, File::class.java, java.util.Map::class.java,
            ).apply { isAccessible = true }
            val tCleanup = Thread { migCleanup.cleanupStalePartFiles() }
            val tRecover = Thread {
                results[1] = method.invoke(migRecover, "DSH-Go", root.download("DSH-Go"), src, mutableMapOf<String, MigrationEntry>())
            }
            tCleanup.start()
            assertTrue(cleanupInHook.await(10, TimeUnit.SECONDS))
            tRecover.start()
            // While cleanup holds mutex at pre-delete hook, recovery cannot publish anything yet.
            assertEquals(0, publishCalls.get())
            releaseCleanup.countDown()
            tCleanup.join(15_000); tRecover.join(15_000)
            assertFalse(tCleanup.isAlive); assertFalse(tRecover.isAlive)
            results[0] = "cleanup_completed"
            assertEquals("COPIED", results[1].toString())
            val publicFiles = out.listFiles()!!.filter { !it.name.startsWith(".") && it.isFile }
            assertEquals(1, publicFiles.size)
            assertEquals("doc.txt", publicFiles[0].name)
            assertEquals(srcSha, sha256File(publicFiles[0]))
            assertFalse(File(out, "doc (2).txt").exists())
            assertSourceUnchanged(src, "concurrent-reverse-order".toByteArray(), 11L, srcSha)
            recordFix002Evidence("concurrency_cleanup_first_then_recovery_serializes_one_target", root, ledger, src, out,
                publicFiles[0], org.json.JSONObject().put("publishCalls", publishCalls.get())
                    .put("recoverOutcome", results[1].toString()).put("publicTargetCount", publicFiles.size))
        }
    }


    // -------------------------------------------------------------------------
    // ZA-B1-IMPLEMENT-001-FIX-003: TOCTOU / identity binding negative tests
    // All 38 prior tests above are untouched. These tests inject replacements at
    // precise windows and assert real filesystem state (bytes/SHA/mtime/inode).
    // -------------------------------------------------------------------------

    private fun recordFix003Evidence(
        scenario: String,
        root: File,
        ledger: File,
        source: File,
        partDir: File,
        target: File,
        extra: org.json.JSONObject = org.json.JSONObject(),
    ) {
        val dir = File(System.getProperty("za.fix003.evidenceDir") ?: "build/za-b1-fix003-evidence").apply { mkdirs() }
        val safeName = scenario.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val partFiles = partDir.listFiles().orEmpty()
            .filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) }
            .sortedBy { it.name }
        val partsArr = org.json.JSONArray()
        partFiles.forEach { partsArr.put(jsonFileSnapshot(it)) }
        val allOutArr = org.json.JSONArray()
        partDir.listFiles().orEmpty().sortedBy { it.name }.forEach { entry ->
            if (entry.isFile && !entry.name.startsWith(".zichuan-retire-quarantine")) allOutArr.put(jsonFileSnapshot(entry))
        }
        val journal = PendingPartJournal.forLedger(root, ledger)
        val journalFile = journal.journalFileForInspection()
        val snap = journal.load()
        val recArr = org.json.JSONArray()
        snap.records.values.sortedBy { it.id }.forEach { recArr.put(it.toJson()) }
        val payload = org.json.JSONObject()
            .put("taskId", "ZA-B1-IMPLEMENT-001-FIX-003")
            .put("scenario", scenario)
            .put("source", jsonFileSnapshot(source))
            .put("parts", partsArr)
            .put("partCount", partFiles.size)
            .put("allEntriesInOutSnapshot", allOutArr)
            .put("target", jsonFileSnapshot(target))
            .put("ownershipJournal", org.json.JSONObject()
                .put("file", journalFile.absolutePath)
                .put("exists", journalFile.isFile)
                .put("valid", snap.valid)
                .put("error", snap.error ?: org.json.JSONObject.NULL)
                .put("records", recArr)
                .put("rawJson", if (journalFile.isFile && !Files.isSymbolicLink(journalFile.toPath())) journalFile.readText(Charsets.UTF_8) else org.json.JSONObject.NULL))
            .put("ledgerEntries", org.json.JSONArray().apply {
                DownloadLedger(ledger).load().values.forEach { put(it.toJson()) }
            })
            .put("extra", extra)
        File(dir, "$safeName.json").writeText(payload.toString(2), Charsets.UTF_8)
    }

    private fun seedPublishFailedOwnedPart(
        root: File,
        ledger: File,
        name: String,
        text: String,
        baseNow: Long,
        fileMtime: Long,
    ): Pair<File, OwnedPartRecord> {
        val src = root.download("DSH-Go").write(name, text, fileMtime)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ ->
            AtomicPublishResult(5, "EIO", "renameat2_noreplace", false)
        }
        assertEquals(1, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
        val part = assertPartRetained(out, text.toByteArray(Charsets.UTF_8), sha256File(src))
        assertTrue("seed helper backdates .part mtime", part.setLastModified(fileMtime))
        val rec = assertJournalSingleRecordFor(root, ledger, part, PendingPartJournal.STATUS_PUBLISH_FAILED)
        assertEquals("recorded partSha256 must be bound at write time", sha256File(part), rec.partSha256)
        return part to rec
    }

    @Test fun createNewReplacedBeforeIdentityPersistNeverClaimsDeletesOrPublishesReplacement() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val src = root.download("DSH-Go").write("doc.txt", "create-window-original-source", 120L)
            val srcSha = sha256File(src)
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val aIdent = java.util.concurrent.atomic.AtomicReference<PartFileIdentity?>(null)
            var pubCalls = 0
            val mig = DownloadMigration(root, ledger, { 1_700_000_000_000L },
                publisher = AtomicNoReplacePublisher { _, _, _, _, _ ->
                    pubCalls++
                    AtomicPublishResult(0, "OK", "ok", true)
                },
                afterCreateNewBeforeIdentityHook = {
                    val created = out.listFiles()!!.single { it.name.startsWith(DownloadOutputs.PART_PREFIX) }
                    aIdent.set(readPartFileIdentity(created))
                    // Replace path between O_CREAT|O_EXCL success and journal identity persistence.
                    Files.move(created.toPath(), File(base, "original-A-moved-aside.part").toPath())
                    created.writeText("foreign-B-replacement-after-create-new", Charsets.UTF_8)
                    assertTrue(created.setLastModified(77_777L))
                },
            )
            val b = mig.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.copied)
            assertEquals("publisher must never be invoked for replaced unproven part", 0, pubCalls)
            assertFalse(File(out, "doc.txt").exists())
            val parts = out.listFiles()!!.filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(".part") }
            assertEquals(1, parts.size)
            val bFile = parts[0]
            val bId = readPartFileIdentity(bFile)!!
            assertEquals("foreign-B-replacement-after-create-new", bFile.readText())
            assertEquals(77_777L, bFile.lastModified())
            assertEquals(aIdent.get()!!.inode, PendingPartJournal.forLedger(root, ledger).load().records.values.single().inode)
            assertNotEquals("journal must record open-fd identity A, NEVER replacement inode B", bId.inode,
                PendingPartJournal.forLedger(root, ledger).load().records.values.single().inode)
            assertEquals("reserved", PendingPartJournal.forLedger(root, ledger).load().records.values.single().status)
            val aside = File(base, "original-A-moved-aside.part")
            assertTrue("original inode A preserved (never deleted)", aside.isFile)
            assertEquals("create-window-original-source", aside.readText())
            assertSourceUnchanged(src, "create-window-original-source".toByteArray(), 120L, srcSha)
            recordFix003Evidence("create_new_replaced_before_identity_persist_zero_claim_zero_delete", root, ledger, src, out, File(out, "doc.txt"),
                org.json.JSONObject().put("replacementBytes", bFile.readText()).put("replacementMtime", bFile.lastModified())
                    .put("aInode", aIdent.get()!!.inode).put("bInode", bId.inode).put("pubCalls", pubCalls)
                    .put("asideOriginalStillExists", aside.isFile).put("asideOriginalInode", readPartFileIdentity(aside)!!.inode))
        }
    }

    @Test fun ttlReplacedAtFinalWindowKeepsDifferentContentFileBytesShaMtimeIdentityUnchanged() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "ttl-a.txt", "original-owned-part-content", baseNow, baseNow - 50_000L)
            val src = File(root.download("DSH-Go"), "ttl-a.txt")
            val srcSha = sha256File(src)
            val hookRan = java.util.concurrent.atomic.AtomicBoolean(false)
            val hookErr = java.util.concurrent.atomic.AtomicReference<Throwable?>(null)
            val bInfo = org.json.JSONObject()
            val late = baseNow + DownloadOutputs.PART_TTL_MS + 100_000L
            val mig = DownloadMigration(root, ledger, { late }, cleanupBeforeDeleteHook = {
                try {
                    hookRan.set(true)
                    Files.move(part.toPath(), File(base, "original-A-aside.part").toPath())
                    part.writeText("attacker-replaced-different-bytes")
                    assertTrue(part.setLastModified(123_456_789L))
                    val bid = readPartFileIdentity(part)!!
                    bInfo.put("inode", bid.inode).put("deviceId", bid.deviceId)
                        .put("sha256", sha256File(part)).put("mtime", part.lastModified())
                } catch (t: Throwable) {
                    hookErr.set(t)
                    throw t
                }
            })
            mig.cleanupStalePartFiles()
            if (hookErr.get() != null) throw AssertionError("fixture hook failed", hookErr.get())
            assertTrue("cleanup must pass initial identity check and enter pre-final-op hook", hookRan.get())
            assertTrue("replacement file at registered path MUST still exist", part.isFile)
            assertEquals("attacker-replaced-different-bytes", part.readText())
            assertEquals(bInfo.getString("sha256"), sha256File(part))
            assertEquals(bInfo.getLong("mtime"), part.lastModified())
            assertEquals(bInfo.getString("inode"), readPartFileIdentity(part)!!.inode)
            assertEquals(bInfo.getString("deviceId"), readPartFileIdentity(part)!!.deviceId)
            val afterRec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(rec.inode, afterRec.inode)
            assertNotEquals(afterRec.inode, bInfo.getString("inode"))
            assertTrue("original A (moved aside by fixture) also never deleted by migration", File(base, "original-A-aside.part").isFile)
            assertSourceUnchanged(src, "original-owned-part-content".toByteArray(), baseNow - 50_000L, srcSha)
            recordFix003Evidence("ttl_replaced_at_final_window_different_content_untouched", root, ledger, src, part.parentFile, part,
                org.json.JSONObject().put("replacement", bInfo).put("journalOriginalInodeStillRecorded", afterRec.inode))
        }
    }
    @Test fun ttlReplacedAtFinalWindowSameContentSameMtimeDifferentInodeStillNotDeleted() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "ttl-b.txt", "identical-same-content", baseNow, baseNow - 60_000L)
            val oldMtime = part.lastModified()
            val origBytes = part.readBytes()
            val origSha = sha256File(part)
            val aside = File(base, "orig-aside-for-ttl-b.part")
            val newIdRef = java.util.concurrent.atomic.AtomicReference<PartFileIdentity?>(null)
            val hookErr = java.util.concurrent.atomic.AtomicReference<Throwable?>(null)
            val mig = DownloadMigration(root, ledger, { baseNow + DownloadOutputs.PART_TTL_MS + 100_000L }, cleanupBeforeDeleteHook = {
                try {
                    Files.move(part.toPath(), aside.toPath())
                    part.writeBytes(origBytes)
                    assertTrue(part.setLastModified(oldMtime))
                    newIdRef.set(readPartFileIdentity(part)!!)
                } catch (t: Throwable) { hookErr.set(t); throw t }
            })
            mig.cleanupStalePartFiles()
            if (hookErr.get() != null) throw AssertionError("fixture hook failed", hookErr.get())
            assertTrue("replacement part must exist (aside original also exists)", part.isFile)
            assertTrue("aside original A still exists so kernel cannot have reused its inode", aside.isFile)
            val newId = newIdRef.get()!!
            assertNotEquals("new replacement must have a distinct inode while A inode is still alive", rec.inode, newId.inode)
            assertEquals("post-cleanup inode is still replacement inode (untouched)", newId.inode, readPartFileIdentity(part)!!.inode)
            assertArrayEquals(origBytes, part.readBytes())
            assertEquals(origSha, sha256File(part))
            assertEquals(oldMtime, part.lastModified())
            assertEquals(rec.inode, PendingPartJournal.forLedger(root, ledger).load().records.values.single().inode)
            val src = File(root.download("DSH-Go"), "ttl-b.txt")
            assertSourceUnchanged(src, "identical-same-content".toByteArray(), baseNow - 60_000L, sha256File(src))
            recordFix003Evidence("ttl_replaced_same_sha_same_mtime_at_final_window_new_inode_kept", root, ledger, src, part.parentFile, part,
                org.json.JSONObject().put("origJournalInode", rec.inode).put("newInode", newId.inode))
        }
    }
    @Test fun ttlSameDeviceInoNumbersSimulatedCollisionNotDeletedByNumbersAlone() {
        // Case A: identityReader lies and reports journal A's dev/ino for a different-content replacement.
        withTempDir { baseA ->
            val root = File(baseA, "storage").apply { mkdirs() }
            val ledger = File(baseA, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "coll-a.txt", "payload-collision-A", baseNow, baseNow - 90_000L)
            Files.move(part.toPath(), File(baseA, "collA-orig-aside.part").toPath())
            part.writeText("different-B-bytes-collision")
            assertTrue(part.setLastModified(baseNow - 12_345L))
            val bReal = readPartFileIdentity(part)!!
            val bMtime = part.lastModified()
            val mig = DownloadMigration(root, ledger, { baseNow + DownloadOutputs.PART_TTL_MS + 10_000L },
                identityReader = { PartFileIdentity(rec.deviceId!!, rec.inode!!) })
            mig.cleanupStalePartFiles()
            assertTrue(part.isFile)
            assertEquals("different-B-bytes-collision", part.readText())
            assertEquals(bReal.inode, readPartFileIdentity(part)!!.inode)
            assertEquals(bMtime, part.lastModified())
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            val srcA = File(root.download("DSH-Go"), "coll-a.txt")
            recordFix003Evidence("ttl_collision_caseA_spoofed_identity_reader_refused", root, ledger, srcA, part.parentFile, part,
                org.json.JSONObject().put("spoofedIdentityReader", true).put("partPreserved", true))
        }
        // Case B: journal deviceId/inode ALSO overwritten to B's exact real dev/ino (full numeric collision),
        // only recorded partSize/partSha256 differ -> native open-fd content binding refuses zero-move deletion.
        withTempDir { baseB ->
            val root = File(baseB, "storage").apply { mkdirs() }
            val ledger = File(baseB, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "coll-b.txt", "AAAA-B-original-content-1", baseNow, baseNow - 90_000L)
            assertTrue(part.delete())
            part.writeText("BBBB-B-different-12345!")
            assertTrue(part.setLastModified(baseNow - 42_000L))
            val bId = readPartFileIdentity(part)!!
            assertTrue(rec.partSha256 != sha256File(part))
            val jf = PendingPartJournal.journalFileFor(ledger)
            val raw = org.json.JSONObject(jf.readText(Charsets.UTF_8))
            val o = raw.getJSONArray("entries").getJSONObject(0)
            o.put("deviceId", bId.deviceId).put("inode", bId.inode)
            jf.writeText(raw.toString(), Charsets.UTF_8)
            val mig = DownloadMigration(root, ledger, { baseNow + DownloadOutputs.PART_TTL_MS + 10_000L })
            mig.cleanupStalePartFiles()
            assertTrue("numeric collision (identical dev/ino in journal AND on disk) must still NOT delete different content", part.isFile)
            assertEquals("BBBB-B-different-12345!", part.readText())
            assertEquals(bId.inode, readPartFileIdentity(part)!!.inode)
            assertEquals(baseNow - 42_000L, part.lastModified())
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            val srcB = File(root.download("DSH-Go"), "coll-b.txt")
            recordFix003Evidence("ttl_collision_caseB_identical_dev_ino_journal_collision_refused_by_sha", root, ledger, srcB, part.parentFile, part,
                org.json.JSONObject().put("devMatches", true).put("inodeMatches", true).put("contentDiffers", true))
        }
    }
    @Test fun eexistTargetConfirmedSameContentPartReplacedBeforeCleanupNotSkippedSameNorDeleted() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "same.txt", "shared-competitor-payload", baseNow, baseNow - 1000L)
            val src = File(root.download("DSH-Go"), "same.txt")
            val srcSha = sha256File(src)
            val target = File(part.parentFile, "same.txt")
            val realPub = NativeRenameNoReplacePublisher()
            var pubCalls = 0
            val pub = AtomicNoReplacePublisher { p, d, n, s, sh ->
                pubCalls++
                // Competitor writes identical content into target (new inode) then our real renameat2 gets EEXIST:
                Files.write(target.toPath(), src.readBytes())
                assertTrue(target.setLastModified(777L))
                realPub.publish(p, d, n, s, sh)
            }
            val hookRan = java.util.concurrent.atomic.AtomicBoolean(false)
            val b = DownloadMigration(root, ledger, { baseNow }, publisher = pub, beforeEexistCleanupHook = {
                hookRan.set(true)
                Files.move(part.toPath(), File(base, "partA-before-eexist-aside.part").toPath())
                part.writeText("foreign-B-swapped-before-eexist-cleanup")
                assertTrue(part.setLastModified(88_888L))
            }).runBatch()

            assertTrue(hookRan.get())
            assertEquals("part replaced before cleanup must NOT converge to skippedSame", 1, b.failed)
            assertEquals(0, b.skippedSame)
            assertEquals(0, b.copied)
            assertEquals(1, pubCalls)
            assertTrue("replaced .part MUST still exist", part.isFile)
            assertEquals("foreign-B-swapped-before-eexist-cleanup", part.readText())
            assertEquals(88_888L, part.lastModified())
            assertTrue(isRealRegular(part))
            val afterRec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(rec.inode, afterRec.inode)
            assertNotEquals(readPartFileIdentity(part)!!.inode, afterRec.inode)
            val entry = DownloadLedger(ledger).load().values.single()
            assertEquals("failed", entry.migrationStatus)
            assertTrue(entry.lastError.orEmpty().contains("eexist_part_retire_refused"))
            assertTrue(target.isFile)
            assertEquals("shared-competitor-payload", target.readText())
            assertEquals(777L, target.lastModified())
            assertFalse(File(target.parentFile, "same (2).txt").exists())
            assertSourceUnchanged(src, "shared-competitor-payload".toByteArray(), 1_700_000_000_000L - 1000L, srcSha)
            recordFix003Evidence("eexist_target_confirmed_part_replaced_before_cleanup_keeps_part_and_journal", root, ledger, src, part.parentFile, target,
                org.json.JSONObject().put("failed", b.failed).put("skippedSame", b.skippedSame).put("pubCalls", pubCalls)
                    .put("partIdentity", readPartFileIdentity(part)!!.inode).put("journalIdentity", afterRec.inode))
        }
    }

    private fun sourceOf(f: File): ByteArray = f.readBytes()

    @Test fun recoverySourcePartReplacedBeforeRealNativeRenameFailsClosedBeforeRename() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "rec.txt", "recover-original-A-payload", baseNow, baseNow - 5_000L)
            val src = File(root.download("DSH-Go"), "rec.txt")
            val srcSha = sha256File(src)
            val real = NativeRenameNoReplacePublisher()
            var calls = 0
            val wrappingPub = AtomicNoReplacePublisher { p, d, n, s, sh ->
                calls++
                Files.move(part.toPath(), File(base, "orig-A-held-during-publish.part").toPath())
                part.writeText("foreign-B-inserted-before-real-rename")
                assertTrue(part.setLastModified(55_555L))
                // Default publisher bridge isn't consulted (custom publisher used), so simulate a publisher
                // that delegates to NativeRenameNoReplacePublisher.publishBound with journal identity:
                real.publishBound(p, d, n, s, sh, rec.deviceId, rec.inode)
            }
            val mig = DownloadMigration(root, ledger, { baseNow }, publisher = wrappingPub)
            val b = mig.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.copied)
            assertEquals(1, calls)
            assertFalse("foreign replacement must NEVER be published to target", File(part.parentFile, "rec.txt").exists())
            assertTrue("foreign replacement at .part path must NOT be moved or deleted", part.isFile)
            assertEquals("foreign-B-inserted-before-real-rename", part.readText())
            assertEquals(55_555L, part.lastModified())
            val origHeld = File(base, "orig-A-held-during-publish.part")
            assertTrue(origHeld.isFile)
            assertEquals("recover-original-A-payload", origHeld.readText())
            assertEquals("rec.inode held by original inode A", rec.inode, readPartFileIdentity(origHeld)!!.inode)
            val jrec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(PendingPartJournal.STATUS_PUBLISH_FAILED, jrec.status)
            assertEquals(rec.inode, jrec.inode)
            assertSourceUnchanged(src, "recover-original-A-payload".toByteArray(), baseNow - 5_000L, srcSha)
            recordFix003Evidence("recovery_source_part_swapped_before_real_native_rename_fail_closed", root, ledger, src, part.parentFile, File(part.parentFile, "rec.txt"),
                org.json.JSONObject().put("pubCalls", calls).put("originalAInode", readPartFileIdentity(origHeld)!!.inode).put("foreignBStillAtPartPath", part.isFile))
        }
    }

    @Test fun concurrentCleanupRecoveryAndPublishMultipleInstancesKeepAllDataSafe() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val go = root.download("DSH-Go")
            val names = listOf("m1.txt", "m2.txt", "m3.txt")
            val expectedShaByName = mutableMapOf<String, String>()
            for ((i, n) in names.withIndex()) {
                val s = go.write(n, "payload-$n-unique-body", baseNow - 1000L + i)
                expectedShaByName[n] = sha256File(s)
            }
            val out = root.download(DownloadOutputs.NEW_SUBDIR)
            val seedPub = AtomicNoReplacePublisher { _, _, _, _, _ -> AtomicPublishResult(5, "EIO", "renameat2_noreplace", false) }
            assertEquals(3, DownloadMigration(root, ledger, { baseNow }, publisher = seedPub).runBatch().failed)
            assertEquals(3, PendingPartJournal.forLedger(root, ledger).load().records.size)
            val foreignMarker = File(out, ".foreign-unrelated.part").apply { writeText("foreign-untouched-marker"); setLastModified(1L) }
            val late = baseNow + DownloadOutputs.PART_TTL_MS + 500_000L
            val startGate = java.util.concurrent.CyclicBarrier(6)
            val errors = java.util.Collections.synchronizedList(mutableListOf<Throwable>())
            val threads = (1..6).map { idx ->
                Thread {
                    try {
                        startGate.await(10, TimeUnit.SECONDS)
                        val m = DownloadMigration(root, ledger, { late }, publisher = NativeRenameNoReplacePublisher())
                        repeat(3) {
                            if (idx % 2 == 0) m.cleanupStalePartFiles() else m.runBatch(limit = 10)
                        }
                    } catch (t: Throwable) {
                        errors.add(t)
                    }
                }
            }
            threads.forEach { it.start() }
            threads.forEach { it.join(20_000) }
            assertFalse("all concurrent threads must finish (no deadlock)", threads.any { it.isAlive })
            assertTrue("no thread threw exceptions: $errors", errors.isEmpty())

            for (n in names) {
                val s = File(go, n)
                assertTrue("legacy source must always be retained: $n", s.isFile)
                assertEquals(expectedShaByName[n], sha256File(s))
            }
            assertTrue(foreignMarker.isFile)
            assertEquals("foreign-untouched-marker", foreignMarker.readText())
            val publicFiles = out.listFiles()!!.filter { it.isFile && !it.name.startsWith(".") }
            val allowedShas = expectedShaByName.values.toSet()
            for (pf in publicFiles) {
                assertTrue("every published target must be complete content of one source (no partial/corrupted target)",
                    allowedShas.contains(sha256File(pf)))
            }
            // After quiesce, recovery converges all three sources (none can be lost because sources never deleted):
            val finalMig = DownloadMigration(root, ledger, { late }, publisher = NativeRenameNoReplacePublisher())
            finalMig.runBatch(limit = 20)
            val finalTargets = out.listFiles()!!.filter { it.isFile && !it.name.startsWith(".") }
            for (sha in expectedShaByName.values) {
                assertTrue("every source content must be present in new public output after convergence",
                    finalTargets.any { sha256File(it) == sha })
            }
            recordFix003Evidence("concurrent_cleanup_recovery_publish_multithread_data_safe", root, ledger,
                File(go, "m1.txt"), out, publicFiles.firstOrNull() ?: File(out, "m1.txt"),
                org.json.JSONObject().put("threadCount", 6).put("threadsAliveAfterJoin", threads.count { it.isAlive })
                    .put("publicTargetFilesCount", finalTargets.size).put("foreignMarkerIntact", foreignMarker.isFile))
        }
    }

    @Test fun retireTransportUnavailableFailsClosedWithZeroPathFallbackDelete() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "no-bridge.txt", "part-must-survive-bridge-outage", baseNow, baseNow - 20_000L)
            val src = File(root.download("DSH-Go"), "no-bridge.txt")
            val srcSha = sha256File(src)
            val origId = readPartFileIdentity(part)!!
            val partSha = sha256File(part)
            val partMtime = part.lastModified()
            val brokenRetire = PartRetireTransport { _, _, _, _, _, _, _, _ ->
                throw UnsatisfiedLinkError("simulated native retire transport unavailable")
            }
            val migCleanup = DownloadMigration(root, ledger, { baseNow + DownloadOutputs.PART_TTL_MS + 10_000L },
                retireTransport = brokenRetire)
            migCleanup.cleanupStalePartFiles()
            assertTrue(part.isFile)
            assertEquals("part-must-survive-bridge-outage", part.readText())
            assertEquals(partSha, sha256File(part))
            assertEquals(partMtime, part.lastModified())
            assertEquals(origId.inode, readPartFileIdentity(part)!!.inode)
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)

            // Also under EEXIST competitor target with same content (competitor target appears at publish time, not before precheck):
            val target = File(part.parentFile, "no-bridge.txt")
            val realPub = NativeRenameNoReplacePublisher()
            val b = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { p, d, n, s, sh ->
                    Files.write(target.toPath(), src.readBytes())
                    assertTrue(target.setLastModified(333L))
                    realPub.publish(p, d, n, s, sh)
                },
                retireTransport = brokenRetire).runBatch()
            assertEquals("EEXIST cleanup when retire transport throws must fail, NOT skippedSame", 1, b.failed)
            assertEquals(0, b.skippedSame)
            assertTrue(part.isFile)
            assertEquals(partSha, sha256File(part))
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            assertSourceUnchanged(src, "part-must-survive-bridge-outage".toByteArray(), baseNow - 20_000L, srcSha)
            recordFix003Evidence("safety_protocol_unavailable_retire_bridge_throws_fail_closed_no_fallback", root, ledger, src, part.parentFile, target,
                org.json.JSONObject().put("failed", b.failed).put("skippedSame", b.skippedSame).put("partStillExists", part.isFile))
        }
    }

    @Test fun ttlSymlinkSwapAtFinalWindowNeverFollowsOrDeletesSymlinkOrTarget() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "sym.txt", "symlink-window-owned-part", baseNow, baseNow - 30_000L)
            val src = File(root.download("DSH-Go"), "sym.txt")
            val srcSha = sha256File(src)
            val victim = File(base, "outside-victim.txt").apply { writeText("outside-victim-data"); setLastModified(4444L) }
            val victimId = readPartFileIdentity(victim)!!
            val victimMtime = victim.lastModified()
            val mig = DownloadMigration(root, ledger, { baseNow + DownloadOutputs.PART_TTL_MS + 50_000L }, cleanupBeforeDeleteHook = {
                Files.move(part.toPath(), File(base, "sym-orig-A-aside.part").toPath())
                Files.createSymbolicLink(part.toPath(), victim.toPath())
            })
            mig.cleanupStalePartFiles()
            assertTrue("symlink itself must NOT be unlinked", Files.isSymbolicLink(part.toPath()))
            assertTrue("outside symlink target must NOT be deleted", victim.isFile)
            assertEquals("outside-victim-data", victim.readText())
            assertEquals(victimMtime, victim.lastModified())
            assertEquals(victimId.inode, readPartFileIdentity(victim)!!.inode)
            val jrec = PendingPartJournal.forLedger(root, ledger).load().records.values.single()
            assertEquals(rec.inode, jrec.inode)
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            assertSourceUnchanged(src, "symlink-window-owned-part".toByteArray(), baseNow - 30_000L, srcSha)
            recordFix003Evidence("ttl_symlink_swap_at_final_window_no_follow_no_unlink_zero_claim", root, ledger, src, part.parentFile, victim,
                org.json.JSONObject().put("partStillSymlink", Files.isSymbolicLink(part.toPath())).put("victimInode", victimId.inode))
        }
    }
    @Test fun nonZeroRetireStatusDuringEexistKeepsPartAndJournalNeverSkippedSame() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val ledger = File(base, "private/downloads.json")
            val baseNow = 1_700_000_000_000L
            val (part, rec) = seedPublishFailedOwnedPart(root, ledger, "fr.txt", "status4-part", baseNow, baseNow - 50_000L)
            val src = File(root.download("DSH-Go"), "fr.txt")
            val srcSha = sha256File(src)
            val target = File(part.parentFile, "fr.txt")
            val realPub = NativeRenameNoReplacePublisher()
            val mig = DownloadMigration(root, ledger, { baseNow },
                publisher = AtomicNoReplacePublisher { p, d, n, s, sh ->
                    Files.write(target.toPath(), src.readBytes())
                    assertTrue(target.setLastModified(888L))
                    realPub.publish(p, d, n, s, sh)
                },
                retireTransport = PartRetireTransport { _, _, _, _, _, _, _, _ ->
                    arrayOf("4", "17", "retire_foreign_preserved_in_quarantine", "1", "0", "simulated foreign preserved")
                })
            val b = mig.runBatch()
            assertEquals(1, b.failed)
            assertEquals(0, b.skippedSame)
            assertEquals(0, b.copied)
            assertEquals(1, PendingPartJournal.forLedger(root, ledger).load().records.size)
            assertEquals(rec.inode, PendingPartJournal.forLedger(root, ledger).load().records.values.single().inode)
            assertTrue(part.isFile)
            assertEquals("status4-part", part.readText())
            assertTrue(target.isFile)
            assertEquals("status4-part", target.readText())
            assertEquals("failed", DownloadLedger(ledger).load().values.single().migrationStatus)
            assertSourceUnchanged(src, "status4-part".toByteArray(), baseNow - 50_000L, srcSha)
            recordFix003Evidence("nonzero_retire_status_retains_part_and_journal_no_skipped_same", root, ledger, src, part.parentFile, target,
                org.json.JSONObject().put("journalCount", 1).put("failed", b.failed).put("skippedSame", b.skippedSame))
        }
    }

    @Test fun readPartFileIdentityUsesNativeFstatDecimalDevInoNotFileKeyString() {
        withTempDir { dir ->
            val f = File(dir, "identity-probe.bin").apply { writeBytes(byteArrayOf(1, 2, 3, 4, 5)) }
            val id = readPartFileIdentity(f)!!
            assertTrue("deviceId must be canonical unsigned decimal st_dev", id.deviceId.matches(Regex("^[0-9]+$")))
            assertTrue("inode must be canonical unsigned decimal st_ino", id.inode.matches(Regex("^[0-9]+$")))
            val keyStr = Files.readAttributes(f.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS).fileKey()?.toString()
            assertNotEquals("must not use raw fileKey string format", keyStr, id.inode)
            // Cross-check against kernel unix attributes on Host Linux:
            val unixDev = (Files.getAttribute(f.toPath(), "unix:dev") as Number).toLong().toString()
            val unixIno = (Files.getAttribute(f.toPath(), "unix:ino") as Number).toLong().toString()
            assertEquals(unixDev, id.deviceId)
            assertEquals(unixIno, id.inode)
        }
    }
}
