// Copyright 2026 Google LLC

import Foundation

/// RFC 4918 WebDAV client implementing `CloudDriveClient` using relative paths as
/// `DriveRemoteFile.id` (`Delta Sync`, `Delta Sync/games`, `Delta Sync/games/<gameKey>/save.srm`,
/// etc.) for 100% interoperability with Delta Android and Cloudflare R2 / standard WebDAV servers.
public final class WebDavClient: CloudDriveClient, Sendable {
  public static let userAgent = "Delta-WebDAV/1.0"
  public static let defaultUploadTimeoutSeconds: TimeInterval = 60
  public static let defaultRequestTimeoutSeconds: TimeInterval = 30

  private static let propfindDepth0Body = Data(
    """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:">
      <d:prop>
        <d:resourcetype/>
      </d:prop>
    </d:propfind>
    """.utf8)

  private static let propfindDepth1Body = Data(
    """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:">
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength/>
        <d:getetag/>
        <d:getlastmodified/>
        <d:getcontenttype/>
      </d:prop>
    </d:propfind>
    """.utf8)

  public let baseURL: String
  public let username: String
  private let password: String
  private let authHeaderValue: String
  public let transport: DriveHTTPTransport
  private let now: @Sendable () -> Date

  public init(
    baseURL: String,
    username: String,
    password: String,
    transport: DriveHTTPTransport? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.baseURL = Self.normalizeBaseURL(baseURL)
    self.username = username
    self.password = password
    self.authHeaderValue = Self.basicAuthHeader(username: username, password: password)
    self.transport = transport ?? URLSessionDriveTransport(session: Self.makeEphemeralURLSession())
    self.now = now
  }

  private static let rfc3986UnreservedASCII: CharacterSet = {
    var cs = CharacterSet()
    cs.insert(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return cs
  }()

  private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }

  /// Creates an ephemeral `URLSession` with caching, cookies, and automatic HTTP redirects disabled
  /// so WebDAV credentials and sync payloads never persist to disk and PUT/MKCOL never silently
  /// downgrade to GET on 3xx redirects.
  public static func makeEphemeralURLSession(
    timeoutIntervalForRequest: TimeInterval = defaultUploadTimeoutSeconds,
    timeoutIntervalForResource: TimeInterval = 180
  ) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.timeoutIntervalForRequest = timeoutIntervalForRequest
    config.timeoutIntervalForResource = timeoutIntervalForResource
    return URLSession(
      configuration: config, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
  }

  /// Canonical baseline identity key combining normalized server URL and username so switching
  /// accounts on a shared-URL host (e.g. Nutstore `https://dav.jianguoyun.com/dav`) always resets
  /// the WebDAV baseline.
  public static func baselineScope(serverURL: String, username: String) -> String {
    let normalized = normalizeBaseURL(serverURL)
    let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
    return "\(normalized)|\(trimmedUser)"
  }

  // MARK: - URL, Auth & Parsing Helpers (Public for Unit Tests)

  /// Trims whitespace and strips all trailing slashes from a user-entered WebDAV server URL.
  public static func normalizeBaseURL(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    return trimmed
  }

  /// Validates that `raw` is a syntactically valid `http://` or `https://` URL with a host.
  public static func validatedBaseURL(_ raw: String) throws -> (normalized: String, url: URL) {
    let normalized = normalizeBaseURL(raw)
    guard !normalized.isEmpty,
      let url = URL(string: normalized),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host,
      !host.isEmpty
    else {
      throw GoogleDriveSyncError.webdavInvalidURL
    }
    return (normalized, url)
  }

  /// Safe display label for a WebDAV URL with any embedded userinfo stripped.
  public static func displayLabel(for rawURL: String) -> String {
    let normalized = normalizeBaseURL(rawURL)
    guard var components = URLComponents(string: normalized) else { return normalized }
    components.user = nil
    components.password = nil
    return components.string ?? normalized
  }

  /// Percent-encodes each path segment of `relativePath` individually using ASCII-only RFC 3986
  /// unreserved characters (`A-Z a-z 0-9 - . _ ~`), so spaces become `%20` and non-ASCII UTF-8
  /// characters are percent-encoded consistently across iOS and Android.
  public static func encodeRelativePath(_ relativePath: String) -> String {
    let segments =
      relativePath
      .split(separator: "/", omittingEmptySubsequences: true)
      .map(String.init)
    return
      segments
      .map { $0.addingPercentEncoding(withAllowedCharacters: rfc3986UnreservedASCII) ?? $0 }
      .joined(separator: "/")
  }

