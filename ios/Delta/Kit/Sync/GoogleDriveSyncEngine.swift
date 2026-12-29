// Copyright 2026 Google LLC

import CryptoKit
import Foundation

/// Cross-platform `<gameKey>` builder shared with Delta for Android:
/// `"\(systemId.lowercased())_\(String(format: "%08x", crc32))"`, falling back to
/// `"\(systemId.lowercased())_\(sanitizedRomStem)"` (max 64 chars) when CRC32 is absent or 0.
public enum SyncGameKey {
  public static let maxLength = 64

  public static func gameKey(for rom: ROMEntry) -> String {
    gameKey(systemId: rom.system.rawValue, crc32: rom.crc32, romStem: rom.baseName)
  }

  public static func gameKey(systemId: String, crc32: UInt32?, romStem: String) -> String {
    let sys = systemId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let crc = crc32, crc != 0 {
      return "\(sys)_\(String(format: "%08x", crc))"
    }
    let sanitized = sanitizeRomStem(romStem)
    let prefix = "\(sys)_"
    let budget = max(1, maxLength - prefix.count)
    return prefix + String(sanitized.prefix(budget))
  }

  public static func sanitizeRomStem(_ stem: String) -> String {
    var result = ""
    var previousUnderscore = false
    for scalar in stem.lowercased().unicodeScalars {
      let isAllowed =
        (scalar.value >= 0x30 && scalar.value <= 0x39)  // 0-9
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)  // a-z
        || scalar == "-" || scalar == "_"
      if isAllowed {
        let ch = Character(scalar)
        if ch == "_" {
          if !previousUnderscore && !result.isEmpty {
            result.append("_")
            previousUnderscore = true
          }
        } else {
          result.append(ch)
          previousUnderscore = false
        }
      } else {
        if !previousUnderscore && !result.isEmpty {
          result.append("_")
          previousUnderscore = true
        }
      }
    }
    while result.hasSuffix("_") {
      result.removeLast()
    }
    return result.isEmpty ? "unknown" : result
  }
}

