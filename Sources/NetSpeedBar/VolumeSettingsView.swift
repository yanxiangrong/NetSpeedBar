import AppKit

final class VolumeSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var valueStyleSegment: NSSegmentedControl!
    private var showIconCheckbox: NSButton!
    private var layoutSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var iconScalePopup: NSPopUpButton!
    private var noDeviceLabel: NSTextField!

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

        showCheckbox = NSButton(checkboxWithTitle: L("Show Volume in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        noDeviceLabel = NSTextField(wrappingLabelWithString: L("No audio output device detected."))
        noDeviceLabel.isEditable = false
        noDeviceLabel.textColor = .systemOrange
        noDeviceLabel.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(noDeviceLabel)

        let styleRow = makeRow(L("Value:"))
        valueStyleSegment = NSSegmentedControl(labels: [L("Percent"), L("Bar"), L("Icon Only")], trackingMode: .selectOne, target: self, action: #selector(styleChanged))
        styleRow.addArrangedSubview(valueStyleSegment)
        stack.addArrangedSubview(styleRow)

        showIconCheckbox = NSButton(checkboxWithTitle: L("Show speaker icon"), target: self, action: #selector(iconChanged))
        stack.addArrangedSubview(showIconCheckbox)

        let iconScaleRow = makeRow(L("Icon Size:"))
        iconScalePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for opt in Settings.iconScaleOptions { iconScalePopup.addItem(withTitle: opt.label) }
        iconScalePopup.target = self
        iconScalePopup.action = #selector(iconScaleChanged)
        iconScaleRow.addArrangedSubview(iconScalePopup)
        stack.addArrangedSubview(iconScaleRow)

        let layoutRow = makeRow(L("Layout:"))
        layoutSegment = NSSegmentedControl(labels: [L("Icon + Value stacked"), L("Side by side")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        let intervalDesc = NSTextField(wrappingLabelWithString: L("Volume updates instantly via system listeners."))
        intervalDesc.isEditable = false
        intervalDesc.textColor = .secondaryLabelColor
        intervalDesc.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(intervalDesc)

        let fontRow = makeRow(L("Font:"))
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
        fontRow.addArrangedSubview(makeLabel(L("Size:")))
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

        let restoreButton = NSButton(title: L("Restore Defaults"), target: self, action: #selector(restoreDefaults))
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
        showCheckbox.state = s.showVolume ? .on : .off
        valueStyleSegment.selectedSegment = s.volumeValueStyle.rawValue
        showIconCheckbox.state = s.volumeShowIcon ? .on : .off
        layoutSegment.selectedSegment = s.volumeLayoutStyle == .vertical ? 0 : 1

        if let name = s.volumeFontName, let i = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: i + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.volumeFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)
        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.volumeDecimals) ?? 0)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.volumeIntDigits) ?? 0)
        if s.volumeUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.volumeUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }
        let scaleIdx = Settings.iconScaleOptions.firstIndex(where: { abs($0.value - s.volumeIconScale) < 0.01 }) ?? 2
        iconScalePopup.selectItem(at: scaleIdx)

        updateEnabled()
    }

    private func updateEnabled() {
        let hasDevice = VolumeMonitor.hasOutputDevice
        noDeviceLabel.isHidden = hasDevice
        showCheckbox.isEnabled = hasDevice
        let on = hasDevice && showCheckbox.state == .on
        valueStyleSegment.isEnabled = on
        showIconCheckbox.isEnabled = on
        iconScalePopup.isEnabled = on && showIconCheckbox.state == .on
        layoutSegment.isEnabled = on && showIconCheckbox.state == .on && Settings.shared.volumeValueStyle == .percent
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
    }

    @objc private func showChanged() { Settings.shared.showVolume = showCheckbox.state == .on; updateEnabled() }
    @objc private func styleChanged() { Settings.shared.volumeValueStyle = VolumeValueStyle(rawValue: valueStyleSegment.selectedSegment) ?? .percent; updateEnabled() }
    @objc private func iconChanged() { Settings.shared.volumeShowIcon = showIconCheckbox.state == .on; updateEnabled() }
    @objc private func iconScaleChanged() { Settings.shared.volumeIconScale = Settings.iconScaleOptions[iconScalePopup.indexOfSelectedItem].value }
    @objc private func layoutChanged() { Settings.shared.volumeLayoutStyle = layoutSegment.selectedSegment == 0 ? .vertical : .horizontal }
    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.volumeFontName = idx == 0 ? nil : availableFonts[idx - 1]
    }
    @objc private func sizeChanged() {
        Settings.shared.volumeFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }
    @objc private func decimalsChanged() {
        Settings.shared.volumeDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
    }
    @objc private func intDigitsChanged() {
        Settings.shared.volumeIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
    }
    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.volumeUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }
    @objc private func restoreDefaults() { Settings.shared.restoreVolumeDefaults(); loadSettings() }
    @objc private func refreshFromSettings() { loadSettings() }
}
