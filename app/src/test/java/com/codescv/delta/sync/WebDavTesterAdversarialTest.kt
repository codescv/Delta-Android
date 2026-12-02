package com.codescv.delta.sync

import com.codescv.delta.library.RomEntry
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.settings.PreferencesStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.atomic.AtomicLong

class WebDavTesterAdversarialTest {
    @get:Rule
    val tempFolder = TemporaryFolder()

    /** Apache/Synology-like server: non-MD5 ETag and PUT response without Last-Modified. */
    @Test
    fun adv1_nonMd5Etag_putWithoutLastModified_noFalseConflictAfterLocalEdit() = runBlocking {
        MockWebDavHttpServer().use { server ->
            server.etagStyle = MockWebDavHttpServer.EtagStyle.NON_MD5_INODE
            server.omitPutLastModified = true
            val nowMs = AtomicLong(1_700_000_200_000L)
            server.clockMs = nowMs.get()
            val dir = tempFolder.newFolder("adv1")
            val rom = makeRom(dir, "Zelda.sfc", "snes", 0x11112222L)
            val saves = SaveFileManager(dir)
            saves.writeSaveRam("v1".toByteArray(), rom)
            // Save written 1h before the sync runs (realistic).
            saves.saveRamFile(rom).setLastModified(nowMs.get() - 3_600_000L)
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
            assertEquals(1, engine.syncAll(listOf(rom)).uploaded)

            // User plays again on the SAME device; nobody else touched the server.
            nowMs.addAndGet(120_000L)
            server.clockMs = nowMs.get()
            saves.writeSaveRam("v2-local-progress".toByteArray(), rom)
            saves.saveRamFile(rom).setLastModified(nowMs.get())
            val res = engine.syncAll(listOf(rom))
            assertEquals("False conflict on own upload: pending=${res.pendingConflicts}", 0, res.pendingConflicts.size)
            assertEquals(1, res.uploaded)
        }
    }

    @Test
    fun adv2_parseMultiStatus_subpathBase_nonAsciiPlusSpaceAndEmoji() {
        val client = WebDavDriveClient("https://dav.example.com/delta", "u", "p")
        val xml = """<?xml version="1.0" encoding="utf-8"?>
<multistatus xmlns="DAV:">
 <response><href>/delta/Delta%20Sync/games/</href><propstat><prop><resourcetype><collection/></resourcetype></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>https://dav.example.com/delta/Delta%20Sync/games/%E3%83%9D%E3%82%B1/</href><propstat><prop><resourcetype><collection/></resourcetype></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/delta/Delta%20Sync/games/a+b.srm</href><propstat><prop><resourcetype/><getetag>"D41D8CD98F00B204E9800998ECF8427E"</getetag><getcontentlength>0</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat><propstat><prop><getcontenttype/></prop><status>HTTP/1.1 404 Not Found</status></propstat></response>
 <response><href>/delta/Delta%20Sync/games/😀.srm</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>"""
        val names = client.parseMultiStatus(xml.toByteArray(), "Delta Sync/games").map { it.name }.toSet()
        assertEquals(setOf("ポケ", "a+b.srm", "😀.srm"), names)
    }

    /** 坚果云-style: same server URL, different account -> baseline must be reset. */
    @Test
    fun adv3_usernameChangeOnSameUrl_resetsWebDavBaseline() = runBlocking {
        val root = tempFolder.newFolder("adv3")
        val prefs = PreferencesStore(File(root, "preferences.json"))
        val saves = SaveFileManager(root)
        val rom = makeRom(root, "Minish.gba", "gba", 0x13572468L)
        saves.writeSaveRam("sram".toByteArray(), rom)
        val secretStore = InMemorySyncSecretStore(initial = StoredOAuthCredentials())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        MockWebDavHttpServer(username = "alice", password = "pw-a").use { server ->
            val manager = GoogleDriveSyncManager(
                secretStore = secretStore,
                preferences = prefs,
                romsProvider = { listOf(rom) },
                saves = saves,
                filesDir = root,
                scope = scope,
                webDavClientFactory = { url, user, pass -> WebDavDriveClient(url, user, pass, baseBackoffMs = 1L) },
            )
            try {
                manager.setProvider(SyncProvider.WEBDAV)
                assertTrue(manager.testAndConnectWebDav(server.baseUrl, "alice", "pw-a").isSuccess)
                assertFalse(manager.syncNow().hasErrors)
                assertTrue(File(root, WEBDAV_SYNC_STATE_FILE_NAME).isFile)
                server.username = "bob"
                server.password = "pw-b"
                assertTrue(manager.testAndConnectWebDav(server.baseUrl, "bob", "pw-b").isSuccess)
                assertFalse(
                    "Switching WebDAV account on the same URL must reset the WebDAV baseline",
                    File(root, WEBDAV_SYNC_STATE_FILE_NAME).exists(),
                )
            } finally {
                scope.cancel()
            }
        }
    }

    private fun makeRom(root: File, fileName: String, systemId: String, crc32: Long?): RomEntry {
        val romFile = File(File(root, "ROMs").apply { mkdirs() }, fileName)
        romFile.writeBytes(byteArrayOf(1, 2, 3, 4))
        return RomEntry(path = romFile.absolutePath, systemId = systemId, fileSize = romFile.length(), crc32 = crc32)
    }
}
