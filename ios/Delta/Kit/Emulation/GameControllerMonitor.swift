// Copyright 2026 Google LLC

import Combine
import CoreGraphics
import Foundation
import GameController
import QuartzCore

/// Weak `CADisplayLink` target so the display link (which retains its target) never keeps the
/// monitor alive.
private final class DisplayLinkProxy: NSObject {
  weak var owner: GameControllerMonitor?

  @objc func tick(_ link: CADisplayLink) {
    MainActor.assumeIsolated { owner?.pollOnce() }
  }
}

/// Tracks every connected hardware game controller and forwards its merged state to the emulator.
///
/// Unlike earlier versions this does not require `GCExtendedGamepad`: controllers without analog
/// thumbsticks (8BitDo FlipPad / Micro / Lite / Zero 2, NSO SNES / NES / Genesis pads, single
/// Joy-Cons, generic HID pads) expose `extendedGamepad == nil` and are read through
/// `GCMicroGamepad`, `GCPhysicalInputProfile` and `GCControllerLiveInput` (`controller.input`)
/// instead.
@MainActor
public final class GameControllerMonitor: ObservableObject {
  @Published public private(set) var isConnected = false
  @Published public private(set) var controllerName: String?

  public var onMask: ((UInt16) -> Void)?
  public var onAnalog: ((Int, Int16, Int16) -> Void)?
  public var onHome: (() -> Void)?

  /// Whether `stop()` detached the input handlers (cleared by the next `refresh()`).
  public private(set) var isStopped = false

  /// Controllers that currently pass `filterControllers` and feed the merged snapshot.
  public private(set) var activeControllers: [GCController] = []

  /// Number of controllers with installed input handlers.
  public var wiredControllerCount: Int { wiredControllers.count }

  /// Whether the per-frame safety-net poll is running (controllers connected, not stopped, and
  /// polling enabled). (The `CADisplayLink` itself may be unavailable in headless unit-test
  /// processes.)
  public private(set) var isDisplayLinkPolling = false

  /// The Simulator injects a virtual "Gamepad" controller that would otherwise hide the touch
  /// controller skin; exclude it by default only when running in the Simulator.
  nonisolated public static let defaultExcludeSimulatorVirtual: Bool = {
    #if targetEnvironment(simulator)
      return true
    #else
      return false
    #endif
  }()

  /// Vendor name of the Simulator's phantom controller.
  nonisolated public static let simulatorVirtualVendorName = "Gamepad"

  private let controllersProvider: () -> [GCController]
  private let excludeSimulatorVirtual: Bool
  private var observers: [NSObjectProtocol] = []
  private var wiredControllers: [GCController] = []
  private var lastMask: UInt16?
  private var lastLeftStick: [Int16]?
  private var lastRightStick: [Int16]?
  private var lastHomePressed = false
  private var loggedFirstInput = false
  private var lastLoggedSignature: String?
  private let enableDisplayLinkPolling: Bool
  private var displayLink: CADisplayLink?