/// MD5 hashing helpers for comparing local files against Google Drive's `md5Checksum`.
public enum SyncHashing {
  public static func md5Hex(_ data: Data) -> String {
    Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

/// Wire schema for `Delta Sync/games/<gameKey>/meta.json`.
public struct SyncedGameMetadata: Codable, Equatable, Sendable {
  public var schemaVersion: Int
  public var gameKey: String
  public var gameName: String
  public var systemId: String
  public var crc32: String
  public var updatedAtMs: Int64
  public var updatedByDevice: String

  public init(
    schemaVersion: Int = 1,
    gameKey: String,
    gameName: String,
    systemId: String,
    crc32: String,
    updatedAtMs: Int64,
    updatedByDevice: String
  ) {
    self.schemaVersion = schemaVersion
    self.gameKey = gameKey
    self.gameName = gameName
    self.systemId = systemId
    self.crc32 = crc32
    self.updatedAtMs = updatedAtMs
    self.updatedByDevice = updatedByDevice
  }
}

/// Wire schema for each item in `Delta Sync/games/<gameKey>/states_index.json`.
public struct SyncedSaveStateEntry: Codable, Equatable, Hashable, Sendable {
  public var id: String
  public var kind: String
  public var name: String?
  public var locked: Bool
  public var createdAtMs: Int64
  public var modifiedAtMs: Int64
  public var coreId: String
  public var systemId: String

  public init(
    id: String,
    kind: String,
    name: String? = nil,
    locked: Bool = false,
    createdAtMs: Int64,
    modifiedAtMs: Int64,
    coreId: String,
    systemId: String
  ) {
    self.id = id
    self.kind = kind
    self.name = name
    self.locked = locked
    self.createdAtMs = createdAtMs
    self.modifiedAtMs = modifiedAtMs
    self.coreId = coreId
    self.systemId = systemId
  }

  private enum CodingKeys: String, CodingKey {
    case id, kind, name, locked, createdAtMs, modifiedAtMs, coreId, systemId
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    kind = (try? c.decode(String.self, forKey: .kind)) ?? "general"
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    locked = (try? c.decodeIfPresent(Bool.self, forKey: .locked)) ?? false
    createdAtMs = (try? c.decode(Int64.self, forKey: .createdAtMs)) ?? 0
    modifiedAtMs = (try? c.decode(Int64.self, forKey: .modifiedAtMs)) ?? createdAtMs
    coreId = (try? c.decode(String.self, forKey: .coreId)) ?? "unknown"
    systemId = (try? c.decode(String.self, forKey: .systemId)) ?? ""
  }
}

/// Per-file 3-way sync baseline record persisted in `gdrive_sync_state.json`.
public struct SyncFileBaseline: Codable, Equatable, Sendable {
  public var driveFileId: String
  public var localMd5: String
  public var remoteMd5: String
  public var localMtimeMs: Int64
  public var remoteModifiedTimeMs: Int64
  public var lastSyncedAtMs: Int64

  public init(
    driveFileId: String,
    localMd5: String,
    remoteMd5: String,
    localMtimeMs: Int64,
    remoteModifiedTimeMs: Int64,
    lastSyncedAtMs: Int64
  ) {
    self.driveFileId = driveFileId
    self.localMd5 = localMd5
    self.remoteMd5 = remoteMd5
    self.localMtimeMs = localMtimeMs
    self.remoteModifiedTimeMs = remoteModifiedTimeMs
    self.lastSyncedAtMs = lastSyncedAtMs
  }
}

/// Root document persisted at `<Application Support>/Delta/gdrive_sync_state.json`.
public struct SyncBaselineState: Codable, Equatable, Sendable {
  public var schemaVersion: Int = 1
  public var rootFolderId: String?
  public var gamesFolderId: String?
  public var lastSyncedAtMs: Int64?
  public var files: [String: SyncFileBaseline] = [:]

  public init(
    schemaVersion: Int = 1,
    rootFolderId: String? = nil,
    gamesFolderId: String? = nil,
    lastSyncedAtMs: Int64? = nil,
    files: [String: SyncFileBaseline] = [:]
  ) {
    self.schemaVersion = schemaVersion
    self.rootFolderId = rootFolderId
    self.gamesFolderId = gamesFolderId
    self.lastSyncedAtMs = lastSyncedAtMs
    self.files = files
  }
}

/// Category of a save file with a pending sync conflict.
public enum SyncConflictKind: String, Codable, Equatable, Hashable, Sendable {
  case batterySave
  case saveState
}

/// User's chosen resolution for a deferred save conflict.
public enum SyncConflictChoice: String, Codable, Equatable, Hashable, Sendable {
  case keepLocal
  case useCloud
}

/// Details of a deferred 3-way save conflict requiring user confirmation under `.ask` policy.
public struct SyncConflict: Identifiable, Equatable, Sendable {
  /// Unique relative Drive path (e.g. `games/<gameKey>/save.srm` or
  /// `games/<gameKey>/states/<stateId>.svs`).
  public var id: String
  public var gameKey: String
  public var gameName: String
  public var systemId: String
  public var romID: String
  public var kind: SyncConflictKind
  public var stateId: String?
  public var stateLabel: String?
  public var localMtimeMs: Int64
  public var localSizeBytes: Int64
  public var remoteMtimeMs: Int64
  public var remoteSizeBytes: Int64
  public var remoteDeviceName: String?
  public var remoteFileId: String
  public var remoteMd5: String?
  public var remoteParentFolderId: String?
  public var remoteGameFolderId: String?

  public init(
    id: String,
    gameKey: String,
    gameName: String,
    systemId: String,
    romID: String,
    kind: SyncConflictKind,
    stateId: String? = nil,
    stateLabel: String? = nil,
    localMtimeMs: Int64,
    localSizeBytes: Int64,
    remoteMtimeMs: Int64,
    remoteSizeBytes: Int64,
    remoteDeviceName: String? = nil,
    remoteFileId: String,
    remoteMd5: String? = nil,
    remoteParentFolderId: String? = nil,
    remoteGameFolderId: String? = nil
  ) {
    self.id = id
    self.gameKey = gameKey
    self.gameName = gameName
    self.systemId = systemId
    self.romID = romID
    self.kind = kind
    self.stateId = stateId
    self.stateLabel = stateLabel
    self.localMtimeMs = localMtimeMs
    self.localSizeBytes = localSizeBytes
    self.remoteMtimeMs = remoteMtimeMs
    self.remoteSizeBytes = remoteSizeBytes
    self.remoteDeviceName = remoteDeviceName
    self.remoteFileId = remoteFileId
    self.remoteMd5 = remoteMd5
    self.remoteParentFolderId = remoteParentFolderId
    self.remoteGameFolderId = remoteGameFolderId
  }
}

/// Options controlling what and how `GoogleDriveSyncEngine` syncs.
public struct SyncOptions: Equatable, Sendable {
  public var syncBatterySaves: Bool
  public var syncSaveStates: Bool
  public var conflictPolicy: SyncConflictPolicy
  public var deviceName: String

  public init(
    syncBatterySaves: Bool = true,
    syncSaveStates: Bool = true,
    conflictPolicy: SyncConflictPolicy = .ask,
    deviceName: String = "iOS"
  ) {
    self.syncBatterySaves = syncBatterySaves
    self.syncSaveStates = syncSaveStates
    self.conflictPolicy = conflictPolicy
    self.deviceName = deviceName
  }
}

/// Outcome summary of a completed sync pass.
public struct SyncResult: Equatable, Sendable {
  public var uploaded: Int = 0
  public var downloaded: Int = 0
  public var upToDate: Int = 0
  public var conflicts: Int = 0
  public var skipped: Int = 0
  public var errors: [String] = []
  public var pendingConflicts: [SyncConflict] = []
  public var completedAt: Date = Date()

  public init(
    uploaded: Int = 0,
    downloaded: Int = 0,
    upToDate: Int = 0,
    conflicts: Int = 0,
    skipped: Int = 0,
    errors: [String] = [],
    pendingConflicts: [SyncConflict] = [],
    completedAt: Date = Date()
  ) {
    self.uploaded = uploaded
    self.downloaded = downloaded
    self.upToDate = upToDate
    self.conflicts = conflicts
    self.skipped = skipped
    self.errors = errors
    self.pendingConflicts = pendingConflicts
    self.completedAt = completedAt
  }

  public var summaryText: String {
    var parts: [String] = []
    if uploaded > 0 { parts.append(L10n.tr(.syncSummaryUploaded, uploaded)) }
    if downloaded > 0 { parts.append(L10n.tr(.syncSummaryDownloaded, downloaded)) }
    if !pendingConflicts.isEmpty {
      let count = pendingConflicts.count
      parts.append(
        L10n.tr(count == 1 ? .syncSummaryConflictSingle : .syncSummaryConflictPlural, count))
    }
    if uploaded == 0 && downloaded == 0 && pendingConflicts.isEmpty {
      parts.append(L10n.tr(.syncSummaryUpToDate))
    } else if upToDate > 0 {
      parts.append(L10n.tr(.syncSummaryUpToDateCount, upToDate))
    }
    if skipped > 0 { parts.append(L10n.tr(.syncSummarySkipped, skipped)) }
    return parts.joined(separator: " · ")
  }
}

/// 3-way Google Drive save sync engine with MD5 deduplication, conflict backups, running-game
/// safety guard, and single-flight concurrency coalescing.
public actor GoogleDriveSyncEngine {
  public static let rootFolderName = "Delta Sync"
  public static let gamesFolderName = "games"
  public static let statesFolderName = "states"
  public static let saveFileName = "save.srm"
  public static let metaFileName = "meta.json"
  public static let statesIndexFileName = "states_index.json"
  public static let localStatesIndexFileName = "states.json"

  private let client: any CloudDriveClient
  private let stateFileURL: URL
  private let now: @Sendable () -> Date
  private var inFlightTask: Task<SyncResult, Error>?
  private var activeResolutionTask: Task<Void, Never>?

  public init(
    client: any CloudDriveClient,
    stateFileURL: URL,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.client = client
    self.stateFileURL = stateFileURL
    self.now = now
  }

  /// Runs a full 3-way sync across `roms`. Overlapping calls coalesce onto the active flight.
  public func sync(
    roms: [ROMEntry],
    saves: SaveFileManager,
    options: SyncOptions,
    isGameRunning: @escaping @Sendable (ROMEntry) -> Bool
  ) async throws -> SyncResult {
    if let existing = inFlightTask {
      return try await existing.value
    }

    let priorResolution = activeResolutionTask
    let task = Task<SyncResult, Error> {
      if let priorResolution {
        await priorResolution.value
      }
      try Task.checkCancellation()
      return try await self.performSync(
        roms: roms, saves: saves, options: options, isGameRunning: isGameRunning)
    }
    inFlightTask = task
    defer {
      if inFlightTask == task {
        inFlightTask = nil
      }
    }
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }

  /// Resolves a deferred `SyncConflict` (produced under `.ask` policy) by either uploading the
  /// local file (`.keepLocal`) or downloading and applying the Google Drive file (`.useCloud`).
  /// Serialized cleanly against any active sync or other conflict resolution via FIFO task chaining
  /// (no polling loop).
  public func resolveConflict(
    _ conflict: SyncConflict,
    choice: SyncConflictChoice,
    roms: [ROMEntry],
    saves: SaveFileManager,
    deviceName: String = "iOS",
    isGameRunning: @escaping @Sendable (ROMEntry) -> Bool
  ) async throws {
    let priorSync = inFlightTask
    let priorResolution = activeResolutionTask

    let work = Task<Void, Error> {
      if let priorSync {
        _ = try? await priorSync.value
      }
      if let priorResolution {
        await priorResolution.value
      }
      try Task.checkCancellation()
      try await self.performResolveConflict(
        conflict,
        choice: choice,
        roms: roms,
        saves: saves,
        deviceName: deviceName,
        isGameRunning: isGameRunning)
    }
    let sentinel = Task<Void, Never> {
      await withTaskCancellationHandler {
        _ = try? await work.value
      } onCancel: {
        work.cancel()
      }
    }
    activeResolutionTask = sentinel
    defer {
      if activeResolutionTask == sentinel {
        activeResolutionTask = nil
      }
    }
    try await withTaskCancellationHandler {
      try await work.value
    } onCancel: {
      work.cancel()
    }
  }

  /// Cancels any active sync or conflict-resolution task (e.g. on sign-out).
  public func cancelActiveSync() {
    inFlightTask?.cancel()
    activeResolutionTask?.cancel()
  }

  /// Cancels any active sync or conflict-resolution task and awaits its completion so callers can
  /// safely delete or replace the baseline file without racing an old flight.
  public func cancelAndDrainActiveSync() async {
    let flight = inFlightTask
    let resolution = activeResolutionTask
    flight?.cancel()
    resolution?.cancel()
    if let flight {
      _ = try? await flight.value
    }
    if let resolution {
      await resolution.value
    }
  }

  public func loadBaselineState() -> SyncBaselineState {
    guard let data = try? Data(contentsOf: stateFileURL),
      let decoded = try? JSONDecoder().decode(SyncBaselineState.self, from: data)
    else {
      return SyncBaselineState()
    }
    return decoded
  }

  /// Removes the persisted baseline file (e.g. on sign-out).
  public func clearBaselineState() {
    try? FileManager.default.removeItem(at: stateFileURL)
  }

  private func saveBaselineState(_ state: SyncBaselineState) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(state)
    try Self.atomicWrite(data, to: stateFileURL)
  }

  // MARK: - Core Sync Pipeline

  private func performSync(
    roms: [ROMEntry],
    saves: SaveFileManager,
    options: SyncOptions,
    isGameRunning: @escaping @Sendable (ROMEntry) -> Bool
  ) async throws -> SyncResult {
    var baseline = loadBaselineState()
    var result = SyncResult()

    let rootFolder = try await client.findOrCreateFolder(
      name: Self.rootFolderName, parentId: "root")
    // Account switch / Drive folder reset guard: never apply another Drive's baseline.
    if let previousRootId = baseline.rootFolderId, previousRootId != rootFolder.id {
      baseline.files.removeAll()
      baseline.gamesFolderId = nil
    }

    let gamesFolder = try await client.findOrCreateFolder(
      name: Self.gamesFolderName, parentId: rootFolder.id)
    if let previousGamesId = baseline.gamesFolderId, previousGamesId != gamesFolder.id {
      baseline.files.removeAll()
    }
    baseline.rootFolderId = rootFolder.id
    baseline.gamesFolderId = gamesFolder.id

    let existingGameFolders = try await client.listChildren(parentId: gamesFolder.id)
    var remoteGameFoldersByName: [String: DriveRemoteFile] = [:]
    for item in existingGameFolders where item.isFolder {
      if remoteGameFoldersByName[item.name] == nil {
        remoteGameFoldersByName[item.name] = item
      }
    }

    var seenGameKeys = Set<String>()
    for rom in roms {
      try Task.checkCancellation()
      let key = SyncGameKey.gameKey(for: rom)
      guard seenGameKeys.insert(key).inserted else { continue }
      do {
        try await syncGame(
          rom: rom,
          gameKey: key,
          gamesFolderId: gamesFolder.id,
          remoteGameFolder: remoteGameFoldersByName[key],
          saves: saves,
          options: options,
          isGameRunning: { isGameRunning(rom) },
          baseline: &baseline,
          result: &result)
      } catch let err as GoogleDriveSyncError where err.isAuthFailure {
        if !Task.isCancelled && err != .notSignedIn && err != .webdavNotConfigured {
          try? saveBaselineState(baseline)
        }
        throw err
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        result.errors.append("\(rom.title): \(error.localizedDescription)")
      }
    }

    try Task.checkCancellation()
    let finishDate = now()
    baseline.lastSyncedAtMs = Self.milliseconds(from: finishDate)
    result.completedAt = finishDate
    try saveBaselineState(baseline)
    return result
  }

  private func syncGame(
    rom: ROMEntry,
    gameKey: String,
    gamesFolderId: String,
    remoteGameFolder: DriveRemoteFile?,
    saves: SaveFileManager,
    options: SyncOptions,
    isGameRunning: @escaping @Sendable () -> Bool,
    baseline: inout SyncBaselineState,
    result: inout SyncResult
  ) async throws {
    let fm = FileManager.default
    let localSaveURL = saves.saveRAMURL(for: rom)
    let hasLocalSave = options.syncBatterySaves && fm.fileExists(atPath: localSaveURL.path)
    let localStates =
      options.syncSaveStates
      ? collectLocalStates(for: rom, gameKey: gameKey, saves: saves, baseline: baseline)
      : []
    let hasLocalStates = !localStates.isEmpty

    // Skip games that have neither local data nor a remote folder on Drive.
    if remoteGameFolder == nil && !hasLocalSave && !hasLocalStates {
      return
    }

    let gameFolder: DriveRemoteFile
    if let existing = remoteGameFolder {
      gameFolder = existing
    } else {
      gameFolder = try await client.findOrCreateFolder(name: gameKey, parentId: gamesFolderId)
    }

    let gameChildren = try await client.listChildren(parentId: gameFolder.id)
    var childrenByName: [String: DriveRemoteFile] = [:]
    for child in gameChildren {
      if childrenByName[child.name] == nil {
        childrenByName[child.name] = child
      }
    }

    var uploadedAnyForGame = false
    var hasSyncedAnyData = false
    var saveRAMDownloaded = false
    var saveRAMDeferred = false

    // Lazily load remote `meta.json` `updatedByDevice` only when a conflict occurs for this game.
    var cachedRemoteDeviceName: String?? = nil
    func loadRemoteDeviceName() async -> String? {
      if let cached = cachedRemoteDeviceName { return cached }
      guard !Task.isCancelled,
        let metaFile = childrenByName[Self.metaFileName], !metaFile.isFolder
      else {
        cachedRemoteDeviceName = .some(nil)
        return nil
      }
      let device: String?
      if let data = try? await client.downloadFile(fileId: metaFile.id),
        let meta = try? JSONDecoder().decode(SyncedGameMetadata.self, from: data)
      {
        let trimmed = meta.updatedByDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        device = trimmed.isEmpty ? nil : trimmed
      } else {
        device = nil
      }
      cachedRemoteDeviceName = .some(device)
      return device
    }

    // 1. Battery SRAM (`save.srm`)
    if options.syncBatterySaves {
      let relPath = "games/\(gameKey)/\(Self.saveFileName)"
      let remoteSave = childrenByName[Self.saveFileName].flatMap { $0.isFolder ? nil : $0 }
      let outcome = try await syncSingleFile(
        relativePath: relPath,
        localURL: localSaveURL,
        remoteFile: remoteSave,
        remoteName: Self.saveFileName,
        parentFolderId: gameFolder.id,
        mimeType: "application/octet-stream",
        conflictPolicy: options.conflictPolicy,
        isGameRunning: isGameRunning,
        baseline: &baseline,
        result: &result)
      if outcome == .uploaded { uploadedAnyForGame = true }
      if outcome == .downloaded { saveRAMDownloaded = true }
      if case .deferredConflict(let localMtimeMs, let localSizeBytes) = outcome, let remoteSave {
        saveRAMDeferred = true
        let remoteDevice = await loadRemoteDeviceName()
        result.pendingConflicts.append(
          SyncConflict(
            id: relPath,
            gameKey: gameKey,
            gameName: rom.title,
            systemId: rom.system.rawValue,
            romID: rom.id,
            kind: .batterySave,
            stateId: nil,
            stateLabel: nil,
            localMtimeMs: localMtimeMs,
            localSizeBytes: localSizeBytes,
            remoteMtimeMs: remoteSave.modifiedTimeMs,
            remoteSizeBytes: remoteSave.size,
            remoteDeviceName: remoteDevice,
            remoteFileId: remoteSave.id,
            remoteMd5: remoteSave.md5Checksum,
            remoteParentFolderId: gameFolder.id,
            remoteGameFolderId: gameFolder.id))
      }
      if outcome != .absent && outcome != .deletedLocally && !outcome.isDeferredConflict {
        hasSyncedAnyData = true
      }
    }

    // 2. Save States (`states_index.json` + `states/<id>.svs` & `.png`)
    if options.syncSaveStates {
      let statesOutcome = try await syncSaveStates(
        rom: rom,
        gameKey: gameKey,
        gameFolderId: gameFolder.id,
        childrenByName: childrenByName,
        localStates: localStates,
        saveRAMDownloaded: saveRAMDownloaded,
        saveRAMDeferred: saveRAMDeferred,
        saves: saves,
        conflictPolicy: options.conflictPolicy,
        isGameRunning: isGameRunning,
        loadRemoteDeviceName: loadRemoteDeviceName,
        baseline: &baseline,
        result: &result)
      if statesOutcome.uploadedAny { uploadedAnyForGame = true }
      if statesOutcome.hasAnyStates { hasSyncedAnyData = true }
    } else if saveRAMDownloaded && !isGameRunning() {
      // Mirror SaveFileManager.importSaveRAM: invalidate all stale local auto states (both iOS
      // `auto` and synced Android `auto1`/`auto2`) when a newer cloud save.srm lands and
      // save-state sync is disabled.
      invalidateAllLocalAutoStates(for: rom, saves: saves)
    }

    // 3. Game metadata (`meta.json`)
    let existingMeta = childrenByName[Self.metaFileName].flatMap { $0.isFolder ? nil : $0 }
    if hasSyncedAnyData && (uploadedAnyForGame || existingMeta == nil) {
      try await uploadGameMetadata(
        rom: rom,
        gameKey: gameKey,
        gameFolderId: gameFolder.id,
        existingMetaId: existingMeta?.id,
        deviceName: options.deviceName)
    }
  }

  private func uploadGameMetadata(
    rom: ROMEntry,
    gameKey: String,
    gameFolderId: String,
    existingMetaId: String?,
    deviceName: String
  ) async throws {
    let meta = SyncedGameMetadata(
      schemaVersion: 1,
      gameKey: gameKey,
      gameName: rom.title,
      systemId: rom.system.rawValue,
      crc32: rom.crc32.map { String(format: "%08x", $0) } ?? "",
      updatedAtMs: Self.milliseconds(from: now()),
      updatedByDevice: deviceName)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let metaData = try encoder.encode(meta)
    _ = try await client.uploadFile(
      name: Self.metaFileName,
      parentId: gameFolderId,
      existingFileId: existingMetaId,
      mimeType: "application/json",
      data: metaData,
      modifiedTimeMs: meta.updatedAtMs)
  }

  private func invalidateLocalAutoState(id: String, for rom: ROMEntry, saves: SaveFileManager) {
    if id == "auto" {
      saves.deleteState(for: rom, slot: SaveFileManager.autoSlot)
    }
    saves.deleteState(for: rom, id: id)
  }

  private func invalidateAllLocalAutoStates(
    for rom: ROMEntry, saves: SaveFileManager, backupTimestampMs: Int64? = nil
  ) {
    if let backupTimestampMs {
      let autoSlotURL = saves.stateURL(for: rom, slot: SaveFileManager.autoSlot)
      for id in saves.autoStateIDs(for: rom).sorted() {
        let stateURL =
          id == "auto"
          ? autoSlotURL
          : saves.stateURL(for: rom, stateID: id)
        if let stateData = try? Data(contentsOf: stateURL) {
          _ = try? Self.writeConflictBackup(
            of: stateURL, data: stateData, timestampMs: backupTimestampMs)
        }
      }
    }
    saves.deleteAllAutoStates(for: rom)
  }

  private enum FileSyncOutcome: Equatable {
    case absent
    case uploaded
    case downloaded
    case upToDate
    case skipped
    case deletedLocally
    case deferredConflict(localMtimeMs: Int64, localSizeBytes: Int64)

    var isDeferredConflict: Bool {
      if case .deferredConflict = self { return true }
      return false
    }
  }

  private func syncSingleFile(
    relativePath: String,
    localURL: URL,
    remoteFile: DriveRemoteFile?,
    remoteName: String,
    parentFolderId: String,
    mimeType: String,
    conflictPolicy: SyncConflictPolicy,
    isGameRunning: @escaping @Sendable () -> Bool,
    baseline: inout SyncBaselineState,
    result: inout SyncResult
  ) async throws -> FileSyncOutcome {
    let localInfo = Self.readLocalFile(at: localURL)
    let base = baseline.files[relativePath]
    let syncNowMs = Self.milliseconds(from: now())

    switch (localInfo, remoteFile) {
    case (.none, .none):
      baseline.files.removeValue(forKey: relativePath)
      return .absent

    case (.some(let local), .none):
      let uploaded = try await client.uploadFile(
        name: remoteName,
        parentId: parentFolderId,
        existingFileId: nil,
        mimeType: mimeType,
        data: local.data,
        modifiedTimeMs: local.mtimeMs)
      baseline.files[relativePath] = SyncFileBaseline(
        driveFileId: uploaded.id,
        localMd5: local.md5,
        remoteMd5: uploaded.md5Checksum ?? local.md5,
        localMtimeMs: local.mtimeMs,
        remoteModifiedTimeMs: uploaded.modifiedTimeMs > 0 ? uploaded.modifiedTimeMs : local.mtimeMs,
        lastSyncedAtMs: syncNowMs)
      result.uploaded += 1
      return .uploaded

    case (.none, .some(let remote)):
      // B1 & R2-2 (non-destructive v1): If a baseline exists and the remote file hasn't changed
      // since last sync, treat it as a local deletion — skip downloading and drop the baseline
      // without trashing the remote cloud file.
      if let base, Self.isRemoteUnchanged(remote, vs: base) {
        baseline.files.removeValue(forKey: relativePath)
        return .deletedLocally
      }
      if isGameRunning() {
        result.skipped += 1
        return .skipped
      }
      let data = try await client.downloadFile(fileId: remote.id)
      // B6: Re-check running-game guard right before touching local storage (no TOCTOU).
      if isGameRunning() {
        result.skipped += 1
        return .skipped
      }
      try Self.atomicWrite(data, to: localURL, modifiedTimeMs: remote.modifiedTimeMs)
      let localMd5 = SyncHashing.md5Hex(data)
      let actualMtimeMs = Self.fileMtimeMs(at: localURL) ?? remote.modifiedTimeMs
      baseline.files[relativePath] = SyncFileBaseline(
        driveFileId: remote.id,
        localMd5: localMd5,
        remoteMd5: remote.md5Checksum ?? localMd5,
        localMtimeMs: actualMtimeMs,
        remoteModifiedTimeMs: remote.modifiedTimeMs,
        lastSyncedAtMs: syncNowMs)
      result.downloaded += 1
      return .downloaded

    case (.some(let local), .some(let remote)):
      // Identical content check via MD5 (works even on first sync from a second device).
      if let remoteMd5 = remote.md5Checksum, local.md5 == remoteMd5 {
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: remote.id,
          localMd5: local.md5,
          remoteMd5: remoteMd5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: remote.modifiedTimeMs,
          lastSyncedAtMs: syncNowMs)
        result.upToDate += 1
        return .upToDate
      }

      let localChanged: Bool
      let remoteChanged: Bool
      if let base {
        localChanged = local.md5 != base.localMd5
        remoteChanged = !Self.isRemoteUnchanged(remote, vs: base)
      } else {
        // Different content on both sides without prior baseline -> 3-way conflict.
        localChanged = true
        remoteChanged = true
      }

      if localChanged && !remoteChanged {
        let uploaded = try await client.uploadFile(
          name: remoteName,
          parentId: parentFolderId,
          existingFileId: remote.id,
          mimeType: mimeType,
          data: local.data,
          modifiedTimeMs: local.mtimeMs)
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: uploaded.id,
          localMd5: local.md5,
          remoteMd5: uploaded.md5Checksum ?? local.md5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: uploaded.modifiedTimeMs > 0
            ? uploaded.modifiedTimeMs : local.mtimeMs,
          lastSyncedAtMs: syncNowMs)
        result.uploaded += 1
        return .uploaded
      }

      if !localChanged && remoteChanged {
        if isGameRunning() {
          result.skipped += 1
          return .skipped
        }
        let data = try await client.downloadFile(fileId: remote.id)
        if isGameRunning() {
          result.skipped += 1
          return .skipped
        }
        try Self.atomicWrite(data, to: localURL, modifiedTimeMs: remote.modifiedTimeMs)
        let localMd5 = SyncHashing.md5Hex(data)
        let actualMtimeMs = Self.fileMtimeMs(at: localURL) ?? remote.modifiedTimeMs
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: remote.id,
          localMd5: localMd5,
          remoteMd5: remote.md5Checksum ?? localMd5,
          localMtimeMs: actualMtimeMs,
          remoteModifiedTimeMs: remote.modifiedTimeMs,
          lastSyncedAtMs: syncNowMs)
        result.downloaded += 1
        return .downloaded
      }

