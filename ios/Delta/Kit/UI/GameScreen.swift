// Copyright 2026 Google LLC

import GameController
import SwiftUI
import UIKit

/// Routes hardware gamepad events to the game (GameController handlers) instead of SwiftUI / UIKit
/// focus navigation, which otherwise intercepts D-Pad / A / B presses on iOS 18+ when
/// `GCSupportsControllerUserInteraction` is enabled.
struct GameControllerEventRoutingModifier: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 18.0, *) {
      content.handlesGameControllerEvents(matching: .gamepad)
    } else {
      content
    }
  }
}

final class InsetsHolder: ObservableObject {
  var tracker = StableInsetsTracker()
}

enum WindowInsets {
  @MainActor
  static func current() -> LayoutInsets {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    let i = window?.safeAreaInsets ?? .zero
    return LayoutInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
  }
}

struct GameScreen: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject var preferences: PreferencesStore
  let onExit: () -> Void

  @StateObject private var controllers = GameControllerMonitor()
  @StateObject private var insets = InsetsHolder()
  @ObservedObject private var l10n = L10nStore.shared
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.displayScale) private var displayScale
  @State private var showMenu = false

  private var prefs: AppPreferences { preferences.preferences }

  var body: some View {
    GeometryReader { geo in
      let size = geo.size
      let portrait = size.width <= size.height
      let stable = insets.tracker.stabilized(WindowInsets.current(), portrait: portrait)
      let core = session.core
      let aspect = CGFloat(
        core.aspectRatio > 0 ? Double(core.aspectRatio) : session.rom.system.defaultAspectRatio)
      let touchVisible = !controllers.isConnected || prefs.alwaysShowTouchControls
      let viewport = ViewportLayout.compute(
        .init(
          container: size, safeArea: stable, aspectRatio: aspect,
          baseSize: CGSize(width: Int(core.baseWidth), height: Int(core.baseHeight)),
          displayScale: displayScale, integerScaling: prefs.integerScaling,
          touchControlsVisible: touchVisible))
      let controlsRegion =
        portrait
        ? viewport.controlsRect
        : CGRect(
          x: stable.leading, y: stable.top, width: size.width - stable.leading - stable.trailing,
          height: size.height - stable.top - stable.bottom)
      let controls = ConsoleControlsLayout.compute(
        in: controlsRegion, gamepad: session.rom.system.gamepadLayout, landscape: !portrait)
      let skin = prefs.skin(
        for: session.rom.system, orientation: portrait ? .portrait : .landscape)
      let sourceSize = CGSize(
        width: CGFloat(max(core.baseHeight, 1)) * aspect, height: CGFloat(max(core.baseHeight, 1)))

      if let officialSkin = DeltaSkin.bundled(for: session.rom.system),
        let skinLayout = DeltaSkinLayout.compute(
          skin: officialSkin, system: session.rom.system, container: size,
          sourceSize: sourceSize, topInset: stable.top, controllerVisible: touchVisible)
      {
        officialSkinScreen(skinLayout, size: size)
      } else {
        proceduralScreen(
          size: size, portrait: portrait, viewport: viewport, controls: controls, skin: skin,
          touchVisible: touchVisible)
      }
    }
    .background(Color.black)
    .modifier(GameControllerEventRoutingModifier())
    .ignoresSafeArea()
    .ignoresSafeArea(.keyboard)
    .statusBarHidden(!ExperimentalFeatures.shared.isEnabled("showStatusBar"))
    .persistentSystemOverlays(.hidden)
    .fullScreenCover(isPresented: $showMenu, onDismiss: { session.resume() }) {
      DeltaPauseMenuView(session: session, preferences: preferences) {
        showMenu = false
        DispatchQueue.main.async { onExit() }
      }
      .presentationBackground(.clear)
    }
    .onAppear {
      Haptics.shared.enabled = prefs.haptics
      Haptics.shared.thumbstickEnabled = prefs.thumbstickHaptics
      Haptics.shared.prepare()
      session.core.audioVolume = Float(prefs.volume)
      if let cheats = prefs.cheatsByROM[session.rom.id] {
        session.applyCheats(cheats)
      }
      controllers.onMask = { session.setHardwareMask($0) }
      controllers.onAnalog = { stick, x, y in session.setAnalog(stick: stick, x: x, y: y) }
      controllers.onHome = { openMenu() }
      controllers.refresh()
    }
    .onDisappear {
      controllers.stop()
    }
    .onChange(of: prefs.haptics) { _, newValue in Haptics.shared.enabled = newValue }
    .onChange(of: prefs.thumbstickHaptics) { _, newValue in
      Haptics.shared.thumbstickEnabled = newValue
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .background:
        session.suspend()
      case .active:
        controllers.refresh()
        if !showMenu { session.resume() }
      default:
        break
      }
    }
  }

  // MARK: Official Delta skin

  /// App Store Delta gameplay: pure black background, the game screen(s) placed by the skin's
  /// layout, and the official `.deltaskin` artwork pinned to the bottom (no HUD).
  @ViewBuilder
  private func officialSkinScreen(_ layout: DeltaSkinLayout, size: CGSize) -> some View {
    ZStack(alignment: .topLeading) {
      Color.black

      ForEach(Array(layout.screens.enumerated()), id: \.offset) { index, screen in
        let handlesTouchScreen =
          layout.items.isEmpty && session.rom.system == .nds
          && index == layout.screens.count - 1
        gameScreen(screen, layout: layout, handlesTouchScreen: handlesTouchScreen)
      }

      if !layout.items.isEmpty {
        DeltaSkinControllerView(
          layout: layout,
          translucentOpacity: prefs.controllerOpacity,
          heldButtons: session.heldButtons,
          showTouches: ExperimentalFeatures.shared.isEnabled("showTouches"),
          showHitBoxes: ExperimentalFeatures.shared.isEnabled("skinDebugging"),
          onButtons: { session.setVirtualButtons($0) },
          onFastForwardDown: { session.fastForwardDown() },
          onFastForwardUp: { session.fastForwardUp() },
          onToggleFastForward: { session.setFastForwardActive(!session.fastForward.isActive) },
          onMenu: { openMenu() },
          onAnalog: { vector in
            session.setAnalog(
              stick: 0, x: GamepadSnapshot.analogValue(vector.dx),
              y: GamepadSnapshot.analogValue(vector.dy))
          },
          onPointer: { point in
            if let point {
              session.setPointer(
                pressed: true, normalizedX: Double(point.x), normalizedY: Double(point.y))
            } else {
              session.setPointer(pressed: false, normalizedX: 0, normalizedY: 0)
            }
          }
        )
        .frame(width: size.width, height: size.height)
        .defersSystemGestures(on: .all)
      } else {
        controllerBadge
          .position(x: size.width / 2, y: size.height * 0.85)
      }

      if session.fastForward.isActive, let first = layout.screens.first {
        Text("▶▶ \(session.fastForward.multiplier)×")
          .font(.caption.bold().monospacedDigit())
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(Color.deltaPurple, in: Capsule())
          .foregroundStyle(.white)
          .position(x: first.frame.maxX - 34, y: first.frame.minY + 16)
          .allowsHitTesting(false)
      }

      if let message = session.lastMessage, let first = layout.screens.first {
        Text(message)
          .font(.footnote.weight(.semibold))
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(.ultraThinMaterial, in: Capsule())
          .position(x: size.width / 2, y: first.frame.maxY - 22)
          .transition(.opacity)
          .allowsHitTesting(false)
      }
    }
    .frame(width: size.width, height: size.height)
  }

  /// One game screen; crops to the skin screen's `inputFrame` (e.g. the DS top/bottom screen).
  @ViewBuilder
  private func gameScreen(
    _ screen: DeltaSkinLayout.PlacedScreen,
    layout: DeltaSkinLayout,
    handlesTouchScreen: Bool
  ) -> some View {
    let frame = screen.frame
    let sourceSize = layout.sourceSize
    Group {
      if let input = screen.inputFrame, input.width > 0, input.height > 0,
        input.size != sourceSize
      {
        let sx = frame.width / input.width
        let sy = frame.height / input.height
        GameScreenView(core: session.core, filter: prefs.filter)
          .frame(width: sourceSize.width * sx, height: sourceSize.height * sy)
          .offset(x: -input.minX * sx, y: -input.minY * sy)
          .frame(width: frame.width, height: frame.height, alignment: .topLeading)
          .clipped()
      } else {
        GameScreenView(core: session.core, filter: prefs.filter)
          .frame(width: frame.width, height: frame.height)
      }
    }
    .overlay {
      if handlesTouchScreen {
        Color.clear
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { value in
                let pointer = layout.pointer(forLocalPoint: value.location, in: screen)
                session.setPointer(
                  pressed: true, normalizedX: Double(pointer.x), normalizedY: Double(pointer.y))
              }
              .onEnded { _ in
                session.setPointer(pressed: false, normalizedX: 0, normalizedY: 0)
              }
          )
          .onDisappear {
            session.setPointer(pressed: false, normalizedX: 0, normalizedY: 0)
          }
      }
    }
    .position(x: frame.midX, y: frame.midY)
    .accessibilityLabel(L10n.tr(.gameScreenA11y, lang: l10n.resolved))
  }

  // MARK: Procedural fallback (systems without an official skin)

  @ViewBuilder
  private func proceduralScreen(
    size: CGSize, portrait: Bool, viewport: ViewportLayout, controls: ConsoleControlsLayout,
    skin: DeltaControllerSkin, touchVisible: Bool
  ) -> some View {
    let core = session.core
    ZStack(alignment: .topLeading) {
      if portrait {
        ConsoleShellView(
          viewport: viewport, controls: controls, system: session.rom.system, skin: skin,
          size: size, showControlWells: touchVisible)
      } else {
        Color.black
      }

      GameScreenView(core: core, filter: prefs.filter)
        .frame(width: viewport.gameRect.width, height: viewport.gameRect.height)
        .overlay {
          if session.rom.system == .nds {
            Color.clear
              .contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 0)
                  .onChanged { value in
                    let w = max(viewport.gameRect.width, 1)
                    let h = max(viewport.gameRect.height, 1)
                    let nx = (value.location.x / w) * 2.0 - 1.0
                    let ny = (value.location.y / h) * 2.0 - 1.0
                    session.setPointer(pressed: true, normalizedX: nx, normalizedY: ny)
                  }
                  .onEnded { _ in
                    session.setPointer(pressed: false, normalizedX: 0, normalizedY: 0)
                  }
              )
          }
        }
        .position(x: viewport.gameRect.midX, y: viewport.gameRect.midY)
        .accessibilityLabel(L10n.tr(.gameScreenA11y, lang: l10n.resolved))

      if touchVisible {
        VirtualGamepadView(
          layout: controls, gamepad: session.rom.system.gamepadLayout,
          palette: skin.palette, buttonFaceColors: skin.buttonFaceColors,
          translucent: !portrait,
          fastForwardActive: session.fastForward.isActive,
          fastForwardMultiplier: session.fastForward.multiplier,
          heldButtons: session.heldButtons,
          showHitBoxes: ExperimentalFeatures.shared.isEnabled("skinDebugging"),
          showTouches: ExperimentalFeatures.shared.isEnabled("showTouches"),
          onButtons: { session.setVirtualButtons($0) },
          onFastForwardDown: { session.fastForwardDown() },
          onFastForwardUp: { session.fastForwardUp() },
          onMenu: { openMenu() }
        )
        .frame(width: size.width, height: size.height)
        .defersSystemGestures(on: .all)
      } else if portrait {
        controllerBadge
          .position(x: size.width / 2, y: viewport.controlsRect.midY)
      }

      if session.fastForward.isActive {
        Text("▶▶ \(session.fastForward.multiplier)×")
          .font(.caption.bold().monospacedDigit())
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(Color.deltaPurple, in: Capsule())
          .foregroundStyle(.white)
          .position(x: viewport.gameRect.maxX - 34, y: viewport.gameRect.minY + 16)
          .allowsHitTesting(false)
      }

      if let message = session.lastMessage {
        Text(message)
          .font(.footnote.weight(.semibold))
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(.ultraThinMaterial, in: Capsule())
          .position(x: size.width / 2, y: viewport.gameRect.maxY - 22)
          .transition(.opacity)
          .allowsHitTesting(false)
      }
    }
    .frame(width: size.width, height: size.height)
  }

  private var controllerBadge: some View {
    VStack(spacing: 6) {
      Image(systemName: "gamecontroller.fill").font(.title)
      Text(controllers.controllerName ?? L10n.tr(.gameControllerConnected, lang: l10n.resolved))
        .font(.footnote.weight(.semibold))
      Button(L10n.tr(.gameDeltaMenu, lang: l10n.resolved)) { openMenu() }
        .buttonStyle(.borderedProminent)
        .tint(.deltaPurple)
    }
    .foregroundStyle(prefs.skin(for: session.rom.system).palette.accent.color)
  }

  private func openMenu() {
    guard !showMenu else { return }
    session.pause()
    showMenu = true
  }
}
