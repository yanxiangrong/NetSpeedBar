import AppKit

final class PowerSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var metricSegment: NSSegmentedControl!
    private var percentStyleSegment: NSSegmentedControl!
    private var terminalCheckbox: NSButton!
    private var roundedCheckbox: NSButton!
    private var edgeStyleSegment: NSSegmentedControl!
    private var chargingIconSegment: NSSegmentedControl!
    private var colorLowCheckbox: NSButton!
    private var layoutSegment: NSSegmentedControl!
    private var intervalPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var noBatteryLabel: NSTextField!
    private var availableFonts: [String] = []

    /// 功率采样较慢，刷新间隔选项比其他组件更长
    private static let powerIntervalOptions: [(label: String, value: Double)] = [
        ("0.5s", 0.5), ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("5s", 5.0), ("10s", 10.0), ("30s", 30.0),
    ]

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
        showCheckbox = makeCheckbox(L("Show Battery Power in Menu Bar"), target: self, action: #selector(showChanged))
        noBatteryLabel = makeNote(L("No battery detected on this Mac. The battery power component will stay hidden."))
        noBatteryLabel.textColor = .systemOrange
        addSection(title: L("General"), rows: [showCheckbox, noBatteryLabel])

        // 内容样式
        metricSegment = makeSegmented(
            [L("Battery"), L("Adapter"), L("System")],
            target: self,
            action: #selector(metricChanged)
        )
        percentStyleSegment = makeSegmented(
            [L("Battery Icon"), L("Percentage")],
            target: self,
            action: #selector(percentStyleChanged)
        )
        terminalCheckbox = makeCheckbox(L("Show positive terminal"), target: self, action: #selector(terminalChanged))
        roundedCheckbox = makeCheckbox(L("Rounded corners"), target: self, action: #selector(roundedChanged))
        edgeStyleSegment = makeSegmented(
            [L("Straight"), L("Slanted")],
            target: self,
            action: #selector(edgeStyleChanged)
        )
        chargingIconSegment = makeSegmented(
            ["⚡ " + L("Bolt"), "⚡ " + L("Bolt H"), L("Plug Side"), L("Plug Front"), L("None")],
            target: self,
            action: #selector(chargingIconChanged)
        )
        colorLowCheckbox = makeCheckbox(L("Turn red when battery is low"), target: self, action: #selector(colorLowChanged))
        let note = makeNote(L("Shows battery power in watts (↑ charging / ↓ discharging) over the charge percentage. Power is averaged over recent samples to reduce jitter."))

        addSection(title: L("Content"), rows: [
            makeRow(L("Power Source:"), control: metricSegment),
            makeRow(L("Charge Display:"), control: percentStyleSegment),
            terminalCheckbox,
            roundedCheckbox,
            makeRow(L("Battery Edge:"), control: edgeStyleSegment),
            makeRow(L("Charging Icon:"), control: chargingIconSegment),
            colorLowCheckbox,
            note,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Vertical"), L("Horizontal")],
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
        let interval = makeOptionRow(
            L("Update Interval:"),
            items: Self.powerIntervalOptions.map { $0.label },
            target: self,
            action: #selector(intervalChanged)
        )
        intervalPopup = interval.popup
        addSection(title: L("Update Interval:"), rows: [interval.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showPower ? .on : .off
        metricSegment.selectedSegment = s.powerMetric.rawValue
        percentStyleSegment.selectedSegment = s.powerPercentStyle.rawValue
        terminalCheckbox.state = s.batteryShowTerminal ? .on : .off
        roundedCheckbox.state = s.batteryRoundedCorners ? .on : .off
        edgeStyleSegment.selectedSegment = s.batteryEdgeStyle.rawValue
        colorLowCheckbox.state = s.batteryColorWhenLow ? .on : .off
        chargingIconSegment.selectedSegment = s.chargingIconStyle.rawValue
        layoutSegment.selectedSegment = s.powerLayoutStyle.rawValue

        let intervalIdx = Self.powerIntervalOptions.firstIndex(where: { $0.value == s.powerUpdateInterval }) ?? 3
        intervalPopup.selectItem(at: intervalIdx)

        selectFont(fontPopup, name: s.powerFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.powerFontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.powerDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.powerIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.powerUnitFontSize
        )

        updateEnabled()
    }

    override func updatePreview() {
        let s = Settings.shared
        guard s.showPower else {
            setPreviewMessage(L("Not available"))
            return
        }
        setPreviewImage(ComponentRenderer.renderPower(ctx: PreviewSamples.power, menuBarHeight: PreviewLayout.menuBarHeight).image)
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let hasBattery = PowerMonitor.hasBattery
        noBatteryLabel.isHidden = hasBattery
        showCheckbox.isEnabled = hasBattery

        let enabled = hasBattery && showCheckbox.state == .on
        metricSegment.isEnabled = enabled
        percentStyleSegment.isEnabled = enabled
        layoutSegment.isEnabled = enabled
        intervalPopup.isEnabled = enabled
        fontPopup.isEnabled = enabled
        sizePopup.isEnabled = enabled
        decimalsPopup.isEnabled = enabled
        intDigitsPopup.isEnabled = enabled
        unitSizePopup.isEnabled = enabled

        // 电池图标相关选项仅在选择"电池图标"显示方式时可用
        let batteryIconEnabled = enabled && Settings.shared.powerPercentStyle == .batteryIcon
        terminalCheckbox.isEnabled = batteryIconEnabled
        roundedCheckbox.isEnabled = batteryIconEnabled
        edgeStyleSegment.isEnabled = batteryIconEnabled
        colorLowCheckbox.isEnabled = batteryIconEnabled
        chargingIconSegment.isEnabled = batteryIconEnabled
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showPower = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func metricChanged() {
        Settings.shared.powerMetric = PowerMetric(rawValue: metricSegment.selectedSegment) ?? .battery
        updatePreview()
    }

    @objc private func percentStyleChanged() {
        Settings.shared.powerPercentStyle = PowerPercentStyle(rawValue: percentStyleSegment.selectedSegment) ?? .batteryIcon
        updateEnabled()
        updatePreview()
    }

    @objc private func terminalChanged() {
        Settings.shared.batteryShowTerminal = terminalCheckbox.state == .on
        updatePreview()
    }

    @objc private func roundedChanged() {
        Settings.shared.batteryRoundedCorners = roundedCheckbox.state == .on
        updatePreview()
    }

    @objc private func edgeStyleChanged() {
        Settings.shared.batteryEdgeStyle = BatteryEdgeStyle(rawValue: edgeStyleSegment.selectedSegment) ?? .straight
        updatePreview()
    }

    @objc private func chargingIconChanged() {
        Settings.shared.chargingIconStyle = ChargingIconStyle(rawValue: chargingIconSegment.selectedSegment) ?? .bolt
        updateEnabled()
        updatePreview()
    }

    @objc private func colorLowChanged() {
        Settings.shared.batteryColorWhenLow = colorLowCheckbox.state == .on
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.powerLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
        updatePreview()
    }

    @objc private func intervalChanged() {
        Settings.shared.powerUpdateInterval = Self.powerIntervalOptions[intervalPopup.indexOfSelectedItem].value
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.powerFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.powerFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.powerDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        Settings.shared.powerIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.powerUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restorePowerDefaults()
        reloadFromSettings()
    }
}
