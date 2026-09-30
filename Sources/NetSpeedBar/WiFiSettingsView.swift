import AppKit
import CoreLocation

final class WiFiSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var signalStyleSegment: NSSegmentedControl!
    private var iconStyleSegment: NSSegmentedControl!
    private var showIconCheckbox: NSButton!
    private var iconScalePopup: NSPopUpButton!
    private var layoutSegment: NSSegmentedControl!
    private var iconAlignRow: NSStackView!
    private var iconAlignSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var noWiFiLabel: NSTextField!
    private var locationRow: NSStackView!
    private var locationButton: NSButton!
    private var locationLabel: NSTextField!

    private var locationManager: CLLocationManager?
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
        showCheckbox = makeCheckbox(L("Show Wi-Fi in Menu Bar"), target: self, action: #selector(showChanged))
        noWiFiLabel = makeNote(L("No Wi-Fi hardware detected. The Wi-Fi component will stay hidden."))
        noWiFiLabel.textColor = .systemOrange
        addSection(title: L("General"), rows: [showCheckbox, noWiFiLabel])

        // 内容样式
        signalStyleSegment = makeSegmented(
            [L("Bars"), L("Percent"), L("dBm"), L("Icon Only")],
            target: self,
            action: #selector(styleChanged)
        )
        iconStyleSegment = makeSegmented(
            [L("Arcs"), L("Filled Fan"), L("Corner Dot")],
            target: self,
            action: #selector(iconStyleChanged)
        )
        showIconCheckbox = makeCheckbox(L("Show signal icon"), target: self, action: #selector(iconChanged))
        iconScalePopup = makePopup(target: self, action: #selector(iconScaleChanged))
        for opt in Settings.iconScaleOptions { iconScalePopup.addItem(withTitle: opt.label) }

        let updateNote = makeNote(L("Wi-Fi updates automatically on system events (power, connection, signal changes)."))

        addSection(title: L("Content"), rows: [
            makeRow(L("Signal Value:"), control: signalStyleSegment),
            showIconCheckbox,
            makeRow(L("Icon Style:"), control: iconStyleSegment),
            makeRow(L("Icon Size:"), control: iconScalePopup),
            updateNote,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Icon + Value stacked"), L("Side by side")],
            target: self,
            action: #selector(layoutChanged)
        )
        iconAlignSegment = makeSegmented(
            [L("Center"), L("Bottom")],
            target: self,
            action: #selector(iconAlignChanged)
        )
        iconAlignRow = makeRow(L("Icon Align:"), control: iconAlignSegment)

        addSection(title: L("Layout"), rows: [
            makeRow(L("Layout:"), control: layoutSegment),
            iconAlignRow,
        ])

        // 扫描权限（能力）
        locationLabel = makeLabel("—")
        locationButton = NSButton(title: L("Request Location Access"), target: self, action: #selector(requestLocation))
        locationButton.bezelStyle = .rounded
        locationRow = makeRow(L("Scan Access:"), control: locationLabel)
        locationRow.addArrangedSubview(locationButton)
        let locationNote = makeNote(L("macOS requires Location access to read nearby network names for the scan/connect menu."))

        addSection(title: L("Permissions"), rows: [locationRow, locationNote])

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

        showCheckbox.state = s.showWiFi ? .on : .off
        signalStyleSegment.selectedSegment = s.wifiSignalStyle.rawValue
        iconStyleSegment.selectedSegment = s.wifiIconStyle.rawValue
        showIconCheckbox.state = s.wifiShowIcon ? .on : .off
        let scaleIdx = Settings.iconScaleOptions.firstIndex(where: { abs($0.value - s.wifiIconScale) < 0.01 }) ?? 2
        iconScalePopup.selectItem(at: scaleIdx)
        layoutSegment.selectedSegment = s.wifiLayoutStyle == .vertical ? 0 : 1
        iconAlignSegment.selectedSegment = s.wifiIconAlign.rawValue

        selectFont(fontPopup, name: s.wifiFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.wifiFontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.wifiDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.wifiIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.wifiUnitFontSize
        )
        selectInterval(intervalPopup, value: s.wifiUpdateInterval)

        updateEnabled()
        updateLocationStatus()
    }

    override func updatePreview() {
        guard Settings.shared.showWiFi else {
            setPreviewMessage(L("Not available"))
            return
        }
        let ctx = ComponentRenderer.WiFiContext(sample: PreviewSamples.wifi)
        setPreviewImage(ComponentRenderer.renderWiFi(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let hasWiFi = WiFiMonitor.hasWiFi
        noWiFiLabel.isHidden = hasWiFi
        showCheckbox.isEnabled = hasWiFi

        let on = hasWiFi && showCheckbox.state == .on
        let showIcon = on && showIconCheckbox.state == .on

        signalStyleSegment.isEnabled = on
        showIconCheckbox.isEnabled = on
        iconStyleSegment.isEnabled = showIcon
        iconScalePopup.isEnabled = showIcon
        layoutSegment.isEnabled = showIcon
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
        intervalPopup.isEnabled = on

        // 图标对齐仅在"并排（左右）"且显示图标时有效
        setRowEnabled(iconAlignRow, showIcon && Settings.shared.wifiLayoutStyle == .horizontal)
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

    private func updateLocationStatus() {
        let status = CLLocationManager().authorizationStatus
        switch status {
        case .authorizedAlways:
            locationLabel.stringValue = L("Granted")
            locationLabel.textColor = .systemGreen
            locationButton.isHidden = true
        case .denied, .restricted:
            locationLabel.stringValue = L("Denied — enable in System Settings")
            locationLabel.textColor = .systemOrange
            locationButton.isHidden = true
        default:
            locationLabel.stringValue = L("Not granted")
            locationLabel.textColor = .secondaryLabelColor
            locationButton.isHidden = false
        }
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showWiFi = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func styleChanged() {
        Settings.shared.wifiSignalStyle = WiFiSignalStyle(rawValue: signalStyleSegment.selectedSegment) ?? .bars
        updatePreview()
    }

    @objc private func iconStyleChanged() {
        Settings.shared.wifiIconStyle = WiFiIconStyle(rawValue: iconStyleSegment.selectedSegment) ?? .arcs
        updatePreview()
    }

    @objc private func iconChanged() {
        Settings.shared.wifiShowIcon = showIconCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func iconScaleChanged() {
        Settings.shared.wifiIconScale = Settings.iconScaleOptions[iconScalePopup.indexOfSelectedItem].value
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.wifiLayoutStyle = layoutSegment.selectedSegment == 0 ? .vertical : .horizontal
        updateEnabled()
        updatePreview()
    }

    @objc private func iconAlignChanged() {
        Settings.shared.wifiIconAlign = WiFiIconAlign(rawValue: iconAlignSegment.selectedSegment) ?? .center
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.wifiFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.wifiFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.wifiDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        Settings.shared.wifiIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.wifiUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func intervalChanged() {
        Settings.shared.wifiUpdateInterval = Self.intervalOptions[intervalPopup.indexOfSelectedItem].value
    }

    @objc private func requestLocation() {
        locationManager = CLLocationManager()
        locationManager?.requestAlwaysAuthorization()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.updateLocationStatus()
        }
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreWiFiDefaults()
        reloadFromSettings()
    }
}
