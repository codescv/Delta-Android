// Copyright 2026 Google LLC

import CoreGraphics
import Foundation

public struct SkinColor: Hashable, Codable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  public init(argb: UInt32) {
    alpha = Double((argb >> 24) & 0xFF) / 255
    red = Double((argb >> 16) & 0xFF) / 255
    green = Double((argb >> 8) & 0xFF) / 255
    blue = Double(argb & 0xFF) / 255
  }

  public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

  /// Same hue scaled towards black (factor < 1), used for pressed button faces.
  public func scaled(_ factor: Double) -> SkinColor {
    SkinColor(
      red: min(red * factor, 1), green: min(green * factor, 1), blue: min(blue * factor, 1),
      alpha: alpha)
  }

  /// Legible label color (near-black or near-white) on top of this color.
  public var contrastingIcon: SkinColor {
    luminance > 0.55 ? SkinColor(argb: 0xFF1A_1A1E) : SkinColor(argb: 0xFFF7_F7FA)
  }
}

public struct GBASkinPalette: Hashable, Codable, Sendable {
  public var shellTop: SkinColor
  public var shellBottom: SkinColor
  public var shellHighlight: SkinColor
  public var shellShadow: SkinColor
  public var bezel: SkinColor
  public var bezelText: SkinColor
  public var accent: SkinColor
  public var accentSecondary: SkinColor
  public var led: SkinColor
  public var cap: SkinColor
  public var capPressed: SkinColor
  public var capIcon: SkinColor
  public var face: SkinColor
  public var facePressed: SkinColor
  public var faceIcon: SkinColor
  public var faceStroke: SkinColor
  public var active: SkinColor
  public var activeIcon: SkinColor
  public var ring: SkinColor
  public var track: SkinColor
}

/// Speaker grille / shell art style drawn on the console body for each system.
public enum GBASpeakerStyle: String, Codable, Sendable {
  case agbDiagonal, spDots
  case nesHorizontal, snesVent, n64Prong, gbcDots, dsDualHinge, genesisArc, chip8Grille
}

public enum GBASkin: String, CaseIterable, Codable, Identifiable, Sendable {
  case classicGlass
  case indigo
  case glacierClear
  case atomicPurple
  case spiceOrange
  case matteMidnight
  case platinumSP
  case famicom
  case emerald

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .classicGlass: return "Classic Glass"
    case .indigo: return "Indigo"
    case .glacierClear: return "Glacier Clear"
    case .atomicPurple: return "Atomic Purple"
    case .spiceOrange: return "Spice Orange"
    case .matteMidnight: return "Matte Midnight"
    case .platinumSP: return "Platinum SP"
    case .famicom: return "Famicom"
    case .emerald: return "Emerald"
    }
  }

  public var badge: String { self == .platinumSP ? "GBA SP" : "GAME BOY ADVANCE" }
  public var speakerStyle: GBASpeakerStyle { self == .platinumSP ? .spDots : .agbDiagonal }
  public var drawsConsoleArt: Bool { self != .classicGlass }

  public var palette: GBASkinPalette {
    let c = SkinColor.init(argb:)
    switch self {
    case .classicGlass:
      return GBASkinPalette(
        shellTop: c(0xFF2A_2D34), shellBottom: c(0xFF16_181D), shellHighlight: c(0x59FF_FFFF),
        shellShadow: c(0x3300_0000), bezel: c(0xFF0B_0C0F), bezelText: c(0xB3FF_FFFF),
        accent: c(0x80FF_FFFF), accentSecondary: c(0x4DFF_FFFF), led: c(0xFF39_FF6A),
        cap: c(0x80FF_FFFF), capPressed: c(0x8000_0000), capIcon: c(0xCC00_0000),
        face: c(0x80FF_FFFF), facePressed: c(0x8000_0000), faceIcon: c(0xCC00_0000),
        faceStroke: c(0x33FF_FFFF), active: c(0xBFFF_9900), activeIcon: c(0xE6FF_FFFF),
        ring: c(0x1AFF_FFFF), track: c(0x20FF_FFFF))
    case .indigo:
      return GBASkinPalette(
        shellTop: c(0xFF5B_4B9E), shellBottom: c(0xFF41_337A), shellHighlight: c(0xFF7D_6EC4),
        shellShadow: c(0xFF26_1D52), bezel: c(0xFF1C_1A2B), bezelText: c(0xFFB9_B3DE),
        accent: c(0xFF9A_8FE0), accentSecondary: c(0xFFCB_C5F0), led: c(0xFF3D_FF6E),
        cap: c(0xFFDC_E0EA), capPressed: c(0xFFA3_A9BD), capIcon: c(0xFF2A_2C35),
        face: c(0xFFDC_E0EA), facePressed: c(0xFFA3_A9BD), faceIcon: c(0xFF2A_2C35),
        faceStroke: c(0x6626_1D52), active: c(0xFFFF_B238), activeIcon: c(0xFF2A_1700),
        ring: c(0xFF34_286C), track: c(0xFFC4_C9D8))
    case .glacierClear:
      return GBASkinPalette(
        shellTop: c(0xD9AE_E0F2), shellBottom: c(0xCC6F_B6D6), shellHighlight: c(0xFFE8_F8FF),
        shellShadow: c(0xFF3A_86A8), bezel: c(0xFF1C_3340), bezelText: c(0xFFBD_EEFF),
        accent: c(0xFF22_B8C2), accentSecondary: c(0xFFE6_FBFF), led: c(0xFF3D_FF6E),
        cap: c(0xFFF0_F9FD), capPressed: c(0xFFB4_D6E5), capIcon: c(0xFF1D_4A5E),
        face: c(0xFFF0_F9FD), facePressed: c(0xFFB4_D6E5), faceIcon: c(0xFF0B_5560),
        faceStroke: c(0xCC22_B8C2), active: c(0xFFFF_7A45), activeIcon: c(0xFF2B_0E00),
        ring: c(0xFF4F_9EC2), track: c(0xFFD3_ECF6))
    case .atomicPurple:
      return GBASkinPalette(
        shellTop: c(0xE68A_2BE2), shellBottom: c(0xE657_1D99), shellHighlight: c(0xFFBB_A0E4),
        shellShadow: c(0xFF34_225A), bezel: c(0xFF1A_1426), bezelText: c(0xFFD7_C6F5),
        accent: c(0xFFB6_9CFF), accentSecondary: c(0xFF4F_E3D0), led: c(0xFF3D_FF6E),
        cap: c(0xFF2E_2B33), capPressed: c(0xFF15_1318), capIcon: c(0xFFDC_D0F7),
        face: c(0xFFA4_8FD0), facePressed: c(0xFF6A_5696), faceIcon: c(0xFF1E_1430),
        faceStroke: c(0xCC4F_E3D0), active: c(0xFF4F_E3D0), activeIcon: c(0xFF06_2A26),
        ring: c(0xFF47_306B), track: c(0xFF3A_3542))
    case .spiceOrange:
      return GBASkinPalette(
        shellTop: c(0xFFF2_8C38), shellBottom: c(0xFFD9_661A), shellHighlight: c(0xFFFF_B37A),
        shellShadow: c(0xFF9C_4310), bezel: c(0xFF2B_1A12), bezelText: c(0xFFFF_D9B8),
        accent: c(0xFFFF_E0C2), accentSecondary: c(0xFF5A_2A0E), led: c(0xFF3D_FF6E),
        cap: c(0xFF2E_2622), capPressed: c(0xFF15_110F), capIcon: c(0xFFFF_D2A8),
        face: c(0xFF3A_2E28), facePressed: c(0xFF1C_1612), faceIcon: c(0xFFFF_C48A),
        faceStroke: c(0x99FF_E0C2), active: c(0xFF3D_D6FF), activeIcon: c(0xFF00_222B),
        ring: c(0xFFB0_520F), track: c(0xFF4A_3A32))
    case .matteMidnight:
      return GBASkinPalette(
        shellTop: c(0xFF15_151C), shellBottom: c(0xFF05_0508), shellHighlight: c(0xFF26_2633),
        shellShadow: c(0xFF00_0000), bezel: c(0xFF00_0000), bezelText: c(0xFF5A_6BA8),
        accent: c(0xFF2B_3F8F), accentSecondary: c(0xFF1F_A3B8), led: c(0xFF1E_9A4A),
        cap: c(0xFF12_1218), capPressed: c(0xFF24_367A), capIcon: c(0xFF84_90BD),
        face: c(0xFF12_1218), facePressed: c(0xFF24_367A), faceIcon: c(0xFF8C_9AD0),
        faceStroke: c(0x992B_3F8F), active: c(0xFF1F_A3B8), activeIcon: c(0xFF00_0000),
        ring: c(0xFF07_070B), track: c(0xFF0E_0E14))
    case .platinumSP:
      return GBASkinPalette(
        shellTop: c(0xFFE4_E7EB), shellBottom: c(0xFFA6_ABB4), shellHighlight: c(0xFFF8_F9FB),
        shellShadow: c(0xFF6E_747E), bezel: c(0xFF14_1619), bezelText: c(0xFFC9_CDD3),
        accent: c(0xFF5A_626E), accentSecondary: c(0xFFFF_FFFF), led: c(0xFF3D_FF6E),
        cap: c(0xFF3A_3F47), capPressed: c(0xFF1E_2126), capIcon: c(0xFFE9_ECF0),
        face: c(0xFF3A_3F47), facePressed: c(0xFF1E_2126), faceIcon: c(0xFFF2_F4F7),
        faceStroke: c(0x99FF_FFFF), active: c(0xFF3F_A9F5), activeIcon: c(0xFF04_1320),
        ring: c(0xFF8A_9099), track: c(0xFF4A_5059))
    case .famicom:
      return GBASkinPalette(
        shellTop: c(0xFFF3_EAD3), shellBottom: c(0xFFE0_D0A8), shellHighlight: c(0xFFFF_F9E8),
        shellShadow: c(0xFFAF_9B6C), bezel: c(0xFF2A_1D1A), bezelText: c(0xFFE6_D29A),
        accent: c(0xFF8E_1B26), accentSecondary: c(0xFFC9_A548), led: c(0xFF3D_FF6E),
        cap: c(0xFF34_312F), capPressed: c(0xFF18_1615), capIcon: c(0xFFF3_EAD3),
        face: c(0xFF9E_1C2A), facePressed: c(0xFF62_0F18), faceIcon: c(0xFFF8_EACB),
        faceStroke: c(0xFFC9_A548), active: c(0xFFFF_B300), activeIcon: c(0xFF2A_1A00),
        ring: c(0xFFCD_BA8A), track: c(0xFF4A_4542))
    case .emerald:
      return GBASkinPalette(
        shellTop: c(0xFF1F_8E63), shellBottom: c(0xFF0D_573C), shellHighlight: c(0xFF3F_BD88),
        shellShadow: c(0xFF06_3524), bezel: c(0xFF0A_1E16), bezelText: c(0xFFF2_C94C),
        accent: c(0xFFF2_C230), accentSecondary: c(0xFFFF_E48A), led: c(0xFF7C_FF9B),
        cap: c(0xFF1F_2B26), capPressed: c(0xFF0E_1512), capIcon: c(0xFFF2_D46A),
        face: c(0xFF26_362F), facePressed: c(0xFF11_1A16), faceIcon: c(0xFFFF_D54F),
        faceStroke: c(0xFFF2_C230), active: c(0xFF3D_E0FF), activeIcon: c(0xFF00_2A33),
        ring: c(0xFF0A_4631), track: c(0xFF2A_3832))
    }
  }
}

