# Preview Display Anomaly Investigation

Investigation date: 2026-12-28
Scope: Settings window preview box, `ComponentPreview`, `ComponentRenderer`, and per-tab `*SettingsView.swift` implementations (after refactor `dbcb232` and current uncommitted `makeBitmapImage` changes).

## Summary

Multiple concrete bugs explain abnormal preview display across the settings window:

1. **Preview box is placed at the top of every settings page** instead of above "Restore Defaults".
2. **Preview box has no width/height constraints and collapses** (cutting off images and hiding the `"Not available"` / `"不可用"` message).
3. **Wide previews have no horizontal constraints or downscaling**, risking overflow/clipping.
4. **Template tinting (`isTemplate`) is missing** on horizontal network speed and combined previews.
5. **Audio Visualizer preview has mismatched height (`28` vs `NSStatusBar.system.thickness`)** and reads `previewArea.bounds.width == 0` during `init`.
6. Minor preview fidelity issues in Now Playing (random scroll offset), Power (no charging sample), and General combined preview (missing `audioVisualizer`).

---

## Detailed Findings

### 1. [High] Preview box appears at the very top of every tab
- **File**: `Sources/NetSpeedBar/SettingsFormView.swift`
  - `setupLayout()` (lines 92–96) adds `previewBox` into `formStack` first (index 0).
  - `addSection(title:content:)` (line 199) calls `formStack.addArrangedSubview(container)` instead of `addBeforePreview(container)`.
  - `addRestoreButton(action:)` (lines 108–113) calls `addBeforePreview(button)` and then immediately calls `formStack.addArrangedSubview(button)`, which moves the button back to the end (making the first call redundant).
- **Result**: Every section added by subclasses is appended *below* `previewBox`, putting the preview above the General checkbox instead of at the bottom (`... → Preview → Restore Defaults`, as documented at line 9).

### 2. [High] Preview box collapses horizontally and vertically
- **File**: `Sources/NetSpeedBar/SettingsFormView.swift`
  - `static let previewHeight: CGFloat = 40` (line 30) is **unused**.
  - `formStack.alignment = .leading` (line 80) and `previewBox` (lines 92–96) has **no width constraint** and `previewArea` has **no minimum height constraint**.
  - `setPreviewImage(_:)` (lines 409–422) adds `imageView` with `centerX`, `centerY`, `top >= 6`, `bottom <= -6`, and **no `leading`/`trailing` constraints**. With no width constraint on `previewBox`, `previewArea` has no horizontal constraint from its content and shrinks to near-zero/title width.
  - `setPreviewMessage(_:)` (lines 425–435) adds `label` with **only `centerX` and `centerY`** (no `top`/`bottom`/`leading`/`trailing`). When a component is disabled or `separateComponents` is enabled, `previewArea` collapses to `0 × 0`, clipping/hiding `"Not available"` / `"不可用"`.
- **Result**: Small/missing preview boxes and invisible fallback messages across all tabs.

### 3. [Medium] Wide preview images can overflow or break layout
- **File**: `Sources/NetSpeedBar/SettingsFormView.swift` (line 413)
- `imageView.imageScaling = .scaleNone` with no `leading`/`trailing` constraints means once `previewBox` is constrained to full form width (`620 - 40 = 580pt`), a wide combined preview (all components enabled) or large Now Playing preview can clip or conflict with Auto Layout.
- **Recommended fix**: Use `.scaleProportionallyDown`, `imageAlignment = .alignCenter`, lower horizontal compression resistance (`.defaultLow`), and add `leading >= previewArea.leading + 8` / `trailing <= previewArea.trailing - 8`.

### 4. [Medium] Missing `isTemplate` on horizontal network and combined previews
- **File**: `Sources/NetSpeedBar/ComponentRenderer.swift` (line 226)
  - `renderSegmentsImage` (used by `renderNetworkHorizontal`) calls `makeBitmapImage(...)` without `isTemplate: true` (default is `false`), unlike `renderNetworkVertical` (line 277).
  - `StatusBarController` overrides `netImage.isTemplate = true` for the menu bar, but `NetworkSettingsView.updatePreview()` and `ComponentPreview.image(for: "network")` do not.
- **File**: `Sources/NetSpeedBar/ComponentPreview.swift` (lines 201–228)
  - `ComponentPreview.combined()` returns a lazy `NSImage(size:flipped:false)` without tracking or setting `isTemplate = allTemplate` (unlike `StatusBarController.renderCombined()`).
  - Because `makeBitmapImage` draws `NSColor.controlTextColor` using `NSApp?.effectiveAppearance` at render time, non-template images won't re-tint if appearance differs or changes.

