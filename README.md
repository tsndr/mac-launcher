<div align="center">
  <img src="docs/assets/app-icon.png" alt="Mac Launcher App Icon" width="112" height="112">
  <h1>Mac Launcher</h1>
  <p>
    <strong>A fast, lightweight Liquid Glass application launcher for macOS 26.</strong><br>
    Built natively with Swift 6, AppKit, and SwiftUI. Zero third-party dependencies, zero telemetry.
  </p>

  <p>
    <a href="https://tsndr.github.io/mac-launcher/"><strong>Website &amp; Interactive Demo</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#features">Features</a>
    &nbsp;&middot;&nbsp;
    <a href="#installation">Installation</a>
    &nbsp;&middot;&nbsp;
    <a href="#keyboard-shortcuts">Shortcuts</a>
    &nbsp;&middot;&nbsp;
    <a href="#architecture">Architecture</a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-26.0%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="macOS 26.0+">
    <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0">
    <img src="https://img.shields.io/badge/Arch-arm64%20%7C%20x86__64-1E293B?style=flat-square" alt="Universal Binary arm64 and x86_64">
    <img src="https://img.shields.io/badge/Dependencies-Zero-10B981?style=flat-square" alt="Zero Dependencies">
    <img src="https://img.shields.io/badge/License-MIT-22C55E?style=flat-square" alt="MIT License">
  </p>
</div>

<br>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-hero-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshot-hero-light.png">
    <img src="docs/assets/screenshot-hero-dark.png" alt="Mac Launcher floating Liquid Glass search panel" width="880">
  </picture>
</p>

---

## Features

- **Native Liquid Glass UI**: Floating borderless, non-activating `NSPanel` rendered with `NSGlassEffectView` that appears centered on your active display and floats cleanly over full-screen apps and Spaces.
- **Multi-Tier Fuzzy & Acronym Search**: Ranks exact matches, prefixes, acronyms (`vsc` -> Visual Studio Code, `am` -> Activity Monitor), word-start prefixes, substrings, and fuzzy subsequences with camelCase splitting, diacritic folding, and bold matched-character highlights.
- **Adaptive Frecency Ranking**: Learns which apps you launch and which query prefixes you type for them, using a 14-day exponential decay half-life stored locally in JSON.
- **Live FSEvents Indexing**: Watches your application directories in real time (150ms debounce) and indexes Xcode bundled utilities (such as Simulator and Instruments) while filtering out `LSBackgroundOnly` daemons and Cryptex duplicates.
- **Prewarmed Retina Icon Cache**: Renders crisp `@2x` icons asynchronously so results appear without frame drops.
- **Menu Bar Popover & Stealth Mode**: Runs as a Dock-free accessory app (`LSUIElement`) with custom global shortcut recording, native `SMAppService` Launch at Login, manual reindex, usage history reset, and optional hidden menu bar icon mode.
- **Built-in Verified Updates**: Automatically checks GitHub Releases on launch, daily in the background, and at most once per hour when the menu bar popover is opened. Downloads are verified with SHA-256, Apple Developer ID Team ID pinning, sealed `Info.plist` metadata checks, and Gatekeeper notarization checks before replacing and relaunching. Disabled automatically for local builds and Homebrew Cask installations (which update via `brew upgrade`).
- **Zero Dependencies & Private by Design**: Links only Apple system frameworks (`AppKit`, `SwiftUI`, `Carbon`, `CoreServices`, `CryptoKit`, `Security`, `ServiceManagement`). No analytics, no telemetry.

---

## How Search & Ranking Work

<p align="center">
  <img src="docs/assets/screenshot-acronym.png" alt="Mac Launcher acronym search for am matching Activity Monitor, Audio MIDI Setup, and Automator" width="760">
</p>

1. **Match Tiers**: Candidates are scored across five ordered tiers (Exact -> Prefix -> Acronym / Word-Start Prefix -> Contiguous Substring -> Fuzzy Subsequence), searching both localized display names and bundle metadata (`CFBundleDisplayName`, `CFBundleName`, and bundle filename).
2. **Frecency & Query Affinity**: Launching an app records both an overall usage score and affinity for the exact query plus prefixes up to 4 characters. Scores decay exponentially with a 14-day half-life and expired records prune automatically.
3. **Duplicate Disambiguation**: If multiple matching applications share the same display name, Mac Launcher automatically shows each app's parent folder subtitle.

---

## Menu Bar & Settings

<p align="center">
  <img src="docs/assets/screenshot-settings.png" alt="Mac Launcher menu bar settings popover" width="660">
</p>

Click the magnifying glass icon in the macOS menu bar to open the settings popover:

