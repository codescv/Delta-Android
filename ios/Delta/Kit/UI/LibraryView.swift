// Copyright 2026 Google LLC

import SwiftUI
import UniformTypeIdentifiers

struct BinaryDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.data] }
  static var writableContentTypes: [UTType] { [.data] }

  var data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

enum ImportRequest: Equatable {
  case roms
  case folder
  case saveRAM(ROMEntry)
  case state(ROMEntry, slot: Int)
  case cover(ROMEntry)

  var contentTypes: [UTType] {
    switch self {
    case .folder: return [.folder]
    case .cover: return [.image]
    case .roms: return [.zip, .archive, .data, .item]
    case .saveRAM, .state: return [.data, .item]
    }
  }

  var allowsMultiple: Bool { self == .roms }
}

struct ExportRequest {
  var document: BinaryDocument
  var fileName: String
}

/// A page of the App Store Delta game browser (`GamesViewController`).
enum LibraryPage: Hashable, Identifiable {
  case favorites
  case system(GameSystem)

  var id: String {
    switch self {
    case .favorites: return "favorites"
    case .system(let system): return system.rawValue
    }
  }

  var title: String {
    switch self {
    case .favorites: return L10n.tr(.libraryFavorites)
    case .system(let system): return Self.title(for: system)
    }
  }

  /// Delta's page titles for each library category.
  static func title(for system: GameSystem) -> String {
    switch system.category {
    case .nes: return "Nintendo"
    case .gb: return "Game Boy Color"
    case .genesis: return "Sega Genesis"
    default: return system.displayName
    }
  }

  /// Systems shipped by App Store Delta, shown as (empty) pages before any game is imported.
  static let deltaSystems: [GameSystem] = [.nes, .snes, .n64, .gb, .gba, .nds, .genesis]
}

/// Colors of the App Store Delta game browser.
enum LibraryStyle {
  static let background = Color(red: 0.11, green: 0.11, blue: 0.12)
  static let glassFill = Color.white.opacity(0.08)
  static let glassStroke = Color.white.opacity(0.12)
  static let title = Color(white: 0.65)
  static let inactiveIcon = Color(white: 0.5)
}

struct LibraryView: View {
  @ObservedObject var library: LibraryStore
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject var syncManager: GoogleDriveSyncManager
  @ObservedObject private var l10n = L10nStore.shared
  @Binding var showSettings: Bool
  let onPlay: (ROMEntry, Int?, String?) -> Void

  @State private var importRequest: ImportRequest?
  @State private var showImporter = false
  @State private var exportRequest: ExportRequest?
  @State private var showExporter = false
  @State private var slotsROM: ROMEntry?
  @State private var deleteROM: ROMEntry?
  @State private var alert: String?
  @State private var toast: String?
  @State private var selectedPage: LibraryPage?
  @FocusState private var searchFocused: Bool

  private let columns = Array(
    repeating: GridItem(.flexible(), spacing: 20, alignment: .top), count: 3)

  /// Like Delta's `GamesViewController`: Favorites is always page 0 once the library has games,
  /// followed by one page per system with games (or Delta's systems when the library is empty).
  private var pages: [LibraryPage] {
    let systems = library.availableSystems
    return systems.isEmpty
      ? LibraryPage.deltaSystems.map { .system($0) }
      : [.favorites] + systems.map { .system($0) }
  }

  private var currentPage: LibraryPage? {
    let pages = self.pages
    if let selectedPage, pages.contains(selectedPage) { return selectedPage }
    return pages.first { if case .system = $0 { return true } else { return false } }
      ?? pages.first
  }

  private var isSearching: Bool {
    !library.searchText.trimmingCharacters(in: .whitespaces).isEmpty
  }

  private var pageSelection: Binding<LibraryPage> {
    Binding(
      get: { currentPage ?? .favorites },
      set: { selectedPage = $0 })
  }

  private func entries(for page: LibraryPage) -> [ROMEntry] {
    switch page {
    case .favorites: return library.favoriteEntries
    case .system(let system):
      return LibraryStore.filter(library.entries, search: "", system: system)
    }
  }

