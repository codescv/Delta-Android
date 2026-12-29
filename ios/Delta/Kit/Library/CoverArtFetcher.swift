// Copyright 2026 Google LLC

import Foundation
import UIKit

/// Errors thrown when setting a custom cover image.
public enum CoverArtError: LocalizedError {
  case unreadableImage

  public var errorDescription: String? {
    switch self {
    case .unreadableImage: return L10n.tr(.coverErrUnreadableImage)
    }
  }
}

/// Automatically downloads box art for library games, like the original Delta's automatic
/// artwork lookup: first the OpenVGDB `releaseCoverFront` matched by ROM checksum (bundled as
/// `openvgdb_boxart.tsv`), then the Libretro Thumbnails database
/// (https://thumbnails.libretro.com, mirrored on GitHub / jsDelivr).
///
/// Covers are stored at `<coversRoot>/<system>/<key>.png`, where `key` is derived from the ROM's
/// file name so covers survive app-container path changes.
public final class CoverArtFetcher: @unchecked Sendable {
  public let coversRoot: URL
  private let session: URLSession
  private let lock = NSLock()
  private var inFlight: Set<String> = []

  /// How long a failed lookup is remembered before it is retried automatically.
  public static let missRetryInterval: TimeInterval = 3 * 24 * 60 * 60
  /// Downloads smaller than this are treated as error pages, not images.
  static let minimumImageBytes = 512

  public init(coversRoot: URL, session: URLSession? = nil) {
    self.coversRoot = coversRoot
    if let session {
      self.session = session
    } else {
      let config = URLSessionConfiguration.default
      config.timeoutIntervalForRequest = 10
      config.timeoutIntervalForResource = 30
      config.waitsForConnectivity = false
      config.httpMaximumConnectionsPerHost = 4
      self.session = URLSession(configuration: config)
    }
  }

  // MARK: - Libretro naming

  /// Libretro Thumbnails system (playlist) name, or `nil` for systems without box art.
  public static func libretroSystemName(for system: GameSystem) -> String? {
    switch system {
    case .gba: return "Nintendo - Game Boy Advance"
    case .gbc: return "Nintendo - Game Boy Color"
    case .gb: return "Nintendo - Game Boy"
    case .nes: return "Nintendo - Nintendo Entertainment System"
    case .snes: return "Nintendo - Super Nintendo Entertainment System"
    case .n64: return "Nintendo - Nintendo 64"
    case .nds: return "Nintendo - Nintendo DS"
    case .genesis: return "Sega - Mega Drive - Genesis"
    case .masterSystem: return "Sega - Master System - Mark III"
    case .gameGear: return "Sega - Game Gear"
    case .pcEngine: return "NEC - PC Engine - TurboGrafx 16"
    case .psx: return "Sony - PlayStation"
    case .chip8: return nil
    }
  }

  /// Replaces the characters Libretro Thumbnails forbids in file names (`&*/:"<>?\|`) with `_`.
  public static func sanitized(_ name: String) -> String {
    let forbidden: Set<Character> = ["&", "*", "/", ":", "\"", "<", ">", "?", "\\", "|"]
    return String(name.map { forbidden.contains($0) ? "_" : $0 })
  }

