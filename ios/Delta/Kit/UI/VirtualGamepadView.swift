// Copyright 2026 Google LLC

import SwiftUI
import UIKit

extension SkinColor {
  var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// On-screen controller.
///
/// All touch handling goes through a single full-bleed `MultiTouchGamepadSurface` (a native
/// multi-touch `UIView`), so presses register on touch-down with no SwiftUI gesture arbitration
/// delay, a thumb can slide between buttons (B -> A) without lifting, a thumb resting between
/// two face buttons presses both, and a touch that starts on the D-Pad keeps steering it even
/// after sliding outside the D-Pad. The SwiftUI controls below are purely visual.
struct VirtualGamepadView: View {
  let layout: ConsoleControlsLayout
  let gamepad: GamepadLayout
  let palette: GBASkinPalette
  /// Per-button face colors from `DeltaControllerSkin.buttonFaceColors` (e.g. SNES 4-color).
  var buttonFaceColors: [VirtualButton: SkinColor] = [:]
  let translucent: Bool
  let fastForwardActive: Bool
  let fastForwardMultiplier: Int
  let heldButtons: Set<VirtualButton>
  let showHitBoxes: Bool
  let showTouches: Bool
  let onButtons: (Set<VirtualButton>) -> Void
  let onFastForwardDown: () -> Void
  let onFastForwardUp: () -> Void
  let onMenu: () -> Void

  @State private var activeButtons: JoypadButtons = []
  @State private var ffHeld: Bool = false
  @State private var touchPoints: [CGPoint] = []

  var body: some View {
    ZStack(alignment: .topLeading) {
      controls
        .allowsHitTesting(false)

      MultiTouchGamepadSurface(
        layout: layout,
        hasStartSelect: gamepad.hasStartSelect,
        onButtonsChanged: { buttons in
          activeButtons = buttons
          onButtons(buttons)
        },
        onFastForwardHold: { held in
          ffHeld = held
          held ? onFastForwardDown() : onFastForwardUp()
        },
        onMenu: onMenu,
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
    }
  }

  @ViewBuilder private var controls: some View {
    ZStack(alignment: .topLeading) {
      DPadControl(
        palette: palette, translucent: translucent,
        active: activeButtons.union(heldButtons).intersection(JoypadButtons.dpadMask)
      )
      .frame(width: layout.dpad.width, height: layout.dpad.height)
      .overlay {
        if showHitBoxes {
          Rectangle().stroke(Color.deltaPurple, lineWidth: 1.5)
        }
      }
      .position(x: layout.dpad.midX, y: layout.dpad.midY)

      ForEach(Array(layout.faceButtons.keys).sorted { $0.retroID < $1.retroID }, id: \.self) {
        button in
        let rect = layout.faceButtons[button]!
        let isHeld = heldButtons.contains(button)
        let customFace = buttonFaceColors[button]
        let faceFill = customFace ?? palette.face
        PressableControl(
          shape: .circle, label: gamepad.faceLabels[button] ?? button.rawValue.uppercased(),
          fill: isHeld ? palette.active : faceFill,
          pressedFill: customFace?.scaled(0.62) ?? palette.facePressed,
          icon: isHeld ? palette.activeIcon : (customFace?.contrastingIcon ?? palette.faceIcon),
          stroke: palette.faceStroke, translucent: translucent,
          pressed: activeButtons.contains(button)
        )
        .frame(width: rect.width, height: rect.height)
        .overlay {
          if showHitBoxes {
            Circle()
              .stroke(Color.deltaPurple, lineWidth: 1.5)
              .frame(
                width: rect.width * ConsoleControlsLayout.faceHitRadiusScale,
                height: rect.height * ConsoleControlsLayout.faceHitRadiusScale)
          }
        }
        .position(x: rect.midX, y: rect.midY)
      }

      ForEach(Array(layout.shoulderButtons.keys).sorted { $0.retroID < $1.retroID }, id: \.self) {
        button in
        let rect = layout.shoulderButtons[button]!
        let isHeld = heldButtons.contains(button)
        PressableControl(
          shape: .capsule, label: button.rawValue.uppercased(),
          fill: isHeld ? palette.active : palette.cap,
          pressedFill: palette.capPressed, icon: isHeld ? palette.activeIcon : palette.capIcon,
          stroke: palette.faceStroke, translucent: translucent,
          pressed: activeButtons.contains(button)
        )
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
      }

      if gamepad.hasStartSelect {
        PressableControl(
          shape: .capsule, label: "SELECT", fill: palette.cap, pressedFill: palette.capPressed,
          icon: palette.capIcon, stroke: palette.faceStroke, translucent: translucent,
          fontScale: 0.42, pressed: activeButtons.contains(.select)
        )
        .frame(width: layout.select.width, height: layout.select.height)
        .position(x: layout.select.midX, y: layout.select.midY)
        PressableControl(
          shape: .capsule, label: "START", fill: palette.cap, pressedFill: palette.capPressed,
          icon: palette.capIcon, stroke: palette.faceStroke, translucent: translucent,
          fontScale: 0.42, pressed: activeButtons.contains(.start)
        )
        .frame(width: layout.start.width, height: layout.start.height)
        .position(x: layout.start.midX, y: layout.start.midY)
      }

      PressableControl(
        shape: .circle, label: fastForwardActive ? "\(fastForwardMultiplier)×" : "▶▶",
        fill: fastForwardActive ? palette.active : palette.cap,
        pressedFill: palette.active, icon: fastForwardActive ? palette.activeIcon : palette.capIcon,
        stroke: palette.faceStroke, translucent: translucent, fontScale: 0.34,
        pressed: ffHeld
      )
      .frame(width: layout.fastForward.width, height: layout.fastForward.height)
      .position(x: layout.fastForward.midX, y: layout.fastForward.midY)
      .accessibilityLabel(L10n.tr(.gamepadFastForwardA11y))

      PressableControl(
        shape: .circle, label: "MENU", fill: palette.cap, pressedFill: palette.capPressed,
        icon: palette.capIcon, stroke: palette.faceStroke, translucent: translucent,
        fontScale: 0.28, pressed: false
      )
      .frame(width: layout.menu.width, height: layout.menu.height)
      .position(x: layout.menu.midX, y: layout.menu.midY)
      .accessibilityLabel(L10n.tr(.gamepadPauseMenuA11y))
    }
  }
}

// MARK: - Native multi-touch surface

/// Full-bleed native multi-touch input surface for an on-screen controller (procedural
/// `ConsoleControlsLayout` or official `DeltaSkinLayout`).
struct MultiTouchGamepadSurface: UIViewRepresentable {
  let mapper: any GamepadTouchMapper
  var hasStartSelect: Bool = true
  let onButtonsChanged: (JoypadButtons) -> Void
  let onFastForwardHold: (Bool) -> Void
  var onToggleFastForward: () -> Void = {}
  let onMenu: () -> Void
  var onAnalog: (CGVector) -> Void = { _ in }
  var onPointer: (CGPoint?) -> Void = { _ in }
  var onTouchPoints: ([CGPoint]) -> Void = { _ in }