  /// - Parameter enableDisplayLinkPolling: Polls the merged controller state once per display frame
  ///   while controllers are connected, as a safety net for drivers that fail to fire change
  ///   handlers. Deduplication makes idle frames a no-op.
  public init(
    controllersProvider: @escaping () -> [GCController] = { GCController.controllers() },
    excludeSimulatorVirtual: Bool = GameControllerMonitor.defaultExcludeSimulatorVirtual,
    enableDisplayLinkPolling: Bool = true
  ) {
    self.controllersProvider = controllersProvider
    self.excludeSimulatorVirtual = excludeSimulatorVirtual
    self.enableDisplayLinkPolling = enableDisplayLinkPolling
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      .GCControllerDidConnect,
      .GCControllerDidDisconnect,
      .GCControllerDidBecomeCurrent,
      .GCControllerUserCustomizationsDidChange,
    ]
    for name in names {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.reconcile() }
        })
    }
    reconcile()
  }

  deinit {
    displayLink?.invalidate()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  // MARK: Lifecycle

  /// Re-reads the connected controllers, (re)installs input handlers and re-sends the current state
  /// to the callbacks. Call after assigning `onMask` / `onAnalog` / `onHome`.
  public func refresh() {
    isStopped = false
    resetDispatchState()
    reconcile()
  }

  /// Detaches every installed input handler and releases any held buttons. Connection state keeps
  /// updating; call `refresh()` to resume input delivery.
  public func stop() {
    let hadInput = (lastMask ?? 0) != 0
    let hadLeftStick = (lastLeftStick ?? [0, 0]) != [0, 0]
    let hadRightStick = (lastRightStick ?? [0, 0]) != [0, 0]
    isStopped = true
    updateDisplayLink()
    for controller in wiredControllers { Self.detach(controller) }
    wiredControllers.removeAll()
    if hadInput { onMask?(0) }
    if hadLeftStick { onAnalog?(0, 0, 0) }
    if hadRightStick { onAnalog?(1, 0, 0) }
    resetDispatchState()
  }

  /// One safety-net poll (called by the display link each frame).
  public func pollOnce() {
    guard !activeControllers.isEmpty, !isStopped else { return }
    dispatchCurrentState()
  }

  private func updateDisplayLink() {
    let shouldPoll = enableDisplayLinkPolling && !isStopped && !activeControllers.isEmpty
    guard shouldPoll != isDisplayLinkPolling else { return }
    isDisplayLinkPolling = shouldPoll
    displayLink?.invalidate()
    displayLink = nil
    if shouldPoll {
      let proxy = DisplayLinkProxy()
      proxy.owner = self
      let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
      link.add(to: .main, forMode: .common)
      displayLink = link
    }
  }

  private func resetDispatchState() {
    lastMask = nil
    lastLeftStick = nil
    lastRightStick = nil
    lastHomePressed = false
  }

  private func reconcile() {
    let pads = Self.filterControllers(
      controllersProvider(), excludeSimulatorVirtual: excludeSimulatorVirtual)
    let nextConnected = !pads.isEmpty
    let nextName = pads.first.flatMap(Self.displayName)
    let signature = pads.map(Self.describe).joined(separator: "; ")
    if signature != lastLoggedSignature {
      lastLoggedSignature = signature
      let keys = pads.map(Self.elementKeys).joined(separator: "; ")
      VibeDiagnosticLog.shared.log(
        "INPUT",
        "gamepad connected=\(nextConnected) name=\(nextName ?? "none") count=\(pads.count)"
          + (pads.isEmpty ? "" : " [\(signature)] keys=[\(keys)]"))
    }
    if nextConnected != isConnected { isConnected = nextConnected }
    if nextName != controllerName { controllerName = nextName }

    for controller in wiredControllers where !pads.contains(where: { $0 === controller }) {
      Self.detach(controller)
    }
    wiredControllers.removeAll { wired in !pads.contains(where: { $0 === wired }) }
    activeControllers = pads
    updateDisplayLink()
    guard !isStopped else { return }
    for controller in pads {
      wire(controller)
      if !wiredControllers.contains(where: { $0 === controller }) {
        wiredControllers.append(controller)
      }
    }
    dispatchCurrentState()
  }

  // MARK: Filtering & description

  /// Controllers that expose any usable input, minus the Simulator's phantom "Gamepad" when
  /// `excludeSimulatorVirtual` is set. Shared with Settings so both list the same pads.
  nonisolated public static func filterControllers(
    _ controllers: [GCController],
    excludeSimulatorVirtual: Bool = GameControllerMonitor.defaultExcludeSimulatorVirtual
  ) -> [GCController] {
    controllers.filter { controller in
      shouldInclude(
        vendorName: controller.vendorName,
        hasUsableInputs: hasUsableInputs(controller),
        excludeSimulatorVirtual: excludeSimulatorVirtual)
    }
  }

  /// Pure filtering rule behind `filterControllers`: any controller with usable inputs counts (no
  /// `extendedGamepad` requirement), except the Simulator phantom when excluded.
  nonisolated public static func shouldInclude(
    vendorName: String?, hasUsableInputs: Bool, excludeSimulatorVirtual: Bool
  ) -> Bool {
    if excludeSimulatorVirtual && isSimulatorVirtual(vendorName: vendorName) { return false }
    return hasUsableInputs
  }

  nonisolated public static func isSimulatorVirtual(vendorName: String?) -> Bool {
    vendorName == simulatorVirtualVendorName
  }

  /// Whether the controller exposes buttons or direction pads through any GameController API.
  nonisolated public static func hasUsableInputs(_ controller: GCController) -> Bool {
    if controller.extendedGamepad != nil || controller.microGamepad != nil { return true }
    let profile = controller.physicalInputProfile
    if !profile.buttons.isEmpty || !profile.dpads.isEmpty { return true }
    let input = controller.input
    return !input.buttons.isEmpty || !input.dpads.isEmpty
  }

  /// `vendorName`, falling back to the product category.
  nonisolated public static func displayName(_ controller: GCController) -> String? {
    if let vendor = controller.vendorName, !vendor.isEmpty { return vendor }
    let category = controller.productCategory
    return category.isEmpty ? nil : category
  }

  /// One-line capability summary used in diagnostics and feedback state lines.
  nonisolated public static func describe(_ controller: GCController) -> String {
    let profile = controller.physicalInputProfile
    let input = controller.input
    return
      "\(controller.vendorName ?? "?") category=\(controller.productCategory)"
      + " ext=\(controller.extendedGamepad != nil) micro=\(controller.microGamepad != nil)"
      + " profBtns=\(profile.buttons.count) profDpads=\(profile.dpads.count)"
      + " liveBtns=\(input.buttons.count) liveDpads=\(input.dpads.count)"
  }

  /// Compact sorted physical-input-profile button / dpad names, for diagnosing hardware quirks.
  nonisolated public static func elementKeys(_ controller: GCController) -> String {
    let profile = controller.physicalInputProfile
    let text =
      "btns=\(profile.buttons.keys.sorted().joined(separator: ","))"
      + " dpads=\(profile.dpads.keys.sorted().joined(separator: ","))"
    return text.count > 400 ? String(text.prefix(400)) + "…" : text
  }

  // MARK: Wiring

  private func wire(_ controller: GCController) {
    controller.handlerQueue = .main
    controller.input.queue = .main
    if controller.playerIndex == .indexUnset {
      controller.playerIndex = nextFreePlayerIndex(excluding: controller)
    }
    if controller.extendedGamepad == nil {
      controller.microGamepad?.reportsAbsoluteDpadValues = true
    }
    // Keep iOS from swallowing / delaying Options, Select, Home and Share presses.
    for button in controller.physicalInputProfile.allButtons where button.isBoundToSystemGesture {
      button.preferredSystemGestureState = .disabled
    }

    let update: () -> Void = { [weak self] in
      Self.onMain { self?.dispatchCurrentState() }
    }
    controller.input.elementValueDidChangeHandler = { _, _ in update() }
    controller.physicalInputProfile.valueDidChangeHandler = { _, _ in update() }
    if let pad = controller.extendedGamepad {
      pad.valueChangedHandler = { _, _ in update() }
      pad.buttonHome?.pressedChangedHandler = { _, _, _ in update() }
    } else {
      controller.microGamepad?.valueChangedHandler = { _, _ in update() }
      controller.physicalInputProfile.buttons[GCInputButtonHome]?.pressedChangedHandler = {
        _, _, _ in update()
      }
    }
  }

  nonisolated private static func detach(_ controller: GCController) {
    controller.input.elementValueDidChangeHandler = nil
    controller.physicalInputProfile.valueDidChangeHandler = nil
    controller.extendedGamepad?.valueChangedHandler = nil
    controller.extendedGamepad?.buttonHome?.pressedChangedHandler = nil
    controller.microGamepad?.valueChangedHandler = nil
    if controller.extendedGamepad == nil {
      controller.physicalInputProfile.buttons[GCInputButtonHome]?.pressedChangedHandler = nil
    }
    for button in controller.physicalInputProfile.allButtons where button.isBoundToSystemGesture {
      button.preferredSystemGestureState = .enabled
    }
  }

  private func nextFreePlayerIndex(excluding controller: GCController) -> GCControllerPlayerIndex {
    let used = Set(
      activeControllers.filter { $0 !== controller }.map { $0.playerIndex.rawValue })
    let candidates: [GCControllerPlayerIndex] = [.index1, .index2, .index3, .index4]
    return candidates.first { !used.contains($0.rawValue) } ?? .index1
  }

  nonisolated private static func onMain(_ body: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
      MainActor.assumeIsolated { body() }
    } else {
      DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }
  }

  // MARK: Dispatch

  /// Merges every active controller's state and forwards changes (deduplicated) to the callbacks.
  /// Home fires `onHome` on its rising edge only.
  public func dispatchCurrentState() {
    guard !isStopped else { return }
    dispatch(GamepadSnapshot.merged(activeControllers.map { Self.snapshot($0) }))
  }

  /// Forwards `snapshot` to the callbacks, skipping values identical to the last dispatch.
  public func dispatch(_ snapshot: GamepadSnapshot) {
    let mask = snapshot.joypadMask
    if mask != lastMask {
      lastMask = mask
      onMask?(mask)
    }
    let left = [
      GamepadSnapshot.analogValue(snapshot.leftStick.dx),
      GamepadSnapshot.analogValue(snapshot.leftStick.dy, invert: true),
    ]
    if left != lastLeftStick {
      lastLeftStick = left
      onAnalog?(0, left[0], left[1])
    }
    let right = [
      GamepadSnapshot.analogValue(snapshot.rightStick.dx),
      GamepadSnapshot.analogValue(snapshot.rightStick.dy, invert: true),
    ]
    if right != lastRightStick {
      lastRightStick = right
      onAnalog?(1, right[0], right[1])
    }
    if snapshot.home && !lastHomePressed { onHome?() }
    lastHomePressed = snapshot.home

    if !loggedFirstInput && (mask != 0 || snapshot.home) {
      loggedFirstInput = true
      let names = activeControllers.map { Self.displayName($0) ?? "?" }.joined(separator: ",")
      VibeDiagnosticLog.shared.log(
        "INPUT",
        "first hardware input mask=0x\(String(mask, radix: 16)) home=\(snapshot.home)"
          + " controllers=\(names)")
    }
  }

  // MARK: Snapshots

  /// Unified state of one controller across the extended / micro gamepad profiles, the physical
  /// input profile and the iOS 17+ live input.
  nonisolated public static func snapshot(_ controller: GCController) -> GamepadSnapshot {
    var parts: [GamepadSnapshot] = []
    if let pad = controller.extendedGamepad {
      parts.append(snapshot(extended: pad))
    } else if let micro = controller.microGamepad {
      parts.append(snapshot(micro: micro))
    }
    parts.append(snapshot(profile: controller.physicalInputProfile))
    parts.append(snapshot(liveInput: controller.input))
    return GamepadSnapshot.merged(parts)
  }

  nonisolated public static func snapshot(extended pad: GCExtendedGamepad) -> GamepadSnapshot {
    var s = GamepadSnapshot()
    s.dpadUp = pad.dpad.up.isPressed
    s.dpadDown = pad.dpad.down.isPressed
    s.dpadLeft = pad.dpad.left.isPressed
    s.dpadRight = pad.dpad.right.isPressed
    s.south = pad.buttonA.isPressed
    s.east = pad.buttonB.isPressed
    s.west = pad.buttonX.isPressed
    s.north = pad.buttonY.isPressed
    s.leftShoulder = pad.leftShoulder.isPressed
    s.rightShoulder = pad.rightShoulder.isPressed
    s.leftTrigger = triggerValue(pad.leftTrigger)
    s.rightTrigger = triggerValue(pad.rightTrigger)
    s.leftThumbstickButton = pad.leftThumbstickButton?.isPressed ?? false
    s.rightThumbstickButton = pad.rightThumbstickButton?.isPressed ?? false
    s.menu = pad.buttonMenu.isPressed
    s.options = pad.buttonOptions?.isPressed ?? false
    s.home = pad.buttonHome?.isPressed ?? false
    s.leftStick = CGVector(
      dx: CGFloat(pad.leftThumbstick.xAxis.value), dy: CGFloat(pad.leftThumbstick.yAxis.value))
    s.rightStick = CGVector(
      dx: CGFloat(pad.rightThumbstick.xAxis.value), dy: CGFloat(pad.rightThumbstick.yAxis.value))
    return s
  }

  nonisolated public static func snapshot(micro pad: GCMicroGamepad) -> GamepadSnapshot {
    var s = GamepadSnapshot()
    let threshold = dpadAxisThreshold
    s.dpadUp = pad.dpad.up.isPressed || pad.dpad.yAxis.value > threshold
    s.dpadDown = pad.dpad.down.isPressed || pad.dpad.yAxis.value < -threshold
    s.dpadLeft = pad.dpad.left.isPressed || pad.dpad.xAxis.value < -threshold
    s.dpadRight = pad.dpad.right.isPressed || pad.dpad.xAxis.value > threshold
    s.south = pad.buttonA.isPressed
    s.west = pad.buttonX.isPressed
    s.menu = pad.buttonMenu.isPressed
    return s
  }

  /// Axis deflection at which a D-Pad axis counts as a pressed direction.
  nonisolated private static let dpadAxisThreshold: Float = 0.5

  nonisolated private static func triggerValue(_ button: GCControllerButtonInput) -> Float {
    max(button.value, button.isPressed ? 1.0 : 0.0)
  }

  nonisolated private static func isStickOrTouch(_ name: String) -> Bool {
    let lower = name.lowercased()
    return lower.contains("thumbstick") || lower.contains("touch")
  }

  nonisolated private static let directionButtonNames:
    (up: [String], down: [String], left: [String], right: [String]) = (
      ["Direction Pad Up", "Cardinal Direction Pad Up"],
      ["Direction Pad Down", "Cardinal Direction Pad Down"],
      ["Direction Pad Left", "Cardinal Direction Pad Left"],
      ["Direction Pad Right", "Cardinal Direction Pad Right"]
    )

  nonisolated private static var bumperNames: (left: [String], right: [String]) {
    if #available(iOS 17.4, *) {
      return (
        [GCButtonElementName.leftBumper.rawValue], [GCButtonElementName.rightBumper.rawValue]
      )
    }
    return (["Left Bumper"], ["Right Bumper"])
  }

  /// `GCPhysicalInputProfile` view (works for any controller with a profile, including directional
  /// / micro-only pads whose `extendedGamepad` is `nil`).
  nonisolated public static func snapshot(profile: GCPhysicalInputProfile) -> GamepadSnapshot {
    var s = GamepadSnapshot()
    let buttons = profile.buttons
    func pressed(_ names: [String]) -> Bool {
      names.contains { buttons[$0]?.isPressed == true }
    }
    func value(_ names: [String]) -> Float {
      names.compactMap { buttons[$0] }.map(triggerValue).max() ?? 0
    }

    let namedDpads = [
      GCInputDirectionPad, GCInputDirectionalCardinalDpad, GCInputDirectionalDpad,
      GCInputMicroGamepadDpad,
    ]
    var dpads = namedDpads.compactMap { profile.dpads[$0] }
    dpads += profile.dpads.filter { !isStickOrTouch($0.key) }.map(\.value)
    for dpad in dpads {
      let t = dpadAxisThreshold
      s.dpadUp = s.dpadUp || dpad.up.isPressed || dpad.yAxis.value > t
      s.dpadDown = s.dpadDown || dpad.down.isPressed || dpad.yAxis.value < -t
      s.dpadLeft = s.dpadLeft || dpad.left.isPressed || dpad.xAxis.value < -t
      s.dpadRight = s.dpadRight || dpad.right.isPressed || dpad.xAxis.value > t
    }
    s.dpadUp = s.dpadUp || pressed(directionButtonNames.up)
    s.dpadDown = s.dpadDown || pressed(directionButtonNames.down)
    s.dpadLeft = s.dpadLeft || pressed(directionButtonNames.left)
    s.dpadRight = s.dpadRight || pressed(directionButtonNames.right)

    if let stick = profile.dpads[GCInputLeftThumbstick] {
      s.leftStick = CGVector(dx: CGFloat(stick.xAxis.value), dy: CGFloat(stick.yAxis.value))
    }
    if let stick = profile.dpads[GCInputRightThumbstick] {
      s.rightStick = CGVector(dx: CGFloat(stick.xAxis.value), dy: CGFloat(stick.yAxis.value))
    }

    let southNames = [GCInputButtonA, GCInputMicroGamepadButtonA]
    let eastNames = [GCInputButtonB]
    let westNames = [GCInputButtonX, GCInputMicroGamepadButtonX]
    let northNames = [GCInputButtonY]
    s.south = pressed(southNames)
    s.east = pressed(eastNames)
    s.west = pressed(westNames)
    s.north = pressed(northNames)
    let bumpers = bumperNames
    s.leftShoulder = pressed([GCInputLeftShoulder] + bumpers.left)
    s.rightShoulder = pressed([GCInputRightShoulder] + bumpers.right)
    s.leftTrigger = value([GCInputLeftTrigger])
    s.rightTrigger = value([GCInputRightTrigger])
    s.leftThumbstickButton = pressed([GCInputLeftThumbstickButton])
    s.rightThumbstickButton = pressed([GCInputRightThumbstickButton])
    s.menu = pressed([GCInputButtonMenu, GCInputMicroGamepadButtonMenu])
    s.options =
      buttons[GCInputButtonOptions] != nil
      ? pressed([GCInputButtonOptions]) : pressed([GCInputButtonShare])
    s.home = pressed([GCInputButtonHome])

    // Last-resort generic HID mapping, only when the profile has no standard face buttons.
    let faceNames = southNames + eastNames + westNames + northNames
    if !faceNames.contains(where: { buttons[$0] != nil }) {
      s.south = pressed(["Button 0"])
      s.east = pressed(["Button 1"])
      s.west = pressed(["Button 2"])
      s.north = pressed(["Button 3"])
    }
    return s
  }

  /// iOS 17+ `GCControllerLiveInput` view. On some non-extended controllers this is the only path
  /// whose change handler fires reliably.
  nonisolated public static func snapshot(liveInput input: GCControllerLiveInput)
    -> GamepadSnapshot
  {
    var s = GamepadSnapshot()
    let buttons = input.buttons
    func pressed(_ element: (any GCButtonElement)?) -> Bool {
      element?.pressedInput.isPressed ?? false
    }
    func pressedNamed(_ names: [String]) -> Bool {
      names.contains { pressed(buttons[$0]) }
    }
    func value(_ element: (any GCButtonElement)?) -> Float {
      guard let element else { return 0 }
      return max(element.pressedInput.value, element.pressedInput.isPressed ? 1.0 : 0.0)
    }

    var dpads: [any GCDirectionPadElement] = []
    if let dpad = input.dpads[.directionPad] { dpads.append(dpad) }
    dpads += input.dpads.filter { dpad in !dpad.aliases.contains(where: isStickOrTouch) }
    for dpad in dpads {
      let t = dpadAxisThreshold
      s.dpadUp = s.dpadUp || dpad.up.isPressed || dpad.yAxis.value > t
      s.dpadDown = s.dpadDown || dpad.down.isPressed || dpad.yAxis.value < -t
      s.dpadLeft = s.dpadLeft || dpad.left.isPressed || dpad.xAxis.value < -t
      s.dpadRight = s.dpadRight || dpad.right.isPressed || dpad.xAxis.value > t
    }
    s.dpadUp = s.dpadUp || pressedNamed(directionButtonNames.up)
    s.dpadDown = s.dpadDown || pressedNamed(directionButtonNames.down)
    s.dpadLeft = s.dpadLeft || pressedNamed(directionButtonNames.left)
    s.dpadRight = s.dpadRight || pressedNamed(directionButtonNames.right)

    if let stick = input.dpads[.leftThumbstick] {
      s.leftStick = CGVector(dx: CGFloat(stick.xAxis.value), dy: CGFloat(stick.yAxis.value))
    }
    if let stick = input.dpads[.rightThumbstick] {
      s.rightStick = CGVector(dx: CGFloat(stick.xAxis.value), dy: CGFloat(stick.yAxis.value))
    }

    s.south = pressed(buttons[.a]) || pressedNamed([GCInputMicroGamepadButtonA])
    s.east = pressed(buttons[.b])
    s.west = pressed(buttons[.x]) || pressedNamed([GCInputMicroGamepadButtonX])
    s.north = pressed(buttons[.y])
    s.leftShoulder = pressed(buttons[.leftShoulder])
    s.rightShoulder = pressed(buttons[.rightShoulder])
    if #available(iOS 17.4, *) {
      s.leftShoulder = s.leftShoulder || pressed(buttons[.leftBumper])
      s.rightShoulder = s.rightShoulder || pressed(buttons[.rightBumper])
    }
    s.leftTrigger = value(buttons[.leftTrigger])
    s.rightTrigger = value(buttons[.rightTrigger])
    s.leftThumbstickButton = pressed(buttons[.leftThumbstickButton])
    s.rightThumbstickButton = pressed(buttons[.rightThumbstickButton])
    s.menu = pressed(buttons[.menu]) || pressedNamed([GCInputMicroGamepadButtonMenu])
    if let options = buttons[.options] {
      s.options = pressed(options)
    } else {
      s.options = pressed(buttons[.share])
    }
    s.home = pressed(buttons[.home])

    // Last-resort generic HID mapping, only when there are no standard face buttons.
    let hasFaceButtons =
      buttons[.a] != nil || buttons[.b] != nil || buttons[.x] != nil || buttons[.y] != nil
      || buttons[GCInputMicroGamepadButtonA] != nil || buttons[GCInputMicroGamepadButtonX] != nil
    if !hasFaceButtons {
      s.south = pressedNamed(["Button 0"])
      s.east = pressedNamed(["Button 1"])
      s.west = pressedNamed(["Button 2"])
      s.north = pressedNamed(["Button 3"])
    }
    return s
  }
}