  /// Builds `Basic <base64(utf8(username:password))>`.
  public static func basicAuthHeader(username: String, password: String) -> String {
    let raw = "\(username):\(password)"
    return "Basic \(Data(raw.utf8).base64EncodedString())"
  }

  /// Redacts password, base64 Basic credentials, and URL userinfo from error text.
  public static func redactSecrets(
    in message: String,
    password: String,
    authHeader: String? = nil
  ) -> String {
    var result = message
    if let authHeader, !authHeader.isEmpty {
      result = result.replacingOccurrences(of: authHeader, with: "[REDACTED]")
      if authHeader.hasPrefix("Basic ") {
        let token = String(authHeader.dropFirst("Basic ".count))
        if !token.isEmpty {
          result = result.replacingOccurrences(of: token, with: "[REDACTED]")
        }
      }
    }
    if !password.isEmpty {
      result = result.replacingOccurrences(of: password, with: "[REDACTED]")
    }
    if let regex = try? NSRegularExpression(pattern: #"(https?://)([^/\s@]+)@"#, options: []) {
      let range = NSRange(result.startIndex..<result.endIndex, in: result)
      result = regex.stringByReplacingMatches(
        in: result, options: [], range: range, withTemplate: "$1[REDACTED]@")
    }
    return result
  }

  /// Extracts a lowercase 32-char hex MD5 from a WebDAV/R2 `ETag` header or `<getetag>` element.
  /// Strips optional `W/` weak prefix and surrounding quotes; returns `nil` for multipart or
  /// non-MD5 ETags (e.g. `"d41d8cd98f00b204e9800998ecf8427e-2"`).
  public static func parseMD5FromETag(_ raw: String?) -> String? {
    guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
      return nil
    }
    if value.hasPrefix("W/") || value.hasPrefix("w/") {
      value = String(value.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
      value = String(value.dropFirst().dropLast())
    } else {
      value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.count == 32 else { return nil }
    for scalar in value.unicodeScalars {
      let isHex =
        (scalar.value >= 0x30 && scalar.value <= 0x39)  // 0-9
        || (scalar.value >= 0x41 && scalar.value <= 0x46)  // A-F
        || (scalar.value >= 0x61 && scalar.value <= 0x66)  // a-f
      if !isHex { return nil }
    }
    return value.lowercased()
  }

  /// Parses an HTTP/WebDAV date (`getlastmodified` or `Last-Modified`) in RFC 1123, RFC 850, ANSI C
  /// `asctime`, or ISO-8601/RFC 3339 format into Unix epoch milliseconds.
  public static func parseHTTPDateMs(_ raw: String?) -> Int64 {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return 0
    }
    if let iso = GoogleDriveAPI.parseRFC3339(raw) {
      return Int64((iso.timeIntervalSince1970 * 1000.0).rounded())
    }
    let formats = [
      "EEE, dd MMM yyyy HH:mm:ss zzz",
      "EEE, dd MMM yyyy HH:mm:ss Z",
      "EEEE, dd-MMM-yy HH:mm:ss zzz",
      "EEE MMM d HH:mm:ss yyyy",
    ]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    for format in formats {
      formatter.dateFormat = format
      if let date = formatter.date(from: raw) {
        return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
      }
    }
    return 0
  }

