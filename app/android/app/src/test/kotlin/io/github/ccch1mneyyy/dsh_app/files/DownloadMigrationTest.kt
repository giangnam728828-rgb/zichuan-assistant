package io.github.ccch1mneyyy.dsh_app.files

import java.io.File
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
        PendingPartJournal.forLedger(root, ledger).put(
            OwnedPartRecord(
                id = "00000000-0000-4000-8000-00000000ab01",
                relativePath = orphan.relativeTo(root).path.replace(File.separatorChar, '/'),
                createdAt = 1L,
                status = PendingPartJournal.STATUS_READY,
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
        journal.put(OwnedPartRecord("00000000-0000-4000-8000-000000000001", staleOwned.relativeTo(root).path.replace(File.separatorChar, '/'), oldTime, PendingPartJournal.STATUS_READY))

        val ownedFresh = File(out, "${DownloadOutputs.PART_PREFIX}freshowned${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("fresh-owned"); setLastModified(now - 1000L)
        }
        journal.put(OwnedPartRecord("00000000-0000-4000-8000-000000000002", ownedFresh.relativeTo(root).path.replace(File.separatorChar, '/'), now - 1000L, PendingPartJournal.STATUS_READY))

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
}
