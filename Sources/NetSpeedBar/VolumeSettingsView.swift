import AppKit

final class VolumeSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var valueStyleSegment: NSSegmentedControl!
    private var showIconCheckbox: NSButton!
    private var iconScalePopup: NSPopUpButton!
    private var layoutSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var noDeviceLabel: NSTextField!
    private var availableFonts: [String] = []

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
        // 显示开关 + 硬件能力
        showCheckbox = makeCheckbox(L("Show Volume in Menu Bar"), target: self, action: #selector(showChanged))
        noDeviceLabel = makeNote(L("No audio output device detected."))
        noDeviceLabel.textColor = .systemOrange
        addSection(title: L("General"), rows: [showCheckbox, noDeviceLabel])

        // 内容样式
        valueStyleSegment = makeSegmented(
            [L("Percent"), L("Bar"), L("Icon Only")],
            target: self,
            action: #selector(styleChanged)
        )
        showIconCheckbox = makeCheckbox(L("Show speaker icon"), target: self, action: #selector(iconChanged))
        iconScalePopup = makePopup(target: self, action: #selector(iconScaleChanged))
        for opt in Settings.iconScaleOptions { iconScalePopup.addItem(withTitle: opt.label) }
        let note = makeNote(L("Volume updates instantly via system listeners."))

        addSection(title: L("Content"), rows: [
            makeRow(L("Value:"), control: valueStyleSegment),
            showIconCheckbox,
            makeRow(L("Icon Size:"), control: iconScalePopup),
            note,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Icon + Value stacked"), L("Side by side")],
            target: self,
            action: #selector(layoutChanged)
        )
        addSection(title: L("Layout"), rows: [
            makeRow(L("Layout:"), control: layoutSegment),
        ])

        // 字体与精度
        let font = makeFontRow(
            target: self,
            fontAction: #selector(fontChanged),
            sizeAction: #selector(sizeChanged)
        )
        fontPopup = font.fontPopup
        sizePopup = font.sizePopup
        availableFonts = font.availableFonts

        let precision = makePrecisionRow(
            target: self,
            decimalsAction: #selector(decimalsChanged),
            intDigitsAction: #selector(intDigitsChanged),
            unitSizeAction: #selector(unitSizeChanged)
        )
        decimalsPopup = precision.decimalsPopup
        intDigitsPopup = precision.intDigitsPopup
        unitSizePopup = precision.unitSizePopup

        addSection(title: L("Appearance"), rows: [font.row, precision.row])

        // 刷新间隔
        let interval = makeIntervalRow(target: self, action: #selector(intervalChanged))
        intervalPopup = interval.popup
        addSection(title: L("Update Interval:"), rows: [interval.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showVolume ? .on : .off
        valueStyleSegment.selectedSegment = s.volumeValueStyle.rawValue
        showIconCheckbox.state = s.volumeShowIcon ? .on : .off
        layoutSegment.selectedSegment = s.volumeLayoutStyle == .vertical ? 0 : 1

        selectFont(fontPopup, name: s.volumeFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.volumeFontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.volumeDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.volumeIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.volumeUnitFontSize
        )
        let scaleIdx = Settings.iconScaleOptions.firstIndex(where: { abs($0.value - s.volumeIconScale) < 0.01 }) ?? 2
        iconScalePopup.selectItem(at: scaleIdx)
        selectInterval(intervalPopup, value: s.volumeUpdateInterval)

        updateEnabled()
    }

    override func updatePreview() {
        guard Settings.shared.showVolume else {
            setPreviewMessage(L("Not available"))
            return
        }
        let ctx = ComponentRenderer.VolumeContext(sample: PreviewSamples.volume)
        setPreviewImage(ComponentRenderer.renderVolume(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let hasDevice = VolumeMonitor.hasOutputDevice
        noDeviceLabel.isHidden = hasDevice
        showCheckbox.isEnabled = hasDevice

        let on = hasDevice && showCheckbox.state == .on
        let showIcon = on && showIconCheckbox.state == .on

        valueStyleSegment.isEnabled = on
        showIconCheckbox.isEnabled = on
        iconScalePopup.isEnabled = showIcon
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
        intervalPopup.isEnabled = on

        // 布局仅在显示百分比数值时有意义（进度条/仅图标模式固定排版）
        layoutSegment.isEnabled = showIcon && Settings.shared.volumeValueStyle == .percent
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showVolume = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func styleChanged() {
        Settings.shared.volumeValueStyle = VolumeValueStyle(rawValue: valueStyleSegment.selectedSegment) ?? .percent
        updateEnabled()
        updatePreview()
    }

    @objc private func iconChanged() {
        Settings.shared.volumeShowIcon = showIconCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func iconScaleChanged() {
        Settings.shared.volumeIconScale = Settings.iconScaleOptions[iconScalePopup.indexOfSelectedItem].value
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.volumeLayoutStyle = layoutSegment.selectedSegment == 0 ? .vertical : .horizontal
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.volumeFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.volumeFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.volumeDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        Settings.shared.volumeIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.volumeUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func intervalChanged() {
        Settings.shared.volumeUpdateInterval = Self.intervalOptions[intervalPopup.indexOfSelectedItem].value
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreVolumeDefaults()
        reloadFromSettings()
    }
}
