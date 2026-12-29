// Copyright 2026 Google LLC

import CoreGraphics
import Foundation

public struct LayoutInsets: Equatable, Sendable {
  public var top: CGFloat
  public var leading: CGFloat
  public var bottom: CGFloat
  public var trailing: CGFloat

  public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
    self.top = top
    self.leading = leading
    self.bottom = bottom
    self.trailing = trailing
  }

  public static let zero = LayoutInsets()
}

public struct ViewportLayout: Equatable, Sendable {
  public enum Orientation: Equatable, Sendable { case portrait, landscape }

  public var orientation: Orientation
  public var gameRect: CGRect
  public var bezelRect: CGRect
  public var screenRegion: CGRect
  public var controlsRect: CGRect

  public struct Parameters: Equatable, Sendable {
    public var container: CGSize
    public var safeArea: LayoutInsets
    public var aspectRatio: CGFloat
    public var baseSize: CGSize
    public var displayScale: CGFloat
    public var integerScaling: Bool
    public var touchControlsVisible: Bool

    public init(
      container: CGSize, safeArea: LayoutInsets, aspectRatio: CGFloat, baseSize: CGSize = .zero,
      displayScale: CGFloat = 3, integerScaling: Bool = false, touchControlsVisible: Bool = true
    ) {
      self.container = container
      self.safeArea = safeArea
      self.aspectRatio = aspectRatio
      self.baseSize = baseSize
      self.displayScale = displayScale
      self.integerScaling = integerScaling
      self.touchControlsVisible = touchControlsVisible
    }
  }

  public static let shellMargin: CGFloat = 14
  public static let bezelPadding: CGFloat = 14
  public static let bezelLabelStrip: CGFloat = 18
  public static let maxPortraitScreenFraction: CGFloat = 0.56

  public static func compute(_ p: Parameters) -> ViewportLayout {
    let size = p.container
    let scale = max(p.displayScale, 1)
    let aspect = p.aspectRatio > 0.05 ? p.aspectRatio : 4.0 / 3.0
    func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded(.down) / scale }

    if size.width <= size.height {
      let top = p.safeArea.top
      let availableWidth = size.width - 2 * (shellMargin + bezelPadding)
      var gameWidth = availableWidth
      var gameHeight = gameWidth / aspect
      let maxGameHeight =
        max(size.height, size.width * 1.4) * maxPortraitScreenFraction - top
        - 2 * (shellMargin + bezelPadding) - bezelLabelStrip
      if gameHeight > maxGameHeight {
        gameHeight = maxGameHeight
        gameWidth = gameHeight * aspect
      }
      if p.integerScaling, p.baseSize.width > 0, p.baseSize.height > 0 {
        let pxWidth = gameWidth * scale
        let factor = max(1, (pxWidth / p.baseSize.width).rounded(.down))
        let fittedWidth = factor * p.baseSize.width / scale
        if fittedWidth <= gameWidth {
          gameWidth = fittedWidth
          gameHeight = fittedWidth / aspect
        }
      }
      gameWidth = snap(gameWidth)
      gameHeight = snap(gameHeight)
      let originX = snap((size.width - gameWidth) / 2)
      let originY = snap(top + shellMargin + bezelPadding)
      let gameRect = CGRect(x: originX, y: originY, width: gameWidth, height: gameHeight)
      let bezelRect = CGRect(
        x: shellMargin, y: top + shellMargin,
        width: size.width - 2 * shellMargin,
        height: gameHeight + 2 * bezelPadding + bezelLabelStrip)
      let screenRegion = CGRect(
        x: 0, y: 0, width: size.width, height: bezelRect.maxY + shellMargin)
      let controlsRect = CGRect(
        x: 0, y: screenRegion.maxY, width: size.width,
        height: max(0, size.height - screenRegion.maxY - p.safeArea.bottom))
      return ViewportLayout(
        orientation: .portrait, gameRect: gameRect, bezelRect: bezelRect,
        screenRegion: screenRegion, controlsRect: controlsRect)
    }

    let safe = CGRect(
      x: p.safeArea.leading, y: p.safeArea.top,
      width: size.width - p.safeArea.leading - p.safeArea.trailing,
      height: size.height - p.safeArea.top - p.safeArea.bottom)
    var w = safe.width
    var h = w / aspect
    if h > safe.height {
      h = safe.height
      w = h * aspect
    }
    if p.integerScaling, p.baseSize.width > 0, p.baseSize.height > 0 {
      let factor = max(1, (h * scale / p.baseSize.height).rounded(.down))
      let fittedHeight = factor * p.baseSize.height / scale
      if fittedHeight <= h {
        h = fittedHeight
        w = h * aspect
      }
    }
    w = snap(w)
    h = snap(h)
    let gameRect = CGRect(
      x: snap(safe.midX - w / 2), y: snap(safe.midY - h / 2), width: w, height: h)
    return ViewportLayout(
      orientation: .landscape, gameRect: gameRect, bezelRect: gameRect,
      screenRegion: CGRect(origin: .zero, size: size),
      controlsRect: CGRect(origin: .zero, size: size))
  }
}

public struct StableInsetsTracker: Equatable, Sendable {
  private var portraitTop: CGFloat = 0
  private var landscape = LayoutInsets.zero

  public init() {}

  public mutating func stabilized(_ insets: LayoutInsets, portrait: Bool) -> LayoutInsets {
    if portrait {
      portraitTop = max(portraitTop, insets.top)
      return LayoutInsets(
        top: portraitTop, leading: insets.leading, bottom: insets.bottom,
        trailing: insets.trailing)
    }
    landscape = LayoutInsets(
      top: max(landscape.top, insets.top), leading: max(landscape.leading, insets.leading),
      bottom: max(landscape.bottom, insets.bottom),
      trailing: max(landscape.trailing, insets.trailing))
    return landscape
  }
}
