// Copyright 2026 Google LLC

import SwiftUI
import UIKit

/// Delta's purple accent used by the pause menu Play button.
private let pauseMenuPlayPurple = Color(red: 0.48, green: 0.17, blue: 0.98)

/// App Store Delta pause menu: a full-screen dark blur with a 2×3 grid of frosted glass tiles
/// (Save State, Load State, Cheat Codes, Fast Forward, Hold Buttons, Screenshot), a glass Home
/// button (bottom-left) and a purple Play button (bottom-right).
///
/// Designed to be presented full screen with a clear background (or as an overlay). Resuming
/// calls `onResume` when provided, otherwise `dismiss()`; Home calls `onExit()`.
struct DeltaPauseMenuView: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  let onExit: () -> Void
  /// Optional resume handler for overlay presentation; defaults to `dismiss()`.
  var onResume: (() -> Void)? = nil

  @Environment(\.dismiss) private var dismiss
  @State private var activeSheet: PauseMenuSheet?
  @State private var toast: String?
  @State private var toastToken = 0

  var body: some View {
    GeometryReader { proxy in
      let landscape = proxy.size.width > proxy.size.height
      ZStack {
        PauseMenuBackdrop()

        PauseMenuGrid(columns: landscape ? 3 : 2) {
          PauseMenuTile(
            title: L10n.tr(.pauseSaveState, lang: l10n.resolved), imageName: "PauseSaveState",
            fallbackSymbol: "square.and.arrow.down"
          ) {
            activeSheet = .saveState
          }
          PauseMenuTile(
            title: L10n.tr(.pauseLoadState, lang: l10n.resolved), imageName: "PauseLoadState",
            fallbackSymbol: "square.and.arrow.up"
          ) {
            activeSheet = .loadState
          }
          PauseMenuTile(
            title: L10n.tr(.pauseCheatCodes, lang: l10n.resolved), imageName: "PauseCheatCodes",
            fallbackSymbol: "bolt.circle.fill"
          ) {
            activeSheet = .cheatCodes
          }
          PauseMenuTile(
            title: L10n.tr(.pauseFastForward, lang: l10n.resolved), imageName: "PauseFastForward",
            fallbackSymbol: "forward.fill",
            isSelected: session.fastForward.isActive
          ) {
            session.setFastForwardActive(!session.fastForward.isActive)
          }
          .contextMenu { fastForwardSpeedMenu }
          PauseMenuTile(
            title: L10n.tr(.pauseHoldButtons, lang: l10n.resolved), imageName: "PauseHoldButtons",
            fallbackSymbol: "button.programmable",
            isSelected: !session.heldButtons.isEmpty
          ) {
            if session.heldButtons.isEmpty {
              activeSheet = .holdButtons
            } else {
              // Matches Delta: tapping a selected Hold Buttons tile releases every held input.
              for button in session.heldButtons { session.toggleHeldButton(button) }
              showToast(L10n.tr(.pauseReleasedHeldButtons, lang: l10n.resolved))
            }
          }
          PauseMenuTile(
            title: L10n.tr(.pauseScreenshot, lang: l10n.resolved), imageName: "PauseScreenshot",
            fallbackSymbol: "camera.viewfinder"
          ) {
            takeScreenshot()
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        VStack {
          HStack {
            Spacer()
            PauseMenuCircleButton(
              systemImage: "ellipsis", size: 44, fill: nil,
              accessibilityLabel: L10n.tr(.pauseMoreOptionsA11y, lang: l10n.resolved)
            ) {
              activeSheet = .more
            }
          }
          Spacer()
          HStack {
            PauseMenuCircleButton(
              systemImage: "house.fill", size: 52, fill: nil,
              accessibilityLabel: L10n.tr(.pauseHomeA11y, lang: l10n.resolved)
            ) {
              onExit()
            }
            Spacer()
            PauseMenuCircleButton(
              systemImage: "play.fill", size: 52, fill: pauseMenuPlayPurple,
              accessibilityLabel: L10n.tr(.pauseResumeA11y, lang: l10n.resolved)
            ) {
              resume()
            }
          }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)

        if let toast {
          VStack {
            Text(toast)
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .background(.ultraThinMaterial, in: Capsule())
              .padding(.top, 16)
            Spacer()
          }
          .transition(.move(edge: .top).combined(with: .opacity))
          .allowsHitTesting(false)
        }
      }
    }
    .environment(\.colorScheme, .dark)
    .presentationBackground(.clear)
    .animation(.easeInOut(duration: 0.2), value: toast)
    .sheet(item: $activeSheet) { sheet in
      sheetContent(sheet)
        .environment(\.colorScheme, .dark)
        .tint(.deltaPurple)
    }
  }

  @ViewBuilder
  private func sheetContent(_ sheet: PauseMenuSheet) -> some View {
    switch sheet {
    case .saveState:
      PauseSaveStatesView(session: session, mode: .save) { slot in
        activeSheet = nil
        showToast(L10n.tr(.pauseSavedToSlotFormat, lang: l10n.resolved, slot))
      }
    case .loadState:
      PauseSaveStatesView(session: session, mode: .load) { _ in
        activeSheet = nil
        resume()
      }
    case .cheatCodes:
      PauseCheatCodesView(session: session, preferences: preferences)
    case .holdButtons:
      PauseHoldButtonsView(session: session) {
        activeSheet = nil
        if !session.heldButtons.isEmpty { resume() }
      }
      .presentationDetents([.medium])
    case .more:
      PauseMoreOptionsView(session: session, preferences: preferences) {
        activeSheet = nil
        session.resetGame()
        resume()
      }
    }
  }

  @ViewBuilder
  private var fastForwardSpeedMenu: some View {
    ForEach(FastForwardController.supportedMultipliers, id: \.self) { value in
      Button {
        session.configureFastForward(mode: session.fastForward.mode, multiplier: value)
        preferences.preferences.fastForwardMultiplier = value
        // Like Delta: picking a speed always enables Fast Forward.
        session.setFastForwardActive(true)
      } label: {
        if value == session.fastForward.multiplier {
          Label("\(value)×", systemImage: "checkmark")
        } else {
          Text("\(value)×")
        }
      }
    }
  }

  private func resume() {
    if let onResume {
      onResume()
    } else {
      dismiss()
    }
  }

  private func showToast(_ text: String) {
    toastToken += 1
    let token = toastToken
    toast = text
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      if toastToken == token { toast = nil }
    }
  }

  private func takeScreenshot() {
    guard let png = FrameImage.pngThumbnail(from: session.core, minimumWidth: 1080) else {
      showToast(L10n.tr(.pauseUnableTakeScreenshot, lang: l10n.resolved))
      return
    }
    do {
      _ = try PauseMenuScreenshots.save(png: png, title: session.rom.title, root: session.saves.root)
      var savedToPhotos = false
      if PauseMenuScreenshots.canSaveToPhotos, let image = UIImage(data: png) {
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        savedToPhotos = true
      }
      showToast(
        savedToPhotos
          ? L10n.tr(.pauseScreenshotSavedPhotos, lang: l10n.resolved)
          : L10n.tr(.pauseScreenshotSavedFiles, lang: l10n.resolved))
    } catch {
      showToast(L10n.tr(.pauseUnableSaveScreenshot, lang: l10n.resolved))
    }
  }
}

