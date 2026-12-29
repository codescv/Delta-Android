// Copyright 2026 Google LLC

import Foundation

public enum SaveTransferError: LocalizedError, Equatable {
  case gameRunning
  case emptyFile
  case tooLarge(Int)
  case zipArchive
  case noSaveYet
  case verificationFailed
  case invalidState(String)
  case wrongSystem(expected: String, found: String)
  case wrongCore(expected: String, found: String)
  case invalidSlot

  public var errorDescription: String? {
    switch self {
    case .gameRunning:
      return L10n.tr(.saveErrGameRunning)
    case .emptyFile:
      return L10n.tr(.saveErrEmptyFile)
    case .tooLarge(let size):
      return L10n.tr(.saveErrTooLargeFormat, size)
    case .zipArchive:
      return L10n.tr(.saveErrZipArchive)
    case .noSaveYet:
      return L10n.tr(.saveErrNoSaveYet)
    case .verificationFailed:
      return L10n.tr(.saveErrVerificationFailed)
    case .invalidState(let why):
      return L10n.tr(.saveErrInvalidStateFormat, why)
    case .wrongSystem(let expected, let found):
      return L10n.tr(.saveErrWrongSystemFormat, found, expected)
    case .wrongCore(let expected, let found):
      return L10n.tr(.saveErrWrongCoreFormat, found, expected)
    case .invalidSlot:
      return L10n.tr(.saveErrInvalidSlot)
    }
  }
}

public struct SaveStateHeader: Equatable, Sendable {
  public var coreID: String
  public var systemID: String
  public var romCRC: UInt32
  public var createdAt: Date

  public init(coreID: String, systemID: String, romCRC: UInt32, createdAt: Date) {
    self.coreID = coreID
    self.systemID = systemID
    self.romCRC = romCRC
    self.createdAt = createdAt
  }
}

public enum SaveStateContainer {
  public static let magic: [UInt8] = Array("LMST".utf8)
  public static let version: UInt32 = 1

  public static func encode(payload: Data, header: SaveStateHeader) -> Data {
    var out = Data(magic)
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    func str(_ s: String) {
      let bytes = Array(s.utf8.prefix(255))
      u16(UInt16(bytes.count))
      out.append(contentsOf: bytes)
    }
    u32(version)
    str(header.coreID)
    str(header.systemID)
    u32(header.romCRC)
    withUnsafeBytes(of: header.createdAt.timeIntervalSince1970.bitPattern.littleEndian) {
      out.append(contentsOf: $0)
    }
    u32(UInt32(payload.count))
    out.append(payload)
    return out
  }

  public static func decode(_ data: Data) throws -> (SaveStateHeader?, Data) {
    guard !data.isEmpty else { throw SaveTransferError.emptyFile }
    let bytes = [UInt8](data)
    guard bytes.count >= 4, Array(bytes[0..<4]) == magic else {
      if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) { throw SaveTransferError.zipArchive }
      return (nil, data)
    }
    var pos = 4
    func need(_ n: Int) throws {
      if pos + n > bytes.count {
        throw SaveTransferError.invalidState(L10n.tr(.saveReasonTruncatedHeader))
      }
    }
    func u16() throws -> UInt16 {
      try need(2)
      defer { pos += 2 }
      return UInt16(bytes[pos]) | UInt16(bytes[pos + 1]) << 8
    }
    func u32() throws -> UInt32 {
      try need(4)
      defer { pos += 4 }
      return (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[pos + $1]) << (8 * UInt32($1)) }
    }
    func u64() throws -> UInt64 {
      try need(8)
      defer { pos += 8 }
      return (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[pos + $1]) << (8 * UInt64($1)) }
    }
    func str() throws -> String {
      let n = Int(try u16())
      try need(n)
      defer { pos += n }
      guard let s = String(bytes: bytes[pos..<pos + n], encoding: .utf8) else {
        throw SaveTransferError.invalidState(L10n.tr(.saveReasonBadString))
      }
      return s
    }
    let ver = try u32()
    guard ver == version else {
      throw SaveTransferError.invalidState(L10n.tr(.saveReasonUnsupportedVersionFormat, ver))
    }
    let core = try str()
    let system = try str()
    let crc = try u32()
    let time = Date(timeIntervalSince1970: Double(bitPattern: try u64()))
    let length = Int(try u32())
    guard length > 0, pos + length == bytes.count else {
      throw SaveTransferError.invalidState(L10n.tr(.saveReasonPayloadLengthMismatch))
    }
    let payload = data.subdata(in: data.startIndex + pos..<data.startIndex + pos + length)
    return (SaveStateHeader(coreID: core, systemID: system, romCRC: crc, createdAt: time), payload)
  }
}

