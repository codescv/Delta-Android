// Copyright 2026 Google LLC

import Combine
import Foundation

public enum VideoFilter: String, CaseIterable, Codable, Identifiable, Sendable {
  case sharpPixels
  case lcdGrid
  case crtScanlines
  case smoothBilinear

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .sharpPixels: return L10n.tr(.filterSharpPixels)
    case .lcdGrid: return L10n.tr(.filterLcdGrid)
    case .crtScanlines: return L10n.tr(.filterCrtScanlines)
    case .smoothBilinear: return L10n.tr(.filterSmoothBilinear)
    }
  }

  public var shaderMode: Int32 {
    switch self {
    case .sharpPixels: return 0
    case .lcdGrid: return 1
    case .crtScanlines: return 2
    case .smoothBilinear: return 3
    }
  }
}

public enum SyncProvider: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
  case googleDrive
  case webdav

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .googleDrive: return "Google Drive"
    case .webdav: return "WebDAV"
    }
  }
}

public enum SyncConflictPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
  case ask = "ask"
  case newestWins
  case preferLocal
  case preferCloud

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .ask: return L10n.tr(.conflictPolicyAsk)
    case .newestWins: return L10n.tr(.conflictPolicyNewestWins)
    case .preferLocal: return L10n.tr(.conflictPolicyPreferLocal)
    case .preferCloud: return L10n.tr(.conflictPolicyPreferCloud)
    }
  }
}

public struct AppPreferences: Codable, Equatable, Sendable {
  public var filter: VideoFilter = .sharpPixels
  /// Legacy global Game Boy Advance skin; kept in sync with the GBA entry of the per-system maps.
  public var skin: GBASkin = .atomicPurple
  /// Per-system controller skin IDs (`GameSystem.skinSystem.rawValue` -> `DeltaControllerSkin.id`).
  public var portraitSkinsBySystem: [String: String] = [:]
  public var landscapeSkinsBySystem: [String: String] = [:]
  public var fastForwardMode: FastForwardMode = .toggle
  public var fastForwardMultiplier: Int = 2
  public var haptics = true
  public var thumbstickHaptics = true
  public var controllerOpacity: Double = 0.70
  public var respectSilentMode = false
  public var integerScaling = false
  public var autoResume = true
  public var alwaysShowTouchControls = false
  public var volume: Double = 1.0
  public var selectedAppIconName: String = "ModernIcon"
  public var preferredWFCServer: String = "167.86.108.126"
  public var retroAchievementsUsername: String = ""
  public var retroAchievementsHardcore: Bool = false
  public var coreOptions: [String: [String: String]] = [:]
  public var cheatsByROM: [String: [DeltaCheatCode]] = [:]
  public var experimentalFeatures: [ExperimentalFeatureItem] =
    ExperimentalFeatures.defaultFeatures()
  public var googleDriveAutoSync: Bool = true
  public var googleDriveSyncBatterySaves: Bool = true
  public var googleDriveSyncSaveStates: Bool = true
  public var googleDriveConflictPolicy: SyncConflictPolicy = .ask
  public var syncProvider: SyncProvider = .googleDrive
  public var appLanguage: AppLanguage = .system
  public var agentFeedbackEmail: String = ""

  public init() {}

  private enum CodingKeys: String, CodingKey {
    case filter, skin, portraitSkinsBySystem, landscapeSkinsBySystem, fastForwardMode
    case fastForwardMultiplier, haptics, thumbstickHaptics, controllerOpacity, respectSilentMode
    case integerScaling, autoResume, alwaysShowTouchControls, volume, selectedAppIconName
    case preferredWFCServer, retroAchievementsUsername, retroAchievementsHardcore, coreOptions
    case cheatsByROM, experimentalFeatures
    case googleDriveAutoSync, googleDriveSyncBatterySaves, googleDriveSyncSaveStates
    case googleDriveConflictPolicy, syncProvider, appLanguage, agentFeedbackEmail
  }

