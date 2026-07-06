import AppKit

final class CPUSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var displayModeSegment: NSSegmentedControl!
    private var layoutLabel: NSTextField!
    private var layoutSegment: NSSegmentedControl!
    private var colorStyleLabel: NSTextField!
    private var colorStyleSegment: NSSegmentedControl!
    private var gridRowsLabel: NSTextField!
    private var gridRowsPopup: NSPopUpButton!
    private var pWidthLabel: NSTextField!
    private var pWidthPopup: NSPopUpButton!
    private var eWidthLabel: NSTextField!
    private var eWidthPopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!

    private static let intervalOptions: [(label: String, value: Double)] = [
        ("0.25s", 0.25), ("0.5s", 0.5), ("0.75s", 0.75),
        ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("4s", 4.0), ("5s", 5.0),
        ("10s", 10.0), ("30s", 30.0),
        ("1 min", 60.0), ("2 min", 120.0), ("5 min", 300.0),
        ("10 min", 600.0), ("15 min", 900.0),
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

        showCheckbox = NSButton(checkboxWithTitle: L("Show CPU Usage in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        let modeRow = makeRow(L("Display Mode:"))
        displayModeSegment = NSSegmentedControl(labels: [L("Core Grid"), L("Percentage")], trackingMode: .selectOne, target: self, action: #selector(displayModeChanged))
        modeRow.addArrangedSubview(displayModeSegment)
        stack.addArrangedSubview(modeRow)

        let layoutRow = makeRow(L("Layout:"))
        layoutLabel = (layoutRow.arrangedSubviews.first as! NSTextField)
        layoutSegment = NSSegmentedControl(labels: [L("Vertical"), L("Horizontal")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        let colorRow = NSStackView()
        colorRow.orientation = .horizontal
        colorRow.spacing = 8
        colorRow.alignment = .centerY
        colorStyleLabel = NSTextField(labelWithString: L("Color Style:"))
        colorStyleLabel.isEditable = false
        colorStyleLabel.isBordered = false
        colorStyleLabel.backgroundColor = .clear
        colorRow.addArrangedSubview(colorStyleLabel)
        colorStyleSegment = NSSegmentedControl(labels: [L("Fill"), L("Color Gradient")], trackingMode: .selectOne, target: self, action: #selector(colorStyleChanged))
        colorRow.addArrangedSubview(colorStyleSegment)
        stack.addArrangedSubview(colorRow)

        let gridRowsRow = makeRow(L("Grid Rows:"))
        gridRowsLabel = (gridRowsRow.arrangedSubviews.first as! NSTextField)
        gridRowsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for n in 1...4 {
            gridRowsPopup.addItem(withTitle: "\(n)")
        }
        gridRowsPopup.target = self
        gridRowsPopup.action = #selector(gridRowsChanged)
        gridRowsRow.addArrangedSubview(gridRowsPopup)
        stack.addArrangedSubview(gridRowsRow)

        // 核心块宽度（像素）：大核心 / 小核心分别设置
        let widthRow = makeRow(L("P-Core Width:"))
        pWidthLabel = (widthRow.arrangedSubviews.first as! NSTextField)
        pWidthPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for w in Settings.coreWidthOptions { pWidthPopup.addItem(withTitle: "\(w)px") }
        pWidthPopup.target = self
        pWidthPopup.action = #selector(pWidthChanged)
        widthRow.addArrangedSubview(pWidthPopup)
        eWidthLabel = makeLabel(L("E-Core Width:"))
        widthRow.addArrangedSubview(eWidthLabel)
        eWidthPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for w in Settings.coreWidthOptions { eWidthPopup.addItem(withTitle: "\(w)px") }
        eWidthPopup.target = self
        eWidthPopup.action = #selector(eWidthChanged)
        widthRow.addArrangedSubview(eWidthPopup)
        stack.addArrangedSubview(widthRow)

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

        let desc = NSTextField(wrappingLabelWithString: L("Core Grid shows a small square for each CPU core. Percentage shows overall CPU utilization."))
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
        showCheckbox.state = s.showCPU ? .on : .off
        displayModeSegment.selectedSegment = s.cpuDisplayMode.rawValue
        layoutSegment.selectedSegment = s.cpuLayoutStyle.rawValue
        colorStyleSegment.selectedSegment = s.coreColorStyle.rawValue

        let rowIdx = max(0, min(s.coreGridRows - 1, 3))
        gridRowsPopup.selectItem(at: rowIdx)
        let pIdx = Settings.coreWidthOptions.firstIndex(of: s.cpuPCoreWidth) ?? 0
        pWidthPopup.selectItem(at: pIdx)
        let eIdx = Settings.coreWidthOptions.firstIndex(of: s.cpuECoreWidth) ?? 0
        eWidthPopup.selectItem(at: eIdx)

        let intervalIdx = Self.intervalOptions.firstIndex(where: { $0.value == s.cpuUpdateInterval }) ?? 5
        intervalPopup.selectItem(at: intervalIdx)

        if let name = s.cpuFontName, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }

        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.cpuFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.cpuDecimals) ?? 0)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.cpuIntDigits) ?? 0)
        if s.cpuUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.cpuUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }

        updateEnabled()
    }

    private func updateEnabled() {
        let enabled = showCheckbox.state == .on
        displayModeSegment.isEnabled = enabled
        intervalPopup.isEnabled = enabled
        fontPopup.isEnabled = enabled
        sizePopup.isEnabled = enabled
        decimalsPopup.isEnabled = enabled
        intDigitsPopup.isEnabled = enabled
        unitSizePopup.isEnabled = enabled
        let isCoreGrid = displayModeSegment.selectedSegment == CPUDisplayMode.coreGrid.rawValue
        colorStyleSegment.isEnabled = enabled && isCoreGrid
        colorStyleLabel.textColor = (enabled && isCoreGrid) ? .labelColor : .disabledControlTextColor
        gridRowsPopup.isEnabled = enabled && isCoreGrid
        gridRowsLabel.textColor = (enabled && isCoreGrid) ? .labelColor : .disabledControlTextColor
        pWidthPopup.isEnabled = enabled && isCoreGrid
        pWidthLabel.textColor = (enabled && isCoreGrid) ? .labelColor : .disabledControlTextColor
        // 小核心宽度仅在存在异构核心（P/E）时可用
        let hasE = CPUMonitor.hasHeterogeneousCores
        eWidthPopup.isEnabled = enabled && isCoreGrid && hasE
        eWidthLabel.textColor = (enabled && isCoreGrid && hasE) ? .labelColor : .disabledControlTextColor
        // 布局仅在百分比模式下有意义（Core Grid 忽略方向）
        layoutSegment.isEnabled = enabled && !isCoreGrid
        layoutLabel.textColor = (enabled && !isCoreGrid) ? .labelColor : .disabledControlTextColor
    }

    @objc private func showChanged() {
        Settings.shared.showCPU = showCheckbox.state == .on
        updateEnabled()
    }

    @objc private func displayModeChanged() {
        Settings.shared.cpuDisplayMode = CPUDisplayMode(rawValue: displayModeSegment.selectedSegment) ?? .coreGrid
        updateEnabled()
    }

    @objc private func colorStyleChanged() {
        Settings.shared.coreColorStyle = CoreColorStyle(rawValue: colorStyleSegment.selectedSegment) ?? .fill
    }

    @objc private func layoutChanged() {
        Settings.shared.cpuLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
    }

    @objc private func gridRowsChanged() {
        Settings.shared.coreGridRows = gridRowsPopup.indexOfSelectedItem + 1
    }
    @objc private func pWidthChanged() {
        Settings.shared.cpuPCoreWidth = Settings.coreWidthOptions[pWidthPopup.indexOfSelectedItem]
    }
    @objc private func eWidthChanged() {
        Settings.shared.cpuECoreWidth = Settings.coreWidthOptions[eWidthPopup.indexOfSelectedItem]
    }

    @objc private func intervalChanged() {
        let idx = intervalPopup.indexOfSelectedItem
        Settings.shared.cpuUpdateInterval = Self.intervalOptions[idx].value
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        if idx == 0 {
            Settings.shared.cpuFontName = nil
        } else {
            Settings.shared.cpuFontName = availableFonts[idx - 1]
        }
    }

    @objc private func sizeChanged() {
        Settings.shared.cpuFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }

    @objc private func decimalsChanged() {
        Settings.shared.cpuDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
    }
    @objc private func intDigitsChanged() {
        Settings.shared.cpuIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.cpuUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreCPUDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