public struct SaveSlotInfo: Identifiable, Equatable, Sendable {
  public var slot: Int
  public var exists: Bool
  public var date: Date?
  public var stateURL: URL
  public var screenshotURL: URL
  public var hasScreenshot: Bool
  public var id: Int { slot }
  public var title: String {
    slot == SaveFileManager.autoSlot ? L10n.tr(.autoSave) : L10n.tr(.slotFormat, slot)
  }
}

/// Metadata for a cloud-synced save state (e.g. Android `auto1`, `quick`, or UUID states) stored
/// alongside standard iOS slots in `States/<system>/<base>/`.
public struct SyncedStateSlotInfo: Identifiable, Equatable, Sendable {
  public var id: String
  public var kind: String
  public var title: String
  public var date: Date?
  public var coreID: String
  public var stateURL: URL
  public var screenshotURL: URL
  public var hasScreenshot: Bool

  public init(
    id: String,
    kind: String,
    title: String,
    date: Date?,
    coreID: String,
    stateURL: URL,
    screenshotURL: URL,
    hasScreenshot: Bool
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.date = date
    self.coreID = coreID
    self.stateURL = stateURL
    self.screenshotURL = screenshotURL
    self.hasScreenshot = hasScreenshot
  }
}

public final class SaveFileManager: @unchecked Sendable {
  public static let autoSlot = 0
  public static let quickSlots = 1...4
  public static let standardSlotIDs: Set<String> = ["auto", "slot1", "slot2", "slot3", "slot4"]
  public static let knownAutoStateIDs: Set<String> = ["auto", "auto1", "auto2"]
  public static let maxSaveBytes = 16 * 1024 * 1024

  public let root: URL
  private let fm = FileManager.default
  private let lock = NSLock()
  private var runningROMIDs = Set<String>()

  public init(root: URL) {
    self.root = root
  }

  public var savesDirectory: URL { root.appendingPathComponent("Saves", isDirectory: true) }
  public var statesDirectory: URL { root.appendingPathComponent("States", isDirectory: true) }
  public var systemDirectory: URL { root.appendingPathComponent("System", isDirectory: true) }

  public func markRunning(_ rom: ROMEntry, _ running: Bool) {
    lock.withLock {
      if running { runningROMIDs.insert(rom.id) } else { runningROMIDs.remove(rom.id) }
    }
  }

  public func isRunning(_ rom: ROMEntry) -> Bool {
    lock.withLock { runningROMIDs.contains(rom.id) }
  }

  private func ensureIdle(_ rom: ROMEntry) throws {
    if isRunning(rom) { throw SaveTransferError.gameRunning }
  }

  public func saveRAMURL(for rom: ROMEntry) -> URL {
    savesDirectory.appendingPathComponent(rom.system.rawValue, isDirectory: true)
      .appendingPathComponent(rom.baseName + ".srm")
  }

  public func stateDirectory(for rom: ROMEntry) -> URL {
    statesDirectory.appendingPathComponent(rom.system.rawValue, isDirectory: true)
      .appendingPathComponent(rom.baseName, isDirectory: true)
  }

  public func stateURL(for rom: ROMEntry, slot: Int) -> URL {
    stateDirectory(for: rom).appendingPathComponent(
      slot == Self.autoSlot ? "auto.state" : "slot\(slot).state")
  }

  public func screenshotURL(for rom: ROMEntry, slot: Int) -> URL {
    stateDirectory(for: rom).appendingPathComponent(
      slot == Self.autoSlot ? "auto.png" : "slot\(slot).png")
  }

