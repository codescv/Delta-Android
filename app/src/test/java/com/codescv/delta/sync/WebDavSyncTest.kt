package com.codescv.delta.sync

import com.codescv.delta.library.RomEntry
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.saves.SaveStateContainer
import com.codescv.delta.saves.SaveStateHeader
import com.codescv.delta.saves.SaveStateInfo
import com.codescv.delta.saves.SaveStateType
import com.codescv.delta.settings.PreferencesStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.builtins.ListSerializer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.util.Base64
import java.util.Random
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

class WebDavSyncTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    // =========================================================================
    // 1. URL Normalization, Segment Encoding/Decoding, ETag, Date, Redaction
    // =========================================================================

    @Test
    fun urlNormalizationAndSegmentEncoding_preservesPlusAndUnicode() {
        assertEquals("https://dav.example.com", WebDavDriveClient.normalizeBaseUrl("  https://dav.example.com///  "))
        assertTrue(WebDavDriveClient.isValidBaseUrl("https://dav.example.com/dav/"))
        assertTrue(WebDavDriveClient.isValidBaseUrl("http://127.0.0.1:8080"))
        assertFalse(WebDavDriveClient.isValidBaseUrl("ftp://dav.example.com"))
        assertFalse(WebDavDriveClient.isValidBaseUrl("   "))
        assertEquals("dav.example.com", WebDavDriveClient.hostDisplayLabel("https://dav.example.com/r2/"))

        assertEquals(
            "Delta%20Sync/games/gba_0abcdef1/save%2B1.srm",
            WebDavDriveClient.encodePathSegments("Delta Sync/games/gba_0abcdef1/save+1.srm"),
        )
        // Percent-decode must NOT turn '+' into a space (unlike URLDecoder).
        assertEquals(
            "/Delta Sync/games/Game+1 (JP)/存档.srm",
            WebDavDriveClient.percentDecode("/Delta%20Sync/games/Game+1%20(JP)/%E5%AD%98%E6%A1%A3.srm"),
        )
    }

    @Test
    fun etagAndDateParsing_handlesStrongWeakMultipartNonMd5AndRfc1123Iso8601() {
        val sampleMd5 = "0123456789abcdef0123456789abcdef"
        assertEquals(sampleMd5, WebDavDriveClient.parseEtagMd5("\"$sampleMd5\""))
        assertEquals(sampleMd5, WebDavDriveClient.parseEtagMd5("W/\"${sampleMd5.uppercase()}\""))
        assertEquals(sampleMd5, WebDavDriveClient.parseEtagMd5("w/\"$sampleMd5\""))
        assertNull(WebDavDriveClient.parseEtagMd5("\"$sampleMd5-2\"")) // R2 multipart ETag
        assertNull(WebDavDriveClient.parseEtagMd5("\"12345-67890\""))
        assertNull(WebDavDriveClient.parseEtagMd5(""))
        assertNull(WebDavDriveClient.parseEtagMd5(null))

        val rfcMs = WebDavDriveClient.parseWebDavDateMs("Tue, 14 Nov 2023 22:13:20 GMT")
        val isoMs = WebDavDriveClient.parseWebDavDateMs("2023-11-14T22:13:20Z")
        assertEquals(1_700_000_000_000L, rfcMs)
        assertEquals(1_700_000_000_000L, isoMs)
        assertEquals(0L, WebDavDriveClient.parseWebDavDateMs("not-a-date"))
    }

    @Test
    fun redactSecrets_scrubsBasicAuthPasswordsAndUrlUserinfo() {
        val raw = "Failed Authorization: Basic dXNlcjpwYXNz and https://alice:myPass99@dav.example.com/x password=myPass99"
        val scrubbed = redactSecrets(raw, extraSecrets = listOf("myPass99"))
        assertFalse("Basic token leaked: $scrubbed", scrubbed.contains("dXNlcjpwYXNz"))
        assertFalse("Password leaked: $scrubbed", scrubbed.contains("myPass99"))
        assertFalse("URL userinfo leaked: $scrubbed", scrubbed.contains("alice:"))
    }

    // =========================================================================
    // 2. WebDavDriveClient Protocol Semantics (OkHttp + Local Mock WebDAV)
    // =========================================================================

    @Test
    fun testConnection_sendsUserAgentAndBasicAuth_andMapsAuthAndEndpointErrors() = runBlocking {
        MockWebDavHttpServer(username = "u-utf8-用户", password = "p@ss:词!").use { server ->
            val okClient = WebDavDriveClient(
                baseUrl = "${server.baseUrl}///",
                username = "u-utf8-用户",
                password = "p@ss:词!",
                baseBackoffMs = 1L,
            )
            okClient.testConnection()

            val req = server.requestHistory.last()
            assertEquals("PROPFIND", req.method)
            assertEquals("0", req.headers["depth"])
            assertEquals(WebDavDriveClient.USER_AGENT, req.headers["user-agent"])
            val expectedAuth = "Basic " + Base64.getEncoder()
                .encodeToString("u-utf8-用户:p@ss:词!".toByteArray(Charsets.UTF_8))
            assertEquals(expectedAuth, req.headers["authorization"])

            // Wrong password -> 401 DriveApiException with redacted message
            val badClient = WebDavDriveClient(
                baseUrl = server.baseUrl,
                username = "u-utf8-用户",
                password = "wrong-secret-password",
                baseBackoffMs = 1L,
            )
            try {
                badClient.testConnection()
                fail("Expected 401 DriveApiException")
            } catch (e: DriveApiException) {
                assertEquals(401, e.status)
                assertFalse("Password must never appear in exception", e.message.orEmpty().contains("wrong-secret-password"))
            }

            // 405 on root -> unsupported endpoint error
            server.forceStatusOnNextRequest = 405
            try {
                okClient.testConnection()
                fail("Expected 405 DriveApiException")
            } catch (e: DriveApiException) {
                assertEquals(405, e.status)
            }
        }
    }

    @Test
    fun testConnection_createsMissingSubpathCollectionAndSyncsUnderSubpath() = runBlocking {
        // Server root exists, but subpath `/apps/delta` has not been created yet!
        MockWebDavHttpServer().use { server ->
            server.strictMkcolParents = true
            val subpathClient = WebDavDriveClient(
                baseUrl = "${server.baseUrl}/apps/delta/",
                username = server.username,
                password = server.password,
                baseBackoffMs = 1L,
            )
            assertFalse(server.hasFolder("apps/delta"))
            subpathClient.testConnection()
            assertTrue("Expected /apps to be created", server.hasFolder("apps"))
            assertTrue("Expected /apps/delta to be created", server.hasFolder("apps/delta"))

            // Verify folder creation + upload + listChildren all work under `/apps/delta`
            val root = subpathClient.findOrCreateFolder("Delta Sync", parentId = null)
            assertEquals("Delta Sync", root.id)
            val payload = "subpath-save-data".toByteArray()
            subpathClient.uploadFile(root.id, "save.srm", "application/octet-stream", payload)
            assertNotNull(server.getFile("apps/delta/Delta Sync/save.srm"))
            val children = subpathClient.listChildren(root.id)
            assertEquals(1, children.size)
            assertEquals("save.srm", children.single().name)
            assertEquals("Delta Sync/save.srm", children.single().id)
        }
    }

    @Test
    fun findOrCreateFolder_handles201_405_and409RecursiveParentCreation() = runBlocking {
        MockWebDavHttpServer().use { server ->
            server.strictMkcolParents = true
            val client = WebDavDriveClient(server.baseUrl, server.username, server.password, baseBackoffMs = 1L)

            // Deep folder without parents triggers 409, recursively creates parents, then succeeds!
            val deep = client.findOrCreateFolder("gba_0abcdef1", parentId = "Delta Sync/games")
            assertEquals("Delta Sync/games/gba_0abcdef1", deep.id)
            assertEquals("gba_0abcdef1", deep.name)
            assertEquals(DRIVE_FOLDER_MIME, deep.mimeType)
            assertEquals(listOf("Delta Sync/games"), deep.parents)
            assertTrue(server.hasFolder("Delta Sync"))
            assertTrue(server.hasFolder("Delta Sync/games"))
            assertTrue(server.hasFolder("Delta Sync/games/gba_0abcdef1"))

            // Calling again returns 405 from server, treated as success
            val existing = client.findOrCreateFolder("gba_0abcdef1", parentId = "Delta Sync/games")
            assertEquals("Delta Sync/games/gba_0abcdef1", existing.id)
        }
    }

    @Test
    fun listChildren_parsesAllXmlNamespacesAbsoluteAndPathHrefsAndSkipsSelf() = runBlocking {
        MockWebDavHttpServer(basePathPrefix = "/r2/dav").use { server ->
            val srmBytes = byteArrayOf(0x00, 0x01, 0x7F, 0xFF.toByte(), 0x42)
            server.seedFolder("Delta Sync/games/gba_0abcdef1/states")
            server.seedFile("Delta Sync/games/gba_0abcdef1/save.srm", srmBytes, modifiedTimeMs = 1_700_000_000_000L)
            server.seedFile(
                "Delta Sync/games/gba_0abcdef1/meta.json",
                """{"gameKey":"gba_0abcdef1"}""".toByteArray(),
                mimeType = "application/json",
                modifiedTimeMs = 1_700_000_005_000L,
            )

            val client = WebDavDriveClient(server.baseUrl, server.username, server.password, baseBackoffMs = 1L)

            // 404 returns empty list
            assertTrue(client.listChildren("Delta Sync/games/missing_game").isEmpty())

            val styles = listOf(
                Triple(MockWebDavHttpServer.XmlNamespaceStyle.UPPER_D, false, false),
                Triple(MockWebDavHttpServer.XmlNamespaceStyle.LOWER_D, true, false),
                Triple(MockWebDavHttpServer.XmlNamespaceStyle.DEFAULT_NS, true, true),
            )
            for ((nsStyle, absHref, isoDates) in styles) {
                server.xmlNamespaceStyle = nsStyle
                server.useAbsoluteHref = absHref
                server.useIso8601Dates = isoDates
                server.etagStyle = if (nsStyle == MockWebDavHttpServer.XmlNamespaceStyle.LOWER_D) {
                    MockWebDavHttpServer.EtagStyle.WEAK_UPPERCASE_MD5
                } else {
                    MockWebDavHttpServer.EtagStyle.QUOTED_MD5
                }

                val children = client.listChildren("Delta Sync/games/gba_0abcdef1")
                assertEquals("ns=$nsStyle abs=$absHref should skip self and return 3 children", 3, children.size)
                val byName = children.associateBy { it.name }

                val statesFolder = byName.getValue("states")
                assertTrue(statesFolder.isFolder)
                assertEquals("Delta Sync/games/gba_0abcdef1/states", statesFolder.id)
                assertNull(statesFolder.md5Checksum)

                val srm = byName.getValue("save.srm")
                assertFalse(srm.isFolder)
                assertEquals("Delta Sync/games/gba_0abcdef1/save.srm", srm.id)
                assertEquals(srmBytes.size.toLong(), srm.size)
                assertEquals(md5Hex(srmBytes), srm.md5Checksum)
                assertEquals(1_700_000_000_000L, srm.modifiedTimeMs)

                val meta = byName.getValue("meta.json")
                assertEquals("application/json", meta.mimeType)
                assertEquals(1_700_000_005_000L, meta.modifiedTimeMs)
            }
        }
    }

    @Test
    fun listChildren_rejectsXxeDoctypeXml() = runBlocking {
        MockWebDavHttpServer().use { server ->
            server.customPropfindRawXml = """<?xml version="1.0" encoding="utf-8"?>
                <!DOCTYPE foo [ <!ENTITY xxe SYSTEM "file:///etc/passwd"> ]>
                <D:multistatus xmlns:D="DAV:"><D:response><D:href>/Delta%20Sync/&xxe;</D:href></D:response></D:multistatus>
            """.trimIndent()
            val client = WebDavDriveClient(server.baseUrl, server.username, server.password, baseBackoffMs = 1L)
            try {
                client.listChildren("Delta Sync")
                fail("Expected IOException rejecting DOCTYPE/ENTITY")
            } catch (_: IOException) {
                // expected
            }
        }
    }

    @Test
    fun uploadAndDownload_preservesBinaryPayloadsAndFallsBackMd5AndLastModified() = runBlocking {
        MockWebDavHttpServer().use { server ->
            val fixedNow = 1_700_000_123_000L
            server.clockMs = fixedNow
            val client = WebDavDriveClient(
                baseUrl = server.baseUrl,
                username = server.username,
                password = server.password,
                clock = { fixedNow },
                baseBackoffMs = 1L,
            )

            // Large binary save-state payload (1.5 MiB with random bytes including 0x00 & 0xFF)
            val payload = ByteArray(1_536 * 1024)
            Random(42).nextBytes(payload)
            payload[0] = 0x00
            payload[1] = 0xFF.toByte()

            client.findOrCreateFolder("states", parentId = "Delta Sync/games/nds_11223344")

            // Server returns non-MD5 ETag & omits Last-Modified on PUT -> client probes PROPFIND Depth: 0
            // to capture true server getlastmodified and falls back to computed MD5 of content
            server.etagStyle = MockWebDavHttpServer.EtagStyle.NON_MD5_INODE
            server.omitPutLastModified = true
            val uploaded = client.uploadFile(
                parentId = "Delta Sync/games/nds_11223344/states",
                name = "quick.svs",
                mimeType = "application/octet-stream",
                content = payload,
                existingFileId = null,
                modifiedTimeMs = 1_700_000_050_000L,
            )
            assertEquals("Delta Sync/games/nds_11223344/states/quick.svs", uploaded.id)
            assertEquals(md5Hex(payload), uploaded.md5Checksum)
            assertEquals(fixedNow, uploaded.modifiedTimeMs)
            assertEquals(payload.size.toLong(), uploaded.size)

            // When both PUT and follow-up PROPFIND omit date, fall back to passed modifiedTimeMs
            server.forceStatusOnNextRequest = null
            server.customPropfindRawXml = """<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/Delta%20Sync/games/nds_11223344/states/nodate.svs</D:href><D:propstat><D:prop><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>"""
            val uploadedNoDate = client.uploadFile(
                parentId = "Delta Sync/games/nds_11223344/states",
                name = "nodate.svs",
                mimeType = "application/octet-stream",
                content = "tiny".toByteArray(),
                existingFileId = null,
                modifiedTimeMs = 1_700_000_050_000L,
            )
            server.customPropfindRawXml = null
            assertEquals(1_700_000_050_000L, uploadedNoDate.modifiedTimeMs)

            // 302 redirect on PUT must NOT be followed/downgraded to GET
            server.forceStatusOnNextRequest = 302
            try {
                client.uploadFile(
                    parentId = "Delta Sync/games/nds_11223344/states",
                    name = "redirected.svs",
                    mimeType = "application/octet-stream",
                    content = "tiny".toByteArray(),
                )
                fail("Expected DriveApiException on 302 redirect")
            } catch (e: DriveApiException) {
                assertEquals(302, e.status)
            }

            val downloaded = client.downloadFile(uploaded.id)
            assertArrayEquals(payload, downloaded)

            // 404 on missing file throws DriveFileNotFoundException
            try {
                client.downloadFile("Delta Sync/games/nds_11223344/states/missing.svs")
                fail("Expected DriveFileNotFoundException")
            } catch (_: DriveFileNotFoundException) {
                // expected
            }
        }
    }

    // =========================================================================
    // 3. Full GoogleDriveSyncEngine 3-Way Sync Over WebDAV
    // =========================================================================

    @Test
    fun syncEngineOverWebDav_fullTwoDeviceSyncMd5DedupAndConflictResolution() = runBlocking {
        MockWebDavHttpServer().use { server ->
            val nowMs = AtomicLong(1_700_000_100_000L)
            server.clockMs = nowMs.get()

            val dirA = tempFolder.newFolder("devA")
            val romA = makeRom(dirA, "Pokemon_Emerald.gba", "gba", 0x0ABCDEF1L)
            val savesA = SaveFileManager(dirA)
            val srmV1 = "SRAM-v1-emerald".toByteArray() + byteArrayOf(0x00, 0xFF.toByte())
            savesA.writeSaveRam(srmV1, romA)
            val stateHeader = SaveStateHeader("gba", "vba_next", 0x0ABCDEF1L, nowMs.get().toDouble())
            savesA.writeState(
                rom = romA,
                payload = "state-v1".toByteArray(),
                header = stateHeader,
                screenshotPng = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47),
                type = SaveStateType.GENERAL,
                id = "slot1",
                name = "Before Gym",
            )
            val statePayloadV1 = savesA.stateFile(romA, "slot1").readBytes()

            val clientA = WebDavDriveClient(server.baseUrl, server.username, server.password, clock = { nowMs.get() }, baseBackoffMs = 1L)
            val engineA = GoogleDriveSyncEngine(
                driveApi = clientA,
                saveFileManager = savesA,
                baselineFile = File(dirA, WEBDAV_SYNC_STATE_FILE_NAME),
                isGameRunning = { false },
                clock = { nowMs.get() },
                provider = SyncProvider.WEBDAV,
                expectedBaselineScope = clientA.normalizedBaseUrl,
            )

            // Device A initial upload
            val resA1 = engineA.syncAll(listOf(romA), SyncOptions(deviceName = "Pixel 9"))
            assertFalse("Errors: ${resA1.errors}", resA1.hasErrors)
            assertEquals(3, resA1.uploaded) // save.srm + slot1.svs + slot1.png
            assertEquals(0, resA1.downloaded)

            // Verify exact cross-platform WebDAV paths
            assertNotNull(server.getFile("Delta Sync/games/gba_0abcdef1/save.srm"))
            assertNotNull(server.getFile("Delta Sync/games/gba_0abcdef1/meta.json"))
            assertNotNull(server.getFile("Delta Sync/games/gba_0abcdef1/states_index.json"))
            assertNotNull(server.getFile("Delta Sync/games/gba_0abcdef1/states/slot1.svs"))
            assertNotNull(server.getFile("Delta Sync/games/gba_0abcdef1/states/slot1.png"))
            assertArrayEquals(srmV1, server.getFile("Delta Sync/games/gba_0abcdef1/save.srm")!!.bytes)

            // Re-sync Device A with no changes -> 0 PUTs, 0 GETs for binaries (MD5 dedup)
            val putsBefore = server.putCount.get()
            val resA2 = engineA.syncAll(listOf(romA), SyncOptions(deviceName = "Pixel 9"))
            assertEquals(0, resA2.uploaded)
            assertEquals(0, resA2.downloaded)
            assertEquals(putsBefore, server.putCount.get())

            // Device B downloads everything from WebDAV
            val dirB = tempFolder.newFolder("devB")
            val romB = makeRom(dirB, "Pokemon_Emerald.gba", "gba", 0x0ABCDEF1L)
            val savesB = SaveFileManager(dirB)
            val clientB = WebDavDriveClient(server.baseUrl, server.username, server.password, clock = { nowMs.get() }, baseBackoffMs = 1L)
            val engineB = GoogleDriveSyncEngine(
                driveApi = clientB,
                saveFileManager = savesB,
                baselineFile = File(dirB, WEBDAV_SYNC_STATE_FILE_NAME),
                isGameRunning = { false },
                clock = { nowMs.get() },
                provider = SyncProvider.WEBDAV,
                expectedBaselineScope = clientB.normalizedBaseUrl,
            )
            val resB1 = engineB.syncAll(listOf(romB), SyncOptions(deviceName = "iPhone 16"))
            assertFalse("Errors: ${resB1.errors}", resB1.hasErrors)
            assertEquals(3, resB1.downloaded)
            assertArrayEquals(srmV1, savesB.saveRamFile(romB).readBytes())
            assertArrayEquals(statePayloadV1, savesB.stateFile(romB, "slot1").readBytes())
            assertEquals("Before Gym", savesB.listStates(romB).first { it.id == "slot1" }.name)

            // Create true 3-way conflict: Device A updates save.srm and uploads; Device B edits locally
            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            val srmFromA = "SRAM-v2-from-A".toByteArray()
            savesA.writeSaveRam(srmFromA, romA)
            savesA.saveRamFile(romA).setLastModified(nowMs.get())
            assertEquals(1, engineA.syncAll(listOf(romA), SyncOptions(deviceName = "Pixel 9")).uploaded)

            nowMs.addAndGet(5_000L)
            val srmFromB = "SRAM-v2-from-B".toByteArray()
            savesB.writeSaveRam(srmFromB, romB)
            savesB.saveRamFile(romB).setLastModified(nowMs.get())
            // Seed a stale local auto-state on Device B to verify invalidation on USE_CLOUD
            savesB.writeState(
                rom = romB,
                payload = "auto-old".toByteArray(),
                header = stateHeader,
                screenshotPng = null,
                type = SaveStateType.AUTO,
                id = "auto1",
            )

            val resBConflict = engineB.syncAll(
                listOf(romB),
                SyncOptions(conflictPolicy = ConflictPolicy.ASK, deviceName = "iPhone 16"),
            )
            assertEquals(1, resBConflict.pendingConflicts.size)
            val conflict = resBConflict.pendingConflicts.single()
            assertEquals(SyncConflictKind.BATTERY_SAVE, conflict.kind)
            assertEquals("Pixel 9", conflict.remoteDeviceName)

            // Resolve conflict with USE_CLOUD: local backed up to .conflict-*.bak, cloud applied, stale auto1 invalidated
            engineB.resolveConflict(conflict, ConflictChoice.USE_CLOUD, listOf(romB))
            assertArrayEquals(srmFromA, savesB.saveRamFile(romB).readBytes())
            val backups = savesB.saveRamFile(romB).parentFile?.listFiles { f ->
                f.name.startsWith("${savesB.saveRamFile(romB).name}.conflict-") && f.name.endsWith(".bak")
            }.orEmpty()
            assertEquals(1, backups.size)
            assertArrayEquals(srmFromB, backups.single().readBytes())
            assertFalse("Stale auto1 should be invalidated", savesB.stateFile(romB, "auto1").isFile)
        }
    }

    @Test
    fun syncEngineOverWebDav_worksWithNonMd5EtagServerAndToctouRunningGuard() = runBlocking {
        MockWebDavHttpServer().use { server ->
            server.etagStyle = MockWebDavHttpServer.EtagStyle.NON_MD5_INODE
            val nowMs = AtomicLong(1_700_000_200_000L)
            server.clockMs = nowMs.get()

            val dir = tempFolder.newFolder("nonMd5")
            val rom = makeRom(dir, "Super_Metroid.sfc", "snes", 0xDEADBEEFL)
            val saves = SaveFileManager(dir)
            val bytes = "SNES-SRAM".toByteArray()
            saves.writeSaveRam(bytes, rom)
            saves.saveRamFile(rom).setLastModified(nowMs.get())

            val running = AtomicBoolean(false)
            val client = WebDavDriveClient(server.baseUrl, server.username, server.password, clock = { nowMs.get() }, baseBackoffMs = 1L)
            val engine = GoogleDriveSyncEngine(
                driveApi = client,
                saveFileManager = saves,
                baselineFile = File(dir, WEBDAV_SYNC_STATE_FILE_NAME),
                isGameRunning = { running.get() },
                clock = { nowMs.get() },
                provider = SyncProvider.WEBDAV,
                expectedBaselineScope = client.normalizedBaseUrl,
            )

            // Initial upload succeeds
            assertEquals(1, engine.syncAll(listOf(rom)).uploaded)
            // Immediate re-sync skips (neither local MD5 nor remote Last-Modified changed!)
            val putsBefore = server.putCount.get()
            val res2 = engine.syncAll(listOf(rom))
            assertEquals(0, res2.uploaded)
            assertEquals(0, res2.downloaded)
            assertEquals(putsBefore, server.putCount.get())

            // Remote changes while game is running -> TOCTOU guard skips overwriting local save
            nowMs.addAndGet(15_000L)
            server.seedFile("Delta Sync/games/snes_deadbeef/save.srm", "SNES-REMOTE-NEWER".toByteArray(), modifiedTimeMs = nowMs.get())
            running.set(true)
            val resRunning = engine.syncAll(listOf(rom))
            assertEquals(1, resRunning.skippedRunningGames)
            assertArrayEquals(bytes, saves.saveRamFile(rom).readBytes())
        }
    }

    @Test
    fun syncEngineOverWebDav_keepLocalBatterySave_discardsRejectedIosAutoAndNonMd5PreservesLocalAuto() = runBlocking {
        // Case A: Standard WebDAV — KEEP_LOCAL on save.srm discards rejected iOS auto.svs (even without remote states_index.json).
        MockWebDavHttpServer().use { server ->
            val nowMs = AtomicLong(1_700_000_300_000L)
            server.clockMs = nowMs.get()
            val dir = tempFolder.newFolder("webdavKeepLocalDiscard")
            val rom = makeRom(dir, "Pokemon_Emerald.gba", "gba", 0x33445566L)
            val saves = SaveFileManager(dir)
            val header = SaveStateHeader("gba", "gba", 0x33445566L, 1000.0)
            saves.writeSaveRam("ANDROID-SRM".toByteArray(), rom)
            saves.saveRamFile(rom).setLastModified(nowMs.get())

            server.seedFolder("Delta Sync/games/gba_33445566/states")
            server.seedFile("Delta Sync/games/gba_33445566/save.srm", "IOS-SRM-REJECTED".toByteArray(), modifiedTimeMs = nowMs.get() + 5_000L)
            server.seedFile(
                "Delta Sync/games/gba_33445566/states/auto.svs",
                SaveStateContainer.encode("IOS-AUTO-REJECTED".toByteArray(), header),
                modifiedTimeMs = nowMs.get() + 5_000L,
            )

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

            val conflictRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(1, conflictRes.pendingConflicts.size)
            assertFalse("iOS auto.svs must be deferred while save.srm is conflicted", saves.stateFile(rom, "auto").exists())

            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            engine.resolveConflict(conflictRes.pendingConflicts.single(), ConflictChoice.KEEP_LOCAL, listOf(rom))

            val idxNode = server.getFile("Delta Sync/games/gba_33445566/states_index.json")
            assertNotNull("Expected empty [] states_index.json uploaded to WebDAV", idxNode)
            assertEquals(emptyList<RemoteSaveStateEntry>(), syncJson.decodeFromString<List<RemoteSaveStateEntry>>(idxNode!!.bytes.toString(Charsets.UTF_8)))

            val next = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(0, next.conflicts)
            assertEquals(0, next.downloaded)
            assertFalse("Rejected iOS auto.svs must not be downloaded on next WebDAV sync", saves.stateFile(rom, "auto").exists())
        }

        // Case B: Non-MD5 WebDAV server with no prior baseline — local copy of same auto state ID is
        // conservatively treated as locally modified so KEEP_LOCAL preserves it for an explicit prompt.
        MockWebDavHttpServer().use { server ->
            server.etagStyle = MockWebDavHttpServer.EtagStyle.NON_MD5_INODE
            val nowMs = AtomicLong(1_700_000_400_000L)
            server.clockMs = nowMs.get()
            val dir = tempFolder.newFolder("webdavNonMd5Preserve")
            val rom = makeRom(dir, "Golden_Sun.gba", "gba", 0x77889911L)
            val saves = SaveFileManager(dir)
            val header = SaveStateHeader("gba", "gba", 0x77889911L, 1000.0)
            saves.writeSaveRam("LOCAL-SRM".toByteArray(), rom)
            saves.saveRamFile(rom).setLastModified(nowMs.get())
            saves.writeState(rom, "LOCAL-AUTO1".toByteArray(), header, null, SaveStateType.AUTO, id = "auto1")
            saves.stateFile(rom, "auto1").setLastModified(nowMs.get())

            server.seedFolder("Delta Sync/games/gba_77889911/states")
            server.seedFile("Delta Sync/games/gba_77889911/save.srm", "CLOUD-SRM".toByteArray(), modifiedTimeMs = nowMs.get() + 5_000L)
            server.seedFile(
                "Delta Sync/games/gba_77889911/states/auto1.svs",
                SaveStateContainer.encode("CLOUD-AUTO1".toByteArray(), header),
                modifiedTimeMs = nowMs.get() + 5_000L,
            )
            server.seedFile(
                "Delta Sync/games/gba_77889911/states_index.json",
                syncPrettyJson.encodeToString(
                    ListSerializer(RemoteSaveStateEntry.serializer()),
                    listOf(RemoteSaveStateEntry("auto1", "auto", null, false, 1000L, nowMs.get() + 5_000L, "gba", "gba")),
                ).toByteArray(Charsets.UTF_8),
                mimeType = "application/json",
                modifiedTimeMs = nowMs.get() + 5_000L,
            )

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

            val conflictRes = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(1, conflictRes.pendingConflicts.size)

            nowMs.addAndGet(10_000L)
            server.clockMs = nowMs.get()
            engine.resolveConflict(conflictRes.pendingConflicts.single(), ConflictChoice.KEEP_LOCAL, listOf(rom))

            // Local auto1 was preserved (not deleted) and remote index still contains auto1 -> next sync prompts explicitly!
            assertTrue(saves.stateFile(rom, "auto1").isFile)
            val next = engine.syncAll(listOf(rom), SyncOptions(conflictPolicy = ConflictPolicy.ASK))
            assertEquals(1, next.pendingConflicts.size)
            assertEquals(SyncConflictKind.SAVE_STATE, next.pendingConflicts.single().kind)
            assertEquals("auto1", next.pendingConflicts.single().stateId)
        }
    }

    // =========================================================================
    // 4. Dual-Provider Coexistence, Baseline Isolation & Server URL Reset
    // =========================================================================

    @Test
    fun syncManager_providerSwitchIsolatesBaselinesPreservesDriveCredentialsAndResetsOnUrlChange() = runBlocking {
        val root = tempFolder.newFolder("dualProvider")
        val prefs = PreferencesStore(File(root, "preferences.json"))
        val saves = SaveFileManager(root)
        val rom = makeRom(root, "Golden_Sun.gba", "gba", 0xCAFEBABEL)
        val localSave = "golden-sun-save".toByteArray()
        saves.writeSaveRam(localSave, rom)

        val secretStore = InMemorySyncSecretStore(
            initial = StoredOAuthCredentials(
                clientId = "12345.apps.googleusercontent.com",
                accessToken = "drive-access-token",
                refreshToken = "drive-refresh-token",
                expiresAtMs = 9_999_999_999_999L,
                accountEmail = "player@example.com",
                accountName = "Delta Player",
            ),
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        MockDriveHttpServer(validAccessToken = "drive-access-token").use { driveServer ->
            MockWebDavHttpServer().use { webDavServer1 ->
                MockWebDavHttpServer().use { webDavServer2 ->
                    val manager = GoogleDriveSyncManager(
                        secretStore = secretStore,
                        preferences = prefs,
                        romsProvider = { listOf(rom) },
                        saves = saves,
                        filesDir = root,
                        scope = scope,
                        apiBase = driveServer.apiBase,
                        uploadBase = driveServer.uploadBase,
                        webDavClientFactory = { url, user, pass ->
                            WebDavDriveClient(url, user, pass, baseBackoffMs = 1L)
                        },
                    )
                    try {
                        // 1. Default provider is Google Drive; sync writes gdrive_sync_state.json
                        assertEquals(SyncProvider.GOOGLE_DRIVE, manager.uiState.value.provider)
                        val driveRes = manager.syncNow()
                        assertFalse("Drive errors: ${driveRes.errors}", driveRes.hasErrors)
                        assertEquals(1, driveRes.uploaded)
                        assertTrue(File(root, SYNC_STATE_FILE_NAME).isFile)
                        assertFalse(File(root, WEBDAV_SYNC_STATE_FILE_NAME).exists())

                        // 2. Switch to WebDAV -> Google Drive credentials & baseline stay intact
                        manager.setProvider(SyncProvider.WEBDAV)
                        assertEquals(SyncProvider.WEBDAV, manager.uiState.value.provider)
                        assertEquals(SyncProvider.WEBDAV.raw, prefs.value.syncProvider)
                        assertTrue(manager.uiState.value.isSignedIn)
                        assertEquals("drive-refresh-token", secretStore.load().refreshToken)
                        assertFalse(manager.uiState.value.isWebDavConnected)

                        // Sync while disconnected fails cleanly
                        val notConnRes = manager.syncNow()
                        assertTrue(notConnRes.hasErrors)

                        // 3. Connect to empty WebDAV server 1 -> safely uploads local save without deleting anything!
                        val conn1 = manager.testAndConnectWebDav(webDavServer1.baseUrl, webDavServer1.username, webDavServer1.password)
                        assertTrue("Expected connect success: $conn1", conn1.isSuccess)
                        assertTrue(manager.uiState.value.isWebDavConnected)
                        assertTrue(manager.uiState.value.webDavHasPassword)
                        // Verify password is in SyncSecretStore and NOT in plaintext preferences.json
                        assertEquals(webDavServer1.password, secretStore.loadWebDav().password)
                        assertFalse(
                            "WebDAV password must never appear in preferences.json",
                            File(root, "preferences.json").readText().contains(webDavServer1.password),
                        )

                        val davRes1 = manager.syncNow()
                        assertFalse("WebDAV errors: ${davRes1.errors}", davRes1.hasErrors)
                        assertEquals(1, davRes1.uploaded)
                        assertTrue(File(root, WEBDAV_SYNC_STATE_FILE_NAME).isFile)
                        assertArrayEquals(localSave, webDavServer1.getFile("Delta Sync/games/gba_cafebabe/save.srm")!!.bytes)
                        assertArrayEquals(localSave, saves.saveRamFile(rom).readBytes())

                        // 4. Switch to a second empty WebDAV server URL -> resets WebDAV baseline and uploads safely!
                        val conn2 = manager.testAndConnectWebDav(webDavServer2.baseUrl, webDavServer2.username, webDavServer2.password)
                        assertTrue(conn2.isSuccess)
                        assertFalse("Changing WebDAV server URL must reset WebDAV baseline", File(root, WEBDAV_SYNC_STATE_FILE_NAME).exists())
                        val davRes2 = manager.syncNow()
                        assertFalse("WebDAV2 errors: ${davRes2.errors}", davRes2.hasErrors)
                        assertEquals(1, davRes2.uploaded)
                        assertArrayEquals(localSave, webDavServer2.getFile("Delta Sync/games/gba_cafebabe/save.srm")!!.bytes)

                        // 5. Disconnect WebDAV -> wipes WebDAV password & baseline, preserves Google Drive credentials & baseline!
                        manager.disconnectWebDav()
                        assertFalse(manager.uiState.value.isWebDavConnected)
                        assertFalse(manager.uiState.value.webDavHasPassword)
                        assertEquals("", secretStore.loadWebDav().password)
                        assertFalse(File(root, WEBDAV_SYNC_STATE_FILE_NAME).exists())
                        assertTrue("Google Drive baseline must remain untouched", File(root, SYNC_STATE_FILE_NAME).isFile)
                        assertEquals("drive-refresh-token", secretStore.load().refreshToken)

                        // 6. Switch back to Google Drive -> still signed in and ready!
                        manager.setProvider(SyncProvider.GOOGLE_DRIVE)
                        assertEquals(SyncProvider.GOOGLE_DRIVE, manager.uiState.value.provider)
                        assertTrue(manager.uiState.value.isSignedIn)
                        val driveRes2 = manager.syncNow()
                        assertFalse("Drive2 errors: ${driveRes2.errors}", driveRes2.hasErrors)
                        assertEquals(0, driveRes2.uploaded)
                        assertEquals(0, driveRes2.downloaded)
                    } finally {
                        scope.cancel()
                    }
                }
            }
        }
    }

    @Test
    fun syncManager_webDavAutoSyncAndSignOutIsolationAndReuseStoredPassword() = runBlocking {
        val root = tempFolder.newFolder("webdavAuto")
        val prefs = PreferencesStore(File(root, "preferences.json"))
        val saves = SaveFileManager(root)
        val rom = makeRom(root, "Minish_Cap.gba", "gba", 0x13572468L)
        val localSave = "minish-cap-sram".toByteArray()
        saves.writeSaveRam(localSave, rom)

        val secretStore = InMemorySyncSecretStore(
            initial = StoredOAuthCredentials(
                clientId = "12345.apps.googleusercontent.com",
                accessToken = "drive-tok",
                refreshToken = "drive-ref",
                expiresAtMs = 9_999_999_999_999L,
                accountEmail = "player@example.com",
            ),
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        MockWebDavHttpServer(username = "u1", password = "pw1").use { server ->
            val manager = GoogleDriveSyncManager(
                secretStore = secretStore,
                preferences = prefs,
                romsProvider = { listOf(rom) },
                saves = saves,
                filesDir = root,
                scope = scope,
                webDavClientFactory = { url, user, pass ->
                    WebDavDriveClient(url, user, pass, baseBackoffMs = 1L)
                },
            )
            try {
                manager.setProvider(SyncProvider.WEBDAV)
                assertTrue(manager.testAndConnectWebDav(server.baseUrl, "u1", "pw1").isSuccess)

                // Re-testing same URL with blank password and reuseStoredPasswordIfBlank=true succeeds
                assertTrue(
                    manager.testAndConnectWebDav(
                        serverUrl = server.baseUrl,
                        username = "u1",
                        password = "",
                        reuseStoredPasswordIfBlank = true,
                    ).isSuccess,
                )
                assertEquals("pw1", secretStore.loadWebDav().password)

                // Changing username on the same URL must NOT reuse previous account's password
                server.username = "u2"
                assertTrue(
                    manager.testAndConnectWebDav(
                        serverUrl = server.baseUrl,
                        username = "u2",
                        password = "",
                        reuseStoredPasswordIfBlank = true,
                    ).isFailure,
                )
                server.username = "u1"

                // triggerAutoSync executes against WebDAV (poll until baseline file is persisted in finally)
                manager.triggerAutoSync("game_closed", debounce = false)
                val baselineFile = File(root, WEBDAV_SYNC_STATE_FILE_NAME)
                val deadline = System.currentTimeMillis() + 5_000L
                while (!baselineFile.isFile && System.currentTimeMillis() < deadline) {
                    Thread.sleep(25L)
                }
                assertTrue("Expected WebDAV baseline file to be persisted", baselineFile.isFile)
                assertArrayEquals(localSave, server.getFile("Delta Sync/games/gba_13572468/save.srm")?.bytes)

                // Signing out of Google Drive must NOT affect WebDAV credentials or WebDAV baseline
                manager.signOut()
                assertFalse(secretStore.load().isSignedIn)
                assertTrue(secretStore.loadWebDav().isConfigured)
                assertEquals("pw1", secretStore.loadWebDav().password)
                assertTrue(File(root, WEBDAV_SYNC_STATE_FILE_NAME).isFile)

                // If WebDAV server rejects credentials with 401 during sync, manager surfaces redacted auth error
                server.password = "rotated-on-server-secret"
                val authErrRes = manager.syncNow()
                assertTrue(authErrRes.hasErrors)
                assertFalse(authErrRes.errors.single().contains("pw1"))
                assertFalse(authErrRes.errors.single().contains("rotated-on-server-secret"))
            } finally {
                scope.cancel()
            }
        }
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private fun makeRom(root: File, fileName: String, systemId: String, crc32: Long?): RomEntry {
        val romFile = File(File(root, "ROMs").apply { mkdirs() }, fileName)
        romFile.writeBytes(byteArrayOf(1, 2, 3, 4))
        return RomEntry(
            path = romFile.absolutePath,
            systemId = systemId,
            fileSize = romFile.length(),
            crc32 = crc32,
        )
    }
}