/// Sheets presented from the pause menu.
enum PauseMenuSheet: String, Identifiable {
  case saveState, loadState, cheatCodes, holdButtons, more
  var id: String { rawValue }
}

/// Screenshot persistence: `<Documents>/Screenshots/<Game> yyyy-MM-dd HH.mm.ss.png`.
enum PauseMenuScreenshots {
  static func directory(root: URL) -> URL {
    root.appendingPathComponent("Screenshots", isDirectory: true)
  }

  /// Photos is only used when the app declares the add-only Photos usage description.
  static var canSaveToPhotos: Bool {
    Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil
  }

  static func fileName(title: String, date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
    let safeTitle = title.components(separatedBy: invalid).joined(separator: "_")
    return "\(safeTitle.isEmpty ? "Screenshot" : safeTitle) \(formatter.string(from: date)).png"
  }

  @discardableResult
  static func save(png: Data, title: String, root: URL, date: Date = Date()) throws -> URL {
    let folder = directory(root: root)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var url = folder.appendingPathComponent(fileName(title: title, date: date))
    var suffix = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = folder.appendingPathComponent(
        fileName(title: title, date: date).replacingOccurrences(of: ".png", with: " \(suffix).png"))
      suffix += 1
    }
    try png.write(to: url, options: .atomic)
    return url
  }
}

