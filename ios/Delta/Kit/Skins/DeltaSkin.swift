// Copyright 2026 Google LLC

import CoreGraphics
import Foundation

// MARK: - Official Delta controller skin model (`.deltaskin` info.json)

/// A parsed official Delta controller skin (`info.json` + PDF/PNG assets), ported from
/// DeltaCore's `ControllerSkin`. All item and screen frames are stored normalized (0...1) relative
/// to the representation's `mappingSize`.
public struct DeltaSkin: Equatable, Sendable {
  public var skinSystem: String
  public var name: String
  public var identifier: String
  /// `iphone` representations keyed by display type (`edgeToEdge`, `standard`) then orientation.
  public var representations: [String: [String: Representation]]

  public struct Screen: Equatable, Sendable {
    /// Region of the core's video output shown by this screen, in source pixels.
    public var inputFrame: CGRect?
    /// Normalized output frame inside the controller skin, or `nil` to use the default placement.
    public var outputFrame: CGRect?
    /// `true` when `outputFrame` is relative to the controller skin (vs. the app area).
    public var controllerPlacement: Bool
  }

  public struct Item: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      case buttons
      case dpad
      case thumbstick
      case touchScreen
    }
    public var kind: Kind
    /// Button inputs (e.g. `["a"]`, `["a", "b"]`, `["menu"]`).
    public var inputs: [String]
    /// Directional inputs for D-Pads and thumbsticks (`up`/`down`/`left`/`right` -> input).
    public var directions: [String: String]
    /// Normalized frame.
    public var frame: CGRect
    /// Normalized frame including `extendedEdges` hit slop.
    public var extendedFrame: CGRect
    /// Optional per-item artwork drawn over the skin (file name from info.json).
    public var assetName: String?
    /// Normalized size of the thumbstick artwork.
    public var assetSize: CGSize?
  }

  public struct Representation: Equatable, Sendable {
    /// Background artwork file name (`assets.resizable`, or the largest PNG variant).
    public var backgroundAsset: String?
    public var mappingSize: CGSize
    public var items: [Item]
    public var screens: [Screen]
    public var translucent: Bool

    /// Whether any screen is positioned in controller-skin coordinates.
    public var hasControllerPlacedScreens: Bool {
      screens.contains { $0.controllerPlacement && $0.outputFrame != nil }
    }
  }

  // MARK: Loading

  /// The bundled skin family (file prefix) for a system, or `nil` when no official skin exists.
  public static func skinSystem(for system: GameSystem) -> String? {
    switch system {
    case .gba: return "gba"
    case .gb, .gbc: return "gbc"
    case .nes: return "nes"
    case .snes: return "snes"
    case .n64: return "n64"
    case .nds: return "nds"
    case .genesis, .masterSystem, .gameGear: return "genesis"
    case .pcEngine, .psx, .chip8: return nil
    }
  }

  private final class Cache: @unchecked Sendable {
    let lock = NSLock()
    var skins: [String: DeltaSkin] = [:]
  }
  private static let cache = Cache()

  /// The official bundled skin for `system`, if any.
  public static func bundled(for system: GameSystem) -> DeltaSkin? {
    guard let skinSystem = skinSystem(for: system) else { return nil }
    cache.lock.lock()
    let cached = cache.skins[skinSystem]
    cache.lock.unlock()
    if let cached { return cached }
    guard let url = DeltaResources.url("\(skinSystem)_info", "json"),
      let data = try? Data(contentsOf: url),
      let skin = try? DeltaSkin(skinSystem: skinSystem, infoJSON: data)
    else { return nil }
    cache.lock.lock()
    cache.skins[skinSystem] = skin
    cache.lock.unlock()
    return skin
  }

  public enum ParseError: Error {
    case invalidJSON
    case missingRepresentations
  }

  public init(skinSystem: String, infoJSON data: Data) throws {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw ParseError.invalidJSON
    }
    self.skinSystem = skinSystem
    name = root["name"] as? String ?? "Standard"
    identifier = root["identifier"] as? String ?? "com.delta.\(skinSystem).standard"
    guard let reps = root["representations"] as? [String: Any],
      let iphone = reps["iphone"] as? [String: Any]
    else { throw ParseError.missingRepresentations }
    var parsed: [String: [String: Representation]] = [:]
    for (displayType, value) in iphone {
      guard let orientations = value as? [String: Any] else { continue }
      var byOrientation: [String: Representation] = [:]
      for (orientation, repValue) in orientations {
        if let dict = repValue as? [String: Any], let rep = Self.parseRepresentation(dict) {
          byOrientation[orientation] = rep
        }
      }
      if !byOrientation.isEmpty { parsed[displayType] = byOrientation }
    }
    guard !parsed.isEmpty else { throw ParseError.missingRepresentations }
    representations = parsed
  }

  /// The iPhone representation for an orientation, preferring edge-to-edge (notched devices).
  public func representation(portrait: Bool, edgeToEdge: Bool = true) -> Representation? {
    let orientation = portrait ? "portrait" : "landscape"
    let order = edgeToEdge ? ["edgeToEdge", "standard"] : ["standard", "edgeToEdge"]
    for displayType in order {
      if let rep = representations[displayType]?[orientation] { return rep }
    }
    return nil
  }

  /// Resolves a skin asset file name to the bundled (system-prefixed) resource.
  public func assetURL(_ fileName: String) -> URL? {
    let base = (fileName as NSString).deletingPathExtension
    let ext = (fileName as NSString).pathExtension
    return DeltaResources.url("\(skinSystem)_\(base)", ext.isEmpty ? "pdf" : ext)
  }

  // MARK: Parsing helpers

  private static func number(_ value: Any?) -> CGFloat? {
    if let n = value as? NSNumber { return CGFloat(n.doubleValue) }
    return nil
  }

  private static func rect(_ value: Any?) -> CGRect? {
    guard let d = value as? [String: Any], let x = number(d["x"]), let y = number(d["y"]),
      let w = number(d["width"]), let h = number(d["height"])
    else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
  }

  private struct Edges {
    var top: CGFloat?, bottom: CGFloat?, left: CGFloat?, right: CGFloat?
    init(_ value: Any?) {
      let d = value as? [String: Any] ?? [:]
      top = DeltaSkin.number(d["top"])
      bottom = DeltaSkin.number(d["bottom"])
      left = DeltaSkin.number(d["left"])
      right = DeltaSkin.number(d["right"])
    }
  }

  private static func parseRepresentation(_ dict: [String: Any]) -> Representation? {
    guard let mapping = dict["mappingSize"] as? [String: Any], let mw = number(mapping["width"]),
      let mh = number(mapping["height"]), mw > 0, mh > 0
    else { return nil }
    let mappingSize = CGSize(width: mw, height: mh)
    let normalize = CGAffineTransform(scaleX: 1 / mw, y: 1 / mh)
    let assets = dict["assets"] as? [String: Any] ?? [:]
    let background =
      (assets["resizable"] as? String) ?? (assets["large"] as? String)
      ?? (assets["medium"] as? String) ?? (assets["small"] as? String)
    let defaultEdges = Edges(dict["extendedEdges"])

    var items: [Item] = []
    for case let itemDict as [String: Any] in dict["items"] as? [Any] ?? [] {
      guard let frame = rect(itemDict["frame"]) else { continue }
      let override = Edges(itemDict["extendedEdges"])
      let top = override.top ?? defaultEdges.top ?? 0
      let bottom = override.bottom ?? defaultEdges.bottom ?? 0
      let left = override.left ?? defaultEdges.left ?? 0
      let right = override.right ?? defaultEdges.right ?? 0
      let extended = CGRect(
        x: frame.minX - left, y: frame.minY - top, width: frame.width + left + right,
        height: frame.height + top + bottom)

      var kind = Item.Kind.buttons
      var inputs: [String] = []
      var directions: [String: String] = [:]
      if let list = itemDict["inputs"] as? [String] {
        inputs = list
      } else if let map = itemDict["inputs"] as? [String: String] {
        if map["x"] != nil && map["y"] != nil {
          kind = .touchScreen
          directions = map
        } else {
          directions = map
          kind = itemDict["thumbstick"] != nil ? .thumbstick : .dpad
        }
      } else {
        continue
      }

      var assetName: String?
      var assetSize: CGSize?
      let asset = (itemDict["asset"] as? [String: Any]) ?? (itemDict["thumbstick"] as? [String: Any])
      if let asset {
        assetName = asset["name"] as? String
        if let w = number(asset["width"]), let h = number(asset["height"]) {
          assetSize = CGSize(width: w / mw, height: h / mh)
        }
      }
      items.append(
        Item(
          kind: kind, inputs: inputs, directions: directions, frame: frame.applying(normalize),
          extendedFrame: extended.applying(normalize), assetName: assetName, assetSize: assetSize))
    }

    var screens: [Screen] = []
    if let gameFrame = rect(dict["gameScreenFrame"]) {
      screens.append(
        Screen(inputFrame: nil, outputFrame: gameFrame.applying(normalize), controllerPlacement: true))
    } else {
      for case let screenDict as [String: Any] in dict["screens"] as? [Any] ?? [] {
        let input = rect(screenDict["inputFrame"])
        let output = rect(screenDict["outputFrame"])
        let placement = screenDict["placement"] as? String
        let controller = placement.map { $0 == "controller" } ?? (output != nil)
        screens.append(
          Screen(
            inputFrame: input, outputFrame: controller ? output?.applying(normalize) : output,
            controllerPlacement: controller))
      }
    }
    return Representation(
      backgroundAsset: background, mappingSize: mappingSize, items: items, screens: screens,
      translucent: dict["translucent"] as? Bool ?? false)
  }
}

