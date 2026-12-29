// Copyright 2026 Google LLC
//
// Delta 2.0 Unlocked Features, PurchaseManager, RevenueCatManager,
// ExperimentalFeatures (all 15 official Delta features), Alternate App Icons
// (including Patrons & Patrons - Button Pack), Cheat Codes, WFC Servers,
// Patron DLC Events, and Nintendo DS + DSi BIOS support — with all Patreon /
// donation / IAP requirements permanently removed.

import Combine
import Foundation
import SwiftUI

public extension Color {
  static let deltaPurple = Color(
    .sRGB, red: 138.0 / 255.0, green: 43.0 / 255.0, blue: 226.0 / 255.0, opacity: 1.0)
}

// MARK: - PurchaseManager & RevenueCatManager (All Unlocked, Zero Donation Gate)

@MainActor
public final class PurchaseManager: ObservableObject {
  public static let shared = PurchaseManager()

  @Published public private(set) var isActivePatron: Bool = true

  public var isExperimentalFeaturesAvailable: Bool { true }
  public var supportsExperimentalFeatures: Bool { true }
  public var isPatronIconsAvailable: Bool { true }

  private init() {}

  public func updateIsActivePatron() {
    isActivePatron = true
  }

  public func update() {
    // No-op: experimental features are permanently unlocked and never disabled.
  }
}

@MainActor
public final class RevenueCatManager: ObservableObject {
  public static let shared = RevenueCatManager()

  @Published public private(set) var isStarted: Bool = false

  public var hasBetaAccess: Bool { true }
  public var hasPastBetaAccess: Bool { true }

  private init() {}

  public func start() async throws {
    isStarted = true
  }
}

// MARK: - ExperimentalFeatures (All 15 Official Delta Experimental Features)

public struct ExperimentalFeatureItem: Identifiable, Codable, Equatable, Sendable {
  public var key: String
  public var name: String
  public var summary: String
  public var detailedDescription: String?
  public var isEnabled: Bool
  public var options: [String: String]

  public var id: String { key }

  public init(
    key: String, name: String, summary: String, detailedDescription: String? = nil,
    isEnabled: Bool = false, options: [String: String] = [:]
  ) {
    self.key = key
    self.name = name
    self.summary = summary
    self.detailedDescription = detailedDescription
    self.isEnabled = isEnabled
    self.options = options
  }

  public var localizedName: String {
    switch key {
    case "airPlaySkins": return L10n.tr(.expAirPlaySkinsName)
    case "showStatusBar": return L10n.tr(.expShowStatusBarName)
    case "toastNotifications": return L10n.tr(.expToastNotificationsName)
    case "reviewSaveStates": return L10n.tr(.expReviewSaveStatesName)
    case "repairDatabase": return L10n.tr(.expRepairDatabaseName)
    case "skinDebugging": return L10n.tr(.expSkinDebuggingName)
    case "reverseScreens": return L10n.tr(.expReverseScreensName)
    case "showTouches": return L10n.tr(.expShowTouchesName)
    case "metal": return L10n.tr(.expMetalName)
    case "Lu": return "Lu"
    case "showWhatsNew": return L10n.tr(.expShowWhatsNewName)
    case "screenshotsAlbum": return L10n.tr(.expScreenshotsAlbumName)
    case "operatorDevice": return "Epilogue Operator"
    case "libraryExport": return L10n.tr(.expLibraryExportName)
    case "customFilters": return L10n.tr(.expCustomFiltersName)
    default: return name
    }
  }

