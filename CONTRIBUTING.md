# Contributing to NetSpeedBar

Thank you for considering contributing to NetSpeedBar! Every bug report, documentation improvement, translation fix, and pull request is welcome.

## Prerequisites

- macOS 13.0 or later (macOS 14.2+ recommended if testing the Audio Visualizer)
- Swift 5.9+ (Xcode 15+ or Xcode Command Line Tools)

## Development Setup

```bash
git clone https://github.com/yanxiangrong/NetSpeedBar.git
cd NetSpeedBar

# Build debug binary
swift build

# Build release binary
swift build -c release

# Package a runnable .app bundle into dist/
./Scripts/package_app.sh .build/release/NetSpeedBar dev dist
open dist/NetSpeedBar.app
```

## Project Conventions

- **Zero external Swift dependencies:** Rely on Apple system frameworks (`AppKit`, `IOKit`, `CoreWLAN`, `CoreAudio`, `Accelerate`, `Network`, `ServiceManagement`, etc.).
- **Bilingual UI strings:** Wrap all user-facing strings in `L("...")` and add the corresponding Simplified Chinese translation in `Sources/NetSpeedBar/L10n.swift`.
- **Performance & power:** Avoid unconditional high-frequency timers or spawning subprocesses on the main thread. Prefer event-driven APIs (e.g. IOKit notifications, `ProcessInfo.isLowPowerModeEnabled`) and cache rendered assets when content has not changed.
- **Privacy & security:** Never commit tokens, API keys, local machine paths, personal emails, or real Wi-Fi SSIDs/IPs. Use placeholder values (e.g. `127.0.0.1`, `192.168.1.42`).
- **Component architecture:**
  - `*Monitor.swift` — data collection and system observers
  - `*Formatter.swift` — formatting helpers
  - `*SettingsView.swift` — per-tab settings panel inheriting from `SettingsFormView`
  - `ComponentRenderer.swift` / `ComponentPreview.swift` — shared menu bar and preview rendering

## Pull Request Checklist

1. Keep pull requests focused and concise.
2. Verify `swift build` completes without errors (and `swift build -c release` for larger changes).
3. Include screenshots or short screen recordings for visual/UI changes.
4. Update `L10n.swift` for any new user-facing text.
5. Update relevant documentation (`README.md`, `README.zh-CN.md`, or `docs/`) when behavior or configuration changes.
6. Confirm no secrets, personal emails, or local debug files are included in your diff.

## Reporting Bugs & Requesting Features

Please use the GitHub Issue templates so reports contain enough context to reproduce and fix quickly.
