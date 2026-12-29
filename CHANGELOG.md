# Changelog

All notable changes to NetSpeedBar are documented in this file.

## [Unreleased]

### Added
- **Desktop Lyrics Protocol v2 (WebSocket):** Replaced legacy v1 LRC/plain-text handling with structured v2 JSON timelines supporting optional per-word (`words`) karaoke timing, track matching with staging, `clear`/`ping`/`getState` commands, and `state` event pushes.
- **Scrollable & resizable settings window:** Added vertical scrolling and minimum bounds to prevent tall settings pages from overflowing smaller displays.
- **Open-source documentation & community files:** Added MIT `LICENSE`, `THIRD_PARTY_NOTICES.md`, `CONTRIBUTING.md`, `SECURITY.md`, bilingual READMEs (`README.md` / `README.zh-CN.md`), organized design docs under `docs/design/`, GitHub Issue/PR templates, and a CI build workflow.

### Changed
- Reorganized architecture and component design documents into `docs/design/` and removed local debugging investigation logs.

## [1.2.1]

### Fixed
- Tinted SF Symbol icons properly in dark/non-template mode for the Volume component.
- Optimized volume device icons/states, Wi-Fi state distinction (disconnected vs. off), power usage metrics, and settings previews.
- Added artwork fallback option for missing album cover in Now Playing.
- Moved CoreAudio tap and volume queries off the main thread to prevent UI freezes on Bluetooth device connect.
- Aligned audio visualizer baseline and removed side padding.

## [1.2.0]

### Added
- Native Audio Visualizer using Core Audio Process Tap (macOS 14.2+), FFT spectrum/mirror/waveform/minimal styles, and auto gain control.
- Extracted `ComponentRenderer` and unified settings form views and live previews.
- Added `plugFront` charging icon style and IOKit power source notifications.

### Improved
- Synced sampling interval to active component refresh rates when blinking is disabled.

## [1.1.0]

### Added
- Wi-Fi, Volume, Proxy Speed (mihomo/Clash API), Clock, and Input Source (IME) components.
- English and Simplified Chinese localization (`L10n`).
- Menu bar item position persistence via `autosaveName`.
- System menu bar item spacing configuration.
- Charging icon style options and adapter-connected detection.
- Automated universal macOS release workflow via GitHub Actions.

### Fixed
- Corrected system power sign convention and net draw calculation for battery telemetry.
- Fixed status item spacing persistence to the `currentHost` global domain.

## [1.0.0]

### Added
- Initial release with dual-line network speed display, dot blink indicators, CPU usage monitor, and settings window.
