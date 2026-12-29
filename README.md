# NetSpeedBar

**English** | [简体中文](README.zh-CN.md)

[![CI](https://github.com/yanxiangrong/NetSpeedBar/actions/workflows/ci.yml/badge.svg)](https://github.com/yanxiangrong/NetSpeedBar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/yanxiangrong/NetSpeedBar)](https://github.com/yanxiangrong/NetSpeedBar/releases)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A lightweight, native macOS menu bar monitor and utility written in Swift and AppKit — zero third-party Swift dependencies, low overhead, and modular menu bar widgets with live previews.

![NetSpeedBar Menu Bar Preview](docs/images/menubar-preview.png)

## Screenshots

### Component Gallery

![Component Gallery](docs/images/components-showcase.png)

### Settings Window

| General (Dark Mode) | Audio Visualizer (Dark Mode) |
| :---: | :---: |
| ![General Settings](docs/images/settings-general.png) | ![Audio Visualizer Settings](docs/images/settings-audio-visualizer.png) |

| Battery & Power (Dark Mode) | Network Speed (Light Mode) |
| :---: | :---: |
| ![Battery Settings](docs/images/settings-power.png) | ![Network Settings Light](docs/images/settings-network-light.png) |

## Features

NetSpeedBar provides **10 customizable menu bar components** that can be displayed **combined in one item** or **separated into individual menu bar items** with drag-to-reorder positioning:

| Component | Description |
| --- | --- |
| **Network Speed** | Real-time upload/download throughput, single- or two-line layout, activity blink indicators (arrow, hollow/solid dot, custom symbol), configurable font, precision, and refresh interval. |
| **CPU Usage** | Per-core activity grid or percentage readout with fill or gradient coloring. |
| **Battery / Power** | Battery percentage, charging/discharging/adapter/system wattage via IOKit, low-power/low-battery highlights, and multiple charging icon styles, positions, and subtle animations. |
| **Clock** | Customizable date & time display with 12/24-hour mode, AM/PM, weekday, date, seconds, flashing separator, or custom `DateFormatter` format string. |
| **Wi-Fi** | Signal strength as bars, percentage, or dBm with multiple icon styles (arcs, filled fan, corner dot). Dropdown menu shows link details and supports scanning/connecting to nearby networks. |
| **Volume** | Output volume as percentage or bar with output-device-aware SF Symbol icons, mute state, and quick device switching from the dropdown menu. |
| **Proxy Speed** | Real-time proxy traffic monitor via the **mihomo (Clash)** RESTful API (e.g., Clash Verge Rev, Mihomo Party), supporting both **Unix Socket** and **HTTP/TCP** modes, plus connection count, memory, and core version in the dropdown. |
| **Input Source (IME)** | Displays the active keyboard/input method using the system icon or compact custom abbreviations with quick switching. |
| **Audio Visualizer** | *(macOS 14.2+)* Real-time system audio visualization powered by **Core Audio Process Tap** — no virtual audio driver needed. Supports Spectrum (Bars), Mirror Spectrum, Waveform, and Minimal styles, FFT bands (16/24/32), auto gain control, color modes, and 30/60 FPS. |
| **Now Playing** | Current track title, album artwork (with collapse/placeholder fallback), progress bar, and smooth scrolling title via `mediaremote-adapter`. Includes an optional local **Desktop Lyrics Protocol v2** WebSocket server (`ws://127.0.0.1:<port>/lyrics`) with per-word karaoke highlighting. |

Additional capabilities:
- **Live Settings Previews:** Every tab includes a real-time preview box inside a scrollable, resizable preferences window.
- **Global Layout Control:** Drag to reorder components, tune symbol/unit/component spacing, or adjust macOS system menu bar item spacing.
- **Bilingual UI:** English and Simplified Chinese (`Follow System`, `English`, `简体中文`).
- **Launch at Login:** Native `SMAppService` support.
- **Auto Updates:** Checks GitHub Releases and supports one-click in-app download, replacement, and restart.

## Requirements

- **macOS 13.0 (Ventura)** or later
- **macOS 14.2 (Sonoma)** or later for the **Audio Visualizer** (Core Audio Process Tap)
- **Swift 5.9+** (Xcode 15+ or Xcode Command Line Tools) if building from source

## Installation

### Option 1: Download Pre-built Release (Recommended)

1. Download the latest `NetSpeedBar-<version>-macOS.zip` (Universal Binary: `arm64` + `x86_64`) from the [Releases](https://github.com/yanxiangrong/NetSpeedBar/releases) page.
2. Unzip and move `NetSpeedBar.app` to `/Applications/`.
3. If the release build is ad-hoc signed, macOS Gatekeeper may warn on first launch. Remove the quarantine attribute with:
   ```bash
   xattr -dr com.apple.quarantine /Applications/NetSpeedBar.app
   ```
4. Launch **NetSpeedBar** from `/Applications/`.

### Option 2: Build from Source

```bash
git clone https://github.com/yanxiangrong/NetSpeedBar.git
cd NetSpeedBar

# Build release binary
swift build -c release

# Package into a runnable .app bundle (includes Vendor resources and ad-hoc signing)
./Scripts/package_app.sh .build/release/NetSpeedBar 1.2.1 dist

# Install to /Applications and launch
rm -rf /Applications/NetSpeedBar.app
cp -R dist/NetSpeedBar.app /Applications/
open /Applications/NetSpeedBar.app
```

> **Tip:** Replace `1.2.1` with the version you want stamped into `Info.plist`.

## Updating

- **In-app:** NetSpeedBar silently checks GitHub Releases shortly after launch and lets you update directly from the prompt (or manually from the menu).
- **From source:**
  ```bash
  git pull origin main
  swift build -c release
  ./Scripts/package_app.sh .build/release/NetSpeedBar dev dist
  pkill -x NetSpeedBar || true
  rm -rf /Applications/NetSpeedBar.app
  cp -R dist/NetSpeedBar.app /Applications/
  open /Applications/NetSpeedBar.app
  ```

## Permissions & Privacy

NetSpeedBar runs with **no telemetry** and **no external analytics**. Permissions are only requested when you use the corresponding feature:

| Permission | When Needed | Purpose |
| --- | --- | --- |
| **Location Services** | Opening the Wi-Fi dropdown / scanning networks | Required by macOS 13+ to read the current Wi-Fi SSID and scan nearby networks. Pure menu bar signal display does not require it. |
| **Audio Capture** | Enabling Audio Visualizer (macOS 14.2+) | Uses Core Audio Process Tap to compute FFT spectrum values locally in memory. No audio is recorded, saved, or transmitted. |

Outbound network connections are strictly limited to:
- Checking `https://api.github.com/repos/yanxiangrong/NetSpeedBar/releases/latest` for updates.
- Connecting to your configured Proxy controller endpoint (if Proxy Speed is enabled).

## Advanced Configuration

### Proxy Speed (mihomo / Clash)

NetSpeedBar connects directly to a local or remote mihomo (Clash) RESTful controller:
- **Unix Socket mode (default):** e.g. `/tmp/verge/verge-mihomo.sock` (no secret required; works out of the box with Clash Verge Rev).
- **HTTP (TCP) mode:** e.g. `http://127.0.0.1:9090` with an optional Bearer secret.

> **Note:** In HTTP mode, any configured secret is stored in macOS `UserDefaults`. Prefer Unix Socket mode for local setups.

See [docs/design/proxy-speed.md](docs/design/proxy-speed.md) for architecture details.

### Desktop Lyrics Protocol v2 (WebSocket)

The **Now Playing** component includes an optional, disabled-by-default loopback WebSocket server:
- Endpoint: `ws://127.0.0.1:<port>/lyrics` (default port `27699`, configurable `1024–65535`, loopback only).
- Supports structured v2 timeline JSON (`type: "lyrics"`, `version: 2`, optional per-word `words` timing), `clear`, `ping`, and `getState`.
- Pushes `state` updates on connection, track changes, play/pause transitions, and seeks (`> 2s`).

See [docs/design/lyrics-websocket.md](docs/design/lyrics-websocket.md) for the full protocol specification.

## Project Structure

```text
NetSpeedBar/
├── Package.swift                 # SwiftPM manifest (zero external Swift packages)
├── Info.plist                    # App bundle metadata & usage descriptions
├── Scripts/package_app.sh        # Builds .app bundle, copies Vendor assets, signs & zips
├── Vendor/mediaremote-adapter/   # Bundled MediaRemote adapter (BSD 3-Clause)
├── Sources/NetSpeedBar/
│   ├── *Monitor.swift            # System data monitors & observers
│   ├── *Formatter.swift          # Text/value formatters
│   ├── *SettingsView.swift       # Per-tab preferences views
│   ├── ComponentRenderer.swift   # Shared menu bar & preview renderer
│   ├── ComponentPreview.swift    # Static/sample previews for Settings
│   ├── StatusBarController.swift # Menu bar orchestration, timers & dropdown menus
│   ├── LyricsService.swift       # Desktop Lyrics Protocol v2 WebSocket server
│   ├── AudioTapManager.swift     # Core Audio Process Tap & ring buffer capture
│   ├── AudioFFTAnalyzer.swift    # Accelerate vDSP FFT analysis
│   ├── Updater.swift             # GitHub Release update checker & installer
│   ├── Settings.swift            # UserDefaults-backed preferences & defaults
│   └── L10n.swift                # English & Simplified Chinese localization
└── docs/                         # Component design docs & architecture notes
```

## Documentation

Browse [docs/README.md](docs/README.md) for component design documents, protocol specs, and performance notes.

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## Security

Please report security issues privately as described in [SECURITY.md](SECURITY.md).

## Acknowledgements

- [`mediaremote-adapter`](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg (BSD 3-Clause) — enables Now Playing metadata and controls on modern macOS versions. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

Released under the [MIT License](LICENSE).
