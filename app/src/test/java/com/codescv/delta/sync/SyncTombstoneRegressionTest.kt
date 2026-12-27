package com.codescv.delta.sync

import com.codescv.delta.library.RomEntry
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.saves.SaveStateContainer
import com.codescv.delta.saves.SaveStateHeader
import com.codescv.delta.saves.SaveStateType
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.builtins.ListSerializer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.atomic.AtomicLong

/**
 * Regression tests for remote tombstone persistence across Google Drive (MD5) and
 * WebDAV (both MD5 and non-MD5 ETag servers).
 */
class SyncTombstoneRegressionTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun fastForwardSram_invalidatesAuto1_thenReplayRecreatesAuto1_uploadsCleanlyUnderAllPolicies() = runBlocking {
        for (policy in listOf(ConflictPolicy.ASK, ConflictPolicy.PREFER_CLOUD, ConflictPolicy.NEWEST_WINS)) {
            MockDriveHttpServer().use { server ->
                val root = tempFolder.newFolder("ffSramReplay_${policy.raw}")
                val saves = SaveFileManager(root)
                val rom = makeRom(root, "Golden Sun.gba", "gba", 0x10203040L)
                val header = SaveStateHeader("gba", "gba", 0x10203040L, 1000.0)

                // Initial sync: save.srm V1 + auto1 V1 (.state + .png).
                saves.writeSaveRam("SRAM-V1".toByteArray(), rom)
                saves.writeState(rom, "AUTO1-V1".toByteArray(), header, "PNG-V1".toByteArray(), SaveStateType.AUTO, id = "auto1")
                val engine = makeDriveEngine(server, saves, root, clockMs = 1_700_000_000_000L)
                assertEquals(3, engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = policy)).uploaded)

                // Another device uploads newer SRAM V2; physical remote states/auto1.svs & .png remain at V1
                // with a skewed future timestamp to also verify NEWEST_WINS won't roll back.
                val remoteSrm = server.findByPath("Delta Sync", "games", "gba_10203040", "save.srm")!!
                remoteSrm.bytes = "SRAM-V2-CLOUD".toByteArray()
                remoteSrm.modifiedTimeMs = 1_700_000_050_000L
                val remoteAuto1 = server.findByPath("Delta Sync", "games", "gba_10203040", "states", "auto1.svs")!!
                remoteAuto1.modifiedTimeMs = 1_700_009_000_000L

