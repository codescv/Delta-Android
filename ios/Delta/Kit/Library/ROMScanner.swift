// Copyright 2026 Google LLC

import Compression
import Foundation

public struct ROMEntry: Codable, Hashable, Identifiable, Sendable {
  public var id: String { url.standardizedFileURL.path }
  public var url: URL
  public var system: GameSystem
  public var fileSize: Int64
  public var crc32: UInt32?
  public var dateAdded: Date

  public init(url: URL, system: GameSystem, fileSize: Int64, crc32: UInt32?, dateAdded: Date) {
    self.url = url
    self.system = system
    self.fileSize = fileSize
    self.crc32 = crc32
    self.dateAdded = dateAdded
  }

  public var fileName: String { url.lastPathComponent }
  public var baseName: String { url.deletingPathExtension().lastPathComponent }
  public var title: String { ROMScanner.cleanTitle(baseName) }

  public var crcString: String {
    crc32.map { String(format: "%08X", $0) } ?? "--------"
  }
}

public struct ROMScanner: Sendable {
  public var maxHashBytes: Int64
  public static let skippedFolders: Set<String> = ["Saves", "States", "System", "Cores", "Inbox"]

  public init(maxHashBytes: Int64 = 128 * 1024 * 1024) {
    self.maxHashBytes = maxHashBytes
  }