  /// Tolerant decoding: keys missing from older preference files keep their defaults instead of
  /// failing the whole decode (which would reset every setting after an app update).
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
      (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
    let d = AppPreferences()
    filter = value(.filter, d.filter)
    skin = value(.skin, d.skin)
    portraitSkinsBySystem = value(.portraitSkinsBySystem, d.portraitSkinsBySystem)
    landscapeSkinsBySystem = value(.landscapeSkinsBySystem, d.landscapeSkinsBySystem)
    fastForwardMode = value(.fastForwardMode, d.fastForwardMode)
    fastForwardMultiplier = value(.fastForwardMultiplier, d.fastForwardMultiplier)
    haptics = value(.haptics, d.haptics)
    thumbstickHaptics = value(.thumbstickHaptics, d.thumbstickHaptics)
    controllerOpacity = value(.controllerOpacity, d.controllerOpacity)
    respectSilentMode = value(.respectSilentMode, d.respectSilentMode)
    integerScaling = value(.integerScaling, d.integerScaling)
    autoResume = value(.autoResume, d.autoResume)
    alwaysShowTouchControls = value(.alwaysShowTouchControls, d.alwaysShowTouchControls)
    volume = value(.volume, d.volume)
    selectedAppIconName = value(.selectedAppIconName, d.selectedAppIconName)
    preferredWFCServer = value(.preferredWFCServer, d.preferredWFCServer)
    retroAchievementsUsername = value(.retroAchievementsUsername, d.retroAchievementsUsername)
    retroAchievementsHardcore = value(.retroAchievementsHardcore, d.retroAchievementsHardcore)
    coreOptions = value(.coreOptions, d.coreOptions)
    cheatsByROM = value(.cheatsByROM, d.cheatsByROM)
    experimentalFeatures = value(.experimentalFeatures, d.experimentalFeatures)
    googleDriveAutoSync = value(.googleDriveAutoSync, d.googleDriveAutoSync)
    googleDriveSyncBatterySaves = value(.googleDriveSyncBatterySaves, d.googleDriveSyncBatterySaves)
    googleDriveSyncSaveStates = value(.googleDriveSyncSaveStates, d.googleDriveSyncSaveStates)
    googleDriveConflictPolicy = value(.googleDriveConflictPolicy, d.googleDriveConflictPolicy)
    syncProvider = value(.syncProvider, d.syncProvider)
    appLanguage = value(.appLanguage, d.appLanguage)
    agentFeedbackEmail = value(.agentFeedbackEmail, d.agentFeedbackEmail)
  }

  // MARK: Per-system controller skins

  /// Systems listed in Settings › Controller Skins, matching Delta's per-system skin settings.
  public static let configurableSkinSystems: [GameSystem] = [
    .nes, .snes, .n64, .gbc, .gba, .nds, .genesis,
  ]

  /// The controller skin selected for `system` in `orientation`, or that system's default.
  public func skin(
    for system: GameSystem, orientation: ViewportLayout.Orientation = .portrait
  ) -> DeltaControllerSkin {
    let family = system.skinSystem
    let map = orientation == .portrait ? portraitSkinsBySystem : landscapeSkinsBySystem
    if let id = map[family.rawValue], let skin = SystemSkinCatalog.skin(id: id, for: family) {
      return skin
    }
    if family == .gba { return DeltaControllerSkin(gba: skin) }
    return SystemSkinCatalog.defaultSkin(for: family)
  }

  /// Selects `skin` for `system`. A `nil` orientation applies it to both portrait and landscape.
  /// Only `system`'s entry changes; every other system keeps its own skin.
  public mutating func setSkin(
    _ skin: DeltaControllerSkin, for system: GameSystem,
    orientation: ViewportLayout.Orientation? = nil
  ) {
    let family = system.skinSystem
    guard skin.system == family else { return }
    if orientation == nil || orientation == .portrait {
      portraitSkinsBySystem[family.rawValue] = skin.id
    }
    if orientation == nil || orientation == .landscape {
      landscapeSkinsBySystem[family.rawValue] = skin.id
    }
    if family == .gba, orientation != .landscape, let gbaSkin = skin.gbaSkin {
      self.skin = gbaSkin
    }
  }

  /// Restores `system`'s default skin in both orientations.
  public mutating func resetSkin(for system: GameSystem) {
    let family = system.skinSystem
    portraitSkinsBySystem[family.rawValue] = nil
    landscapeSkinsBySystem[family.rawValue] = nil
    if family == .gba { skin = .atomicPurple }
  }
}

@MainActor
public final class PreferencesStore: ObservableObject {
  @Published public var preferences: AppPreferences {
    didSet { if preferences != oldValue { save() } }
  }

  private let url: URL

  public init(url: URL) {
    self.url = url
    if let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data)
    {
      preferences = decoded
    } else {
      preferences = AppPreferences()
    }
    ExperimentalFeatures.shared.features = preferences.experimentalFeatures
    L10n.setLanguage(preferences.appLanguage)
  }

  private func save() {
    ExperimentalFeatures.shared.features = preferences.experimentalFeatures
    L10n.setLanguage(preferences.appLanguage)
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(preferences) {
      try? data.write(to: url, options: .atomic)
    }
  }
}