  public var localizedSummary: String {
    switch key {
    case "airPlaySkins": return L10n.tr(.expAirPlaySkinsSummary)
    case "showStatusBar": return L10n.tr(.expShowStatusBarSummary)
    case "toastNotifications": return L10n.tr(.expToastNotificationsSummary)
    case "reviewSaveStates": return L10n.tr(.expReviewSaveStatesSummary)
    case "repairDatabase": return L10n.tr(.expRepairDatabaseSummary)
    case "skinDebugging": return L10n.tr(.expSkinDebuggingSummary)
    case "reverseScreens": return L10n.tr(.expReverseScreensSummary)
    case "showTouches": return L10n.tr(.expShowTouchesSummary)
    case "metal": return L10n.tr(.expMetalSummary)
    case "Lu": return L10n.tr(.expLuSummary)
    case "showWhatsNew": return L10n.tr(.expShowWhatsNewSummary)
    case "screenshotsAlbum": return L10n.tr(.expScreenshotsAlbumSummary)
    case "operatorDevice": return L10n.tr(.expOperatorDeviceSummary)
    case "libraryExport": return L10n.tr(.expLibraryExportSummary)
    case "customFilters": return L10n.tr(.expCustomFiltersSummary)
    default: return summary
    }
  }

  public var localizedDetailedDescription: String? {
    if key == "Lu" { return L10n.tr(.expLuDetailed) }
    return detailedDescription
  }

  public static func localizedOptionKey(_ optionKey: String) -> String {
    switch optionKey {
    case "duration": return L10n.tr(.expOptDuration)
    case "stateSave": return L10n.tr(.expOptStateSave)
    case "stateLoad": return L10n.tr(.expOptStateLoad)
    case "fastForward": return L10n.tr(.expOptFastForward)
    case "showHitBoxes": return L10n.tr(.expOptShowHitBoxes)
    case "ignoreSafeAreas": return L10n.tr(.expOptIgnoreSafeAreas)
    case "shader": return L10n.tr(.expOptShader)
    default: return optionKey
    }
  }

  public static func localizedOptionValue(_ optionValue: String) -> String {
    switch optionValue {
    case "On": return L10n.tr(.on)
    case "Off": return L10n.tr(.off)
    default: return optionValue
    }
  }
}

@MainActor
public final class ExperimentalFeatures: ObservableObject {
  public static let shared = ExperimentalFeatures()

  @Published public var features: [ExperimentalFeatureItem] = ExperimentalFeatures.defaultFeatures()

  public nonisolated static func defaultFeatures() -> [ExperimentalFeatureItem] {
    [
      ExperimentalFeatureItem(
        key: "airPlaySkins",
        name: "AirPlay Skins",
        summary: "Customize the appearance of games when AirPlaying to your TV.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "showStatusBar",
        name: "Show Status Bar",
        summary: "Enable to show the Status Bar during gameplay.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "toastNotifications",
        name: "Toast Notifications",
        summary:
          "Show toast notifications as a confirmation for various actions, such as saving your game or loading a save state.",
        isEnabled: true,
        options: ["duration": "1.5s", "stateSave": "On", "stateLoad": "On", "fastForward": "On"]
      ),
      ExperimentalFeatureItem(
        key: "reviewSaveStates",
        name: "Review Save States",
        summary:
          "Review recent Save States to make sure they are associated with the correct game.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "repairDatabase",
        name: "Repair Database",
        summary: "Repair invalid relationships in Delta's game database on next app launch.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "skinDebugging",
        name: "Skin Debugging",
        summary: "Enable features useful for mapping controller skins.",
        isEnabled: false,
        options: ["showHitBoxes": "Off", "ignoreSafeAreas": "Off"]
      ),
      ExperimentalFeatureItem(
        key: "reverseScreens",
        name: "Reverse Controller Skin Screens",
        summary:
          "Dynamically reverse the order of screen inputFrames in controller skins. Can be used to “flip” between DS screens.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "showTouches",
        name: "Show Touches",
        summary: "Visually show touches. Useful for screen recordings and tutorials.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "metal",
        name: "Metal Renderer",
        summary: "Use Metal to render games instead of OpenGL ES. Does not apply to N64 games.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "Lu",
        name: "Lu",
        summary:
          "Ask Lu questions about your games to receive helpful tips, strategies, and interesting facts tailored to the games you're playing.",
        detailedDescription:
          "Lu learns from your questions and preferences to provide personalized advice for the games you're playing.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "showWhatsNew",
        name: "Show What’s New",
        summary: "Enable this to show What’s New on next launch.",
        isEnabled: false
      ),
      ExperimentalFeatureItem(
        key: "screenshotsAlbum",
        name: "Delta Screenshots Album",
        summary: "Save game screenshots to dedicated “Delta Screenshots” album.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "operatorDevice",
        name: "Epilogue Operator",
        summary:
          "Enable support for Epilogue Operator devices to play games directly from cartridges. Requires an app restart to take effect.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "libraryExport",
        name: "Library Export",
        summary:
          "Allow other apps to fetch your game library via the “delta://gameInfo?scheme=<callerScheme>” URL request.",
        isEnabled: true
      ),
      ExperimentalFeatureItem(
        key: "customFilters",
        name: "Custom Filters",
        summary:
          "Recreate the look of original CRT TVs and handheld screens with Core Image shaders, or import your own shader files.",
        isEnabled: true,
        options: ["shader": "CRT Pixellate"]
      ),
    ]
  }

