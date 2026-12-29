// Copyright 2026 Google LLC

import Combine
import Foundation

public struct RecentGame: Codable, Hashable, Sendable {
  public var romID: String
  public var lastPlayed: Date
}

struct LibraryIndex: Codable {
  var entries: [ROMEntry] = []
  var favorites: Set<String> = []
  var recents: [RecentGame] = []
  var folderBookmarks: [Data] = []
}

@MainActor
public final class LibraryStore: ObservableObject {
  @Published public private(set) var entries: [ROMEntry] = []
  @Published public private(set) var favorites: Set<String> = []
  @Published public private(set) var recents: [RecentGame] = []
  @Published public private(set) var isScanning = false
  @Published public var searchText = ""
  @Published public var systemFilter: GameSystem?
  /// Bumped whenever a cover image is downloaded or changed so views reload artwork.
  @Published public private(set) var coverRevision: Int = 0

  public let documents: URL
  public let saves: SaveFileManager
  public let covers: CoverArtFetcher
  /// Whether `rescan()` automatically downloads missing box art. Disabled under XCTest so unit
  /// tests never touch the network.
  public var autoFetchCovers: Bool =
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
  private let indexURL: URL
  private var folderBookmarks: [Data] = []

  public static let legacyDemoFileNames: Set<String> = [
    "Delta Brick Breaker.nes",
    "Delta Starfighter.sfc",
    "Delta 3D Racer.z64",
    "Delta Quest DX.gbc",
    "Delta Pocket Advance.gba",
    "Delta Dual Screen Touch.nds",
    "Delta Blast 16.md",
    "Lemuroid Pong.ch8",
    "Lemuroid Brick.ch8",
    "Lemuroid Astro.ch8",
    "Lemuroid Maze.ch8",
    "Lemuroid Invaders.ch8",
  ]

  public init(documents: URL, applicationSupport: URL) {
    self.documents = documents
    saves = SaveFileManager(root: documents)
    covers = CoverArtFetcher(coversRoot: documents.appendingPathComponent("Covers", isDirectory: true))
    indexURL = applicationSupport.appendingPathComponent("Delta/library.json")
    load()
    purgeDemoROMs()
    for arg in ProcessInfo.processInfo.arguments where arg.hasPrefix("delta://import?") {
      if let url = URL(string: arg) {
        handleOpenURL(url)
      }
    }
  }

