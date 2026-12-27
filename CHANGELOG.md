# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Version 2.0.5 tracked the iOS Delta release this port is based on; later
versions are Android-only updates.

## [2.3.4] - 2026-12-27

### Fixed

- **Cloud save sync tombstones across Google Drive and WebDAV**: Locally deleted, invalidated, or rejected save states (`auto1`/`auto2`/`quick` and `.png` thumbnails) now record remote tombstones keyed on cloud MD5 or modification time rather than dropping baseline entries. Recreated slots upload cleanly without spurious conflicts or progress rollbacks, deleted slots and stale thumbnails stay gone, and genuine updates from another device still sync normally.
- **Serialized game start/stop lifecycle**: Added a process-wide `SessionLifecycleCoordinator` so rapid game exits and launches never race on the single active Libretro core, library auto-save previews wait for teardown to complete, mid-launch cancellation aborts cleanly without a false launch error or core leak, and running-game sync guards are reference-counted per session.
- **Synchronous app-switch suspend and atomic save writes**: `ON_STOP` now marks suspension synchronously on the main thread with a monotonic token invalidated by `ON_START` or `stop()`, preventing fast app switches from freezing gameplay. Background suspend persistence and stop serialization now skip redundant auto-saves when no new frames ran, and `SaveFileManager.atomicWrite` uses unique temp files and atomic moves without destructive target deletion fallbacks.

## [2.3.3] - 2026-12-24

### Fixed

- **Ask Every Time (`ConflictPolicy.ASK`) auto-state safety (full Delta iOS v2.2.4 parity)**: While a `save.srm` battery-save conflict is pending across Google Drive or WebDAV, auto-save transfers (`.svs` and `.png`, including iOS `auto.svs` and Android `auto1`/`auto2`) are now deferred in both directions with zero uploads and clean `states_index.json` handling (no dangling IDs).
- **Keep This Device (`KEEP_LOCAL`) rejected cloud auto-state cleanup**: Resolving a `save.srm` conflict with **Keep This Device** now drops rejected cloud auto-states (across Google Drive and WebDAV, including `states/*.svs` fallback when `states_index.json` is absent) while conservatively preserving auto-states edited on both devices or on non-MD5 WebDAV without a prior baseline, preventing `autoResume` from rolling back kept saves on next launch.
- **Battery-save (`.srm`) import cleans up iOS `auto.state`**: `SaveFileManager.deleteAutoStates` now deletes Android `auto1`/`auto2`, iOS `auto`, and every indexed auto-save entry so importing a `.srm` file after iOS sync boots cleanly into the imported save.
- **Non-MD5 WebDAV unchanged-file check**: Fixed `syncSingleFile` Case C so unchanged files on WebDAV servers without MD5 checksums return `SKIPPED` instead of falling through into conflict deferral.

## [2.3.1] - 2026-12-03

### Fixed

- **Landscape + physical controller: Menu button no longer covers the game**: When a gamepad hides the touch controls in landscape, the Delta Menu button (with a compact controller badge) now sits on the left side of the screen, vertically centered and clear of any left display cutout. If the letterbox next to the game is too narrow (e.g. GBA on 16:9 phones, 4:3 tablets, large cutouts), a left rail is reserved and the game viewport is re-centered (and only scaled down if needed) so the button never overlaps the game screen(s). Portrait and touch-skin layouts are unchanged.

## [2.2.0] - 2026-11-26

### Added

- **App language setting (Settings › Display › Language)**: Choose **System Default** (`跟随系统` / `System Default` / `システムに従う`), **中文**, **English**, or **日本語**. The default is System Default: `zh*` → Simplified Chinese, `ja*` → Japanese, anything else → English. The choice is saved in `preferences.json` and applies immediately, with no app restart.
- **Full Japanese localization** (`values-ja` + in-app string catalog).

### Changed

- **Each UI language is now fully single-language**: Settings, Library, context menus, pause menu, save states, the save conflict picker, cheats, Delta Sync / Google OAuth, updater, feedback, and error/toast messages are localized consistently across English, Simplified Chinese and Japanese. Mixed CN/EN strings such as `Support / 更新与反馈` and `检查更新 (Check for Updates)` are gone, and so is the split where Chinese devices showed some Settings sections in Chinese and others in English.
- Proper nouns are kept as-is: console and core names, BIOS filenames, WFC servers, cheat formats, Google Drive, Delta Sync, RetroAchievements, and Epilogue Operator.

## [2.1.0] - 2026-11-20

### Added