  init(
    layout: ConsoleControlsLayout, hasStartSelect: Bool = true,
    onButtonsChanged: @escaping (JoypadButtons) -> Void,
    onFastForwardHold: @escaping (Bool) -> Void, onMenu: @escaping () -> Void,
    onTouchPoints: @escaping ([CGPoint]) -> Void = { _ in }
  ) {
    mapper = layout
    self.hasStartSelect = hasStartSelect
    self.onButtonsChanged = onButtonsChanged
    self.onFastForwardHold = onFastForwardHold
    self.onMenu = onMenu
    self.onTouchPoints = onTouchPoints
  }

  init(
    mapper: any GamepadTouchMapper,
    onButtonsChanged: @escaping (JoypadButtons) -> Void,
    onFastForwardHold: @escaping (Bool) -> Void,
    onToggleFastForward: @escaping () -> Void,
    onMenu: @escaping () -> Void,
    onAnalog: @escaping (CGVector) -> Void,
    onPointer: @escaping (CGPoint?) -> Void,
    onTouchPoints: @escaping ([CGPoint]) -> Void = { _ in }
  ) {
    self.mapper = mapper
    self.onButtonsChanged = onButtonsChanged
    self.onFastForwardHold = onFastForwardHold
    self.onToggleFastForward = onToggleFastForward
    self.onMenu = onMenu
    self.onAnalog = onAnalog
    self.onPointer = onPointer
    self.onTouchPoints = onTouchPoints
  }

  func makeUIView(context: Context) -> MultiTouchGamepadView {
    let view = MultiTouchGamepadView()
    configure(view)
    return view
  }

  func updateUIView(_ view: MultiTouchGamepadView, context: Context) {
    configure(view)
  }

