// Copyright 2026 Google LLC

import SwiftUI
import UIKit

/// Renders an official Delta controller skin (`.deltaskin` PDF artwork + per-item assets) and
/// handles its input through the native `MultiTouchGamepadSurface`, using the skin's own item
/// frames and extended edges for hit testing.
struct DeltaSkinControllerView: View {
  let layout: DeltaSkinLayout
  /// Opacity for translucent (landscape) skins.
  var translucentOpacity: Double = 0.7
  let heldButtons: Set<VirtualButton>
  let showTouches: Bool
  let showHitBoxes: Bool
  let onButtons: (Set<VirtualButton>) -> Void
  let onFastForwardDown: () -> Void
  let onFastForwardUp: () -> Void
  let onToggleFastForward: () -> Void
  let onMenu: () -> Void
  let onAnalog: (CGVector) -> Void
  let onPointer: (CGPoint?) -> Void

  @State private var activeButtons: JoypadButtons = []
  @State private var ffHeld = false
  @State private var analog: CGVector = .zero
  @State private var touchPoints: [CGPoint] = []

  private var skinOpacity: Double { layout.representation.translucent ? translucentOpacity : 1 }

  var body: some View {
    ZStack(alignment: .topLeading) {
      artwork
        .opacity(skinOpacity)
        .allowsHitTesting(false)

      MultiTouchGamepadSurface(
        mapper: layout,
        onButtonsChanged: { buttons in
          activeButtons = buttons
          onButtons(buttons)
        },
        onFastForwardHold: { held in
          ffHeld = held
          held ? onFastForwardDown() : onFastForwardUp()
        },
        onToggleFastForward: onToggleFastForward,
        onMenu: onMenu,
        onAnalog: { vector in
          analog = vector
          onAnalog(vector)
        },
        onPointer: onPointer,
        onTouchPoints: { points in
          if showTouches { touchPoints = points }
        }
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityElement()
      .accessibilityLabel(L10n.tr(.gamepadA11y))

      if showTouches {
        ForEach(Array(touchPoints.enumerated()), id: \.offset) { _, pt in
          Circle()
            .fill(Color.deltaPurple.opacity(0.45))
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: 44, height: 44)
            .position(pt)
            .allowsHitTesting(false)
        }
      }
    }
    .onDisappear {
      activeButtons = []
      if ffHeld { onFastForwardUp() }
      ffHeld = false
      onButtons([])
      onAnalog(.zero)
      onPointer(nil)
    }
  }

  @ViewBuilder private var artwork: some View {
    ZStack(alignment: .topLeading) {
      if let background = backgroundImage {
        Image(uiImage: background)
          .resizable()
          .interpolation(.high)
          .frame(width: layout.controllerFrame.width, height: layout.controllerFrame.height)
          .position(x: layout.controllerFrame.midX, y: layout.controllerFrame.midY)
      }
      ForEach(Array(layout.items.enumerated()), id: \.offset) { _, placed in
        itemView(placed)
      }
    }
  }