// MARK: - Input mapping

extension DeltaSkin {
  /// What a skin input name does.
  public enum Action: Equatable, Sendable {
    case button(VirtualButton)
    case menu
    case fastForward
    case toggleFastForward
    case ignored
  }

  /// Maps a skin input name (e.g. `"a"`, `"cUp"`, `"menu"`) to an action for `system`'s core.
  public static func action(for input: String, system: GameSystem) -> Action {
    switch input {
    case "menu": return .menu
    case "fastForward": return .fastForward
    case "toggleFastForward": return .toggleFastForward
    case "up": return .button(.up)
    case "down": return .button(.down)
    case "left": return .button(.left)
    case "right": return .button(.right)
    case "start": return .button(.start)
    case "select": return .button(.select)
    default: break
    }
    switch system.category {
    case .genesis:
      // Genesis A/B/C sit on RetroPad Y/B/A (matching GameSystem.gamepadLayout labels).
      switch input {
      case "a": return .button(.y)
      case "b": return .button(.b)
      case "c": return .button(.a)
      case "x": return .button(.l)
      case "y": return .button(.x)
      case "z": return .button(.r)
      case "mode": return .button(.select)
      default: return .ignored
      }
    case .n64:
      // parallel-n64 RetroPad mapping: A=B, B=Y, Z=L2, R=R2, C-buttons on X/A/L/R.
      switch input {
      case "a": return .button(.b)
      case "b": return .button(.y)
      case "z": return .button(.l2)
      case "r": return .button(.r2)
      case "l": return .button(.l)
      case "cUp": return .button(.x)
      case "cDown": return .button(.a)
      case "cLeft": return .button(.l)
      case "cRight": return .button(.r)
      default: return .ignored
      }
    default:
      switch input {
      case "a": return .button(.a)
      case "b": return .button(.b)
      case "x": return .button(.x)
      case "y": return .button(.y)
      case "l": return .button(.l)
      case "r": return .button(.r)
      default: return .ignored
      }
    }
  }
}