// MARK: - Glass building blocks

/// Full-screen dark blur behind the pause menu.
private struct PauseMenuBackdrop: View {
  var body: some View {
    ZStack {
      Rectangle().fill(.ultraThinMaterial)
      Color.black.opacity(0.45)
    }
    .ignoresSafeArea()
    .contentShape(Rectangle())
    .accessibilityHidden(true)
  }
}

/// Centered grid of fixed-size pause tiles.
private struct PauseMenuGrid<Content: View>: View {
  let columns: Int
  @ViewBuilder let content: Content

  var body: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.fixed(PauseMenuTile.size.width), spacing: 16), count: columns),
      spacing: 16
    ) {
      content
    }
    .fixedSize()
  }
}

/// A frosted glass pause menu tile with a white glyph and headline label. When selected the tile
/// becomes solid white with black content.
struct PauseMenuTile: View {
  static let size = CGSize(width: 145, height: 115)

  let title: String
  let imageName: String
  let fallbackSymbol: String
  var isSelected: Bool = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 12) {
        icon
          .frame(height: 36)
        Text(title)
          .font(.headline)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .padding(.horizontal, 8)
      .frame(width: Self.size.width, height: Self.size.height)
      .foregroundStyle(isSelected ? Color.black : Color.white)
      .background {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        if isSelected {
          shape.fill(Color.white)
        } else {
          shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(Color.white.opacity(0.06)))
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
          .strokeBorder(
            LinearGradient(
              colors: [.white.opacity(0.35), .white.opacity(0.08)], startPoint: .top,
              endPoint: .bottom),
            lineWidth: 1)
      }
      .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
    .buttonStyle(PauseMenuPressStyle())
    .accessibilityLabel(title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  @ViewBuilder
  private var icon: some View {
    if let image = DeltaResources.image(named: imageName) {
      Image(uiImage: image)
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
    } else {
      Image(systemName: fallbackSymbol)
        .resizable()
        .scaledToFit()
    }
  }
}

/// Circular pause menu button: glass when `fill` is nil, otherwise a solid color.
private struct PauseMenuCircleButton: View {
  let systemImage: String
  let size: CGFloat
  let fill: Color?
  let accessibilityLabel: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: size * 0.4, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background {
          if let fill {
            Circle().fill(fill)
          } else {
            Circle().fill(.ultraThinMaterial)
              .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
          }
        }
        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
    }
    .buttonStyle(PauseMenuPressStyle())
    .accessibilityLabel(accessibilityLabel)
  }
}

private struct PauseMenuPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .opacity(configuration.isPressed ? 0.85 : 1)
      .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
  }
}

// MARK: - Save / Load State

/// Save state slots sheet (Save or Load mode) backed by `session.saves`.
struct PauseSaveStatesView: View {
  enum Mode { case save, load }

  @ObservedObject var session: EmulatorSession
  @ObservedObject private var l10n = L10nStore.shared
  let mode: Mode
  /// Called with the slot after a successful save / load.
  let onComplete: (Int) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var failed = false

  private var dateFormat: Date.FormatStyle {
    Date.FormatStyle(date: .abbreviated, time: .shortened, locale: l10n.resolved.locale)
  }

