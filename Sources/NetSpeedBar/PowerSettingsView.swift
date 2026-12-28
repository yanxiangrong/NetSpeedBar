import AppKit

final class PowerSettingsView: SettingsFormView {

    private enum PreviewState: Int, CaseIterable {
        case charging = 0
        case fastCharge = 1
        case pluggedIdle = 2
        case discharging = 3

        var isCharging: Bool {
            self == .charging || self == .fastCharge
        }
    }

    private static let chargingStyleItems: [(style: ChargingIconStyle, label: String)] = [
        (.bolt,       "⚡ Bolt"),
        (.boltH,      "⚡ Bolt H"),
        (.doubleBolt, "⚡⚡ Double Bolt"),
        (.chevrons,   "▸▸ Chevrons"),
        (.magSafe,    "MagSafe"),
        (.usbc,       "USB-C"),
        (.plug,       "Plug Side"),
        (.plugFront,  "Plug Front"),
        (.plus,       "+ Plus"),
        (.dot,        "● Dot"),
        (.ring,       "◎ Ring"),
        (.none,       "None"),
    ]

    private static let chargingPositionItems: [(position: ChargingIconPosition, label: String)] = [
        (.trailing,        "Trailing"),
        (.leading,         "Leading"),
        (.overlay,         "Inside Battery"),
        (.replaceTerminal, "Replace Terminal"),
        (.frameOnly,       "Frame Only"),
    ]

    private var previewStateSegment: NSSegmentedControl!
    private var showCheckbox: NSButton!
    private var metricSegment: NSSegmentedControl!
    private var percentStyleSegment: NSSegmentedControl!
    private var terminalCheckbox: NSButton!
    private var roundedCheckbox: NSButton!
    private var edgeStyleSegment: NSSegmentedControl!
    private var chargingIconPopup: NSPopUpButton!
    private var chargingPositionPopup: NSPopUpButton!
    private var chargingAnimSegment: NSSegmentedControl!
    private var dualStateCheckbox: NSButton!
    private var powerScaleCheckbox: NSButton!
    private var colorChargingCheckbox: NSButton!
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
    private var previewState: PreviewState = .charging
    private var previewAnimPhase: Int = 0
    private var previewAnimTimer: Timer?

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

    deinit {
        previewAnimTimer?.invalidate()
        previewAnimTimer = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePreviewAnimTimer()
    }

    // MARK: - Setup