- **Google Drive Save Sync (cross-platform with Delta iOS)**: Pure-Kotlin OAuth 2.0 PKCE loopback login (`drive.file` scope) with Android Keystore AES-GCM encrypted credential storage and Drive REST v3 3-way MD5-deduped sync under `My Drive / Delta Sync/games/<system>_<crc32>/` (`save.srm`, `states_index.json`, `states/<id>.svs|.png`, `meta.json`).
- **Interactive Save Conflict Picker (`Ask Every Time`)**: New default conflict resolution policy that prompts with a side-by-side **This Device** vs **Google Drive** comparison dialog (`Keep This Device` / `Use Google Drive` / `Later`), with unseen-cloud-change (`StaleConflictException`) protection, automatic `.conflict-*.bak` local backups, stale auto-state invalidation when cloud SRAM wins, and running-game safety guards.
- **Settings › Delta Sync**: Full Google Drive sign-in/out, GCP OAuth setup (pre-filled Desktop Client ID), `Sync Now` status, `Auto-Sync` (foreground resume + game exit), `Sync Battery Saves (.srm)`, `Sync Save States (.svs)`, conflict policy selector, and pending-conflicts banner.

## [2.0.10] - 2026-11-19

### Fixed

- **D-Pad press animation alignment**: Keep standalone D-Pad artwork centered inside its recessed skin cutout with alpha-masked (`SrcAtop`) directional 3D lighting, and remove extra floating chevrons / stroke borders so pressed feedback aligns cleanly across all `.deltaskin` and procedural skins.

## [2.0.9] - 2026-11-19

### Changed

- **Directional D-Pad press animation**: Pressing Up, Down, Left, Right, or diagonals on the D-Pad now produces distinct directional rocker tilt, per-arm shading/highlight, gliding radial glow, and animated directional arrows on both official `.deltaskin` skins (with or without a separate D-Pad asset) and built-in procedural console skins instead of a uniform highlight/scale.

## [2.0.8] - 2026-11-12

### Changed

- Kept **检查更新 / Check for Updates** and **反馈给 Agent / Send Feedback** exclusively in
  **Settings** (top **Support / 更新与反馈** section) and removed the duplicate rows from the
  in-game Pause › **…** (`MoreOptionsSheet`) menu.

## [2.0.7] - 2026-11-12

### Changed

- **检查更新 / Check for Updates** and **反馈给 Agent / Send Feedback** now live in a new
  **更新与反馈 / Support** section at the very top of Settings (with blue/purple icon badges,
  the installed version and live update status), and also in the in-game Pause › **…** sheet.
- The update check now runs silently on every cold start (no 24-hour lockout, matching
  Lemuroid) and again when the app returns to the foreground after 5+ minutes. A silent
  check that finds no update now shows "已是最新版本（x.y.z）/ Up to date (x.y.z)" instead of
  leaving the row idle.
- Full Simplified Chinese (`zh` / `zh-rCN`) translations for the updater and Agent feedback
  UI; the default (English) labels are bilingual so both languages are always visible.

### Fixed

- Installing a downloaded update now resumes automatically after granting "Install unknown
  apps" even if Android killed and restarted Delta in the meantime (the pending-install flag is
  persisted).

## [2.0.6] - 2026-11-12

### Fixed

- **LCD Grid** video filter rewritten as a verbatim port of Lemuroid's
  (LibretroDroid `ShaderConfig.LCD`) shader. The grid is now uniform: one soft cell
  per game pixel, no moiré and no RGB subpixel colour fringes. Edge sharpness and grid
  strength scale with the on-screen pixel size (`screenDensity`), so the grid fades out
  on very small screens instead of beating.

## [2.0.5] - 2026-11-12

Initial Android release: a port of Delta 2.0.5 for iOS.

### Added

- Native emulation engine (`libdelta_core.so`) hosting libretro cores for
  Game Boy Advance (vba-next), Game Boy / Game Boy Color (gambatte),
  NES (QuickNES), SNES (snes9x2005), Nintendo 64 (parallel-n64),
  Nintendo DS (melonDS) and Sega Genesis / Mega Drive (Genesis Plus GX).
- Game library with ROM and ZIP import, folder scanning, CRC32 identification
  and automatic box art from the OpenVGDB index.
- Delta's dark UI rebuilt in Jetpack Compose: library grid, pause menu,
  settings, alternate app icons.
- `.deltaskin` controller skin engine: bundled Delta skins for every system,
  skin import, portrait/landscape and edge-to-edge layouts, controller-skin
  switching per system.
- Multi-touch gamepad with sliding between buttons, chorded inputs via
  extended edges, D-pad sectors with dead zone, analog stick and C-button
  support for N64, touch-screen input for Nintendo DS, and haptic feedback.
- Save states: auto (rotating), quick, general and locked slots, compatible
  with the iOS `.svs` container format; in-game battery saves.
- Cheat codes (Action Replay, GameShark, Game Genie, Code Breaker and raw
  formats where supported by the core).
- Physical gamepad support with per-player button mapping.
- Fast forward, screenshots, audio output via `AudioTrack`, and experimental
  feature toggles matching Delta 2.0.5.
- In-app updates from GitHub Releases with SHA-256 checksum, package name,
  version code and APK signature verification.
- Agent feedback e-mail composer from Settings.
- GitHub Actions CI (unit tests, debug build, content gates) and tagged
  release workflow publishing signed universal and per-ABI APKs with
  `SHA256SUMS.txt`.

[2.0.6]: https://github.com/codescv/Delta-Android/releases/tag/v2.0.6
[2.0.5]: https://github.com/codescv/Delta-Android/releases/tag/v2.0.5