  @ViewBuilder private func itemView(_ placed: DeltaSkinLayout.PlacedItem) -> some View {
    if placed.item.kind == .thumbstick, let name = placed.item.assetName {
      let size = CGSize(
        width: (placed.item.assetSize?.width ?? 0.25) * layout.controllerFrame.width,
        height: (placed.item.assetSize?.height ?? 0.25) * layout.controllerFrame.height)
      if let image = assetImage(name, size: size) {
        let radius = min(placed.frame.width, placed.frame.height) / 2
        Image(uiImage: image)
          .resizable()
          .frame(width: size.width, height: size.height)
          .position(
            x: placed.frame.midX + analog.dx * radius * 0.6,
            y: placed.frame.midY + analog.dy * radius * 0.6)
      }
    } else if placed.item.kind == .dpad {
      let state = DPadState.fromDeltaItem(
        placed.item, system: layout.system, pressed: activeButtons, held: heldButtons)
      let tilt = DPadFeedback.computeTilt(
        frame: placed.frame, targetX: state.targetX, targetY: state.targetY)
      let localFrame = CGRect(origin: .zero, size: placed.frame.size)
      if let name = placed.item.assetName, let image = assetImage(name, size: placed.frame.size) {
        // Standalone D-Pad asset (e.g. GBA portrait): rock in 3D around its exact center so it
        // stays locked inside the skin's recessed cutout, and mask all directional shading to the
        // image's own alpha silhouette (no extra misaligned chevrons or border boxes).
        Image(uiImage: image)
          .resizable()
          .frame(width: placed.frame.width, height: placed.frame.height)
          .overlay {
            DPadImageShadingOverlay(frame: localFrame, state: state, tilt: tilt)
              .mask(
                Image(uiImage: image)
                  .resizable()
                  .frame(width: placed.frame.width, height: placed.frame.height)
              )
          }
          .scaleEffect(state.isPressed ? 0.985 : 1.0, anchor: .center)
          .rotation3DEffect(
            .degrees(tilt.tiltAngleDegrees),
            axis: (x: tilt.tiltAxisX, y: tilt.tiltAxisY, z: 0),
            anchor: .center,
            perspective: 0.42
          )
          .animation(.spring(response: 0.13, dampingFraction: 0.85), value: state)
          .position(x: placed.frame.midX, y: placed.frame.midY)
      } else {
        DPadBakedDirectionalOverlay(frame: localFrame, state: state, tilt: tilt)
          .frame(width: placed.frame.width, height: placed.frame.height)
          .animation(.spring(response: 0.13, dampingFraction: 0.85), value: state)
          .position(x: placed.frame.midX, y: placed.frame.midY)
      }
    } else {
      let pressed = isPressed(placed.item)
      if let name = placed.item.assetName, let image = assetImage(name, size: placed.frame.size) {
        Image(uiImage: image)
          .resizable()
          .frame(width: placed.frame.width, height: placed.frame.height)
          .brightness(pressed ? -0.18 : 0)
          .scaleEffect(pressed ? 0.95 : 1)
          .position(x: placed.frame.midX, y: placed.frame.midY)
      } else if pressed {
        // Skins whose buttons are baked into the background: show a subtle press highlight.
        pressHighlight(placed)
      }
    }
    if showHitBoxes {
      Rectangle()
        .stroke(Color.deltaPurple, lineWidth: 1)
        .frame(width: placed.extendedFrame.width, height: placed.extendedFrame.height)
        .position(x: placed.extendedFrame.midX, y: placed.extendedFrame.midY)
    }
  }

  @ViewBuilder private func pressHighlight(_ placed: DeltaSkinLayout.PlacedItem) -> some View {
    let isRound = abs(placed.frame.width - placed.frame.height) < placed.frame.width * 0.2
    Group {
      if isRound {
        Circle().fill(Color.white.opacity(0.28))
      } else {
        RoundedRectangle(cornerRadius: min(placed.frame.height, placed.frame.width) * 0.35)
          .fill(Color.white.opacity(0.24))
      }
    }
    .frame(width: placed.frame.width, height: placed.frame.height)
    .position(x: placed.frame.midX, y: placed.frame.midY)
  }

  private func isPressed(_ item: DeltaSkin.Item) -> Bool {
    switch item.kind {
    case .buttons:
      return item.inputs.contains { input in
        if case .button(let button) = DeltaSkin.action(for: input, system: layout.system) {
          return activeButtons.contains(button) || heldButtons.contains(button)
        }
        if DeltaSkin.action(for: input, system: layout.system) == .fastForward { return ffHeld }
        return false
      }
    case .dpad:
      return !activeButtons.intersection(JoypadButtons.dpadMask).isEmpty
    case .thumbstick, .touchScreen:
      return false
    }
  }

  private var backgroundImage: UIImage? {
    guard let name = layout.representation.backgroundAsset else { return nil }
    return assetImage(name, size: layout.controllerFrame.size)
  }

