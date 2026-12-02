package com.codescv.delta.sync

import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.i18n.StrKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.Credentials
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import org.w3c.dom.Element
import org.w3c.dom.Node
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.SocketTimeoutException
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.concurrent.TimeUnit
import javax.xml.parsers.DocumentBuilderFactory

/**
 * RFC 4918 WebDAV adapter implementing [DriveApi] over OkHttp.
 *
 * Uses relative paths as [DriveFile.id] (e.g. `Delta Sync/games/<gameKey>/save.srm`) so 100% of
 * [GoogleDriveSyncEngine] (3-way sync, MD5 dedup, `.conflict-*.bak`, stale auto-state invalidation,
 * SaveConflictDialog, TOCTOU guard, and auto-sync) works identically with Cloudflare R2, Nextcloud,
 * Apache/nginx WebDAV, Synology, and Delta iOS.
 */
class WebDavDriveClient(
    baseUrl: String,
    private val username: String,
    private val password: String,
    private val clock: SyncClock = SyncClock.SYSTEM,
    connectTimeoutSec: Long = DEFAULT_CONNECT_TIMEOUT_SEC,
    readTimeoutSec: Long = DEFAULT_READ_TIMEOUT_SEC,
    writeTimeoutSec: Long = DEFAULT_WRITE_TIMEOUT_SEC,
    private val maxAttempts: Int = DEFAULT_MAX_ATTEMPTS,
    private val baseBackoffMs: Long = DEFAULT_BACKOFF_MS,
    httpClient: OkHttpClient? = null,
) : DriveApi {

    val normalizedBaseUrl: String = normalizeBaseUrl(baseUrl)
    private val originUrl: String
    private val basePath: String
    private val authHeader: String = Credentials.basic(username, password, Charsets.UTF_8)
    private val secretsToRedact: List<String> = buildList {
        if (password.isNotEmpty()) add(password)
        add(authHeader)
        val rawBasic = authHeader.removePrefix("Basic ").trim()
        if (rawBasic.isNotEmpty()) add(rawBasic)
    }

    private val client: OkHttpClient = httpClient ?: OkHttpClient.Builder()
        .connectTimeout(connectTimeoutSec, TimeUnit.SECONDS)
        .readTimeout(readTimeoutSec, TimeUnit.SECONDS)
        .writeTimeout(writeTimeoutSec, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build()

    init {
        val parsed = normalizedBaseUrl.toHttpUrlOrNull()
            ?: throw IllegalArgumentException(DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_INVALID_URL))
        val defaultPort = (parsed.scheme == "http" && parsed.port == 80) ||
            (parsed.scheme == "https" && parsed.port == 443)
        val hostPart = if (':' in parsed.host) "[${parsed.host}]" else parsed.host
        originUrl = if (defaultPort) {
            "${parsed.scheme}://$hostPart"
        } else {
            "${parsed.scheme}://$hostPart:${parsed.port}"
        }
        basePath = normalizeDecodedPath(percentDecode(parsed.encodedPath))
    }

    /**
     * Verifies server reachability, WebDAV capability, and credentials using `PROPFIND Depth: 0`.
     * When [baseUrl] points to a subpath collection that does not yet exist (`404`), creates the
     * subpath via `MKCOL` and re-verifies with `PROPFIND Depth: 0`.
     */
    suspend fun testConnection() {
        var outcome = executeRequest(
            method = "PROPFIND",
            url = buildUrl("", trailingSlash = true),
            body = PROPFIND_TEST_BODY.toRequestBody(XML_MEDIA_TYPE),
            extraHeaders = listOf("Depth" to "0"),
        )
        if (outcome.status == 404 && basePath.isNotEmpty()) {
            if (tryCreateBasePath()) {
                outcome = executeRequest(
                    method = "PROPFIND",
                    url = buildUrl("", trailingSlash = true),
                    body = PROPFIND_TEST_BODY.toRequestBody(XML_MEDIA_TYPE),
                    extraHeaders = listOf("Depth" to "0"),
                )
            }
        }
        when (outcome.status) {
            200, 204, 207 -> return
            401, 403 -> throw authException(outcome.status)
            404, 405, 501 -> throw DriveApiException(
                status = outcome.status,
                reason = "unsupported",
                message = DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_ENDPOINT, outcome.status),
            )
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    private suspend fun tryCreateBasePath(): Boolean {
        val segments = basePath.trim('/').split('/').filter { it.isNotEmpty() }
        if (segments.isEmpty()) return false
        var acc = ""
        for ((index, seg) in segments.withIndex()) {
            acc = if (acc.isEmpty()) seg else "$acc/$seg"
            val url = "$originUrl/${encodePathSegments(acc)}/"
            val res = executeRequest(method = "MKCOL", url = url, body = null)
            val isLast = index == segments.lastIndex
            when (res.status) {
                200, 201, 204 -> continue
                405 -> if (!isLast) continue else return false
                401, 403 -> throw authException(res.status)
                else -> return false
            }
        }
        return true
    }

    override suspend fun findOrCreateFolder(name: String, parentId: String?): DriveFile {
        val cleanName = name.trim('/')
        val cleanParent = parentId?.trim('/')?.takeIf { it.isNotEmpty() }
        val relPath = if (cleanParent == null) cleanName else "$cleanParent/$cleanName"
        ensureCollection(relPath)
        return DriveFile(
            id = relPath,
            name = cleanName,
            mimeType = DRIVE_FOLDER_MIME,
            parents = listOfNotNull(cleanParent),
        )
    }

    private suspend fun ensureCollection(relPath: String, allowCreateParents: Boolean = true) {
        val clean = relPath.trim('/')
        if (clean.isEmpty()) return
        val outcome = executeRequest(
            method = "MKCOL",
            url = buildUrl(clean, trailingSlash = true),
            body = null,
        )
        when (outcome.status) {
            200, 201, 204, 405 -> return
            409 -> {
                if (allowCreateParents) {
                    if ('/' in clean) {
                        ensureCollection(clean.substringBeforeLast('/'), allowCreateParents = true)
                        ensureCollection(clean, allowCreateParents = false)
                        return
                    } else if (basePath.isNotEmpty() && tryCreateBasePath()) {
                        ensureCollection(clean, allowCreateParents = false)
                        return
                    }
                }
                throw httpException(outcome.status, outcome.body)
            }
            401, 403 -> throw authException(outcome.status)
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    override suspend fun listChildren(folderId: String): List<DriveFile> {
        val cleanFolder = folderId.trim('/')
        val outcome = executeRequest(
            method = "PROPFIND",
            url = buildUrl(cleanFolder, trailingSlash = true),
            body = PROPFIND_LIST_BODY.toRequestBody(XML_MEDIA_TYPE),
            extraHeaders = listOf("Depth" to "1"),
        )
        return when (outcome.status) {
            404 -> emptyList()
            200, 207 -> parseMultiStatus(outcome.body, cleanFolder)
            401, 403 -> throw authException(outcome.status)
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    override suspend fun downloadFile(fileId: String): ByteArray {
        val cleanId = fileId.trim('/')
        val outcome = executeRequest(
            method = "GET",
            url = buildUrl(cleanId, trailingSlash = false),
            body = null,
        )
        return when (outcome.status) {
            in 200..299 -> outcome.body
            404 -> throw DriveFileNotFoundException("WebDAV file not found: $cleanId")
            401, 403 -> throw authException(outcome.status)
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    override suspend fun uploadFile(
        parentId: String,
        name: String,
        mimeType: String,
        content: ByteArray,
        existingFileId: String?,
        modifiedTimeMs: Long?,
    ): DriveFile {
        val cleanParent = parentId.trim('/')
        val cleanName = name.trim('/')
        val relPath = existingFileId?.trim('/')?.takeIf { it.isNotEmpty() }
            ?: if (cleanParent.isEmpty()) cleanName else "$cleanParent/$cleanName"

        val mediaType = mimeType.toMediaTypeOrNull() ?: OCTET_STREAM_MEDIA_TYPE
        var outcome = executeRequest(
            method = "PUT",
            url = buildUrl(relPath, trailingSlash = false),
            body = content.toRequestBody(mediaType),
            extraHeaders = listOf("Content-Type" to mimeType),
        )
        if (outcome.status == 409 && '/' in relPath) {
            ensureCollection(relPath.substringBeforeLast('/'))
            outcome = executeRequest(
                method = "PUT",
                url = buildUrl(relPath, trailingSlash = false),
                body = content.toRequestBody(mediaType),
                extraHeaders = listOf("Content-Type" to mimeType),
            )
        }

        when (outcome.status) {
            200, 201, 204 -> {
                var etagMd5 = parseEtagMd5(outcome.header("ETag"))
                var serverModified = parseWebDavDateMs(outcome.header("Last-Modified")).takeIf { it > 0L }
                // Servers like Apache mod_dav, Synology, or nginx-dav-ext may return non-MD5 ETags
                // and omit Last-Modified on PUT. Probe the file with PROPFIND Depth: 0 so we store
                // the server's actual getlastmodified/getetag and avoid false conflicts on next sync.
                if (etagMd5 == null || serverModified == null) {
                    val probed = runCatching { fetchSingleFileProps(relPath) }.getOrNull()
                    if (probed != null) {
                        if (etagMd5 == null && probed.first != null) etagMd5 = probed.first
                        if (serverModified == null && probed.second > 0L) serverModified = probed.second
                    }
                }
                return DriveFile(
                    id = relPath,
                    name = cleanName,
                    mimeType = mimeType,
                    md5Checksum = etagMd5 ?: md5Hex(content),
                    modifiedTimeMs = serverModified ?: modifiedTimeMs ?: clock.nowMs(),
                    size = content.size.toLong(),
                    parents = if (cleanParent.isEmpty()) emptyList() else listOf(cleanParent),
                )
            }
            404 -> throw DriveFileNotFoundException("WebDAV upload target not found: $relPath")
            401, 403 -> throw authException(outcome.status)
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    private suspend fun fetchSingleFileProps(relPath: String): Pair<String?, Long>? {
        val outcome = executeRequest(
            method = "PROPFIND",
            url = buildUrl(relPath, trailingSlash = false),
            body = PROPFIND_LIST_BODY.toRequestBody(XML_MEDIA_TYPE),
            extraHeaders = listOf("Depth" to "0"),
        )
        if (outcome.status != 200 && outcome.status != 207) return null
        val xmlBytes = outcome.body
        if (xmlBytes.isEmpty()) return null
        val rawText = xmlBytes.toString(Charsets.UTF_8)
        if (rawText.isBlank() || FORBIDDEN_XML_DECLARATION.containsMatchIn(rawText)) return null

        val doc = newHardenedDocumentBuilder().parse(ByteArrayInputStream(xmlBytes))
        val allNodes = doc.getElementsByTagNameNS("*", "*")
        for (i in 0 until allNodes.length) {
            val node = allNodes.item(i) as? Element ?: continue
            if (!localNameOf(node).equals("response", ignoreCase = true)) continue
            var etagMd5: String? = null
            var modifiedMs = 0L
            for (propstat in directChildrenByLocalName(node, "propstat")) {
                val statusText = firstChildByLocalName(propstat, "status")?.textContent?.trim()
                if (!statusText.isNullOrEmpty() && !HTTP_2XX_STATUS_REGEX.containsMatchIn(statusText)) {
                    continue
                }
                val prop = firstChildByLocalName(propstat, "prop") ?: continue
                val propChildren = prop.childNodes
                for (p in 0 until propChildren.length) {
                    val propEl = propChildren.item(p) as? Element ?: continue
                    when (localNameOf(propEl).lowercase(Locale.US)) {
                        "getlastmodified" -> {
                            val parsed = parseWebDavDateMs(propEl.textContent)
                            if (parsed > 0L) modifiedMs = parsed
                        }
                        "getetag" -> {
                            parseEtagMd5(propEl.textContent)?.let { etagMd5 = it }
                        }
                    }
                }
            }
            return etagMd5 to modifiedMs
        }
        return null
    }

    suspend fun deleteFile(fileId: String) {
        val cleanId = fileId.trim('/')
        val outcome = executeRequest(
            method = "DELETE",
            url = buildUrl(cleanId, trailingSlash = false),
            body = null,
        )
        when (outcome.status) {
            200, 204, 404 -> return
            401, 403 -> throw authException(outcome.status)
            else -> throw httpException(outcome.status, outcome.body)
        }
    }

    internal fun buildUrl(relPath: String, trailingSlash: Boolean): String {
        val clean = relPath.trim('/')
        val encoded = if (clean.isEmpty()) "" else "/${encodePathSegments(clean)}"
        val suffix = if (trailingSlash) "/" else ""
        return "$normalizedBaseUrl$encoded$suffix"
    }

    internal fun parseMultiStatus(xmlBytes: ByteArray, folderId: String): List<DriveFile> {
        if (xmlBytes.isEmpty()) return emptyList()
        val rawText = xmlBytes.toString(Charsets.UTF_8)
        if (rawText.isBlank()) return emptyList()
        if (FORBIDDEN_XML_DECLARATION.containsMatchIn(rawText)) {
            throw IOException("WebDAV XML DOCTYPE/ENTITY declarations are not allowed")
        }

        val doc = try {
            newHardenedDocumentBuilder().parse(ByteArrayInputStream(xmlBytes))
        } catch (e: Exception) {
            throw IOException("Malformed WebDAV XML response: ${redact(e.message ?: e.javaClass.simpleName)}", e)
        }

        val cleanFolder = folderId.trim('/')
        val expectedFolderPath = normalizeDecodedPath(
            if (cleanFolder.isEmpty()) basePath else "$basePath/$cleanFolder",
        )
        val childPrefix = if (expectedFolderPath.isEmpty()) "/" else "$expectedFolderPath/"

        val results = ArrayList<DriveFile>()
        val allNodes = doc.getElementsByTagNameNS("*", "*")
        for (i in 0 until allNodes.length) {
            val node = allNodes.item(i) as? Element ?: continue
            if (!localNameOf(node).equals("response", ignoreCase = true)) continue

            val hrefRaw = firstChildByLocalName(node, "href")?.textContent?.trim().orEmpty()
            if (hrefRaw.isEmpty()) continue

            val decodedHrefPath = normalizeDecodedPath(percentDecode(extractRawPath(hrefRaw)))
            // Skip self-folder entry (with or without trailing slash).
            if (decodedHrefPath == expectedFolderPath) continue
            if (!decodedHrefPath.startsWith(childPrefix)) continue

            val childName = decodedHrefPath.removePrefix(childPrefix).trimEnd('/')
            if (childName.isEmpty() || '/' in childName || childName == "." || childName == "..") {
                continue
            }

            var isCollection = false
            var contentLength = 0L
            var modifiedTimeMs = 0L
            var etagMd5: String? = null
            var contentType: String? = null

            val propstats = directChildrenByLocalName(node, "propstat")
            for (propstat in propstats) {
                val statusText = firstChildByLocalName(propstat, "status")?.textContent?.trim()
                if (!statusText.isNullOrEmpty() && !HTTP_2XX_STATUS_REGEX.containsMatchIn(statusText)) {
                    continue
                }
                val prop = firstChildByLocalName(propstat, "prop") ?: continue
                val propChildren = prop.childNodes
                for (p in 0 until propChildren.length) {
                    val propEl = propChildren.item(p) as? Element ?: continue
                    when (localNameOf(propEl).lowercase(Locale.US)) {
                        "resourcetype" -> {
                            if (firstChildByLocalName(propEl, "collection") != null) {
                                isCollection = true
                            }
                        }
                        "getcontentlength" -> {
                            propEl.textContent?.trim()?.toLongOrNull()?.let { len ->
                                contentLength = len.coerceAtLeast(0L)
                            }
                        }
                        "getlastmodified" -> {
                            val parsed = parseWebDavDateMs(propEl.textContent)
                            if (parsed > 0L) modifiedTimeMs = parsed
                        }
                        "getetag" -> {
                            parseEtagMd5(propEl.textContent)?.let { etagMd5 = it }
                        }
                        "getcontenttype" -> {
                            propEl.textContent?.trim()?.takeIf { it.isNotEmpty() }?.let { contentType = it }
                        }
                    }
                }
            }

            val childId = if (cleanFolder.isEmpty()) childName else "$cleanFolder/$childName"
            results.add(
                DriveFile(
                    id = childId,
                    name = childName,
                    mimeType = if (isCollection) DRIVE_FOLDER_MIME else (contentType ?: "application/octet-stream"),
                    md5Checksum = if (isCollection) null else etagMd5,
                    modifiedTimeMs = modifiedTimeMs,
                    size = if (isCollection) 0L else contentLength,
                    parents = if (cleanFolder.isEmpty()) emptyList() else listOf(cleanFolder),
                ),
            )
        }
        return results
    }

    private data class RawResponse(
        val status: Int,
        val body: ByteArray,
        val headers: Map<String, String>,
    ) {
        fun header(name: String): String? =
            headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }?.value
    }

    private suspend fun executeRequest(
        method: String,
        url: String,
        body: RequestBody?,
        extraHeaders: List<Pair<String, String>> = emptyList(),
    ): RawResponse = withContext(Dispatchers.IO) {
        var attempt = 0
        while (true) {
            val reqBuilder = Request.Builder()
                .url(url)
                .header("User-Agent", USER_AGENT)
                .header("Authorization", authHeader)
                .method(method, body)
            for ((k, v) in extraHeaders) {
                reqBuilder.header(k, v)
            }
            val request = reqBuilder.build()

            val outcome = try {
                client.newCall(request).execute().use { resp ->
                    val bytes = resp.body?.bytes() ?: ByteArray(0)
                    val headerMap = LinkedHashMap<String, String>()
                    for (i in 0 until resp.headers.size) {
                        headerMap[resp.headers.name(i)] = resp.headers.value(i)
                    }
                    RawResponse(resp.code, bytes, headerMap)
                }
            } catch (timeout: SocketTimeoutException) {
                if (attempt + 1 >= maxAttempts) {
                    throw IOException(redact(timeout.message ?: "WebDAV request timed out"), timeout)
                }
                delay(backoffMs(attempt))
                attempt++
                continue
            } catch (io: IOException) {
                throw IOException(redact(io.message ?: io.javaClass.simpleName), io)
            }

            if (outcome.status in RETRYABLE_STATUSES && attempt + 1 < maxAttempts) {
                delay(backoffMs(attempt))
                attempt++
                continue
            }
            return@withContext outcome
        }
        @Suppress("UNREACHABLE_CODE")
        error("Unreachable")
    }

    private fun backoffMs(attempt: Int): Long = baseBackoffMs * (1L shl attempt.coerceIn(0, 5))

    private fun authException(status: Int): DriveApiException = DriveApiException(
        status = status,
        reason = "auth",
        message = DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_AUTH),
    )

    private fun httpException(status: Int, body: ByteArray): DriveApiException {
        val snippet = body.toString(Charsets.UTF_8)
            .replace(Regex("\\s+"), " ")
            .trim()
            .take(200)
        val detail = if (snippet.isNotEmpty()) "WebDAV HTTP $status: ${redact(snippet)}" else "WebDAV HTTP $status"
        return DriveApiException(status = status, reason = null, message = detail)
    }

    private fun redact(raw: String): String = redactSecrets(raw, secretsToRedact)

    companion object {
        const val USER_AGENT = "Delta-WebDAV/1.0"
        const val DEFAULT_CONNECT_TIMEOUT_SEC = 15L
        const val DEFAULT_READ_TIMEOUT_SEC = 60L
        const val DEFAULT_WRITE_TIMEOUT_SEC = 60L
        const val DEFAULT_MAX_ATTEMPTS = 3
        const val DEFAULT_BACKOFF_MS = 300L

        private val XML_MEDIA_TYPE = "application/xml; charset=utf-8".toMediaType()
        private val OCTET_STREAM_MEDIA_TYPE = "application/octet-stream".toMediaType()
        private val RETRYABLE_STATUSES = setOf(429, 500, 502, 503, 504)
        private val MD5_HEX_REGEX = Regex("^[0-9a-fA-F]{32}$")
        private val HTTP_2XX_STATUS_REGEX = Regex("""\b2\d\d\b""")
        private val FORBIDDEN_XML_DECLARATION = Regex("""<!\s*(DOCTYPE|ENTITY)\b""", RegexOption.IGNORE_CASE)
        private val RFC1123_FALLBACK_FORMATTER: DateTimeFormatter =
            DateTimeFormatter.ofPattern("EEE, d MMM yyyy HH:mm:ss zzz", Locale.US)

        private const val PROPFIND_TEST_BODY =
            """<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"""

        private const val PROPFIND_LIST_BODY =
            """<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/><d:getcontenttype/></d:prop></d:propfind>"""

        fun normalizeBaseUrl(raw: String): String = raw.trim().trimEnd('/')

        fun isValidBaseUrl(raw: String): Boolean {
            val normalized = normalizeBaseUrl(raw)
            if (normalized.isEmpty()) return false
            val parsed = normalized.toHttpUrlOrNull() ?: return false
            return parsed.scheme == "http" || parsed.scheme == "https"
        }

        fun hostDisplayLabel(rawUrl: String): String {
            val parsed = normalizeBaseUrl(rawUrl).toHttpUrlOrNull()
            return parsed?.host?.takeIf { it.isNotBlank() } ?: "WebDAV"
        }

        internal fun encodePathSegments(relPath: String): String =
            relPath.split('/')
                .filter { it.isNotEmpty() }
                .joinToString("/") { percentEncodeSegment(it) }

        internal fun percentEncodeSegment(segment: String): String {
            val bytes = segment.toByteArray(Charsets.UTF_8)
            val sb = StringBuilder(bytes.size + 8)
            for (b in bytes) {
                val c = b.toInt() and 0xFF
                val unreserved = (c in 'A'.code..'Z'.code) ||
                    (c in 'a'.code..'z'.code) ||
                    (c in '0'.code..'9'.code) ||
                    c == '-'.code || c == '.'.code || c == '_'.code || c == '~'.code
                if (unreserved) {
                    sb.append(c.toChar())
                } else {
                    sb.append('%')
                    sb.append(HEX_CHARS[c ushr 4])
                    sb.append(HEX_CHARS[c and 0x0F])
                }
            }
            return sb.toString()
        }

        internal fun percentDecode(raw: String): String {
            if ('%' !in raw) return raw
            val out = ByteArrayOutputStream(raw.length)
            var i = 0
            var literalStart = 0
            while (i < raw.length) {
                if (raw[i] == '%' && i + 2 < raw.length) {
                    val hi = hexDigit(raw[i + 1])
                    val lo = hexDigit(raw[i + 2])
                    if (hi >= 0 && lo >= 0) {
                        if (i > literalStart) {
                            out.write(raw.substring(literalStart, i).toByteArray(Charsets.UTF_8))
                        }
                        out.write((hi shl 4) or lo)
                        i += 3
                        literalStart = i
                        continue
                    }
                }
                i++
            }
            if (literalStart < raw.length) {
                out.write(raw.substring(literalStart).toByteArray(Charsets.UTF_8))
            }
            return out.toString(Charsets.UTF_8.name())
        }

        private fun newHardenedDocumentBuilder() = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
            runCatching { setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false) }
            runCatching { isXIncludeAware = false }
            runCatching { isExpandEntityReferences = false }
        }.newDocumentBuilder()

        internal fun parseEtagMd5(rawEtag: String?): String? {
            if (rawEtag.isNullOrBlank()) return null
            var value = rawEtag.trim()
            if (value.startsWith("W/", ignoreCase = true)) {
                value = value.substring(2).trim()
            }
            if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
                value = value.substring(1, value.length - 1).trim()
            }
            return if (MD5_HEX_REGEX.matches(value)) value.lowercase(Locale.US) else null
        }

        internal fun parseWebDavDateMs(raw: String?): Long {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty()) return 0L
            runCatching {
                return ZonedDateTime.parse(trimmed, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli()
            }
            runCatching {
                return Instant.parse(trimmed).toEpochMilli()
            }
            runCatching {
                return OffsetDateTime.parse(trimmed).toInstant().toEpochMilli()
            }
            runCatching {
                return ZonedDateTime.parse(trimmed, RFC1123_FALLBACK_FORMATTER).toInstant().toEpochMilli()
            }
            return 0L
        }

        internal fun extractRawPath(href: String): String {
            val withoutQuery = href.substringBefore('?').substringBefore('#')
            val schemeIdx = withoutQuery.indexOf("://")
            return if (schemeIdx >= 0) {
                val pathStart = withoutQuery.indexOf('/', schemeIdx + 3)
                if (pathStart >= 0) withoutQuery.substring(pathStart) else "/"
            } else {
                withoutQuery
            }
        }

        internal fun normalizeDecodedPath(path: String): String {
            val collapsed = path.replace(Regex("/+"), "/").trimEnd('/')
            if (collapsed.isEmpty()) return ""
            return if (collapsed.startsWith('/')) collapsed else "/$collapsed"
        }

        private fun localNameOf(node: Node): String =
            node.localName ?: node.nodeName.substringAfter(':')

        private fun firstChildByLocalName(parent: Element, name: String): Element? {
            val children = parent.childNodes
            for (i in 0 until children.length) {
                val child = children.item(i) as? Element ?: continue
                if (localNameOf(child).equals(name, ignoreCase = true)) {
                    return child
                }
            }
            return null
        }

        private fun directChildrenByLocalName(parent: Element, name: String): List<Element> {
            val list = ArrayList<Element>()
            val children = parent.childNodes
            for (i in 0 until children.length) {
                val child = children.item(i) as? Element ?: continue
                if (localNameOf(child).equals(name, ignoreCase = true)) {
                    list.add(child)
                }
            }
            return list
        }

        private fun hexDigit(c: Char): Int = when (c) {
            in '0'..'9' -> c - '0'
            in 'a'..'f' -> c - 'a' + 10
            in 'A'..'F' -> c - 'A' + 10
            else -> -1
        }

        private val HEX_CHARS = charArrayOf(
            '0', '1', '2', '3', '4', '5', '6', '7',
            '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
        )
    }
}
