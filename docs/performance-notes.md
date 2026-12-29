# Performance & Energy Notes

NetSpeedBar runs continuously in the macOS menu bar, so minimizing idle CPU usage and preventing unnecessary redraws are core engineering priorities. This note summarizes the main optimization strategies used in the codebase.

## 1. Avoid Lazy `NSImage` Double Rasterization

AppKit's `NSImage(size:flipped:drawingHandler:)` draws lazily. Inside `NSStatusItem`, the same `drawingHandler` can be evaluated multiple times per frame (for layer backing and menu bar replicant snapshots). Rendering components into concrete bitmap images avoids repeated CPU rasterization on every Core Animation transaction.

## 2. Separate High-Frequency Animations from Static Text

High-frequency visual updates should not force the entire combined menu bar image to re-render:
- **Audio Visualizer:** Uses a dedicated `CALayer`-based `SpectrumView` rather than re-rasterizing unrelated widgets at 30/60 FPS, and pauses/decays when audio is silent.
- **Network Blink Indicators:** Rendered via an overlay (`NetworkBlinkOverlayView`) and only updated when active symbol states actually change.
- **Now Playing Marquee & Karaoke Lyrics:** Uses GPU-backed `CALayer` / `CAShapeLayer` masks in `NowPlayingMarqueeView` so scrolling and per-word highlights avoid full text re-rasterization, and stops the 30 FPS timer once a lyric line finishes highlighting.

## 3. Event-Driven System Queries

Avoid spawning subprocesses or polling hardware APIs faster than each component requires:
- Low Power Mode uses `ProcessInfo.processInfo.isLowPowerModeEnabled` and `NSProcessInfoPowerStateDidChange` instead of executing `/usr/bin/pmset -g`.
- Power source state changes listen to IOKit power source notifications.
- Audio device queries and Core Audio Process Tap setup execute off the main thread to prevent UI freezes during Bluetooth device transitions.
- Sampling intervals sync to active component refresh rates rather than oversampling when animations are idle.

## 4. Keep Render Hot Paths Lightweight

- Cache resolved fonts and per-component images when inputs are unchanged.
- Only assign `statusItem.button?.title` when it actually changes to avoid triggering `NSStatusItem` Auto Layout recalculations.
