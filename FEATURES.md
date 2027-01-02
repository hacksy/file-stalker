# File Stalker — Features & Roadmap

> Last updated: 2027-01-02 · Commit base: `6ec04b8` · Tests: **72 / 72 passing** (`flutter test`) · SQLite Schema: **v8**

File Stalker is a Flutter/Dart Git-like save-file and configuration tracker supporting Steam, standalone PC games, ROM/emulator saves, and Windows Registry keys across **Windows, macOS, Linux, and Android**.

---

## Implemented Features

### 1. Core Tracking & Versioning

| Feature | Status | Details | Key Files |
| --- | --- | --- | --- |
| Single file & recursive folder tracking | Implemented | Tracks individual files or entire nested directory trees; detects added, modified, and removed files. | `lib/services/file_tracker_service.dart`, `lib/services/version_engine.dart` |
| Exclusion (ignore) rules | Implemented | Glob patterns, relative paths, file extensions, and folder names per tracking target. | `lib/services/pattern_matcher.dart` |
| 3-mode tracking (Auto / Passive / Excluded) | Implemented | Targets support **Auto-Snapshot on change** (`autoSnapshot: true`), **Passive** (`autoSnapshot: false` — still tracked and captured in snapshots without triggering one on change), or **Not tracked**. Exact file targets override parent folders. Quick bolt toggle in UI. | `lib/domain/models/tracking_target.dart`, `lib/services/file_tracker_service.dart`, `lib/ui/screens/tracking_screen.dart` |
| Editable tracking configuration | Implemented | Edit paths, recursive flag, branch scope, exclusions, and auto-snapshot mode after creation with safe re-indexing. | `lib/services/version_engine.dart`, `lib/ui/screens/tracking_screen.dart` |
| Trigger rules (debounce / min interval) | Implemented | Configurable minimum interval between automatic snapshots (defaults to 10 seconds) with extensible rule model. | `lib/domain/models/trigger_rule.dart` |
| Dry-run tracking rule preview | Implemented | Preview which files in a folder will be included vs. excluded before saving rules. | `lib/ui/screens/tracking_screen.dart` |
| Per-game & global auto-snapshot pause | Implemented | Pause/resume automatic snapshotting individually per game or globally. | `lib/services/file_tracker_service.dart`, `lib/ui/screens/tracking_screen.dart` |
| Branching & branch-scoped tracking | Implemented | Create parallel branches, rename branches, switch manually, and scope specific files/folders/registry keys to specific branches (e.g., save → `main`, config → `config`, `player-1/2/3`). Legacy `NULL` branch targets remain shared. | `lib/domain/models/branch.dart`, `lib/services/version_engine.dart`, `lib/ui/screens/history_screen.dart` |
| Smart restore branching | Implemented | Restoring an older snapshot creates a branch only when requested (off by default) and avoids duplicate branches. Includes **Undo last restore**. | `lib/services/app_state.dart`, `lib/ui/screens/snapshot_details_screen.dart` |
| Interactive branching tree view | Implemented | Visual branching snapshot timeline in History screen (matching the web export tree). | `lib/ui/screens/history_screen.dart` |
| Intermediate snapshot pruning | Implemented | Safely delete/prune intermediate snapshots with confirmation and history integrity guardrails. | `lib/services/version_engine.dart` |
| Pin / lock snapshots | Implemented | Star/protect important milestones so bulk pruning or retention never deletes them. | `lib/domain/models/snapshot.dart`, `lib/ui/screens/snapshot_details_screen.dart` |
| Optional auto-prune / retention policy | Implemented | Off by default. Keep last N auto-snapshots, thin older ones while always keeping manual + pinned snapshots. | `lib/domain/models/retention_policy.dart` |
| Editable annotations & snapshot tags | Implemented | Edit snapshot messages, operation types, notes, and custom tags after creation. | `lib/domain/models/annotation.dart`, `lib/ui/screens/snapshot_details_screen.dart` |
| Text & hex diff viewer | Implemented | Side-by-side / inline text diff and hex inspection inside snapshot details. | `lib/ui/screens/snapshot_details_screen.dart` |
| Content-addressed storage + `FSZ1` compression | Implemented | SHA-256 deduplicated blobs under `objects/<xx>/<sha256>`. New games default to zlib (`FSZ1`) compression while images/archives stay raw. One-click migration for legacy uncompressed repos. | `lib/persistence/object_store.dart`, `lib/ui/screens/settings_screen.dart` |
| Storage usage dashboard & GC | Implemented | Per-game deduplicated vs. logical disk usage, top-bar `DB: <size>` badge, and one-click unused blob cleanup. | `lib/ui/screens/settings_screen.dart`, `lib/ui/screens/home_shell.dart` |