// MARK: - Layout

/// Absolute placement of a skin representation in a container (GameScreen coordinates).
public struct DeltaSkinLayout: Equatable, Sendable {
  public struct PlacedItem: Equatable, Sendable {
    public var item: DeltaSkin.Item
    public var frame: CGRect
    public var extendedFrame: CGRect
  }

  public struct PlacedScreen: Equatable, Sendable {
    /// Where the screen is drawn.
    public var frame: CGRect
    /// The region of the core's output (in source pixels) shown in `frame`, or `nil` for all of it.
    public var inputFrame: CGRect?
  }

  public var system: GameSystem
  public var skin: DeltaSkin
  public var representation: DeltaSkin.Representation
  public var controllerFrame: CGRect
  public var screens: [PlacedScreen]
  public var items: [PlacedItem]
  /// Size of the core's video output used to place screens.
  public var sourceSize: CGSize

  /// Lays out `skin` like DeltaCore's `GameViewController.viewDidLayoutSubviews`:
  /// - Portrait without controller-placed screens: skin pinned to the bottom edge at full width;
  ///   the game is aspect-fit and centered in the area above it.
  /// - Otherwise (landscape, DS): skin aspect-fit in the container; screens placed by their
  ///   normalized `outputFrame` inside the skin, or aspect-fit in the container.
  /// - In portrait with `controllerVisible == false`, touch controls and skin artwork are hidden
  ///   (`items` empty, zero-height `controllerFrame`) while `screens` keep the exact same position
  ///   and size (`0 pt` shift / resize) so a clip-on portrait gamepad never covers the game.
  public static func compute(
    skin: DeltaSkin, system: GameSystem, container: CGSize, sourceSize: CGSize,
    topInset: CGFloat = 0, controllerVisible: Bool = true
  ) -> DeltaSkinLayout? {
    let portrait = container.width <= container.height
    guard container.width > 0, container.height > 0,
      let rep = skin.representation(portrait: portrait)
    else { return nil }
    let bounds = CGRect(origin: .zero, size: container)
    let source =
      sourceSize.width > 0 && sourceSize.height > 0 ? sourceSize : CGSize(width: 4, height: 3)

    // In portrait, hiding touch controls for a physical gamepad preserves the skin's screen
    // geometry (matching Android's stationary portrait viewport); in landscape, hiding touch
    // controls expands gameplay to the full container.
    let preserveSkinGeometry = controllerVisible || portrait
    let skinFrame: CGRect
    var available: CGRect
    if !preserveSkinGeometry {
      skinFrame = CGRect(x: 0, y: container.height, width: container.width, height: 0)
      available = bounds
    } else if portrait && !rep.hasControllerPlacedScreens {
      let height = (container.width / rep.mappingSize.width) * rep.mappingSize.height
      skinFrame = CGRect(
        x: 0, y: container.height - height, width: container.width, height: height)
      available = CGRect(x: 0, y: 0, width: container.width, height: max(0, container.height - height))
    } else {
      skinFrame = aspectFit(rep.mappingSize, in: bounds)
      available = bounds
    }
    let controllerFrame =
      controllerVisible
      ? skinFrame
      : CGRect(x: 0, y: container.height, width: container.width, height: 0)
    // Like Delta, center the game in the area above the skin, but keep it clear of the Dynamic
    // Island / notch when the centered placement would overlap it.
    if portrait && topInset > 0 && aspectFit(source, in: available).minY < topInset
      && available.height - topInset > available.width * 0.5
    {
      available = CGRect(
        x: available.minX, y: available.minY + topInset, width: available.width,
        height: available.height - topInset)
    }

    var screens: [PlacedScreen] = []
    if preserveSkinGeometry && !rep.screens.isEmpty {
      for screen in rep.screens {
        let frame: CGRect
        if let output = screen.outputFrame, screen.controllerPlacement {
          frame = CGRect(
            x: skinFrame.minX + output.minX * skinFrame.width,
            y: skinFrame.minY + output.minY * skinFrame.height,
            width: output.width * skinFrame.width,
            height: output.height * skinFrame.height)
        } else {
          let aspect = screen.inputFrame?.size ?? source
          frame = aspectFit(aspect, in: available)
        }
        screens.append(PlacedScreen(frame: frame.integral, inputFrame: screen.inputFrame))
      }
    } else {
      screens = [PlacedScreen(frame: aspectFit(source, in: available).integral, inputFrame: nil)]
    }

    let items: [PlacedItem] =
      controllerVisible
      ? rep.items.map { item in
        PlacedItem(
          item: item, frame: denormalize(item.frame, in: controllerFrame),
          extendedFrame: denormalize(item.extendedFrame, in: controllerFrame))
      } : []
    return DeltaSkinLayout(
      system: system, skin: skin, representation: rep, controllerFrame: controllerFrame,
      screens: screens, items: items, sourceSize: source)
  }