  static func dismantleUIView(_ view: MultiTouchGamepadView, coordinator: ()) {
    view.releaseAllTouches()
  }

  private func configure(_ view: MultiTouchGamepadView) {
    view.mapper = mapper
    view.hasStartSelect = hasStartSelect
    view.onButtonsChanged = onButtonsChanged
    view.onFastForwardHold = onFastForwardHold
    view.onToggleFastForward = onToggleFastForward
    view.onMenu = onMenu
    view.onAnalog = onAnalog
    view.onPointer = onPointer
    view.onTouchPoints = onTouchPoints
  }
}

/// Tracks every active `UITouch` and recomputes the union of pressed inputs on each touch
/// event, so presses register immediately on touch-down and multiple simultaneous thumbs work.
final class MultiTouchGamepadView: UIView {
  var mapper: any GamepadTouchMapper = ConsoleControlsLayout(
    dpad: .zero, faceButtons: [:], shoulderButtons: [:], start: .zero, select: .zero,
    menu: .zero, fastForward: .zero, powerLED: .zero, badgeAnchor: .zero, speaker: .zero)
  var hasStartSelect = true
  var onButtonsChanged: (JoypadButtons) -> Void = { _ in }
  var onFastForwardHold: (Bool) -> Void = { _ in }
  var onToggleFastForward: () -> Void = {}
  var onMenu: () -> Void = {}
  var onAnalog: (CGVector) -> Void = { _ in }
  var onPointer: (CGPoint?) -> Void = { _ in }
  var onTouchPoints: ([CGPoint]) -> Void = { _ in }

  /// Active touches, keyed by touch identity, with the directional control each locked onto.
  private var activeTouches: [ObjectIdentifier: Int?] = [:]
  private var touchPoints: [ObjectIdentifier: CGPoint] = [:]
  private var touchOrder: [ObjectIdentifier] = []
  private var menuTouches: Set<ObjectIdentifier> = []
  private var currentButtons: JoypadButtons = []
  private var currentFastForward = false
  private var currentToggle = false
  private var currentAnalog: CGVector?
  private var currentPointer: CGPoint?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true
    isExclusiveTouch = false
    backgroundColor = .clear
    isOpaque = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard window != nil else {
      releaseAllTouches()
      return
    }
    // Make sure no ancestor gesture recognizer delays or cancels touch delivery to the
    // controller (iOS otherwise delays touch-down near the screen edges).
    // Stop before UIWindow and never touch the system gesture gate recognizers, which must
    // keep their own configuration.
    var ancestor: UIView? = superview
    while let view = ancestor, !(view is UIWindow) {
      for recognizer in view.gestureRecognizers ?? []
      where !String(describing: type(of: recognizer)).contains("SystemGestureGate") {
        recognizer.delaysTouchesBegan = false
        recognizer.cancelsTouchesInView = false
      }
      ancestor = view.superview
    }
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    // Only claim touches on (or near) a control; everything else (e.g. the DS touch screen of
    // the procedural layout) passes through to the views underneath.
    mapper.claims(point)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    var openMenu = false
    for touch in touches {
      let id = ObjectIdentifier(touch)
      let point = touch.location(in: self)
      let lock = mapper.lockTarget(at: point)
      if lock == nil && mapper.sample(at: point, locked: nil).menu {
        menuTouches.insert(id)
        openMenu = true
        continue
      }
      activeTouches[id] = .some(lock)
      touchPoints[id] = point
      touchOrder.append(id)
    }
    recompute()
    if openMenu {
      Haptics.shared.buttonPress()
      onMenu()
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard activeTouches[id] != nil else { continue }
      touchPoints[id] = touch.location(in: self)
    }
    recompute()
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    endTouches(touches)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    endTouches(touches)
  }

  private func endTouches(_ touches: Set<UITouch>) {
    for touch in touches {
      let id = ObjectIdentifier(touch)
      activeTouches[id] = nil
      touchPoints[id] = nil
      touchOrder.removeAll { $0 == id }
      menuTouches.remove(id)
    }
    recompute()
  }

  /// Releases every touch (e.g. when the view leaves the window).
  func releaseAllTouches() {
    activeTouches.removeAll()
    touchPoints.removeAll()
    touchOrder.removeAll()
    menuTouches.removeAll()
    recompute()
  }