  public func stateURL(for rom: ROMEntry, stateID: String) -> URL {
    stateDirectory(for: rom).appendingPathComponent("\(stateID).state")
  }

  public func screenshotURL(for rom: ROMEntry, stateID: String) -> URL {
    stateDirectory(for: rom).appendingPathComponent("\(stateID).png")
  }

  private func validSlot(_ slot: Int) -> Bool {
    slot == Self.autoSlot || Self.quickSlots.contains(slot)
  }

  public func hasSaveRAM(for rom: ROMEntry) -> Bool {
    fm.fileExists(atPath: saveRAMURL(for: rom).path)
  }

  public func readSaveRAM(for rom: ROMEntry) -> Data? {
    try? Data(contentsOf: saveRAMURL(for: rom))
  }

  public func writeSaveRAM(_ data: Data, for rom: ROMEntry) throws {
    let url = saveRAMURL(for: rom)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }

  public static func validateSaveRAM(_ data: Data) throws {
    if data.isEmpty { throw SaveTransferError.emptyFile }
    if data.count > maxSaveBytes { throw SaveTransferError.tooLarge(data.count) }
    if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { throw SaveTransferError.zipArchive }
  }

  public func importSaveRAM(_ data: Data, for rom: ROMEntry) throws {
    try ensureIdle(rom)
    try Self.validateSaveRAM(data)
    try writeSaveRAM(data, for: rom)
    guard readSaveRAM(for: rom) == data else { throw SaveTransferError.verificationFailed }
    deleteAllAutoStates(for: rom)
  }

  public func exportSaveRAM(for rom: ROMEntry) throws -> Data {
    try ensureIdle(rom)
    guard let data = readSaveRAM(for: rom), !data.isEmpty else {
      throw SaveTransferError.noSaveYet
    }
    return data
  }

  public func suggestedSaveRAMFileName(for rom: ROMEntry, sav: Bool = false) -> String {
    rom.baseName + (sav ? ".sav" : ".srm")
  }

  public func writeState(
    payload: Data, header: SaveStateHeader, screenshotPNG: Data?, for rom: ROMEntry, slot: Int
  ) throws {
    guard validSlot(slot) else { throw SaveTransferError.invalidSlot }
    let url = stateURL(for: rom, slot: slot)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try SaveStateContainer.encode(payload: payload, header: header).write(to: url, options: .atomic)
    let shot = screenshotURL(for: rom, slot: slot)
    if let png = screenshotPNG {
      try png.write(to: shot, options: .atomic)
    } else {
      try? fm.removeItem(at: shot)
    }
  }

  public func readState(for rom: ROMEntry, slot: Int) throws -> (SaveStateHeader?, Data) {
    guard validSlot(slot) else { throw SaveTransferError.invalidSlot }
    guard let data = try? Data(contentsOf: stateURL(for: rom, slot: slot)) else {
      throw SaveTransferError.noSaveYet
    }
    return try SaveStateContainer.decode(data)
  }

  /// Reads a save state by arbitrary synced state ID (e.g. `auto1`, `quick`, or a UUID).
  public func readState(for rom: ROMEntry, id: String) throws -> (SaveStateHeader?, Data) {
    guard GoogleDriveSyncEngine.isSafeStateId(id) else { throw SaveTransferError.invalidSlot }
    guard let data = try? Data(contentsOf: stateURL(for: rom, stateID: id)) else {
      throw SaveTransferError.noSaveYet
    }
    return try SaveStateContainer.decode(data)
  }

  public func deleteState(for rom: ROMEntry, slot: Int) {
    try? fm.removeItem(at: stateURL(for: rom, slot: slot))
    try? fm.removeItem(at: screenshotURL(for: rom, slot: slot))
  }