  private var slots: [Int] {
    let quick = Array(SaveFileManager.quickSlots)
    guard mode == .load else { return quick }
    let auto = session.saves.slotInfo(for: session.rom, slot: SaveFileManager.autoSlot)
    return auto.exists ? [SaveFileManager.autoSlot] + quick : quick
  }

  private var syncedStates: [SyncedStateSlotInfo] {
    guard mode == .load else { return [] }
    return session.saves.syncedStates(for: session.rom)
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(slots, id: \.self) { slot in
            let info = session.saves.slotInfo(for: session.rom, slot: slot)
            Button {
              perform(slot)
            } label: {
              HStack(spacing: 12) {
                SlotThumbnail(
                  url: info.hasScreenshot ? info.screenshotURL : nil, revision: session.slotRevision
                )
                .frame(width: 96, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                  Text(info.title).font(.headline).foregroundStyle(.primary)
                  Text(
                    info.date.map { $0.formatted(dateFormat) }
                      ?? L10n.tr(.empty, lang: l10n.resolved)
                  )
                  .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: mode == .save ? "square.and.arrow.down" : "play.fill")
                  .foregroundStyle(Color.deltaPurple)
              }
            }
            .disabled(mode == .load && !info.exists)
          }
        } footer: {
          Text(
            mode == .save
              ? L10n.tr(.pauseSaveOverwriteFooter, lang: l10n.resolved)
              : L10n.tr(.pauseLoadCoreTiedFooter, lang: l10n.resolved))
        }

        if !syncedStates.isEmpty {
          Section(L10n.tr(.slotsSyncedStatesHeader, lang: l10n.resolved)) {
            ForEach(syncedStates) { synced in
              Button {
                performSynced(synced.id)
              } label: {
                HStack(spacing: 12) {
                  SlotThumbnail(
                    url: synced.hasScreenshot ? synced.screenshotURL : nil,
                    revision: session.slotRevision
                  )
                  .frame(width: 96, height: 64)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(synced.title).font(.headline).foregroundStyle(.primary)
                    Text(
                      synced.date.map { $0.formatted(dateFormat) }
                        ?? L10n.tr(.synced, lang: l10n.resolved)
                    )
                    .font(.caption).foregroundStyle(.secondary)
                  }
                  Spacer()
                  Image(systemName: "play.fill")
                    .foregroundStyle(Color.deltaPurple)
                }
              }
            }
          }
        }
      }
      .navigationTitle(
        mode == .save
          ? L10n.tr(.pauseSaveState, lang: l10n.resolved)
          : L10n.tr(.pauseLoadState, lang: l10n.resolved)
      )
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr(.cancel, lang: l10n.resolved)) { dismiss() }
        }
      }
      .alert(
        mode == .save
          ? L10n.tr(.pauseUnableSaveState, lang: l10n.resolved)
          : L10n.tr(.pauseUnableLoadState, lang: l10n.resolved),
        isPresented: $failed
      ) {
        Button(L10n.tr(.ok, lang: l10n.resolved), role: .cancel) {}
      }
    }
  }

  private func perform(_ slot: Int) {
    let ok: Bool
    switch mode {
    case .save: ok = session.saveState(slot: slot)
    case .load: ok = session.loadState(slot: slot)
    }
    if ok { onComplete(slot) } else { failed = true }
  }

  private func performSynced(_ stateID: String) {
    if session.loadState(id: stateID) {
      onComplete(SaveFileManager.autoSlot)
    } else {
      failed = true
    }
  }
}