  /// Parses a WebDAV `207 Multi-Status` XML body into direct children of `folderId`, matching local
  /// element names namespace-agnostically (`D:`, `d:`, default `DAV:`, etc.), with external entity
  /// resolution disabled (`shouldResolveExternalEntities = false`).
  public static func parseMultiStatusXML(
    _ data: Data,
    baseURL: String,
    folderId: String
  ) throws -> [DriveRemoteFile] {
    let normalizedBase = normalizeBaseURL(baseURL)
    let basePath = URL(string: normalizedBase)?.path ?? ""
    let baseSegments = decodedPathSegments(fromDecodedPath: basePath)
    let normalizedFolder = normalizeRelativeFolderId(folderId)
    let folderSegments = decodedPathSegments(fromDecodedPath: normalizedFolder)
    let targetSegments = baseSegments + folderSegments

    guard !Self.containsDisallowedXMLDeclarations(data) else {
      throw GoogleDriveSyncError.badResponse(L10n.tr(.syncDetailInvalidWebDavXml))
    }

    let delegate = MultiStatusXMLDelegate()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.shouldProcessNamespaces = true
    parser.shouldReportNamespacePrefixes = false
    parser.delegate = delegate

    guard parser.parse() else {
      let detail = parser.parserError?.localizedDescription ?? L10n.tr(.syncDetailInvalidWebDavXml)
      throw GoogleDriveSyncError.badResponse(detail)
    }

    var results: [DriveRemoteFile] = []
    var seenIds = Set<String>()
    for entry in delegate.entries {
      guard
        let childName = extractChildName(
          href: entry.href,
          baseSegments: baseSegments,
          folderSegments: folderSegments,
          targetSegments: targetSegments),
        !childName.isEmpty
      else {
        continue
      }

      let id = normalizedFolder.isEmpty ? childName : "\(normalizedFolder)/\(childName)"
      guard seenIds.insert(id).inserted else { continue }

      let mimeType: String
      if entry.isCollection {
        mimeType = GoogleDriveAPI.folderMimeType
      } else if let ct = entry.contentType?.trimmingCharacters(in: .whitespacesAndNewlines),
        !ct.isEmpty
      {
        mimeType = ct
      } else {
        mimeType = "application/octet-stream"
      }

      let size = entry.isCollection ? 0 : (entry.contentLength ?? 0)
      let modifiedMs = parseHTTPDateMs(entry.lastModified)
      let md5 = entry.isCollection ? nil : parseMD5FromETag(entry.etag)
      let parents = normalizedFolder.isEmpty ? [] : [normalizedFolder]

      results.append(
        DriveRemoteFile(
          id: id,
          name: childName,
          mimeType: mimeType,
          size: size,
          md5Checksum: md5,
          modifiedTimeMs: modifiedMs,
          parents: parents,
          trashed: false))
    }
    return results
  }

  // MARK: - WebDAV Operations

  /// Verifies server reachability and credentials with `PROPFIND Depth: 0` against `baseUrl/`. When
  /// `baseUrl` includes a subpath (e.g. `https://host/delta`) that does not exist yet on Cloudflare
  /// R2 / WebDAV (`404`), creates the subpath collections via `MKCOL` and re-verifies with
  /// `PROPFIND Depth: 0`.
  public func testConnection() async throws {
    let url = try buildURL(relativePath: "", isDirectory: true)
    let (data, response) = try await sendPropfind(
      url: url, depth: "0", body: Self.propfindDepth0Body)
    switch response.statusCode {
    case 200, 204, 207:
      return
    case 404:
      guard try await ensureBasePathExists() else {
        throw makeHTTPError(status: 404, body: data)
      }
      let (retryData, retryResponse) = try await sendPropfind(
        url: url, depth: "0", body: Self.propfindDepth0Body)
      switch retryResponse.statusCode {
      case 200, 204, 207:
        return
      case 401, 403:
        throw GoogleDriveSyncError.webdavAuthFailed(status: retryResponse.statusCode)
      default:
        throw makeHTTPError(status: retryResponse.statusCode, body: retryData)
      }
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    default:
      throw makeHTTPError(status: response.statusCode, body: data)
    }
  }

  /// Ensures folder `(name, parentId)` exists via `MKCOL` (treating 200/201/204/405 as success, and
  /// recursively creating missing parent folders on 409 before retrying).
  public func findOrCreateFolder(name: String, parentId: String) async throws -> DriveRemoteFile {
    let normalizedParent = Self.normalizeRelativeFolderId(parentId)
    let relPath = normalizedParent.isEmpty ? name : "\(normalizedParent)/\(name)"
    try await ensureFolderPath(relPath, retryOnConflict: true)
    return DriveRemoteFile(
      id: relPath,
      name: name,
      mimeType: GoogleDriveAPI.folderMimeType,
      size: 0,
      md5Checksum: nil,
      modifiedTimeMs: 0,
      parents: normalizedParent.isEmpty ? [] : [normalizedParent],
      trashed: false)
  }

  /// Convenience overload accepting optional `parentId`.
  public func findOrCreateFolder(name: String, parentId: String?) async throws -> DriveRemoteFile {
    try await findOrCreateFolder(name: name, parentId: parentId ?? "")
  }

