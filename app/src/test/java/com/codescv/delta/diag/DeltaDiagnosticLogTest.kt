package com.codescv.delta.diag

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class DeltaDiagnosticLogTest {
    @get:Rule
    val tmp = TemporaryFolder()

    @Test
    fun redactorScrubsAllSecretClassesAndIsStrictlyIdempotent() {
        val cases =
            listOf(
                "WIFI:T:WPA;S:HomeNet;P:sup3r\\;pass;H:false;;" to "WIFI:T:WPA;S:HomeNet;P:<redacted>;H:false;;",
                "Authorization: Bearer abc" to "Authorization: Bearer <redacted>",
                "Authorization: Basic dXNlcjpwYXNz" to "Authorization: Basic <redacted>",
                "hdr Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig ok" to "hdr Bearer <redacted> ok",
                "hdr Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ== ok" to "hdr Basic <redacted> ok",
                "https://alice:s3cr3t@dav.example.org/sync" to "https://alice:<redacted>@dav.example.org/sync",
                "webdavs://bob:hunter2@dav.example.org/delta" to "webdavs://bob:<redacted>@dav.example.org/delta",
                "ftps://u:p@ftp.example.net/dir" to "ftps://u:<redacted>@ftp.example.net/dir",
                "wss://u:pw@relay.example.net/ws" to "wss://u:<redacted>@relay.example.net/ws",
                """{"webdav_password":"pw1","ftp_password":"pw2","client_secret":"cs3","access_token":"at4","refresh_token":"rt5","id_token":"it6","api_key":"ak7","x_goog_api_key":"gk8","pin":"1234"}""" to
                    """{"webdav_password":"<redacted>","ftp_password":"<redacted>","client_secret":"<redacted>","access_token":"<redacted>","refresh_token":"<redacted>","id_token":"<redacted>","api_key":"<redacted>","x_goog_api_key":"<redacted>","pin":"<redacted>"}""",
                "x-goog-api-key: secret-header-val x-api-key: another-key webdav_password=myPass" to
                    "x-goog-api-key: <redacted> x-api-key: <redacted> webdav_password=<redacted>",
                "https://example.com/v1?key=secretKey123&code=oauthCode99&safe=ok#frag" to
                    "https://example.com/v1?key=<redacted>&code=<redacted>&safe=ok#frag",
                "leaked AIzaSyAbCdEfGhIjKlMnOpQrStUvWxYz01 in trace" to "leaked <redacted> in trace",
                """{"tok":"abcdef123456","token":"xy"}""" to """{"tok":"abcd…","token":"…"}""",
                "tok=987654321 token=1234" to "tok=9876… token=…",
                // B2: double- and single-quoted KV secrets and tokens (including after escaped \n)
                """password="hunter2q" api_key='akq123' secret: 'scq456' x-api-key: "xak789"""" to
                    """password="<redacted>" api_key='<redacted>' secret: '<redacted>' x-api-key: "<redacted>"""",
                """token="abcdef123456" tok='987654321' err\npassword="nlQuoted" err\ntoken='nlTok999'""" to
                    """token="abcd…" tok='9876…' err\npassword="<redacted>" err\ntoken='nlTo…'""",
            )
        for ((input, expected) in cases) {
            val once = DiagnosticLogRedactor.redact(input)
            assertEquals("Redaction mismatch for: $input", expected, once)
            val twice = DiagnosticLogRedactor.redact(once)
            assertEquals("Redaction must be idempotent for: $input", once, twice)
        }
    }

    @Test
    fun multiLineAndEscapedNewlineSecretsAreRedactedInRingAndRedactorWithoutStackOverflow() {
        val now = Instant.parse("2026-12-12T08:00:00.000Z").toEpochMilli()
        val ring =
            DiagnosticRingBuffer(
                maxEntries = 100,
                maxBytes = 64 * 1024,
                clockMs = { now },
                zoneIdProvider = { ZoneOffset.UTC },
            )
        val multiLineInputs =
            listOf(
                "err\npassword=nlPw" to listOf("nlPw"),
                "err\nBearer abcdefghijkl" to listOf("abcdefghijkl"),
                "err\nBasic dXNlcjpwYXNz" to listOf("dXNlcjpwYXNz"),
                "err\nAuthorization: Bearer short" to listOf("short"),
                "err\ntoken=nlTok12345" to listOf("nlTok12345"),
                "err\nhttps://u:pw@dav.example.org/sync" to listOf(":pw@"),
                "err\nAIzaSyAbCdEfGhIjKlMnOpQrStUvWx" to listOf("AIzaSyAbCdEfGhIjKlMnOpQrStUvWx"),
            )
        for ((raw, forbidden) in multiLineInputs) {
            ring.log("SYNC", raw)
            val line = ring.recentLines(1).single()
            for (secret in forbidden) {
                assertFalse("Leaked '$secret' in ring line: $line", line.contains(secret))
            }
            val escaped = raw.replace("\n", "\\n")
            val redactedEscaped = DiagnosticLogRedactor.redact(escaped)
            for (secret in forbidden) {
                assertFalse("Leaked '$secret' in escaped redaction: $redactedEscaped", redactedEscaped.contains(secret))
            }
            assertEquals(redactedEscaped, DiagnosticLogRedactor.redact(redactedEscaped))
        }
        assertEquals("runpassword=keep", DiagnosticLogRedactor.redact("runpassword=keep"))
        assertEquals("err\\npassword=<redacted>", DiagnosticLogRedactor.redact("err\\npassword=nlPw"))
        assertEquals("err\\ntoken=nlTo…", DiagnosticLogRedactor.redact("err\\ntoken=nlTok12345"))

        // N1: Long 10,000-char JSON secret, Wi-Fi P: secret, and JSON token values must not StackOverflowError on JVM.
        val longVal = "A".repeat(10_000)
        assertEquals("""{"password":"<redacted>"}""", DiagnosticLogRedactor.redact("""{"password":"$longVal"}"""))
        assertEquals("WIFI:T:WPA;S:Net;P:<redacted>;H:false;;", DiagnosticLogRedactor.redact("WIFI:T:WPA;S:Net;P:$longVal;H:false;;"))
        assertEquals("""{"token":"AAAA…"}""", DiagnosticLogRedactor.redact("""{"token":"$longVal"}"""))
    }

    @Test
    fun ringBufferEnforcesBoundsFormatsLocalOffsetNeverZAndRedactsBeforeTruncating() {
        var now = Instant.parse("2026-12-12T08:00:00.123Z").toEpochMilli()
        val ring =
            DiagnosticRingBuffer(
                maxEntries = 2000,
                maxBytes = 256 * 1024,
                clockMs = { now },
                zoneIdProvider = { ZoneOffset.UTC },
            )

        val tailSecret = "A".repeat(4100) + " password=superSecretPassword123"
        ring.log("core / emu!", "line1\r\nline2\n$tailSecret")
        val firstLine = ring.recentLines(1).single()
        assertTrue(firstLine, firstLine.startsWith("2026-12-12T08:00:00.123+00:00 [COREEMU] "))
        assertFalse("Must never emit Z offset", firstLine.contains("Z ["))
        assertTrue(firstLine, firstLine.contains("line1\\nline2\\n"))
        assertFalse(firstLine.contains("superSecretPassword123"))

        ring.log("!!!", "fallback tag")
        assertTrue(ring.recentLines(1).single().contains(" [APP] fallback tag"))

        val payload = "x".repeat(160)
        for (i in 0 until 5000) {
            now += 10L
            ring.log("CORE", "step=$i $payload")
        }
        assertTrue("size=${ring.size()}", ring.size() <= 2000)
        assertTrue("bytes=${ring.totalBytes()}", ring.totalBytes() <= 256 * 1024)
        assertTrue("dropped=${ring.droppedCount()}", ring.droppedCount() >= 3000L)
        assertTrue(ring.recentLines(1).single().contains("step=4999"))
    }

    @Test
    fun exportFilters10MinWindowAndTruncatesNewestPreservingWithin192KiB() {
        val base = Instant.parse("2026-12-12T10:00:00.000Z").toEpochMilli()
        val ring =
            DiagnosticRingBuffer(
                maxEntries = 2000,
                maxBytes = 256 * 1024,
                clockMs = { base },
                zoneIdProvider = { ZoneOffset.ofHours(8) },
            )
        ring.log("APP", "too-old-event", epochMs = base - 600_001L)
        ring.log("APP", "boundary-event", epochMs = base - 600_000L)
        ring.log("SYNC", "recent-event", epochMs = base - 1_000L)

        val smallReport =
            DeltaDiagLog.buildExportReport(
                subject = "delta-android: [v2.3.2] Audio stutter",
                versionName = "2.3.2",
                versionCode = 20302,
                osInfo = "Android 15 (SDK 35)",
                deviceInfo = "Pixel 9",
                locale = "en-US",
                userTitle = "Audio stutter",
                userDescription = "Seen syncing https://user:pw@dav.example.org",
                stateLines = listOf("roms=12 favorites=3"),
                ringBuffer = ring,
                nowMs = base,
                uptimeSec = 42,
                zoneId = ZoneOffset.ofHours(8),
            )
        assertTrue(smallReport.contains("Subject: delta-android: [v2.3.2] Audio stutter"))
        assertTrue(smallReport.contains("Project: delta-android"))
        assertTrue(smallReport.contains("User Title: Audio stutter"))
        assertTrue(smallReport.contains("https://user:<redacted>@dav.example.org"))
        assertFalse(smallReport.contains("too-old-event"))
        assertTrue(smallReport.contains("boundary-event"))
        assertTrue(smallReport.contains("recent-event"))
        assertTrue(smallReport.contains("+08:00"))
        assertEquals(
            "delta-android-diag-20261212-180000.txt",
            DeltaDiagLog.formatAttachmentFilename(nowMs = base, zoneId = ZoneOffset.ofHours(8)),
        )

        val bigRing =
            DiagnosticRingBuffer(
                maxEntries = 2000,
                maxBytes = 256 * 1024,
                clockMs = { base },
                zoneIdProvider = { ZoneOffset.UTC },
            )
        for (i in 0 until 700) {
            bigRing.log("CORE", "entry-$i " + "z".repeat(240), epochMs = base - 10_000L + i)
        }
        val bigSys = (0 until 400).map { i -> "12-12 09:59:59.000  100  100 I Delta : sys-$i " + "y".repeat(220) }
        val bigReport =
            DeltaDiagLog.buildExportReport(
                subject = "delta-android: [v2.3.2] Big report",
                versionName = "2.3.2",
                versionCode = 20302,
                osInfo = "Android 15 (SDK 35)",
                deviceInfo = "Pixel 9",
                locale = "en-US",
                ringBuffer = bigRing,
                systemLogLines = bigSys,
                nowMs = base,
                uptimeSec = 120,
                zoneId = ZoneOffset.UTC,
            )
        val utf8Size = bigReport.toByteArray(Charsets.UTF_8).size
        assertTrue("utf8Size=$utf8Size", utf8Size <= DiagnosticRingBuffer.MAX_EXPORT_BYTES)
        assertTrue(bigReport.contains("# … truncated "))
        assertTrue(bigReport.contains("entry-699"))
        assertTrue(bigReport.contains("sys-399"))
        assertFalse(bigReport.contains("entry-0 "))
    }

    @Test
    fun crashStorageWritesOnlyOnCrashRedactsCaps32KiBAndHonors30MinWindow() {
        val crashFile = File(tmp.root, "diag/last_crash.txt")
        val now = Instant.parse("2026-12-12T10:00:00.000Z").toEpochMilli()

        assertNull(CrashLogStorage.readRecentCrashIfFresh(crashFile, nowMs = now))
        assertFalse(crashFile.parentFile?.exists() == true)

        val bigMsg = "boom api_key=AIzaSyAbCdEfGhIjKlMnOpQrStUvWx " + "Q".repeat(40_000)
        assertTrue(
            CrashLogStorage.writeCrashFile(
                crashFile = crashFile,
                threadName = "main",
                throwable = IllegalStateException(bigMsg),
                recentRingLines = listOf("2026-12-12T09:59:59.000+00:00 [APP] token=abcdef123456"),
                nowMs = now,
                zoneId = ZoneOffset.UTC,
            ),
        )
        assertTrue(crashFile.isFile)
        assertTrue(crashFile.length() <= DiagnosticRingBuffer.MAX_CRASH_BYTES)
        val raw = crashFile.readText(Charsets.UTF_8)
        assertFalse(raw.contains("AIzaSyAbCdEfGhIjKlMnOpQrStUvWx"))
        assertTrue(raw.contains("<redacted>"))

        crashFile.setLastModified(now - 10 * 60 * 1000L)
        assertNotNull(CrashLogStorage.readRecentCrashIfFresh(crashFile, nowMs = now))

        crashFile.setLastModified(now - 31 * 60 * 1000L)
        assertNull(CrashLogStorage.readRecentCrashIfFresh(crashFile, nowMs = now))
        assertTrue(crashFile.isFile)

        crashFile.setLastModified(now - 25 * 60 * 60 * 1000L)
        assertNull(CrashLogStorage.readRecentCrashIfFresh(crashFile, nowMs = now))
        assertFalse(crashFile.exists())
    }

    @Test
    fun purgeStaleFilesPreservesFreshSiblingImageAndLogFiles() {
        val now = Instant.parse("2026-12-12T10:00:00.000Z").toEpochMilli()
        val dir = tmp.newFolder("feedback")
        val stale =
            File(dir, "old_image.jpg").apply {
                writeText("old")
                setLastModified(now - 25 * 60 * 60 * 1000L)
            }
        val freshImg =
            File(dir, "screenshot.png").apply {
                writeText("img")
                setLastModified(now - 5_000L)
            }
        val freshLog =
            File(dir, "delta-android-diag-20261212-100000.txt").apply {
                writeText("log")
                setLastModified(now - 1_000L)
            }
        CrashLogStorage.purgeStaleFiles(dir, nowMs = now)
        assertFalse("Stale >24h file must be purged", stale.exists())
        assertTrue("Fresh image must coexist with staged log", freshImg.isFile)
        assertTrue("Fresh staged log must coexist with image", freshLog.isFile)
    }

    @Test
    fun logcatParserHandlesJan1YearRolloverWindowContinuationAndRedaction() {
        val zone = ZoneId.of("Asia/Tokyo")
        val nowMs = Instant.parse("2026-01-01T00:03:00.000+09:00").toEpochMilli()
        val lines =
            listOf(
                "--------- beginning of main",
                "12-31 23:48:00.000  1234  1234 E Delta   : stale error",
                "    at com.codescv.delta.OldFrame(Old.kt:1)",
                "12-31 23:59:30.500  1234  1234 W Delta   : sync Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.secret",
                "    at com.codescv.delta.Sync(Sync.kt:42)",
                "01-01 00:02:00.123  1234  1234 I Delta   : ok",
            )
        val filtered =
            LogcatThreadtimeParser.filterAndRedact(
                rawLines = lines,
                nowMs = nowMs,
                windowMs = 600_000L,
                zoneId = zone,
            )
        assertEquals(3, filtered.size)
        assertTrue(filtered[0].contains("12-31 23:59:30.500"))
        assertTrue(filtered[0].contains("Authorization: Bearer <redacted>"))
        assertFalse(filtered[0].contains("eyJhbGciOiJIUzI1NiJ9"))
        assertEquals("    at com.codescv.delta.Sync(Sync.kt:42)", filtered[1])
        assertTrue(filtered[2].contains("01-01 00:02:00.123"))
    }

    @Test
    fun androidLogcatReaderDrainsLargeOutputBeforeWaitForAndBuildsExactArgs() {
        val nowMs = Instant.parse("2026-12-12T10:00:00.000Z").toEpochMilli()
        val capturedCmd = AtomicReference<List<String>>()
        val waitCalledAfterDrain = AtomicBoolean(false)
        val drained = AtomicBoolean(false)

        val payload =
            buildString {
                for (i in 0 until 600) {
                    append("12-12 09:59:59.000  4242  4242 I Delta : line-$i ")
                    append("x".repeat(120))
                    append('\n')
                }
            }.toByteArray(Charsets.UTF_8)
        assertTrue(payload.size > 80 * 1024)

        val fakeProcess =
            object : Process() {
                private val input =
                    object : ByteArrayInputStream(payload) {
                        override fun read(b: ByteArray, off: Int, len: Int): Int {
                            val n = super.read(b, off, len)
                            if (n == -1) drained.set(true)
                            return n
                        }
                    }

                override fun getOutputStream(): OutputStream = ByteArrayOutputStream()
                override fun getInputStream(): InputStream = input
                override fun getErrorStream(): InputStream = ByteArrayInputStream(ByteArray(0))
                override fun waitFor(): Int = 0
                override fun waitFor(timeout: Long, unit: TimeUnit): Boolean {
                    waitCalledAfterDrain.set(drained.get())
                    return true
                }
                override fun exitValue(): Int = 0
                override fun destroy() = Unit
                override fun destroyForcibly(): Process = this
            }

        val reader =
            AndroidLogcatReader(
                processStarter = { cmd ->
                    capturedCmd.set(cmd)
                    fakeProcess
                },
                nowMsProvider = { nowMs },
                zoneIdProvider = { ZoneOffset.UTC },
            )

        val result = reader.readRecent(pid = 4242, windowMs = 600_000L, maxLines = 500, timeoutMs = 2_000L)
        assertEquals(
            listOf("logcat", "-d", "-v", "threadtime", "-t", "500", "--pid=4242"),
            capturedCmd.get(),
        )
        assertTrue("stdout must be drained", drained.get())
        assertTrue("waitFor must only be called AFTER stdout is drained", waitCalledAfterDrain.get())
        assertTrue(result.isNotEmpty())
        assertTrue(result.last().contains("line-599"))
        assertTrue(result.joinToString("\n").toByteArray(Charsets.UTF_8).size <= 64 * 1024)
    }

    @Test
    fun androidLogcatReaderWatchdogCallsDestroyForciblyOnStalledProcess() {
        val nowMs = Instant.parse("2026-12-12T10:00:00.000Z").toEpochMilli()
        val destroyed = AtomicBoolean(false)
        val pipeOut = PipedOutputStream()
        val pipeIn = PipedInputStream(pipeOut)

        val hangingProcess =
            object : Process() {
                override fun getOutputStream(): OutputStream = ByteArrayOutputStream()
                override fun getInputStream(): InputStream = pipeIn
                override fun getErrorStream(): InputStream = ByteArrayInputStream(ByteArray(0))
                override fun waitFor(): Int = 0
                override fun waitFor(timeout: Long, unit: TimeUnit): Boolean = false
                override fun exitValue(): Int = 137
                override fun destroy() {
                    destroyed.set(true)
                    runCatching { pipeOut.close() }
                    runCatching { pipeIn.close() }
                }
                override fun destroyForcibly(): Process {
                    destroy()
                    return this
                }
            }

        val reader =
            AndroidLogcatReader(
                processStarter = { hangingProcess },
                nowMsProvider = { nowMs },
                zoneIdProvider = { ZoneOffset.UTC },
            )

        val start = System.currentTimeMillis()
        val lines = reader.readRecent(pid = 999, windowMs = 600_000L, maxLines = 500, timeoutMs = 200L)
        val elapsed = System.currentTimeMillis() - start

        assertTrue("watchdog must call destroyForcibly()", destroyed.get())
        assertTrue("watchdog must unblock promptly (elapsed=${elapsed}ms)", elapsed < 1_500L)
        assertTrue(lines.isEmpty())
    }

    @Test
    fun manifestDeclaresCompleteFeedbackQueriesAndFilePathsExposesFeedbackDir() {
        val manifest =
            listOf(
                File("src/main/AndroidManifest.xml"),
                File("app/src/main/AndroidManifest.xml"),
            ).first { it.isFile }.readText()

        assertTrue(manifest.contains("<queries>"))
        assertTrue(manifest.contains("android.intent.action.SENDTO"))
        assertTrue(manifest.contains("android.intent.action.VIEW"))
        assertTrue(manifest.contains("android:scheme=\"mailto\""))
        assertTrue(manifest.contains("android.intent.action.SEND\""))
        assertTrue(manifest.contains("android.intent.action.SEND_MULTIPLE"))
        assertTrue(manifest.contains("android:mimeType=\"image/*\""))
        assertTrue(manifest.contains("android:mimeType=\"text/plain\""))
        assertTrue(manifest.contains("android:mimeType=\"*/*\""))
        assertTrue(manifest.contains("android:mimeType=\"message/rfc822\""))
        assertTrue(manifest.contains("com.google.android.gm"))

        val filePaths =
            listOf(
                File("src/main/res/xml/file_paths.xml"),
                File("app/src/main/res/xml/file_paths.xml"),
            ).first { it.isFile }.readText()
        assertTrue(filePaths.contains("path=\"feedback/\""))
    }
}