                // Sync 1: downloads SRAM V2, invalidates local auto1, records tombstones for auto1.svs & auto1.png.
                val sync1 = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = policy))
                assertTrue("Errors: ${sync1.errors}", sync1.errors.isEmpty())
                assertEquals(1, sync1.downloaded)
                assertEquals(0, sync1.conflicts)
                assertNull("Local auto1 should be invalidated", saves.latestAutoState(rom))

                // Sync 2 while auto1 remains deleted -> stays quiet (no re-download, no conflict).
                val sync2 = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = policy))
                assertEquals(0, sync2.downloaded)
                assertEquals(0, sync2.uploaded)
                assertEquals(0, sync2.conflicts)
                assertNull(saves.latestAutoState(rom))

                // Next play session deterministically recreates `auto1` (with older local mtime than skewed remote V1).
                saves.writeState(rom, "AUTO1-V2-NEW".toByteArray(), header, "PNG-V2-NEW".toByteArray(), SaveStateType.AUTO, id = "auto1")
                saves.stateFile(rom, "auto1").setLastModified(1_700_000_100_000L)
                saves.screenshotFile(rom, "auto1").setLastModified(1_700_000_100_000L)

                // Sync 3: MUST cleanly upload new auto1.svs + auto1.png with 0 conflicts and NO rollback to V1!
                val sync3 = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = policy))
                assertTrue("Errors ($policy): ${sync3.errors}", sync3.errors.isEmpty())
                assertEquals("Unexpected conflict for policy=$policy", 0, sync3.conflicts)
                assertTrue("Unexpected pendingConflicts for policy=$policy", sync3.pendingConflicts.isEmpty())
                assertEquals("Expected auto1.svs + auto1.png uploaded ($policy)", 2, sync3.uploaded)
                assertEquals("Must not roll back ($policy)", 0, sync3.downloaded)
                assertArrayEquals("AUTO1-V2-NEW".toByteArray(), saves.readState(rom, "auto1").second)
                assertArrayEquals("AUTO1-V2-NEW".toByteArray(), SaveStateContainer.decode(remoteAuto1.bytes).second)
                assertArrayEquals(
                    "PNG-V2-NEW".toByteArray(),
                    server.findByPath("Delta Sync", "games", "gba_10203040", "states", "auto1.png")!!.bytes,
                )
            }
        }
    }

    @Test
    fun keepLocalOnBatterySave_discardsRejectedCloudAuto1_thenReplayRecreatesAuto1_uploadsCleanly() = runBlocking {
        for (policy in listOf(ConflictPolicy.ASK, ConflictPolicy.PREFER_CLOUD, ConflictPolicy.NEWEST_WINS)) {
            MockDriveHttpServer().use { server ->
                val root = tempFolder.newFolder("keepLocalReplay_${policy.raw}")
                val saves = SaveFileManager(root)
                val rom = makeRom(root, "Pokemon Emerald.gba", "gba", 0xABCDEF12L)
                val header = SaveStateHeader("gba", "gba", 0xABCDEF12L, 1000.0)

                // Device A has local SRAM; cloud has conflicting SRAM + rejected auto1.svs & auto1.png (future mtime).
                saves.writeSaveRam("LOCAL-SRAM-KEEP".toByteArray(), rom)
                val r = server.seedFolder("Delta Sync")
                val g = server.seedFolder("games", r.id)
                val gameFolder = server.seedFolder("gba_abcdef12", g.id)
                val statesFolder = server.seedFolder("states", gameFolder.id)
                server.seedFile(gameFolder.id, "save.srm", "CLOUD-SRAM-REJECT".toByteArray(), modifiedTimeMs = 1_700_000_050_000L)
                val remoteAuto1 = server.seedFile(
                    statesFolder.id,
                    "auto1.svs",
                    SaveStateContainer.encode("CLOUD-AUTO1-REJECTED".toByteArray(), header),
                    modifiedTimeMs = 1_700_009_000_000L,
                )
                val remotePng1 = server.seedFile(
                    statesFolder.id,
                    "auto1.png",
                    "CLOUD-PNG1-REJECTED".toByteArray(),
                    mimeType = "image/png",
                    modifiedTimeMs = 1_700_009_000_000L,
                )
                server.seedFile(
                    gameFolder.id,
                    "states_index.json",
                    syncPrettyJson.encodeToString(
                        ListSerializer(RemoteSaveStateEntry.serializer()),
                        listOf(RemoteSaveStateEntry("auto1", "auto", null, false, 1000L, 1_700_009_000_000L, "gba", "gba")),
                    ).toByteArray(Charsets.UTF_8),
                    mimeType = "application/json",
                    modifiedTimeMs = 1_700_009_000_000L,
                )

                val engine = makeDriveEngine(server, saves, root, clockMs = 1_700_000_100_000L)
                val conflict = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK)).pendingConflicts.single()
                engine.resolveConflict(conflict, ConflictChoice.KEEP_LOCAL, listOf(rom))

                // Next play session creates local auto1 WITHOUT a thumbnail (also covers stale PNG non-resurrection!).
                saves.writeState(rom, "LOCAL-AUTO1-FRESH".toByteArray(), header, null, SaveStateType.AUTO, id = "auto1")
                saves.stateFile(rom, "auto1").setLastModified(1_700_000_200_000L)

                val res = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = policy))
                assertTrue("Errors ($policy): ${res.errors}", res.errors.isEmpty())
                assertEquals("Must not false-conflict ($policy)", 0, res.conflicts)
                assertTrue("Must not surface pending conflict ($policy)", res.pendingConflicts.isEmpty())
                assertEquals("Must upload new auto1.svs ($policy)", 1, res.uploaded)
                assertEquals("Must not download rejected auto1 or stale PNG ($policy)", 0, res.downloaded)
                assertArrayEquals("LOCAL-AUTO1-FRESH".toByteArray(), SaveStateContainer.decode(remoteAuto1.bytes).second)
                assertFalse("Rejected remote auto1.png must NOT be resurrected", saves.screenshotFile(rom, "auto1").exists())
                assertArrayEquals("CLOUD-PNG1-REJECTED".toByteArray(), remotePng1.bytes)
            }
        }
    }

    @Test
    fun quickSave_deleteSyncThenRecreate_uploadsCleanlyWithoutFalseConflictOrStalePngResurrection() = runBlocking {
        MockDriveHttpServer().use { server ->
            val root = tempFolder.newFolder("quickDeleteRecreate")
            val saves = SaveFileManager(root)
            val rom = makeRom(root, "Metroid Fusion.gba", "gba", 0x55443322L)
            val header = SaveStateHeader("gba", "gba", 0x55443322L, 1000.0)

            saves.writeState(rom, "QUICK-V1".toByteArray(), header, "QUICK-PNG-V1".toByteArray(), SaveStateType.QUICK)
            val engine = makeDriveEngine(server, saves, root, clockMs = 1_700_000_000_000L)
            assertEquals(2, engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK)).uploaded)

            // Delete quick save locally and sync (records tombstones for quick.svs and quick.png).
            saves.deleteState(rom, SaveFileManager.QUICK_ID, force = true)
            val delRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, delRes.downloaded)
            assertEquals(0, delRes.conflicts)
            assertFalse(saves.stateFile(rom, SaveFileManager.QUICK_ID).exists())
            assertFalse(saves.screenshotFile(rom, SaveFileManager.QUICK_ID).exists())

            // Stays quiet on repeat sync while deleted.
            val quietRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, quietRes.downloaded)
            assertEquals(0, quietRes.uploaded)
            assertEquals(0, quietRes.conflicts)

            // Recreate quick save locally WITHOUT a thumbnail -> uploads quick.svs, does NOT resurrect quick.png!
            saves.writeState(rom, "QUICK-V2".toByteArray(), header, null, SaveStateType.QUICK)
            val recreateRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertTrue(recreateRes.errors.isEmpty())
            assertEquals(0, recreateRes.conflicts)
            assertTrue(recreateRes.pendingConflicts.isEmpty())
            assertEquals(1, recreateRes.uploaded)
            assertEquals(0, recreateRes.downloaded)
            val remoteQuick = server.findByPath("Delta Sync", "games", "gba_55443322", "states", "quick.svs")!!
            assertArrayEquals("QUICK-V2".toByteArray(), SaveStateContainer.decode(remoteQuick.bytes).second)
            assertFalse("Stale remote quick.png must not be resurrected", saves.screenshotFile(rom, SaveFileManager.QUICK_ID).exists())
        }
    }

    @Test
    fun externalRemoteUpdateAfterTombstone_downloadsWhenDeletedAndConflictsWhenRecreated() = runBlocking {
        MockDriveHttpServer().use { server ->
            val root = tempFolder.newFolder("externalUpdateAfterTombstone")
            val saves = SaveFileManager(root)
            val rom = makeRom(root, "Zelda Minish.gba", "gba", 0x99887711L)
            val header = SaveStateHeader("gba", "gba", 0x99887711L, 1000.0)

            saves.writeState(rom, "QUICK-V1".toByteArray(), header, "PNG-V1".toByteArray(), SaveStateType.QUICK)
            val engine = makeDriveEngine(server, saves, root, clockMs = 1_700_000_000_000L)
            engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))

            // Delete locally and sync -> tombstone recorded.
            saves.deleteState(rom, SaveFileManager.QUICK_ID, force = true)
            engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))

            // Case 1: External device updates quick.svs + states_index.json while local stays deleted -> downloads cleanly!
            val remoteQuick = server.findByPath("Delta Sync", "games", "gba_99887711", "states", "quick.svs")!!
            remoteQuick.bytes = SaveStateContainer.encode("QUICK-V2-OTHER-DEVICE".toByteArray(), header)
            remoteQuick.modifiedTimeMs = 1_700_000_050_000L
            val remoteIndex = server.findByPath("Delta Sync", "games", "gba_99887711", "states_index.json")!!
            remoteIndex.bytes = syncPrettyJson.encodeToString(
                ListSerializer(RemoteSaveStateEntry.serializer()),
                listOf(RemoteSaveStateEntry(SaveFileManager.QUICK_ID, "quick", null, false, 1000L, 1_700_000_050_000L, "gba", "gba")),
            ).toByteArray(Charsets.UTF_8)

            val dlRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, dlRes.conflicts)
            assertEquals(1, dlRes.downloaded)
            assertArrayEquals("QUICK-V2-OTHER-DEVICE".toByteArray(), saves.readState(rom, SaveFileManager.QUICK_ID).second)
            assertFalse("Unchanged tombstoned PNG-V1 must still not be resurrected", saves.screenshotFile(rom, SaveFileManager.QUICK_ID).exists())

            // Case 2: Delete locally again -> sync (tombstone for V2) -> BOTH sides create new versions -> true conflict!
            saves.deleteState(rom, SaveFileManager.QUICK_ID, force = true)
            engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))

            saves.writeState(rom, "QUICK-V3-LOCAL".toByteArray(), header, null, SaveStateType.QUICK)
            remoteQuick.bytes = SaveStateContainer.encode("QUICK-V3-REMOTE".toByteArray(), header)
            remoteQuick.modifiedTimeMs = 1_700_000_090_000L
            remoteIndex.bytes = syncPrettyJson.encodeToString(
                ListSerializer(RemoteSaveStateEntry.serializer()),
                listOf(RemoteSaveStateEntry(SaveFileManager.QUICK_ID, "quick", null, false, 1000L, 1_700_000_090_000L, "gba", "gba")),
            ).toByteArray(Charsets.UTF_8)

            val conflictRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(1, conflictRes.pendingConflicts.size)
            assertEquals(SaveFileManager.QUICK_ID, conflictRes.pendingConflicts.single().stateId)
        }
    }

    @Test
    fun nonMd5WebDav_tombstonesWorkForFastForwardKeepLocalRecreateWithoutPngAndExternalUpdates() = runBlocking {
        MockWebDavHttpServer().use { server ->
            server.etagStyle = MockWebDavHttpServer.EtagStyle.NON_MD5_INODE
            val nowMs = AtomicLong(1_700_000_100_000L)
            server.clockMs = nowMs.get()

            val dir = tempFolder.newFolder("webdavNonMd5Tombstones")
            val rom = makeRom(dir, "Advance Wars.gba", "gba", 0xCAFE5566L)
            val saves = SaveFileManager(dir)
            val header = SaveStateHeader("gba", "gba", 0xCAFE5566L, 1000.0)

            saves.writeSaveRam("SRAM-V1".toByteArray(), rom)
            saves.writeState(rom, "AUTO1-V1".toByteArray(), header, "PNG-V1".toByteArray(), SaveStateType.AUTO, id = "auto1")
            saves.writeState(rom, "SLOT1-LOCAL".toByteArray(), header, null, SaveStateType.GENERAL, id = "slot1", name = "Slot 1")

            val client = WebDavDriveClient(server.baseUrl, server.username, server.password, clock = { nowMs.get() }, baseBackoffMs = 1L)
            val engine = GoogleDriveSyncEngine(
                driveApi = client,
                saveFileManager = saves,
                baselineFile = File(dir, WEBDAV_SYNC_STATE_FILE_NAME),
                isGameRunning = { false },
                clock = { nowMs.get() },
                provider = SyncProvider.WEBDAV,
                expectedBaselineScope = client.normalizedBaseUrl,
            )

            // Initial upload: save.srm + auto1.svs + auto1.png + slot1.svs = 4
            assertEquals(4, engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK)).uploaded)

            // 1) Remote fast-forward SRAM V2 -> invalidates local auto1, tombstones auto1.svs & auto1.png via modifiedTimeMs.
            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            server.seedFile("Delta Sync/games/gba_cafe5566/save.srm", "SRAM-V2-REMOTE".toByteArray(), modifiedTimeMs = nowMs.get())

            val ffRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(1, ffRes.downloaded)
            assertEquals(0, ffRes.conflicts)
            assertNull(saves.latestAutoState(rom))

            // Quiet while deleted
            val quietRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, quietRes.downloaded)
            assertEquals(0, quietRes.uploaded)
            assertEquals(0, quietRes.conflicts)

            // Replay recreates auto1 WITHOUT .png -> uploads auto1.svs cleanly, does NOT resurrect auto1.png!
            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            saves.writeState(rom, "AUTO1-V2-REPLAY".toByteArray(), header, null, SaveStateType.AUTO, id = "auto1")
            val replayRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertTrue("Errors: ${replayRes.errors}", replayRes.errors.isEmpty())
            assertEquals(0, replayRes.conflicts)
            assertTrue(replayRes.pendingConflicts.isEmpty())
            assertEquals(1, replayRes.uploaded)
            assertEquals(0, replayRes.downloaded)
            assertArrayEquals(
                "AUTO1-V2-REPLAY".toByteArray(),
                SaveStateContainer.decode(server.getFile("Delta Sync/games/gba_cafe5566/states/auto1.svs")!!.bytes).second,
            )
            assertFalse("Stale remote auto1.png must not be resurrected on non-MD5 WebDAV", saves.screenshotFile(rom, "auto1").exists())

            // 2) resolveConflict(KEEP_LOCAL) for SAVE_STATE when local has no .png and remote has .png (non-MD5 WebDAV):
            // must tombstone the remote .png via modifiedTimeMs so next sync does NOT resurrect it.
            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            saves.writeState(rom, "SLOT1-LOCAL-V2".toByteArray(), header, null, SaveStateType.GENERAL, id = "slot1", name = "Slot 1")
            server.seedFile(
                "Delta Sync/games/gba_cafe5566/states/slot1.svs",
                SaveStateContainer.encode("SLOT1-REMOTE-V2".toByteArray(), header),
                modifiedTimeMs = nowMs.get(),
            )
            server.seedFile(
                "Delta Sync/games/gba_cafe5566/states/slot1.png",
                "SLOT1-REMOTE-PNG".toByteArray(),
                mimeType = "image/png",
                modifiedTimeMs = nowMs.get(),
            )

            val slotConflict = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK)).pendingConflicts.single()
            assertEquals("slot1", slotConflict.stateId)
            nowMs.addAndGet(5_000L)
            server.clockMs = nowMs.get()
            engine.resolveConflict(slotConflict, ConflictChoice.KEEP_LOCAL, listOf(rom))

            val afterKeepLocal = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, afterKeepLocal.conflicts)
            assertEquals(0, afterKeepLocal.downloaded)
            assertEquals(0, afterKeepLocal.uploaded)
            assertFalse("Remote slot1.png must stay tombstoned on non-MD5 WebDAV", saves.screenshotFile(rom, "slot1").exists())

            // 3) External remote update to auto1 after local delete+tombstone -> detected via changed modifiedTimeMs!
            saves.deleteState(rom, "auto1", force = true)
            engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))

            nowMs.addAndGet(15_000L)
            server.clockMs = nowMs.get()
            server.seedFile(
                "Delta Sync/games/gba_cafe5566/states/auto1.svs",
                SaveStateContainer.encode("AUTO1-EXTERNAL-V3".toByteArray(), header),
                modifiedTimeMs = nowMs.get(),
            )
            server.seedFile(
                "Delta Sync/games/gba_cafe5566/states_index.json",
                syncPrettyJson.encodeToString(
                    ListSerializer(RemoteSaveStateEntry.serializer()),
                    listOf(
                        RemoteSaveStateEntry("auto1", "auto", null, false, 1000L, nowMs.get(), "gba", "gba"),
                        RemoteSaveStateEntry("slot1", "general", "Slot 1", false, 1000L, nowMs.get(), "gba", "gba"),
                    ),
                ).toByteArray(Charsets.UTF_8),
                mimeType = "application/json",
                modifiedTimeMs = nowMs.get(),
            )

            val extRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, extRes.conflicts)
            assertEquals(1, extRes.downloaded)
            assertArrayEquals("AUTO1-EXTERNAL-V3".toByteArray(), saves.readState(rom, "auto1").second)
        }
    }

    // --------------------------------------------------------------------------- helpers

    private fun makeRom(root: File, fileName: String, systemId: String, crc32: Long?): RomEntry {
        val romFile = File(File(root, "ROMs").apply { mkdirs() }, fileName)
        romFile.writeBytes(byteArrayOf(1, 2, 3, 4))
        return RomEntry(path = romFile.absolutePath, systemId = systemId, fileSize = romFile.length(), crc32 = crc32)
    }

    private fun makeDriveEngine(
        server: MockDriveHttpServer,
        saves: SaveFileManager,
        root: File,
        clockMs: Long = 1_700_000_000_000L,
    ): GoogleDriveSyncEngine {
        val client = HttpGoogleDriveClient(
            tokenProvider = DriveTokenProvider { server.validAccessToken },
            apiBase = server.apiBase,
            uploadBase = server.uploadBase,
            baseBackoffMs = 10L,
            maxJitterMs = 0L,
        )
        return GoogleDriveSyncEngine(
            driveApi = client,
            saveFileManager = saves,
            baselineFile = File(root, SYNC_STATE_FILE_NAME),
            clock = { clockMs },
        )
    }
}
