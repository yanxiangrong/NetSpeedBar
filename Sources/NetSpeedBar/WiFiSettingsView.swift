import AppKit
import CoreLocation

final class WiFiSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var signalStyleSegment: NSSegmentedControl!
    private var iconStyleSegment: NSSegmentedControl!
    private var showIconCheckbox: NSButton!
    private var iconScalePopup: NSPopUpButton!
    private var layoutSegment: NSSegmentedControl!
    private var iconAlignLabel: NSTextField!
    private var iconAlignSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var noWiFiLabel: NSTextField!
    private var locationButton: NSButton!
    private var locationLabel: NSTextField!

    private var locationManager: CLLocationManager?

    private var availableFonts: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        loadSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFromSettings), name: .settingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        showCheckbox = NSButton(checkboxWithTitle: "Show Wi-Fi in Menu Bar", target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        noWiFiLabel = NSTextField(wrappingLabelWithString: "No Wi-Fi hardware detected. The Wi-Fi component will stay hidden.")
        noWiFiLabel.isEditable = false
        noWiFiLabel.textColor = .systemOrange
        noWiFiLabel.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(noWiFiLabel)

        let styleRow = makeRow("Signal Value:")
        signalStyleSegment = NSSegmentedControl(labels: ["Bars", "Percent", "dBm", "Icon Only"], trackingMode: .selectOne, target: self, action: #selector(styleChanged))
        styleRow.addArrangedSubview(signalStyleSegment)
        stack.addArrangedSubview(styleRow)

        let iconStyleRow = makeRow("Icon Style:")
        iconStyleSegment = NSSegmentedControl(labels: ["Arcs", "Filled Fan", "Corner Dot"], trackingMode: .selectOne, target: self, action: #selector(iconStyleChanged))
        iconStyleRow.addArrangedSubview(iconStyleSegment)
        stack.addArrangedSubview(iconStyleRow)

        showIconCheckbox = NSButton(checkboxWithTitle: "Show signal icon", target: self, action: #selector(iconChanged))
        stack.addArrangedSubview(showIconCheckbox)

        let scaleRow = makeRow(L("Icon Size:"))
        iconScalePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for opt in Settings.iconScaleOptions { iconScalePopup.addItem(withTitle: opt.label) }
        iconScalePopup.target = self
        iconScalePopup.action = #selector(iconScaleChanged)
        scaleRow.addArrangedSubview(iconScalePopup)
        stack.addArrangedSubview(scaleRow)

        let layoutRow = makeRow("Layout:")
        layoutSegment = NSSegmentedControl(labels: ["Icon + Value stacked", "Side by side"], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        // 横向布局下图标垂直对齐
        let alignRow = makeRow(L("Icon Align:"))
        iconAlignLabel = (alignRow.arrangedSubviews.first as! NSTextField)
        iconAlignSegment = NSSegmentedControl(labels: [L("Center"), L("Bottom")], trackingMode: .selectOne, target: self, action: #selector(iconAlignChanged))
        alignRow.addArrangedSubview(iconAlignSegment)
        stack.addArrangedSubview(alignRow)

        let updateNote = NSTextField(wrappingLabelWithString: "Wi-Fi updates automatically on system events (power, connection, signal changes).")
        updateNote.isEditable = false
        updateNote.textColor = .secondaryLabelColor
        updateNote.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(updateNote)

        // Location permission (for scanning nearby networks)
        let locRow = makeRow("Scan Access:")
        locationLabel = makeLabel("—")
        locRow.addArrangedSubview(locationLabel)
        locationButton = NSButton(title: "Request Location Access", target: self, action: #selector(requestLocation))
        locationButton.bezelStyle = .rounded
        locRow.addArrangedSubview(locationButton)
        stack.addArrangedSubview(locRow)

        let locDesc = NSTextField(wrappingLabelWithString: "macOS requires Location access to read nearby network names for the scan/connect menu.")
        locDesc.isEditable = false
        locDesc.textColor = .secondaryLabelColor
        locDesc.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(locDesc)

        let fontRow = makeRow("Font:")
        fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        availableFonts = []
        fontPopup.addItem(withTitle: "System Monospace")
        let monoFonts = (NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []).sorted()
        var uniqueFamilies: [String] = []
        for fontName in monoFonts {
            if let font = NSFont(name: fontName, size: 12) {
                let family = font.familyName ?? fontName
                if !uniqueFamilies.contains(family) { uniqueFamilies.append(family) }
            }
        }
        for family in uniqueFamilies { fontPopup.addItem(withTitle: family); availableFonts.append(family) }
        fontPopup.target = self
        fontPopup.action = #selector(fontChanged)
        fontRow.addArrangedSubview(fontPopup)
        fontRow.addArrangedSubview(makeLabel("Size:"))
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

        let restoreButton = NSButton(title: "Restore Defaults", target: self, action: #selector(restoreDefaults))
        restoreButton.bezelStyle = .rounded
        stack.addArrangedSubview(restoreButton)
    }

    private func makeRow(_ labelText: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.addArrangedSubview(makeLabel(labelText))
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
        showCheckbox.state = s.showWiFi ? .on : .off
        signalStyleSegment.selectedSegment = s.wifiSignalStyle.rawValue
        iconStyleSegment.selectedSegment = s.wifiIconStyle.rawValue
        showIconCheckbox.state = s.wifiShowIcon ? .on : .off
        let scaleIdx = Settings.iconScaleOptions.firstIndex(where: { abs($0.value - s.wifiIconScale) < 0.01 }) ?? 2
        iconScalePopup.selectItem(at: scaleIdx)
        layoutSegment.selectedSegment = s.wifiLayoutStyle == .vertical ? 0 : 1
        iconAlignSegment.selectedSegment = s.wifiIconAlign.rawValue

        if let name = s.wifiFontName, let i = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: i + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.wifiFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.wifiDecimals) ?? 0)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.wifiIntDigits) ?? 0)
        if s.wifiUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.wifiUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }

        updateEnabled()
        updateLocationStatus()
    }

    private func updateEnabled() {
        let hasWiFi = WiFiMonitor.hasWiFi
        noWiFiLabel.isHidden = hasWiFi
        showCheckbox.isEnabled = hasWiFi
        let on = hasWiFi && showCheckbox.state == .on
        signalStyleSegment.isEnabled = on
        iconStyleSegment.isEnabled = on && showIconCheckbox.state == .on
        showIconCheckbox.isEnabled = on
        iconScalePopup.isEnabled = on && showIconCheckbox.state == .on
        layoutSegment.isEnabled = on && showIconCheckbox.state == .on
        // 图标对齐仅在“横向”（Side by side）且显示图标时有效
        let alignOn = on && showIconCheckbox.state == .on && Settings.shared.wifiLayoutStyle == .horizontal
        iconAlignSegment.isEnabled = alignOn
        iconAlignLabel.textColor = alignOn ? .labelColor : .disabledControlTextColor
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
    }

    private func updateLocationStatus() {
        let status = CLLocationManager().authorizationStatus
        switch status {
        case .authorizedAlways:
            locationLabel.stringValue = "Granted"
            locationLabel.textColor = .systemGreen
            locationButton.isHidden = true
        case .denied, .restricted:
            locationLabel.stringValue = "Denied — enable in System Settings"
            locationLabel.textColor = .systemOrange
            locationButton.isHidden = true
        default:
            locationLabel.stringValue = "Not granted"
            locationLabel.textColor = .secondaryLabelColor
            locationButton.isHidden = false
        }
    }

    @objc private func showChanged() { Settings.shared.showWiFi = showCheckbox.state == .on; updateEnabled() }
    @objc private func styleChanged() { Settings.shared.wifiSignalStyle = WiFiSignalStyle(rawValue: signalStyleSegment.selectedSegment) ?? .bars }
    @objc private func iconStyleChanged() { Settings.shared.wifiIconStyle = WiFiIconStyle(rawValue: iconStyleSegment.selectedSegment) ?? .arcs }
    @objc private func iconChanged() { Settings.shared.wifiShowIcon = showIconCheckbox.state == .on; updateEnabled() }
    @objc private func iconScaleChanged() { Settings.shared.wifiIconScale = Settings.iconScaleOptions[iconScalePopup.indexOfSelectedItem].value }
    @objc private func layoutChanged() { Settings.shared.wifiLayoutStyle = layoutSegment.selectedSegment == 0 ? .vertical : .horizontal; updateEnabled() }
    @objc private func iconAlignChanged() { Settings.shared.wifiIconAlign = WiFiIconAlign(rawValue: iconAlignSegment.selectedSegment) ?? .center }
    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.wifiFontName = idx == 0 ? nil : availableFonts[idx - 1]
    }
    @objc private func sizeChanged() {
        Settings.shared.wifiFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }

    @objc private func decimalsChanged() {
        Settings.shared.wifiDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
    }
    @objc private func intDigitsChanged() {
        Settings.shared.wifiIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.wifiUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }
    @objc private func requestLocation() {
        locationManager = CLLocationManager()
        locationManager?.requestAlwaysAuthorization()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.updateLocationStatus() }
    }
    @objc private func restoreDefaults() { Settings.shared.restoreWiFiDefaults(); loadSettings() }
    @objc private func refreshFromSettings() { loadSettings() }
}
