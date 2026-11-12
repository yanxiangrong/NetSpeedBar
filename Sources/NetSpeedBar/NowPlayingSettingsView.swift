import AppKit

final class NowPlayingSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var hideWhenIdleCheckbox: NSButton!
    private var showArtworkCheckbox: NSButton!
    private var showProgressCheckbox: NSButton!
    private var textWidthSlider: NSSlider!
    private var textWidthValueLabel: NSTextField!
    private var alignPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var availableFonts: [String] = []
    private var supportedLabel: NSTextField!
    private var leftTimePopup: NSPopUpButton!
    private var rightTimePopup: NSPopUpButton!
    private var progressRowSegment: NSSegmentedControl!
    private var progressLayoutSegment: NSSegmentedControl!
    private var progressColorPopup: NSPopUpButton!
    private var progressColorWell: NSColorWell!
    private var progressColorRow: NSStackView!
    private var overflowPopup: NSPopUpButton!
    private var artworkFallbackPopup: NSPopUpButton!
    private var artworkFallbackRow: NSStackView!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        reloadFromSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setup() {
        showCheckbox = makeCheckbox(L("Show Now Playing in Menu Bar"), target: self, action: #selector(showChanged))
        supportedLabel = makeNotice()
        addSection(title: L("General"), rows: [showCheckbox, supportedLabel])

        hideWhenIdleCheckbox = makeCheckbox(L("Hide when nothing is playing"), target: self, action: #selector(hideWhenIdleChanged))
        showArtworkCheckbox = makeCheckbox(L("Show album artwork"), target: self, action: #selector(showArtworkChanged))
        let artworkFallback = makeOptionRow(
            L("No Artwork:"),
            items: [L("Default Image"), L("Hide Slot")],
            target: self,
            action: #selector(artworkFallbackChanged)
        )
        artworkFallbackPopup = artworkFallback.popup
        artworkFallbackRow = artworkFallback.row
        showProgressCheckbox = makeCheckbox(L("Show progress bar"), target: self, action: #selector(showProgressChanged))
        let note = makeNote(L("Reads the system Now Playing status (Apple Music, Spotify, etc.). Play/pause, previous, and next controls are available in the menu."))

        textWidthSlider = NSSlider(value: 84, minValue: 30, maxValue: 400, target: self, action: #selector(textWidthChanged))
        textWidthSlider.isContinuous = true
        textWidthSlider.translatesAutoresizingMaskIntoConstraints = false
        textWidthSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        textWidthValueLabel = makeLabel("84 px")
        let widthRow = makeRow(L("Text Width:"), control: textWidthSlider)
        widthRow.addArrangedSubview(textWidthValueLabel)

        let align = makeOptionRow(
            L("Text Align:"),
            items: [L("Left"), L("Center"), L("Right"), L("Justified")],
            target: self,
            action: #selector(alignChanged)
        )
        alignPopup = align.popup

        let timeItems = [L("Elapsed"), L("Duration"), L("Remaining"), L("Do Not Show")]
        let leftTime = makeOptionRow(L("Left Time:"), items: timeItems, target: self, action: #selector(leftTimeChanged))
        leftTimePopup = leftTime.popup
        let rightTime = makeOptionRow(L("Right Time:"), items: timeItems, target: self, action: #selector(rightTimeChanged))
        rightTimePopup = rightTime.popup

        progressRowSegment = makeSegmented([L("At Bottom"), L("At Top")], target: self, action: #selector(progressRowChanged))
        progressLayoutSegment = makeSegmented([L("Time Beside Bar"), L("Time Above Bar")], target: self, action: #selector(progressLayoutChanged))

        progressColorPopup = makeOptionRow(
            L("Progress Bar Color:"),
            items: [L("Theme Accent"), L("Custom"), L("White")],
            target: self,
            action: #selector(progressColorChanged)
        ).popup
        progressColorWell = NSColorWell()
        progressColorWell.color = NSColor(hex: Settings.shared.nowPlayingProgressCustomColor) ?? .controlAccentColor
        progressColorWell.target = self
        progressColorWell.action = #selector(progressColorWellChanged)
        progressColorWell.translatesAutoresizingMaskIntoConstraints = false
        progressColorWell.widthAnchor.constraint(equalToConstant: 60).isActive = true
        progressColorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        progressColorRow = makeRow(L("Color:"), control: progressColorWell)
        progressColorRow.isHidden = true

        let overflow = makeOptionRow(
            L("Long Title:"),
            items: [L("Ellipsis"), L("Scrolling")],
            target: self,
            action: #selector(overflowChanged)
        )
        overflowPopup = overflow.popup

        addSection(title: L("Content"), rows: [
            hideWhenIdleCheckbox,
            showArtworkCheckbox,
            artworkFallbackRow,
            showProgressCheckbox,
            leftTime.row,
            rightTime.row,
            makeRow(L("Progress Bar Row:"), control: progressRowSegment),
            makeRow(L("Progress Layout:"), control: progressLayoutSegment),
            progressColorPopup,
            progressColorRow,
            overflow.row,
            widthRow,
            align.row,
            note,
        ])

        let font = makeFontRow(
            target: self,
            fontAction: #selector(fontChanged),
            sizeAction: #selector(sizeChanged)
        )
        fontPopup = font.fontPopup
        sizePopup = font.sizePopup
        availableFonts = font.availableFonts
        addSection(title: L("Appearance"), rows: [font.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    private func makeNotice() -> NSTextField {
        let label = makeLabel(NowPlayingMonitor.isSupported
            ? L("Reads now-playing info from apps that register with the system.")
            : L("Now Playing helper unavailable."))
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 11)
        return label
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showNowPlaying ? .on : .off
        hideWhenIdleCheckbox.state = s.nowPlayingHideWhenIdle ? .on : .off
        showArtworkCheckbox.state = s.nowPlayingShowArtwork ? .on : .off
        artworkFallbackPopup.selectItem(at: s.nowPlayingArtworkFallback.rawValue)
        artworkFallbackRow.isHidden = !s.nowPlayingShowArtwork
        showProgressCheckbox.state = s.nowPlayingShowProgress ? .on : .off

        textWidthSlider.doubleValue = Double(s.nowPlayingTextWidth)
        textWidthValueLabel.stringValue = "\(Int(s.nowPlayingTextWidth)) px"
        alignPopup.selectItem(at: s.nowPlayingTextAlign.rawValue)

        leftTimePopup.selectItem(at: s.nowPlayingLeftTime.rawValue)
        rightTimePopup.selectItem(at: s.nowPlayingRightTime.rawValue)
        progressRowSegment.selectedSegment = s.nowPlayingProgressPos.rawValue
        progressLayoutSegment.selectedSegment = s.nowPlayingProgressLayout.rawValue
        progressColorPopup.selectItem(at: s.nowPlayingProgressColor.rawValue)
        progressColorWell.color = NSColor(hex: s.nowPlayingProgressCustomColor) ?? .controlAccentColor
        progressColorRow.isHidden = s.nowPlayingProgressColor != .custom
        overflowPopup.selectItem(at: s.nowPlayingOverflow.rawValue)

        selectFont(fontPopup, name: s.nowPlayingFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.nowPlayingFontSize)

        let on = s.showNowPlaying
        supportedLabel.isHidden = false
        updateEnabled(on: on)
    }

    private func updateEnabled(on: Bool) {
        hideWhenIdleCheckbox.isEnabled = on
        showArtworkCheckbox.isEnabled = on
        artworkFallbackPopup.isEnabled = on && Settings.shared.nowPlayingShowArtwork
        showProgressCheckbox.isEnabled = on
        leftTimePopup.isEnabled = on
        rightTimePopup.isEnabled = on
        progressRowSegment.isEnabled = on
        progressLayoutSegment.isEnabled = on
        progressColorPopup.isEnabled = on
        progressColorWell.isEnabled = on && Settings.shared.nowPlayingProgressColor == .custom
        overflowPopup.isEnabled = on
        textWidthSlider.isEnabled = on
        alignPopup.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
    }

    override func updatePreview() {
        guard Settings.shared.showNowPlaying else {
            setPreviewMessage(L("Not available"))
            return
        }
        let ctx = ComponentRenderer.NowPlayingContext(sample: PreviewSamples.nowPlaying)
        let (image, _) = ComponentRenderer.renderNowPlaying(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight)
        setPreviewImage(image)
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showNowPlaying = showCheckbox.state == .on
        updateEnabled(on: showCheckbox.state == .on)
        updatePreview()
    }

    @objc private func hideWhenIdleChanged() {
        Settings.shared.nowPlayingHideWhenIdle = hideWhenIdleCheckbox.state == .on
    }

    @objc private func showArtworkChanged() {
        Settings.shared.nowPlayingShowArtwork = showArtworkCheckbox.state == .on
        artworkFallbackRow.isHidden = showArtworkCheckbox.state != .on
        artworkFallbackPopup.isEnabled = showArtworkCheckbox.state == .on
        updatePreview()
    }

    @objc private func artworkFallbackChanged() {
        Settings.shared.nowPlayingArtworkFallback = NowPlayingArtworkFallback(rawValue: artworkFallbackPopup.indexOfSelectedItem) ?? .placeholder
        updatePreview()
    }

    @objc private func showProgressChanged() {
        Settings.shared.nowPlayingShowProgress = showProgressCheckbox.state == .on
        updatePreview()
    }

    @objc private func leftTimeChanged() {
        Settings.shared.nowPlayingLeftTime = NowPlayingTimeMode(rawValue: leftTimePopup.indexOfSelectedItem) ?? .hidden
        updatePreview()
    }

    @objc private func rightTimeChanged() {
        Settings.shared.nowPlayingRightTime = NowPlayingTimeMode(rawValue: rightTimePopup.indexOfSelectedItem) ?? .hidden
        updatePreview()
    }

    @objc private func progressRowChanged() {
        Settings.shared.nowPlayingProgressPos = NowPlayingProgressPos(rawValue: progressRowSegment.selectedSegment) ?? .bottom
        updatePreview()
    }

    @objc private func progressLayoutChanged() {
        Settings.shared.nowPlayingProgressLayout = NowPlayingProgressLayout(rawValue: progressLayoutSegment.selectedSegment) ?? .beside
        updatePreview()
    }

    @objc private func progressColorChanged() {
        Settings.shared.nowPlayingProgressColor = NowPlayingProgressColor(rawValue: progressColorPopup.indexOfSelectedItem) ?? .accent
        progressColorRow.isHidden = Settings.shared.nowPlayingProgressColor != .custom
        updateEnabled(on: showCheckbox.state == .on)
        updatePreview()
    }

    @objc private func progressColorWellChanged() {
        Settings.shared.nowPlayingProgressCustomColor = progressColorWell.color.hexString
        updatePreview()
    }

    @objc private func overflowChanged() {
        Settings.shared.nowPlayingOverflow = NowPlayingOverflow(rawValue: overflowPopup.indexOfSelectedItem) ?? .ellipsis
        updatePreview()
    }

    @objc private func textWidthChanged() {
        let w = CGFloat(textWidthSlider.doubleValue)
        Settings.shared.nowPlayingTextWidth = w
        textWidthValueLabel.stringValue = "\(Int(w)) px"
        updatePreview()
    }

    @objc private func alignChanged() {
        Settings.shared.nowPlayingTextAlign = NowPlayingTextAlign(rawValue: alignPopup.indexOfSelectedItem) ?? .left
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.nowPlayingFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.nowPlayingFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreNowPlayingDefaults()
        reloadFromSettings()
    }
}