  /// Lists direct children of `parentId` via `PROPFIND Depth: 1` (`404` -> `[]`).
  public func listChildren(parentId: String) async throws -> [DriveRemoteFile] {
    let normalizedFolder = Self.normalizeRelativeFolderId(parentId)
    let url = try buildURL(relativePath: normalizedFolder, isDirectory: true)
    var request = makeRequest(url: url, method: "PROPFIND")
    request.setValue("1", forHTTPHeaderField: "Depth")
    request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.httpBody = Self.propfindDepth1Body

    let (data, response) = try await send(request)
    switch response.statusCode {
    case 404:
      return []
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    case 200, 207:
      return try Self.parseMultiStatusXML(
        data, baseURL: baseURL, folderId: normalizedFolder)
    default:
      throw makeHTTPError(status: response.statusCode, body: data)
    }
  }

  /// Downloads raw binary file bytes via `GET`.
  public func downloadFile(fileId: String) async throws -> Data {
    let relPath = Self.normalizeRelativeFilePath(fileId)
    let url = try buildURL(relativePath: relPath, isDirectory: false)
    let request = makeRequest(
      url: url, method: "GET", timeoutInterval: Self.defaultUploadTimeoutSeconds)

    let (data, response) = try await send(request)
    switch response.statusCode {
    case 200..<300:
      return data
    case 404:
      throw GoogleDriveSyncError.fileNotFound(relPath)
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    default:
      throw makeHTTPError(status: response.statusCode, body: data)
    }
  }

  /// Uploads raw binary bytes via `PUT` with a generous 60s timeout for MB-scale save states.
  public func uploadFile(
    name: String,
    parentId: String,
    existingFileId: String?,
    mimeType: String,
    data: Data,
    modifiedTimeMs: Int64? = nil
  ) async throws -> DriveRemoteFile {
    let normalizedParent = Self.normalizeRelativeFolderId(parentId)
    let relPath: String
    if let existing = existingFileId.map(Self.normalizeRelativeFilePath), !existing.isEmpty {
      relPath = existing
    } else {
      relPath = normalizedParent.isEmpty ? name : "\(normalizedParent)/\(name)"
    }

    let url = try buildURL(relativePath: relPath, isDirectory: false)
    var request = makeRequest(
      url: url, method: "PUT", timeoutInterval: Self.defaultUploadTimeoutSeconds)
    request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
    request.setValue(String(data.count), forHTTPHeaderField: "Content-Length")
    request.httpBody = data

    let (responseData, response) = try await send(request)
    switch response.statusCode {
    case 200..<300:
      var etagMd5 = Self.parseMD5FromETag(response.value(forHTTPHeaderField: "ETag"))
      var headerModMs = Self.parseHTTPDateMs(response.value(forHTTPHeaderField: "Last-Modified"))

      // When a WebDAV server omits a 32-hex MD5 ETag or Last-Modified on PUT (e.g. Apache
      // mod_dav, Synology, nginx-dav-ext), fetch the server's canonical getlastmodified / getetag
      // via PROPFIND Depth: 0 so the saved baseline matches the next PROPFIND Depth: 1 listing.
      if etagMd5 == nil || headerModMs == 0 {
        if let probed = try? await probeFileProperties(url: url) {
          if etagMd5 == nil, let probedMd5 = probed.md5Checksum {
            etagMd5 = probedMd5
          }
          if headerModMs == 0, probed.modifiedTimeMs > 0 {
            headerModMs = probed.modifiedTimeMs
          }
        }
      }

      let resolvedMd5 = etagMd5 ?? SyncHashing.md5Hex(data)
      let resolvedModMs: Int64
      if headerModMs > 0 {
        resolvedModMs = headerModMs
      } else if let modifiedTimeMs, modifiedTimeMs > 0 {
        resolvedModMs = modifiedTimeMs
      } else {
        resolvedModMs = Int64((now().timeIntervalSince1970 * 1000.0).rounded())
      }
      return DriveRemoteFile(
        id: relPath,
        name: name,
        mimeType: mimeType,
        size: Int64(data.count),
        md5Checksum: resolvedMd5,
        modifiedTimeMs: resolvedModMs,
        parents: normalizedParent.isEmpty ? [] : [normalizedParent],
        trashed: false)
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    default:
      throw makeHTTPError(status: response.statusCode, body: responseData)
    }
  }