  static func aspectFit(_ aspect: CGSize, in rect: CGRect) -> CGRect {
    guard aspect.width > 0, aspect.height > 0, rect.width > 0, rect.height > 0 else { return rect }
    let scale = min(rect.width / aspect.width, rect.height / aspect.height)
    let size = CGSize(width: aspect.width * scale, height: aspect.height * scale)
    return CGRect(
      x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width,
      height: size.height)
  }

  static func denormalize(_ r: CGRect, in frame: CGRect) -> CGRect {
    CGRect(
      x: frame.minX + r.minX * frame.width, y: frame.minY + r.minY * frame.height,
      width: r.width * frame.width, height: r.height * frame.height)
  }
}

// MARK: - Multi-touch mapping

/// What a single touch does on an on-screen controller.
public struct GamepadTouchSample: Equatable, Sendable {
  public var buttons: JoypadButtons = []
  public var holdFastForward = false
  public var toggleFastForward = false
  public var menu = false
  /// Analog stick deflection in -1...1 (x right, y down), if the touch drives a thumbstick.
  public var analog: CGVector?
  /// Touch-screen pointer in normalized core output coordinates (-1...1), if any.
  public var pointer: CGPoint?

  public init() {}
}

/// Maps touches on an on-screen controller to inputs. Implemented by the procedural
/// `ConsoleControlsLayout` and the official `DeltaSkinLayout`.
public protocol GamepadTouchMapper: Sendable {
  /// The directional control (D-Pad / thumbstick / touch screen) a touch beginning at `point`
  /// locks onto, if any. Locked touches keep driving that control even outside its frame.
  func lockTarget(at point: CGPoint) -> Int?
  /// Inputs produced by a touch at `point`.
  func sample(at point: CGPoint, locked: Int?) -> GamepadTouchSample
  /// Whether the controller claims a touch at `point` (others pass through).
  func claims(_ point: CGPoint) -> Bool
}