  private func assetImage(_ name: String, size: CGSize) -> UIImage? {
    DeltaSkinRenderer.image(named: name, skin: layout.skin, size: size)
  }
}

/// Alpha-masked 3D rocker lighting overlay for standalone `.deltaskin` D-Pad artwork (e.g. GBA
/// portrait): darkens the depressed arm and subtly highlights the opposite lifted edge without
/// drawing extra chevrons or outlines that could misalign with the artwork.
private struct DPadImageShadingOverlay: View {
  let frame: CGRect
  let state: DPadState
  let tilt: DPadTiltTransform

  var body: some View {
    let s = min(frame.width, frame.height)
    ZStack {
      if tilt.magnitude > 0.01 {
        LinearGradient(
          colors: [
            Color.white.opacity(0.22 * Double(tilt.magnitude)),
            Color.clear,
            Color.black.opacity(0.42 * Double(tilt.magnitude)),
          ],
          startPoint: UnitPoint(x: 0.5 - state.targetX * 0.5, y: 0.5 - state.targetY * 0.5),
          endPoint: UnitPoint(x: 0.5 + state.targetX * 0.5, y: 0.5 + state.targetY * 0.5)
        )

        let spotRadius = s * 0.36
        Circle()
          .fill(
            RadialGradient(
              colors: [
                Color.black.opacity(0.28 * Double(tilt.magnitude)),
                Color.clear,
              ],
              center: .center,
              startRadius: 0,
              endRadius: spotRadius
            )
          )
          .frame(width: spotRadius * 2, height: spotRadius * 2)
          .position(
            x: frame.midX + state.targetX * s * 0.33,
            y: frame.midY + state.targetY * s * 0.33
          )
      }
    }
    .frame(width: frame.width, height: frame.height)
    .allowsHitTesting(false)
  }
}

/// Soft, borderless directional feedback for skins whose D-Pad is baked into the background (NDS,
/// GBC, NES, SNES, N64, Genesis, GBA landscape): shades only the pressed arm(s) with a smooth
/// depressed gradient + gliding radial glow so it stays aligned across all skin styles.
private struct DPadBakedDirectionalOverlay: View {
  let frame: CGRect
  let state: DPadState
  let tilt: DPadTiltTransform

  var body: some View {
    let s = min(frame.width, frame.height)
    ZStack(alignment: .topLeading) {
      ForEach(DPadDirection.allCases, id: \.self) { dir in
        let active = state.isActive(dir)
        let arm = DPadFeedback.armRect(in: frame, direction: dir)
        let radius = min(arm.width, arm.height) * 0.22
        let (startPt, endPt) = gradientPoints(for: dir)
        RoundedRectangle(cornerRadius: radius)
          .fill(
            LinearGradient(
              colors: [
                Color.black.opacity(0.06),
                Color.black.opacity(0.32),
              ],
              startPoint: startPt,
              endPoint: endPt
            )
          )
          .frame(width: arm.width, height: arm.height)
          .position(x: arm.midX, y: arm.midY)
          .opacity(active ? 1 : 0)
      }

      if tilt.magnitude > 0.01 {
        let pressRadius = s * 0.32
        Circle()
          .fill(
            RadialGradient(
              colors: [
                Color.white.opacity(0.26 * Double(tilt.magnitude)),
                Color.clear,
              ],
              center: .center,
              startRadius: 0,
              endRadius: pressRadius
            )
          )
          .frame(width: pressRadius * 2, height: pressRadius * 2)
          .position(
            x: frame.midX + state.targetX * s * 0.31,
            y: frame.midY + state.targetY * s * 0.31
          )
      }
    }
    .allowsHitTesting(false)
  }

  private func gradientPoints(for dir: DPadDirection) -> (UnitPoint, UnitPoint) {
    switch dir {
    case .up: return (.bottom, .top)
    case .down: return (.top, .bottom)
    case .left: return (.trailing, .leading)
    case .right: return (.leading, .trailing)
    }
  }
}