  /// `baseName` without revision / version tags such as `(Rev 1)`, `(Rev A)` or `(v1.1)`.
  static func strippingRevision(_ baseName: String) -> String {
    let pattern = #"\s*\((?:Rev\s*[^)]*|v\d[^)]*)\)"#
    let stripped = baseName.replacingOccurrences(
      of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    return stripped.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
  }

  /// Candidate Libretro thumbnail file names (without extension), most specific first.
  public static func candidateFileNames(for rom: ROMEntry) -> [String] {
    let title = rom.title
    var names: [String] = [
      rom.baseName,
      strippingRevision(rom.baseName),
      title + " (USA)",
      title + " (USA, Europe)",
      title + " (World)",
      title + " (Europe)",
      title + " (Japan)",
      title,
    ]
    // "Pokemon Emerald" -> "Pokemon - Emerald Version (USA, Europe)".
    for prefix in ["Pokemon ", "Pokémon "] where title.hasPrefix(prefix) && !title.contains(" - ") {
      var rest = String(title.dropFirst(prefix.count))
      if rest.hasSuffix(" Version") { rest = String(rest.dropLast(" Version".count)) }
      if !rest.isEmpty {
        names.append("Pokemon - \(rest) Version (USA, Europe)")
        names.append("Pokemon - \(rest) Version (USA)")
      }
    }
    var seen = Set<String>()
    var result: [String] = []
    for name in names {
      let clean = sanitized(name.trimmingCharacters(in: .whitespaces))
      if !clean.isEmpty, seen.insert(clean).inserted { result.append(clean) }
    }
    return result
  }

  private static let pathAllowed: CharacterSet = {
    var set = CharacterSet.alphanumerics
    set.insert(charactersIn: "-._~()!,'")
    return set
  }()

  static func encodePathComponent(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? s
  }

  // MARK: - OpenVGDB (Delta's official artwork database)

  /// OpenVGDB `systemShortName` sections searched for `system`, most specific first.
  public static func openVGDBSystems(for system: GameSystem) -> [String] {
    switch system {
    case .gba: return ["GBA"]
    case .gbc: return ["GBC", "GB"]
    case .gb: return ["GB", "GBC"]
    case .nes: return ["NES"]
    case .snes: return ["SNES"]
    case .n64: return ["N64"]
    case .nds: return ["NDS"]
    case .genesis: return ["MD"]
    case .masterSystem: return ["SMS"]
    case .gameGear: return ["GG"]
    case .pcEngine, .psx, .chip8: return []
    }
  }

  /// `[system: [crc32: [gamefaqs box id]]]`, parsed from the bundled `openvgdb_boxart.tsv`.
  public typealias OpenVGDBTable = [String: [UInt32: [String]]]

  /// Parses the compact OpenVGDB export: `@SYSTEM` section headers followed by
  /// `<CRC32 hex>\t<box id>[,<box id>...]` lines; `#` lines are comments.
  public static func parseOpenVGDB(_ text: String) -> OpenVGDBTable {
    var table: OpenVGDBTable = [:]
    var section = ""
    var current: [UInt32: [String]] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
      guard let first = line.first, first != "#" else { continue }
      if first == "@" {
        if !section.isEmpty { table[section, default: [:]].merge(current) { a, _ in a } }
        section = String(line.dropFirst())
        current = [:]
        continue
      }
      let parts = line.split(separator: "\t", maxSplits: 1)
      guard parts.count == 2, let crc = UInt32(parts[0], radix: 16) else { continue }
      current[crc] = parts[1].split(separator: ",").map(String.init)
    }
    if !section.isEmpty { table[section, default: [:]].merge(current) { a, _ in a } }
    return table
  }