  /// Deletes a file or folder via `DELETE` (`200`, `204`, `404` -> success).
  public func deleteFile(fileId: String) async throws {
    let relPath = Self.normalizeRelativeFilePath(fileId)
    let url = try buildURL(relativePath: relPath, isDirectory: false)
    let request = makeRequest(url: url, method: "DELETE")

    let (data, response) = try await send(request)
    switch response.statusCode {
    case 200, 204, 404:
      return
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    default:
      throw makeHTTPError(status: response.statusCode, body: data)
    }
  }

  public func trashFile(fileId: String) async throws {
    try await deleteFile(fileId: fileId)
  }

  // MARK: - Internal Helpers

  private func ensureFolderPath(_ relPath: String, retryOnConflict: Bool) async throws {
    let cleaned = Self.normalizeRelativeFolderId(relPath)
    guard !cleaned.isEmpty else { return }

    let url = try buildURL(relativePath: cleaned, isDirectory: true)
    let request = makeRequest(url: url, method: "MKCOL")
    let (data, response) = try await send(request)

    switch response.statusCode {
    case 200, 201, 204, 405:
      return
    case 409 where retryOnConflict:
      let segments = cleaned.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
      if segments.count > 1 {
        let parentPath = segments.dropLast().joined(separator: "/")
        try await ensureFolderPath(parentPath, retryOnConflict: true)
        try await ensureFolderPath(cleaned, retryOnConflict: false)
      } else if try await ensureBasePathExists() {
        try await ensureFolderPath(cleaned, retryOnConflict: false)
      } else {
        throw makeHTTPError(status: 409, body: data)
      }
    case 401, 403:
      throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
    default:
      throw makeHTTPError(status: response.statusCode, body: data)
    }
  }

  private func sendPropfind(url: URL, depth: String, body: Data) async throws -> (
    Data, HTTPURLResponse
  ) {
    var request = makeRequest(url: url, method: "PROPFIND")
    request.setValue(depth, forHTTPHeaderField: "Depth")
    request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    return try await send(request)
  }

  /// Creates any missing subpath collections in `baseURL` (e.g. `https://host/a/b` creates `/a/`
  /// then `/a/b/`). Returns `false` if `baseURL` has no subpath segments.
  private func ensureBasePathExists() async throws -> Bool {
    let (_, url) = try Self.validatedBaseURL(baseURL)
    let segments = Self.decodedPathSegments(fromDecodedPath: url.path)
    guard !segments.isEmpty else { return false }

    guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      throw GoogleDriveSyncError.webdavInvalidURL
    }
    comps.path = ""
    comps.query = nil
    comps.fragment = nil
    guard let origin = comps.string, !origin.isEmpty else {
      throw GoogleDriveSyncError.webdavInvalidURL
    }

