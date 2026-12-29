// Copyright 2026 Google LLC

import Foundation

public struct GamepadLayout: Equatable, Sendable {
  public var faceButtons: [VirtualButton]
  public var shoulderButtons: [VirtualButton]
  public var hasStartSelect: Bool
  public var faceLabels: [VirtualButton: String]
}

/// Systems supported by Delta (NES, SNES, N64, GBC/GB, GBA, DS, Genesis + CHIP-8).
public enum GameSystem: String, CaseIterable, Codable, Sendable, Identifiable {
  case nes
  case snes
  case n64
  case gbc
  case gb
  case gba
  case nds
  case genesis = "md"
  case masterSystem = "sms"
  case gameGear = "gg"
  case pcEngine = "pce"
  case psx
  case chip8

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .nes: return "Nintendo (NES)"
    case .snes: return "Super Nintendo"
    case .n64: return "Nintendo 64"
    case .gbc: return "Game Boy Color"
    case .gb: return "Game Boy"
    case .gba: return "Game Boy Advance"
    case .nds: return "Nintendo DS"
    case .genesis: return "Sega Genesis"
    case .masterSystem: return "Master System"
    case .gameGear: return "Game Gear"
    case .pcEngine: return "PC Engine"
    case .psx: return "PlayStation"
    case .chip8: return "CHIP-8"
    }
  }

  public var shortName: String {
    switch self {
    case .nes: return "NES"
    case .snes: return "SNES"
    case .n64: return "N64"
    case .gbc: return "GBC"
    case .gb: return "GB"
    case .gba: return "GBA"
    case .nds: return "DS"
    case .genesis: return "MD"
    case .masterSystem: return "SMS"
    case .gameGear: return "GG"
    case .pcEngine: return "PCE"
    case .psx: return "PS1"
    case .chip8: return "CHIP-8"
    }
  }

  /// Library filter groups.
  public var category: GameSystem {
    switch self {
    case .gbc: return .gb
    case .masterSystem, .gameGear: return .genesis
    default: return self
    }
  }

  public var fileExtensions: [String] {
    switch self {
    case .gba: return ["gba"]
    case .gb: return ["gb"]
    case .gbc: return ["gbc"]
    case .nes: return ["nes"]
    case .snes: return ["sfc", "smc"]
    case .n64: return ["n64", "z64", "v64"]
    case .genesis: return ["md", "gen", "smd"]
    case .masterSystem: return ["sms"]
    case .gameGear: return ["gg"]
    case .pcEngine: return ["pce"]
    case .nds: return ["nds", "dsi"]
    case .psx: return ["cue", "chd", "pbp", "psx"]
    case .chip8: return ["ch8", "c8"]
    }
  }

  public static let allExtensions: Set<String> = Set(allCases.flatMap { $0.fileExtensions })

  public static func detect(fileExtension ext: String) -> GameSystem? {
    let lower = ext.lowercased()
    return allCases.first { $0.fileExtensions.contains(lower) }
  }

  public static func detect(url: URL) -> GameSystem? {
    detect(fileExtension: url.pathExtension)
  }

  /// Statically linked core that can run this system with zero downloads.
  public var builtinCoreID: String? { self == .chip8 ? "chip8" : nil }

  public var deltaBuiltinCoreID: String? {
    switch self {
    case .nes: return "nes"
    case .snes: return "snes"
    case .n64: return "n64"
    case .gb, .gbc: return "gbc"
    case .gba: return "gba"
    case .nds: return "ds"
    case .genesis, .masterSystem, .gameGear: return "genesis"
    case .chip8: return "chip8"
    case .pcEngine, .psx:
      return nil
    }
  }

  public var dynamicCoreNames: [String] {
    switch self {
    case .gba: return ["mgba_libretro_ios", "vbam_libretro_ios"]
    case .gb, .gbc: return ["gambatte_libretro_ios", "mgba_libretro_ios"]
    case .nes: return ["fceumm_libretro_ios", "nestopia_libretro_ios"]
    case .snes: return ["snes9x_libretro_ios", "bsnes_libretro_ios"]
    case .n64: return ["mupen64plus_next_libretro_ios"]
    case .genesis, .masterSystem, .gameGear:
      return ["genesis_plus_gx_libretro_ios", "picodrive_libretro_ios"]
    case .pcEngine: return ["mednafen_pce_fast_libretro_ios"]
    case .nds: return ["melonds_libretro_ios", "desmume_libretro_ios"]
    case .psx: return ["pcsx_rearmed_libretro_ios", "swanstation_libretro_ios"]
    case .chip8: return []
    }
  }

  public var defaultAspectRatio: Double {
    switch self {
    case .gba: return 240.0 / 160.0
    case .gb, .gbc, .gameGear: return 160.0 / 144.0
    case .nds: return 256.0 / 384.0
    case .chip8: return 2.0
    default: return 4.0 / 3.0
    }
  }

  public var prefersConsoleShell: Bool {
    switch self {
    case .gba, .gb, .gbc, .chip8, .nes, .snes, .n64, .nds, .genesis: return true
    default: return false
    }
  }

  public var gamepadLayout: GamepadLayout {
    switch self {
    case .gba:
      return GamepadLayout(
        faceButtons: [.b, .a], shoulderButtons: [.l, .r], hasStartSelect: true,
        faceLabels: [.a: "A", .b: "B"])
    case .gb, .gbc, .nes, .masterSystem, .gameGear, .pcEngine:
      return GamepadLayout(
        faceButtons: [.b, .a], shoulderButtons: [], hasStartSelect: true,
        faceLabels: self == .pcEngine ? [.a: "I", .b: "II"] : [.a: "A", .b: "B"])
    case .snes, .nds, .n64:
      return GamepadLayout(
        faceButtons: [.y, .x, .b, .a], shoulderButtons: [.l, .r], hasStartSelect: true,
        faceLabels: [.a: "A", .b: "B", .x: "X", .y: "Y"])
    case .genesis:
      return GamepadLayout(
        faceButtons: [.y, .b, .a], shoulderButtons: [], hasStartSelect: true,
        faceLabels: [.y: "A", .b: "B", .a: "C"])
    case .psx:
      return GamepadLayout(
        faceButtons: [.y, .x, .b, .a], shoulderButtons: [.l, .r, .l2, .r2],
        hasStartSelect: true,
        faceLabels: [.x: "△", .a: "○", .b: "✕", .y: "□"])
    case .chip8:
      return GamepadLayout(
        faceButtons: [.b, .a], shoulderButtons: [.l, .r], hasStartSelect: true,
        faceLabels: [.a: "5", .b: "0"])
    }
  }
}
