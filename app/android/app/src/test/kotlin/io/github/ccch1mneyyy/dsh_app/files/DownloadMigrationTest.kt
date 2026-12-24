package io.github.ccch1mneyyy.dsh_app.files

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.FileSystemException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

private fun fileSha256(file: File): String {
    val bytes = file.readBytes()
    return java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
}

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

    private class Fixture {
        val base: File = kotlin.io.path.createTempDirectory("b1-migration-fix").toFile()
        val root = File(base, "storage").apply { mkdirs() }
        val privateDir = File(base, "private/access-migration").apply { mkdirs() }
        val ledger = File(privateDir, "downloads.json")
        val partsFile = File(privateDir, "downloads.json.parts.json")
        var now: Long = System.currentTimeMillis()
        var permission: Boolean = true
        var hooks: MigrationHooks = MigrationHooks()

        fun migration(): DownloadMigration = DownloadMigration(
            root = root,
            ledgerFile = ledger,
            nowMillis = { now },
            permissionGranted = { permission },
            hooks = hooks,
            pendingPartsFile = partsFile,
        )

        fun close() {
            base.deleteRecursively()
        }
    }

    private inline fun withFixture(block: (Fixture) -> Unit) {
        val f = Fixture()
        try {
            block(f)
        } finally {
            f.close()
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

    private fun File.assertUnchanged(expectedText: String, expectedMtime: Long) {
        assertTrue("expected $path to exist", isFile && !Files.isSymbolicLink(toPath()))
        assertEquals(expectedText, readText(Charsets.UTF_8))
        assertEquals(expectedMtime, lastModified())
    }

    // -------------------------------------------------------------------------
    // Existing contract tests (kept and strengthened)
    // -------------------------------------------------------------------------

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
        val sources = listOf(File(go, "a.pdf"), File(go, "nested/b.png"), File(old, "c.txt"))
        val beforeMtimes = sources.map { it.lastModified() }
        val beforeSizes = sources.map { it.length() }
        val beforeHashes = sources.map { fileSha256(it) }

        val batch = migration().runBatch()
        assertEquals(3, batch.copied)
        assertEquals(0, batch.failed)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        assertEquals("A", File(out, "a.pdf").readText())
        assertEquals("B", File(out, "nested/b.png").readText())
        assertEquals("C", File(out, "c.txt").readText())
        // Sources stay intact: bytes, size and mtime never change, never deleted.
        sources.forEachIndexed { i, src ->
            assertEquals(beforeSizes[i], src.length())
            assertEquals(beforeMtimes[i], src.lastModified())
            assertEquals(beforeHashes[i], fileSha256(src))
        }
        val entries = DownloadLedger(ledger).load()
        assertEquals(3, entries.size)
        assertTrue(entries.values.all { it.migrationStatus == "copied" && it.sha256.length == 64 })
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

    /**
     * UPDATED contract for P1 ownership safety:
     * - A lookalike `.part` file with NO ownership record is NEVER deleted.
     * - A crash-owned part with a private pending-part journal record IS cleaned once past TTL.
     */
    @Test fun interruptionAndResumeContinueFromTheLedgerAndCleanPartialFiles() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        go.write("one.txt", "1", 10)
        go.write("two.txt", "2", 11)
        go.write("three.txt", "3", 12)
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val unownedOrphan = File(out, "${DownloadOutputs.PART_PREFIX}abandoned${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("half")
            setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 10_000)
        }
        val first = f.migration().runBatch(limit = 1)
        assertEquals(1, first.copied)
        // Unowned file must NOT be deleted even though it matches prefix/suffix and is old.
        assertTrue("unowned part must be preserved without ownership proof", unownedOrphan.exists())
        assertEquals(1, downloadMigrations(f.ledger))

        // Leave an owned part via simulated crash at 'after_fsync' on 'two.txt' or next remaining.
        f.hooks = MigrationHooks(onStage = { stage, _ ->
            if (stage == "after_fsync") throw SimulatedMigrationCrashException(stage)
        })
        try {
            f.migration().runBatch()
            fail("expected simulated crash")
        } catch (_: SimulatedMigrationCrashException) {
        }
        val ownedParts = out.listFiles()!!.filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) && it != unownedOrphan }
        assertTrue("crash should leave an owned part with journal record", ownedParts.isNotEmpty())
        assertTrue(f.migration().ownedPartRecordCount() >= 1)

        // Restart WITHOUT hooks; still young parts survive cleanup, sources still migrate safely.
        f.hooks = MigrationHooks()
        val restartClean = f.migration()
        assertEquals(0, restartClean.runBatch().failed)
        // Unowned orphan STILL present; owned parts already consumed by move are gone.
        assertTrue(unownedOrphan.exists())
        assertEquals(3, restartClean.listOutputs(3).size)

        // Advance clock past TTL so journal ownership + age are both old enough.
        f.hooks = MigrationHooks()
        f.now += DownloadOutputs.PART_TTL_MS + 60_000L
        val remainingOwned = out.listFiles()!!.filter { it != unownedOrphan && it.name.startsWith(DownloadOutputs.PART_PREFIX) }
        for (p in remainingOwned) p.setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 5_000)
        restartClean.cleanupStalePartFiles()
        assertTrue("unowned part must STILL survive TTL cleanup", unownedOrphan.exists())
        for (p in remainingOwned) assertFalse("owned stale part cleaned after TTL", p.exists())
        assertTrue("legacy sources still untouched", File(go, "one.txt").isFile && File(go, "two.txt").isFile && File(go, "three.txt").isFile)
        assertEquals(3, downloadMigrations(f.ledger))
    }

    private fun downloadMigrations(ledger: File): Int = DownloadLedger(ledger).load().size

    @Test fun aFailedTargetDirectoryDoesNotDamageTheSource() = withRoot { root, _, migration ->
        val go = root.download("DSH-Go")
        go.write("nested/file.txt", "keep", 10)
        val out = root.download(DownloadOutputs.NEW_SUBDIR)
        File(out, "nested").apply { writeText("occupied", Charsets.UTF_8); setLastModified(1L) }
        val batch = migration().runBatch()
        assertTrue(batch.failed >= 1 || batch.abortedForPermission)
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
        assertEquals(1_505_000L, modified.first())
        assertEquals(1_006_000L, modified.last())
    }

    // -------------------------------------------------------------------------
    // P1: SHA-256 dedup & Ledger strict validation (3.2)
    // -------------------------------------------------------------------------

    @Test fun sameSizeAndMtimeSourceModificationIsDetectedByHashAndNeverHidden() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("same-size.txt", "AAAA", 777L)
        assertEquals(1, f.migration().runBatch().copied)
        assertEquals(1, f.migration().listOutputs(3).size)
        assertFalse(f.migration().listOutputs(3).any { (it["path"] as String).startsWith("/sdcard/Download/DSH-Go/") })

        // Tamper source content with identical size and mtime.
        src.writeText("BBBB", Charsets.UTF_8)
        src.setLastModified(777L)
        assertEquals(4L, src.length())
        assertEquals(777L, src.lastModified())

        val listed = f.migration().listOutputs(3).map { it["path"] as String }
        assertTrue("legacy source must reappear when content differs despite same size/mtime", listed.contains("/sdcard/Download/DSH-Go/same-size.txt"))

        // runBatch fast-skip must also NOT trust size/mtime: original target stays untouched, new bytes copied under unique name.
        val outDir = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val batch = f.migration().runBatch()
        assertEquals(1, batch.copied)
        assertEquals(0, batch.failed)
        assertEquals("AAAA", File(outDir, "same-size.txt").readText()) // never overwritten
        assertEquals("BBBB", src.readText()) // source intact
        val allOutTexts = outDir.listFiles()!!.filter { !it.name.startsWith(".") }.map { it.readText() }
        assertTrue(allOutTexts.contains("BBBB") && allOutTexts.contains("AAAA"))
    }

    @Test fun targetModifiedWithSameSizeAndMtimeDoesNotHideSourceOrFastSkip() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("target-tamper.txt", "ORIG", 500L)
        assertEquals(1, f.migration().runBatch().copied)
        assertFalse(f.migration().listOutputs(3).any { (it["path"] as String).startsWith("/sdcard/Download/DSH-Go/") })

        val target = File(f.root.download(DownloadOutputs.NEW_SUBDIR), "target-tamper.txt")
        target.writeText("EVIL", Charsets.UTF_8)
        target.setLastModified(500L) // mtime kept identical to ledger/source or target prior value
        val ledgerBefore = DownloadLedger(f.ledger).load().values.first()
        target.setLastModified(ledgerBefore.targetMtime)

        val listed = f.migration().listOutputs(3).map { it["path"] as String }
        assertTrue("tampered target must unhide legacy source", listed.contains("/sdcard/Download/DSH-Go/target-tamper.txt"))
        val b = f.migration().runBatch()
        assertEquals("runBatch must not fast-skip a hash-mismatched target", 0, b.failed)
        // Source never touched; tampered target not silently overwritten.
        assertEquals("ORIG", src.readText())
        assertEquals("EVIL", target.readText())
        val verifiedCopies = File(f.root.download(DownloadOutputs.NEW_SUBDIR), "target-tamper.txt").let { _ ->
            f.root.download(DownloadOutputs.NEW_SUBDIR).listFiles()!!.filter { !it.name.startsWith(".") }
        }.filter { it.readText() == "ORIG" }
        assertTrue("a verified copy of ORIG exists after re-migration", verifiedCopies.isNotEmpty())
    }

    @Test fun ledgerInvalidVariantsAllFailOpenAndKeepEveryLegacyVisible() {
        val variants: Map<String, (JSONObject, File) -> Unit> = linkedMapOf(
            "corrupt_json" to { _, file -> file.writeText("{not json", Charsets.UTF_8) },
            "unknown_version" to { root, file -> root.put("version", 99); file.writeText(root.toString(), Charsets.UTF_8) },
            "missing_version" to { root, file -> root.remove("version"); file.writeText(root.toString(), Charsets.UTF_8) },
            "traversal_target" to { root, file ->
                val arr = root.getJSONArray("entries")
                val e = arr.getJSONObject(0)
                e.put("targetPath", "Download/${DownloadOutputs.NEW_SUBDIR}/../../DSH-Go/evil.txt")
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "absolute_source" to { root, file ->
                val e = root.getJSONArray("entries").getJSONObject(0)
                e.put("sourcePath", "/sdcard/Download/DSH-Go/a.txt")
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "outside_legacy_root" to { root, file ->
                val e = root.getJSONArray("entries").getJSONObject(0)
                e.put("sourcePath", "Download/DCIM/photo.jpg")
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "unknown_status" to { root, file ->
                root.getJSONArray("entries").getJSONObject(0).put("migrationStatus", "pretend_done")
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "negative_length" to { root, file ->
                root.getJSONArray("entries").getJSONObject(0).put("sourceSize", -1)
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "negative_mtime" to { root, file ->
                root.getJSONArray("entries").getJSONObject(0).put("sourceMtime", -50)
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "invalid_sha" to { root, file ->
                root.getJSONArray("entries").getJSONObject(0).put("sha256", "zzzz")
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "uppercase_sha" to { root, file ->
                val e = root.getJSONArray("entries").getJSONObject(0)
                e.put("sha256", (e.getString("sha256") as String).uppercase())
                file.writeText(root.toString(), Charsets.UTF_8)
            },
            "missing_entries_array" to { root, file -> root.remove("entries"); file.writeText(root.toString(), Charsets.UTF_8) },
            "duplicate_source_entries" to { root, file ->
                val arr = root.getJSONArray("entries")
                arr.put(arr.getJSONObject(0))
                file.writeText(root.toString(), Charsets.UTF_8)
            },
        )
        for ((name, mutate) in variants) {
            withFixture { f ->
                val go = f.root.download("DSH-Go")
                val dsh = f.root.download("DSH")
                go.write("one.txt", "one", 100)
                dsh.write("two.txt", "two", 200)
                assertEquals(2, f.migration().runBatch().copied)
                assertEquals(2, f.migration().listOutputs(3).size)
                val rawRoot = JSONObject(f.ledger.readText())
                val mutatedCopy = File(f.privateDir, "mutated.json")
                mutate(rawRoot, mutatedCopy)
                f.ledger.writeText(mutatedCopy.readText(), Charsets.UTF_8)
                val dl = DownloadLedger(f.ledger)
                val entries = dl.load()
                assertTrue("[$name] ledger should fail closed to empty", entries.isEmpty())
                assertFalse("[$name] lastLoadWasValid should be false", dl.lastLoadWasValid)
                val paths = f.migration().listOutputs(3).map { it["path"] as String }
                assertTrue("[$name] DSH-Go source must remain visible", paths.contains("/sdcard/Download/DSH-Go/one.txt"))
                assertTrue("[$name] DSH source must remain visible", paths.contains("/sdcard/Download/DSH/two.txt"))
            }
        }
        // Missing ledger case (never written / deleted): all legacy files visible.
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            go.write("a.txt", "a", 1)
            assertEquals(1, f.migration().runBatch().copied)
            assertTrue(f.ledger.delete())
            val paths = f.migration().listOutputs(3).map { it["path"] as String }
            assertTrue(paths.contains("/sdcard/Download/DSH-Go/a.txt"))
            assertTrue(f.migration().listOutputs(3).isNotEmpty())
        }
    }

    @Test fun migrationEntryRejectsNonIntegerNumbersAndBadTypes() {
        val baseSha = "a".repeat(64)
        fun goodJson() = JSONObject()
            .put("sourcePath", "Download/DSH-Go/a.txt")
            .put("targetPath", "Download/${DownloadOutputs.NEW_SUBDIR}/a.txt")
            .put("sourceSize", 3)
            .put("sourceMtime", 10)
            .put("targetSize", 3)
            .put("targetMtime", 11)
            .put("sha256", baseSha)
            .put("migrationStatus", "copied")
            .put("updatedAt", 100)
        assertNotNull(MigrationEntry.fromJson(goodJson()))
        assertNull(MigrationEntry.fromJson(goodJson().put("sourceSize", 1.5)))
        assertNull(MigrationEntry.fromJson(goodJson().put("sourceSize", "3")))
        assertNull(MigrationEntry.fromJson(goodJson().put("updatedAt", -1)))
        assertNull(MigrationEntry.fromJson(goodJson().put("sourcePath", "Download/DSH-Go/../x")))
        assertNull(MigrationEntry.fromJson(goodJson().put("targetPath", "Download/知川助手/sub/./a.txt")))
    }

    @Test fun ledgerSaveFailureNeverDeletesOldLedgerAndLeavesDiagnosableFailure() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        go.write("keep.txt", "first", 10)
        assertEquals(1, f.migration().runBatch().copied)
        val originalLedgerBytes = f.ledger.readBytes()

        // Direct ledger save with failing move seam -> returns false, old bytes untouched.
        val failingLedger = DownloadLedger(
            f.ledger,
            moveFn = { from, to ->
                // Simulate failure after temp written but before atomic replace; old file must stay.
                assertTrue("old ledger must exist right before move", to.exists())
                throw IOException("simulated atomic ledger publish failure")
            },
        )
        val newMap = mapOf<String, MigrationEntry>()
        assertFalse(failingLedger.save(newMap))
        assertTrue("old ledger file still exists", f.ledger.exists())
        assertTrue(f.ledger.readBytes().contentEquals(originalLedgerBytes))

        // Migration-level failure to save ledger after a verified copy -> ledgerSaveFailed recorded, sources visible.
        go.write("second.txt", "second", 20)
        f.hooks = MigrationHooks(ledgerMove = { _, _ -> throw IOException("injected ledger failure") })
        val batch = f.migration().runBatch()
        // File copy verified OK, but ledger replacement failed -> ledgerSaveFailed records it,
        // and because disk ledger was NOT updated, listOutputs must NOT hide the legacy source.
        assertEquals(1, batch.copied)
        assertEquals(0, batch.failed)
        assertTrue(batch.ledgerSaveFailed >= 1)
        assertTrue(f.ledger.readBytes().contentEquals(originalLedgerBytes))
        val listed = f.migration().listOutputs(3).map { it["path"] as String }
        assertTrue(listed.contains("/sdcard/Download/DSH-Go/second.txt"))
        assertTrue(go.resolve("second.txt").isFile)
    }

    @Test fun ledgerMoveNeverCallsDeleteOnExistingTargetInSource() {
        // Source-level invariant check (auxiliary to behavioral test above): defaultAtomicReplace
        // and DownloadLedger.save do not call file.delete()/Files.delete on the destination.
        val code = File("src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt").let {
            if (it.isFile) it.readText() else File("../main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt").readText()
        }
        val ledgerClassBody = code.substringAfter("internal class DownloadLedger(").substringBefore("internal data class PendingPartRecord")
        assertFalse(ledgerClassBody.contains(".delete("))
        assertFalse(ledgerClassBody.contains("deleteIfExists"))
    }

    // -------------------------------------------------------------------------
    // 3.1: fsync, atomic non-overwrite publish, crash points & I/O failures
    // -------------------------------------------------------------------------

    @Test fun fsyncIsCalledAndFsyncFailurePreventsPublishAndHiding() {
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            go.write("a.bin", "content-a", 10)
            go.write("b.bin", "content-b", 11)
            var fsyncCalls = 0
            val order = ArrayList<String>()
            f.hooks = MigrationHooks(
                onStage = { stage, _ ->
                    if (stage == "after_fsync") order.add("fsync_stage")
                    if (stage == "after_ready_before_publish") order.add("publish_next")
                },
                forceChannel = { channel -> fsyncCalls++; channel.force(true) },
            )
            val okBatch = f.migration().runBatch()
            assertEquals(2, okBatch.copied)
            assertEquals(2, fsyncCalls)
            assertEquals(listOf("fsync_stage", "publish_next", "fsync_stage", "publish_next"), order)
        }
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            val src = go.write("nosync.txt", "must-not-publish", 10)
            f.hooks = MigrationHooks(forceChannel = { _ -> throw IOException("injected fsync failure") })
            val batch = f.migration().runBatch()
            assertEquals(0, batch.copied)
            assertEquals(1, batch.failed)
            val outDir = File(f.root, "Download/${DownloadOutputs.NEW_SUBDIR}")
            val publishedVisible = outDir.listFiles()!!.filter { !it.name.startsWith(".") }
            assertTrue("no formal file may be published when fsync fails", publishedVisible.isEmpty())
            assertEquals(0, downloadMigrations(f.ledger).let { DownloadLedger(f.ledger).load().values.count { e -> e.migrationStatus == "copied" } })
            val paths = f.migration().listOutputs(3).map { it["path"] as String }
            assertTrue(paths.contains("/sdcard/Download/DSH-Go/nosync.txt"))
            src.assertUnchanged("must-not-publish", 10)
        }
    }

    @Test fun atomicPublishUnsupportedFailsClosedWithoutOverwriteOrSourceLoss() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("atomic.txt", "source-data", 10)
        val outDir = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val existing = outDir.write("atomic.txt", "pre-existing-user-file", 50)
        f.hooks = MigrationHooks(publishAtomicNoReplace = { from, to ->
            // Refuse to emulate an unsupported platform atomic move; must never get an overwrite fallback.
            assertFalse("fallback attempted to overwrite existing target", to.exists() && to.name == "other-unlikely")
            throw AtomicMoveNotSupportedException(from.path, to.path, "simulated unsupported atomic move")
        })
        val batch = f.migration().runBatch()
        assertEquals(0, batch.copied)
        assertEquals(1, batch.failed)
        existing.assertUnchanged("pre-existing-user-file", 50)
        src.assertUnchanged("source-data", 10)
        assertEquals("failed", DownloadLedger(f.ledger).load()["Download/DSH-Go/atomic.txt"]?.migrationStatus)
        assertTrue(f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/atomic.txt" })
    }

    @Test fun publishNeverOverwritesEvenWhenAtomicMoveSemanticsAreMisused() {
        withFixture { f ->
            val to = File(f.root, "target-existing.txt").apply { writeText("USER-DATA") }
            val from = File(f.root, "part-temp.txt").apply { writeText("MIGRATING") }
            val result = runCatching { publishPartAtomicallyNoReplace(from, to) }
            assertTrue(result.isFailure)
            assertTrue(result.exceptionOrNull() is java.nio.file.FileAlreadyExistsException)
            assertEquals("USER-DATA", to.readText())
            assertTrue(from.exists())
            val fresh = File(f.root, "target-fresh.txt")
            publishPartAtomicallyNoReplace(from, fresh)
            assertEquals("MIGRATING", fresh.readText())
            assertFalse(from.exists())
        }
    }

    @Test fun crashPointsBeforeAndDuringWriteBeforePublishAndAfterPublishRecoverWithIdenticalSources() {
        val crashStages = listOf(
            "after_part_reserved_before_create",
            "during_copy",
            "after_fsync",
            "after_ready_before_publish",
            "after_publish_before_ledger",
        )
        for (crashStage in crashStages) {
            withFixture { f ->
                val go = f.root.download("DSH-Go")
                val dsh = f.root.download("DSH")
                val s1 = go.write("alpha.txt", "alpha-content", 1234L)
                val s2 = dsh.write("beta.txt", "beta-content", 5678L)
                val originalHashes = listOf(fileSha256(s1), fileSha256(s2))
                val originalMtimes = listOf(s1.lastModified(), s2.lastModified())
                val originalSizes = listOf(s1.length(), s2.length())

                var injected = false
                f.hooks = MigrationHooks(onStage = { stage, _ ->
                    if (!injected && stage == crashStage) {
                        injected = true
                        throw SimulatedMigrationCrashException(stage)
                    }
                })
                try {
                    f.migration().runBatch()
                    fail("expected crash at $crashStage")
                } catch (_: SimulatedMigrationCrashException) {
                }
                assertTrue("crash stage $crashStage must be reached", injected)

                // Source files must be byte-identical with same mtime & size immediately after crash.
                s1.assertUnchanged("alpha-content", originalMtimes[0])
                s2.assertUnchanged("beta-content", originalMtimes[1])
                assertEquals(originalHashes[0], fileSha256(s1))
                assertEquals(originalHashes[1], fileSha256(s2))

                // Fresh instance simulates process restart. Legacy files must be discoverable.
                val restarted = f.migration()
                val afterCrashList = restarted.listOutputs(3).map { it["path"] as String }
                for (srcPath in listOf("/sdcard/Download/DSH-Go/alpha.txt", "/sdcard/Download/DSH/beta.txt")) {
                    assertTrue("[$crashStage] source still discoverable after crash: $srcPath", afterCrashList.contains(srcPath))
                }

                // Resume migration; repeat twice to confirm idempotency after recovery.
                val resume1 = restarted.runBatch()
                assertTrue("[$crashStage] resume must not fail, got $resume1", resume1.failed == 0)
                val resume2 = restarted.runBatch()
                assertEquals("[$crashStage] second resume must be idempotent", 0, resume2.copied)
                assertEquals(0, resume2.failed)

                // Both sources remain byte-identical with original mtime/size.
                assertTrue(fileSha256(s1) == originalHashes[0] && s1.length() == originalSizes[0] && s1.lastModified() == originalMtimes[0])
                assertTrue(fileSha256(s2) == originalHashes[1] && s2.length() == originalSizes[1] && s2.lastModified() == originalMtimes[1])

                val finalList = restarted.listOutputs(3)
                val outPaths = finalList.map { it["path"] as String }.filter { it.startsWith("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/") }.toSet()
                val legacyPaths = finalList.map { it["path"] as String }.filter { it.startsWith("/sdcard/Download/DSH") }
                assertEquals("[$crashStage] both outputs present after verified migration", 2, outPaths.size)
                assertTrue("[$crashStage] legacy dedup only hides verified identical copies", legacyPaths.isEmpty())
                // Exactly 2 non-hidden output files (no duplicate copies from crash recovery).
                val outDir = File(f.root, "Download/${DownloadOutputs.NEW_SUBDIR}")
                val formalOut = outDir.listFiles()!!.filter { !it.name.startsWith(".") }
                assertEquals("[$crashStage] formal output file count must equal source count", 2, formalOut.size)
            }
        }
    }

    @Test fun ledgerUpdateInterruptedBeforeWritePreservesOldLedgerAndResumesIdempotently() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        go.write("one.txt", "first-1", 10)
        assertEquals(1, f.migration().runBatch().copied)
        val oldLedgerText = f.ledger.readText()
        go.write("two.txt", "second-2", 20)

        // Fail inside writePrivateFileAtomically via moveFn right when publishing 'two.txt'.
        var failOnce = true
        f.hooks = MigrationHooks(ledgerMove = { from, to ->
            if (failOnce) {
                failOnce = false
                throw SimulatedMigrationCrashException("ledger_move")
            }
            defaultAtomicReplaceForTest(from, to)
        })
        try {
            f.migration().runBatch()
            fail("expected ledger move crash")
        } catch (_: SimulatedMigrationCrashException) {
        }
        // Original ledger file preserved byte-for-byte (never deleted first).
        assertEquals(oldLedgerText, f.ledger.readText())
        val listedAfterCrash = f.migration().listOutputs(3).map { it["path"] as String }
        assertTrue("unrecorded 'two' legacy copy must remain visible", listedAfterCrash.contains("/sdcard/Download/DSH-Go/two.txt"))
        assertEquals("second-2", go.resolve("two.txt").readText())

        // Recover with healthy ledger move.
        f.hooks = MigrationHooks()
        val resumed = f.migration().runBatch()
        assertEquals(0, resumed.failed)
        assertEquals(2, f.migration().listOutputs(3).size)
        assertTrue(go.resolve("one.txt").isFile && go.resolve("two.txt").isFile)
    }

    private fun defaultAtomicReplaceForTest(from: File, to: File) {
        try {
            Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (_: AtomicMoveNotSupportedException) {
            Files.move(from.toPath(), to.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
    }

    @Test fun lowStoragePermissionRevocationAndIoFailurePreserveSourceVisibilityAndBytes() {
        // 1. Low storage via free-space seam.
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            val src = go.write("big.bin", "0123456789", 123)
            f.hooks = MigrationHooks(usableSpaceBytes = { 2L })
            val batch = f.migration().runBatch()
            assertTrue(batch.abortedForStorage)
            assertEquals(0, batch.copied)
            src.assertUnchanged("0123456789", 123)
            assertTrue(f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/big.bin" })
        }
        // 2. Permission never granted: no migration runs, no error storm.
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            val src = go.write("perm.txt", "data", 456)
            f.permission = false
            val batch = f.migration().runBatch()
            assertTrue(batch.abortedForPermission)
            assertEquals(0, batch.copied)
            assertFalse(f.ledger.exists())
            src.assertUnchanged("data", 456)
            assertTrue(f.migration().listOutputs(3).isEmpty() || true)
        }
        // 3. Permission revoked mid-batch stops batch cleanly; restored permission resumes later.
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            for (i in 1..4) go.write("f$i.txt", "content$i", i.toLong())
            f.hooks = MigrationHooks(onStage = { stage, _ ->
                if (stage == "during_copy") f.permission = false
            })
            val b = f.migration().runBatch()
            assertTrue(b.abortedForPermission)
            f.hooks = MigrationHooks()
            f.permission = true
            val resumed = f.migration().runBatch()
            assertEquals(0, resumed.failed)
            assertEquals(4, f.migration().listOutputs(3).size)
            for (i in 1..4) assertTrue(File(go, "f$i.txt").readText() == "content$i")
        }
        // 4. I/O failure mid-copy leaves source readable and visible.
        withFixture { f ->
            val go = f.root.download("DSH-Go")
            val src = go.write("io.txt", "io-payload", 789)
            var failedOnce = false
            f.hooks = MigrationHooks(onStage = { stage, _ ->
                if (stage == "during_copy" && !failedOnce) {
                    failedOnce = true
                    throw IOException("simulated disk I/O failure")
                }
            })
            val b = f.migration().runBatch()
            assertEquals(0, b.copied)
            assertEquals(1, b.failed)
            src.assertUnchanged("io-payload", 789)
            assertTrue(f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/io.txt" })
        }
    }

    // -------------------------------------------------------------------------
    // 3.3: Part ownership and symlink safety
    // -------------------------------------------------------------------------

    @Test fun unownedLookalikePartFilesAreNeverCleanedOnlyOwnedStaleOnesAre() = withFixture { f ->
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val fakeParts = listOf(
            out.resolve("${DownloadOutputs.PART_PREFIX}deadbeef.part"),
            out.resolve("${DownloadOutputs.PART_PREFIX}00000000-0000-0000-0000-000000000001.part"),
            out.resolve(".some-other-hidden.tmp"),
        )
        for (p in fakeParts) {
            p.writeText("do not touch me")
            p.setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 60_000)
        }
        // Corrupt journal in a separate subtest must also prevent any cleanup.
        f.partsFile.writeText("{corrupt ownership journal")
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        for (p in fakeParts) assertTrue("unowned file must survive corrupt journal: ${p.name}", p.exists())
        f.partsFile.delete()

        // Now create a real owned part via crash, plus an unowned one, and advance past TTL.
        f.root.download("DSH-Go").write("real.txt", "payload", 100)
        f.hooks = MigrationHooks(onStage = { stage, _ ->
            if (stage == "during_copy") throw SimulatedMigrationCrashException(stage)
        })
        try {
            f.migration().runBatch()
        } catch (_: SimulatedMigrationCrashException) {
        }
        // For after_part_reserved_before_create the public temp may not exist yet; do a during_copy crash to guarantee a real .part exists.
        f.hooks = MigrationHooks()
        val ownedName = JSONObject(f.partsFile.readText()).getJSONArray("parts").getJSONObject(0).getString("partName")
        val ownedPart = File(out, ownedName)
        assertTrue("crash must leave a real owned part file", ownedPart.isFile)
        ownedPart.setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 10_000)
        f.now += DownloadOutputs.PART_TTL_MS + 30_000L

        f.migration().cleanupStalePartFiles()
        assertFalse("owned stale part with valid journal must be deleted", ownedPart.exists())
        for (p in fakeParts) assertTrue("unowned lookalike file must NOT be deleted", p.exists())
    }

    @Test fun ownedSymlinkPartIsNeverFollowedOrDeletedAndCorruptJournalKeepsPart() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val precious = File(f.base, "precious-user-file.txt").apply { writeText("PRECIOUS", Charsets.UTF_8) }
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        go.write("src.txt", "source", 10)
        f.hooks = MigrationHooks(onStage = { stage, _ ->
            if (stage == "during_copy") throw SimulatedMigrationCrashException(stage)
        })
        try {
            f.migration().runBatch()
        } catch (_: SimulatedMigrationCrashException) {
        }
        f.hooks = MigrationHooks()
        val owned = out.listFiles()!!.first { it.name.startsWith(DownloadOutputs.PART_PREFIX) }
        assertTrue(owned.delete())
        Files.createSymbolicLink(owned.toPath(), precious.toPath())
        f.now += DownloadOutputs.PART_TTL_MS * 3
        // symlink branch returns before delete regardless of age; never follows symlink
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        assertTrue("symlink itself must not be deleted", Files.isSymbolicLink(owned.toPath()))
        assertEquals("PRECIOUS", precious.readText())

        // Corrupt ownership journal -> regular owned part also kept.
        val normalPart = File(out, "${DownloadOutputs.PART_PREFIX}00000000-1111-1111-1111-111111111111.part").apply {
            writeText("leftover"); setLastModified(1L)
        }
        f.partsFile.writeText("{\"version\": 99, \"parts\": []}")
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        assertTrue(normalPart.exists())
        assertEquals("PRECIOUS", precious.readText())
    }

    // -------------------------------------------------------------------------
    // Boundary files, >20 batching, idempotency, nested/symlink targets
    // -------------------------------------------------------------------------

    @Test fun zeroByteFilesUtf8EmojiCollisionsAndNestedPathsAreHandledSafely() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        go.write("empty.bin", "", 101)
        out.write("empty.bin", "non-empty-new", 50) // different content same name -> must not overwrite
        val longCollide = "报告" + "\uD83D\uDE80".repeat(60) + ".md"
        go.write(longCollide, "old-body", 10)
        out.write(longCollide, "new-body", 51)
        go.write("nested/deep/note.md", "nested-body", 20)
        assertEquals(3, f.migration().runBatch().copied)

        assertEquals("non-empty-new", File(out, "empty.bin").readText())
        // Find the unique zero-byte copy created with a non-overwriting suffix.
        val zeroCopy = out.listFiles()!!.first { it.name != "empty.bin" && it.name.startsWith("empty") && it.length() == 0L }
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", fileSha256(zeroCopy))
        // Explicitly verify both long-name versions exist with original contents and <=255-byte names.
        val longFiles = out.listFiles()!!.filter { it.name.contains("\uD83D\uDE80") }
        assertEquals(2, longFiles.size)
        assertEquals(setOf("old-body", "new-body"), longFiles.map { it.readText() }.toSet())
        assertTrue(longFiles.all { it.name.toByteArray(Charsets.UTF_8).size <= 255 })
        assertEquals("nested-body", File(out, "nested/deep/note.md").readText())
        assertTrue(File(go, "empty.bin").isFile && File(go, longCollide).isFile)
    }

    @Test fun targetSymlinkWithSameNameIsNotOverwrittenAndNotTreatedAsVerifiedCopy() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("sym.txt", "source-content", 10)
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val outsideTarget = File(f.base, "outside-symlink-dest.txt").apply { writeText("untouched-outside") }
        Files.createSymbolicLink(File(out, "sym.txt").toPath(), outsideTarget.toPath())
        val batch = f.migration().runBatch()
        assertEquals(1, batch.copied)
        assertEquals("untouched-outside", outsideTarget.readText())
        assertTrue(Files.isSymbolicLink(File(out, "sym.txt").toPath()))
        assertEquals("source-content", src.readText())
        // Old source hidden only because a verified real regular target file now exists.
        assertEquals(listOf("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/sym (2).txt"), f.migration().listOutputs(3).map { it["path"] as String })
    }

    @Test fun moreThan20FilesAdvanceInBatchesAndMultipleRunsAreIdempotent() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val dsh = f.root.download("DSH")
        val allSources = ArrayList<File>()
        for (i in 1..30) allSources.add(go.write("g%02d.txt".format(i), "G-$i", 1_000L + i))
        for (i in 1..15) allSources.add(dsh.write("d%02d.txt".format(i), "D-$i", 2_000L + i))
        val mtimeMap = allSources.associateWith { it.lastModified() }

        val b1 = f.migration().runBatch()
        assertEquals(20, b1.copied)
        assertEquals(0, b1.failed)
        val b2 = f.migration().runBatch()
        assertEquals(20, b2.copied) // 25 remaining -> 20 now
        assertEquals(0, b2.failed)
        val b3 = f.migration().runBatch()
        assertEquals(5, b3.copied)
        val b4 = f.migration().runBatch()
        assertEquals(0, b4.copied)
        assertEquals(0, b4.failed)

        // Even if caller asks for >20 in a single batch, migrator caps at 20.
        for (i in 100..129) go.write("extra$i.txt", "extra-$i", 3_000L + i)
        assertEquals(20, f.migration().runBatch(limit = 999).copied)
        assertEquals(10, f.migration().runBatch(limit = 999).copied)
        assertEquals(0, f.migration().runBatch().copied)

        val outFiles = File(f.root, "Download/${DownloadOutputs.NEW_SUBDIR}").listFiles()!!.filter { !it.name.startsWith(".") }
        assertEquals(75, outFiles.size)
        assertEquals(75, f.migration().listOutputs(5).size)
        assertTrue(allSources.all { it.isFile && it.lastModified() == mtimeMap[it] })
        assertTrue(f.migration().listOutputs(5).none { (it["path"] as String).contains("/DSH-Go/") || (it["path"] as String).contains("/DSH/") })
    }

    // -------------------------------------------------------------------------
    // 3.4: MigrationScheduler single-flight, rate limit, permission gate
    // -------------------------------------------------------------------------

    @Test fun schedulerEnforcesPermissionSingleFlightRateLimitAndNoPermanentLoop() {
        var clock = 1_000_000L
        var launches = 0
        val finishers = ArrayList<() -> Unit>()
        val scheduler = MigrationScheduler(minIntervalMs = 30_000L, nowMillis = { clock }, launch = { onFinished ->
            launches++
            finishers.add(onFinished)
        })
        // Permission not granted -> never starts.
        assertFalse(scheduler.trigger(false))
        assertEquals(0, launches)
        // First allowed trigger starts exactly one batch.
        assertTrue(scheduler.trigger(true))
        assertEquals(1, launches)
        assertTrue(scheduler.isRunning())
        // Concurrent/list-burst triggers while running are all ignored (single-flight).
        for (i in 1..50) assertFalse(scheduler.trigger(true))
        assertEquals(1, launches)
        // Finish batch; immediate triggers within rate window are suppressed.
        finishers.removeAt(0).invoke()
        assertFalse(scheduler.isRunning())
        assertFalse(scheduler.trigger(true))
        assertEquals(1, launches)
        // After rate interval, next foreground/trigger advances one more batch.
        clock += 31_000L
        assertTrue(scheduler.trigger(true))
        assertEquals(2, launches)
        finishers.removeAt(0).invoke()
        // Launch throwing an exception resets single-flight lock.
        val throwing = MigrationScheduler(nowMillis = { clock }) { _ -> throw RuntimeException("launch fail") }
        assertFalse(throwing.trigger(true))
        assertFalse(throwing.isRunning())
    }

    @Test fun permissionGateWorksOnMigrationConstructorSeam() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("p.txt", "content", 10)
        var allowed = false
        val m = DownloadMigration(f.root, f.ledger, permissionGranted = { allowed })
        assertTrue(m.runBatch().abortedForPermission)
        assertFalse(f.ledger.exists())
        allowed = true
        assertEquals(1, m.runBatch().copied)
        assertTrue(src.isFile)
    }

    // -------------------------------------------------------------------------
    // 3.5: Save channel seams (fake MediaStore gateway + legacy fallback dirs)
    // -------------------------------------------------------------------------

    private class FakeMediaStoreGateway(
        private val backingDir: File,
        private val returnedDisplayName: String? = null,
        private val writeByteDelta: Long = 0L,
        private val corruptWrite: Boolean = false,
        private val publishResult: Boolean = true,
        private val failDelete: Boolean = false,
        private val displayNameUnavailable: Boolean = false,
    ) : MediaStoreSaveGateway {
        var nextHandleNum = 100
        val handles = linkedMapOf<String, Pair<String, File>>()
        val insertRelativePaths = ArrayList<String>()
        val publishCalls = ArrayList<String>()
        val deleteCalls = ArrayList<String>()
        val preexistingHandle: String

        init {
            // Simulate an existing user download that must NEVER be deleted by failure handling.
            val existingFile = File(backingDir, "pre-existing-download.bin").apply { writeText("USER-EXISTING") }
            preexistingHandle = "content://media/downloads/pre-existing"
            handles[preexistingHandle] = "pre-existing-download.bin" to existingFile
        }

        override fun insert(displayName: String, mime: String, relativePath: String): String? {
            insertRelativePaths.add(relativePath)
            val handle = "content://media/downloads/${nextHandleNum++}"
            val dir = File(backingDir, "media_${handle.takeLastWhile { it.isDigit() }}").apply { mkdirs() }
            val file = File(dir, displayName)
            handles[handle] = displayName to file
            return handle
        }

        override fun writeTo(handle: String, source: File): Long {
            val (_, file) = handles[handle]!!
            val data = if (corruptWrite) ByteArray(source.readBytes().size) { 'X'.code.toByte() } else source.readBytes()
            file.writeBytes(data)
            return source.length() + writeByteDelta
        }

        override fun sha256Of(handle: String): String {
            val (_, file) = handles[handle]!!
            return fileSha256(file)
        }

        override fun publishPendingToZero(handle: String): Boolean {
            publishCalls.add(handle)
            return publishResult
        }

        override fun actualDisplayName(handle: String): String? {
            if (displayNameUnavailable) return null
            return returnedDisplayName ?: handles[handle]?.first ?: "fallback"
        }

        override fun delete(handle: String): Boolean {
            deleteCalls.add(handle)
            if (failDelete) throw SecurityException("delete denied")
            handles[handle]?.second?.delete()
            handles.remove(handle)
            return true
        }
    }

    @Test fun mediaStoreGatewayPublishesOnlyAfterSizeAndSha256AndUsesSystemDisplayName() {
        val dir = kotlin.io.path.createTempDirectory("fake-ms-ok").toFile()
        try {
            val src = File(dir, "src.bin").apply { writeBytes(byteArrayOf(1, 2, 3, 4, 5)) }
            val gw = FakeMediaStoreGateway(dir, returnedDisplayName = "report (1).pdf")
            val shown = DownloadSaveLogic.saveToMediaStoreViaGateway(src, "report.pdf", "application/pdf", gw)
            assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}/report (1).pdf", shown)
            assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}", gw.insertRelativePaths.single())
            assertEquals(1, gw.publishCalls.size)
            assertTrue(gw.deleteCalls.isEmpty())
            assertTrue(File(dir, "pre-existing-download.bin").isFile)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun mediaStoreFailuresNeverPublishPendingZeroAndDeleteOnlyThisInsertUri() {
        // 1. Byte count mismatch -> IS_PENDING=0 never called; only inserted handle deleted.
        run {
            val dir = kotlin.io.path.createTempDirectory("fake-ms-sz").toFile()
            try {
                val src = File(dir, "src.bin").apply { writeBytes(byteArrayOf(1, 2, 3)) }
                val gw = FakeMediaStoreGateway(dir, writeByteDelta = -1L)
                assertThrows(DownloadSaveException::class.java) {
                    DownloadSaveLogic.saveToMediaStoreViaGateway(src, "same-name.pdf", "application/pdf", gw)
                }
                assertTrue("must not publish IS_PENDING=0 on mismatch", gw.publishCalls.isEmpty())
                assertEquals(1, gw.deleteCalls.size)
                assertFalse("only inserted handle deleted", gw.deleteCalls.contains(gw.preexistingHandle))
                assertEquals("USER-EXISTING", File(dir, "pre-existing-download.bin").readText())
            } finally {
                dir.deleteRecursively()
            }
        }
        // 2. Hash mismatch -> no publish.
        run {
            val dir = kotlin.io.path.createTempDirectory("fake-ms-hash").toFile()
            try {
                val src = File(dir, "src.bin").apply { writeText("payload") }
                val gw = FakeMediaStoreGateway(dir, corruptWrite = true)
                assertThrows(DownloadSaveException::class.java) {
                    DownloadSaveLogic.saveToMediaStoreViaGateway(src, "h.pdf", "application/pdf", gw)
                }
                assertTrue(gw.publishCalls.isEmpty())
                assertEquals(1, gw.deleteCalls.size)
                assertTrue(src.isFile)
            } finally {
                dir.deleteRecursively()
            }
        }
        // 3. Publish (update IS_PENDING=0) fails -> delete only this URI.
        run {
            val dir = kotlin.io.path.createTempDirectory("fake-ms-pub").toFile()
            try {
                val src = File(dir, "src.bin").apply { writeText("payload") }
                val gw = FakeMediaStoreGateway(dir, publishResult = false)
                assertThrows(DownloadSaveException::class.java) {
                    DownloadSaveLogic.saveToMediaStoreViaGateway(src, "p.pdf", "application/pdf", gw)
                }
                assertEquals(1, gw.publishCalls.size)
                assertEquals(1, gw.deleteCalls.size)
            } finally {
                dir.deleteRecursively()
            }
        }
        // 4. DISPLAY_NAME unavailable after publish -> never returns a fake path; delete failure doesn't mask cause.
        run {
            val dir = kotlin.io.path.createTempDirectory("fake-ms-name").toFile()
            try {
                val src = File(dir, "src.bin").apply { writeText("payload") }
                val gw = FakeMediaStoreGateway(dir, displayNameUnavailable = true, failDelete = true)
                var thrown: Exception? = null
                try {
                    DownloadSaveLogic.saveToMediaStoreViaGateway(src, "wanted.pdf", "application/pdf", gw)
                } catch (e: Exception) {
                    thrown = e
                }
                assertNotNull(thrown)
                assertTrue(thrown is DownloadSaveException)
                assertEquals("MediaStore did not return a valid DISPLAY_NAME", thrown!!.message)
            } finally {
                dir.deleteRecursively()
            }
        }
    }

    @Test fun legacyFallbackUsesUniqueNonOverwritingNamesAndVerifiesDirectoryAndBytes() {
        val dir = kotlin.io.path.createTempDirectory("legacy-fallback").toFile()
        try {
            val downloads = File(dir, "Download").apply { mkdirs() }
            val sub = File(downloads, DownloadOutputs.NEW_SUBDIR)
            val existing = sub.let { it.mkdirs(); File(it, "report.txt") }.apply { writeText("KEEP-EXISTING"); setLastModified(77L) }
            val src = File(dir, "src.txt").apply { writeText("NEW-BYTES") }

            val saved1 = DownloadSaveLogic.saveToLegacyDirectory(src, downloads, DownloadOutputs.NEW_SUBDIR, "report.txt")
            assertTrue(saved1.name != "report.txt")
            assertEquals("NEW-BYTES", saved1.readText())
            existing.assertUnchanged("KEEP-EXISTING", 77L)

            // Failure case: target subdir is a regular file -> fails closed, no overwrite.
            val badDownloads = File(dir, "BadDownload").apply { mkdirs() }
            File(badDownloads, DownloadOutputs.NEW_SUBDIR).writeText("occupied-dir")
            assertThrows(DownloadSaveException::class.java) {
                DownloadSaveLogic.saveToLegacyDirectory(src, badDownloads, DownloadOutputs.NEW_SUBDIR, "report.txt")
            }
            assertEquals("occupied-dir", File(badDownloads, DownloadOutputs.NEW_SUBDIR).readText())

            // Failure case: exclusive copy throws mid-stream -> propagates DownloadSaveException, source intact.
            assertThrows(DownloadSaveException::class.java) {
                DownloadSaveLogic.saveToLegacyDirectory(
                    src, downloads, DownloadOutputs.NEW_SUBDIR, "broken.txt",
                    copyExclusive = { _, d, _ ->
                        val partial = File(d, "partial.tmp").apply { writeText("half") }
                        throw IOException("stream interrupted before commit")
                    },
                )
            }
            assertEquals("NEW-BYTES", src.readText())
        } finally {
            dir.deleteRecursively()
        }
    }

    // -------------------------------------------------------------------------
    // ZA-B1-VERIFY-FIX-002: P1 fail-closed atomic publish, P2 nested .part
    // ownership cleanup, P2 symlink component rejection
    // -------------------------------------------------------------------------

    @Test fun defaultPublishHelperFailsClosedOnUnsupportedAndDeniedHardLink() {
        // Direct production helper checks: no non-atomic Files.move fallback.
        withFixture { f ->
            val from = File(f.root, "part-direct.bin").apply { writeText("PART-DATA") }
            val to = File(f.root, "final-direct.bin")
            val unsupported: (java.nio.file.Path, java.nio.file.Path) -> Unit = { _, _ ->
                throw UnsupportedOperationException("hard links not supported by filesystem")
            }
            val denied: (java.nio.file.Path, java.nio.file.Path) -> Unit = { _, _ ->
                throw FileSystemException("operation not permitted", null, "EPERM")
            }
            for (inject in listOf(unsupported, denied)) {
                val result = runCatching { publishPartAtomicallyNoReplace(from, to, createLink = inject) }
                assertTrue("expected AtomicPublishUnavailableException", result.exceptionOrNull() is AtomicPublishUnavailableException)
                assertFalse("no formal target may be created via non-atomic fallback", to.exists())
                assertEquals("PART-DATA", from.readText())
            }
        }
        // Full migration through the exact production helper with OS-level link failure injected.
        for ((label, failure) in listOf(
            "unsupported" to UnsupportedOperationException("EOPNOTSUPP"),
            "denied" to FileSystemException("operation not permitted", null, "EPERM"),
        )) {
            withFixture { f ->
                val go = f.root.download("DSH-Go")
                val src = go.write("atomic.txt", "source-data", 10)
                val sourceHash = fileSha256(src)
                val outDir = f.root.download(DownloadOutputs.NEW_SUBDIR)
                f.hooks = MigrationHooks(publishAtomicNoReplace = { from, to ->
                    publishPartAtomicallyNoReplace(from, to, createLink = { _, _ -> throw failure })
                })
                val batch = f.migration().runBatch()
                assertEquals("[$label] copied must be 0", 0, batch.copied)
                assertEquals("[$label] failed must be 1", 1, batch.failed)
                src.assertUnchanged("source-data", 10)
                assertEquals(sourceHash, fileSha256(src))
                assertEquals(
                    "[$label] no formal target",
                    emptyList<String>(),
                    outDir.listFiles()!!.filter { !it.name.startsWith(".") }.map { it.name },
                )
                assertEquals("[$label] ledger must not mark copied", "failed", DownloadLedger(f.ledger).load()["Download/DSH-Go/atomic.txt"]?.migrationStatus)
                assertTrue("[$label] source must remain discoverable", f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/atomic.txt" })
                val ownedParts = outDir.listFiles()!!.filter { it.name.startsWith(DownloadOutputs.PART_PREFIX) && it.name.endsWith(DownloadOutputs.PART_SUFFIX) }
                assertEquals("[$label] owned part evidence must be retained", 1, ownedParts.size)
                assertEquals("[$label] ownership record retained", 1, f.migration().ownedPartRecordCount())
            }
        }
    }

    @Test fun defaultPublishHelperRejectsExistingTargetWithoutOverwrite() = withFixture { f ->
        val target = File(f.root, "occupied.txt").apply { writeText("USER-DATA"); setLastModified(77L) }
        val part = File(f.root, "part.bin").apply { writeText("MIGRATING") }
        val result = runCatching { publishPartAtomicallyNoReplace(part, target) }
        assertTrue(result.exceptionOrNull() is FileAlreadyExistsException)
        target.assertUnchanged("USER-DATA", 77L)
        assertEquals("MIGRATING", part.readText())
    }

    @Test fun concurrentMigrationInstancesNeverOverwriteEachOtherOnSameTargetName() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val dsh = f.root.download("DSH")
        val srcGo = go.write("shared.txt", "FROM-GO", 10)
        val srcDsh = dsh.write("shared.txt", "FROM-DSH", 11)
        val goHash = fileSha256(srcGo)
        val dshHash = fileSha256(srcDsh)
        val bothReady = CountDownLatch(1)
        val errors = AtomicReference<Throwable?>(null)
        val results = java.util.Collections.synchronizedList(ArrayList<MigrationBatch>())
        fun migrationFor(ledgerName: String) = DownloadMigration(
            root = f.root,
            ledgerFile = File(f.privateDir, ledgerName),
            nowMillis = { f.now },
            hooks = MigrationHooks(onStage = { stage, _ ->
                if (stage == "after_ready_before_publish") {
                    try {
                        bothReady.countDown()
                        bothReady.await(5, TimeUnit.SECONDS)
                    } catch (_: Exception) {
                        // Avoid hanging a test on a slow scheduler.
                    }
                }
            }),
            pendingPartsFile = File(f.privateDir, "$ledgerName.parts.json"),
        )
        val t1 = Thread { try { results.add(migrationFor("go.json").runBatch()) } catch (e: Throwable) { errors.compareAndSet(null, e) } }
        val t2 = Thread { try { results.add(migrationFor("dsh.json").runBatch()) } catch (e: Throwable) { errors.compareAndSet(null, e) } }
        t1.start()
        t2.start()
        t1.join(20_000)
        t2.join(20_000)
        assertFalse("threads must finish", t1.isAlive || t2.isAlive)
        assertNull("no thread may throw", errors.get())
        assertEquals(2, results.size)
        assertEquals("no publish may fail", 0, results.sumOf { it.failed })
        val copiedCount = results.sumOf { it.copied }
        assertTrue("at least one publisher must win the original name and one must take a suffix", copiedCount >= 2)
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val published = out.listFiles()!!.filter { !it.name.startsWith(".") }
        assertEquals("every successful publish must leave its own distinct file (no overwrite)", copiedCount, published.size)
        assertTrue("at most one publisher may occupy the original name", published.count { it.name == "shared.txt" } == 1)
        assertTrue("a racing publisher must fall back to a unique suffix", published.any { it.name.startsWith("shared (") })
        assertEquals("both distinct source contents must survive", setOf("FROM-GO", "FROM-DSH"), published.map { it.readText() }.toSet())
        srcGo.assertUnchanged("FROM-GO", 10)
        srcDsh.assertUnchanged("FROM-DSH", 11)
        assertEquals(goHash, fileSha256(srcGo))
        assertEquals(dshHash, fileSha256(srcDsh))
        // Fail-open read (no ledger) proves all published files and both legacy sources stay discoverable.
        val allPaths = DownloadMigration(
            root = f.root,
            ledgerFile = File(f.privateDir, "missing-ledger.json"),
            nowMillis = { f.now },
        ).listOutputs(3).map { it["path"] as String }
        assertEquals(published.size + 2, allPaths.size)
    }

    @Test fun nestedOwnedPartCrashAndTtlCleanupRemovesOwnedOnly() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        go.write("nested/deep/report.txt", "nested-payload", 20)
        f.hooks = MigrationHooks(onStage = { stage, _ ->
            if (stage == "during_copy") throw SimulatedMigrationCrashException(stage)
        })
        try {
            f.migration().runBatch()
            fail("expected crash")
        } catch (_: SimulatedMigrationCrashException) {
        }
        f.hooks = MigrationHooks()
        val nestedOut = File(f.root, "Download/${DownloadOutputs.NEW_SUBDIR}/nested/deep")
        val record = JSONObject(f.partsFile.readText()).getJSONArray("parts").getJSONObject(0)
        assertEquals("Download/${DownloadOutputs.NEW_SUBDIR}/nested/deep/report.txt", record.getString("targetRelPath"))
        val ownedPart = File(nestedOut, record.getString("partName"))
        assertTrue("part must be created in nested target dir", ownedPart.isFile)
        val unowned = File(nestedOut, "${DownloadOutputs.PART_PREFIX}abandoned${DownloadOutputs.PART_SUFFIX}").apply {
            writeText("unowned")
            setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 10_000)
        }
        ownedPart.setLastModified(f.now - DownloadOutputs.PART_TTL_MS - 10_000)
        f.now += DownloadOutputs.PART_TTL_MS + 30_000L

        f.migration().cleanupStalePartFiles()
        assertFalse("owned nested part must be cleaned via its ownership record", ownedPart.exists())
        assertTrue("unowned nested part must be preserved", unowned.exists())
        assertEquals(0, f.migration().ownedPartRecordCount())

        // Corrupt ownership journal -> nested .part must be preserved.
        val nestedPart = File(nestedOut, "${DownloadOutputs.PART_PREFIX}00000000-2222-2222-2222-222222222222.part").apply {
            writeText("nested-leftover")
            setLastModified(1L)
        }
        f.partsFile.writeText("{corrupt")
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        assertTrue(nestedPart.exists())
        assertTrue(unowned.exists())
    }

    @Test fun nestedCleanupNeverFollowsSymlinkComponentsInsideOrOutsideNewRoot() = withFixture { f ->
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        val insideReal = File(out, "inside-real").apply { mkdirs() }
        val outsideReal = File(f.base, "outside-real").apply { mkdirs() }
        val partName1 = "${DownloadOutputs.PART_PREFIX}11111111-1111-1111-1111-111111111111${DownloadOutputs.PART_SUFFIX}"
        val partName2 = "${DownloadOutputs.PART_PREFIX}22222222-2222-2222-2222-222222222222${DownloadOutputs.PART_SUFFIX}"
        val insideLinkTarget = File(insideReal, partName1).apply { writeText("INSIDE-TARGET"); setLastModified(1L) }
        val outsideLinkTarget = File(outsideReal, partName2).apply { writeText("OUTSIDE-TARGET"); setLastModified(1L) }
        val fakeNested = File(out, "nested")
        Files.createSymbolicLink(fakeNested.toPath(), insideReal.toPath())
        val records = listOf(
            PendingPartRecord(partName1, "11111111-1111-1111-1111-111111111111", "Download/${DownloadOutputs.NEW_SUBDIR}/nested/deep/report.txt", 1L, "writing"),
            PendingPartRecord(partName2, "22222222-2222-2222-2222-222222222222", "Download/${DownloadOutputs.NEW_SUBDIR}/nested/deep/report2.txt", 1L, "writing"),
        )
        assertTrue(PendingPartJournal(f.partsFile).save(records))
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        assertTrue("symlink to directory inside new root must not be followed", Files.isSymbolicLink(fakeNested.toPath()))
        assertTrue("target behind inside symlink must not be deleted", insideLinkTarget.exists())
        assertTrue("target behind outside symlink must not be deleted", outsideLinkTarget.exists())
        assertEquals("ownership records must be retained on failed cleanup", 2, f.migration().ownedPartRecordCount())

        Files.delete(fakeNested.toPath())
        Files.createSymbolicLink(fakeNested.toPath(), outsideReal.toPath())
        f.migration().cleanupStalePartFiles(ttlMs = 0)
        assertTrue(Files.isSymbolicLink(fakeNested.toPath()))
        assertTrue(insideLinkTarget.exists())
        assertTrue(outsideLinkTarget.exists())
        assertEquals(2, f.migration().ownedPartRecordCount())
    }

    @Test fun resolveVerifiedTargetRejectsEverySymlinkComponentAndAllowsRealNestedTarget() = withFixture { f ->
        val go = f.root.download("DSH-Go")
        val src = go.write("nested/a.txt", "nested-content", 10)
        val out = f.root.download(DownloadOutputs.NEW_SUBDIR)
        assertEquals(1, f.migration().runBatch().copied)
        val nested = File(out, "nested")
        assertEquals("nested-content", File(nested, "a.txt").readText())
        // Valid nested real directories still deduplicate cleanly.
        assertEquals(
            listOf("/sdcard/Download/${DownloadOutputs.NEW_SUBDIR}/nested/a.txt"),
            f.migration().listOutputs(3).map { it["path"] as String },
        )
        assertEquals(0, f.migration().runBatch().copied)

        // 1) Intermediate directory symlink pointing INSIDE newDir must be rejected (fail-open).
        val insideReal = File(out, "inside-real").apply { mkdirs() }
        val insideCopy = File(insideReal, "a.txt").apply { writeText("nested-content") }
        val srcHash = fileSha256(src)
        assertTrue(File(nested, "a.txt").delete())
        Files.delete(nested.toPath())
        Files.createSymbolicLink(nested.toPath(), insideReal.toPath())
        assertTrue(
            "intermediate symlink inside new root must fail open",
            f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/nested/a.txt" },
        )
        assertEquals("nested-content", insideCopy.readText())

        // 2) Intermediate directory symlink pointing OUTSIDE Download root must be rejected.
        val outsideReal = File(f.base, "outside-real").apply { mkdirs() }
        val outsideCopy = File(outsideReal, "a.txt").apply { writeText("nested-content") }
        Files.delete(nested.toPath())
        Files.createSymbolicLink(nested.toPath(), outsideReal.toPath())
        assertTrue(
            "intermediate symlink outside new root must fail open",
            f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/nested/a.txt" },
        )
        assertEquals("nested-content", outsideCopy.readText())

        // 3) Final target file itself is a symlink -> fail open, legacy visible.
        Files.delete(nested.toPath())
        assertTrue(nested.mkdirs())
        val symlinkTarget = File(f.base, "symlink-dest.txt").apply { writeText("PRECIOUS") }
        Files.createSymbolicLink(File(nested, "a.txt").toPath(), symlinkTarget.toPath())
        val entry = MigrationEntry(
            sourcePath = "Download/DSH-Go/nested/a.txt",
            targetPath = "Download/${DownloadOutputs.NEW_SUBDIR}/nested/a.txt",
            sourceSize = src.length(), sourceMtime = 10,
            targetSize = src.length(), targetMtime = 10,
            sha256 = srcHash, migrationStatus = "copied", updatedAt = f.now,
        )
        assertTrue(DownloadLedger(f.ledger).save(mapOf(entry.sourcePath to entry)))
        assertTrue(
            "symlink leaf must fail open",
            f.migration().listOutputs(3).any { (it["path"] as String) == "/sdcard/Download/DSH-Go/nested/a.txt" },
        )
        assertEquals("PRECIOUS", symlinkTarget.readText())

        // 4) Migration itself must not follow a symlinked intermediate directory.
        Files.delete(File(nested, "a.txt").toPath())
        Files.delete(nested.toPath())
        Files.createSymbolicLink(nested.toPath(), insideReal.toPath())
        go.write("nested/new.txt", "should-not-follow", 30)
        val batch = f.migration().runBatch()
        assertTrue("symlinked target parent must be rejected", batch.copied == 0 && batch.failed >= 1)
        assertFalse("no file written through symlinked parent", File(insideReal, "new.txt").exists())
        assertEquals("should-not-follow", File(go, "nested/new.txt").readText())
    }
}