    var builtSegments: [String] = []
    for segment in segments {
      builtSegments.append(segment)
      let encodedPrefix = Self.encodeRelativePath(builtSegments.joined(separator: "/"))
      guard let dirURL = URL(string: "\(origin)/\(encodedPrefix)/") else {
        throw GoogleDriveSyncError.webdavInvalidURL
      }
      let request = makeRequest(url: dirURL, method: "MKCOL")
      let (data, response) = try await send(request)
      switch response.statusCode {
      case 200, 201, 204, 405:
        continue
      case 401, 403:
        throw GoogleDriveSyncError.webdavAuthFailed(status: response.statusCode)
      default:
        throw makeHTTPError(status: response.statusCode, body: data)
      }
    }
    return true
  }

  private func probeFileProperties(url: URL) async throws -> (
    md5Checksum: String?, modifiedTimeMs: Int64
  )? {
    let (data, response) = try await sendPropfind(
      url: url, depth: "0", body: Self.propfindDepth1Body)
    guard response.statusCode == 200 || response.statusCode == 207 else { return nil }
    guard !Self.containsDisallowedXMLDeclarations(data) else { return nil }
    let delegate = MultiStatusXMLDelegate()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.shouldProcessNamespaces = true
    parser.shouldReportNamespacePrefixes = false
    parser.delegate = delegate
    guard parser.parse(), let first = delegate.entries.first else { return nil }
    return (
      md5Checksum: Self.parseMD5FromETag(first.etag),
      modifiedTimeMs: Self.parseHTTPDateMs(first.lastModified)
    )
  }

  private static func containsDisallowedXMLDeclarations(_ data: Data) -> Bool {
    guard let text = String(data: data, encoding: .utf8)?.lowercased() else { return false }
    return text.contains("<!doctype") || text.contains("<!entity")
  }

  private func buildURL(relativePath: String, isDirectory: Bool) throws -> URL {
    let (normalized, _) = try Self.validatedBaseURL(baseURL)
    let encoded = Self.encodeRelativePath(relativePath)
    let raw: String
    if encoded.isEmpty {
      raw = isDirectory ? "\(normalized)/" : normalized
    } else {
      raw = "\(normalized)/\(encoded)" + (isDirectory ? "/" : "")
    }
    guard let url = URL(string: raw) else {
      throw GoogleDriveSyncError.webdavInvalidURL
    }
    return url
  }

  private func makeRequest(
    url: URL,
    method: String,
    timeoutInterval: TimeInterval = defaultRequestTimeoutSeconds
  ) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.httpShouldHandleCookies = false
    request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
    request.setValue(authHeaderValue, forHTTPHeaderField: "Authorization")
    return request
  }

  private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    do {
      return try await transport.send(request)
    } catch let err as GoogleDriveSyncError {
      throw err
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let safeMessage = Self.redactSecrets(
        in: error.localizedDescription, password: password, authHeader: authHeaderValue)
      throw GoogleDriveSyncError.badResponse(safeMessage)
    }
  }

  private func makeHTTPError(status: Int, body: Data) -> GoogleDriveSyncError {
    var message = HTTPURLResponse.localizedString(forStatusCode: status)
    if let text = String(data: body, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty,
      !text.hasPrefix("<")
    {
      message = String(text.prefix(200))
    }
    let redacted = Self.redactSecrets(
      in: message, password: password, authHeader: authHeaderValue)
    return .webdavHttp(status: status, message: redacted)
  }

  private static func normalizeRelativeFolderId(_ folderId: String) -> String {
    let trimmed = folderId.trimmingCharacters(in: CharacterSet(charactersIn: "/ \t\r\n"))
    if trimmed.isEmpty || trimmed == "root" {
      return ""
    }
    return trimmed
  }

  private static func normalizeRelativeFilePath(_ path: String) -> String {
    path.trimmingCharacters(in: CharacterSet(charactersIn: "/ \t\r\n"))
  }

  private static func decodedPathSegments(fromDecodedPath path: String) -> [String] {
    path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
  }

  private static func rawHrefPathSegments(_ href: String) -> (
    segments: [String], isAbsoluteOrRooted: Bool
  ) {
    let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return ([], false) }

    var pathPart = trimmed
    var isAbsoluteOrRooted = trimmed.hasPrefix("/")

    if let schemeRange = trimmed.range(of: "://") {
      isAbsoluteOrRooted = true
      let afterScheme = trimmed[schemeRange.upperBound...]
      if let slashIndex = afterScheme.firstIndex(of: "/") {
        pathPart = String(afterScheme[slashIndex...])
      } else {
        pathPart = ""
      }
    }

    if let qIndex = pathPart.firstIndex(where: { $0 == "?" || $0 == "#" }) {
      pathPart = String(pathPart[..<qIndex])
    }

    let segments =
      pathPart
      .split(separator: "/", omittingEmptySubsequences: true)
      .map { seg -> String in
        let s = String(seg)
        return s.removingPercentEncoding ?? s
      }
    return (segments, isAbsoluteOrRooted)
  }

  private static func extractChildName(
    href: String,
    baseSegments: [String],
    folderSegments: [String],
    targetSegments: [String]
  ) -> String? {
    let (entrySegments, isAbsoluteOrRooted) = rawHrefPathSegments(href)
    if entrySegments.isEmpty {
      return nil
    }

    if !isAbsoluteOrRooted {
      if entrySegments == ["."] || entrySegments == targetSegments
        || entrySegments == folderSegments
      {
        return nil
      }
      if entrySegments.count == 1 {
        let name = entrySegments[0]
        return (name == "." || name == "..") ? nil : name
      }
      // Relative path matching targetSegments + 1 or folderSegments + 1.
      if entrySegments.count == targetSegments.count + 1
        && Array(entrySegments.prefix(targetSegments.count)) == targetSegments
      {
        return entrySegments.last
      }
      if entrySegments.count == folderSegments.count + 1
        && Array(entrySegments.prefix(folderSegments.count)) == folderSegments
      {
        return entrySegments.last
      }
      return nil
    }

    // Exact self-folder match (with or without baseSegments prefix).
    if entrySegments == targetSegments || entrySegments == folderSegments {
      return nil
    }

    // Direct child under basePath + folderId.
    if entrySegments.count == targetSegments.count + 1
      && Array(entrySegments.prefix(targetSegments.count)) == targetSegments
    {
      let name = entrySegments.last!
      return (name == "." || name == "..") ? nil : name
    }

    // Direct child when a reverse proxy omits basePath in <href>.
    if !baseSegments.isEmpty
      && entrySegments.count == folderSegments.count + 1
      && Array(entrySegments.prefix(folderSegments.count)) == folderSegments
    {
      let name = entrySegments.last!
      return (name == "." || name == "..") ? nil : name
    }

    return nil
  }
}

