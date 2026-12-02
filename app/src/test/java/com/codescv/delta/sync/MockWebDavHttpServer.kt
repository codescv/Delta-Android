package com.codescv.delta.sync

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Base64
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Pure-JVM `ServerSocket` RFC 4918 WebDAV mock server (zero `com.sun.*` imports).
 * Exercises the real OkHttp-backed [WebDavDriveClient]: Basic Auth, User-Agent,
 * PROPFIND (Depth 0 & 1, multi-namespace XML, self-entry), MKCOL (201/405/409),
 * GET/PUT binary payloads, ETag/Last-Modified, and DELETE.
 */
class MockWebDavHttpServer(
    var username: String = "delta-user",
    var password: String = "s3cr3t-pass!",
    val basePathPrefix: String = "",
) : Closeable {

    enum class XmlNamespaceStyle {
        UPPER_D,
        LOWER_D,
        DEFAULT_NS,
    }

    enum class EtagStyle {
        QUOTED_MD5,
        WEAK_UPPERCASE_MD5,
        NON_MD5_INODE,
        NONE,
    }

    data class StoredFile(
        var bytes: ByteArray,
        var mimeType: String = "application/octet-stream",
        var modifiedTimeMs: Long = 1_700_000_000_000L,
        var customEtag: String? = null,
    )

    data class RecordedRequest(
        val method: String,
        val rawPath: String,
        val headers: Map<String, String>,
        val bodySize: Int,
    )

    private val folders = ConcurrentHashMap.newKeySet<String>().apply { add("") }
    private val files = ConcurrentHashMap<String, StoredFile>()
    private val running = AtomicBoolean(true)
    private val executor = Executors.newCachedThreadPool()
    private val serverSocket = ServerSocket(0, 32, InetAddress.getLoopbackAddress())

    val requestHistory = CopyOnWriteArrayList<RecordedRequest>()
    val putCount = AtomicInteger(0)
    val getCount = AtomicInteger(0)

    @Volatile
    var xmlNamespaceStyle: XmlNamespaceStyle = XmlNamespaceStyle.UPPER_D

    @Volatile
    var etagStyle: EtagStyle = EtagStyle.QUOTED_MD5

    @Volatile
    var useAbsoluteHref: Boolean = false

    @Volatile
    var useIso8601Dates: Boolean = false

    @Volatile
    var include404Propstat: Boolean = true

    @Volatile
    var omitPutLastModified: Boolean = false

    @Volatile
    var strictMkcolParents: Boolean = true

    @Volatile
    var forceStatusOnNextRequest: Int? = null

    @Volatile
    var customPropfindRawXml: String? = null

    @Volatile
    var clockMs: Long = 1_700_000_000_000L

    val port: Int get() = serverSocket.localPort
    val baseUrl: String
        get() {
            val cleanPrefix = basePathPrefix.trim('/')
            return if (cleanPrefix.isEmpty()) {
                "http://127.0.0.1:$port"
            } else {
                "http://127.0.0.1:$port/$cleanPrefix"
            }
        }

    init {
        executor.execute {
            while (running.get()) {
                val client = try {
                    serverSocket.accept()
                } catch (_: Exception) {
                    break
                }
                executor.execute { handleClient(client) }
            }
        }
    }

    fun seedFolder(relPath: String) {
        val clean = relPath.trim('/')
        if (clean.isEmpty()) return
        val parts = clean.split('/')
        var acc = ""
        for (part in parts) {
            acc = if (acc.isEmpty()) part else "$acc/$part"
            folders.add(acc)
        }
    }

    fun seedFile(
        relPath: String,
        bytes: ByteArray,
        mimeType: String = "application/octet-stream",
        modifiedTimeMs: Long = clockMs,
        customEtag: String? = null,
    ) {
        val clean = relPath.trim('/')
        if ('/' in clean) {
            seedFolder(clean.substringBeforeLast('/'))
        }
        files[clean] = StoredFile(
            bytes = bytes.copyOf(),
            mimeType = mimeType,
            modifiedTimeMs = modifiedTimeMs,
            customEtag = customEtag,
        )
    }

    fun getFile(relPath: String): StoredFile? = files[relPath.trim('/')]

    fun hasFolder(relPath: String): Boolean = relPath.trim('/') in folders

    fun allFilePaths(): Set<String> = files.keys.toSet()

    private fun handleClient(socket: Socket) {
        socket.use { sock ->
            sock.soTimeout = 10_000
            val input = BufferedInputStream(sock.getInputStream())
            val output = sock.getOutputStream()
            val req = readRequest(input) ?: return
            val resp = dispatch(req)
            writeResponse(output, resp)
            output.flush()
        }
    }

    private data class HttpReq(
        val method: String,
        val rawPath: String,
        val headers: Map<String, String>,
        val body: ByteArray,
    )

    private data class HttpResp(
        val status: Int,
        val reason: String = statusReason(status),
        val contentType: String = "text/plain; charset=utf-8",
        val body: ByteArray = ByteArray(0),
        val extraHeaders: Map<String, String> = emptyMap(),
    )

    private fun dispatch(req: HttpReq): HttpResp {
        requestHistory.add(RecordedRequest(req.method, req.rawPath, req.headers, req.body.size))

        val forced = forceStatusOnNextRequest
        if (forced != null) {
            forceStatusOnNextRequest = null
            return HttpResp(forced, body = "Forced status $forced".toByteArray(Charsets.UTF_8))
        }

        // Verify Basic Auth
        val expectedAuth = "Basic " + Base64.getEncoder()
            .encodeToString("$username:$password".toByteArray(Charsets.UTF_8))
        if (req.headers["authorization"] != expectedAuth) {
            return HttpResp(
                status = 401,
                body = "Unauthorized".toByteArray(Charsets.UTF_8),
                extraHeaders = mapOf("WWW-Authenticate" to """Basic realm="Delta WebDAV""""),
            )
        }

        val decodedFullPath = WebDavDriveClient.normalizeDecodedPath(WebDavDriveClient.percentDecode(req.rawPath))
        val cleanPrefix = WebDavDriveClient.normalizeDecodedPath(basePathPrefix)
        val relPath = when {
            cleanPrefix.isEmpty() -> decodedFullPath.trim('/')
            decodedFullPath == cleanPrefix -> ""
            decodedFullPath.startsWith("$cleanPrefix/") -> decodedFullPath.removePrefix("$cleanPrefix/").trim('/')
            else -> return HttpResp(404, body = "Outside WebDAV prefix".toByteArray(Charsets.UTF_8))
        }

        return when (req.method.uppercase(Locale.US)) {
            "PROPFIND" -> handlePropfind(relPath, req.headers["depth"] ?: "1")
            "MKCOL" -> handleMkcol(relPath)
            "GET" -> handleGet(relPath)
            "PUT" -> handlePut(relPath, req)
            "DELETE" -> handleDelete(relPath)
            else -> HttpResp(405, body = "Method not allowed".toByteArray(Charsets.UTF_8))
        }
    }

    private fun handlePropfind(relPath: String, depth: String): HttpResp {
        customPropfindRawXml?.let { raw ->
            return HttpResp(207, contentType = "application/xml; charset=utf-8", body = raw.toByteArray(Charsets.UTF_8))
        }
        val isFolder = relPath in folders
        val file = files[relPath]
        if (!isFolder && file == null) {
            return HttpResp(404, body = "Not Found".toByteArray(Charsets.UTF_8))
        }

        val responses = StringBuilder()
        if (isFolder) {
            responses.append(formatFolderResponseXml(relPath))
            if (depth != "0") {
                val prefix = if (relPath.isEmpty()) "" else "$relPath/"
                // Direct child folders
                folders.filter { candidate ->
                    candidate.isNotEmpty() &&
                        candidate.startsWith(prefix) &&
                        '/' !in candidate.removePrefix(prefix)
                }.sorted().forEach { childFolder ->
                    responses.append(formatFolderResponseXml(childFolder))
                }
                // Direct child files
                files.entries.filter { (candidate, _) ->
                    candidate.startsWith(prefix) &&
                        '/' !in candidate.removePrefix(prefix)
                }.sortedBy { it.key }.forEach { (childFile, stored) ->
                    responses.append(formatFileResponseXml(childFile, stored))
                }
            }
        } else {
            responses.append(formatFileResponseXml(relPath, file!!))
        }

        val xml = when (xmlNamespaceStyle) {
            XmlNamespaceStyle.UPPER_D ->
                """<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">$responses</D:multistatus>"""
            XmlNamespaceStyle.LOWER_D ->
                """<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">$responses</d:multistatus>"""
            XmlNamespaceStyle.DEFAULT_NS ->
                """<?xml version="1.0" encoding="utf-8"?><multistatus xmlns="DAV:">$responses</multistatus>"""
        }
        return HttpResp(207, contentType = "application/xml; charset=utf-8", body = xml.toByteArray(Charsets.UTF_8))
    }

    private fun handleMkcol(relPath: String): HttpResp {
        if (relPath.isEmpty() || relPath in folders) {
            return HttpResp(405, body = "Collection already exists".toByteArray(Charsets.UTF_8))
        }
        if (strictMkcolParents && '/' in relPath) {
            val parent = relPath.substringBeforeLast('/')
            if (parent !in folders) {
                return HttpResp(409, body = "Missing parent collection: $parent".toByteArray(Charsets.UTF_8))
            }
        }
        folders.add(relPath)
        return HttpResp(201)
    }

    private fun handleGet(relPath: String): HttpResp {
        val stored = files[relPath] ?: return HttpResp(404, body = "Not Found".toByteArray(Charsets.UTF_8))
        getCount.incrementAndGet()
        val extra = LinkedHashMap<String, String>()
        computeEtag(stored)?.let { extra["ETag"] = it }
        extra["Last-Modified"] = formatRfc1123(stored.modifiedTimeMs)
        return HttpResp(200, contentType = stored.mimeType, body = stored.bytes, extraHeaders = extra)
    }

    private fun handlePut(relPath: String, req: HttpReq): HttpResp {
        if (relPath.isEmpty()) return HttpResp(405)
        if ('/' in relPath) {
            val parent = relPath.substringBeforeLast('/')
            if (strictMkcolParents && parent !in folders) {
                return HttpResp(409, body = "Missing parent collection: $parent".toByteArray(Charsets.UTF_8))
            }
            if (!strictMkcolParents) seedFolder(parent)
        }
        val existed = files.containsKey(relPath)
        val mime = req.headers["content-type"] ?: "application/octet-stream"
        // Truncate server modified time to 1-second precision like real HTTP/WebDAV servers.
        val mtimeSecMs = (clockMs / 1000L) * 1000L
        val stored = StoredFile(
            bytes = req.body.copyOf(),
            mimeType = mime,
            modifiedTimeMs = mtimeSecMs,
        )
        files[relPath] = stored
        putCount.incrementAndGet()
        val extra = LinkedHashMap<String, String>()
        computeEtag(stored)?.let { extra["ETag"] = it }
        if (!omitPutLastModified) {
            extra["Last-Modified"] = formatRfc1123(stored.modifiedTimeMs)
        }
        return HttpResp(if (existed) 204 else 201, extraHeaders = extra)
    }

    private fun handleDelete(relPath: String): HttpResp {
        val removedFile = files.remove(relPath) != null
        val removedFolder = folders.remove(relPath)
        return if (removedFile || removedFolder) HttpResp(204) else HttpResp(404)
    }

    private fun computeEtag(stored: StoredFile): String? {
        stored.customEtag?.let { return it }
        val md5 = md5Hex(stored.bytes)
        return when (etagStyle) {
            EtagStyle.QUOTED_MD5 -> "\"$md5\""
            EtagStyle.WEAK_UPPERCASE_MD5 -> "W/\"${md5.uppercase(Locale.US)}\""
            EtagStyle.NON_MD5_INODE -> "\"${stored.bytes.size}-${stored.modifiedTimeMs}\""
            EtagStyle.NONE -> null
        }
    }

    private fun formatHref(relPath: String, isCollection: Boolean): String {
        val cleanPrefix = basePathPrefix.trim('/')
        val combined = listOf(cleanPrefix, relPath.trim('/'))
            .filter { it.isNotEmpty() }
            .joinToString("/")
        val encodedPath = if (combined.isEmpty()) {
            "/"
        } else {
            "/${WebDavDriveClient.encodePathSegments(combined)}" + if (isCollection) "/" else ""
        }
        return if (useAbsoluteHref) "http://127.0.0.1:$port$encodedPath" else encodedPath
    }

    private fun tag(name: String): String = when (xmlNamespaceStyle) {
        XmlNamespaceStyle.UPPER_D -> "D:$name"
        XmlNamespaceStyle.LOWER_D -> "d:$name"
        XmlNamespaceStyle.DEFAULT_NS -> name
    }

    private fun formatFolderResponseXml(relPath: String): String {
        val href = escapeXml(formatHref(relPath, isCollection = true))
        val notFoundPropstat = if (include404Propstat) {
            "<${tag("propstat")}><${tag("prop")}><${tag("getcontentlength")}/><${tag("getetag")}/></${tag("prop")}><${tag("status")}>HTTP/1.1 404 Not Found</${tag("status")}></${tag("propstat")}>"
        } else {
            ""
        }
        return "<${tag("response")}>" +
            "<${tag("href")}>$href</${tag("href")}>" +
            "<${tag("propstat")}>" +
            "<${tag("prop")}>" +
            "<${tag("resourcetype")}><${tag("collection")}/></${tag("resourcetype")}>" +
            "<${tag("getlastmodified")}>${formatDate(clockMs)}</${tag("getlastmodified")}>" +
            "</${tag("prop")}>" +
            "<${tag("status")}>HTTP/1.1 200 OK</${tag("status")}>" +
            "</${tag("propstat")}>" +
            notFoundPropstat +
            "</${tag("response")}>"
    }

    private fun formatFileResponseXml(relPath: String, stored: StoredFile): String {
        val href = escapeXml(formatHref(relPath, isCollection = false))
        val etagXml = computeEtag(stored)?.let { "<${tag("getetag")}>${escapeXml(it)}</${tag("getetag")}>" }.orEmpty()
        return "<${tag("response")}>" +
            "<${tag("href")}>$href</${tag("href")}>" +
            "<${tag("propstat")}>" +
            "<${tag("prop")}>" +
            "<${tag("resourcetype")}/>" +
            "<${tag("getcontentlength")}>${stored.bytes.size}</${tag("getcontentlength")}>" +
            "<${tag("getlastmodified")}>${formatDate(stored.modifiedTimeMs)}</${tag("getlastmodified")}>" +
            "<${tag("getcontenttype")}>${escapeXml(stored.mimeType)}</${tag("getcontenttype")}>" +
            etagXml +
            "</${tag("prop")}>" +
            "<${tag("status")}>HTTP/1.1 200 OK</${tag("status")}>" +
            "</${tag("propstat")}>" +
            "</${tag("response")}>"
    }

    private fun formatDate(epochMs: Long): String =
        if (useIso8601Dates) Instant.ofEpochMilli(epochMs).toString() else formatRfc1123(epochMs)

    private fun formatRfc1123(epochMs: Long): String =
        DateTimeFormatter.RFC_1123_DATE_TIME.format(Instant.ofEpochMilli(epochMs).atOffset(ZoneOffset.UTC))

    private fun escapeXml(raw: String): String =
        raw.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

    private fun readRequest(input: InputStream): HttpReq? {
        val requestLine = readLine(input) ?: return null
        val parts = requestLine.split(' ')
        if (parts.size < 2) return null
        val method = parts[0]
        val rawPath = parts[1].substringBefore('?')

        val headers = LinkedHashMap<String, String>()
        while (true) {
            val line = readLine(input) ?: break
            if (line.isEmpty()) break
            val colon = line.indexOf(':')
            if (colon > 0) {
                headers[line.substring(0, colon).trim().lowercase(Locale.US)] =
                    line.substring(colon + 1).trim()
            }
        }

        val body = when {
            headers["transfer-encoding"]?.contains("chunked", ignoreCase = true) == true -> readChunkedBody(input)
            else -> {
                val len = headers["content-length"]?.toIntOrNull() ?: 0
                if (len > 0) readExact(input, len) else ByteArray(0)
            }
        }
        return HttpReq(method, rawPath, headers, body)
    }

    private fun readChunkedBody(input: InputStream): ByteArray {
        val out = ByteArrayOutputStream()
        while (true) {
            val sizeLine = readLine(input) ?: break
            val chunkSize = sizeLine.substringBefore(';').trim().toIntOrNull(16) ?: break
            if (chunkSize == 0) {
                readLine(input)
                break
            }
            out.write(readExact(input, chunkSize))
            readLine(input)
        }
        return out.toByteArray()
    }

    private fun readExact(input: InputStream, count: Int): ByteArray {
        val buf = ByteArray(count)
        var off = 0
        while (off < count) {
            val n = input.read(buf, off, count - off)
            if (n <= 0) break
            off += n
        }
        return if (off == count) buf else buf.copyOf(off)
    }

    private fun readLine(input: InputStream): String? {
        val out = ByteArrayOutputStream()
        var b = input.read()
        if (b == -1) return null
        while (b != -1) {
            if (b == '\n'.code) break
            if (b != '\r'.code) out.write(b)
            b = input.read()
        }
        return out.toString(Charsets.UTF_8.name())
    }

    private fun writeResponse(output: java.io.OutputStream, resp: HttpResp) {
        val sb = StringBuilder()
        sb.append("HTTP/1.1 ").append(resp.status).append(' ').append(resp.reason).append("\r\n")
        sb.append("Content-Type: ").append(resp.contentType).append("\r\n")
        sb.append("Content-Length: ").append(resp.body.size).append("\r\n")
        sb.append("Connection: close\r\n")
        for ((k, v) in resp.extraHeaders) {
            sb.append(k).append(": ").append(v).append("\r\n")
        }
        sb.append("\r\n")
        output.write(sb.toString().toByteArray(Charsets.US_ASCII))
        if (resp.body.isNotEmpty()) {
            output.write(resp.body)
        }
    }

    override fun close() {
        running.set(false)
        runCatching { serverSocket.close() }
        executor.shutdownNow()
    }

    companion object {
        private fun statusReason(code: Int): String = when (code) {
            200 -> "OK"
            201 -> "Created"
            204 -> "No Content"
            207 -> "Multi-Status"
            401 -> "Unauthorized"
            403 -> "Forbidden"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            409 -> "Conflict"
            500 -> "Internal Server Error"
            503 -> "Service Unavailable"
            else -> "Status $code"
        }
    }
}