  var body: some View {
    ZStack {
      LibraryStyle.background.ignoresSafeArea()
      VStack(spacing: 0) {
        topBar
        if !isSearching && !library.continuePlaying.isEmpty {
          continuePlayingStrip
        }
        if isSearching {
          searchResults
        } else {
          TabView(selection: pageSelection) {
            ForEach(pages) { page in
              pageGrid(page).tag(page)
            }
          }
          .tabViewStyle(.page(indexDisplayMode: .never))
          .animation(.easeInOut(duration: 0.25), value: currentPage)
        }
      }
      VStack(spacing: 12) {
        Spacer()
        if let toast {
          Text(toast).font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if !isSearching && pages.count > 1 {
          pageSwitcher
        }
        searchBar
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 8)
    }
    .environment(\.colorScheme, .dark)
    .tint(.deltaPurple)
    .fileImporter(
      isPresented: $showImporter,
      allowedContentTypes: importRequest?.contentTypes ?? [.data],
      allowsMultipleSelection: importRequest?.allowsMultiple ?? false
    ) { result in
      handleImport(result)
    }
    .fileExporter(
      isPresented: $showExporter,
      document: exportRequest?.document,
      contentType: .data,
      defaultFilename: exportRequest?.fileName
    ) { result in
      if case .failure(let error) = result {
        alert = error.localizedDescription
      } else {
        showToast(L10n.tr(.libraryExported))
      }
      exportRequest = nil
    }
    .sheet(item: $slotsROM) { rom in
      SaveSlotsView(
        rom: rom, saves: library.saves,
        onPlay: { slot in
          slotsROM = nil
          onPlay(rom, slot, nil)
        },
        onPlayStateID: { stateID in
          slotsROM = nil
          onPlay(rom, nil, stateID)
        },
        onImport: { slot in
          slotsROM = nil
          afterSheet { beginImport(.state(rom, slot: slot)) }
        },
        onExport: { slot in
          slotsROM = nil
          afterSheet { exportState(rom, slot: slot) }
        })
    }
    .sheet(isPresented: $showSettings) {
      SettingsView(library: library, preferences: preferences, syncManager: syncManager)
    }
    .confirmationDialog(
      L10n.tr(.libraryDeleteConfirmFormat, lang: l10n.resolved, deleteROM?.title ?? ""),
      isPresented: Binding(get: { deleteROM != nil }, set: { if !$0 { deleteROM = nil } }),
      titleVisibility: .visible
    ) {
      if let rom = deleteROM {
        Button(L10n.tr(.libraryDeleteGame, lang: l10n.resolved), role: .destructive) {
          delete(rom, saves: false)
        }
        Button(L10n.tr(.libraryDeleteGameAndSaves, lang: l10n.resolved), role: .destructive) {
          delete(rom, saves: true)
        }
      }
    }
    .alert(
      "Delta", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })
    ) {
      Button(L10n.tr(.ok, lang: l10n.resolved), role: .cancel) {}
    } message: {
      Text(alert ?? "")
    }
  }

  // MARK: - Top bar

  private var topBar: some View {
    HStack(spacing: 12) {
      Button {
        showSettings = true
      } label: {
        LibraryGlassCircle(systemImage: "gearshape")
          .overlay(alignment: .topTrailing) {
            if !syncManager.pendingConflicts.isEmpty {
              Circle()
                .fill(Color.orange)
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(LibraryStyle.background, lineWidth: 1.5))
                .offset(x: -1, y: 1)
            }
          }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        syncManager.pendingConflicts.isEmpty
          ? L10n.tr(.settingsTitle, lang: l10n.resolved)
          : L10n.tr(
            .librarySettingsConflictsA11y, lang: l10n.resolved, syncManager.pendingConflicts.count))

      Text(
        isSearching ? L10n.tr(.librarySearch, lang: l10n.resolved) : (currentPage?.title ?? "Delta")
      )
        .font(.system(size: 20, weight: .bold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: 0.2), value: currentPage)

      Menu {
        Button {
          beginImport(.roms)
        } label: {
          Label(
            L10n.tr(.libraryImportGamesMenu, lang: l10n.resolved),
            systemImage: "square.and.arrow.down")
        }
        Button {
          beginImport(.folder)
        } label: {
          Label(
            L10n.tr(.libraryLinkRomFolder, lang: l10n.resolved), systemImage: "folder.badge.plus")
        }
        Button {
          library.rescan()
        } label: {
          Label(L10n.tr(.libraryRescan, lang: l10n.resolved), systemImage: "arrow.clockwise")
        }
      } label: {
        LibraryGlassCircle(systemImage: "plus")
      }
      .accessibilityLabel(L10n.tr(.libraryImportGamesA11y, lang: l10n.resolved))
    }
    .padding(.horizontal, 16)
    .padding(.top, 4)
    .padding(.bottom, 10)
  }

  // MARK: - Continue Playing

  private var continuePlayingStrip: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(L10n.tr(.libraryContinuePlaying, lang: l10n.resolved))
        .font(.footnote.weight(.semibold))
        .foregroundStyle(LibraryStyle.title)
        .padding(.horizontal, 20)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 12) {
          ForEach(library.continuePlaying.prefix(12)) { rom in
            ContinueCard(rom: rom, thumbnail: library.saves.latestScreenshot(for: rom))
              .onTapGesture {
                if let autoID = library.saves.latestAutoStateID(for: rom) {
                  if autoID == "auto" {
                    onPlay(rom, SaveFileManager.autoSlot, nil)
                  } else {
                    onPlay(rom, nil, autoID)
                  }
                } else {
                  onPlay(rom, SaveFileManager.autoSlot, nil)
                }
              }
              .contextMenu { contextMenu(for: rom) }
          }
        }
        .padding(.horizontal, 20)
      }
      .frame(height: 104)
    }
    .padding(.bottom, 8)
  }

  // MARK: - Pages

  private func pageGrid(_ page: LibraryPage) -> some View {
    let roms = entries(for: page)
    return ScrollView {
      if roms.isEmpty {
        emptyState(for: page)
      } else {
        grid(roms)
      }
    }
    .scrollDismissesKeyboard(.immediately)
    .refreshable { library.rescan() }
  }

  private var searchResults: some View {
    let roms = LibraryStore.filter(library.entries, search: library.searchText, system: nil)
    return ScrollView {
      if roms.isEmpty {
        VStack(spacing: 8) {
          Text(L10n.tr(.libraryNoResults, lang: l10n.resolved)).font(.title3.bold())
            .foregroundStyle(.white)
          Text(L10n.tr(.libraryNoResultsMessageFormat, lang: l10n.resolved, library.searchText))
            .font(.footnote).foregroundStyle(LibraryStyle.title)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
      } else {
        grid(roms)
      }
    }
    .scrollDismissesKeyboard(.immediately)
    .refreshable { library.rescan() }
  }

  private func grid(_ roms: [ROMEntry]) -> some View {
    LazyVGrid(columns: columns, spacing: 22) {
      ForEach(roms) { rom in
        LibraryBoxArtCard(
          rom: rom,
          coverURL: library.coverURL(for: rom),
          coverRevision: library.coverRevision
        )
        .onTapGesture { play(rom) }
        .contextMenu { contextMenu(for: rom) }
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 8)
    // Room for the floating page switcher + search bar.
    .padding(.bottom, 150)
  }

  private func emptyState(for page: LibraryPage) -> some View {
    VStack(spacing: 10) {
      Text(L10n.tr(.libraryNoGames, lang: l10n.resolved)).font(.title2.bold())
        .foregroundStyle(.white)
      Text(
        page == .favorites
          ? L10n.tr(.libraryEmptyFavorites, lang: l10n.resolved)
          : L10n.tr(.libraryEmptySystem, lang: l10n.resolved)
      )
      .font(.footnote).foregroundStyle(LibraryStyle.title).multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 40)
    .padding(.top, 140)
  }

  // MARK: - Bottom controls

  /// Floating `[ ★ | 🎮 … ]` capsule that jumps between pages.
  private var pageSwitcher: some View {
    HStack(spacing: 18) {
      ForEach(pages) { page in
        Button {
          withAnimation(.easeInOut(duration: 0.25)) { selectedPage = page }
        } label: {
          pageIcon(page)
            .foregroundStyle(currentPage == page ? Color.white : LibraryStyle.inactiveIcon)
            .frame(minWidth: 24, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.title)
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 10)
    .background(
      Capsule().fill(Color(white: 0.17)).overlay(
        Capsule().stroke(LibraryStyle.glassStroke, lineWidth: 1))
    )
    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
  }

  @ViewBuilder
  private func pageIcon(_ page: LibraryPage) -> some View {
    switch page {
    case .favorites:
      Image(systemName: "star.fill").font(.system(size: 16, weight: .semibold))
    case .system(let system):
      if let icon = DeltaResources.controllerIcon(for: system, height: 18) {
        Image(uiImage: icon).renderingMode(.template)
      } else {
        Text(system.shortName).font(.system(size: 12, weight: .heavy, design: .rounded))
      }
    }
  }

  private var searchBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(Color(white: 0.85))
      TextField(
        "", text: $library.searchText,
        prompt: Text(L10n.tr(.librarySearch, lang: l10n.resolved))
          .foregroundColor(Color(white: 0.5))
      )
      .font(.system(size: 19))
      .foregroundStyle(.white)
      .focused($searchFocused)
      .submitLabel(.search)
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      if !library.searchText.isEmpty {
        Button {
          library.searchText = ""
          searchFocused = false
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(Color(white: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr(.libraryClearSearchA11y, lang: l10n.resolved))
      }
    }
    .padding(.horizontal, 18)
    .frame(height: 52)
    .background(
      Capsule().fill(Color(white: 0.17)).overlay(
        Capsule().stroke(LibraryStyle.glassStroke, lineWidth: 1))
    )
    .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
  }

  @ViewBuilder
  private func contextMenu(for rom: ROMEntry) -> some View {
    Button {
      play(rom)
    } label: {
      Label(L10n.tr(.ctxPlay, lang: l10n.resolved), systemImage: "play.fill")
    }
    if let latestAutoID = library.saves.latestAutoStateID(for: rom) {
      Button {
        if latestAutoID == "auto" {
          onPlay(rom, SaveFileManager.autoSlot, nil)
        } else {
          onPlay(rom, nil, latestAutoID)
        }
      } label: {
        Label(L10n.tr(.ctxResumeAutoSave, lang: l10n.resolved), systemImage: "playpause.fill")
      }
    }
    Button {
      library.toggleFavorite(rom)
    } label: {
      library.isFavorite(rom)
        ? Label(L10n.tr(.ctxRemoveFavorite, lang: l10n.resolved), systemImage: "star.slash")
        : Label(L10n.tr(.ctxAddFavorite, lang: l10n.resolved), systemImage: "star")
    }
    Section(L10n.tr(.ctxCoverArtworkHeader, lang: l10n.resolved)) {
      Button {
        library.refreshCover(for: rom)
        showToast(L10n.tr(.ctxFetchingCoverToast, lang: l10n.resolved, rom.title))
      } label: {
        Label(L10n.tr(.ctxFetchCoverArtwork, lang: l10n.resolved), systemImage: "arrow.down.circle")
      }
      Button {
        beginImport(.cover(rom))
      } label: {
        Label(L10n.tr(.ctxChangeCoverArtwork, lang: l10n.resolved), systemImage: "photo.badge.plus")
      }
    }
    Divider()
    Section(L10n.tr(.ctxGameSaveHeader, lang: l10n.resolved)) {
      Button {
        beginImport(.saveRAM(rom))
      } label: {
        Label(
          L10n.tr(.ctxImportSaveFile, lang: l10n.resolved), systemImage: "square.and.arrow.down")
      }
      Button {
        exportSaveRAM(rom, sav: true)
      } label: {
        Label(L10n.tr(.ctxExportSaveFile, lang: l10n.resolved), systemImage: "square.and.arrow.up")
      }
      .disabled(!library.saves.hasSaveRAM(for: rom))
    }
    Section(L10n.tr(.ctxSaveStatesHeader, lang: l10n.resolved)) {
      Button {
        beginImport(.state(rom, slot: firstFreeSlot(rom)))
      } label: {
        Label(L10n.tr(.ctxImportSaveState, lang: l10n.resolved), systemImage: "tray.and.arrow.down")
      }
      Button {
        exportLatestState(rom)
      } label: {
        Label(L10n.tr(.ctxExportSaveState, lang: l10n.resolved), systemImage: "tray.and.arrow.up")
      }
      .disabled(
        library.saves.latestScreenshot(for: rom) == nil
          && !library.saves.allSlots(for: rom).contains { $0.exists })
      Button {
        slotsROM = rom
      } label: {
        Label(L10n.tr(.ctxViewSaveStates, lang: l10n.resolved), systemImage: "square.grid.2x2")
      }
    }
    Divider()
    Button(role: .destructive) {
      deleteROM = rom
    } label: {
      Label(L10n.tr(.delete, lang: l10n.resolved), systemImage: "trash")
    }
  }

  private func beginImport(_ request: ImportRequest) {
    importRequest = request
    showImporter = true
  }

  private func beginExport(_ request: ExportRequest) {
    exportRequest = request
    showExporter = true
  }

  private func afterSheet(_ action: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: action)
  }

  private func play(_ rom: ROMEntry) {
    guard preferences.preferences.autoResume,
      let autoID = library.saves.latestAutoStateID(for: rom)
    else {
      onPlay(rom, nil, nil)
      return
    }
    if autoID == "auto" {
      onPlay(rom, SaveFileManager.autoSlot, nil)
    } else {
      onPlay(rom, nil, autoID)
    }
  }

  private func firstFreeSlot(_ rom: ROMEntry) -> Int {
    SaveFileManager.quickSlots.first { !library.saves.slotInfo(for: rom, slot: $0).exists } ?? 1
  }

  private func exportSaveRAM(_ rom: ROMEntry, sav: Bool) {
    do {
      let data = try library.saves.exportSaveRAM(for: rom)
      beginExport(
        ExportRequest(
          document: BinaryDocument(data: data),
          fileName: library.saves.suggestedSaveRAMFileName(for: rom, sav: sav)))
    } catch {
      alert = error.localizedDescription
    }
  }

  private func exportLatestState(_ rom: ROMEntry) {
    let latest = library.saves.allSlots(for: rom).filter(\.exists)
      .max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    guard let slot = latest?.slot else {
      alert = SaveTransferError.noSaveYet.localizedDescription
      return
    }
    exportState(rom, slot: slot)
  }

  private func exportState(_ rom: ROMEntry, slot: Int) {
    do {
      let data = try library.saves.exportState(for: rom, slot: slot)
      let suffix = slot == SaveFileManager.autoSlot ? "auto" : "slot\(slot)"
      beginExport(
        ExportRequest(
          document: BinaryDocument(data: data), fileName: "\(rom.baseName).\(suffix).svs"))
    } catch {
      alert = error.localizedDescription
    }
  }

  private func handleImport(_ result: Result<[URL], Error>) {
    guard let request = importRequest else { return }
    importRequest = nil
    switch result {
    case .failure(let error):
      alert = error.localizedDescription
    case .success(let urls):
      switch request {
      case .roms:
        library.importROMs(urls)
        showToast(L10n.tr(.toastImportedGames, lang: l10n.resolved, urls.count))
      case .folder:
        if let url = urls.first { library.addFolder(url) }
      case .saveRAM(let rom):
        guard let url = urls.first else { return }
        do {
          try library.saves.importSaveRAM(try readScoped(url), for: rom)
          showToast(L10n.tr(.toastSaveImported, lang: l10n.resolved, rom.title))
        } catch {
          alert = error.localizedDescription
        }
      case .cover(let rom):
        guard let url = urls.first else { return }
        do {
          try library.importCustomCover(from: url, for: rom)
          showToast(L10n.tr(.toastCoverUpdated, lang: l10n.resolved, rom.title))
        } catch {
          alert = error.localizedDescription
        }
      case .state(let rom, let slot):
        guard let url = urls.first else { return }
        do {
          let coreID = try? CoreResolver.standard(documents: library.documents)
            .resolve(rom.system).identifier
          try library.saves.importState(
            try readScoped(url), for: rom, slot: slot, expectedCoreID: coreID)
          showToast(L10n.tr(.toastStateImported, lang: l10n.resolved, slot))
        } catch {
          alert = error.localizedDescription
        }
      }
    }
  }

  private func readScoped(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try Data(contentsOf: url)
  }

  private func delete(_ rom: ROMEntry, saves: Bool) {
    do {
      try library.delete(rom, includingSaves: saves)
    } catch {
      alert = error.localizedDescription
    }
    deleteROM = nil
  }

  private func showToast(_ text: String) {
    withAnimation { toast = text }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      withAnimation { if toast == text { toast = nil } }
    }
  }
}

/// Glass circular top-bar button (gear / plus) of the Delta game browser.
struct LibraryGlassCircle: View {
  let systemImage: String

  var body: some View {
    Image(systemName: systemImage)
      .font(.system(size: 20, weight: .medium))
      .foregroundStyle(.white)
      .frame(width: 44, height: 44)
      .background(
        Circle().fill(LibraryStyle.glassFill).overlay(
          Circle().stroke(LibraryStyle.glassStroke, lineWidth: 1))
      )
      .contentShape(Circle())
  }
}

/// Square box art card with a centered title, like Delta's `GameCollectionViewCell`.
struct LibraryBoxArtCard: View {
  let rom: ROMEntry
  /// Downloaded (OpenVGDB / Libretro) or custom box art.
  var coverURL: URL? = nil
  var coverRevision: Int = 0

  private static let cache = NSCache<NSString, UIImage>()

  private var cover: UIImage? {
    guard let coverURL else { return nil }
    let key = "\(coverURL.path)#\(coverRevision)" as NSString
    if let cached = Self.cache.object(forKey: key) { return cached }
    guard let image = UIImage(contentsOfFile: coverURL.path) else { return nil }
    Self.cache.setObject(image, forKey: key)
    return image
  }

  var body: some View {
    VStack(spacing: 8) {
      Color.clear
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .bottom) { artwork }
        .id("\(coverURL?.path ?? "none")-\(coverRevision)")
      Text(rom.title)
        .font(.subheadline)
        .foregroundStyle(LibraryStyle.title)
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .frame(maxWidth: .infinity)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }

  @ViewBuilder
  private var artwork: some View {
    if let cover {
      Image(uiImage: cover)
        .resizable()
        .interpolation(.high)
        .aspectRatio(contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
        )
    } else if let glyph = DeltaResources.image(named: "BoxArtGlass") {
      // Delta's missing-artwork tile: dark glass rounded square with the grey Δ glyph.
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(Color(white: 0.28))
        .aspectRatio(1, contentMode: .fit)
        .overlay(
          Image(uiImage: glyph)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .padding(18)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.white.opacity(0.22), lineWidth: 0.5)
        )
    } else {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(Color(white: 0.3))
        .overlay(
          Text("Δ").font(.system(size: 44, weight: .bold, design: .rounded))
            .foregroundStyle(Color(white: 0.6))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
        )
    }
  }
}

