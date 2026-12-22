package io.github.ccch1mneyyy.dsh_app.files

import java.io.File
import java.nio.file.Files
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
}