/// Legacy slot row with both Save and Load buttons.
struct SlotRow: View {
  let info: SaveSlotInfo
  let revision: Int
  let onSave: () -> Void
  let onLoad: () -> Void
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    HStack(spacing: 12) {
      SlotThumbnail(url: info.hasScreenshot ? info.screenshotURL : nil, revision: revision)
        .frame(width: 72, height: 48)
      VStack(alignment: .leading) {
        Text(info.title).font(.subheadline.weight(.semibold))
        Text(
          info.date.map {
            $0.formatted(
              Date.FormatStyle(date: .abbreviated, time: .shortened, locale: l10n.resolved.locale))
          } ?? L10n.tr(.empty, lang: l10n.resolved)
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Button(L10n.tr(.save, lang: l10n.resolved), action: onSave).buttonStyle(.bordered)
      Button(L10n.tr(.load, lang: l10n.resolved), action: onLoad).buttonStyle(.borderedProminent)
        .tint(.deltaPurple).disabled(!info.exists)
    }
  }
}

struct SlotThumbnail: View {
  let url: URL?
  var revision: Int = 0

  var body: some View {
    Group {
      if let url, let image = UIImage(contentsOfFile: url.path) {
        Image(uiImage: image).resizable().interpolation(.none).scaledToFill()
      } else {
        ZStack {
          Color.secondary.opacity(0.15)
          Image(systemName: "photo").foregroundStyle(.secondary)
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .id("\(url?.path ?? "none")-\(revision)")
  }
}

// MARK: - Cheat Codes

/// Cheat Codes sheet: toggle, delete and add Game Genie / GameShark / Action Replay codes.
struct PauseCheatCodesView: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  @Environment(\.dismiss) private var dismiss

  @State private var newCheatName = ""
  @State private var newCheatCode = ""
  @State private var newCheatFormat: DeltaCheatFormat = .gameShark

  private var cheats: [DeltaCheatCode] { preferences.preferences.cheatsByROM[session.rom.id] ?? [] }

  var body: some View {
    NavigationStack {
      List {
        Section {
          if cheats.isEmpty {
            Text(L10n.tr(.cheatsNone, lang: l10n.resolved)).foregroundStyle(.secondary)
          }
          ForEach(cheats) { cheat in
            HStack {
              VStack(alignment: .leading) {
                Text(cheat.name).font(.subheadline.weight(.semibold))
                Text("\(cheat.format.rawValue) · \(cheat.code)").font(.caption.monospaced())
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Toggle(
                cheat.name,
                isOn: Binding(
                  get: { cheat.isEnabled },
                  set: { enabled in
                    update { list in
                      if let idx = list.firstIndex(where: { $0.id == cheat.id }) {
                        list[idx].isEnabled = enabled
                      }
                    }
                  }
                )
              )
              .labelsHidden()
            }
          }
          .onDelete { offsets in
            update { $0.remove(atOffsets: offsets) }
          }
        } header: {
          Text(L10n.tr(.pauseCheatCodes, lang: l10n.resolved))
        }

        Section {
          TextField(L10n.tr(.cheatsNamePlaceholder, lang: l10n.resolved), text: $newCheatName)
          TextField(L10n.tr(.cheatsCodePlaceholder, lang: l10n.resolved), text: $newCheatCode)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.body.monospaced())
          Picker(L10n.tr(.cheatsFormat, lang: l10n.resolved), selection: $newCheatFormat) {
            ForEach(DeltaCheatFormat.allCases) { Text($0.rawValue).tag($0) }
          }
          Button(L10n.tr(.cheatsAddButton, lang: l10n.resolved)) {
            guard !newCheatCode.isEmpty else { return }
            update { list in
              let name =
                newCheatName.isEmpty
                ? L10n.tr(.cheatsDefaultNameFormat, lang: l10n.resolved, list.count + 1)
                : newCheatName
              list.append(DeltaCheatCode(name: name, code: newCheatCode, format: newCheatFormat))
            }
            newCheatName = ""
            newCheatCode = ""
          }
          .disabled(newCheatCode.isEmpty)
        } header: {
          Text(L10n.tr(.cheatsNewSectionHeader, lang: l10n.resolved))
        }
      }
      .navigationTitle(L10n.tr(.pauseCheatCodes, lang: l10n.resolved))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr(.done, lang: l10n.resolved)) { dismiss() }
        }
      }
    }
  }

