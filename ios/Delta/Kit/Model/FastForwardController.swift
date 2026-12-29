// Copyright 2026 Google LLC

import Foundation

public enum FastForwardMode: String, CaseIterable, Codable, Sendable, Identifiable {
  case hold
  case toggle

  public var id: String { rawValue }
  public var title: String { self == .hold ? L10n.tr(.ffModeHold) : L10n.tr(.ffModeToggle) }
}

public struct FastForwardController: Equatable, Sendable {
  public static let supportedMultipliers = [2, 3, 4]

  public var mode: FastForwardMode
  public private(set) var multiplier: Int
  public private(set) var isActive = false
  private var pressedTouches = 0

  public init(mode: FastForwardMode = .toggle, multiplier: Int = 2) {
    self.mode = mode
    self.multiplier = Self.supportedMultipliers.contains(multiplier) ? multiplier : 2
  }

  public mutating func setMultiplier(_ value: Int) {
    if Self.supportedMultipliers.contains(value) { multiplier = value }
  }

  public mutating func setMode(_ newMode: FastForwardMode) {
    guard newMode != mode else { return }
    mode = newMode
    pressedTouches = 0
    if newMode == .hold { isActive = false }
  }

  @discardableResult
  public mutating func buttonDown() -> Bool {
    pressedTouches += 1
    guard pressedTouches == 1 else { return false }
    switch mode {
    case .hold:
      isActive = true
    case .toggle:
      isActive.toggle()
    }
    return true
  }

  @discardableResult
  public mutating func buttonUp() -> Bool {
    guard pressedTouches > 0 else { return false }
    pressedTouches -= 1
    guard pressedTouches == 0, mode == .hold, isActive else { return false }
    isActive = false
    return true
  }

  public mutating func setActive(_ active: Bool) {
    isActive = active
    pressedTouches = 0
  }

  public mutating func reset() {
    pressedTouches = 0
    if mode == .hold { isActive = false }
  }

  public var effectiveMultiplier: Int { isActive ? multiplier : 1 }
}
