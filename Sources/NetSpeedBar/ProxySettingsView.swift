import AppKit

final class ProxySettingsView: NSView {

    private var showCheckbox: NSButton!
    private var modeSegment: NSSegmentedControl!
    private var socketPathField: NSTextField!
    private var urlField: NSTextField!
    private var secretField: NSSecureTextField!
    private var intervalPopup: NSPopUpButton!
    private var hideOfflineCheckbox: NSButton!
    private var displaySegment: NSSegmentedControl!
    private var layoutSegment: NSSegmentedControl!
    private var showLabelCheckbox: NSButton!
    private var showModeIconCheckbox: NSButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var socketRow: NSStackView!
    private var urlRow: NSStackView!
    private var statusLabel: NSTextField!

    private static let intervalOptions: [(label: String, value: Double)] = [
        ("1s", 1.0), ("2s", 2.0), ("3s", 3.0), ("5s", 5.0), ("10s", 10.0),
    ]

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

        showCheckbox = NSButton(checkboxWithTitle: "Show Proxy Speed in Menu Bar", target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        let desc = NSTextField(wrappingLabelWithString: "Reads live traffic from a mihomo (Clash) core via its RESTful API (e.g. Clash Verge Rev, Mihomo Party).")
        desc.isEditable = false
        desc.textColor = .secondaryLabelColor
        desc.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(desc)

        let modeRow = makeRow("Connection:")
        modeSegment = NSSegmentedControl(labels: ["Unix Socket", "HTTP (TCP)"], trackingMode: .selectOne, target: self, action: #selector(modeChanged))
        modeRow.addArrangedSubview(modeSegment)
        stack.addArrangedSubview(modeRow)

        socketRow = makeRow("Socket Path:")
        socketPathField = NSTextField(string: "")
        socketPathField.placeholderString = "/tmp/verge/verge-mihomo.sock"
        socketPathField.target = self
        socketPathField.action = #selector(socketChanged)
        socketPathField.translatesAutoresizingMaskIntoConstraints = false
        socketPathField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        socketRow.addArrangedSubview(socketPathField)
        stack.addArrangedSubview(socketRow)

        urlRow = makeRow("Controller URL:")
        urlField = NSTextField(string: "")
        urlField.placeholderString = "http://127.0.0.1:9090"
        urlField.target = self
        urlField.action = #selector(urlChanged)
        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        urlRow.addArrangedSubview(urlField)
        stack.addArrangedSubview(urlRow)

        let secretRow = makeRow("Secret:")
        secretField = NSSecureTextField(string: "")
        secretField.placeholderString = "optional API secret"
        secretField.target = self
        secretField.action = #selector(secretChanged)
        secretField.translatesAutoresizingMaskIntoConstraints = false
        secretField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        secretRow.addArrangedSubview(secretField)
        stack.addArrangedSubview(secretRow)

        let intervalRow = makeRow("Poll Interval:")
        intervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for i in Self.intervalOptions { intervalPopup.addItem(withTitle: i.label) }
        intervalPopup.target = self
        intervalPopup.action = #selector(intervalChanged)
        intervalRow.addArrangedSubview(intervalPopup)
        stack.addArrangedSubview(intervalRow)

        hideOfflineCheckbox = NSButton(checkboxWithTitle: "Hide component when disconnected", target: self, action: #selector(hideOfflineChanged))
        stack.addArrangedSubview(hideOfflineCheckbox)

        let displayRow = makeRow("Speed Display:")
        displaySegment = NSSegmentedControl(labels: ["Up / Down", "Combined Total"], trackingMode: .selectOne, target: self, action: #selector(displayChanged))
        displayRow.addArrangedSubview(displaySegment)
        stack.addArrangedSubview(displayRow)

        let layoutRow = makeRow("Layout:")
        layoutSegment = NSSegmentedControl(labels: ["Vertical", "Horizontal"], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        showLabelCheckbox = NSButton(checkboxWithTitle: L("Show \"proxy\" label"), target: self, action: #selector(showLabelChanged))
        stack.addArrangedSubview(showLabelCheckbox)

        showModeIconCheckbox = NSButton(checkboxWithTitle: L("Show mode icon"), target: self, action: #selector(showModeIconChanged))
        stack.addArrangedSubview(showModeIconCheckbox)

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
        showCheckbox.state = s.showProxy ? .on : .off
        modeSegment.selectedSegment = s.proxyControllerMode.rawValue
        socketPathField.stringValue = s.proxySocketPath
        urlField.stringValue = s.proxyControllerURL
        secretField.stringValue = s.proxySecret
        let idx = Self.intervalOptions.firstIndex(where: { $0.value == s.proxyConnectionsInterval }) ?? 1
        intervalPopup.selectItem(at: idx)
        hideOfflineCheckbox.state = s.proxyHideWhenOffline ? .on : .off
        displaySegment.selectedSegment = s.proxyDisplayMode.rawValue
        layoutSegment.selectedSegment = s.proxyLayoutStyle.rawValue
        showLabelCheckbox.state = s.proxyShowLabel ? .on : .off
        showModeIconCheckbox.state = s.proxyShowModeIcon ? .on : .off

        if let name = s.proxyFontName, let i = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: i + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.proxyFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)
        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.proxyDecimals) ?? 1)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.proxyIntDigits) ?? 0)
        if s.proxyUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.proxyUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }

        updateEnabled()
    }

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        modeSegment.isEnabled = on
        let isSocket = Settings.shared.proxyControllerMode == .unixSocket
        socketRow.isHidden = !isSocket
        urlRow.isHidden = isSocket
        socketPathField.isEnabled = on
        urlField.isEnabled = on
        secretField.isEnabled = on
        intervalPopup.isEnabled = on
        hideOfflineCheckbox.isEnabled = on
        displaySegment.isEnabled = on
        layoutSegment.isEnabled = on
        showLabelCheckbox.isEnabled = on
        showModeIconCheckbox.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
    }

    @objc private func showChanged() { Settings.shared.showProxy = showCheckbox.state == .on; updateEnabled() }
    @objc private func modeChanged() { Settings.shared.proxyControllerMode = ProxyControllerMode(rawValue: modeSegment.selectedSegment) ?? .unixSocket; updateEnabled() }
    @objc private func socketChanged() { Settings.shared.proxySocketPath = socketPathField.stringValue }
    @objc private func urlChanged() { Settings.shared.proxyControllerURL = urlField.stringValue }
    @objc private func secretChanged() { Settings.shared.proxySecret = secretField.stringValue }
    @objc private func intervalChanged() { Settings.shared.proxyConnectionsInterval = Self.intervalOptions[intervalPopup.indexOfSelectedItem].value }
    @objc private func hideOfflineChanged() { Settings.shared.proxyHideWhenOffline = hideOfflineCheckbox.state == .on }
    @objc private func displayChanged() { Settings.shared.proxyDisplayMode = ProxyDisplayMode(rawValue: displaySegment.selectedSegment) ?? .upDown }
    @objc private func layoutChanged() { Settings.shared.proxyLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical }
    @objc private func showLabelChanged() { Settings.shared.proxyShowLabel = showLabelCheckbox.state == .on }
    @objc private func showModeIconChanged() { Settings.shared.proxyShowModeIcon = showModeIconCheckbox.state == .on }
    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.proxyFontName = idx == 0 ? nil : availableFonts[idx - 1]
    }
    @objc private func sizeChanged() {
        Settings.shared.proxyFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }
    @objc private func decimalsChanged() {
        Settings.shared.proxyDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
    }
    @objc private func intDigitsChanged() {
        Settings.shared.proxyIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
    }
    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.proxyUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }
    @objc private func restoreDefaults() { Settings.shared.restoreProxyDefaults(); loadSettings() }
    @objc private func refreshFromSettings() { loadSettings() }
}