public struct ConsoleControlsLayout: Equatable, Sendable {
  public var dpad: CGRect
  public var faceButtons: [VirtualButton: CGRect]
  public var shoulderButtons: [VirtualButton: CGRect]
  public var start: CGRect
  public var select: CGRect
  public var menu: CGRect
  public var fastForward: CGRect
  public var powerLED: CGPoint
  public var badgeAnchor: CGPoint
  public var speaker: CGRect

  public var allTouchTargets: [CGRect] {
    [dpad, start, select, menu, fastForward] + Array(faceButtons.values)
      + Array(shoulderButtons.values)
  }

  public static func compute(
    in rect: CGRect, gamepad: GamepadLayout, landscape: Bool
  ) -> ConsoleControlsLayout {
    let w = rect.width
    let h = rect.height
    let unit = landscape ? min(h * 0.27, 150) : min(w * 0.36, max(h * 0.42, 1), 170)
    let dpadSize = unit
    let button = unit * (gamepad.faceButtons.count > 2 ? 0.40 : 0.46)
    let small = CGSize(width: max(unit * 0.42, 44), height: max(unit * 0.2, 30))
    let shoulder = CGSize(width: max(unit * 0.62, 60), height: max(unit * 0.26, 36))

    let dpadCenter: CGPoint
    let faceCenter: CGPoint
    if landscape {
      dpadCenter = CGPoint(x: rect.minX + max(w * 0.11, dpadSize * 0.65), y: rect.maxY - h * 0.32)
      faceCenter = CGPoint(x: rect.maxX - max(w * 0.11, dpadSize * 0.65), y: rect.maxY - h * 0.32)
    } else {
      dpadCenter = CGPoint(x: rect.minX + w * 0.25, y: rect.minY + h * 0.44)
      faceCenter = CGPoint(x: rect.minX + w * 0.75, y: rect.minY + h * 0.44)
    }
    let dpad = CGRect(
      x: dpadCenter.x - dpadSize / 2, y: dpadCenter.y - dpadSize / 2, width: dpadSize,
      height: dpadSize)

    var faces: [VirtualButton: CGRect] = [:]
    func circle(_ center: CGPoint, _ d: CGFloat) -> CGRect {
      CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
    }
    let spread = button * 1.04
    switch gamepad.faceButtons.count {
    case 4:
      faces[.x] = circle(CGPoint(x: faceCenter.x, y: faceCenter.y - spread), button)
      faces[.a] = circle(CGPoint(x: faceCenter.x + spread, y: faceCenter.y), button)
      faces[.b] = circle(CGPoint(x: faceCenter.x, y: faceCenter.y + spread), button)
      faces[.y] = circle(CGPoint(x: faceCenter.x - spread, y: faceCenter.y), button)
    case 3:
      let order = gamepad.faceButtons
      for (k, b) in order.enumerated() {
        let dx = CGFloat(k - 1) * button * 1.12
        let dy = CGFloat(1 - k) * button * 0.28
        faces[b] = circle(CGPoint(x: faceCenter.x + dx, y: faceCenter.y + dy), button)
      }
    default:
      let angle = 25.0 * Double.pi / 180
      let half = button * 0.66
      let dx = CGFloat(cos(angle)) * half
      let dy = CGFloat(sin(angle)) * half
      faces[.b] = circle(CGPoint(x: faceCenter.x - dx, y: faceCenter.y + dy), button)
      faces[.a] = circle(CGPoint(x: faceCenter.x + dx, y: faceCenter.y - dy), button)
    }

    var shoulders: [VirtualButton: CGRect] = [:]
    let shoulderY = landscape ? rect.minY + h * 0.06 : rect.minY + 8
    let hasShoulders = !gamepad.shoulderButtons.isEmpty
    if hasShoulders {
      shoulders[.l] = CGRect(
        x: rect.minX + 12, y: shoulderY, width: shoulder.width, height: shoulder.height)
      shoulders[.r] = CGRect(
        x: rect.maxX - 12 - shoulder.width, y: shoulderY, width: shoulder.width,
        height: shoulder.height)
      if gamepad.shoulderButtons.contains(.l2) {
        shoulders[.l2] = shoulders[.l]!.offsetBy(dx: shoulder.width + 8, dy: 0)
        shoulders[.r2] = shoulders[.r]!.offsetBy(dx: -(shoulder.width + 8), dy: 0)
      }
    }

    let bottomRowY = landscape ? rect.maxY - small.height - 14 : rect.minY + h * 0.80
    let select = CGRect(
      x: rect.midX - small.width - 8, y: bottomRowY, width: small.width, height: small.height)
    let start = CGRect(x: rect.midX + 8, y: bottomRowY, width: small.width, height: small.height)
    let roundSmall = max(unit * 0.26, 40)
    let ffCenter: CGPoint
    if landscape {
      ffCenter = CGPoint(x: rect.midX - roundSmall * 0.9, y: rect.minY + h * 0.08 + roundSmall / 2)
    } else {
      let insetX = rect.minX + 12 + shoulder.width + 12 + roundSmall / 2
      var y = shoulderY + shoulder.height / 2
      if gamepad.shoulderButtons.contains(.l2) {
        y = shoulderY + shoulder.height + 8 + roundSmall / 2
      }
      ffCenter = CGPoint(x: insetX, y: y)
    }
    let menuCenter = CGPoint(x: rect.maxX - (ffCenter.x - rect.minX), y: ffCenter.y)
    let fastForward = circle(ffCenter, roundSmall)
    let menu = circle(menuCenter, roundSmall)

    let ledY = landscape ? rect.minY + 10 : rect.minY + max(h * 0.13, 60)
    let powerLED = CGPoint(x: rect.minX + w * 0.75, y: ledY)
    let badgeAnchor = CGPoint(x: rect.minX + w * 0.25, y: ledY)
    let speakerSize = unit * 0.5
    let speaker = CGRect(
      x: rect.maxX - speakerSize - 18, y: rect.maxY - speakerSize - 14, width: speakerSize,
      height: speakerSize)

    return ConsoleControlsLayout(
      dpad: dpad, faceButtons: faces, shoulderButtons: shoulders, start: start, select: select,
      menu: menu, fastForward: fastForward, powerLED: powerLED, badgeAnchor: badgeAnchor,
      speaker: speaker)
  }
}