  /// Deletes a synced save state by ID and removes it from local `states.json`.
  public func deleteState(for rom: ROMEntry, id: String) {
    guard GoogleDriveSyncEngine.isSafeStateId(id) else { return }
    try? fm.removeItem(at: stateURL(for: rom, stateID: id))
    try? fm.removeItem(at: screenshotURL(for: rom, stateID: id))
    let indexURL = stateDirectory(for: rom).appendingPathComponent(
      GoogleDriveSyncEngine.localStatesIndexFileName)
    if let data = try? Data(contentsOf: indexURL) {
      let existing = GoogleDriveSyncEngine.decodeStatesIndex(data)
      let remaining = existing.filter { $0.id != id }
      if remaining.count != existing.count {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(remaining) {
          try? GoogleDriveSyncEngine.atomicWrite(encoded, to: indexURL)
        }
      }
    }
  }

  /// Returns all safe auto-save state IDs for `rom`: iOS `auto`, synced Android `auto1`/`auto2`,
  /// and every entry in local `states.json` recognized by `GoogleDriveSyncEngine.isAutoStateEntry`.
  func autoStateIDs(for rom: ROMEntry) -> Set<String> {
    var ids = Self.knownAutoStateIDs
    let indexURL = stateDirectory(for: rom).appendingPathComponent(
      GoogleDriveSyncEngine.localStatesIndexFileName)
    if let data = try? Data(contentsOf: indexURL) {
      for entry in GoogleDriveSyncEngine.decodeStatesIndex(data)
      where GoogleDriveSyncEngine.isSafeStateId(entry.id)
        && GoogleDriveSyncEngine.isAutoStateEntry(entry)
      {
        ids.insert(entry.id)
      }
    }
    return ids
  }

  /// Deletes all local and synced auto-save states for `rom` — iOS `auto`, synced Android
  /// `auto1`/`auto2`, and every `kind == "auto"` entry in `states.json` — removing `.state`/`.png`
  /// files and pruning those entries cleanly from `states.json`.
  public func deleteAllAutoStates(for rom: ROMEntry) {
    let ids = autoStateIDs(for: rom)
    deleteState(for: rom, slot: Self.autoSlot)
    for id in ids where id != "auto" {
      try? fm.removeItem(at: stateURL(for: rom, stateID: id))
      try? fm.removeItem(at: screenshotURL(for: rom, stateID: id))
    }
    let indexURL = stateDirectory(for: rom).appendingPathComponent(
      GoogleDriveSyncEngine.localStatesIndexFileName)
    if let data = try? Data(contentsOf: indexURL) {
      let existing = GoogleDriveSyncEngine.decodeStatesIndex(data)
      let remaining = existing.filter {
        !ids.contains($0.id) && !GoogleDriveSyncEngine.isAutoStateEntry($0)
      }
      if remaining.count != existing.count {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(remaining) {
          try? GoogleDriveSyncEngine.atomicWrite(encoded, to: indexURL)
        }
      }
    }
  }

  /// Lists synced save states from local `states.json` whose IDs are outside the 5 standard iOS
  /// slots (`auto`, `slot1`..`slot4`), e.g. Android's `auto1`, `auto2`, `quick`, and UUID states.
  public func syncedStates(for rom: ROMEntry) -> [SyncedStateSlotInfo] {
    let dir = stateDirectory(for: rom)
    let indexURL = dir.appendingPathComponent(GoogleDriveSyncEngine.localStatesIndexFileName)
    guard let data = try? Data(contentsOf: indexURL) else { return [] }
    let entries = GoogleDriveSyncEngine.decodeStatesIndex(data)
    var results: [SyncedStateSlotInfo] = []
    for entry in entries {
      guard GoogleDriveSyncEngine.isSafeStateId(entry.id),
        !Self.standardSlotIDs.contains(entry.id)
      else { continue }
      let fileURL = stateURL(for: rom, stateID: entry.id)
      guard fm.fileExists(atPath: fileURL.path) else { continue }
      let shotURL = screenshotURL(for: rom, stateID: entry.id)
      let date: Date?
      if entry.modifiedAtMs > 0 {
        date = Date(timeIntervalSince1970: Double(entry.modifiedAtMs) / 1000.0)
      } else {
        date = (try? fm.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
      }
      let title: String
      if let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
        title = name
      } else if entry.kind == "auto" {
        title = L10n.tr(.autoSaveWithIdFormat, entry.id)
      } else if entry.kind == "quick" {
        title = L10n.tr(.quickSave)
      } else {
        title = L10n.tr(.syncedStateWithIdFormat, String(entry.id.prefix(8)))
      }
      results.append(
        SyncedStateSlotInfo(
          id: entry.id,
          kind: entry.kind,
          title: title,
          date: date,
          coreID: entry.coreId,
          stateURL: fileURL,
          screenshotURL: shotURL,
          hasScreenshot: fm.fileExists(atPath: shotURL.path)))
    }
    return results.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
  }