### 5. [Medium] Audio Visualizer preview sizing mismatch
- **File**: `Sources/NetSpeedBar/AudioVisualizerSettingsView.swift` (lines 108–123, 179–192)
- `updatePreviewConfiguration()` calls `previewSpectrumView.configure(width: actualW, height: 28, ...)`, while `SpectrumView.intrinsicContentSize` (`Sources/NetSpeedBar/SpectrumView.swift`, lines 65–67) returns `height: NSStatusBar.system.thickness` (~22pt).
- `waveformLayer.frame` is therefore `28pt` tall inside a `~22pt` view, while `SpectrumView.update()` uses `bounds.height`.
- During `init`/`setup`, `previewArea.bounds.width` is `0`, so width calculation falls back to `240` instead of the real container width.
- The preview box shrinks/grows dynamically with the width slider instead of spanning the full form width.

### 6. [Low] Preview fidelity / edge cases
- **Now Playing scroll offset**: `ComponentRenderer.renderNowPlaying` (`Sources/NetSpeedBar/ComponentRenderer.swift`, line 1598) uses `CFAbsoluteTimeGetCurrent()` to compute scroll offset. In the static settings preview, long titles in Scroll mode freeze at an arbitrary mid-scroll position (appearing cut off on the left).
- **Power preview sample**: `PreviewSamples.power` (`Sources/NetSpeedBar/ComponentPreview.swift`, lines 41–47) sets `charging: false, adapterConnected: false, lowPowerMode: false`, so toggling `Charging Icon` or `Turn red when battery is low` produces no visible change in the preview.
- **Missing Audio Visualizer in General combined preview**: `ComponentPreview.image(for:)` (`Sources/NetSpeedBar/ComponentPreview.swift`, lines 141–195) has no `"audioVisualizer"` case even though `"audioVisualizer"` is part of `Settings.componentOrder`.
- **Comment mismatch in uncommitted `makeBitmapImage`**: `Sources/NetSpeedBar/ComponentRenderer.swift` lines 39–53 document BGRA premultiplied format, while the code uses `CGImageAlphaInfo.premultipliedLast.rawValue` (RGBA).

### 7. [Bonus / Unrelated to preview] Missing label on Now Playing progress color row
- **File**: `Sources/NetSpeedBar/NowPlayingSettingsView.swift` (lines 82–87, 115)
- `progressColorPopup` is added directly to `addSection`'s `rows` instead of the `NSStackView` returned by `makeOptionRow(...)`, dropping the `"Progress Bar Color:"` label and breaking left alignment.

---

## Proposed Fix Summary

1. **`SettingsFormView.swift`**:
   - Change `addSection(title:content:)` to call `addBeforePreview(container)`.
   - Remove redundant `addBeforePreview(button)` in `addRestoreButton(action:)`.
   - Constrain `previewBox.widthAnchor` to `formStack.widthAnchor - (pageInsets.left + pageInsets.right)` and `previewArea.heightAnchor >= Self.previewHeight`.
   - In `setPreviewImage(_:)`, add `leading >= +8` / `trailing <= -8`, set `imageScaling = .scaleProportionallyDown`, `imageAlignment = .alignCenter`, and lower horizontal compression resistance.
   - In `setPreviewMessage(_:)`, add `leading >= +8`, `trailing <= -8`, `top >= +6`, `bottom <= -6`.
2. **`AudioVisualizerSettingsView.swift`**:
   - Constrain `previewSpectrumView.heightAnchor` to match the `configure(height:)` value (or pass `PreviewLayout.menuBarHeight` consistently) and compute max width cleanly without relying on initial `bounds.width == 0`.
3. **`ComponentRenderer.swift`**:
   - Pass `isTemplate: true` in `renderSegmentsImage`.
   - Optionally accept a `isPreview` / `scrollOffset` parameter or keep static scroll offset `0` for previews.
   - Align `makeBitmapImage` comment/format (`byteOrder32Little | premultipliedFirst` if BGRA is intended, or update comment to RGBA).
4. **`ComponentPreview.swift`**:
   - Propagate `isTemplate = allTemplate` in `combined()` (and use `ComponentRenderer.makeBitmapImage`).
   - Optionally add `"audioVisualizer"` static preview sample if desired in General combined preview.
5. **Rebuild & reinstall `/Applications/NetSpeedBar.app`** after applying fixes so the running app reflects them (currently running PID 49819 built 2026-12-28 10:43).

## Verification Notes
- `swift build` currently succeeds with linker search path warnings only.
- Existing uncommitted changes in `AudioFFTAnalyzer.swift`, `ComponentRenderer.swift`, `PowerMonitor.swift`, `Settings.swift`, `StatusBarController.swift`, and `power-consumption-investigation.md` were left untouched during this investigation.