    private func setup() {
        // 预览状态切换（便于即时查看充电/快充/满电插电/放电效果）
        previewStateSegment = makeSegmented(
            [L("Charging"), L("Fast Charge"), L("Plugged"), L("Discharging")],
            target: self,
            action: #selector(previewStateChanged)
        )
        previewStateSegment.selectedSegment = previewState.rawValue
        formStack.addArrangedSubview(makeRow(L("Preview State:"), control: previewStateSegment))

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
        colorLowCheckbox = makeCheckbox(L("Turn red when battery is low"), target: self, action: #selector(colorLowChanged))
        colorChargingCheckbox = makeCheckbox(L("Turn green while charging"), target: self, action: #selector(colorChargingChanged))
        let note = makeNote(L("Shows battery power in watts (↑ charging / ↓ discharging) over the charge percentage. Power is averaged over recent samples to reduce jitter."))

        addSection(title: L("Content"), rows: [
            makeRow(L("Power Source:"), control: metricSegment),
            makeRow(L("Charge Display:"), control: percentStyleSegment),
            terminalCheckbox,
            roundedCheckbox,
            makeRow(L("Battery Edge:"), control: edgeStyleSegment),
            colorLowCheckbox,
            colorChargingCheckbox,
            note,
        ])

        // 充电图标与动效
        let styleRow = makeOptionRow(
            L("Icon Style:"),
            items: Self.chargingStyleItems.map { L($0.label) },
            target: self,
            action: #selector(chargingIconChanged)
        )
        chargingIconPopup = styleRow.popup

        let posRow = makeOptionRow(
            L("Icon Position:"),
            items: Self.chargingPositionItems.map { L($0.label) },
            target: self,
            action: #selector(chargingPositionChanged)
        )
        chargingPositionPopup = posRow.popup

        chargingAnimSegment = makeSegmented(
            [L("None"), L("Shimmer"), L("Flow")],
            target: self,
            action: #selector(chargingAnimChanged)
        )
        dualStateCheckbox = makeCheckbox(L("Show plug when plugged in & idle"), target: self, action: #selector(dualStateChanged))
        powerScaleCheckbox = makeCheckbox(L("Scale icon by charging power"), target: self, action: #selector(powerScaleChanged))
        let chargingNote = makeNote(L("Power scaling shows slimmer/single icons below 10W and double/triple icons at 45W+. Animations run only while actively charging."))

        addSection(title: L("Charging Icon"), rows: [
            styleRow.row,
            posRow.row,
            makeRow(L("Animation:"), control: chargingAnimSegment),
            dualStateCheckbox,
            powerScaleCheckbox,
            chargingNote,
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
        colorChargingCheckbox.state = s.batteryColorWhenCharging ? .on : .off
        if let styleIdx = Self.chargingStyleItems.firstIndex(where: { $0.style == s.chargingIconStyle }) {
            chargingIconPopup.selectItem(at: styleIdx)
        }
        if let posIdx = Self.chargingPositionItems.firstIndex(where: { $0.position == s.chargingIconPosition }) {
            chargingPositionPopup.selectItem(at: posIdx)
        }
        chargingAnimSegment.selectedSegment = s.chargingAnimationStyle.rawValue
        dualStateCheckbox.state = s.chargingDualState ? .on : .off
        powerScaleCheckbox.state = s.chargingPowerScale ? .on : .off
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
        updatePreviewAnimTimer()
    }

    private func previewContext() -> ComponentRenderer.PowerContext {
        switch previewState {
        case .charging:
            return ComponentRenderer.PowerContext(
                watts: 32.4, percentage: 64, charging: true, adapterConnected: true,
                lowPowerMode: false, chargingAnimPhase: previewAnimPhase
            )
        case .fastCharge:
            return ComponentRenderer.PowerContext(
                watts: 65.0, percentage: 48, charging: true, adapterConnected: true,
                lowPowerMode: false, chargingAnimPhase: previewAnimPhase
            )
        case .pluggedIdle:
            return ComponentRenderer.PowerContext(
                watts: 0.0, percentage: 100, charging: false, adapterConnected: true,
                lowPowerMode: false, chargingAnimPhase: 0
            )
        case .discharging:
            return ComponentRenderer.PowerContext(
                watts: 12.3, percentage: 78, charging: false, adapterConnected: false,
                lowPowerMode: false, chargingAnimPhase: 0
            )
        }
    }

    override func updatePreview() {
        setPreviewImage(ComponentRenderer.renderPower(ctx: previewContext(), menuBarHeight: PreviewLayout.menuBarHeight).image)
    }

    private func updatePreviewAnimTimer() {
        let shouldAnimate = window != nil
            && previewState.isCharging
            && Settings.shared.powerPercentStyle == .batteryIcon
            && Settings.shared.chargingAnimationStyle != .none

        if shouldAnimate {
            if previewAnimTimer == nil {
                let t = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.previewAnimPhase = (self.previewAnimPhase + 1) % 12
                    self.updatePreview()
                }
                RunLoop.main.add(t, forMode: .common)
                previewAnimTimer = t
            }
        } else {
            previewAnimTimer?.invalidate()
            previewAnimTimer = nil
            previewAnimPhase = 0
        }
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
        let isFrameOnly = Settings.shared.chargingIconPosition == .frameOnly
        let hasIconStyle = Settings.shared.chargingIconStyle != .none
        terminalCheckbox.isEnabled = batteryIconEnabled
        roundedCheckbox.isEnabled = batteryIconEnabled
        edgeStyleSegment.isEnabled = batteryIconEnabled
        colorLowCheckbox.isEnabled = batteryIconEnabled
        colorChargingCheckbox.isEnabled = batteryIconEnabled
        chargingPositionPopup.isEnabled = batteryIconEnabled
        chargingIconPopup.isEnabled = batteryIconEnabled && !isFrameOnly
        chargingAnimSegment.isEnabled = batteryIconEnabled
        dualStateCheckbox.isEnabled = batteryIconEnabled && !isFrameOnly && hasIconStyle
        powerScaleCheckbox.isEnabled = batteryIconEnabled && !isFrameOnly && hasIconStyle
    }

    // MARK: - Actions

    @objc private func previewStateChanged() {
        previewState = PreviewState(rawValue: previewStateSegment.selectedSegment) ?? .charging
        updatePreviewAnimTimer()
        updatePreview()
    }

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
        let idx = chargingIconPopup.indexOfSelectedItem
        if idx >= 0 && idx < Self.chargingStyleItems.count {
            Settings.shared.chargingIconStyle = Self.chargingStyleItems[idx].style
        }
        updateEnabled()
        updatePreview()
    }

    @objc private func chargingPositionChanged() {
        let idx = chargingPositionPopup.indexOfSelectedItem
        if idx >= 0 && idx < Self.chargingPositionItems.count {
            Settings.shared.chargingIconPosition = Self.chargingPositionItems[idx].position
        }
        updateEnabled()
        updatePreview()
    }

    @objc private func chargingAnimChanged() {
        Settings.shared.chargingAnimationStyle = ChargingAnimationStyle(rawValue: chargingAnimSegment.selectedSegment) ?? .none
        updatePreviewAnimTimer()
        updatePreview()
    }

    @objc private func dualStateChanged() {
        Settings.shared.chargingDualState = dualStateCheckbox.state == .on
        updatePreview()
    }

    @objc private func powerScaleChanged() {
        Settings.shared.chargingPowerScale = powerScaleCheckbox.state == .on
        updatePreview()
    }

    @objc private func colorChargingChanged() {
        Settings.shared.batteryColorWhenCharging = colorChargingCheckbox.state == .on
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