  private func recompute() {
    var newButtons: JoypadButtons = []
    var newFastForward = false
    var newToggle = false
    var newAnalog: CGVector?
    var newPointer: CGPoint?
    for id in touchOrder {
      guard let point = touchPoints[id], let lock = activeTouches[id] else { continue }
      let hit = mapper.sample(at: point, locked: lock)
      newButtons.formUnion(hit.buttons)
      newFastForward = newFastForward || hit.holdFastForward
      newToggle = newToggle || hit.toggleFastForward
      if newAnalog == nil { newAnalog = hit.analog }
      if newPointer == nil { newPointer = hit.pointer }
    }
    if !hasStartSelect {
      newButtons.subtract([.start, .select])
    }
    onTouchPoints(touchOrder.compactMap { touchPoints[$0] })

    let oldButtons = currentButtons
    let oldFastForward = currentFastForward
    let oldToggle = currentToggle
    let oldAnalog = currentAnalog
    let oldPointer = currentPointer
    currentButtons = newButtons
    currentFastForward = newFastForward
    currentToggle = newToggle
    currentAnalog = newAnalog
    currentPointer = newPointer

    if newButtons != oldButtons {
      onButtonsChanged(newButtons)
    }
    if newFastForward != oldFastForward {
      onFastForwardHold(newFastForward)
    }
    if newToggle && !oldToggle {
      onToggleFastForward()
    }
    if newAnalog != oldAnalog {
      onAnalog(newAnalog ?? .zero)
    }
    if newPointer != oldPointer {
      onPointer(newPointer)
    }
    Self.playHaptics(
      old: oldButtons, new: newButtons,
      oldFastForward: oldFastForward || oldToggle || oldAnalog != nil,
      newFastForward: newFastForward || newToggle || newAnalog != nil)
  }

  private static func playHaptics(
    old: JoypadButtons, new: JoypadButtons, oldFastForward: Bool, newFastForward: Bool
  ) {
    let dpadMask = JoypadButtons.dpadMask
    let oldFace = old.subtracting(dpadMask)
    let newFace = new.subtracting(dpadMask)
    let oldDPad = old.intersection(dpadMask)
    let newDPad = new.intersection(dpadMask)
    let pressed = !newFace.subtracting(oldFace).isEmpty || (newFastForward && !oldFastForward)
    let released = !oldFace.subtracting(newFace).isEmpty || (oldFastForward && !newFastForward)
    if pressed || (oldDPad.isEmpty && !newDPad.isEmpty) {
      // A new button (or the D-Pad from neutral) went down.
      Haptics.shared.buttonPress()
    } else if oldDPad != newDPad && !newDPad.isEmpty {
      // The D-Pad rolled to a different direction while held.
      Haptics.shared.thumbstickMove()
    } else if released {
      Haptics.shared.buttonRelease()
    }
  }
}

// MARK: - Visual-only controls

struct PressableControl: View {
  enum ShapeKind { case circle, capsule }

  let shape: ShapeKind
  let label: String
  let fill: SkinColor
  let pressedFill: SkinColor
  let icon: SkinColor
  let stroke: SkinColor
  let translucent: Bool
  var fontScale: CGFloat = 0.5
  let pressed: Bool

  var body: some View {
    GeometryReader { geo in
      let fillColor = (pressed ? pressedFill : fill).color.opacity(translucent ? 0.55 : 1)
      ZStack {
        switch shape {
        case .circle:
          Circle().fill(fillColor)
            .overlay(Circle().stroke(stroke.color, lineWidth: 1.5))
            .shadow(color: .black.opacity(pressed ? 0.1 : 0.35), radius: pressed ? 1 : 3, y: 2)
        case .capsule:
          Capsule().fill(fillColor)
            .overlay(Capsule().stroke(stroke.color, lineWidth: 1))
            .shadow(color: .black.opacity(pressed ? 0.1 : 0.3), radius: pressed ? 1 : 2, y: 1)
        }
        Text(label)
          .font(
            .system(
              size: min(geo.size.width, geo.size.height) * fontScale, weight: .bold,
              design: .rounded)
          )
          .foregroundStyle(icon.color)
          .minimumScaleFactor(0.5)
          .lineLimit(1)
      }
      .scaleEffect(pressed ? 0.94 : 1)
    }
  }
}

struct DPadControl: View {
  let palette: GBASkinPalette
  let translucent: Bool
  let active: Set<VirtualButton>