  public var romsDirectory: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }

  public var filteredEntries: [ROMEntry] {
    Self.filter(entries, search: searchText, system: systemFilter)
  }

  public nonisolated static func filter(_ entries: [ROMEntry], search: String, system: GameSystem?)
    -> [ROMEntry]
  {
    let query = search.trimmingCharacters(in: .whitespaces).lowercased()
    return entries.filter { entry in
      if let system, entry.system.category != system.category { return false }
      if query.isEmpty { return true }
      return entry.title.lowercased().contains(query)
        || entry.fileName.lowercased().contains(query)
        || entry.system.shortName.lowercased() == query
    }
  }

  public var favoriteEntries: [ROMEntry] { entries.filter { favorites.contains($0.id) } }

  public var continuePlaying: [ROMEntry] {
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    return recents.sorted { $0.lastPlayed > $1.lastPlayed }.compactMap { byID[$0.romID] }
  }

  public var availableSystems: [GameSystem] {
    let present = Set(entries.map { $0.system.category })
    return GameSystem.allCases.filter { present.contains($0) }
  }

  public func isFavorite(_ rom: ROMEntry) -> Bool { favorites.contains(rom.id) }

  public func toggleFavorite(_ rom: ROMEntry) {
    if favorites.contains(rom.id) { favorites.remove(rom.id) } else { favorites.insert(rom.id) }
    persist()
  }

  public func markPlayed(_ rom: ROMEntry) {
    recents.removeAll { $0.romID == rom.id }
    recents.insert(RecentGame(romID: rom.id, lastPlayed: Date()), at: 0)
    if recents.count > 12 { recents.removeLast(recents.count - 12) }
    persist()
  }

  public func delete(_ rom: ROMEntry, includingSaves: Bool) throws {
    if saves.isRunning(rom) { throw SaveTransferError.gameRunning }
    if FileManager.default.isDeletableFile(atPath: rom.url.path) {
      try FileManager.default.removeItem(at: rom.url)
    }
    if includingSaves { saves.deleteAllData(for: rom) }
    entries.removeAll { $0.id == rom.id }
    favorites.remove(rom.id)
    recents.removeAll { $0.romID == rom.id }
    persist()
  }

  public func importROMs(_ urls: [URL]) {
    let fm = FileManager.default
    try? fm.createDirectory(at: romsDirectory, withIntermediateDirectories: true)
    for url in urls {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if url.pathExtension.lowercased() == "zip" {
        ROMScanner.extractROMsFromZip(at: url, into: romsDirectory)
        continue
      }
      guard GameSystem.detect(url: url) != nil else { continue }
      let destination = romsDirectory.appendingPathComponent(url.lastPathComponent)
      if destination.standardizedFileURL == url.standardizedFileURL { continue }
      if fm.fileExists(atPath: destination.path) {
        try? fm.removeItem(at: destination)
      }
      try? fm.copyItem(at: url, to: destination)
    }
    rescan()
  }

  /// Handles incoming `file://` ROM/ZIP URLs as well as `delta://import` custom scheme URLs
  /// (`delta://import?name=<filename>&reset=1&commit=1&data=<base64url>`).
  public func handleOpenURL(_ url: URL) {
    if url.isFileURL {
      importROMs([url])
      return
    }
    guard url.scheme?.lowercased() == "delta",
      url.host?.lowercased() == "import",
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let items = components.queryItems
    else { return }

    let params = Dictionary(
      items.compactMap { item in item.value.map { (item.name, $0) } },
      uniquingKeysWith: { _, last in last })
    guard let rawName = params["name"] else { return }
    let fileName = URL(fileURLWithPath: rawName).lastPathComponent
    guard !fileName.isEmpty, fileName != ".", fileName != ".." else { return }

    let fm = FileManager.default
    let stagingDir = fm.temporaryDirectory.appendingPathComponent(
      "DeltaURLImport", isDirectory: true)
    try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    let stagingURL = stagingDir.appendingPathComponent(fileName)

    if params["reset"] == "1", fm.fileExists(atPath: stagingURL.path) {
      try? fm.removeItem(at: stagingURL)
    }
    if let encoded = params["data"], !encoded.isEmpty {
      var b64 =
        encoded
        .replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
      let rem = b64.count % 4
      if rem > 0 { b64.append(String(repeating: "=", count: 4 - rem)) }
      if let chunk = Data(base64Encoded: b64) {
        if fm.fileExists(atPath: stagingURL.path),
          let handle = try? FileHandle(forWritingTo: stagingURL)
        {
          _ = try? handle.seekToEnd()
          try? handle.write(contentsOf: chunk)
          try? handle.close()
        } else {
          try? chunk.write(to: stagingURL)
        }
      }
    }
    if params["commit"] == "1", fm.fileExists(atPath: stagingURL.path) {
      importROMs([stagingURL])
      try? fm.removeItem(at: stagingURL)
    }
  }

  public func addFolder(_ url: URL) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    if let bookmark = try? url.bookmarkData() {
      folderBookmarks.append(bookmark)
      persist()
      rescan()
    }
  }

  public var linkedFolders: [URL] {
    folderBookmarks.compactMap { data in
      var stale = false
      return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }
  }

  public func removeFolder(at index: Int) {
    guard folderBookmarks.indices.contains(index) else { return }
    folderBookmarks.remove(at: index)
    persist()
    rescan()
  }

  public func purgeDemoROMs() {
    let fm = FileManager.default
    for name in Self.legacyDemoFileNames {
      let fileURL = romsDirectory.appendingPathComponent(name)
      if fm.fileExists(atPath: fileURL.path) {
        try? fm.removeItem(at: fileURL)
      }
    }
    let isLegacyID: (String) -> Bool = { id in
      Self.legacyDemoFileNames.contains(URL(fileURLWithPath: id).lastPathComponent)
    }
    let oldCount = entries.count + favorites.count + recents.count
    entries.removeAll { isLegacyID($0.id) }
    favorites = favorites.filter { !isLegacyID($0) }
    recents.removeAll { isLegacyID($0.romID) }
    if entries.count + favorites.count + recents.count != oldCount {
      persist()
    }
  }

  public func rescan() {
    guard !isScanning else { return }
    purgeDemoROMs()
    isScanning = true
    VibeDiagnosticLog.shared.log("APP", "library rescan start bookmarks=\(folderBookmarks.count)")
    let roots = [romsDirectory]
    let bookmarks = folderBookmarks
    let previous = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      var folders: [URL] = []
      for data in bookmarks {
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale),
          url.startAccessingSecurityScopedResource()
        {
          folders.append(url)
        }
      }
      let found = ROMScanner().scan(directories: roots + folders, previous: previous)
      for url in folders { url.stopAccessingSecurityScopedResource() }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self else { return }
          self.entries = found
          VibeDiagnosticLog.shared.log("APP", "library rescan done roms=\(found.count)")
          let ids = Set(found.map(\.id))
          self.favorites = self.favorites.filter { ids.contains($0) }
          self.isScanning = false
          self.persist()
          if self.autoFetchCovers {
            self.fetchMissingCovers()
          }
        }
      }
    }
  }

  public func entry(withID id: String) -> ROMEntry? { entries.first { $0.id == id } }

  // MARK: - Cover artwork

  /// The downloaded or custom box art for `rom`, if any.
  public func coverURL(for rom: ROMEntry) -> URL? {
    _ = coverRevision
    return covers.coverURL(for: rom)
  }

  /// Downloads box art in the background for every game that does not have any yet.
  public func fetchMissingCovers(force: Bool = false) {
    for rom in entries where force || covers.coverURL(for: rom) == nil {
      fetchCover(for: rom, force: force)
    }
  }

  /// Re-downloads the box art for `rom`, replacing the current one.
  public func refreshCover(for rom: ROMEntry) {
    fetchCover(for: rom, force: true)
  }

  /// Uses a user-selected image as the box art for `rom`.
  public func importCustomCover(from url: URL, for rom: ROMEntry) throws {
    try covers.saveCustomCover(from: url, for: rom)
    coverRevision += 1
  }

  private func fetchCover(for rom: ROMEntry, force: Bool) {
    covers.fetchCoverIfNeeded(for: rom, force: force) { [weak self] url in
      guard url != nil else { return }
      MainActor.assumeIsolated {
        self?.coverRevision += 1
      }
    }
  }

  private func load() {
    guard let data = try? Data(contentsOf: indexURL),
      let index = try? JSONDecoder().decode(LibraryIndex.self, from: data)
    else { return }
    entries = index.entries
    favorites = index.favorites
    recents = index.recents
    folderBookmarks = index.folderBookmarks
  }

  private func persist() {
    let index = LibraryIndex(
      entries: entries, favorites: favorites, recents: recents, folderBookmarks: folderBookmarks)
    try? FileManager.default.createDirectory(
      at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(index) {
      try? data.write(to: indexURL, options: .atomic)
    }
  }
}