      if !localChanged && !remoteChanged {
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: remote.id,
          localMd5: local.md5,
          remoteMd5: remote.md5Checksum ?? local.md5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: remote.modifiedTimeMs,
          lastSyncedAtMs: syncNowMs)
        result.upToDate += 1
        return .upToDate
      }

      // Conflict: both local and remote changed since baseline (or both exist with different MD5).
      result.conflicts += 1
      let chooseLocal: Bool
      switch conflictPolicy {
      case .ask:
        return .deferredConflict(
          localMtimeMs: local.mtimeMs,
          localSizeBytes: Int64(local.data.count))
      case .preferLocal:
        chooseLocal = true
      case .preferCloud:
        chooseLocal = false
      case .newestWins:
        chooseLocal = local.mtimeMs >= remote.modifiedTimeMs
      }

      if chooseLocal {
        let uploaded = try await client.uploadFile(
          name: remoteName,
          parentId: parentFolderId,
          existingFileId: remote.id,
          mimeType: mimeType,
          data: local.data,
          modifiedTimeMs: local.mtimeMs)
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: uploaded.id,
          localMd5: local.md5,
          remoteMd5: uploaded.md5Checksum ?? local.md5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: uploaded.modifiedTimeMs > 0
            ? uploaded.modifiedTimeMs : local.mtimeMs,
          lastSyncedAtMs: syncNowMs)
        result.uploaded += 1
        return .uploaded
      } else {
        if isGameRunning() {
          result.skipped += 1
          return .skipped
        }
        let data = try await client.downloadFile(fileId: remote.id)
        if isGameRunning() {
          result.skipped += 1
          return .skipped
        }
        // Back up local before overwriting with cloud version.
        _ = try Self.writeConflictBackup(of: localURL, data: local.data, timestampMs: syncNowMs)
        try Self.atomicWrite(data, to: localURL, modifiedTimeMs: remote.modifiedTimeMs)
        let localMd5 = SyncHashing.md5Hex(data)
        let actualMtimeMs = Self.fileMtimeMs(at: localURL) ?? remote.modifiedTimeMs
        baseline.files[relativePath] = SyncFileBaseline(
          driveFileId: remote.id,
          localMd5: localMd5,
          remoteMd5: remote.md5Checksum ?? localMd5,
          localMtimeMs: actualMtimeMs,
          remoteModifiedTimeMs: remote.modifiedTimeMs,
          lastSyncedAtMs: syncNowMs)
        result.downloaded += 1
        return .downloaded
      }
    }
  }

  // MARK: - Save States Sync & Index Merge

  private func syncSaveStates(
    rom: ROMEntry,
    gameKey: String,
    gameFolderId: String,
    childrenByName: [String: DriveRemoteFile],
    localStates: [SyncedSaveStateEntry],
    saveRAMDownloaded: Bool,
    saveRAMDeferred: Bool,
    saves: SaveFileManager,
    conflictPolicy: SyncConflictPolicy,
    isGameRunning: @escaping @Sendable () -> Bool,
    loadRemoteDeviceName: () async -> String?,
    baseline: inout SyncBaselineState,
    result: inout SyncResult
  ) async throws -> (uploadedAny: Bool, hasAnyStates: Bool) {
    let remoteIndexFile = childrenByName[Self.statesIndexFileName].flatMap {
      $0.isFolder ? nil : $0
    }
    var remoteStatesFolder = childrenByName[Self.statesFolderName].flatMap {
      $0.isFolder ? $0 : nil
    }

    var remoteStateFiles: [String: DriveRemoteFile] = [:]
    if let statesFolder = remoteStatesFolder {
      for item in try await client.listChildren(parentId: statesFolder.id) where !item.isFolder {
        if remoteStateFiles[item.name] == nil {
          remoteStateFiles[item.name] = item
        }
      }
    }

    var remoteEntries: [SyncedSaveStateEntry] = []
    if let remoteIndexFile {
      let data = try await client.downloadFile(fileId: remoteIndexFile.id)
      // Strict parse: if remote states_index.json is unreadable JSON, throw a per-game error
      // rather than overwriting it with a local-only index.
      remoteEntries = try Self.decodeStatesIndexStrict(data)
    } else if !remoteStateFiles.isEmpty {
      // Fallback if remote states exist without an index file yet.
      for (name, file) in remoteStateFiles where name.hasSuffix(".svs") {
        let id = String(name.dropLast(4))
        guard Self.isSafeStateId(id) else { continue }
        remoteEntries.append(
          SyncedSaveStateEntry(
            id: id,
            kind: id == "auto" || id.hasPrefix("auto") ? "auto" : "general",
            name: nil,
            locked: false,
            createdAtMs: file.modifiedTimeMs,
            modifiedAtMs: file.modifiedTimeMs,
            coreId: rom.system.deltaBuiltinCoreID ?? "unknown",
            systemId: rom.system.rawValue))
      }
    }

    var effectiveLocalStates = localStates
    var invalidatedAutoIDs = Set<String>()

    // B2 & R2-1: When a newer cloud save.srm was downloaded, invalidate EVERY stale local auto
    // state (both iOS `auto` and synced Android `kind == "auto"` states like `auto1`/`auto2`)
    // whose remote `.svs` did not also receive a newer update in this pass.
    if saveRAMDownloaded && !isGameRunning() {
      var candidateAutoIDs = Set(
        effectiveLocalStates
          .filter { Self.isAutoStateEntry($0) }
          .map(\.id))
      for knownAutoID in SaveFileManager.knownAutoStateIDs {
        let stateURL =
          knownAutoID == "auto"
          ? saves.stateURL(for: rom, slot: SaveFileManager.autoSlot)
          : saves.stateURL(for: rom, stateID: knownAutoID)
        if FileManager.default.fileExists(atPath: stateURL.path) {
          candidateAutoIDs.insert(knownAutoID)
        }
      }

      for autoID in candidateAutoIDs where Self.isSafeStateId(autoID) {
        let autoRelPath = "games/\(gameKey)/states/\(autoID).svs"
        let remoteAuto = remoteStateFiles["\(autoID).svs"]
        let remoteAutoIsNewer: Bool
        if let remoteAuto {
          if let base = baseline.files[autoRelPath] {
            remoteAutoIsNewer = !Self.isRemoteUnchanged(remoteAuto, vs: base)
          } else if let localAuto = Self.readLocalFile(
            at: saves.stateURL(for: rom, stateID: autoID))
          {
            remoteAutoIsNewer =
              remoteAuto.md5Checksum != localAuto.md5
              && remoteAuto.modifiedTimeMs > localAuto.mtimeMs
          } else {
            remoteAutoIsNewer = true
          }
        } else {
          remoteAutoIsNewer = false
        }

        if !remoteAutoIsNewer {
          invalidateLocalAutoState(id: autoID, for: rom, saves: saves)
          effectiveLocalStates.removeAll { $0.id == autoID }
          invalidatedAutoIDs.insert(autoID)
        }
      }
    }

    // B1 & R2-2 (non-destructive v1): Filter out remote entries that were deleted locally
    // (baseline exists + remote unchanged) without trashing the remote cloud files.
    let localIds = Set(effectiveLocalStates.map(\.id))
    var filteredRemoteEntries: [SyncedSaveStateEntry] = []
    var droppedAnyRemote = false
    for entry in remoteEntries where Self.isSafeStateId(entry.id) {
      let svsRelPath = "games/\(gameKey)/states/\(entry.id).svs"
      let pngRelPath = "games/\(gameKey)/states/\(entry.id).png"
      if !localIds.contains(entry.id), let base = baseline.files[svsRelPath] {
        let remoteSvs = remoteStateFiles["\(entry.id).svs"]
        let unchanged = remoteSvs.map { Self.isRemoteUnchanged($0, vs: base) } ?? true
        if unchanged {
          baseline.files.removeValue(forKey: svsRelPath)
          baseline.files.removeValue(forKey: pngRelPath)
          droppedAnyRemote = true
          continue
        }
      }
      if invalidatedAutoIDs.contains(entry.id) {
        baseline.files.removeValue(forKey: svsRelPath)
        baseline.files.removeValue(forKey: pngRelPath)
        droppedAnyRemote = true
        continue
      }
      filteredRemoteEntries.append(entry)
    }

    let merged = Self.mergeStatesIndex(local: effectiveLocalStates, remote: filteredRemoteEntries)
    if merged.isEmpty {
      if droppedAnyRemote, let remoteIndexFile {
        let emptyIndex = Data("[]".utf8)
        _ = try await client.uploadFile(
          name: Self.statesIndexFileName,
          parentId: gameFolderId,
          existingFileId: remoteIndexFile.id,
          mimeType: "application/json",
          data: emptyIndex,
          modifiedTimeMs: Self.milliseconds(from: now()))
        return (true, false)
      }
      return (false, false)
    }

    let localById = Dictionary(
      effectiveLocalStates.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let remoteById = Dictionary(remoteEntries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    let stateDir = saves.stateDirectory(for: rom)
    var uploadedAny = false
    var finalEntries: [SyncedSaveStateEntry] = []
    var downloadedAutoIDs = Set<String>()
    var deferredStateIDs = Set<String>()

    func ensureRemoteStatesFolder() async throws -> DriveRemoteFile {
      if let existing = remoteStatesFolder { return existing }
      let created = try await client.findOrCreateFolder(
        name: Self.statesFolderName, parentId: gameFolderId)
      remoteStatesFolder = created
      return created
    }

    for entry in merged {
      guard Self.isSafeStateId(entry.id) else { continue }

      let isAutoEntry = Self.isAutoStateEntry(entry)
      // While this game's battery save (`save.srm`) has a deferred conflict, defer auto-state
      // transfers in both directions so the device never pairs a local `.srm` with a cloud
      // auto-state (or uploads a stale local auto-state over the cloud).
      if saveRAMDeferred && isAutoEntry {
        deferredStateIDs.insert(entry.id)
        finalEntries.append(entry)
        result.skipped += 1
        continue
      }
      // R2-1: When cloud save.srm just won, never let a stale local auto state win a conflict
      // and get uploaded over the cloud auto state.
      let effectivePolicy: SyncConflictPolicy =
        (saveRAMDownloaded && isAutoEntry) ? .preferCloud : conflictPolicy

      let localStateURL = stateDir.appendingPathComponent("\(entry.id).state")
      let remoteSvsName = "\(entry.id).svs"
      let remoteSvs = remoteStateFiles[remoteSvsName]
      let localExists = FileManager.default.fileExists(atPath: localStateURL.path)

      var keepEntry = true
      var svsOutcome: FileSyncOutcome = .absent
      if localExists || remoteSvs != nil {
        let statesFolder = try await ensureRemoteStatesFolder()
        let svsRelPath = "games/\(gameKey)/states/\(remoteSvsName)"
        svsOutcome = try await syncSingleFile(
          relativePath: svsRelPath,
          localURL: localStateURL,
          remoteFile: remoteSvs,
          remoteName: remoteSvsName,
          parentFolderId: statesFolder.id,
          mimeType: "application/octet-stream",
          conflictPolicy: effectivePolicy,
          isGameRunning: isGameRunning,
          baseline: &baseline,
          result: &result)
        if svsOutcome == .uploaded { uploadedAny = true }
        if svsOutcome == .downloaded && isAutoEntry { downloadedAutoIDs.insert(entry.id) }
        if svsOutcome == .deletedLocally {
          keepEntry = false
        }
        if case .deferredConflict(let localMtimeMs, let localSizeBytes) = svsOutcome, let remoteSvs
        {
          deferredStateIDs.insert(entry.id)
          let remoteDevice = await loadRemoteDeviceName()
          result.pendingConflicts.append(
            SyncConflict(
              id: svsRelPath,
              gameKey: gameKey,
              gameName: rom.title,
              systemId: rom.system.rawValue,
              romID: rom.id,
              kind: .saveState,
              stateId: entry.id,
              stateLabel: Self.stateDisplayLabel(for: entry),
              localMtimeMs: localMtimeMs,
              localSizeBytes: localSizeBytes,
              remoteMtimeMs: remoteSvs.modifiedTimeMs,
              remoteSizeBytes: remoteSvs.size,
              remoteDeviceName: remoteDevice,
              remoteFileId: remoteSvs.id,
              remoteMd5: remoteSvs.md5Checksum,
              remoteParentFolderId: statesFolder.id,
              remoteGameFolderId: gameFolderId))
        }
      }

      // Defer `.png` thumbnail whenever its parent `.svs` is a deferred conflict; otherwise follow
      // the winning `.svs` direction and never emit a separate `.png` conflict prompt.
      if !svsOutcome.isDeferredConflict {
        let localPngURL = stateDir.appendingPathComponent("\(entry.id).png")
        let remotePngName = "\(entry.id).png"
        let remotePng = remoteStateFiles[remotePngName]
        let localPngExists = FileManager.default.fileExists(atPath: localPngURL.path)
        if localPngExists || remotePng != nil {
          let statesFolder = try await ensureRemoteStatesFolder()
          let pngPolicy: SyncConflictPolicy
          switch svsOutcome {
          case .uploaded:
            pngPolicy = .preferLocal
          case .downloaded:
            pngPolicy = .preferCloud
          default:
            pngPolicy = effectivePolicy == .ask ? .newestWins : effectivePolicy
          }
          let pngOutcome = try await syncSingleFile(
            relativePath: "games/\(gameKey)/states/\(remotePngName)",
            localURL: localPngURL,
            remoteFile: remotePng,
            remoteName: remotePngName,
            parentFolderId: statesFolder.id,
            mimeType: "image/png",
            conflictPolicy: pngPolicy,
            isGameRunning: isGameRunning,
            baseline: &baseline,
            result: &result)
          if pngOutcome == .uploaded { uploadedAny = true }
        }
      }

      if keepEntry {
        finalEntries.append(entry)
      }
    }

    // Secondary B2 & R2-1 guard: if save.srm was downloaded, remove any local auto state that
    // was NOT downloaded in this pass.
    if saveRAMDownloaded && !isGameRunning() {
      let staleAutoIDs =
        finalEntries
        .filter { Self.isAutoStateEntry($0) && !downloadedAutoIDs.contains($0.id) }
        .map(\.id)
      for id in staleAutoIDs {
        invalidateLocalAutoState(id: id, for: rom, saves: saves)
      }
      if !staleAutoIDs.isEmpty {
        let staleSet = Set(staleAutoIDs)
        finalEntries.removeAll { staleSet.contains($0.id) }
      }
      for knownAutoID in SaveFileManager.knownAutoStateIDs
      where !downloadedAutoIDs.contains(knownAutoID) {
        let stateURL =
          knownAutoID == "auto"
          ? saves.stateURL(for: rom, slot: SaveFileManager.autoSlot)
          : saves.stateURL(for: rom, stateID: knownAutoID)
        if FileManager.default.fileExists(atPath: stateURL.path) {
          invalidateLocalAutoState(id: knownAutoID, for: rom, saves: saves)
        }
      }
    }

    // Preserve untouched local/remote metadata entries for any state whose `.svs` is deferred.
    let localFinalEntries = Self.sortStatesIndex(
      finalEntries.compactMap { entry in
        deferredStateIDs.contains(entry.id) ? localById[entry.id] : entry
      })
    let remoteFinalEntries = Self.sortStatesIndex(
      finalEntries.compactMap { entry in
        deferredStateIDs.contains(entry.id) ? remoteById[entry.id] : entry
      })

    // Persist local `states.json` metadata when the game is not running (re-check B6 right before
    // write).
    if !isGameRunning() {
      let presentLocally = localFinalEntries.filter { entry in
        Self.isSafeStateId(entry.id)
          && FileManager.default.fileExists(
            atPath: stateDir.appendingPathComponent("\(entry.id).state").path)
      }
      let localIndexURL = stateDir.appendingPathComponent(Self.localStatesIndexFileName)
      if !presentLocally.isEmpty || FileManager.default.fileExists(atPath: localIndexURL.path) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let localIndexData = try encoder.encode(presentLocally)
        if !isGameRunning(), (try? Data(contentsOf: localIndexURL)) != localIndexData {
          try Self.atomicWrite(localIndexData, to: localIndexURL)
        }
      }
    }

    // S1: Compare decoded remote index semantically against `remoteFinalEntries` (not raw JSON
    // MD5) so pretty-printed Android indexes and compact iOS indexes never ping-pong re-uploads.
    let hasNonDeferredStates = finalEntries.contains { !deferredStateIDs.contains($0.id) }
    let normalizedRemote = Self.mergeStatesIndex(local: [], remote: remoteEntries)
    if (remoteIndexFile == nil && hasNonDeferredStates)
      || (remoteIndexFile != nil && normalizedRemote != remoteFinalEntries)
    {
      let indexEncoder = JSONEncoder()
      indexEncoder.outputFormatting = [.sortedKeys]
      let mergedData = try indexEncoder.encode(remoteFinalEntries)
      _ = try await client.uploadFile(
        name: Self.statesIndexFileName,
        parentId: gameFolderId,
        existingFileId: remoteIndexFile?.id,
        mimeType: "application/json",
        data: mergedData,
        modifiedTimeMs: Self.milliseconds(from: now()))
      uploadedAny = true
    }

    return (uploadedAny, hasNonDeferredStates)
  }

  // MARK: - Deferred Conflict Resolution

  private func performResolveConflict(
    _ conflict: SyncConflict,
    choice: SyncConflictChoice,
    roms: [ROMEntry],
    saves: SaveFileManager,
    deviceName: String,
    isGameRunning: @escaping @Sendable (ROMEntry) -> Bool
  ) async throws {
    guard
      let rom = roms.first(where: { $0.id == conflict.romID })
        ?? roms.first(where: { SyncGameKey.gameKey(for: $0) == conflict.gameKey })
    else {
      throw GoogleDriveSyncError.io(L10n.tr(.syncDetailGameMissingFormat, conflict.gameName))
    }

    if choice == .useCloud && isGameRunning(rom) {
      throw GoogleDriveSyncError.gameRunning(rom.title)
    }

    var baseline = loadBaselineState()
    let syncNowMs = Self.milliseconds(from: now())

    let gameFolderId = try await resolveGameFolderId(for: conflict, baseline: &baseline)
    let gameChildren = try await client.listChildren(parentId: gameFolderId)
    var gameChildrenByName: [String: DriveRemoteFile] = [:]
    for child in gameChildren {
      if gameChildrenByName[child.name] == nil {
        gameChildrenByName[child.name] = child
      }
    }

    switch conflict.kind {
    case .batterySave:
      let currentRemote = gameChildrenByName[Self.saveFileName].flatMap { $0.isFolder ? nil : $0 }
      try Self.verifyRemoteStillMatchesConflict(currentRemote, conflict: conflict)

      let localSaveURL = saves.saveRAMURL(for: rom)
      switch choice {
      case .keepLocal:
        guard let local = Self.readLocalFile(at: localSaveURL) else {
          throw GoogleDriveSyncError.io(L10n.tr(.syncDetailLocalBatteryMissing))
        }
        try Task.checkCancellation()
        let uploaded = try await client.uploadFile(
          name: Self.saveFileName,
          parentId: gameFolderId,
          existingFileId: currentRemote?.id ?? conflict.remoteFileId,
          mimeType: "application/octet-stream",
          data: local.data,
          modifiedTimeMs: local.mtimeMs)
        baseline.files[conflict.id] = SyncFileBaseline(
          driveFileId: uploaded.id,
          localMd5: local.md5,
          remoteMd5: uploaded.md5Checksum ?? local.md5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: uploaded.modifiedTimeMs > 0
            ? uploaded.modifiedTimeMs : local.mtimeMs,
          lastSyncedAtMs: syncNowMs)
        // Drop any remote auto-state paired with the rejected cloud SRAM (when local did not
        // modify that same state ID) so the next sync cannot silently download it and undo
        // "Keep This Device" via auto-resume.
        try await discardRejectedCloudAutoStates(
          rom: rom,
          gameKey: conflict.gameKey,
          gameFolderId: gameFolderId,
          gameChildrenByName: gameChildrenByName,
          saves: saves,
          syncNowMs: syncNowMs,
          isGameRunning: isGameRunning,
          baseline: &baseline)
        try Task.checkCancellation()
        let existingMeta = gameChildrenByName[Self.metaFileName].flatMap { $0.isFolder ? nil : $0 }
        try await uploadGameMetadata(
          rom: rom,
          gameKey: conflict.gameKey,
          gameFolderId: gameFolderId,
          existingMetaId: existingMeta?.id,
          deviceName: deviceName)
        try Task.checkCancellation()
        baseline.lastSyncedAtMs = syncNowMs
        try saveBaselineState(baseline)

      case .useCloud:
        let targetRemoteId = currentRemote?.id ?? conflict.remoteFileId
        let targetRemoteMtimeMs = currentRemote?.modifiedTimeMs ?? conflict.remoteMtimeMs
        let targetRemoteMd5 = currentRemote?.md5Checksum ?? conflict.remoteMd5
        let cloudData = try await client.downloadFile(fileId: targetRemoteId)
        try Task.checkCancellation()
        // Re-check running-game safety right before touching local storage (no TOCTOU).
        if isGameRunning(rom) {
          throw GoogleDriveSyncError.gameRunning(rom.title)
        }
        if let localData = try? Data(contentsOf: localSaveURL) {
          _ = try Self.writeConflictBackup(
            of: localSaveURL, data: localData, timestampMs: syncNowMs)
        }
        try Self.atomicWrite(cloudData, to: localSaveURL, modifiedTimeMs: targetRemoteMtimeMs)
        // Invalidate stale local auto-states (both iOS `auto` and synced Android `auto1`/`auto2`)
        // with conflict backups so auto-resume never rolls back the downloaded cloud SRAM.
        invalidateAllLocalAutoStates(for: rom, saves: saves, backupTimestampMs: syncNowMs)
        let localMd5 = SyncHashing.md5Hex(cloudData)
        let actualMtimeMs = Self.fileMtimeMs(at: localSaveURL) ?? targetRemoteMtimeMs
        baseline.files[conflict.id] = SyncFileBaseline(
          driveFileId: targetRemoteId,
          localMd5: localMd5,
          remoteMd5: targetRemoteMd5 ?? localMd5,
          localMtimeMs: actualMtimeMs,
          remoteModifiedTimeMs: targetRemoteMtimeMs,
          lastSyncedAtMs: syncNowMs)
        try Task.checkCancellation()
        baseline.lastSyncedAtMs = syncNowMs
        try saveBaselineState(baseline)
      }

    case .saveState:
      guard let stateId = conflict.stateId, Self.isSafeStateId(stateId) else {
        throw GoogleDriveSyncError.io(L10n.tr(.syncDetailInvalidStateId))
      }
      let statesFolderId: String
      if let parent = conflict.remoteParentFolderId, !parent.isEmpty {
        statesFolderId = parent
      } else if let existing = gameChildrenByName[Self.statesFolderName], existing.isFolder {
        statesFolderId = existing.id
      } else {
        statesFolderId = try await client.findOrCreateFolder(
          name: Self.statesFolderName, parentId: gameFolderId
        ).id
      }

      var remoteStateFiles: [String: DriveRemoteFile] = [:]
      for item in try await client.listChildren(parentId: statesFolderId) where !item.isFolder {
        if remoteStateFiles[item.name] == nil {
          remoteStateFiles[item.name] = item
        }
      }

      let stateDir = saves.stateDirectory(for: rom)
      let localStateURL = stateDir.appendingPathComponent("\(stateId).state")
      let localPngURL = stateDir.appendingPathComponent("\(stateId).png")
      let remoteSvsName = "\(stateId).svs"
      let remotePngName = "\(stateId).png"
      let pngRelPath = "games/\(conflict.gameKey)/states/\(remotePngName)"
      let remoteIndexFile = gameChildrenByName[Self.statesIndexFileName].flatMap {
        $0.isFolder ? nil : $0
      }
      let currentRemoteSvs = remoteStateFiles[remoteSvsName]
      try Self.verifyRemoteStillMatchesConflict(currentRemoteSvs, conflict: conflict)

      switch choice {
      case .keepLocal:
        guard let local = Self.readLocalFile(at: localStateURL) else {
          throw GoogleDriveSyncError.io(L10n.tr(.syncDetailLocalStateMissing))
        }
        // Collect local metadata BEFORE updating baseline so local mtime changes are reflected.
        let localStates = collectLocalStates(
          for: rom, gameKey: conflict.gameKey, saves: saves, baseline: baseline)
        let localEntry =
          localStates.first(where: { $0.id == stateId })
          ?? SyncedSaveStateEntry(
            id: stateId,
            kind: stateId == "auto" || stateId.hasPrefix("auto") ? "auto" : "general",
            name: conflict.stateLabel,
            locked: false,
            createdAtMs: local.mtimeMs,
            modifiedAtMs: local.mtimeMs,
            coreId: rom.system.deltaBuiltinCoreID ?? "unknown",
            systemId: rom.system.rawValue)

        let uploadedSvs = try await client.uploadFile(
          name: remoteSvsName,
          parentId: statesFolderId,
          existingFileId: currentRemoteSvs?.id ?? conflict.remoteFileId,
          mimeType: "application/octet-stream",
          data: local.data,
          modifiedTimeMs: local.mtimeMs)
        baseline.files[conflict.id] = SyncFileBaseline(
          driveFileId: uploadedSvs.id,
          localMd5: local.md5,
          remoteMd5: uploadedSvs.md5Checksum ?? local.md5,
          localMtimeMs: local.mtimeMs,
          remoteModifiedTimeMs: uploadedSvs.modifiedTimeMs > 0
            ? uploadedSvs.modifiedTimeMs : local.mtimeMs,
          lastSyncedAtMs: syncNowMs)

        // Upload associated `.png` thumbnail if present locally.
        if let localPng = Self.readLocalFile(at: localPngURL) {
          let uploadedPng = try await client.uploadFile(
            name: remotePngName,
            parentId: statesFolderId,
            existingFileId: remoteStateFiles[remotePngName]?.id,
            mimeType: "image/png",
            data: localPng.data,
            modifiedTimeMs: localPng.mtimeMs)
          baseline.files[pngRelPath] = SyncFileBaseline(
            driveFileId: uploadedPng.id,
            localMd5: localPng.md5,
            remoteMd5: uploadedPng.md5Checksum ?? localPng.md5,
            localMtimeMs: localPng.mtimeMs,
            remoteModifiedTimeMs: uploadedPng.modifiedTimeMs > 0
              ? uploadedPng.modifiedTimeMs : localPng.mtimeMs,
            lastSyncedAtMs: syncNowMs)
        } else if let remotePng = remoteStateFiles[remotePngName] {
          // Local has no screenshot; record remote baseline so next sync treats it as absent
          // locally rather than re-downloading a mismatched thumbnail.
          let remotePngMd5 = remotePng.md5Checksum ?? ""
          baseline.files[pngRelPath] = SyncFileBaseline(
            driveFileId: remotePng.id,
            localMd5: remotePngMd5,
            remoteMd5: remotePngMd5,
            localMtimeMs: remotePng.modifiedTimeMs,
            remoteModifiedTimeMs: remotePng.modifiedTimeMs,
            lastSyncedAtMs: syncNowMs)
        }

        // Update remote `states_index.json` with the chosen local entry.
        var remoteEntries: [SyncedSaveStateEntry] = []
        if let remoteIndexFile {
          let data = try await client.downloadFile(fileId: remoteIndexFile.id)
          remoteEntries = try Self.decodeStatesIndexStrict(data)
        }
        remoteEntries.removeAll { $0.id == stateId }
        remoteEntries.append(localEntry)
        let sortedRemote = Self.sortStatesIndex(remoteEntries)
        let indexEncoder = JSONEncoder()
        indexEncoder.outputFormatting = [.sortedKeys]
        let mergedData = try indexEncoder.encode(sortedRemote)
        _ = try await client.uploadFile(
          name: Self.statesIndexFileName,
          parentId: gameFolderId,
          existingFileId: remoteIndexFile?.id,
          mimeType: "application/json",
          data: mergedData,
          modifiedTimeMs: syncNowMs)

        // Keep local `states.json` aligned with the uploaded entry when not running.
        try Task.checkCancellation()
        if !isGameRunning(rom) {
          let localIndexURL = stateDir.appendingPathComponent(Self.localStatesIndexFileName)
          var updatedLocal = localStates.filter { $0.id != stateId }
          updatedLocal.append(localEntry)
          let prettyEncoder = JSONEncoder()
          prettyEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
          let localIndexData = try prettyEncoder.encode(Self.sortStatesIndex(updatedLocal))
          if !isGameRunning(rom) {
            try Self.atomicWrite(localIndexData, to: localIndexURL)
          }
        }

        try Task.checkCancellation()
        let existingMeta = gameChildrenByName[Self.metaFileName].flatMap { $0.isFolder ? nil : $0 }
        try await uploadGameMetadata(
          rom: rom,
          gameKey: conflict.gameKey,
          gameFolderId: gameFolderId,
          existingMetaId: existingMeta?.id,
          deviceName: deviceName)
        try Task.checkCancellation()
        baseline.lastSyncedAtMs = syncNowMs
        try saveBaselineState(baseline)

      case .useCloud:
        let freshRemoteSvs = remoteStateFiles[remoteSvsName]
        let targetRemoteId = freshRemoteSvs?.id ?? conflict.remoteFileId
        let targetRemoteMtimeMs = freshRemoteSvs?.modifiedTimeMs ?? conflict.remoteMtimeMs
        let targetRemoteMd5 = freshRemoteSvs?.md5Checksum ?? conflict.remoteMd5
        let cloudSvsData = try await client.downloadFile(fileId: targetRemoteId)
        let remotePng = remoteStateFiles[remotePngName]
        let cloudPngData: Data? =
          if let remotePng {
            try await client.downloadFile(fileId: remotePng.id)
          } else {
            nil
          }
        var remoteEntry: SyncedSaveStateEntry?
        if let remoteIndexFile,
          let indexData = try? await client.downloadFile(fileId: remoteIndexFile.id)
        {
          remoteEntry = Self.decodeStatesIndex(indexData).first { $0.id == stateId }
        }

        try Task.checkCancellation()
        // Re-check running-game safety right before touching local storage (no TOCTOU).
        if isGameRunning(rom) {
          throw GoogleDriveSyncError.gameRunning(rom.title)
        }

        if let localData = try? Data(contentsOf: localStateURL) {
          _ = try Self.writeConflictBackup(
            of: localStateURL, data: localData, timestampMs: syncNowMs)
        }
        try Self.atomicWrite(
          cloudSvsData, to: localStateURL, modifiedTimeMs: targetRemoteMtimeMs)
        let svsLocalMd5 = SyncHashing.md5Hex(cloudSvsData)
        let svsActualMtimeMs = Self.fileMtimeMs(at: localStateURL) ?? targetRemoteMtimeMs
        baseline.files[conflict.id] = SyncFileBaseline(
          driveFileId: targetRemoteId,
          localMd5: svsLocalMd5,
          remoteMd5: targetRemoteMd5 ?? svsLocalMd5,
          localMtimeMs: svsActualMtimeMs,
          remoteModifiedTimeMs: targetRemoteMtimeMs,
          lastSyncedAtMs: syncNowMs)

        if let remotePng, let cloudPngData {
          try Self.atomicWrite(
            cloudPngData, to: localPngURL, modifiedTimeMs: remotePng.modifiedTimeMs)
          let pngLocalMd5 = SyncHashing.md5Hex(cloudPngData)
          let pngActualMtimeMs = Self.fileMtimeMs(at: localPngURL) ?? remotePng.modifiedTimeMs
          baseline.files[pngRelPath] = SyncFileBaseline(
            driveFileId: remotePng.id,
            localMd5: pngLocalMd5,
            remoteMd5: remotePng.md5Checksum ?? pngLocalMd5,
            localMtimeMs: pngActualMtimeMs,
            remoteModifiedTimeMs: remotePng.modifiedTimeMs,
            lastSyncedAtMs: syncNowMs)
        } else {
          try? FileManager.default.removeItem(at: localPngURL)
          baseline.files.removeValue(forKey: pngRelPath)
        }

        // Update local `states.json` with the remote entry so metadata stays in sync.
        let resolvedEntry: SyncedSaveStateEntry
        if let remoteEntry {
          resolvedEntry = remoteEntry
        } else {
          let header = (try? SaveStateContainer.decode(cloudSvsData))?.0
          resolvedEntry = SyncedSaveStateEntry(
            id: stateId,
            kind: stateId == "auto" || stateId.hasPrefix("auto") ? "auto" : "general",
            name: conflict.stateLabel,
            locked: false,
            createdAtMs: header.map { Self.milliseconds(from: $0.createdAt) }
              ?? targetRemoteMtimeMs,
            modifiedAtMs: targetRemoteMtimeMs,
            coreId: header?.coreID ?? rom.system.deltaBuiltinCoreID ?? "unknown",
            systemId: header?.systemID ?? rom.system.rawValue)
        }
        let localIndexURL = stateDir.appendingPathComponent(Self.localStatesIndexFileName)
        var localEntries = collectLocalStates(
          for: rom, gameKey: conflict.gameKey, saves: saves, baseline: baseline)
        localEntries.removeAll { $0.id == stateId }
        localEntries.append(resolvedEntry)
        let prettyEncoder = JSONEncoder()
        prettyEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let localIndexData = try prettyEncoder.encode(Self.sortStatesIndex(localEntries))
        if !isGameRunning(rom) {
          try Self.atomicWrite(localIndexData, to: localIndexURL)
        }

        try Task.checkCancellation()
        baseline.lastSyncedAtMs = syncNowMs
        try saveBaselineState(baseline)
      }
    }
  }

  /// Drops remote `kind == "auto"` entries that changed alongside a rejected cloud `save.srm` (when
  /// local has no modified counterpart for that same state ID) so the next sync cannot silently
  /// download a cloud auto-state that rolls back the user's kept battery save.
  private func discardRejectedCloudAutoStates(
    rom: ROMEntry,
    gameKey: String,
    gameFolderId: String,
    gameChildrenByName: [String: DriveRemoteFile],
    saves: SaveFileManager,
    syncNowMs: Int64,
    isGameRunning: @escaping @Sendable (ROMEntry) -> Bool,
    baseline: inout SyncBaselineState
  ) async throws {
    let remoteIndexFile = gameChildrenByName[Self.statesIndexFileName].flatMap {
      $0.isFolder ? nil : $0
    }
    let remoteStatesFolder = gameChildrenByName[Self.statesFolderName].flatMap {
      $0.isFolder ? $0 : nil
    }
    guard remoteIndexFile != nil || remoteStatesFolder != nil else { return }

    var remoteStateFiles: [String: DriveRemoteFile] = [:]
    if let remoteStatesFolder {
      for item in try await client.listChildren(parentId: remoteStatesFolder.id)
      where !item.isFolder {
        if remoteStateFiles[item.name] == nil {
          remoteStateFiles[item.name] = item
        }
      }
    }

    var remoteEntries: [SyncedSaveStateEntry] = []
    if let remoteIndexFile {
      let data = try await client.downloadFile(fileId: remoteIndexFile.id)
      remoteEntries = try Self.decodeStatesIndexStrict(data)
    } else if !remoteStateFiles.isEmpty {
      for (name, file) in remoteStateFiles where name.hasSuffix(".svs") {
        let id = String(name.dropLast(4))
        guard Self.isSafeStateId(id) else { continue }
        remoteEntries.append(
          SyncedSaveStateEntry(
            id: id,
            kind: id == "auto" || id.hasPrefix("auto") ? "auto" : "general",
            name: nil,
            locked: false,
            createdAtMs: file.modifiedTimeMs,
            modifiedAtMs: file.modifiedTimeMs,
            coreId: rom.system.deltaBuiltinCoreID ?? "unknown",
            systemId: rom.system.rawValue))
      }
    }

    var keptRemoteEntries: [SyncedSaveStateEntry] = []
    var droppedAny = false
    for entry in remoteEntries where Self.isSafeStateId(entry.id) {
      let isAutoEntry = Self.isAutoStateEntry(entry)
      guard isAutoEntry else {
        keptRemoteEntries.append(entry)
        continue
      }

      let svsRelPath = "games/\(gameKey)/states/\(entry.id).svs"
      let pngRelPath = "games/\(gameKey)/states/\(entry.id).png"
      let remoteSvs = remoteStateFiles["\(entry.id).svs"]
      let remoteChanged: Bool
      if let remoteSvs {
        if let base = baseline.files[svsRelPath] {
          remoteChanged = !Self.isRemoteUnchanged(remoteSvs, vs: base)
        } else {
          remoteChanged = true
        }
      } else {
        remoteChanged = false
      }

      guard remoteChanged else {
        keptRemoteEntries.append(entry)
        continue
      }

      let localURL = saves.stateURL(for: rom, stateID: entry.id)
      let localSnap = Self.readLocalFile(at: localURL)
      let localModified: Bool
      if let localSnap {
        if let base = baseline.files[svsRelPath] {
          localModified = localSnap.md5 != base.localMd5
        } else {
          localModified = localSnap.md5 != remoteSvs?.md5Checksum
        }
      } else {
        localModified = false
      }

      if localModified {
        // Both sides modified this auto-state: preserve it so the next sync prompts explicitly
        // rather than silently overwriting either side.
        keptRemoteEntries.append(entry)
        continue
      }

      // Remote auto-state was updated alongside the rejected cloud SRAM while local did not
      // modify it: drop from remote index & baseline and clear any stale local copy.
      try Task.checkCancellation()
      droppedAny = true
      baseline.files.removeValue(forKey: svsRelPath)
      baseline.files.removeValue(forKey: pngRelPath)
      if localSnap != nil && !isGameRunning(rom) {
        invalidateLocalAutoState(id: entry.id, for: rom, saves: saves)
      }
    }

    if droppedAny {
      try Task.checkCancellation()
      let indexEncoder = JSONEncoder()
      indexEncoder.outputFormatting = [.sortedKeys]
      let updatedIndexData = try indexEncoder.encode(Self.sortStatesIndex(keptRemoteEntries))
      _ = try await client.uploadFile(
        name: Self.statesIndexFileName,
        parentId: gameFolderId,
        existingFileId: remoteIndexFile?.id,
        mimeType: "application/json",
        data: updatedIndexData,
        modifiedTimeMs: syncNowMs)
    }
  }

  private func resolveGameFolderId(
    for conflict: SyncConflict,
    baseline: inout SyncBaselineState
  ) async throws -> String {
    if let id = conflict.remoteGameFolderId, !id.isEmpty {
      return id
    }
    if conflict.kind == .batterySave, let id = conflict.remoteParentFolderId, !id.isEmpty {
      return id
    }
    let gamesFolderId: String
    if let existing = baseline.gamesFolderId, !existing.isEmpty {
      gamesFolderId = existing
    } else {
      let rootFolder = try await client.findOrCreateFolder(
        name: Self.rootFolderName, parentId: "root")
      let gamesFolder = try await client.findOrCreateFolder(
        name: Self.gamesFolderName, parentId: rootFolder.id)
      baseline.rootFolderId = rootFolder.id
      baseline.gamesFolderId = gamesFolder.id
      gamesFolderId = gamesFolder.id
    }
    return try await client.findOrCreateFolder(name: conflict.gameKey, parentId: gamesFolderId).id
  }

  /// Ensures the remote Drive file still matches the exact version captured when the conflict was
  /// detected, preventing `.keepLocal` from silently overwriting an unseen cloud update (or
  /// `.useCloud` from silently applying a version different from what the user reviewed).
  private static func verifyRemoteStillMatchesConflict(
    _ currentRemote: DriveRemoteFile?,
    conflict: SyncConflict
  ) throws {
    guard let currentRemote else {
      throw GoogleDriveSyncError.staleConflict
    }
    if currentRemote.id != conflict.remoteFileId {
      throw GoogleDriveSyncError.staleConflict
    }
    if let expectedMd5 = conflict.remoteMd5, let currentMd5 = currentRemote.md5Checksum {
      if currentMd5 != expectedMd5 {
        throw GoogleDriveSyncError.staleConflict
      }
    } else if currentRemote.modifiedTimeMs != conflict.remoteMtimeMs {
      throw GoogleDriveSyncError.staleConflict
    }
  }

  private static func stateDisplayLabel(for entry: SyncedSaveStateEntry) -> String {
    let trimmedName = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if entry.id == "auto", trimmedName == nil || trimmedName == "" || trimmedName == "Auto Save" {
      return L10n.tr(.autoSave)
    }
    if entry.id.hasPrefix("slot"), let num = Int(entry.id.dropFirst(4)),
      trimmedName == nil || trimmedName == "" || trimmedName == "Slot \(num)"
    {
      return L10n.tr(.slotFormat, num)
    }
    if let name = trimmedName, !name.isEmpty {
      return name
    }
    if Self.isAutoStateEntry(entry) { return L10n.tr(.autoSaveWithIdFormat, entry.id) }
    if entry.kind == "quick" { return L10n.tr(.quickSave) }
    return entry.id
  }

  private static func sortStatesIndex(_ entries: [SyncedSaveStateEntry]) -> [SyncedSaveStateEntry] {
    entries.sorted { lhs, rhs in
      if lhs.modifiedAtMs != rhs.modifiedAtMs { return lhs.modifiedAtMs > rhs.modifiedAtMs }
      return lhs.id < rhs.id
    }
  }

  /// Collects local save state metadata from `<stateDirectory>/states.json` plus any standard iOS
  /// `SaveFileManager` slots (`auto`, `slot1`..`slot4`) present on disk.
  private func collectLocalStates(
    for rom: ROMEntry,
    gameKey: String,
    saves: SaveFileManager,
    baseline: SyncBaselineState
  ) -> [SyncedSaveStateEntry] {
    let fm = FileManager.default
    let stateDir = saves.stateDirectory(for: rom)
    var byId: [String: SyncedSaveStateEntry] = [:]

    func localFileChangedSinceBaseline(id: String, url: URL) -> Bool {
      let relPath = "games/\(gameKey)/states/\(id).svs"
      guard let base = baseline.files[relPath],
        let data = try? Data(contentsOf: url)
      else { return true }
      return SyncHashing.md5Hex(data) != base.localMd5
    }

    let localIndexURL = stateDir.appendingPathComponent(Self.localStatesIndexFileName)
    if let data = try? Data(contentsOf: localIndexURL) {
      for var entry in Self.decodeStatesIndex(data) where Self.isSafeStateId(entry.id) {
        let stateURL = stateDir.appendingPathComponent("\(entry.id).state")
        guard fm.fileExists(atPath: stateURL.path) else { continue }
        // S2: Only raise modifiedAtMs to file mtime if the state bytes actually changed locally
        // since the last sync baseline (prevents download mtime skew causing redundant index
        // writes).
        if localFileChangedSinceBaseline(id: entry.id, url: stateURL),
          let mtimeMs = Self.fileMtimeMs(at: stateURL), mtimeMs > entry.modifiedAtMs
        {
          entry.modifiedAtMs = mtimeMs
        }
        byId[entry.id] = entry
      }
    }

    // Discover standard iOS slots (`auto`, `slot1`..`slot4`) written directly by SaveFileManager.
    let standardSlots = [SaveFileManager.autoSlot] + Array(SaveFileManager.quickSlots)
    for slot in standardSlots {
      let id = slot == SaveFileManager.autoSlot ? "auto" : "slot\(slot)"
      let url = saves.stateURL(for: rom, slot: slot)
      guard fm.fileExists(atPath: url.path) else { continue }
      let mtimeMs = Self.fileMtimeMs(at: url) ?? Self.milliseconds(from: now())
      if var existing = byId[id] {
        if localFileChangedSinceBaseline(id: id, url: url), mtimeMs > existing.modifiedAtMs {
          existing.modifiedAtMs = mtimeMs
          byId[id] = existing
        }
        continue
      }
      let header = (try? Data(contentsOf: url)).flatMap { try? SaveStateContainer.decode($0).0 }
      let createdMs =
        header.map { Self.milliseconds(from: $0.createdAt) } ?? mtimeMs
      byId[id] = SyncedSaveStateEntry(
        id: id,
        kind: slot == SaveFileManager.autoSlot ? "auto" : "general",
        name: slot == SaveFileManager.autoSlot ? "Auto Save" : "Slot \(slot)",
        locked: false,
        createdAtMs: createdMs,
        modifiedAtMs: mtimeMs,
        coreId: header?.coreID ?? rom.system.deltaBuiltinCoreID ?? "unknown",
        systemId: header?.systemID ?? rom.system.rawValue)
    }

    return byId.values.sorted { lhs, rhs in
      if lhs.modifiedAtMs != rhs.modifiedAtMs { return lhs.modifiedAtMs > rhs.modifiedAtMs }
      return lhs.id < rhs.id
    }
  }

  // MARK: - Pure Helpers (Public for Unit Tests)

  /// Returns `true` when `entry` represents an auto-save state across iOS (`auto`) and Android
  /// (`auto1`, `auto2`, or any entry tagged `kind == "auto"`).
  public static func isAutoStateEntry(_ entry: SyncedSaveStateEntry) -> Bool {
    entry.kind == "auto" || SaveFileManager.knownAutoStateIDs.contains(entry.id)
  }

  /// Returns `true` when `remote` matches the last-synced `base` version.
  ///
  /// Uses MD5 when available; otherwise requires positive timestamps on both sides so non-MD5
  /// WebDAV servers omitting `getlastmodified` (`0 == 0`) do not falsely skip remote updates.
  public static func isRemoteUnchanged(_ remote: DriveRemoteFile, vs base: SyncFileBaseline)
    -> Bool
  {
    if let remoteMd5 = remote.md5Checksum, !remoteMd5.isEmpty {
      return remoteMd5.caseInsensitiveCompare(base.remoteMd5) == .orderedSame
    }
    return remote.modifiedTimeMs > 0
      && base.remoteModifiedTimeMs > 0
      && remote.modifiedTimeMs == base.remoteModifiedTimeMs
  }

  /// Merges local and remote `states_index.json` arrays by `id`; newer `modifiedAtMs` wins.
  public static func mergeStatesIndex(
    local: [SyncedSaveStateEntry],
    remote: [SyncedSaveStateEntry]
  ) -> [SyncedSaveStateEntry] {
    var merged: [String: SyncedSaveStateEntry] = [:]
    for entry in local where isSafeStateId(entry.id) {
      if let existing = merged[entry.id] {
        if entry.modifiedAtMs > existing.modifiedAtMs {
          merged[entry.id] = entry
        }
      } else {
        merged[entry.id] = entry
      }
    }
    for entry in remote where isSafeStateId(entry.id) {
      if let existing = merged[entry.id] {
        if entry.modifiedAtMs > existing.modifiedAtMs {
          merged[entry.id] = entry
        }
      } else {
        merged[entry.id] = entry
      }
    }
    return merged.values.sorted { lhs, rhs in
      if lhs.modifiedAtMs != rhs.modifiedAtMs { return lhs.modifiedAtMs > rhs.modifiedAtMs }
      return lhs.id < rhs.id
    }
  }

  /// Lenient decode used for local `states.json` reads and tests.
  public static func decodeStatesIndex(_ data: Data) -> [SyncedSaveStateEntry] {
    (try? decodeStatesIndexStrict(data)) ?? []
  }

  /// Decodes either a top-level JSON array `[SyncedSaveStateEntry]` (spec format) or a wrapped
  /// `{ "entries": [...] }` object, skipping individual malformed elements while throwing if the
  /// top-level document itself is corrupt JSON.
  public static func decodeStatesIndexStrict(_ data: Data) throws -> [SyncedSaveStateEntry] {
    let rawObject: Any
    do {
      rawObject = try JSONSerialization.jsonObject(with: data)
    } catch {
      throw GoogleDriveSyncError.badResponse(
        L10n.tr(.syncDetailCorruptStatesIndexFormat, error.localizedDescription))
    }
    let rawArray: [Any]
    if let arr = rawObject as? [Any] {
      rawArray = arr
    } else if let dict = rawObject as? [String: Any], let arr = dict["entries"] as? [Any] {
      rawArray = arr
    } else {
      throw GoogleDriveSyncError.badResponse(L10n.tr(.syncDetailStatesIndexNotArray))
    }
    let decoder = JSONDecoder()
    var entries: [SyncedSaveStateEntry] = []
    for element in rawArray {
      guard JSONSerialization.isValidJSONObject(element),
        let elementData = try? JSONSerialization.data(withJSONObject: element),
        let decoded = try? decoder.decode(SyncedSaveStateEntry.self, from: elementData)
      else { continue }
      entries.append(decoded)
    }
    return entries
  }

  /// Strict allowlist `^[A-Za-z0-9_-]{1,128}$` preventing path traversal, leading dots, colons,
  /// whitespace, and control characters in remote state IDs.
  public static func isSafeStateId(_ id: String) -> Bool {
    guard !id.isEmpty, id.count <= 128 else { return false }
    for scalar in id.unicodeScalars {
      let ok =
        (scalar.value >= 0x30 && scalar.value <= 0x39)  // 0-9
        || (scalar.value >= 0x41 && scalar.value <= 0x5A)  // A-Z
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)  // a-z
        || scalar == "_" || scalar == "-"
      if !ok { return false }
    }
    return true
  }

  /// Writes `data` atomically via a sibling `.tmp` file and `replaceItemAt` / `moveItem`.
  public static func atomicWrite(_ data: Data, to targetURL: URL, modifiedTimeMs: Int64? = nil)
    throws
  {
    let fm = FileManager.default
    let dir = targetURL.deletingLastPathComponent()
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let tmpURL = dir.appendingPathComponent(
      ".\(targetURL.lastPathComponent).tmp.\(UUID().uuidString)")
    do {
      try data.write(to: tmpURL, options: .withoutOverwriting)
      if fm.fileExists(atPath: targetURL.path) {
        _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
      } else {
        try fm.moveItem(at: tmpURL, to: targetURL)
      }
      if let modifiedTimeMs, modifiedTimeMs > 0 {
        let modDate = Date(timeIntervalSince1970: Double(modifiedTimeMs) / 1000.0)
        try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: targetURL.path)
      }
    } catch {
      try? fm.removeItem(at: tmpURL)
      throw GoogleDriveSyncError.io(error.localizedDescription)
    }
  }

  /// Saves a collision-safe local conflict backup as `<file>.conflict-<ts>-<id>.bak` before
  /// overwriting a local file.
  @discardableResult
  public static func writeConflictBackup(of localURL: URL, data: Data, timestampMs: Int64) throws
    -> URL
  {
    let unique = UUID().uuidString.prefix(8).lowercased()
    let backupURL = localURL.deletingLastPathComponent()
      .appendingPathComponent("\(localURL.lastPathComponent).conflict-\(timestampMs)-\(unique).bak")
    try atomicWrite(data, to: backupURL)
    return backupURL
  }

  private struct LocalFileSnapshot {
    var data: Data
    var md5: String
    var mtimeMs: Int64
  }

  private static func readLocalFile(at url: URL) -> LocalFileSnapshot? {
    guard FileManager.default.fileExists(atPath: url.path),
      let data = try? Data(contentsOf: url)
    else { return nil }
    let mtimeMs = fileMtimeMs(at: url) ?? milliseconds(from: Date())
    return LocalFileSnapshot(data: data, md5: SyncHashing.md5Hex(data), mtimeMs: mtimeMs)
  }

  private static func fileMtimeMs(at url: URL) -> Int64? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      let date = attrs[.modificationDate] as? Date
    else { return nil }
    return milliseconds(from: date)
  }

  private static func milliseconds(from date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000.0).rounded())
  }
}
