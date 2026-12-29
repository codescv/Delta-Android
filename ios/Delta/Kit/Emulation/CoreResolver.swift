// Copyright 2026 Google LLC

import Foundation

public enum CoreSource: Equatable, Sendable {
  case builtin(String)
  case dynamic(URL)

  public var identifier: String {
    switch self {
    case .builtin(let id): return id
    case .dynamic(let url): return CoreResolver.coreName(for: url)
    }
  }
}

public enum CoreResolverError: LocalizedError, Equatable {
  case noCore(GameSystem)

  public var errorDescription: String? {
    switch self {
    case .noCore(let system):
      let names = system.dynamicCoreNames.joined(separator: ", ")
      return L10n.tr(.coreErrNoCoreFormat, system.displayName, names)
    }
  }
}

public struct CoreResolver: Sendable {
  public var searchDirectories: [URL]

  public init(searchDirectories: [URL]) {
    self.searchDirectories = searchDirectories
  }

  public static func standard(documents: URL) -> CoreResolver {
    var dirs: [URL] = []
    if let frameworks = Bundle.main.privateFrameworksURL { dirs.append(frameworks) }
    dirs.append(documents.appendingPathComponent("Cores", isDirectory: true))
    return CoreResolver(searchDirectories: dirs)
  }

  public static func coreName(for url: URL) -> String {
    var name = url.deletingPathExtension().lastPathComponent
    if url.deletingLastPathComponent().pathExtension == "framework" {
      name = url.deletingLastPathComponent().deletingPathExtension().lastPathComponent
    }
    return name
  }

  public func resolve(_ system: GameSystem) throws -> CoreSource {
    if let id = system.builtinCoreID, LREmulatorCore.builtinCoreIdentifiers.contains(id) {
      return .builtin(id)
    }
    let fm = FileManager.default
    for name in system.dynamicCoreNames {
      for dir in searchDirectories {
        let dylib = dir.appendingPathComponent(name + ".dylib")
        if fm.fileExists(atPath: dylib.path) { return .dynamic(dylib) }
        let framework = dir.appendingPathComponent(name + ".framework")
          .appendingPathComponent(name)
        if fm.fileExists(atPath: framework.path) { return .dynamic(framework) }
      }
    }
    if let deltaID = system.deltaBuiltinCoreID,
      LREmulatorCore.builtinCoreIdentifiers.contains(deltaID)
    {
      return .builtin(deltaID)
    }
    throw CoreResolverError.noCore(system)
  }

  public func makeCore(_ source: CoreSource) throws -> LREmulatorCore {
    switch source {
    case .builtin(let id):
      return try LREmulatorCore(builtinCore: id)
    case .dynamic(let url):
      return try LREmulatorCore(dynamicLibraryAtPath: url.path)
    }
  }
}