  public var allFeatures: [ExperimentalFeatureItem] {
    features.sorted { $0.name < $1.name }
  }

  public func isEnabled(_ key: String) -> Bool {
    features.first(where: { $0.key == key })?.isEnabled ?? false
  }

  public func setEnabled(_ key: String, _ enabled: Bool) {
    guard let idx = features.firstIndex(where: { $0.key == key }) else { return }
    features[idx].isEnabled = enabled
  }
}

// MARK: - Alternate App Icons (All 19 Official Delta Icons Unlocked)

public enum DeltaIconSection: String, CaseIterable, Codable, Identifiable, Sendable {
  case glass
  case modern
  case classic
  case patrons
  case patronsButtonPack

  public var id: String { rawValue }

  public var localizedName: String {
    switch self {
    case .glass: return L10n.tr(.iconSectionGlass)
    case .modern: return L10n.tr(.iconSectionModern)
    case .classic: return L10n.tr(.iconSectionClassic)
    case .patrons: return L10n.tr(.iconSectionPatrons)
    case .patronsButtonPack: return L10n.tr(.iconSectionPatronsButtonPack)
    }
  }

  /// All icon sections are unlocked without Patreon/donation.
  public var isPatronExclusive: Bool { false }
}

public struct DeltaAppIcon: Identifiable, Hashable, Codable, Sendable {
  public var id: String { imageName }
  public var name: String
  public var imageName: String
  public var section: DeltaIconSection
  public var credit: String?
  public var accentHex: UInt32

  public var localizedName: String {
    switch imageName {
    case "AppIcon": return L10n.tr(.iconNameDefault)
    case "DeltaRed": return L10n.tr(.iconNamePhotoEditor)
    case "BrokenIcon": return L10n.tr(.iconNameBroken)
    case "OriginalIcon": return L10n.tr(.iconNameOriginal)
    default: return name
    }
  }