  public func scan(directories: [URL], previous: [String: ROMEntry] = [:]) -> [ROMEntry] {
    var results: [String: ROMEntry] = [:]
    let fm = FileManager.default
    for root in directories {
      let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .isHiddenKey, .nameKey]
      guard
        let enumerator = fm.enumerator(
          at: root, includingPropertiesForKeys: keys,
          options: [.skipsHiddenFiles, .skipsPackageDescendants])
      else { continue }
      for case let url as URL in enumerator {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
        if values.isDirectory == true {
          if Self.skippedFolders.contains(url.lastPathComponent) {
            enumerator.skipDescendants()
          }
          continue
        }
        if url.pathExtension.lowercased() == "zip" {
          let extracted = Self.extractROMsFromZip(
            at: url, into: url.deletingLastPathComponent())
          for romURL in extracted {
            if let entry = makeEntry(for: romURL, previous: previous) {
              results[entry.id] = entry
            }
          }
          continue
        }
        if let entry = makeEntry(for: url, previous: previous, knownSize: values.fileSize) {
          results[entry.id] = entry
        }
      }
    }
    return results.values.sorted {
      $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }
  }

  private func makeEntry(
    for url: URL, previous: [String: ROMEntry], knownSize: Int? = nil
  ) -> ROMEntry? {
    guard let system = GameSystem.detect(url: url) else { return nil }
    let fileSize: Int64
    if let knownSize {
      fileSize = Int64(knownSize)
    } else if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      let n = attrs[.size] as? NSNumber
    {
      fileSize = n.int64Value
    } else {
      return nil
    }
    guard fileSize > 0 else { return nil }
    let standardized = url.standardizedFileURL
    let id = standardized.path
    if let old = previous[id], old.fileSize == fileSize {
      return old
    }
    let crc = fileSize <= maxHashBytes ? (try? Self.crc32(of: standardized)) : nil
    return ROMEntry(
      url: standardized, system: system, fileSize: fileSize, crc32: crc, dateAdded: Date())
  }

  /// Extracts any supported ROM files inside a `.zip` archive into `destinationDirectory`,
  /// returning the URLs of all extracted ROMs. Supports Stored (0) and Deflate (8) entries,
  /// including archives whose local file headers use bit 3 data descriptors.
  @discardableResult
  public static func extractROMsFromZip(at zipURL: URL, into destinationDirectory: URL) -> [URL] {
    guard let data = try? Data(contentsOf: zipURL, options: .mappedIfSafe),
      data.count >= 22
    else { return [] }
    let entries = parseZipEntries(data)
    guard !entries.isEmpty else { return [] }

    let fm = FileManager.default
    try? fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

    var extracted: [URL] = []
    for entry in entries {
      if entry.name.hasSuffix("/") || entry.name.contains("__MACOSX/")
        || entry.name.contains("..")
      {
        continue
      }
      let fileName = URL(fileURLWithPath: entry.name).lastPathComponent
      if fileName.isEmpty || fileName.hasPrefix(".") || fileName.hasPrefix("._") { continue }
      let ext = URL(fileURLWithPath: fileName).pathExtension
      guard GameSystem.detect(fileExtension: ext) != nil else { continue }
      guard let payload = decompressZipEntry(entry, in: data), !payload.isEmpty else { continue }
      let outURL = destinationDirectory.appendingPathComponent(fileName)
      if (try? payload.write(to: outURL, options: .atomic)) != nil {
        extracted.append(outURL)
      }
    }
    return extracted
  }

  private struct ZipEntryRecord {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let dataOffset: Int
  }

  private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    guard offset >= 0, offset + 2 <= data.count else { return 0 }
    return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
  }

  private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    guard offset >= 0, offset + 4 <= data.count else { return 0 }
    return UInt32(data[offset])
      | (UInt32(data[offset + 1]) << 8)
      | (UInt32(data[offset + 2]) << 16)
      | (UInt32(data[offset + 3]) << 24)
  }

  private static func parseZipEntries(_ data: Data) -> [ZipEntryRecord] {
    let minOffset = max(0, data.count - 65557)
    var eocdOffset: Int?
    for pos in stride(from: data.count - 22, through: minOffset, by: -1) {
      if readUInt32LE(data, at: pos) == 0x0605_4B50 {
        let commentLen = Int(readUInt16LE(data, at: pos + 20))
        if pos + 22 + commentLen == data.count {
          eocdOffset = pos
          break
        }
      }
    }

    if let eocd = eocdOffset {
      let entryCount = Int(readUInt16LE(data, at: eocd + 10))
      let cdSize = Int(readUInt32LE(data, at: eocd + 12))
      let cdOffset = Int(readUInt32LE(data, at: eocd + 16))
      if cdOffset >= 0, cdOffset + cdSize <= eocd {
        var entries: [ZipEntryRecord] = []
        var cursor = cdOffset
        for _ in 0..<entryCount {
          guard cursor + 46 <= cdOffset + cdSize,
            readUInt32LE(data, at: cursor) == 0x0201_4B50
          else { break }
          let method = readUInt16LE(data, at: cursor + 10)
          let compressedSize = Int(readUInt32LE(data, at: cursor + 20))
          let uncompressedSize = Int(readUInt32LE(data, at: cursor + 24))
          let nameLen = Int(readUInt16LE(data, at: cursor + 28))
          let extraLen = Int(readUInt16LE(data, at: cursor + 30))
          let commentLen = Int(readUInt16LE(data, at: cursor + 32))
          let localOffset = Int(readUInt32LE(data, at: cursor + 42))
          let nameStart = cursor + 46
          let nameEnd = nameStart + nameLen
          cursor = nameEnd + extraLen + commentLen
          guard nameEnd <= cdOffset + cdSize,
            localOffset >= 0, localOffset + 30 <= data.count,
            readUInt32LE(data, at: localOffset) == 0x0403_4B50
          else { continue }
          let localNameLen = Int(readUInt16LE(data, at: localOffset + 26))
          let localExtraLen = Int(readUInt16LE(data, at: localOffset + 28))
          let dataOffset = localOffset + 30 + localNameLen + localExtraLen
          guard dataOffset + compressedSize <= data.count else { continue }
          let nameData = data[nameStart..<nameEnd]
          let name =
            String(data: nameData, encoding: .utf8)
            ?? String(data: nameData, encoding: .isoLatin1) ?? ""
          entries.append(
            ZipEntryRecord(
              name: name, method: method, compressedSize: compressedSize,
              uncompressedSize: uncompressedSize, dataOffset: dataOffset))
        }
        return entries
      }
    }

    // Fallback: sequential Local File Header scan when EOCD is unavailable.
    var entries: [ZipEntryRecord] = []
    var cursor = 0
    while cursor + 30 <= data.count, readUInt32LE(data, at: cursor) == 0x0403_4B50 {
      let flags = readUInt16LE(data, at: cursor + 6)
      let method = readUInt16LE(data, at: cursor + 8)
      let compressedSize = Int(readUInt32LE(data, at: cursor + 18))
      let uncompressedSize = Int(readUInt32LE(data, at: cursor + 22))
      let nameLen = Int(readUInt16LE(data, at: cursor + 26))
      let extraLen = Int(readUInt16LE(data, at: cursor + 28))
      let nameStart = cursor + 30
      let nameEnd = nameStart + nameLen
      let dataOffset = nameEnd + extraLen
      guard (flags & 0x08) == 0, dataOffset + compressedSize <= data.count else { break }
      let nameData = data[nameStart..<nameEnd]
      let name =
        String(data: nameData, encoding: .utf8)
        ?? String(data: nameData, encoding: .isoLatin1) ?? ""
      entries.append(
        ZipEntryRecord(
          name: name, method: method, compressedSize: compressedSize,
          uncompressedSize: uncompressedSize, dataOffset: dataOffset))
      cursor = dataOffset + compressedSize
    }
    return entries
  }

  private static func decompressZipEntry(_ entry: ZipEntryRecord, in data: Data) -> Data? {
    let start = entry.dataOffset
    let end = start + entry.compressedSize
    guard start >= 0, end <= data.count else { return nil }
    if entry.method == 0 {
      return Data(data[start..<end])
    }
    guard entry.method == 8, entry.uncompressedSize > 0 else { return nil }
    var output = Data(count: entry.uncompressedSize)
    let decodedCount = output.withUnsafeMutableBytes { dstRaw -> Int in
      guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
      return data.withUnsafeBytes { srcRaw -> Int in
        guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        return compression_decode_buffer(
          dst, entry.uncompressedSize, srcBase + start, entry.compressedSize, nil,
          COMPRESSION_ZLIB)
      }
    }
    guard decodedCount == entry.uncompressedSize else { return nil }
    return output
  }

  public static func crc32(of url: URL) throws -> UInt32 {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var crc: UInt32 = 0
    while true {
      let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
      if chunk.isEmpty { break }
      crc = chunk.withUnsafeBytes { raw in
        LRNativeUtil.crc32Update(crc, bytes: raw.baseAddress!, length: raw.count)
      }
    }
    return crc
  }

  public static func cleanTitle(_ base: String) -> String {
    var title = base
    for (open, close) in [("(", ")"), ("[", "]")] {
      while let start = title.range(of: open),
        let end = title.range(of: close, range: start.upperBound..<title.endIndex)
      {
        title.removeSubrange(start.lowerBound..<end.upperBound)
      }
    }
    title = title.replacingOccurrences(of: "_", with: " ")
    let collapsed = title.split(separator: " ").joined(separator: " ")
    return collapsed.isEmpty ? base : collapsed
  }
}