/// Compact Continue Playing card: the latest save-state screenshot plus the game title.
struct ContinueCard: View {
  let rom: ROMEntry
  let thumbnail: URL?

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      SlotThumbnail(url: thumbnail)
        .frame(width: 128, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        )
      Text(rom.title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color(white: 0.85))
        .lineLimit(1)
    }
    .frame(width: 128)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }
}

struct SaveSlotsView: View {
  let rom: ROMEntry
  let saves: SaveFileManager
  let onPlay: (Int) -> Void
  var onPlayStateID: ((String) -> Void)? = nil
  let onImport: (Int) -> Void
  let onExport: (Int) -> Void
  @ObservedObject private var l10n = L10nStore.shared
  @State private var revision = 0
  @State private var filterCompatible = true
  @Environment(\.dismiss) private var dismiss

  private var dateFormat: Date.FormatStyle {
    Date.FormatStyle(date: .abbreviated, time: .shortened, locale: l10n.resolved.locale)
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker(L10n.tr(.slotsFilter, lang: l10n.resolved), selection: $filterCompatible) {
            Text(L10n.tr(.slotsCompatible, lang: l10n.resolved)).tag(true)
            Text(L10n.tr(.slotsIncompatible, lang: l10n.resolved)).tag(false)
          }
          .pickerStyle(.segmented)
        }
        ForEach(saves.allSlots(for: rom)) { info in
          HStack(spacing: 12) {
            SlotThumbnail(url: info.hasScreenshot ? info.screenshotURL : nil, revision: revision)
              .frame(width: 96, height: 64)
            VStack(alignment: .leading, spacing: 2) {
              Text(info.title).font(.headline)
              Text(
                info.date.map { $0.formatted(dateFormat) } ?? L10n.tr(.empty, lang: l10n.resolved)
              )
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
              Button(L10n.tr(.slotsLoadSaveState, lang: l10n.resolved)) { onPlay(info.slot) }
                .disabled(!info.exists)
              Button(L10n.tr(.slotsExportSvs, lang: l10n.resolved)) { onExport(info.slot) }
                .disabled(!info.exists)
              if info.slot != SaveFileManager.autoSlot {
                Button(L10n.tr(.slotsImportIntoSlot, lang: l10n.resolved)) { onImport(info.slot) }
              }
              Button(L10n.tr(.slotsMarkCompatible, lang: l10n.resolved)) { revision += 1 }
                .disabled(!info.exists)
              Button(L10n.tr(.slotsMarkIncompatible, lang: l10n.resolved)) { revision += 1 }
                .disabled(!info.exists)
              Button(L10n.tr(.delete, lang: l10n.resolved), role: .destructive) {
                saves.deleteState(for: rom, slot: info.slot)
                revision += 1
              }
              .disabled(!info.exists)
            } label: {
              Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Color.deltaPurple)
            }
          }
          .id("\(info.slot)-\(revision)")
        }

        let synced = saves.syncedStates(for: rom)
        if !synced.isEmpty {
          Section(L10n.tr(.slotsSyncedStatesHeader, lang: l10n.resolved)) {
            ForEach(synced) { info in
              HStack(spacing: 12) {
                SlotThumbnail(
                  url: info.hasScreenshot ? info.screenshotURL : nil, revision: revision
                )
                .frame(width: 96, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                  Text(info.title).font(.headline)
                  Text(
                    info.date.map { $0.formatted(dateFormat) }
                      ?? L10n.tr(.synced, lang: l10n.resolved)
                  )
                  .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                  Button(L10n.tr(.slotsLoadSaveState, lang: l10n.resolved)) {
                    onPlayStateID?(info.id)
                  }
                  Button(L10n.tr(.delete, lang: l10n.resolved), role: .destructive) {
                    saves.deleteState(for: rom, id: info.id)
                    revision += 1
                  }
                } label: {
                  Image(systemName: "ellipsis.circle").font(.title3)
                    .foregroundStyle(Color.deltaPurple)
                }
              }
              .id("\(info.id)-\(revision)")
            }
          }
        }
      }
      .navigationTitle(rom.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr(.done, lang: l10n.resolved)) { dismiss() }
        }
      }
    }
    .tint(.deltaPurple)
  }
}