  /// Returns the ID of the newest available auto-save state across both iOS (`auto`) and synced
  /// cross-platform auto states (e.g. Android `auto1`/`auto2`).
  public func latestAutoStateID(for rom: ROMEntry) -> String? {
    var best: (id: String, date: Date)?
    let localAuto = slotInfo(for: rom, slot: Self.autoSlot)
    if localAuto.exists {
      best = ("auto", localAuto.date ?? .distantPast)
    }
    for synced in syncedStates(for: rom) where synced.kind == "auto" {
      let d = synced.date ?? .distantPast
      if best == nil || d > best!.date {
        best = (synced.id, d)
      }
    }
    return best?.id
  }

  public func slotInfo(for rom: ROMEntry, slot: Int) -> SaveSlotInfo {
    let url = stateURL(for: rom, slot: slot)
    let shot = screenshotURL(for: rom, slot: slot)
    let attrs = try? fm.attributesOfItem(atPath: url.path)
    return SaveSlotInfo(
      slot: slot, exists: attrs != nil, date: attrs?[.modificationDate] as? Date,
      stateURL: url, screenshotURL: shot, hasScreenshot: fm.fileExists(atPath: shot.path))
  }

  public func allSlots(for rom: ROMEntry) -> [SaveSlotInfo] {
    ([Self.autoSlot] + Array(Self.quickSlots)).map { slotInfo(for: rom, slot: $0) }
  }

  public func latestScreenshot(for rom: ROMEntry) -> URL? {
    var candidates: [(url: URL, date: Date)] = allSlots(for: rom)
      .filter { $0.exists && $0.hasScreenshot }
      .map { ($0.screenshotURL, $0.date ?? .distantPast) }
    for synced in syncedStates(for: rom) where synced.hasScreenshot {
      candidates.append((synced.screenshotURL, synced.date ?? .distantPast))
    }
    return candidates.max { $0.date < $1.date }?.url
  }

  public func exportState(for rom: ROMEntry, slot: Int) throws -> Data {
    try ensureIdle(rom)
    guard validSlot(slot) else { throw SaveTransferError.invalidSlot }
    guard let data = try? Data(contentsOf: stateURL(for: rom, slot: slot)), !data.isEmpty else {
      throw SaveTransferError.noSaveYet
    }
    return data
  }

  public func importState(_ data: Data, for rom: ROMEntry, slot: Int, expectedCoreID: String?)
    throws
  {
    try ensureIdle(rom)
    guard validSlot(slot) else { throw SaveTransferError.invalidSlot }
    if data.count > Self.maxSaveBytes * 8 { throw SaveTransferError.tooLarge(data.count) }
    let (header, payload) = try SaveStateContainer.decode(data)
    if let header {
      guard header.systemID == rom.system.rawValue else {
        throw SaveTransferError.wrongSystem(expected: rom.system.rawValue, found: header.systemID)
      }
      if let expectedCoreID, header.coreID != expectedCoreID {
        throw SaveTransferError.wrongCore(expected: expectedCoreID, found: header.coreID)
      }
    }
    let normalized =
      header
      ?? SaveStateHeader(
        coreID: expectedCoreID ?? "unknown", systemID: rom.system.rawValue,
        romCRC: rom.crc32 ?? 0, createdAt: Date())
    try writeState(payload: payload, header: normalized, screenshotPNG: nil, for: rom, slot: slot)
    guard fm.fileExists(atPath: stateURL(for: rom, slot: slot).path) else {
      throw SaveTransferError.verificationFailed
    }
  }

  public func deleteAllData(for rom: ROMEntry) {
    try? fm.removeItem(at: saveRAMURL(for: rom))
    try? fm.removeItem(at: stateDirectory(for: rom))
  }
}
