// Copyright 2026 Google LLC

import CoreGraphics
import Foundation

public enum VirtualButton: String, CaseIterable, Codable, Hashable, Sendable {
  case up, down, left, right
  case a, b, x, y
  case l, r, l2, r2
  case start, select

  public var retroID: Int {
    switch self {
    case .b: return 0
    case .y: return 1
    case .select: return 2
    case .start: return 3
    case .up: return 4
    case .down: return 5
    case .left: return 6
    case .right: return 7
    case .a: return 8
    case .x: return 9
    case .l: return 10
    case .r: return 11
    case .l2: return 12
    case .r2: return 13
    }
  }

  public var mask: UInt16 { UInt16(1) << UInt16(retroID) }

  public static func mask(for buttons: Set<VirtualButton>) -> UInt16 {
    buttons.reduce(0) { $0 | $1.mask }
  }

  public static func buttons(in mask: UInt16) -> Set<VirtualButton> {
    Set(allCases.filter { mask & $0.mask != 0 })
  }
}

/// A set of pressed joypad buttons.
public typealias JoypadButtons = Set<VirtualButton>

extension Set where Element == VirtualButton {
  /// The four D-Pad direction bits.
  public static let dpadMask: Set<VirtualButton> = [.up, .down, .left, .right]
}

public enum DPadGeometry {
  /// Fraction of the D-Pad radius around the center that registers no direction. Kept small
  /// so slight thumb movements around the center respond immediately.
  public static let defaultDeadZone: CGFloat = 0.10

  /// Directions for a touch at `point` (in D-Pad local coordinates).
  ///
  /// - Parameter clampToRadius: When `true`, touches outside the D-Pad circle register no
  ///   direction. Pass `false` for a touch that started on the D-Pad so sliding the thumb past
  ///   the ring keeps the direction held.
  public static func directions(
    at point: CGPoint, in size: CGSize, deadZone: CGFloat = defaultDeadZone,
    clampToRadius: Bool = true
  ) -> Set<VirtualButton> {
    let radius = min(size.width, size.height) / 2
    guard radius > 0 else { return [] }
    let dx = point.x - size.width / 2
    let dy = point.y - size.height / 2
    let distance = (dx * dx + dy * dy).squareRoot()
    if distance < radius * deadZone { return [] }
    if clampToRadius && distance > radius { return [] }
    var degrees = atan2(-dy, dx) * 180 / .pi
    if degrees < 0 { degrees += 360 }
    let sector = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
    switch sector {
    case 0: return [.right]
    case 1: return [.up, .right]
    case 2: return [.up]
    case 3: return [.up, .left]
    case 4: return [.left]
    case 5: return [.down, .left]
    case 6: return [.down]
    default: return [.down, .right]
    }
  }
}

public struct GamepadSnapshot: Equatable, Sendable {
  public var dpadUp = false, dpadDown = false, dpadLeft = false, dpadRight = false
  public var south = false, east = false, west = false, north = false
  public var leftShoulder = false, rightShoulder = false
  public var leftTrigger: Float = 0, rightTrigger: Float = 0
  public var leftThumbstickButton = false, rightThumbstickButton = false
  public var menu = false, options = false
  /// Controller Home / Guide button (opens the Delta pause menu; never sent to the core).
  public var home = false
  public var leftStick = CGVector.zero
  public var rightStick = CGVector.zero

  public init() {}

  /// Whether any digital input, trigger or stick deflection is active.
  public var isNeutral: Bool { self == GamepadSnapshot() }

  /// Combines the state of several simultaneously connected controllers: buttons are OR-ed,
  /// triggers take the maximum, and each analog stick keeps the larger-magnitude vector so an idle
  /// controller never zeroes out the one that is actively being used.
  public static func merged(_ snapshots: [GamepadSnapshot]) -> GamepadSnapshot {
    var m = GamepadSnapshot()
    for s in snapshots {
      m.dpadUp = m.dpadUp || s.dpadUp
      m.dpadDown = m.dpadDown || s.dpadDown
      m.dpadLeft = m.dpadLeft || s.dpadLeft
      m.dpadRight = m.dpadRight || s.dpadRight
      m.south = m.south || s.south
      m.east = m.east || s.east
      m.west = m.west || s.west
      m.north = m.north || s.north
      m.leftShoulder = m.leftShoulder || s.leftShoulder
      m.rightShoulder = m.rightShoulder || s.rightShoulder
      m.leftTrigger = max(m.leftTrigger, s.leftTrigger)
      m.rightTrigger = max(m.rightTrigger, s.rightTrigger)
      m.leftThumbstickButton = m.leftThumbstickButton || s.leftThumbstickButton
      m.rightThumbstickButton = m.rightThumbstickButton || s.rightThumbstickButton
      m.menu = m.menu || s.menu
      m.options = m.options || s.options
      m.home = m.home || s.home
      if magnitudeSquared(s.leftStick) > magnitudeSquared(m.leftStick) { m.leftStick = s.leftStick }
      if magnitudeSquared(s.rightStick) > magnitudeSquared(m.rightStick) {
        m.rightStick = s.rightStick
      }
    }
    return m
  }

  private static func magnitudeSquared(_ v: CGVector) -> CGFloat { v.dx * v.dx + v.dy * v.dy }

  public var joypadMask: UInt16 {
    var buttons = Set<VirtualButton>()
    let threshold: CGFloat = 0.5
    if dpadUp || leftStick.dy > threshold { buttons.insert(.up) }
    if dpadDown || leftStick.dy < -threshold { buttons.insert(.down) }
    if dpadLeft || leftStick.dx < -threshold { buttons.insert(.left) }
    if dpadRight || leftStick.dx > threshold { buttons.insert(.right) }
    if south { buttons.insert(.b) }
    if east { buttons.insert(.a) }
    if west { buttons.insert(.y) }
    if north { buttons.insert(.x) }
    if leftShoulder { buttons.insert(.l) }
    if rightShoulder { buttons.insert(.r) }
    if leftTrigger > 0.4 { buttons.insert(.l2) }
    if rightTrigger > 0.4 { buttons.insert(.r2) }
    if menu { buttons.insert(.start) }
    if options { buttons.insert(.select) }
    var mask = VirtualButton.mask(for: buttons)
    if leftThumbstickButton { mask |= 1 << 14 }
    if rightThumbstickButton { mask |= 1 << 15 }
    return mask
  }

  public static func analogValue(_ v: CGFloat, invert: Bool = false) -> Int16 {
    let clamped = max(-1, min(1, invert ? -v : v))
    return Int16((clamped * 32767).rounded())
  }
}