extension ConsoleControlsLayout: GamepadTouchMapper {
  public func lockTarget(at point: CGPoint) -> Int? {
    touchBeginsInDPad(point) ? 0 : nil
  }

  public func sample(at point: CGPoint, locked: Int?) -> GamepadTouchSample {
    var sample = GamepadTouchSample()
    let hit = buttons(at: point, beganIn: locked != nil)
    sample.buttons = hit.buttons
    sample.holdFastForward = hit.holdFastForward
    sample.menu = locked == nil && menuContains(point)
    return sample
  }

  public func claims(_ point: CGPoint) -> Bool { hitRegionContains(point) }
}

extension DeltaSkinLayout: GamepadTouchMapper {
  public func lockTarget(at point: CGPoint) -> Int? {
    for (index, placed) in items.enumerated() where placed.item.kind != .buttons {
      if placed.extendedFrame.contains(point) { return index }
    }
    return nil
  }

  public func sample(at point: CGPoint, locked: Int?) -> GamepadTouchSample {
    var sample = GamepadTouchSample()
    if let locked, items.indices.contains(locked) {
      apply(items[locked], point: point, locked: true, to: &sample)
      return sample
    }
    for placed in items where placed.extendedFrame.contains(point) {
      apply(placed, point: point, locked: false, to: &sample)
    }
    return sample
  }

