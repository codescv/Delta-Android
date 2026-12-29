// Copyright 2026 Google LLC

import AudioToolbox
import CoreGraphics
import CoreHaptics
import Foundation
import UIKit

public enum FrameImage {
  public static func cgImage(rgba: Data, width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0, rgba.count >= width * height * 4,
      let provider = CGDataProvider(data: rgba as CFData)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  public static func latest(from core: LREmulatorCore) -> CGImage? {
    var width = 0
    var height = 0
    guard let data = core.latestFrameRGBA(width: &width, height: &height, serial: nil) else {
      return nil
    }
    return cgImage(rgba: data, width: Int(width), height: Int(height))
  }

  public static func pngThumbnail(from core: LREmulatorCore, minimumWidth: CGFloat = 320) -> Data? {
    guard let image = latest(from: core) else { return nil }
    let scale = max(1, (minimumWidth / CGFloat(image.width)).rounded(.up))
    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: size, format: format)
    return renderer.pngData { ctx in
      ctx.cgContext.interpolationQuality = .none
      ctx.cgContext.translateBy(x: 0, y: size.height)
      ctx.cgContext.scaleBy(x: 1, y: -1)
      ctx.cgContext.draw(image, in: CGRect(origin: .zero, size: size))
    }
  }
}

/// Button / thumbstick / rumble haptics.
///
/// Uses CoreHaptics (with `playsHapticsOnly` so it never competes with the game's
/// AVAudioEngine) and prepared UIKit feedback generators. On hardware without
/// CoreHaptics support, falls back to the system "Peek" Taptic pulse.
@MainActor
public final class Haptics {
  public static let shared = Haptics()

  public enum Style {
    case light, medium, rigid
  }

  public var enabled: Bool = true
  public var thumbstickEnabled: Bool = true

  private let pressGenerator = UIImpactFeedbackGenerator(style: .rigid)
  private let releaseGenerator = UIImpactFeedbackGenerator(style: .light)
  private let selectionGenerator = UISelectionFeedbackGenerator()
  private let heavy = UIImpactFeedbackGenerator(style: .heavy)

  private let supportsCoreHaptics: Bool
  private var engine: CHHapticEngine?
  private var engineRunning = false

  /// Number of feedback events fired, for diagnostics and tests.
  public private(set) var eventCount = 0

  init() {
    supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
  }

  /// Warms up the generators and the haptic engine so the first press has no latency.
  public func prepare() {
    pressGenerator.prepare()
    releaseGenerator.prepare()
    selectionGenerator.prepare()
    startEngineIfNeeded()
  }

  public func buttonPress() {
    guard enabled else { return }
    eventCount += 1
    playTransient(intensity: 1.0, sharpness: 0.85)
    pressGenerator.impactOccurred(intensity: 1.0)
    pressGenerator.prepare()
    if !supportsCoreHaptics {
      AudioServicesPlaySystemSound(1519)  // "Peek" Taptic pulse.
    }
  }

  public func buttonRelease() {
    guard enabled else { return }
    eventCount += 1
    if !playTransient(intensity: 0.45, sharpness: 0.5) {
      releaseGenerator.impactOccurred(intensity: 0.5)
      releaseGenerator.prepare()
    }
  }

  public func thumbstickMove() {
    guard enabled, thumbstickEnabled else { return }
    eventCount += 1
    selectionGenerator.selectionChanged()
    selectionGenerator.prepare()
    playTransient(intensity: 0.55, sharpness: 0.65)
  }

  /// Generic tap; kept for existing call sites.
  public func tap(_ style: Style = .light) {
    switch style {
    case .light: buttonRelease()
    case .medium, .rigid: buttonPress()
    }
  }

  public func toggle() {
    buttonPress()
  }

  public func rumble(strength: UInt16, strong: Bool) {
    guard enabled, strength > 0 else { return }
    let intensity = CGFloat(strength) / 65535
    (strong ? heavy : pressGenerator).impactOccurred(intensity: max(0.2, min(1, intensity)))
  }

  // MARK: - CoreHaptics

  private func makeEngineIfNeeded() -> CHHapticEngine? {
    guard supportsCoreHaptics else { return nil }
    if let engine { return engine }
    guard let created = try? CHHapticEngine() else { return nil }
    created.playsHapticsOnly = true
    created.isAutoShutdownEnabled = true
    created.resetHandler = { [weak self] in
      Task { @MainActor in
        guard let self else { return }
        self.engineRunning = false
        self.startEngineIfNeeded()
      }
    }
    created.stoppedHandler = { [weak self] _ in
      Task { @MainActor in self?.engineRunning = false }
    }
    engine = created
    return created
  }

  private func startEngineIfNeeded() {
    guard let engine = makeEngineIfNeeded(), !engineRunning else { return }
    do {
      try engine.start()
      engineRunning = true
    } catch {
      engineRunning = false
    }
  }

  @discardableResult
  private func playTransient(intensity: Float, sharpness: Float) -> Bool {
    guard let engine = makeEngineIfNeeded() else { return false }
    let event = CHHapticEvent(
      eventType: .hapticTransient,
      parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
      ],
      relativeTime: 0)
    do {
      // With auto-shutdown enabled the engine may have stopped while idle; restart lazily.
      if !engineRunning {
        try engine.start()
        engineRunning = true
      }
      let pattern = try CHHapticPattern(events: [event], parameters: [])
      let player = try engine.makePlayer(with: pattern)
      try player.start(atTime: CHHapticTimeImmediate)
      return true
    } catch {
      engineRunning = false
      return false
    }
  }
}