  public static let allIcons: [DeltaAppIcon] = [
    DeltaAppIcon(name: "Default", imageName: "AppIcon", section: .glass, accentHex: 0x8A2BE2),
    DeltaAppIcon(name: "Delta", imageName: "ModernIcon", section: .modern, accentHex: 0x7C3AED),
    DeltaAppIcon(
      name: "Photo Editor", imageName: "DeltaRed", section: .modern, accentHex: 0xEF4444),
    DeltaAppIcon(name: "GBA4iOS", imageName: "GBA4iOS", section: .modern, accentHex: 0x6D28D9),
    DeltaAppIcon(name: "Broken", imageName: "BrokenIcon", section: .classic, accentHex: 0x4C1D95),
    DeltaAppIcon(
      name: "Original", imageName: "OriginalIcon", section: .classic, accentHex: 0x9333EA),
    DeltaAppIcon(
      name: "Delta Gold", imageName: "DeltaGold", section: .patrons, accentHex: 0xF59E0B),
    DeltaAppIcon(
      name: "Halogenide", imageName: "Halogenide", section: .patrons,
      credit: "Sebastiaan de With (Halide)", accentHex: 0x3B82F6),
    DeltaAppIcon(
      name: "Ketchup", imageName: "KetchupIcon", section: .patrons, credit: "Ben McCarthy",
      accentHex: 0xDC2626),
    DeltaAppIcon(
      name: "Microchip", imageName: "MicrochipIcon", section: .patrons, credit: "Sean Fletcher",
      accentHex: 0x10B981),
    DeltaAppIcon(
      name: "NES", imageName: "NESIcon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0xE11D48),
    DeltaAppIcon(
      name: "SNES", imageName: "SNESIcon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0x7C3AED),
    DeltaAppIcon(
      name: "N64", imageName: "N64Icon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0x2563EB),
    DeltaAppIcon(
      name: "GBC", imageName: "GBCIcon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0x6D28D9),
    DeltaAppIcon(
      name: "GBC (Dandelion)", imageName: "GBCIcon_Dandelion", section: .patronsButtonPack,
      credit: "Louie Mantia", accentHex: 0xEAB308),
    DeltaAppIcon(
      name: "GBC (Berry)", imageName: "GBCIcon_Berry", section: .patronsButtonPack,
      credit: "Louie Mantia", accentHex: 0xEC4899),
    DeltaAppIcon(
      name: "GBC (Teal)", imageName: "GBCIcon_Teal", section: .patronsButtonPack,
      credit: "Louie Mantia", accentHex: 0x0D9488),
    DeltaAppIcon(
      name: "GBC (Kiwi)", imageName: "GBCIcon_Kiwi", section: .patronsButtonPack,
      credit: "Louie Mantia", accentHex: 0x84CC16),
    DeltaAppIcon(
      name: "Game Boy", imageName: "GBIcon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0x64748B),
    DeltaAppIcon(
      name: "GBA", imageName: "GBAIcon", section: .patronsButtonPack, credit: "Louie Mantia",
      accentHex: 0x4F46E5),
  ]
}

// MARK: - Cheat Codes (Game Genie, Pro Action Replay, GameShark, CodeBreaker)

public enum DeltaCheatFormat: String, CaseIterable, Codable, Identifiable, Sendable {
  case gameGenie = "Game Genie"
  case actionReplay = "Pro Action Replay"
  case gameShark = "GameShark"
  case codeBreaker = "CodeBreaker"

  public var id: String { rawValue }
}

public struct DeltaCheatCode: Identifiable, Codable, Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var code: String
  public var format: DeltaCheatFormat
  public var isEnabled: Bool

  public init(
    id: UUID = UUID(), name: String, code: String, format: DeltaCheatFormat = .gameShark,
    isEnabled: Bool = true
  ) {
    self.id = id
    self.name = name
    self.code = code
    self.format = format
    self.isEnabled = isEnabled
  }
}

// MARK: - DLC / Patron Events (Unlocked without Patron check)

public struct DeltaDLCEvent: Identifiable, Codable, Equatable, Sendable {
  public var id: String
  public var name: String
  public var summary: String
  public var isPatronEvent: Bool
  public var isClaimed: Bool

  public var localizedName: String {
    switch id {
    case "aurora-ticket": return L10n.tr(.dlcAuroraTicketName)
    case "mystic-ticket": return L10n.tr(.dlcMysticTicketName)
    case "old-sea-map": return L10n.tr(.dlcOldSeaMapName)
    case "eon-ticket": return L10n.tr(.dlcEonTicketName)
    default: return name
    }
  }

  public var localizedSummary: String {
    switch id {
    case "aurora-ticket": return L10n.tr(.dlcAuroraTicketSummary)
    case "mystic-ticket": return L10n.tr(.dlcMysticTicketSummary)
    case "old-sea-map": return L10n.tr(.dlcOldSeaMapSummary)
    case "eon-ticket": return L10n.tr(.dlcEonTicketSummary)
    default: return summary
    }
  }

  public static let allEvents: [DeltaDLCEvent] = [
    DeltaDLCEvent(
      id: "aurora-ticket",
      name: "Aurora Ticket (Birth Island)",
      summary: "Unlocks the ferry to Birth Island to encounter Deoxys.",
      isPatronEvent: true,
      isClaimed: false
    ),
    DeltaDLCEvent(
      id: "mystic-ticket",
      name: "Mystic Ticket (Navel Rock)",
      summary: "Unlocks the ferry to Navel Rock to encounter Lugia and Ho-Oh.",
      isPatronEvent: true,
      isClaimed: false
    ),
    DeltaDLCEvent(
      id: "old-sea-map",
      name: "Old Sea Map (Faraway Island)",
      summary: "Unlocks travel to Faraway Island to encounter Mew.",
      isPatronEvent: true,
      isClaimed: false
    ),
    DeltaDLCEvent(
      id: "eon-ticket",
      name: "Eon Ticket (Southern Island)",
      summary: "Unlocks Southern Island to catch Latios or Latias.",
      isPatronEvent: false,
      isClaimed: false
    ),
  ]
}

// MARK: - Nintendo DS WFC Online Multiplayer Servers & DS / DSi BIOS

public struct DeltaWFCServer: Identifiable, Codable, Equatable, Sendable {
  public var id: String { dns }
  public var name: String
  public var dns: String
  public var details: String

  public var localizedDetails: String {
    switch dns {
    case "167.86.108.126": return L10n.tr(.wfcWiimmfiDetails)
    case "172.104.88.237": return L10n.tr(.wfcAltWFCDetails)
    case "178.62.43.212": return L10n.tr(.wfcKaeruDetails)
    default: return details
    }
  }

  public static let knownServers: [DeltaWFCServer] = [
    DeltaWFCServer(
      name: "Wiimmfi", dns: "167.86.108.126",
      details: "Most popular Nintendo WFC replacement server."),
    DeltaWFCServer(
      name: "AltWFC / WFCZwei", dns: "172.104.88.237",
      details: "Community-hosted Nintendo DS WFC server."),
    DeltaWFCServer(
      name: "Kaeru WFC", dns: "178.62.43.212",
      details: "Supports Flipnote Hatena and classic DS Wi-Fi games."),
  ]
}

public struct DeltaBIOSFile: Identifiable, Equatable, Sendable {
  public var id: String { filename }
  public var filename: String
  public var systemName: String
  public var isDSi: Bool
  public var expectedSizeDescription: String

  public var localizedExpectedSizeDescription: String {
    switch filename {
    case "bios7.bin": return L10n.tr(.bios16KBFreeBIOS)
    case "bios9.bin": return L10n.tr(.bios4KBFreeBIOS)
    case "firmware.bin": return L10n.tr(.bios128To512KBOptional)
    case "dsi_bios7.bin", "dsi_bios9.bin": return L10n.tr(.bios64KBOptional)
    case "dsi_firmware.bin": return L10n.tr(.bios128KBOptional)
    case "dsi_nand.bin": return L10n.tr(.bios240MBOptional)
    default: return expectedSizeDescription
    }
  }

  public static let allBIOSFiles: [DeltaBIOSFile] = [
    DeltaBIOSFile(
      filename: "bios7.bin", systemName: "Nintendo DS", isDSi: false,
      expectedSizeDescription: "16 KB (Optional — Built-in FreeBIOS active)"),
    DeltaBIOSFile(
      filename: "bios9.bin", systemName: "Nintendo DS", isDSi: false,
      expectedSizeDescription: "4 KB (Optional — Built-in FreeBIOS active)"),
    DeltaBIOSFile(
      filename: "firmware.bin", systemName: "Nintendo DS", isDSi: false,
      expectedSizeDescription: "128/256/512 KB (Optional)"),
    DeltaBIOSFile(
      filename: "dsi_bios7.bin", systemName: "Nintendo DSi", isDSi: true,
      expectedSizeDescription: "64 KB (Optional)"),
    DeltaBIOSFile(
      filename: "dsi_bios9.bin", systemName: "Nintendo DSi", isDSi: true,
      expectedSizeDescription: "64 KB (Optional)"),
    DeltaBIOSFile(
      filename: "dsi_firmware.bin", systemName: "Nintendo DSi", isDSi: true,
      expectedSizeDescription: "128 KB (Optional)"),
    DeltaBIOSFile(
      filename: "dsi_nand.bin", systemName: "Nintendo DSi", isDSi: true,
      expectedSizeDescription: "240 MB (Optional)"),
  ]
}