  private func update(_ change: (inout [DeltaCheatCode]) -> Void) {
    var list = preferences.preferences.cheatsByROM[session.rom.id] ?? []
    change(&list)
    preferences.preferences.cheatsByROM[session.rom.id] = list
    session.applyCheats(list)
  }
}

// MARK: - Hold Buttons

/// Hold Buttons picker: choose inputs that stay pressed until released.
struct PauseHoldButtonsView: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject private var l10n = L10nStore.shared
  let onDone: () -> Void

  static let buttons: [VirtualButton] = [.a, .b, .x, .y, .l, .r, .up, .down, .left, .right]

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        Text(L10n.tr(.holdButtonsInstructions, lang: l10n.resolved))
          .font(.subheadline).foregroundStyle(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
          ForEach(Self.buttons, id: \.self) { btn in
            let held = session.heldButtons.contains(btn)
            Button {
              session.toggleHeldButton(btn)
            } label: {
              Text(btn.rawValue.uppercased())
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                  held ? Color.deltaPurple : Color.secondary.opacity(0.2),
                  in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .foregroundStyle(held ? .white : .primary)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(held ? .isSelected : [])
          }
        }
        Spacer()
      }
      .padding()
      .navigationTitle(L10n.tr(.pauseHoldButtons, lang: l10n.resolved))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr(.done, lang: l10n.resolved), action: onDone)
        }
      }
    }
  }
}

// MARK: - More