// MARK: - Multi-touch hit testing

extension ConsoleControlsLayout {
  /// Extra slop around the D-Pad within which a touch-down locks onto the D-Pad.
  public static let dpadLockSlop: CGFloat = 22
  /// Face-button hit radius as a multiple of the visual radius. Large enough that a thumb
  /// resting on the bridge between two adjacent buttons (e.g. B and A) presses both.
  public static let faceHitRadiusScale: CGFloat = 1.36
  /// Hit slop around capsule / small round buttons (L, R, Start, Select, Fast Forward).
  public static let smallButtonSlop: CGFloat = 10
  /// Hit slop around the Menu button.
  public static let menuSlop: CGFloat = 6

  /// Whether a touch that begins at `point` should lock onto the D-Pad.
  public func touchBeginsInDPad(_ point: CGPoint) -> Bool {
    dpad.insetBy(dx: -Self.dpadLockSlop, dy: -Self.dpadLockSlop).contains(point)
  }

  /// Whether `point` hits the Menu button.
  public func menuContains(_ point: CGPoint) -> Bool {
    menu.insetBy(dx: -Self.menuSlop, dy: -Self.menuSlop).contains(point)
  }

  /// Whether `point` lies on (or near) any on-screen control. Touches elsewhere pass through
  /// to the views underneath (e.g. the Nintendo DS touch screen).
  public func hitRegionContains(_ point: CGPoint) -> Bool {
    if touchBeginsInDPad(point) || menuContains(point) { return true }
    let slop = Self.smallButtonSlop + 8
    for rect in allTouchTargets where rect.insetBy(dx: -slop, dy: -slop).contains(point) {
      return true
    }
    return false
  }

  /// The buttons pressed by a single touch at `point` (in layout coordinates).
  ///
  /// - Parameters:
  ///   - dpadLocked: `true` when the touch began on the D-Pad (see `touchBeginsInDPad`). Such a
  ///     touch is routed exclusively to the D-Pad with no outer-radius cutoff, so the thumb can
  ///     slide past the ring without losing the direction.
  ///   - deadZone: D-Pad dead zone as a fraction of its radius.
  /// - Returns: The pressed buttons and whether the touch holds the Fast Forward button.
  public func buttons(
    at point: CGPoint, beganIn dpadLocked: Bool,
    deadZone: CGFloat = DPadGeometry.defaultDeadZone
  ) -> (buttons: JoypadButtons, holdFastForward: Bool) {
    let local = CGPoint(x: point.x - dpad.minX, y: point.y - dpad.minY)
    if dpadLocked {
      return (
        DPadGeometry.directions(
          at: local, in: dpad.size, deadZone: deadZone, clampToRadius: false),
        false
      )
    }
    var result: JoypadButtons = []
    if dpad.contains(point) {
      result.formUnion(DPadGeometry.directions(at: local, in: dpad.size, deadZone: deadZone))
    }
    for (button, rect) in faceButtons {
      let radius = min(rect.width, rect.height) / 2
      let dx = point.x - rect.midX
      let dy = point.y - rect.midY
      if (dx * dx + dy * dy).squareRoot() <= radius * Self.faceHitRadiusScale {
        result.insert(button)
      }
    }
    let slop = Self.smallButtonSlop
    for (button, rect) in shoulderButtons where rect.insetBy(dx: -slop, dy: -slop).contains(point) {
      result.insert(button)
    }
    if select.width > 0, select.insetBy(dx: -slop, dy: -slop).contains(point) {
      result.insert(.select)
    }
    if start.width > 0, start.insetBy(dx: -slop, dy: -slop).contains(point) {
      result.insert(.start)
    }
    let holdFastForward = fastForward.insetBy(dx: -slop, dy: -slop).contains(point)
    return (result, holdFastForward)
  }
}

