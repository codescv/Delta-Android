// Copyright 2026 Google LLC

import Combine
import Foundation
import UIKit

@MainActor
public final class EmulatorSession: ObservableObject, Identifiable {
  public enum Phase: Equatable {
    case running
    case paused
    case stopped
  }

  public nonisolated let id = UUID()
  public let rom: ROMEntry
  public let core: LREmulatorCore
  public let coreSource: CoreSource
  public let saves: SaveFileManager

  @Published public private(set) var phase: Phase = .paused
  @Published public private(set) var fastForward: FastForwardController
  @Published public private(set) var heldButtons: Set<VirtualButton> = []
  @Published public private(set) var reverseScreens: Bool = false
  @Published public private(set) var lastMessage: String?
  @Published public private(set) var slotRevision = 0

  private let loop: EmulationLoop
  private let audio: AudioOutput
  private var virtualMask: UInt16 = 0
  private var hardwareMask: UInt16 = 0
  private var lastPersistedSaveRAM: Data?
  private var autosaveTimer: Timer?

  public init(
    rom: ROMEntry, saves: SaveFileManager, resolver: CoreResolver,
    fastForward: FastForwardController = FastForwardController(),
    coreOptions: [String: String] = [:]
  ) throws {
    self.rom = rom
    self.saves = saves
    // B6: Mark the ROM running BEFORE touching SRAM or loading the ROM so background sync
    // cannot race with session initialization; roll back if init throws.
    saves.markRunning(rom, true)
    var initSucceeded = false
    defer {
      if !initSucceeded { saves.markRunning(rom, false) }
    }

    let source = try resolver.resolve(rom.system)
    coreSource = source
    let core = try resolver.makeCore(source)
    self.core = core
    self.fastForward = fastForward

    try? FileManager.default.createDirectory(
      at: saves.systemDirectory, withIntermediateDirectories: true)
    let saveDir = saves.saveRAMURL(for: rom).deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
    core.setSystemDirectory(saves.systemDirectory.path)
    core.setSaveDirectory(saveDir.path)
    for (key, value) in coreOptions { core.setOption(value, forKey: key) }
    core.rumbleHandler = { _, effect, strength in
      DispatchQueue.main.async {
        Haptics.shared.rumble(strength: strength, strong: effect == 0)
      }
    }
    core.logHandler = { level, message in
      if level >= 2 { NSLog("[Delta core] %@", message) }
    }

    if core.needsFullPath {
      try core.loadGame(atPath: rom.url.path)
    } else {
      let data = try Self.readROM(rom.url)
      try core.loadGame(data: data, virtualPath: rom.url.path)
    }
    if let sram = saves.readSaveRAM(for: rom), core.saveRAMSize > 0 {
      try? core.loadSaveRAM(sram)
    }
    lastPersistedSaveRAM = core.currentSaveRAM()

    loop = EmulationLoop(core: core)
    audio = AudioOutput(core: core)
    initSucceeded = true
    VibeDiagnosticLog.shared.log(
      "CORE",
      "loaded system=\(rom.system.rawValue) core=\(source.identifier) sramBytes=\(core.saveRAMSize)"
    )
  }

  private static func readROM(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try Data(contentsOf: url, options: .mappedIfSafe)
  }

  public var coreIdentifier: String { coreSource.identifier }

