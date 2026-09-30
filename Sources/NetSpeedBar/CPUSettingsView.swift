import AppKit

final class CPUSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var displayModeSegment: NSSegmentedControl!
    private var layoutRow: NSStackView!
    private var layoutSegment: NSSegmentedControl!
    private var colorStyleRow: NSStackView!
    private var colorStyleSegment: NSSegmentedControl!
    private var gridRowsRow: NSStackView!
    private var gridRowsPopup: NSPopUpButton!
    private var widthRow: NSStackView!
    private var pWidthPopup: NSPopUpButton!
    private var eWidthPopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var availableFonts: [String] = []

    /// CPU 采样较慢，刷新间隔选项比其他组件更长
    private static let cpuIntervalOptions: [(label: String, value: Double)] = [
        ("0.25s", 0.25), ("0.5s", 0.5), ("0.75s", 0.75),
        ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("4s", 4.0), ("5s", 5.0),
        ("10s", 10.0), ("30s", 30.0),
        ("1 min", 60.0), ("2 min", 120.0), ("5 min", 300.0),
        ("10 min", 600.0), ("15 min", 900.0),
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
        // 显示开关
        showCheckbox = makeCheckbox(L("Show CPU Usage in Menu Bar"), target: self, action: #selector(showChanged))
        addSection(title: L("General"), rows: [showCheckbox])

        // 内容样式
        displayModeSegment = makeSegmented(
            [L("Core Grid"), L("Percentage")],
            target: self,
            action: #selector(displayModeChanged)
        )
        colorStyleSegment = makeSegmented(
            [L("Fill"), L("Color Gradient")],
            target: self,
            action: #selector(colorStyleChanged)
        )
        colorStyleRow = makeRow(L("Color Style:"), control: colorStyleSegment)

        let note = makeNote(L("Core Grid shows a small square for each CPU core. Percentage shows overall CPU utilization."))

        addSection(title: L("Content"), rows: [
            makeRow(L("Display Mode:"), control: displayModeSegment),
            colorStyleRow,
            note,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Vertical"), L("Horizontal")],
            target: self,
            action: #selector(layoutChanged)
        )
        layoutRow = makeRow(L("Layout:"), control: layoutSegment)

        gridRowsPopup = makePopup(target: self, action: #selector(gridRowsChanged))
        for n in 1...4 { gridRowsPopup.addItem(withTitle: "\(n)") }
        gridRowsRow = makeRow(L("Grid Rows:"), control: gridRowsPopup)

        pWidthPopup = makePopup(target: self, action: #selector(pWidthChanged))
        for w in Settings.coreWidthOptions { pWidthPopup.addItem(withTitle: "\(w)px") }
        eWidthPopup = makePopup(target: self, action: #selector(eWidthChanged))
        for w in Settings.coreWidthOptions { eWidthPopup.addItem(withTitle: "\(w)px") }
        widthRow = makeRow(L("P-Core Width:"), control: pWidthPopup)
        widthRow.addArrangedSubview(makeLabel(L("E-Core Width:")))
        widthRow.addArrangedSubview(eWidthPopup)

        addSection(title: L("Layout"), rows: [
            layoutRow, gridRowsRow, widthRow,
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
            items: Self.cpuIntervalOptions.map { $0.label },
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

        showCheckbox.state = s.showCPU ? .on : .off
        displayModeSegment.selectedSegment = s.cpuDisplayMode.rawValue
        layoutSegment.selectedSegment = s.cpuLayoutStyle.rawValue
        colorStyleSegment.selectedSegment = s.coreColorStyle.rawValue

        gridRowsPopup.selectItem(at: max(0, min(s.coreGridRows - 1, 3)))
        pWidthPopup.selectItem(at: Settings.coreWidthOptions.firstIndex(of: s.cpuPCoreWidth) ?? 0)
        eWidthPopup.selectItem(at: Settings.coreWidthOptions.firstIndex(of: s.cpuECoreWidth) ?? 0)

        let intervalIdx = Self.cpuIntervalOptions.firstIndex(where: { $0.value == s.cpuUpdateInterval }) ?? 5
        intervalPopup.selectItem(at: intervalIdx)

        selectFont(fontPopup, name: s.cpuFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.cpuFontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.cpuDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.cpuIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.cpuUnitFontSize
        )

        updateEnabled()
    }

    override func updatePreview() {
        let s = Settings.shared
        guard s.showCPU else {
            setPreviewMessage(L("Not available"))
            return
        }

        let image = ComponentPreview.image(for: "cpu")
        if let image {
            setPreviewImage(image)
        } else {
            setPreviewMessage(L("Not available"))
        }
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let enabled = showCheckbox.state == .on
        let isCoreGrid = displayModeSegment.selectedSegment == CPUDisplayMode.coreGrid.rawValue

        displayModeSegment.isEnabled = enabled
        intervalPopup.isEnabled = enabled
        fontPopup.isEnabled = enabled
        sizePopup.isEnabled = enabled
        decimalsPopup.isEnabled = enabled
        intDigitsPopup.isEnabled = enabled
        unitSizePopup.isEnabled = enabled

        setRowEnabled(colorStyleRow, enabled && isCoreGrid)
        setRowEnabled(gridRowsRow, enabled && isCoreGrid)
        setRowEnabled(widthRow, enabled && isCoreGrid)

        // 小核心宽度仅在存在异构核心（P/E）时可用
        let hasE = CPUMonitor.hasHeterogeneousCores
        eWidthPopup.isEnabled = enabled && isCoreGrid && hasE

        // 布局仅在百分比模式下有意义（Core Grid 忽略方向）
        setRowEnabled(layoutRow, enabled && !isCoreGrid)
    }

    /// 整行启用/禁用：控件禁用 + 标签变灰
    private func setRowEnabled(_ row: NSStackView, _ on: Bool) {
        for sub in row.arrangedSubviews {
            if let control = sub as? NSControl {
                control.isEnabled = on
            } else if let label = sub as? NSTextField {
                label.textColor = on ? .labelColor : .disabledControlTextColor
            }
        }
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showCPU = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func displayModeChanged() {
        Settings.shared.cpuDisplayMode = CPUDisplayMode(rawValue: displayModeSegment.selectedSegment) ?? .coreGrid
        updateEnabled()
        updatePreview()
    }

    @objc private func colorStyleChanged() {
        Settings.shared.coreColorStyle = CoreColorStyle(rawValue: colorStyleSegment.selectedSegment) ?? .fill
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.cpuLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
        updatePreview()
    }

    @objc private func gridRowsChanged() {
        Settings.shared.coreGridRows = gridRowsPopup.indexOfSelectedItem + 1
        updatePreview()
    }

    @objc private func pWidthChanged() {
        Settings.shared.cpuPCoreWidth = Settings.coreWidthOptions[pWidthPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func eWidthChanged() {
        Settings.shared.cpuECoreWidth = Settings.coreWidthOptions[eWidthPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intervalChanged() {
        Settings.shared.cpuUpdateInterval = Self.cpuIntervalOptions[intervalPopup.indexOfSelectedItem].value
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.cpuFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.cpuFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.cpuDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        Settings.shared.cpuIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.cpuUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreCPUDefaults()
        reloadFromSettings()
    }
}