// MARK: - Per-system Delta controller skins

extension GameSystem {
  /// The console family whose controller skins this system uses. GB shares GBC skins; the
  /// other Sega / misc. systems run on the Genesis core and share its skins.
  public var skinSystem: GameSystem {
    switch self {
    case .gb, .gbc: return .gbc
    case .genesis, .masterSystem, .gameGear, .pcEngine, .psx: return .genesis
    default: return self
    }
  }
}

/// A system-specific Delta controller skin: shell colors, bezel badge, console logo, speaker
/// art and (optionally) per-button face colors, e.g. the SNES 4-color or N64 A/B/C layout.
public struct DeltaControllerSkin: Identifiable, Codable, Hashable, Sendable {
  public var id: String
  public var system: GameSystem
  public var displayName: String
  /// Text drawn on the screen bezel, after "DELTA · ".
  public var badge: String
  /// Logo drawn on the console body.
  public var consoleLogo: String
  public var speakerStyle: GBASpeakerStyle
  public var drawsConsoleArt: Bool
  public var palette: GBASkinPalette
  /// Optional per-button face colors. Buttons not listed use `palette.face`.
  public var buttonFaceColors: [VirtualButton: SkinColor]

  public init(
    id: String, system: GameSystem, displayName: String, badge: String, consoleLogo: String,
    speakerStyle: GBASpeakerStyle, drawsConsoleArt: Bool = true, palette: GBASkinPalette,
    buttonFaceColors: [VirtualButton: SkinColor] = [:]
  ) {
    self.id = id
    self.system = system.skinSystem
    self.displayName = displayName
    self.badge = badge
    self.consoleLogo = consoleLogo
    self.speakerStyle = speakerStyle
    self.drawsConsoleArt = drawsConsoleArt
    self.palette = palette
    self.buttonFaceColors = buttonFaceColors
  }

  /// Wraps one of the classic Game Boy Advance skins.
  public init(gba skin: GBASkin) {
    self.init(
      id: "gba-" + skin.rawValue, system: .gba, displayName: skin.displayName, badge: skin.badge,
      consoleLogo: "GAME BOY ADVANCE", speakerStyle: skin.speakerStyle,
      drawsConsoleArt: skin.drawsConsoleArt, palette: skin.palette)
  }

  /// The matching `GBASkin`, if this is one of the Game Boy Advance skins.
  public var gbaSkin: GBASkin? {
    guard system == .gba, id.hasPrefix("gba-") else { return nil }
    return GBASkin(rawValue: String(id.dropFirst(4)))
  }

  /// Face color for `button`, falling back to the palette's face color.
  public func faceColor(for button: VirtualButton) -> SkinColor {
    buttonFaceColors[button] ?? palette.face
  }
}

/// Catalog of the built-in controller skins for every Delta system.
public enum SystemSkinCatalog {
  /// All built-in skins for `system` (normalized via `skinSystem`); the first is the default.
  public static func skins(for system: GameSystem) -> [DeltaControllerSkin] {
    switch system.skinSystem {
    case .nes: return nes
    case .snes: return snes
    case .n64: return n64
    case .gbc: return gbc
    case .gba: return gba
    case .nds: return nds
    case .chip8: return chip8
    default: return genesis
    }
  }

  public static func defaultSkin(for system: GameSystem) -> DeltaControllerSkin {
    skins(for: system)[0]
  }

  public static func skin(id: String, for system: GameSystem) -> DeltaControllerSkin? {
    skins(for: system).first { $0.id == id }
  }

  // swiftlint:disable function_parameter_count
  private static func pal(
    top: UInt32, bottom: UInt32, hi: UInt32, shadow: UInt32, bezel: UInt32, bezelText: UInt32,
    accent: UInt32, accent2: UInt32, led: UInt32, cap: UInt32, capP: UInt32, capIcon: UInt32,
    face: UInt32, faceP: UInt32, faceIcon: UInt32, faceStroke: UInt32, active: UInt32,
    activeIcon: UInt32, ring: UInt32, track: UInt32
  ) -> GBASkinPalette {
    let c = SkinColor.init(argb:)
    return GBASkinPalette(
      shellTop: c(top), shellBottom: c(bottom), shellHighlight: c(hi), shellShadow: c(shadow),
      bezel: c(bezel), bezelText: c(bezelText), accent: c(accent), accentSecondary: c(accent2),
      led: c(led), cap: c(cap), capPressed: c(capP), capIcon: c(capIcon), face: c(face),
      facePressed: c(faceP), faceIcon: c(faceIcon), faceStroke: c(faceStroke), active: c(active),
      activeIcon: c(activeIcon), ring: c(ring), track: c(track))
  }
  // swiftlint:enable function_parameter_count

  private static func colors(_ map: [VirtualButton: UInt32]) -> [VirtualButton: SkinColor] {
    map.mapValues { SkinColor(argb: $0) }
  }

  // MARK: Nintendo (NES)