  public func start(resumeSlot: Int? = nil, resumeStateID: String? = nil) {
    if let stateID = resumeStateID {
      _ = loadState(id: stateID)
    } else if let slot = resumeSlot {
      _ = loadState(slot: slot)
    }
    audio.start()
    loop.start()
    loop.setSpeedMultiplier(fastForward.effectiveMultiplier)
    phase = .running
    autosaveTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.persistSaveRAMIfChanged() }
    }
  }

  public func pause() {
    guard phase == .running else { return }
    loop.setPaused(true)
    fastForward.reset()
    loop.setSpeedMultiplier(fastForward.effectiveMultiplier)
    core.audioMuted = true
    phase = .paused
  }

  public func resume() {
    guard phase == .paused else { return }
    core.audioMuted = false
    loop.setPaused(false)
    phase = .running
  }

  public func suspend() {
    guard phase != .stopped else { return }
    pause()
    persistSaveRAMIfChanged(force: true)
    _ = saveState(slot: SaveFileManager.autoSlot)
  }

  public func stop() {
    guard phase != .stopped else { return }
    suspend()
    autosaveTimer?.invalidate()
    autosaveTimer = nil
    loop.stop()
    audio.stop()
    core.shutdown()
    saves.markRunning(rom, false)
    phase = .stopped
    VibeDiagnosticLog.shared.log(
      "CORE", "unloaded system=\(rom.system.rawValue) core=\(coreIdentifier)")
  }

  public func resetGame() {
    core.reset()
    message(L10n.tr(.emuGameReset))
  }

  // MARK: Input & Hold Buttons

  public func setVirtualButtons(_ buttons: Set<VirtualButton>) {
    virtualMask = VirtualButton.mask(for: buttons)
    pushMask()
  }

  public func setHardwareMask(_ mask: UInt16) {
    hardwareMask = mask
    pushMask()
  }

  public func toggleHeldButton(_ button: VirtualButton) {
    if heldButtons.contains(button) {
      heldButtons.remove(button)
    } else {
      heldButtons.insert(button)
    }
    pushMask()
  }

  public func setAnalog(stick: Int, x: Int16, y: Int16) {
    core.setAnalogStick(stick, x: x, y: y, port: 0)
  }

  public func setPointer(pressed: Bool, normalizedX: Double, normalizedY: Double) {
    let clampedX = max(-1.0, min(1.0, normalizedX))
    let clampedY = max(-1.0, min(1.0, normalizedY))
    let px = Int16((clampedX * Double(Int16.max)).rounded())
    let py = Int16((clampedY * Double(Int16.max)).rounded())
    core.setPointerPressed(pressed, x: px, y: py)
  }

  private func pushMask() {
    let heldMask = VirtualButton.mask(for: heldButtons)
    core.setJoypadMask(virtualMask | hardwareMask | heldMask, port: 0)
  }

  // MARK: Cheats & DS Reverse Screens

  public func applyCheats(_ cheats: [DeltaCheatCode]) {
    core.clearCheats()
    for (index, cheat) in cheats.enumerated() where cheat.isEnabled {
      core.setCheat(index: index, enabled: true, code: cheat.code)
    }
    message(L10n.tr(.emuUpdatedCheats, cheats.filter(\.isEnabled).count))
  }

  public func setReverseScreens(_ reversed: Bool) {
    reverseScreens = reversed
    core.setOption(reversed ? "enabled" : "disabled", forKey: "delta_ds_reverse_screens")
    message(reversed ? L10n.tr(.emuReversedDSScreens) : L10n.tr(.emuStandardDSScreens))
  }

  // MARK: Fast-forward

  public func fastForwardDown() {
    if fastForward.buttonDown() { applyFastForward() }
  }

  public func fastForwardUp() {
    if fastForward.buttonUp() { applyFastForward() }
  }

  public func setFastForwardActive(_ active: Bool) {
    fastForward.setActive(active)
    applyFastForward()
  }

  public func configureFastForward(mode: FastForwardMode, multiplier: Int) {
    fastForward.setMode(mode)
    fastForward.setMultiplier(multiplier)
    applyFastForward()
  }

  private func applyFastForward() {
    loop.setSpeedMultiplier(fastForward.effectiveMultiplier)
    Haptics.shared.toggle()
  }

  // MARK: Saves

  public func persistSaveRAMIfChanged(force: Bool = false) {
    guard let sram = core.currentSaveRAM() else { return }
    if !force, sram == lastPersistedSaveRAM { return }
    do {
      try saves.writeSaveRAM(sram, for: rom)
      lastPersistedSaveRAM = sram
    } catch {
      VibeDiagnosticLog.shared.log(
        "SAVE", "sram write failed system=\(rom.system.rawValue) err=\(error.localizedDescription)")
      message(L10n.tr(.emuCouldNotWriteSaveFormat, error.localizedDescription))
    }
  }

  @discardableResult
  public func saveState(slot: Int) -> Bool {
    do {
      let payload = try core.saveState()
      let header = SaveStateHeader(
        coreID: coreIdentifier, systemID: rom.system.rawValue, romCRC: rom.crc32 ?? 0,
        createdAt: Date())
      try saves.writeState(
        payload: payload, header: header, screenshotPNG: FrameImage.pngThumbnail(from: core),
        for: rom, slot: slot)
      slotRevision += 1
      if slot != SaveFileManager.autoSlot {
        VibeDiagnosticLog.shared.log(
          "SAVE", "saveState ok slot=\(slot) bytes=\(payload.count) core=\(coreIdentifier)")
        message(L10n.tr(.emuSavedStateSlotFormat, slot))
      }
      return true
    } catch {
      VibeDiagnosticLog.shared.log(
        "SAVE", "saveState failed slot=\(slot) err=\(error.localizedDescription)")
      message(L10n.tr(.emuSaveFailedFormat, error.localizedDescription))
      return false
    }
  }

  @discardableResult
  public func loadState(slot: Int) -> Bool {
    do {
      let (header, payload) = try saves.readState(for: rom, slot: slot)
      if let header, header.coreID != coreIdentifier {
        throw SaveTransferError.wrongCore(expected: coreIdentifier, found: header.coreID)
      }
      try core.loadState(payload)
      if slot != SaveFileManager.autoSlot {
        VibeDiagnosticLog.shared.log("SAVE", "loadState ok slot=\(slot) core=\(coreIdentifier)")
        message(L10n.tr(.emuLoadedStateSlotFormat, slot))
      }
      return true
    } catch {
      VibeDiagnosticLog.shared.log(
        "SAVE", "loadState failed slot=\(slot) err=\(error.localizedDescription)")
      message(L10n.tr(.emuLoadFailedFormat, error.localizedDescription))
      return false
    }
  }

  /// Loads a cloud-synced save state by ID (e.g. Android `auto1`, `quick`, or UUID states).
  @discardableResult
  public func loadState(id: String) -> Bool {
    do {
      let (header, payload) = try saves.readState(for: rom, id: id)
      if let header, header.coreID != coreIdentifier {
        throw SaveTransferError.wrongCore(expected: coreIdentifier, found: header.coreID)
      }
      try core.loadState(payload)
      VibeDiagnosticLog.shared.log("SAVE", "loadState ok id=\(id) core=\(coreIdentifier)")
      message(L10n.tr(.emuLoadedSyncedState))
      return true
    } catch {
      VibeDiagnosticLog.shared.log(
        "SAVE", "loadState failed id=\(id) err=\(error.localizedDescription)")
      message(L10n.tr(.emuLoadFailedFormat, error.localizedDescription))
      return false
    }
  }

  public func slots() -> [SaveSlotInfo] { saves.allSlots(for: rom) }

  private func message(_ text: String) {
    guard ExperimentalFeatures.shared.isEnabled("toastNotifications") else { return }
    lastMessage = text
    let current = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
      MainActor.assumeIsolated {
        if self?.lastMessage == current { self?.lastMessage = nil }
      }
    }
  }
}