// MARK: - Namespace-Agnostic WebDAV 207 Multi-Status XML Parser

private final class MultiStatusXMLDelegate: NSObject, XMLParserDelegate {
  struct RawEntry {
    var href: String = ""
    var isCollection: Bool = false
    var contentLength: Int64?
    var etag: String?
    var lastModified: String?
    var contentType: String?
  }

  private struct PropstatBuffer {
    var statusText: String = ""
    var isCollection: Bool = false
    var contentLength: Int64?
    var etag: String?
    var lastModified: String?
    var contentType: String?

    var isOK: Bool {
      let trimmed = statusText.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { return true }
      // Matches "HTTP/1.1 200 OK", "HTTP/2 200", "200 OK", etc.
      let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
      for token in tokens {
        if let code = Int(token), (200..<300).contains(code) {
          return true
        }
      }
      return false
    }
  }

  private(set) var entries: [RawEntry] = []

  private var inResponse = false
  private var inPropstat = false
  private var inProp = false
  private var inResourceType = false
  private var currentEntry = RawEntry()
  private var currentPropstat = PropstatBuffer()
  private var currentText = ""
  private var currentElement = ""

  private static func localName(_ elementName: String) -> String {
    if let colon = elementName.lastIndex(of: ":") {
      return String(elementName[elementName.index(after: colon)...]).lowercased()
    }
    return elementName.lowercased()
  }

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = Self.localName(elementName)
    currentElement = local
    currentText = ""

    switch local {
    case "response":
      inResponse = true
      currentEntry = RawEntry()
    case "propstat" where inResponse:
      inPropstat = true
      currentPropstat = PropstatBuffer()
    case "prop" where inPropstat:
      inProp = true
    case "resourcetype" where inProp:
      inResourceType = true
    case "collection" where inResourceType:
      currentPropstat.isCollection = true
    default:
      break
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    currentText.append(string)
  }

  func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
    if let text = String(data: CDATABlock, encoding: .utf8) {
      currentText.append(text)
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = Self.localName(elementName)
    let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

    switch local {
    case "href" where inResponse && !inPropstat:
      if !text.isEmpty {
        currentEntry.href = text
      }
    case "status" where inPropstat && !inProp:
      currentPropstat.statusText = text
    case "getcontentlength" where inProp:
      if let length = Int64(text), length >= 0 {
        currentPropstat.contentLength = length
      }
    case "getetag" where inProp:
      if !text.isEmpty {
        currentPropstat.etag = text
      }
    case "getlastmodified" where inProp:
      if !text.isEmpty {
        currentPropstat.lastModified = text
      }
    case "getcontenttype" where inProp:
      if !text.isEmpty {
        currentPropstat.contentType = text
      }
    case "resourcetype" where inProp:
      inResourceType = false
    case "prop" where inPropstat:
      inProp = false
    case "propstat" where inResponse:
      if currentPropstat.isOK {
        if currentPropstat.isCollection {
          currentEntry.isCollection = true
        }
        if let length = currentPropstat.contentLength {
          currentEntry.contentLength = length
        }
        if let etag = currentPropstat.etag {
          currentEntry.etag = etag
        }
        if let lastModified = currentPropstat.lastModified {
          currentEntry.lastModified = lastModified
        }
        if let contentType = currentPropstat.contentType {
          currentEntry.contentType = contentType
        }
      }
      inPropstat = false
    case "response":
      if inResponse && !currentEntry.href.isEmpty {
        entries.append(currentEntry)
      }
      inResponse = false
      inPropstat = false
      inProp = false
      inResourceType = false
    default:
      break
    }

    currentText = ""
    currentElement = ""
  }
}
