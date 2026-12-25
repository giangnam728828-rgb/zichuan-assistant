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
        File(out, "existing.txt").writeText("do-not-touch")

        val batch = migration().runBatch()
        assertEquals(0, batch.copied)
        assertEquals(1, batch.failed)
        assertSourceUnchanged(src, "legacy-content".toByteArray(), 4321L, sha)
        assertEquals("do-not-touch", File(out, "existing.txt").readText())
        assertFalse(File(out, "keep.txt").exists())
        assertTrue(out.listFiles()!!.none { it.name.endsWith(".part") })
        val entry = DownloadLedger(ledger).load()["Download/DSH-Go/keep.txt"]
        assertEquals("failed", entry?.migrationStatus)
        assertTrue(entry?.lastError.orEmpty().contains("atomic_no_replace_bridge_unavailable"))
        assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/keep.txt") })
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
                out.write("fixed.txt", "pre-existing-winner", 999L)
                val src = go.write("fixed.txt", "source-data", 777L)
                val sha = sha256File(src)

                val batch = migration().runBatch()
                assertEquals("errno=$errno should fail once", 1, batch.failed)
                assertEquals(0, batch.copied)
                assertEquals("errno=$errno must not be retried", 1, callCount)
                assertSourceUnchanged(src, "source-data".toByteArray(), 777L, sha)
                assertEquals("pre-existing-winner", File(out, "fixed.txt").readText())
                assertTrue(out.listFiles()!!.none { it.name.endsWith(".part") })
                val entry = DownloadLedger(ledger).load()["Download/DSH-Go/fixed.txt"]
                assertEquals("failed", entry?.migrationStatus)
                val errText = entry?.lastError.orEmpty()
                assertTrue("lastError must preserve errno/stage: $errText", errText.contains("errno=$errno($name)") && errText.contains(stage))
                assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/fixed.txt") })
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
            assertSourceUnchanged(src, "durable-payload".toByteArray(), 555L, sha)
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/doc.txt"]
            assertEquals("failed", entry?.migrationStatus)
            assertTrue(entry?.lastError.orEmpty().contains("fsync_directory_post_publish"))
            // Ledger evidence incomplete -> legacy source must remain visible in listOutputs.
            assertTrue(migration().listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/doc.txt") })

            // Restart/next round with a fresh default migration: reconciles via skippedSame, no duplicate target.
            val fresh = DownloadMigration(root, ledger, nowMillis = { 1_700_000_100_000L })
            val second = fresh.runBatch()
            assertEquals(0, second.copied)
            assertEquals(1, second.skippedSame)
            assertEquals(0, second.failed)
            val outFiles = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}").listFiles()!!.filter { it.name == "doc.txt" }
            assertEquals(1, outFiles.size)
            assertEquals("durable-payload", outFiles[0].readText())
            assertSourceUnchanged(src, "durable-payload".toByteArray(), 555L, sha)
            assertTrue(fresh.listOutputs(3).none { (it["path"] as String).endsWith("/DSH-Go/doc.txt") })
        }
    }

    @Test fun ledgerSaveFailureAfterRealPublishKeepsTargetSourceAndListShowsLegacyUntilRecovered() {
        withTempDir { base ->
            val root = File(base, "storage").apply { mkdirs() }
            val privateDir = File(base, "private").apply { writeText("regular-file-blocking-mkdir") }
            // ledger path inside a regular file path forces save() to fail even when tests run as root.
            val ledgerFile = File(privateDir, "downloads.json")
            val go = root.download("DSH-Go")
            val src = go.write("a.txt", "A-payload", 1000L)
            val sha = sha256File(src)

            val mig1 = DownloadMigration(root, ledgerFile, nowMillis = { 1_700_000_000_000L })
            val first = mig1.runBatch()
            assertEquals(1, first.copied)
            assertEquals(0, first.failed)
            assertFalse(ledgerFile.exists())
            val published = File(root, "Download/${DownloadOutputs.NEW_SUBDIR}/a.txt")
            assertTrue(published.isFile)
            assertEquals("A-payload", published.readText())
            assertSourceUnchanged(src, "A-payload".toByteArray(), 1000L, sha)
            // New reader with no ledger evidence still lists the legacy source.
            assertTrue(mig1.listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/a.txt") })

            // Remove the blocker and run a fresh migration round: must not overwrite target or delete source.
            assertTrue(privateDir.delete())
            val mig2 = DownloadMigration(root, ledgerFile, nowMillis = { 1_700_000_100_000L })
            val second = mig2.runBatch()
            assertEquals(0, second.copied)
            assertEquals(1, second.skippedSame)
            assertEquals("A-payload", published.readText())
            assertSourceUnchanged(src, "A-payload".toByteArray(), 1000L, sha)
            assertFalse(mig2.listOutputs(3).any { (it["path"] as String).endsWith("/DSH-Go/a.txt") })
        }
    }

    @Test fun stalePartCleanupKeepsForeignSymlinkAndFreshParts() = withRoot { root, _, migration ->
        root.download("DSH-Go")
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        val now = 1_700_000_000_000L
        val staleOwned = File(out, "${DownloadOutputs.PART_PREFIX}stale${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("stale"); setLastModified(now - DownloadOutputs.PART_TTL_MS - 10_000L)
        }
        val foreignFresh = File(out, "${DownloadOutputs.PART_PREFIX}foreign${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("foreign"); setLastModified(now - 1000L)
        }
        val unrelated = File(out, "user-important.part").apply {
            writeText("user"); setLastModified(1L)
        }
        val outsideTarget = File(root, "outside-keep.txt").apply { writeText("outside") }
        val partLink = File(out, "${DownloadOutputs.PART_PREFIX}link${DownloadOutputs.PART_SUFFIX}")
        Files.createSymbolicLink(partLink.toPath(), outsideTarget.toPath())

        val nowClock = migration().cleanupStalePartFiles()
        assertNotNull(nowClock)
        // Also run a batch to verify normal run path applies the same policy.
        migration().runBatch()
        assertFalse("expired owned part cleaned", staleOwned.exists())
        assertTrue("fresh foreign part preserved", foreignFresh.isFile)
        assertEquals("foreign", foreignFresh.readText())
        assertTrue("non-journal .part name preserved", unrelated.isFile)
        assertTrue("part symlink itself untouched", Files.isSymbolicLink(partLink.toPath()))
        assertEquals("outside", outsideTarget.readText())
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
            out.write("hot.txt", "untouched", 10L)
            val src = go.write("hot.txt", "legacy", 20L)
            val sha = sha256File(src)
            val batch = migration().runBatch()
            assertEquals(0, batch.copied)
            assertEquals(1, batch.failed)
            assertEquals(DownloadOutputs.MAX_PUBLISH_ATTEMPTS, attempts.get())
            assertEquals(1000, attempts.get())
            assertEquals("untouched", File(out, "hot.txt").readText())
            assertEquals(listOf("hot.txt"), out.listFiles()!!.map { it.name })
            assertSourceUnchanged(src, "legacy".toByteArray(), 20L, sha)
            val entry = DownloadLedger(ledger).load()["Download/DSH-Go/hot.txt"]
            assertEquals("failed", entry?.migrationStatus)
            assertTrue(entry?.lastError.orEmpty().contains("too_many_atomic_collisions"))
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
}