  public func claims(_ point: CGPoint) -> Bool {
    items.contains { $0.extendedFrame.insetBy(dx: -6, dy: -6).contains(point) }
  }

  private func apply(
    _ placed: PlacedItem, point: CGPoint, locked: Bool, to sample: inout GamepadTouchSample
  ) {
    let item = placed.item
    let frame = placed.frame
    switch item.kind {
    case .buttons:
      for input in item.inputs {
        switch DeltaSkin.action(for: input, system: system) {
        case .button(let button): sample.buttons.insert(button)
        case .menu: sample.menu = true
        case .fastForward: sample.holdFastForward = true
        case .toggleFastForward: sample.toggleFastForward = true
        case .ignored: break
        }
      }
    case .dpad:
      let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
      let directions = DPadGeometry.directions(
        at: local, in: frame.size, clampToRadius: false)
      for direction in directions {
        let key: String
        switch direction {
        case .up: key = "up"
        case .down: key = "down"
        case .left: key = "left"
        default: key = "right"
        }
        if let input = item.directions[key],
          case .button(let button) = DeltaSkin.action(for: input, system: system)
        {
          sample.buttons.insert(button)
        }
      }
    case .thumbstick:
      let radius = max(min(frame.width, frame.height) / 2, 1)
      var dx = (point.x - frame.midX) / radius
      var dy = (point.y - frame.midY) / radius
      let length = (dx * dx + dy * dy).squareRoot()
      if length > 1 {
        dx /= length
        dy /= length
      }
      sample.analog = CGVector(dx: dx, dy: dy)
    case .touchScreen:
      sample.pointer = pointer(for: point, in: frame)
    }
  }

  /// Converts a point inside a touch-screen item to normalized (-1...1) coordinates over the
  /// core's full video output, using the screen whose output frame overlaps the item.
  func pointer(for point: CGPoint, in itemFrame: CGRect) -> CGPoint {
    let screen =
      screens.max { a, b in
        a.frame.intersection(itemFrame).area < b.frame.intersection(itemFrame).area
      }
    let target = screen?.frame.intersects(itemFrame) == true ? screen!.frame : itemFrame
    let input = screen?.inputFrame ?? CGRect(origin: .zero, size: sourceSize)
    let fx = max(0, min(1, (point.x - target.minX) / max(target.width, 1)))
    let fy = max(0, min(1, (point.y - target.minY) / max(target.height, 1)))
    let sx = input.minX + fx * input.width
    let sy = input.minY + fy * input.height
    return CGPoint(
      x: sx / max(sourceSize.width, 1) * 2 - 1, y: sy / max(sourceSize.height, 1) * 2 - 1)
  }

  /// Converts a point in `screen.frame`'s local coordinates (0...width, 0...height) to normalized
  /// (-1...1) coordinates over the core's full video output (for direct NDS touch input while a
  /// physical controller hides the touch skin).
  public func pointer(forLocalPoint point: CGPoint, in screen: PlacedScreen) -> CGPoint {
    let input = screen.inputFrame ?? CGRect(origin: .zero, size: sourceSize)
    let fx = max(0, min(1, point.x / max(screen.frame.width, 1)))
    let fy = max(0, min(1, point.y / max(screen.frame.height, 1)))
    let sx = input.minX + fx * input.width
    let sy = input.minY + fy * input.height
    return CGPoint(
      x: sx / max(sourceSize.width, 1) * 2 - 1, y: sy / max(sourceSize.height, 1) * 2 - 1)
  }
}

extension CGRect {
  fileprivate var area: CGFloat { isNull ? 0 : width * height }
}