### 2. Sources, ROMs & Platform Integrations

| Feature | Status | Details | Key Files |
| --- | --- | --- | --- |
| Multi-provider Game Library | Implemented | Supports Steam, GOG, Epic Games, itch.io, Emulator / ROMs, Standalone PC, Manual, and Other — decoupled from versioning logic. | `lib/domain/models/game.dart`, `lib/services/game_library_service.dart` |
| Game Library tags | Implemented | Organize large libraries with normalized, deduplicated tags (filterable in Library UI). | `lib/ui/screens/library_screen.dart`, `lib/ui/screens/game_details_screen.dart` |
| Steam discovery & migration | Implemented | Auto-discovers installed Steam games and lets you migrate manual entries to Steam (`Link to Steam`). | `lib/services/steam_discovery_service.dart` |
| Steam running-game auto-follow | Implemented | Optional (off by default): switches active game to the currently running Steam App ID. | `lib/services/steam_running_game_service.dart` |
| Built-in OS / game detection patterns | Implemented | Platform-tagged (`windows`, `macos`, `linux`, `android`) path templates and default exclusions, including RetroArch (saves & states), Dolphin, PCSX2, DuckStation, PPSSPP, Elden Ring, Minecraft, and Hollow Knight. | `lib/domain/models/game_pattern.dart`, `lib/ui/screens/patterns_screen.dart` |
| ROM / Emulator save helpers | Implemented | Single-file **Track ROM Save File...** flow with No-Intro/Redump title normalization, system inference (`NES`, `SNES`, `GB/GBC/GBA`, `N64`, `NDS`, `GameCube`, `Wii`, `PS1`, `PS2`, `PSP`, etc.), battery vs. save-state vs. config classification, quick `player-1/2/3` & `config` branch chips, optional folder finder, and one-click **ROM Save Excludes** preset. | `lib/services/rom_tracker_helper.dart`, `lib/ui/screens/tracking_screen.dart` |
| Save Database bulk importer | Implemented | Imports `<System>/<Game>/` archive folders with normalized filenames; imported entries start paused with 0 tracked files and no forced provider/MD5 auto-detection. | `lib/services/save_database_importer_service.dart` |
| Standalone Game Profiles JSON DB | Implemented | Extensible `<appDataDir>/profiles/game_profiles.json` storing optional platforms, architectures, and per-branch file / regedit / mixed tracking configs; prefills on Steam game add. | `lib/domain/models/game_profile.dart`, `lib/services/game_profile_database_service.dart` |
| `TrackerService` abstraction | Implemented | Unified interface implemented by `FileTrackerService` and `RegeditTrackerService` (with `.reg` serialization and `reg import` restore). | `lib/services/tracker_service.dart`, `lib/services/file_tracker_service.dart`, `lib/services/regedit_tracker_service.dart` |
| Windows Registry key tracking | Implemented | Tracks `HKCU` / `HKLM` keys (Windows only). Active-game-only by default. Restores watches on app restart. Handles missing keys with `exists: false` empty state and 1-minute retry, switching automatically to normal polling + `fileTracker.refreshRepository` callback once created. Includes glob include/exclude value filters and Windows-only **Scan Existing Values** checkbox picker. | `lib/services/windows_registry_tracker.dart`, `lib/ui/screens/tracking_screen.dart` |
| Windows minimize-to-taskbar fix | Implemented | Guards `WM_SIZE` against `SIZE_MINIMIZED` and zero-sized window updates in the native Win32 runner. | `windows/runner/win32_window.cpp` |

### 3. Previewers, Plugins, Export & UI

