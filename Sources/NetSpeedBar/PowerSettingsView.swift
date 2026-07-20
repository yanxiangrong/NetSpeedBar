import AppKit

final class PowerSettingsView: NSView {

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

    private static let intervalOptions: [(label: String, value: Double)] = [
        ("0.5s", 0.5), ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("5s", 5.0), ("10s", 10.0), ("30s", 30.0),
    ]

    private var availableFonts: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        loadSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFromSettings), name: .settingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        showCheckbox = NSButton(checkboxWithTitle: L("Show Battery Power in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        // 无电池提示（台式机）
        noBatteryLabel = NSTextField(wrappingLabelWithString: L("No battery detected on this Mac. The battery power component will stay hidden."))
        noBatteryLabel.isEditable = false
        noBatteryLabel.textColor = .systemOrange
        noBatteryLabel.preferredMaxLayoutWidth = 360
        stack.addArrangedSubview(noBatteryLabel)

        // 功率来源：电池 / 充电器 / 整机
        let metricRow = makeRow(L("Power Source:"))
        metricSegment = NSSegmentedControl(labels: [L("Battery"), L("Adapter"), L("System")], trackingMode: .selectOne, target: self, action: #selector(metricChanged))
        metricRow.addArrangedSubview(metricSegment)
        stack.addArrangedSubview(metricRow)

        // 电量行样式：电池图标 或 百分比数字（二选一）
        let styleRow = makeRow(L("Charge Display:"))
        percentStyleSegment = NSSegmentedControl(labels: [L("Battery Icon"), L("Percentage")], trackingMode: .selectOne, target: self, action: #selector(percentStyleChanged))
        styleRow.addArrangedSubview(percentStyleSegment)
        stack.addArrangedSubview(styleRow)

        // 电池图标外观
        terminalCheckbox = NSButton(checkboxWithTitle: L("Show positive terminal"), target: self, action: #selector(terminalChanged))
        stack.addArrangedSubview(terminalCheckbox)

        roundedCheckbox = NSButton(checkboxWithTitle: L("Rounded corners"), target: self, action: #selector(roundedChanged))
        stack.addArrangedSubview(roundedCheckbox)

        // 右边缘样式：直角 / 斜切
        let edgeRow = makeRow(L("Battery Edge:"))
        edgeStyleSegment = NSSegmentedControl(labels: [L("Straight"), L("Slanted")], trackingMode: .selectOne, target: self, action: #selector(edgeStyleChanged))
        edgeRow.addArrangedSubview(edgeStyleSegment)
        stack.addArrangedSubview(edgeRow)

        // 充电图标样式
        let chargingIconRow = makeRow(L("Charging Icon:"))
        chargingIconSegment = NSSegmentedControl(
            labels: ["⚡ " + L("Bolt"), "⚡ " + L("Bolt H"), L("Plug Side"), L("Plug Front"), L("None")],
            trackingMode: .selectOne, target: self, action: #selector(chargingIconChanged))
        chargingIconRow.addArrangedSubview(chargingIconSegment)
        stack.addArrangedSubview(chargingIconRow)

        colorLowCheckbox = NSButton(checkboxWithTitle: L("Turn red when battery is low"), target: self, action: #selector(colorLowChanged))
        stack.addArrangedSubview(colorLowCheckbox)

        let layoutRow = makeRow(L("Layout:"))
        layoutSegment = NSSegmentedControl(labels: [L("Vertical"), L("Horizontal")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        // Update Interval
        let intervalRow = makeRow(L("Update Interval:"))
        intervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for interval in Self.intervalOptions {
            intervalPopup.addItem(withTitle: interval.label)
        }
        intervalPopup.target = self
        intervalPopup.action = #selector(intervalChanged)
        intervalRow.addArrangedSubview(intervalPopup)
        stack.addArrangedSubview(intervalRow)

        // Font
        let fontRow = makeRow(L("Font:"))
        fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)

        availableFonts = []
        fontPopup.addItem(withTitle: "System Monospace")
        let manager = NSFontManager.shared
        let monoFonts = (manager.availableFontNames(with: .fixedPitchFontMask) ?? []).sorted()
        var uniqueFamilies: [String] = []
        for fontName in monoFonts {
            if let font = NSFont(name: fontName, size: 12) {
                let family = font.familyName ?? fontName
                if !uniqueFamilies.contains(family) {
                    uniqueFamilies.append(family)
                }
            }
        }
        for family in uniqueFamilies {
            fontPopup.addItem(withTitle: family)
            availableFonts.append(family)
        }

        fontPopup.target = self
        fontPopup.action = #selector(fontChanged)
        fontRow.addArrangedSubview(fontPopup)

        let sizeLabel = makeLabel(L("Size:"))
        fontRow.addArrangedSubview(sizeLabel)
        sizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for size in Settings.fontSizeOptions { sizePopup.addItem(withTitle: "\(size)") }
        sizePopup.target = self
        sizePopup.action = #selector(sizeChanged)
        fontRow.addArrangedSubview(sizePopup)
        stack.addArrangedSubview(fontRow)

        let precisionRow = makeRow(L("Decimals:"))
        decimalsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for d in Settings.decimalsOptions { decimalsPopup.addItem(withTitle: decimalsOptionLabel(d)) }
        decimalsPopup.target = self
        decimalsPopup.action = #selector(decimalsChanged)
        precisionRow.addArrangedSubview(decimalsPopup)
        precisionRow.addArrangedSubview(makeLabel(L("Int Digits:")))
        intDigitsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for n in Settings.intDigitsOptions { intDigitsPopup.addItem(withTitle: "\(n)") }
        intDigitsPopup.target = self
        intDigitsPopup.action = #selector(intDigitsChanged)
        precisionRow.addArrangedSubview(intDigitsPopup)
        precisionRow.addArrangedSubview(makeLabel(L("Unit Size:")))
        unitSizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        unitSizePopup.addItem(withTitle: L("Same"))
        for size in Settings.fontSizeOptions { unitSizePopup.addItem(withTitle: "\(size)") }
        unitSizePopup.target = self
        unitSizePopup.action = #selector(unitSizeChanged)
        precisionRow.addArrangedSubview(unitSizePopup)
        stack.addArrangedSubview(precisionRow)

        let desc = NSTextField(wrappingLabelWithString: L("Shows battery power in watts (↑ charging / ↓ discharging) over the charge percentage. Power is averaged over recent samples to reduce jitter."))
        desc.isEditable = false
        desc.textColor = .secondaryLabelColor
        desc.preferredMaxLayoutWidth = 360
        stack.addArrangedSubview(desc)

        let restoreButton = NSButton(title: L("Restore Defaults"), target: self, action: #selector(restoreDefaults))
        restoreButton.bezelStyle = .rounded
        stack.addArrangedSubview(restoreButton)
    }

    private func makeRow(_ labelText: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        let label = makeLabel(labelText)
        row.addArrangedSubview(label)
        return row
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        return label
    }

    private func loadSettings() {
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

        let intervalIdx = Self.intervalOptions.firstIndex(where: { $0.value == s.powerUpdateInterval }) ?? 3
        intervalPopup.selectItem(at: intervalIdx)

        if let name = s.powerFontName, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }

        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.powerFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.powerDecimals) ?? 1)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.powerIntDigits) ?? 0)
        if s.powerUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.powerUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }

        updateEnabled()
    }

    private func updateEnabled() {
        let hasBattery = PowerMonitor.hasBattery
        noBatteryLabel.isHidden = hasBattery
        showCheckbox.isEnabled = hasBattery

        let enabled = hasBattery && showCheckbox.state == .on
        metricSegment.isEnabled = enabled
        percentStyleSegment.isEnabled = enabled
        let batteryIconEnabled = enabled && Settings.shared.powerPercentStyle == .batteryIcon
        terminalCheckbox.isEnabled = batteryIconEnabled
        roundedCheckbox.isEnabled = batteryIconEnabled
        edgeStyleSegment.isEnabled = batteryIconEnabled
        colorLowCheckbox.isEnabled = batteryIconEnabled
        chargingIconSegment.isEnabled = batteryIconEnabled
        layoutSegment.isEnabled = enabled
        intervalPopup.isEnabled = enabled
        fontPopup.isEnabled = enabled
        sizePopup.isEnabled = enabled
        decimalsPopup.isEnabled = enabled
        intDigitsPopup.isEnabled = enabled
        unitSizePopup.isEnabled = enabled
    }

    @objc private func showChanged() {
        Settings.shared.showPower = showCheckbox.state == .on
        updateEnabled()
    }

    @objc private func metricChanged() {
        Settings.shared.powerMetric = PowerMetric(rawValue: metricSegment.selectedSegment) ?? .battery
    }

    @objc private func percentStyleChanged() {
        Settings.shared.powerPercentStyle = PowerPercentStyle(rawValue: percentStyleSegment.selectedSegment) ?? .batteryIcon
        updateEnabled()
    }

    @objc private func terminalChanged() {
        Settings.shared.batteryShowTerminal = terminalCheckbox.state == .on
    }

    @objc private func roundedChanged() {
        Settings.shared.batteryRoundedCorners = roundedCheckbox.state == .on
    }

    @objc private func edgeStyleChanged() {
        Settings.shared.batteryEdgeStyle = BatteryEdgeStyle(rawValue: edgeStyleSegment.selectedSegment) ?? .straight
    }

    @objc private func chargingIconChanged() {
        Settings.shared.chargingIconStyle = ChargingIconStyle(rawValue: chargingIconSegment.selectedSegment) ?? .bolt
        updateEnabled()
    }

    @objc private func colorLowChanged() {
        Settings.shared.batteryColorWhenLow = colorLowCheckbox.state == .on
    }

    @objc private func layoutChanged() {
        Settings.shared.powerLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
    }

    @objc private func intervalChanged() {
        let idx = intervalPopup.indexOfSelectedItem
        Settings.shared.powerUpdateInterval = Self.intervalOptions[idx].value
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        if idx == 0 {
            Settings.shared.powerFontName = nil
        } else {
            Settings.shared.powerFontName = availableFonts[idx - 1]
        }
    }

    @objc private func sizeChanged() {
        Settings.shared.powerFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }

    @objc private func decimalsChanged() {
        Settings.shared.powerDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
    }
    @objc private func intDigitsChanged() {
        Settings.shared.powerIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.powerUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }

    @objc private func restoreDefaults() {
        Settings.shared.restorePowerDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