  var body: some View {
    GeometryReader { geo in
      let s = min(geo.size.width, geo.size.height)
      let arm = s * 0.34
      let state = DPadState.fromButtons(active)
      let localFrame = CGRect(origin: .zero, size: geo.size)
      let tilt = DPadFeedback.computeTilt(
        frame: localFrame,
        targetX: state.targetX,
        targetY: state.targetY,
        maxTiltDegrees: 12.0
      )
      let crossShape = DPadCrossShape(armRatio: 0.34, lengthRatio: 0.92, cornerRatio: 0.05)

      ZStack {
        Circle().fill(palette.ring.color.opacity(translucent ? 0.25 : 0.55))

        ZStack {
          crossShape
            .fill(palette.cap.color.opacity(translucent ? 0.6 : 1))
            .shadow(
              color: .black.opacity(0.4 - 0.1 * Double(tilt.magnitude)),
              radius: 3 - 0.8 * tilt.magnitude,
              x: -state.targetX * s * 0.018,
              y: 2 - state.targetY * s * 0.018
            )

          if tilt.magnitude > 0.01 {
            // 3D rocker shading + directional accent glow clipped to the cross silhouette.
            LinearGradient(
              colors: [
                Color.white.opacity(0.20 * Double(tilt.magnitude)),
                Color.clear,
                Color.black.opacity(0.36 * Double(tilt.magnitude)),
              ],
              startPoint: UnitPoint(
                x: 0.5 - state.targetX * 0.5, y: 0.5 - state.targetY * 0.5),
              endPoint: UnitPoint(
                x: 0.5 + state.targetX * 0.5, y: 0.5 + state.targetY * 0.5)
            )
            .overlay(
              RadialGradient(
                colors: [
                  palette.active.color.opacity(0.30 * Double(tilt.magnitude)),
                  Color.clear,
                ],
                center: UnitPoint(
                  x: 0.5 + state.targetX * 0.30, y: 0.5 + state.targetY * 0.30),
                startRadius: 0,
                endRadius: s * 0.36
              )
            )
            .clipShape(crossShape)
          }

          Circle()
            .fill(palette.capPressed.color.opacity(0.35))
            .frame(width: arm * 0.55)

          ForEach([VirtualButton.up, .down, .left, .right], id: \.self) { dir in
            let isDirActive = active.contains(dir)
            Triangle()
              .fill((isDirActive ? palette.active : palette.capIcon).color)
              .frame(width: arm * 0.34, height: arm * 0.26)
              .scaleEffect(isDirActive ? 1.16 : 1.0)
              .rotationEffect(rotation(dir))
              .offset(offset(dir, distance: s * 0.33))
          }
        }
        .scaleEffect(state.isPressed ? 0.985 : 1.0, anchor: .center)
        .rotation3DEffect(
          .degrees(tilt.tiltAngleDegrees),
          axis: (x: tilt.tiltAxisX, y: tilt.tiltAxisY, z: 0),
          anchor: .center,
          perspective: 0.42
        )
        .animation(.spring(response: 0.13, dampingFraction: 0.85), value: state)
      }
      .frame(width: geo.size.width, height: geo.size.height)
    }
  }

  private func rotation(_ dir: VirtualButton) -> Angle {
    switch dir {
    case .up: return .degrees(0)
    case .right: return .degrees(90)
    case .down: return .degrees(180)
    default: return .degrees(270)
    }
  }

  private func offset(_ dir: VirtualButton, distance: CGFloat) -> CGSize {
    switch dir {
    case .up: return CGSize(width: 0, height: -distance)
    case .down: return CGSize(width: 0, height: distance)
    case .left: return CGSize(width: -distance, height: 0)
    default: return CGSize(width: distance, height: 0)
    }
  }
}

private struct DPadCrossShape: Shape {
  let armRatio: CGFloat
  let lengthRatio: CGFloat
  let cornerRatio: CGFloat

  func path(in rect: CGRect) -> Path {
    let s = min(rect.width, rect.height)
    let arm = s * armRatio
    let len = s * lengthRatio
    let corner = s * cornerRatio
    let vRect = CGRect(x: rect.midX - arm / 2, y: rect.midY - len / 2, width: arm, height: len)
    let hRect = CGRect(x: rect.midX - len / 2, y: rect.midY - arm / 2, width: len, height: arm)
    var p = Path(roundedRect: vRect, cornerRadius: corner)
    p.addRoundedRect(in: hRect, cornerSize: CGSize(width: corner, height: corner))
    return p
  }
}

struct Triangle: Shape {
  func path(in rect: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: rect.midX, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    p.closeSubpath()
    return p
  }
}