  public static let nes: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "nes-standard", system: .nes, displayName: "Standard NES",
      badge: "NINTENDO ENTERTAINMENT SYSTEM", consoleLogo: "NINTENDO",
      speakerStyle: .nesHorizontal,
      palette: pal(
        top: 0xFFCF_CFCF, bottom: 0xFFA9_A9AB, hi: 0xFFED_EDED, shadow: 0xFF6B_6B6E,
        bezel: 0xFF14_1414, bezelText: 0xFFD9_D9D9, accent: 0xFFC8_102E, accent2: 0xFFD4_A82A,
        led: 0xFFFF_3030, cap: 0xFF23_2325, capP: 0xFF0E_0E0F, capIcon: 0xFFBD_BDBD,
        face: 0xFFC8_102E, faceP: 0xFF7E_0A1D, faceIcon: 0xFFFF_FFFF, faceStroke: 0xFF2A_2A2A,
        active: 0xFFFF_B400, activeIcon: 0xFF2A_1A00, ring: 0xFF8E_8E92, track: 0xFF3A_3A3C),
      buttonFaceColors: colors([.a: 0xFFC8_102E, .b: 0xFFC8_102E])),
    DeltaControllerSkin(
      id: "nes-famicom", system: .nes, displayName: "Famicom Red & Gold",
      badge: "FAMILY COMPUTER", consoleLogo: "FAMICOM", speakerStyle: .nesHorizontal,
      palette: pal(
        top: 0xFFF1_E6CC, bottom: 0xFFDC_CBA2, hi: 0xFFFF_F7E6, shadow: 0xFFA4_8F62,
        bezel: 0xFF5A_1620, bezelText: 0xFFE8_CF8A, accent: 0xFF8E_1B26, accent2: 0xFFC9_A548,
        led: 0xFFFF_3B3B, cap: 0xFF6B_1A22, capP: 0xFF3E_0E13, capIcon: 0xFFF1_E6CC,
        face: 0xFF8E_1B26, faceP: 0xFF56_101A, faceIcon: 0xFFF8_EACB, faceStroke: 0xFFC9_A548,
        active: 0xFFFF_C23D, activeIcon: 0xFF2A_1A00, ring: 0xFFB9_A57A, track: 0xFF4E_2328),
      buttonFaceColors: colors([.a: 0xFF8E_1B26, .b: 0xFF8E_1B26])),
    DeltaControllerSkin(
      id: "nes-midnight", system: .nes, displayName: "NES Midnight", badge: "NES MIDNIGHT",
      consoleLogo: "NINTENDO", speakerStyle: .nesHorizontal,
      palette: pal(
        top: 0xFF2A_2A2E, bottom: 0xFF14_1416, hi: 0xFF3C_3C42, shadow: 0xFF00_0000,
        bezel: 0xFF06_0607, bezelText: 0xFFE0_475B, accent: 0xFFB3_122E, accent2: 0xFF6E_6E74,
        led: 0xFFFF_2945, cap: 0xFF1A_1A1D, capP: 0xFF0A_0A0B, capIcon: 0xFFE0_475B,
        face: 0xFFB3_122E, faceP: 0xFF6A_0A1B, faceIcon: 0xFFFF_FFFF, faceStroke: 0xFF4A_4A50,
        active: 0xFFFF_6B81, activeIcon: 0xFF2B_0008, ring: 0xFF10_1012, track: 0xFF22_2226),
      buttonFaceColors: colors([.a: 0xFFB3_122E, .b: 0xFFB3_122E])),
  ]

  // MARK: Super Nintendo (SNES)

  public static let snes: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "snes-standard", system: .snes, displayName: "Standard SNES (US)",
      badge: "SUPER NINTENDO", consoleLogo: "SUPER NINTENDO", speakerStyle: .snesVent,
      palette: pal(
        top: 0xFFD5_D2CC, bottom: 0xFFB4_B0A8, hi: 0xFFEE_ECE7, shadow: 0xFF77_736B,
        bezel: 0xFF2B_2B30, bezelText: 0xFFC9_C3E6, accent: 0xFF5B_3F9E, accent2: 0xFFB9_AEE0,
        led: 0xFFFF_3B3B, cap: 0xFF4A_4A50, capP: 0xFF2A_2A2E, capIcon: 0xFFE6_E4DF,
        face: 0xFF5B_3F9E, faceP: 0xFF3A_2766, faceIcon: 0xFFFF_FFFF, faceStroke: 0xFF8D_8A84,
        active: 0xFFFF_B238, activeIcon: 0xFF2A_1700, ring: 0xFF9C_988F, track: 0xFF8A_8780),
      buttonFaceColors: colors([
        .a: 0xFF5B_3F9E, .b: 0xFF5B_3F9E, .x: 0xFFB9_AEE0, .y: 0xFFB9_AEE0,
      ])),
    DeltaControllerSkin(
      id: "snes-super-famicom", system: .snes, displayName: "Super Famicom (4-Color)",
      badge: "SUPER FAMICOM", consoleLogo: "SUPER FAMICOM", speakerStyle: .snesVent,
      palette: pal(
        top: 0xFFE3_E1DD, bottom: 0xFFC4_C1BB, hi: 0xFFF6_F5F2, shadow: 0xFF85_827C,
        bezel: 0xFF33_3338, bezelText: 0xFFE6_E3DE, accent: 0xFFD7_263D, accent2: 0xFF2B_59C3,
        led: 0xFFFF_3B3B, cap: 0xFF55_555B, capP: 0xFF2E_2E33, capIcon: 0xFFED_EBE7,
        face: 0xFFD7_263D, faceP: 0xFF86_1525, faceIcon: 0xFFFF_FFFF, faceStroke: 0xFF9A_978F,
        active: 0xFF8A_2BE2, activeIcon: 0xFFFF_FFFF, ring: 0xFFAA_A7A0, track: 0xFF96_938C),
      buttonFaceColors: colors([
        .a: 0xFFD7_263D, .b: 0xFFF2_C12E, .x: 0xFF2B_59C3, .y: 0xFF2E_9E4F,
      ])),
    DeltaControllerSkin(
      id: "snes-atomic-purple", system: .snes, displayName: "Atomic Purple SNES",
      badge: "SNES ATOMIC PURPLE", consoleLogo: "SUPER NINTENDO", speakerStyle: .snesVent,
      palette: pal(
        top: 0xE677_2ACC, bottom: 0xE64A_1A80, hi: 0xFFB7_9AE8, shadow: 0xFF2E_1D52,
        bezel: 0xFF18_1224, bezelText: 0xFFD9_C8F7, accent: 0xFFB6_9CFF, accent2: 0xFF4F_E3D0,
        led: 0xFF3D_FF6E, cap: 0xFF2E_2A36, capP: 0xFF14_121A, capIcon: 0xFFDC_D0F7,
        face: 0xFF8C_6CD6, faceP: 0xFF5A_4496, faceIcon: 0xFF1A_1030, faceStroke: 0xCC4F_E3D0,
        active: 0xFF4F_E3D0, activeIcon: 0xFF06_2A26, ring: 0xFF3F_2A63, track: 0xFF36_303F),
      buttonFaceColors: colors([
        .a: 0xFF6A_4BC4, .b: 0xFF6A_4BC4, .x: 0xFFC4_B5F2, .y: 0xFFC4_B5F2,
      ])),
  ]

  // MARK: Nintendo 64

  /// Blue A, green B, yellow C buttons (mapped to X / Y on the touch layout).
  private static let n64Buttons = colors([
    .a: 0xFF1F_4FC4, .b: 0xFF00_9B48, .x: 0xFFFF_C72C, .y: 0xFFFF_C72C,
  ])

  public static let n64: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "n64-charcoal", system: .n64, displayName: "Standard Charcoal N64",
      badge: "NINTENDO 64", consoleLogo: "NINTENDO 64", speakerStyle: .n64Prong,
      palette: pal(
        top: 0xFF4A_4A4F, bottom: 0xFF2E_2E32, hi: 0xFF66_666C, shadow: 0xFF15_1517,
        bezel: 0xFF0F_0F11, bezelText: 0xFFBF_BFC5, accent: 0xFFE4_002B, accent2: 0xFF00_9B48,
        led: 0xFFFF_2A2A, cap: 0xFF3A_3A3F, capP: 0xFF1C_1C1F, capIcon: 0xFFD6_D6DB,
        face: 0xFF1F_4FC4, faceP: 0xFF12_307A, faceIcon: 0xFFFF_FFFF, faceStroke: 0xFF5A_5A60,
        active: 0xFFFF_D100, activeIcon: 0xFF2A_2200, ring: 0xFF24_2427, track: 0xFF55_555B),
      buttonFaceColors: n64Buttons),
    DeltaControllerSkin(
      id: "n64-funtastic-grape", system: .n64, displayName: "Funtastic Grape Purple",
      badge: "NINTENDO 64", consoleLogo: "NINTENDO 64", speakerStyle: .n64Prong,
      palette: pal(
        top: 0xD97A_3FB8, bottom: 0xD954_2A85, hi: 0xFFA9_8BD8, shadow: 0xFF2D_1A4A,
        bezel: 0xFF1A_1226, bezelText: 0xFFD4_C2F2, accent: 0xFFC7_A8FF, accent2: 0xFFFF_C72C,
        led: 0xFFFF_3A3A, cap: 0xFF4B_2F78, capP: 0xFF2C_1A4A, capIcon: 0xFFE8_DCFF,
        face: 0xFF1F_4FC4, faceP: 0xFF12_307A, faceIcon: 0xFFFF_FFFF, faceStroke: 0x99E8_DCFF,
        active: 0xFF4F_E3D0, activeIcon: 0xFF06_2A26, ring: 0xFF3A_2460, track: 0xFF4E_3878),
      buttonFaceColors: n64Buttons),
    DeltaControllerSkin(
      id: "n64-jungle-green", system: .n64, displayName: "Funtastic Jungle Green",
      badge: "NINTENDO 64", consoleLogo: "NINTENDO 64", speakerStyle: .n64Prong,
      palette: pal(
        top: 0xD937_9A4E, bottom: 0xD91F_6B33, hi: 0xFF7F_D394, shadow: 0xFF0E_3A1A,
        bezel: 0xFF0C_1E12, bezelText: 0xFFBD_F2C9, accent: 0xFF9F_E8B0, accent2: 0xFFFF_C72C,
        led: 0xFFFF_3A3A, cap: 0xFF1F_5A2E, capP: 0xFF10_3A1C, capIcon: 0xFFDF_F7E5,
        face: 0xFF1F_4FC4, faceP: 0xFF12_307A, faceIcon: 0xFFFF_FFFF, faceStroke: 0x99DF_F7E5,
        active: 0xFFFF_7A45, activeIcon: 0xFF2B_0E00, ring: 0xFF17_5029, track: 0xFF2C_6E3E),
      buttonFaceColors: n64Buttons),
    DeltaControllerSkin(
      id: "n64-ice-blue", system: .n64, displayName: "Funtastic Ice Blue",
      badge: "NINTENDO 64", consoleLogo: "NINTENDO 64", speakerStyle: .n64Prong,
      palette: pal(
        top: 0xD98F_C9EE, bottom: 0xD95A_9ED0, hi: 0xFFDD_F1FF, shadow: 0xFF2C_6A94,
        bezel: 0xFF14_283A, bezelText: 0xFFCF_EBFF, accent: 0xFF1E_88E5, accent2: 0xFFFF_C72C,
        led: 0xFFFF_3A3A, cap: 0xFF4C_8DBE, capP: 0xFF2F_6590, capIcon: 0xFFF2_FAFF,
        face: 0xFF1F_4FC4, faceP: 0xFF12_307A, faceIcon: 0xFFFF_FFFF, faceStroke: 0x99F2_FAFF,
        active: 0xFFFF_5FA2, activeIcon: 0xFF2B_0016, ring: 0xFF3F_7FAE, track: 0xFF6F_A9D3),
      buttonFaceColors: n64Buttons),
  ]

  // MARK: Game Boy Color / Game Boy

  public static let gbc: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "gbc-grape", system: .gbc, displayName: "Grape Purple GBC", badge: "GAME BOY COLOR",
      consoleLogo: "GAME BOY COLOR", speakerStyle: .gbcDots,
      palette: pal(
        top: 0xFF6B_3FA0, bottom: 0xFF4B_2A78, hi: 0xFF8E_66C4, shadow: 0xFF2A_1748,
        bezel: 0xFF2B_2D3A, bezelText: 0xFFC9_C3E6, accent: 0xFFE9_E3F7, accent2: 0xFFFF_4F6D,
        led: 0xFFFF_3A3A, cap: 0xFF2B_2B30, capP: 0xFF14_1417, capIcon: 0xFFCF_CFD6,
        face: 0xFF2B_2B30, faceP: 0xFF14_1417, faceIcon: 0xFFE6_E6EC, faceStroke: 0x66E9_E3F7,
        active: 0xFFFF_C72C, activeIcon: 0xFF2A_2000, ring: 0xFF3B_2264, track: 0xFF3A_3A40)),
    DeltaControllerSkin(
      id: "gbc-atomic-purple", system: .gbc, displayName: "Atomic Purple GBC",
      badge: "GAME BOY COLOR", consoleLogo: "GAME BOY COLOR", speakerStyle: .gbcDots,
      palette: pal(
        top: 0xE686_3ED6, bottom: 0xE65A_2299, hi: 0xFFC4_A6EE, shadow: 0xFF33_1F57,
        bezel: 0xFF1B_1428, bezelText: 0xFFDC_CBF7, accent: 0xFFC3_ABFF, accent2: 0xFF4F_E3D0,
        led: 0xFFFF_3A3A, cap: 0xFF35_303D, capP: 0xFF18_151C, capIcon: 0xFFE0_D4F9,
        face: 0xFF35_303D, faceP: 0xFF18_151C, faceIcon: 0xFFE0_D4F9, faceStroke: 0xCC4F_E3D0,
        active: 0xFF4F_E3D0, activeIcon: 0xFF06_2A26, ring: 0xFF4A_3270, track: 0xFF3E_3846)),
    DeltaControllerSkin(
      id: "gbc-teal", system: .gbc, displayName: "Teal GBC", badge: "GAME BOY COLOR",
      consoleLogo: "GAME BOY COLOR", speakerStyle: .gbcDots,
      palette: pal(
        top: 0xFF14_A3A8, bottom: 0xFF0B_7A80, hi: 0xFF5F_D0D3, shadow: 0xFF05_4B4F,
        bezel: 0xFF20_303A, bezelText: 0xFFBD_EFF0, accent: 0xFFE6_FAFA, accent2: 0xFFFF_C72C,
        led: 0xFFFF_3A3A, cap: 0xFF22_343A, capP: 0xFF10_1A1D, capIcon: 0xFFD2_F2F3,
        face: 0xFF22_343A, faceP: 0xFF10_1A1D, faceIcon: 0xFFD2_F2F3, faceStroke: 0x66E6_FAFA,
        active: 0xFFFF_7A45, activeIcon: 0xFF2B_0E00, ring: 0xFF08_6166, track: 0xFF2E_4248)),
    DeltaControllerSkin(
      id: "gbc-dandelion", system: .gbc, displayName: "Dandelion Yellow GBC",
      badge: "GAME BOY COLOR", consoleLogo: "GAME BOY COLOR", speakerStyle: .gbcDots,
      palette: pal(
        top: 0xFFF7_D23E, bottom: 0xFFE0_B21C, hi: 0xFFFF_E98A, shadow: 0xFF9C_7A08,
        bezel: 0xFF2E_2C33, bezelText: 0xFFFF_F2B8, accent: 0xFF4A_3B00, accent2: 0xFF1E_88E5,
        led: 0xFFFF_3A3A, cap: 0xFF2E_2C33, capP: 0xFF16_1519, capIcon: 0xFFFF_E98A,
        face: 0xFF2E_2C33, faceP: 0xFF16_1519, faceIcon: 0xFFFF_E98A, faceStroke: 0x664A_3B00,
        active: 0xFF1E_88E5, activeIcon: 0xFFFF_FFFF, ring: 0xFFB8_920E, track: 0xFF3C_3A42)),
    DeltaControllerSkin(
      id: "gbc-berry", system: .gbc, displayName: "Berry Pink GBC", badge: "GAME BOY COLOR",
      consoleLogo: "GAME BOY COLOR", speakerStyle: .gbcDots,
      palette: pal(
        top: 0xFFD8_325E, bottom: 0xFFAE_1E46, hi: 0xFFF0_7A9A, shadow: 0xFF6E_0F2A,
        bezel: 0xFF2E_2230, bezelText: 0xFFFF_D0DC, accent: 0xFFFF_E3EA, accent2: 0xFFFF_C72C,
        led: 0xFF3D_FF6E, cap: 0xFF2E_2A30, capP: 0xFF15_1317, capIcon: 0xFFFF_D0DC,
        face: 0xFF2E_2A30, faceP: 0xFF15_1317, faceIcon: 0xFFFF_D0DC, faceStroke: 0x66FF_E3EA,
        active: 0xFF3D_D6FF, activeIcon: 0xFF00_222B, ring: 0xFF8E_1739, track: 0xFF3E_363F)),
    DeltaControllerSkin(
      id: "gb-dmg", system: .gbc, displayName: "Original DMG-01 Grey", badge: "GAME BOY DMG-01",
      consoleLogo: "GAME BOY", speakerStyle: .agbDiagonal,
      palette: pal(
        top: 0xFFC9_C6BD, bottom: 0xFFB3_AFA4, hi: 0xFFE4_E1D9, shadow: 0xFF7D_796F,
        bezel: 0xFF5C_6340, bezelText: 0xFFC8_D08A, accent: 0xFF2B_2E7E, accent2: 0xFF8B_1E4F,
        led: 0xFFFF_2A2A, cap: 0xFF2B_2B2E, capP: 0xFF15_1517, capIcon: 0xFFB3_AFA4,
        face: 0xFF8B_1E4F, faceP: 0xFF56_102F, faceIcon: 0xFFF2_E6EC, faceStroke: 0xFF7D_796F,
        active: 0xFF9B_BC0F, activeIcon: 0xFF0F_380F, ring: 0xFF9E_9A90, track: 0xFF8E_8A80),
      buttonFaceColors: colors([.a: 0xFF8B_1E4F, .b: 0xFF8B_1E4F])),
  ]

  // MARK: Game Boy Advance

  public static let gba: [DeltaControllerSkin] = [
    GBASkin.atomicPurple, .indigo, .glacierClear, .spiceOrange, .platinumSP, .famicom, .emerald,
    .matteMidnight, .classicGlass,
  ].map(DeltaControllerSkin.init(gba:))

  // MARK: Nintendo DS

  public static let nds: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "nds-pink", system: .nds, displayName: "Standard DS Rose Pink", badge: "NINTENDO DS",
      consoleLogo: "NINTENDO DS", speakerStyle: .dsDualHinge,
      palette: pal(
        top: 0xFFF2_B6C6, bottom: 0xFFE0_8FA6, hi: 0xFFFF_DDE6, shadow: 0xFFA8_5A70,
        bezel: 0xFF1C_1A1E, bezelText: 0xFFFF_D6E2, accent: 0xFF8A_3F55, accent2: 0xFFFF_FFFF,
        led: 0xFF3D_FF6E, cap: 0xFF3A_3438, capP: 0xFF1D_1A1C, capIcon: 0xFFF8_E3EA,
        face: 0xFFF7_EDF0, faceP: 0xFFCF_B9C0, faceIcon: 0xFF5A_3A44, faceStroke: 0x998A_3F55,
        active: 0xFF3D_B8FF, activeIcon: 0xFF00_1C2B, ring: 0xFFC9_7890, track: 0xFF4A_4247)),
    DeltaControllerSkin(
      id: "nds-polar-white", system: .nds, displayName: "DS Lite Polar White",
      badge: "NINTENDO DS LITE", consoleLogo: "NINTENDO DS", speakerStyle: .dsDualHinge,
      palette: pal(
        top: 0xFFF7_F7F9, bottom: 0xFFDC_DDE2, hi: 0xFFFF_FFFF, shadow: 0xFF9E_A1A8,
        bezel: 0xFF16_171A, bezelText: 0xFFD8_DADF, accent: 0xFF6E_737C, accent2: 0xFF3F_A9F5,
        led: 0xFF3D_FF6E, cap: 0xFFE6_E7EB, capP: 0xFFB8_BAC1, capIcon: 0xFF3A_3D44,
        face: 0xFFFF_FFFF, faceP: 0xFFC9_CBD1, faceIcon: 0xFF3A_3D44, faceStroke: 0xFFB8_BAC1,
        active: 0xFF3F_A9F5, activeIcon: 0xFFFF_FFFF, ring: 0xFFC4_C6CC, track: 0xFFD0_D2D8)),
    DeltaControllerSkin(
      id: "nds-cobalt-black", system: .nds, displayName: "DS Lite Cobalt & Black",
      badge: "NINTENDO DS LITE", consoleLogo: "NINTENDO DS", speakerStyle: .dsDualHinge,
      palette: pal(
        top: 0xFF2A_4FA8, bottom: 0xFF11_1317, hi: 0xFF55_76C9, shadow: 0xFF07_0809,
        bezel: 0xFF05_0607, bezelText: 0xFF8F_B0FF, accent: 0xFF4F_7BE8, accent2: 0xFFB9_C9F2,
        led: 0xFF3D_FF6E, cap: 0xFF1A_1C21, capP: 0xFF0B_0C0E, capIcon: 0xFF9D_B7F5,
        face: 0xFF1A_1C21, faceP: 0xFF0B_0C0E, faceIcon: 0xFFB9_C9F2, faceStroke: 0x994F_7BE8,
        active: 0xFF4F_7BE8, activeIcon: 0xFFFF_FFFF, ring: 0xFF14_161A, track: 0xFF22_252B)),
    DeltaControllerSkin(
      id: "nds-dsi-matte", system: .nds, displayName: "DSi Matte Midnight",
      badge: "NINTENDO DSi", consoleLogo: "NINTENDO DSi", speakerStyle: .dsDualHinge,
      palette: pal(
        top: 0xFF26_272B, bottom: 0xFF14_1518, hi: 0xFF39_3A40, shadow: 0xFF00_0000,
        bezel: 0xFF0A_0A0C, bezelText: 0xFF8E_9099, accent: 0xFF5C_5F68, accent2: 0xFF2F_D3FF,
        led: 0xFF2F_D3FF, cap: 0xFF1C_1D21, capP: 0xFF0D_0D10, capIcon: 0xFFA5_A8B2,
        face: 0xFF1C_1D21, faceP: 0xFF0D_0D10, faceIcon: 0xFFC2_C5CE, faceStroke: 0x665C_5F68,
        active: 0xFF2F_D3FF, activeIcon: 0xFF00_222B, ring: 0xFF10_1114, track: 0xFF1E_1F23)),
  ]

  // MARK: Sega Genesis / Mega Drive

  public static let genesis: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "genesis-standard", system: .genesis, displayName: "Standard Genesis 16-Bit",
      badge: "SEGA GENESIS · 16-BIT", consoleLogo: "SEGA 16-BIT", speakerStyle: .genesisArc,
      palette: pal(
        top: 0xFF1E_1E21, bottom: 0xFF0B_0B0C, hi: 0xFF34_343A, shadow: 0xFF00_0000,
        bezel: 0xFF05_0505, bezelText: 0xFFE6_E6E6, accent: 0xFFD3_222A, accent2: 0xFFC0_C2C7,
        led: 0xFFFF_2A2A, cap: 0xFF2A_2A2E, capP: 0xFF12_1214, capIcon: 0xFFC0_C2C7,
        face: 0xFFC0_C2C7, faceP: 0xFF8A_8C91, faceIcon: 0xFF11_1113, faceStroke: 0xFF4A_4A50,
        active: 0xFFD3_222A, activeIcon: 0xFFFF_FFFF, ring: 0xFF14_1416, track: 0xFF2A_2A2E),
      buttonFaceColors: colors([.y: 0xFFD9_DBDF, .b: 0xFFC0_C2C7, .a: 0xFFD9_DBDF])),
    DeltaControllerSkin(
      id: "genesis-megadrive-jp", system: .genesis, displayName: "Mega Drive JP (Gold)",
      badge: "MEGA DRIVE · 16-BIT", consoleLogo: "MEGA DRIVE", speakerStyle: .genesisArc,
      palette: pal(
        top: 0xFF20_2022, bottom: 0xFF0E_0E0F, hi: 0xFF38_383C, shadow: 0xFF00_0000,
        bezel: 0xFF07_0707, bezelText: 0xFFE8_C766, accent: 0xFFD4_AF37, accent2: 0xFFB8_202A,
        led: 0xFFFF_2A2A, cap: 0xFF2B_2A28, capP: 0xFF13_1211, capIcon: 0xFFE8_C766,
        face: 0xFF2B_2A28, faceP: 0xFF13_1211, faceIcon: 0xFFE8_C766, faceStroke: 0xFFD4_AF37,
        active: 0xFFD4_AF37, activeIcon: 0xFF1A_1400, ring: 0xFF15_1413, track: 0xFF2E_2C29)),
    DeltaControllerSkin(
      id: "genesis-nomad", system: .genesis, displayName: "Sega Nomad Handheld",
      badge: "SEGA NOMAD", consoleLogo: "SEGA NOMAD", speakerStyle: .genesisArc,
      palette: pal(
        top: 0xFF3A_3F4A, bottom: 0xFF23_2730, hi: 0xFF55_5B68, shadow: 0xFF0E_1015,
        bezel: 0xFF0C_0D11, bezelText: 0xFFB8_BFCC, accent: 0xFF5A_88D6, accent2: 0xFFD3_222A,
        led: 0xFF3D_FF6E, cap: 0xFF1E_2128, capP: 0xFF0E_1014, capIcon: 0xFFB8_BFCC,
        face: 0xFF1E_2128, faceP: 0xFF0E_1014, faceIcon: 0xFFDC_E2EC, faceStroke: 0x995A_88D6,
        active: 0xFF5A_88D6, activeIcon: 0xFFFF_FFFF, ring: 0xFF18_1B22, track: 0xFF2C_3039)),
  ]

  // MARK: CHIP-8

  public static let chip8: [DeltaControllerSkin] = [
    DeltaControllerSkin(
      id: "chip8-cosmac", system: .chip8, displayName: "COSMAC VIP Terminal",
      badge: "COSMAC VIP · CHIP-8", consoleLogo: "COSMAC VIP", speakerStyle: .chip8Grille,
      palette: pal(
        top: 0xFF3B_3A36, bottom: 0xFF26_2522, hi: 0xFF55_534D, shadow: 0xFF12_110F,
        bezel: 0xFF05_0805, bezelText: 0xFF39_FF6A, accent: 0xFF39_FF6A, accent2: 0xFFC9_C3B0,
        led: 0xFF39_FF6A, cap: 0xFFD8_D2BE, capP: 0xFFA5_9F8B, capIcon: 0xFF1E_1D1A,
        face: 0xFFD8_D2BE, faceP: 0xFFA5_9F8B, faceIcon: 0xFF1E_1D1A, faceStroke: 0xFF6E_6A5E,
        active: 0xFF39_FF6A, activeIcon: 0xFF00_230A, ring: 0xFF2E_2D29, track: 0xFF4A_4843)),
    DeltaControllerSkin(
      id: "chip8-amber", system: .chip8, displayName: "Amber Phosphor CRT",
      badge: "COSMAC VIP · CHIP-8", consoleLogo: "COSMAC VIP", speakerStyle: .chip8Grille,
      palette: pal(
        top: 0xFF2B_2219, bottom: 0xFF17_120C, hi: 0xFF45_3726, shadow: 0xFF08_0604,
        bezel: 0xFF0A_0703, bezelText: 0xFFFF_B000, accent: 0xFFFF_B000, accent2: 0xFFFF_D27A,
        led: 0xFFFF_B000, cap: 0xFF3A_2E20, capP: 0xFF1E_170F, capIcon: 0xFFFF_C447,
        face: 0xFF3A_2E20, faceP: 0xFF1E_170F, faceIcon: 0xFFFF_C447, faceStroke: 0x99FF_B000,
        active: 0xFFFF_B000, activeIcon: 0xFF2A_1A00, ring: 0xFF20_1910, track: 0xFF33_291C)),
  ]
}