- **Shortcut**: Record any global shortcut combining Command, Option, or Control (or any Function key), with conflict detection and one-click reset to `⌥Space`.
- **Launch at Login**: Toggles registration via `SMAppService.mainApp`.
- **Hide Menu Bar Icon**: Removes the status item for a minimal menu bar. Reopen Mac Launcher from `/Applications` or Finder to restore the icon and open settings.
- **Indexed Apps**: Displays the live count of indexed apps with a manual **Reindex** button.
- **Usage Ranking**: Clears all local frecency and query-affinity data with two-step confirmation.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| <kbd>⌥Space</kbd> | Toggle Mac Launcher globally (customizable) |
| <kbd>↑</kbd> / <kbd>↓</kbd> | Move selection up or down (wraps around) |
| <kbd>↩</kbd> | Launch the selected application |
| <kbd>⌘↩</kbd> | Reveal the selected application in Finder |
| <kbd>⌘</kbd> + Click | Reveal the clicked application in Finder |
| <kbd>⎋</kbd> | Dismiss the launcher |

---

## Indexed Locations

Mac Launcher scans the following directories (up to 2 levels deep, deduplicating symlinks and Cryptex mounts):

- `/Applications`
- `/System/Applications`
- `/System/Volumes/Preboot/Cryptexes/App/System/Applications`
- `/System/Library/CoreServices/Applications`
- `~/Applications`
- Bundled Xcode utilities inside `Xcode.app/Contents/Applications` and `Xcode.app/Contents/Developer/Applications`

---

## Installation

### Requirements

- **macOS 26.0** or later (Apple Silicon or Intel)
- **Xcode** (command-line tools configured)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)

### Build & Install to `/Applications`

```bash
git clone https://github.com/tsndr/mac-launcher.git
cd mac-launcher
make install
```

`make install` generates the Xcode project, compiles a universal (`arm64` + `x86_64`) Release build, verifies the code signature, copies `MacLauncher.app` to `/Applications`, and registers it with Launch Services.

### Makefile Commands

| Command | Description |
| :--- | :--- |
| `make project` | Generate `MacLauncher.xcodeproj` using XcodeGen |
| `make build` | Build the Debug configuration |
| `make release` | Build the universal (`arm64` + `x86_64`) Release configuration |
| `make package` | Build local ad-hoc universal DMG and `update.json` |
| `make run` | Build Debug and launch `MacLauncher.app` |
| `make test` | Run the unit test suite (`MacLauncherTests`) |
| `make test-release` | Run release pipeline contract tests |
| `make install` | Build Release and install to `/Applications/MacLauncher.app` |
| `make uninstall` | Remove `/Applications/MacLauncher.app` |
| `make clean` | Remove `build/` artifacts and generated `.xcodeproj` |

---

## Architecture

```text
MacLauncher/
├── App/
│   ├── MacLauncherApp.swift         # Accessory app entry point (NSApplication)
│   └── AppDelegate.swift            # Lifecycle, status item, popover & panel wiring
├── Core/
│   ├── Indexing/
│   │   ├── AppScanner.swift         # App discovery, plist parsing & deduplication
│   │   ├── DirectoryWatcher.swift   # Debounced FSEvents stream wrapper
│   │   └── AppIndexCoordinator.swift# Async background scanning & catalog state
│   ├── Models/
│   │   └── AppEntry.swift           # Pre-tokenized app model & camelCase tokenizer
│   └── Search/
│       ├── SearchEngine.swift       # 5-tier scorer & highlight range calculation
│       └── FrecencyStore.swift      # Thread-safe 14-day half-life usage persistence
├── Platform/
│   ├── HotKeyManager.swift          # Carbon RegisterEventHotKey global shortcuts
│   ├── IconCache.swift              # Background-prewarmed Retina NSCache
│   ├── LaunchAtLoginManager.swift   # SMAppService.mainApp integration
│   └── SettingsStore.swift          # Observable UserDefaults backing store
└── UI/
    ├── LauncherPanel.swift          # Borderless non-activating Liquid Glass NSPanel
    ├── LauncherView.swift           # SwiftUI search bar, result rows & footer hints
    ├── LauncherSearchField.swift    # NSTextField bridge with keyboard navigation
    ├── LauncherViewModel.swift      # Observable launcher state & dynamic sizing
    ├── SettingsView.swift           # Menu bar popover interface
    └── HotKeyRecorderView.swift     # Interactive shortcut capture control
```

### Privacy & Local Storage

Mac Launcher collects no analytics or telemetry. Its only network requests are TLS 1.2+ update checks against `github.com/tsndr/mac-launcher/releases/` and GitHub's release-asset hosts in official Developer ID signed builds (disabled for local builds and Homebrew Cask installations). All local data stays on your Mac:

- **Preferences**: Stored in `UserDefaults` (`com.tsndr.MacLauncher`).
- **Usage & Frecency History**: Stored in `~/Library/Application Support/MacLauncher/usage.json` and can be wiped at any time via **Usage Ranking -> Reset History**.

---

## License

Mac Launcher is released under the [MIT License](LICENSE).