| Feature | Status | Details | Key Files |
| --- | --- | --- | --- |
| Lua & Dart snapshot previewer plugins | Implemented | 400×400 preview slot keyed by `viewerKey` (on-demand matching). Supports native Flutter `Card` widgets and declarative widget trees with default game cover fallback. Dedicated Plugins & Gallery screens. | `lib/services/lua_viewer_service.dart`, `lib/services/dart_viewer_registry.dart`, `lib/services/previewer_plugin_registry.dart`, `lib/ui/screens/plugins_screen.dart`, `lib/ui/screens/gallery_screen.dart` |
| Share & import bundles | Implemented | Export/import a single snapshot, a branch list, or a whole game repository with metadata and blobs. | `lib/services/export_service.dart`, `lib/ui/screens/history_screen.dart` |
| Custom autoincrement export patterns | Implemented | Export snapshots with custom patterns such as `{filename}{autoincrement:5}{ext}` (e.g. `filexx00001`–`filexx00010`). | `lib/services/export_service.dart` |
| Static Web / GitHub Pages export | Implemented | Generates a publishable static HTML page (`steam-*-web` / `rom-*-web`) with SVG branching tree, optional annotations/tags, and downloads disabled by default. | `lib/services/web_export_service.dart`, `lib/ui/screens/history_screen.dart` |
| Game cover thumbnails & UI polish | Implemented | Cover images, search/filter bars, status/diff badges, top-bar DB size badge, and Figma design polish (`File Stalker UI Polish`). | `lib/ui/theme/app_theme.dart`, `lib/ui/screens/library_screen.dart` |

---

## What Is Missing / Not Yet Implemented

| Item | Area | Status | Notes |
| --- | --- | --- | --- |
| Platform release build verification | Build / CI | Missing | Unit & widget tests pass (72/72 on macOS), but native builds (`flutter build macos`, `flutter build windows`, `flutter build apk`) have not yet been verified in CI or on target devices. |
| GitHub Pages direct publish / OAuth | Export | Missing | Static HTML generation is complete, but automated GitHub repo creation / push (`git` / REST API auth) is not yet wired up. |
| Android background foreground service | Android | Missing | Android may suspend or kill the Dart isolate when backgrounded; no persistent foreground service exists yet for continuous background watching. |
| macOS close-to-tray behavior | macOS | Partial | `applicationShouldTerminateAfterLastWindowClosed` currently returns `true` (closing the window quits unless hidden to tray). |
| Legacy tray/window manager imports | Code quality | Minor debt | 31 `flutter analyze` `info` notices remain in `lib/services/background_tray_service.dart` using legacy `tray_manager/legacy.dart` and `window_manager/legacy.dart` imports. |
| Full `RegeditTrackerService` UI cutover | Windows Registry | Partial | `RegeditTrackerService` implements `TrackerService` (with `.reg` serialization & `reg import` restore), while the current Tracking UI still uses `WindowsRegistryTracker` `.reg.json` export + `WindowsRegistryWatcher` for live watching and filtering. |
| Built-in emulator patterns (more systems) | ROMs | Partial | RetroArch (saves/states), Dolphin, PCSX2, DuckStation, and PPSSPP are seeded. Additional emulators (e.g., mGBA standalone, Snes9x, melonDS, Cemu, RPCS3, Ryujinx) can be added as built-in patterns. |
| ROM hash / CRC32 / MD5 header matching | ROMs | Missing | Optional ROM header / hash matching for automatic `viewerKey` assignment to Lua/Dart previewer plugins is not yet implemented. |
| Cloud sync / remote backup | Storage | Missing | Snapshots and blobs are currently local-only (share bundles and static web export are manual). |
| Native Git repo interoperability | Storage | By design | File Stalker uses its own SQLite + content-addressed `FSZ1` blob store (not `.git` packfiles); direct `git` clone/commit compatibility is not implemented. |
| Automated Figma-to-UI audit for newer dialogs | UI | Partial | Core screens were polished via Figma; newer dialogs (ROM save picker, registry value scanner, passive tracking toggle) were implemented directly in Flutter. |
| In-app Game Profile editor UI | Profiles | Missing | `profiles/game_profiles.json` is loaded and applied automatically on Steam game add, and can be edited as JSON on disk, but there is no dedicated in-app editor screen yet. |