  /// Lazily loaded (thread-safe static initialization) bundled OpenVGDB box art table.
  static let openVGDB: OpenVGDBTable = {
    guard let url = DeltaResources.url("openvgdb_boxart", "tsv"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    else { return [:] }
    return parseOpenVGDB(text)
  }()

  /// GameFAQs front cover URL for an OpenVGDB `releaseCoverFront` box id, e.g. `13036` ->
  /// `https://gamefaqs.gamespot.com/a/box/0/3/6/13036_front.jpg`.
  public static func gameFAQsCoverURL(boxID: String) -> URL? {
    guard !boxID.isEmpty, boxID.allSatisfy(\.isASCII), boxID.allSatisfy(\.isNumber) else {
      return nil
    }
    let digits = Array(String(repeating: "0", count: max(0, 3 - boxID.count)) + boxID)
    let n = digits.count
    return URL(
      string: "https://gamefaqs.gamespot.com/a/box/\(digits[n - 3])/\(digits[n - 2])/"
        + "\(digits[n - 1])/\(boxID)_front.jpg")
  }

  /// OpenVGDB box art (`releaseCoverFront`) URLs for a ROM checksum.
  public static func openVGDBCoverURLs(crc32: UInt32, system: GameSystem) -> [URL] {
    openVGDBCoverURLs(crc32: crc32, system: system, table: openVGDB)
  }

  public static func openVGDBCoverURLs(crc32: UInt32, system: GameSystem, table: OpenVGDBTable)
    -> [URL]
  {
    for section in openVGDBSystems(for: system) {
      if let ids = table[section]?[crc32] { return ids.compactMap(gameFAQsCoverURL(boxID:)) }
    }
    return []
  }

  /// OpenVGDB (No-Intro) hashes NES ROMs without their 16-byte iNES header, while
  /// `ROMEntry.crc32` covers the whole file. Returns the headerless CRC for iNES files.
  public static func headerlessNESCRC(of url: URL) -> UInt32? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let header = try? handle.read(upToCount: 16), header.count == 16,
      header.prefix(4) == Data([0x4E, 0x45, 0x53, 0x1A])
    else { return nil }
    var crc: UInt32 = 0
    var any = false
    while let chunk = try? handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
      any = true
      crc = chunk.withUnsafeBytes { raw in
        LRNativeUtil.crc32Update(crc, bytes: raw.baseAddress!, length: raw.count)
      }
    }
    return any ? crc : nil
  }

  /// Download URLs for every candidate: first the OpenVGDB box art matched by checksum (like
  /// the original Delta), then each Libretro name on the official server, the jsDelivr CDN
  /// mirror (fast in regions where GitHub is slow) and raw GitHub.
  ///
  /// - Parameter extraCRCs: Additional checksums to look up (e.g. a headerless NES CRC).
  public static func candidateURLs(for rom: ROMEntry, extraCRCs: [UInt32] = []) -> [URL] {
    guard let system = libretroSystemName(for: rom.system) else { return [] }
    let encodedSystem = encodePathComponent(system)
    let repo = encodePathComponent(system.replacingOccurrences(of: " ", with: "_"))
    var urls: [URL] = []
    for crc in [rom.crc32].compactMap({ $0 }) + extraCRCs {
      for url in openVGDBCoverURLs(crc32: crc, system: rom.system) where !urls.contains(url) {
        urls.append(url)
      }
    }
    for name in candidateFileNames(for: rom) {
      let file = encodePathComponent(name) + ".png"
      let strings = [
        "https://thumbnails.libretro.com/\(encodedSystem)/Named_Boxarts/\(file)",
        "https://cdn.jsdelivr.net/gh/libretro-thumbnails/\(repo)@master/Named_Boxarts/\(file)",
        "https://raw.githubusercontent.com/libretro-thumbnails/\(repo)/master/Named_Boxarts/\(file)",
      ]
      urls.append(contentsOf: strings.compactMap(URL.init(string:)))
    }
    return urls
  }

  // MARK: - Storage

  /// Stable per-game file key derived from the ROM file name.
  static func storageKey(for rom: ROMEntry) -> String {
    let base = sanitized(rom.baseName).replacingOccurrences(of: ".", with: "_")
    return base.isEmpty ? "cover" : base
  }

  /// Where the cover for `rom` is (or would be) stored.
  public func coverFileURL(for rom: ROMEntry) -> URL {
    coversRoot.appendingPathComponent(rom.system.rawValue, isDirectory: true)
      .appendingPathComponent(Self.storageKey(for: rom) + ".png")
  }

  private func missMarkerURL(for rom: ROMEntry) -> URL {
    coversRoot.appendingPathComponent(rom.system.rawValue, isDirectory: true)
      .appendingPathComponent(Self.storageKey(for: rom) + ".missing")
  }

  /// The downloaded (or custom) cover for `rom`, if one exists on disk.
  public func coverURL(for rom: ROMEntry) -> URL? {
    let url = coverFileURL(for: rom)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Removes the stored cover for `rom`.
  public func removeCover(for rom: ROMEntry) {
    try? FileManager.default.removeItem(at: coverFileURL(for: rom))
    try? FileManager.default.removeItem(at: missMarkerURL(for: rom))
  }

  @discardableResult
  func store(imageData data: Data, for rom: ROMEntry) throws -> URL {
    let dest = coverFileURL(for: rom)
    try FileManager.default.createDirectory(
      at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: dest, options: .atomic)
    try? FileManager.default.removeItem(at: missMarkerURL(for: rom))
    return dest
  }

  /// Saves a user-selected image as the cover for `rom` (converted to PNG, max 1024 px).
  @discardableResult
  public func saveCustomCover(from sourceURL: URL, for rom: ROMEntry) throws -> URL {
    let scoped = sourceURL.startAccessingSecurityScopedResource()
    defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: sourceURL)
    guard let image = UIImage(data: data), let png = Self.normalizedPNG(image) else {
      throw CoverArtError.unreadableImage
    }
    return try store(imageData: png, for: rom)
  }

  static func normalizedPNG(_ image: UIImage, maxDimension: CGFloat = 1024) -> Data? {
    let size = image.size
    guard size.width > 0, size.height > 0 else { return nil }
    let scale = min(1, maxDimension / max(size.width, size.height))
    let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: target, format: format).pngData { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
  }

  /// Whether a download is a real image (PNG from Libretro, JPEG from OpenVGDB / GameFAQs, ...)
  /// rather than an HTTP error or HTML page.
  public static func isValidImage(data: Data, response: URLResponse?) -> Bool {
    if let http = response as? HTTPURLResponse, http.statusCode != 200 { return false }
    return data.count > minimumImageBytes && UIImage(data: data) != nil
  }

  // MARK: - Downloading

  /// Downloads the cover for `rom` in the background unless one already exists (or a recent
  /// lookup failed). `completion` runs on the main queue with the stored file, or `nil`.
  public func fetchCoverIfNeeded(
    for rom: ROMEntry, force: Bool = false, completion: @escaping @Sendable (URL?) -> Void
  ) {
    if !force, let existing = coverURL(for: rom) {
      DispatchQueue.main.async { completion(existing) }
      return
    }
    let marker = missMarkerURL(for: rom)
    if !force, let attrs = try? FileManager.default.attributesOfItem(atPath: marker.path),
      let date = attrs[.modificationDate] as? Date,
      Date().timeIntervalSince(date) < Self.missRetryInterval
    {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    let key = coverFileURL(for: rom).path
    guard Self.libretroSystemName(for: rom.system) != nil, beginFetch(key) else {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    let session = self.session
    Task.detached(priority: .utility) { [weak self] in
      let extra = rom.system == .nes ? [CoverArtFetcher.headerlessNESCRC(of: rom.url)] : []
      let urls = CoverArtFetcher.candidateURLs(for: rom, extraCRCs: extra.compactMap { $0 })
      var result: URL?
      var unreachableHosts = Set<String>()
      var anyServerAnswered = false
      for url in urls {
        let host = url.host ?? ""
        if unreachableHosts.contains(host) { continue }
        do {
          var request = URLRequest(url: url)
          request.setValue("image/png,image/jpeg,image/*", forHTTPHeaderField: "Accept")
          let (data, response) = try await session.data(for: request)
          anyServerAnswered = true
          // PNG (Libretro) and JPEG (OpenVGDB / GameFAQs) covers are both accepted.
          if CoverArtFetcher.isValidImage(data: data, response: response) {
            result = try? self?.store(imageData: data, for: rom)
            if result != nil { break }
          }
        } catch {
          // Network-level failure (blocked / offline / timeout): skip this host for the
          // remaining candidates and fall back to the mirrors.
          unreachableHosts.insert(host)
        }
      }
      if result == nil && anyServerAnswered {
        // Remember the miss (only when at least one server actually answered) so every
        // rescan does not hammer the servers for games that have no box art.
        try? FileManager.default.createDirectory(
          at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: marker, options: .atomic)
      }
      self?.endFetch(key)
      let final = result
      DispatchQueue.main.async { completion(final) }
    }
  }

  private func beginFetch(_ key: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return inFlight.insert(key).inserted
  }

  private func endFetch(_ key: String) {
    lock.lock()
    inFlight.remove(key)
    lock.unlock()
  }
}