/// Secondary pause options: restart, DS screens, fast forward, skin, display, core options,
/// events and the experimental Lu assistant.
struct PauseMoreOptionsView: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  let onRestart: () -> Void
  @Environment(\.dismiss) private var dismiss

  @State private var luQuestion = ""
  @State private var luAnswer: String?

  var body: some View {
    NavigationStack {
      List {
        Section {
          Button(role: .destructive) {
            onRestart()
          } label: {
            Label(
              L10n.tr(.moreRestartGame, lang: l10n.resolved), systemImage: "arrow.counterclockwise")
          }
          if session.rom.system == .nds || ExperimentalFeatures.shared.isEnabled("reverseScreens") {
            Toggle(
              L10n.tr(.moreReverseScreensDS, lang: l10n.resolved),
              isOn: Binding(
                get: { session.reverseScreens },
                set: { session.setReverseScreens($0) }
              )
            )
          }
        }

        Section(L10n.tr(.pauseFastForward, lang: l10n.resolved)) {
          Picker(L10n.tr(.moreButtonMode, lang: l10n.resolved), selection: ffModeBinding) {
            ForEach(FastForwardMode.allCases) { Text($0.title).tag($0) }
          }
          Picker(L10n.tr(.moreSpeed, lang: l10n.resolved), selection: ffMultiplierBinding) {
            ForEach(FastForwardController.supportedMultipliers, id: \.self) {
              Text("\($0)×").tag($0)
            }
          }
          .pickerStyle(.segmented)
        }

        Section {
          SystemSkinChipRow(system: session.rom.system, selection: currentSkinBinding)
            .listRowInsets(EdgeInsets())
            .padding(.vertical, 8)
        } header: {
          Text(
            L10n.tr(
              .moreControllerSkinHeaderFormat, lang: l10n.resolved, session.rom.system.shortName))
        } footer: {
          Text(
            L10n.tr(
              .moreControllerSkinFooterFormat, lang: l10n.resolved,
              session.rom.system.skinSystem.displayName)
          )
        }

        Section(L10n.tr(.settingsSectionDisplay, lang: l10n.resolved)) {
          Picker(
            L10n.tr(.moreFilter, lang: l10n.resolved), selection: $preferences.preferences.filter
          ) {
            ForEach(VideoFilter.allCases) { Text($0.title).tag($0) }
          }
          Toggle(
            L10n.tr(.videoIntegerScaling, lang: l10n.resolved),
            isOn: $preferences.preferences.integerScaling)
        }

        Section(L10n.tr(.moreCoreHeader, lang: l10n.resolved)) {
          NavigationLink {
            CoreOptionsView(session: session, preferences: preferences)
          } label: {
            Label(
              L10n.tr(.moreCoreOptions, lang: l10n.resolved), systemImage: "slider.horizontal.3")
          }
          LabeledContent(
            L10n.tr(.moreCoreHeader, lang: l10n.resolved),
            value: session.core.libraryName + " " + session.core.libraryVersion)
        }

        Section(L10n.tr(.moreEventsHeader, lang: l10n.resolved)) {
          ForEach(DeltaDLCEvent.allEvents) { event in
            VStack(alignment: .leading, spacing: 2) {
              HStack {
                Text(event.localizedName).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
              }
              Text(event.localizedSummary).font(.caption).foregroundStyle(.secondary)
            }
          }
        }

        if ExperimentalFeatures.shared.isEnabled("Lu") {
          Section(L10n.tr(.moreAskLuHeader, lang: l10n.resolved)) {
            Text(luAnswer ?? L10n.tr(.moreLuDefaultTip, lang: l10n.resolved))
              .font(.caption).foregroundStyle(.secondary)
            HStack {
              TextField(
                L10n.tr(.moreAskLuPlaceholderFormat, lang: l10n.resolved, session.rom.title),
                text: $luQuestion)
              Button(L10n.tr(.moreAskButton, lang: l10n.resolved)) {
                guard !luQuestion.isEmpty else { return }
                luAnswer = L10n.tr(
                  .moreAskLuReplyFormat, lang: l10n.resolved, session.rom.system.shortName,
                  session.rom.title, luQuestion)
                luQuestion = ""
              }
              .buttonStyle(.bordered)
            }
          }
        }
      }
      .navigationTitle(session.rom.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr(.done, lang: l10n.resolved)) { dismiss() }
        }
      }
    }
  }

  /// Skin for the running system; selecting one applies it to both orientations of that system only.
  private var currentSkinBinding: Binding<DeltaControllerSkin> {
    Binding(
      get: { preferences.preferences.skin(for: session.rom.system) },
      set: { preferences.preferences.setSkin($0, for: session.rom.system) })
  }

  private var ffModeBinding: Binding<FastForwardMode> {
    Binding(
      get: { session.fastForward.mode },
      set: { mode in
        session.configureFastForward(mode: mode, multiplier: session.fastForward.multiplier)
        preferences.preferences.fastForwardMode = mode
      })
  }

  private var ffMultiplierBinding: Binding<Int> {
    Binding(
      get: { session.fastForward.multiplier },
      set: { value in
        session.configureFastForward(mode: session.fastForward.mode, multiplier: value)
        preferences.preferences.fastForwardMultiplier = value
      })
  }
}

struct CoreOptionsView: View {
  @ObservedObject var session: EmulatorSession
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  @State private var revision = 0

  var body: some View {
    List {
      let options = session.core.coreOptions.filter { $0.visible }
      if options.isEmpty {
        Text(L10n.tr(.moreCoreOptionsEmpty, lang: l10n.resolved)).foregroundStyle(.secondary)
      }
      ForEach(options, id: \.key) { option in
        Picker(
          option.title,
          selection: Binding(
            get: { session.core.optionValue(forKey: option.key) ?? option.defaultValue },
            set: { value in
              session.core.setOption(value, forKey: option.key)
              var all = preferences.preferences.coreOptions[session.coreIdentifier] ?? [:]
              all[option.key] = value
              preferences.preferences.coreOptions[session.coreIdentifier] = all
              revision += 1
            })
        ) {
          ForEach(Array(zip(option.values, option.labels)), id: \.0) { value, label in
            Text(label).tag(value)
          }
        }
      }
    }
    .id(revision)
    .navigationTitle(L10n.tr(.moreCoreOptions, lang: l10n.resolved))
  }
}
