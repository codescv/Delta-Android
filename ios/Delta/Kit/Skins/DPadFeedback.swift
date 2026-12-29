// Copyright 2026 Google LLC

import CoreGraphics
import Foundation

/// Cardinal directions of a D-Pad for directional visual press feedback.
public enum DPadDirection: CaseIterable, Hashable, Sendable {
  case up
  case down
  case left
  case right
}

/// Active directional state of a D-Pad, resolved from raw buttons or a `.deltaskin` D-Pad item.
public struct DPadState: Equatable, Hashable, Sendable {
  public let up: Bool
  public let down: Bool
  public let left: Bool
  public let right: Bool

  public init(up: Bool = false, down: Bool = false, left: Bool = false, right: Bool = false) {
    self.up = up
    self.down = down
    self.left = left
    self.right = right
  }

  public static let neutral = DPadState()

  public var isPressed: Bool { up || down || left || right }

  public var activeDirections: Set<DPadDirection> {
    var result: Set<DPadDirection> = []
    if up { result.insert(.up) }
    if down { result.insert(.down) }
    if left { result.insert(.left) }
    if right { result.insert(.right) }
    return result
  }

  /// Normalized horizontal vector in [-1, 1] (-1 = left, +1 = right).
  public var targetX: CGFloat {
    let rx: CGFloat = (right ? 1 : 0) - (left ? 1 : 0)
    let ry: CGFloat = (down ? 1 : 0) - (up ? 1 : 0)
    return (rx != 0 && ry != 0) ? rx * Self.invSqrt2 : rx
  }

  /// Normalized vertical vector in [-1, 1] (-1 = up, +1 = down).
  public var targetY: CGFloat {
    let rx: CGFloat = (right ? 1 : 0) - (left ? 1 : 0)
    let ry: CGFloat = (down ? 1 : 0) - (up ? 1 : 0)
    return (rx != 0 && ry != 0) ? ry * Self.invSqrt2 : ry
  }

  public func isActive(_ direction: DPadDirection) -> Bool {
    switch direction {
    case .up: return up
    case .down: return down
    case .left: return left
    case .right: return right
    }
  }

  public static func fromButtons(_ buttons: Set<VirtualButton>) -> DPadState {
    DPadState(
      up: buttons.contains(.up),
      down: buttons.contains(.down),
      left: buttons.contains(.left),
      right: buttons.contains(.right)
    )
  }

  public static func fromDeltaItem(
    _ item: DeltaSkin.Item,
    system: GameSystem,
    pressed: Set<VirtualButton>,
    held: Set<VirtualButton>
  ) -> DPadState {
    guard item.kind == .dpad else { return .neutral }
    func dirActive(_ key: String, fallback: VirtualButton) -> Bool {
      let button: VirtualButton?
      if let input = item.directions[key] {
        if case .button(let mapped) = DeltaSkin.action(for: input, system: system) {
          button = mapped
        } else {
          button = nil
        }
      } else {
        button = fallback
      }
      guard let button else { return false }
      return pressed.contains(button) || held.contains(button)
    }
    return DPadState(
      up: dirActive("up", fallback: .up),
      down: dirActive("down", fallback: .down),
      left: dirActive("left", fallback: .left),
      right: dirActive("right", fallback: .right)
    )
  }

  private static let invSqrt2: CGFloat = 0.7071067811865476
}

/// Directional rocker transform for a pressed D-Pad: shifts slightly toward the pressed edge,
/// foreshortens along the pressed axis around the opposite anchor, and provides a 3D tilt axis.
public struct DPadTiltTransform: Equatable, Sendable {
  public let offsetX: CGFloat
  public let offsetY: CGFloat
  public let scaleX: CGFloat
  public let scaleY: CGFloat
  /// Normalized anchor in [0, 1] opposite the press direction.
  public let anchorX: CGFloat
  public let anchorY: CGFloat
  /// 3D rocker tilt angle in degrees (always >= 0) and unit rotation axis.
  public let tiltAngleDegrees: Double
  public let tiltAxisX: CGFloat
  public let tiltAxisY: CGFloat
  public let magnitude: CGFloat
}

public enum DPadFeedback {
  /// Computes a directional rocker transform from normalized vector `(targetX, targetY)`. Defaults
  /// to pure center-anchored 3D rocking (`shiftFraction = 0, compressFraction = 0`) so the D-Pad
  /// stays locked inside its skin cutout without drifting off-center.
  public static func computeTilt(
    frame: CGRect,
    targetX: CGFloat,
    targetY: CGFloat,
    shiftFraction: CGFloat = 0.0,
    compressFraction: CGFloat = 0.0,
    maxTiltDegrees: Double = 14.0
  ) -> DPadTiltTransform {
    let cx = min(max(targetX, -1), 1)
    let cy = min(max(targetY, -1), 1)
    let mag = min(hypot(cx, cy), 1)
    // Pressing UP (cy = -1) tilts top edge inward => rotate positively around +X axis.
    // Pressing RIGHT (cx = +1) tilts right edge inward => rotate positively around +Y axis.
    let axisX: CGFloat = mag > 0.001 ? (-cy / mag) : 1
    let axisY: CGFloat = mag > 0.001 ? (cx / mag) : 0
    return DPadTiltTransform(
      offsetX: cx * frame.width * shiftFraction,
      offsetY: cy * frame.height * shiftFraction,
      scaleX: 1 - abs(cx) * compressFraction,
      scaleY: 1 - abs(cy) * compressFraction,
      anchorX: 0.5,
      anchorY: 0.5,
      tiltAngleDegrees: Double(mag) * maxTiltDegrees,
      tiltAxisX: axisX,
      tiltAxisY: axisY,
      magnitude: mag
    )
  }

  /// Returns the bounding box of one arm (`up`/`down`/`left`/`right`) of a cross D-Pad inside
  /// `frame`.
  public static func armRect(
    in frame: CGRect,
    direction: DPadDirection,
    armWidthFraction: CGFloat = 1.0 / 3.0,
    armLengthFraction: CGFloat = 0.36,
    outerInsetFraction: CGFloat = 0.0
  ) -> CGRect {
    let s = min(frame.width, frame.height)
    let armW = s * armWidthFraction
    let armL = s * armLengthFraction
    let inset = s * outerInsetFraction
    let cx = frame.midX
    let cy = frame.midY
    switch direction {
    case .up:
      return CGRect(x: cx - armW / 2, y: frame.minY + inset, width: armW, height: armL)
    case .down:
      return CGRect(x: cx - armW / 2, y: frame.maxY - inset - armL, width: armW, height: armL)
    case .left:
      return CGRect(x: frame.minX + inset, y: cy - armW / 2, width: armL, height: armW)
    case .right:
      return CGRect(x: frame.maxX - inset - armL, y: cy - armW / 2, width: armL, height: armW)
    }
  }
}
