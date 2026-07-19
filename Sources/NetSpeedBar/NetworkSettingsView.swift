import AppKit

final class NetworkSettingsView: NSView {

    private var symbolPopup: NSPopUpButton!
    private var customUpField: NSTextField!
    private var customDownField: NSTextField!
    private var customLabel: NSTextField!
    private var blinkCheckbox: NSButton!
    private var blinkSpeedLabel: NSTextField!
    private var blinkSpeedPopup: NSPopUpButton!
    private var layoutSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var previewLabel: NSTextField!

    private static let intervalOptions: [(label: String, value: Double)] = [
        ("0.25s", 0.25), ("0.5s", 0.5), ("0.75s", 0.75),
        ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("4s", 4.0), ("5s", 5.0),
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

        // Symbol Style
        let symbolRow = makeRow(L("Symbol Style:"))
        symbolPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        symbolPopup.addItems(withTitles: ["Arrow (↑↓)", "Hollow Dot (○)", "Solid Dot (●)", "Custom", "None"])
        symbolPopup.target = self
        symbolPopup.action = #selector(symbolChanged)
        symbolRow.addArrangedSubview(symbolPopup)
        stack.addArrangedSubview(symbolRow)

        // Custom symbol fields
        let customRow = NSStackView()
        customRow.orientation = .horizontal
        customRow.spacing = 8
        customLabel = makeLabel(L("Up:"))
        customUpField = NSTextField(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        customUpField.placeholderString = "↑"
        customUpField.target = self
        customUpField.action = #selector(customSymbolChanged)
        let downLabel = makeLabel(L("Down:"))
        customDownField = NSTextField(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        customDownField.placeholderString = "↓"
        customDownField.target = self
        customDownField.action = #selector(customSymbolChanged)
        customRow.addArrangedSubview(customLabel)
        customRow.addArrangedSubview(customUpField)
        customRow.addArrangedSubview(downLabel)
        customRow.addArrangedSubview(customDownField)

        NSLayoutConstraint.activate([
            customUpField.widthAnchor.constraint(equalToConstant: 40),
            customDownField.widthAnchor.constraint(equalToConstant: 40),
        ])
        stack.addArrangedSubview(customRow)

        // Blink
        blinkCheckbox = NSButton(checkboxWithTitle: L("Blink when active"), target: self, action: #selector(blinkChanged))
        stack.addArrangedSubview(blinkCheckbox)

        let blinkSpeedRow = makeRow(L("Blink Speed:"))
        blinkSpeedLabel = blinkSpeedRow.arrangedSubviews.first as? NSTextField ?? makeLabel(L("Blink Speed:"))
        blinkSpeedPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        blinkSpeedPopup.addItems(withTitles: ["1× (fastest)", "1/2×", "1/3×", "1/4×", "1/5×"])
        blinkSpeedPopup.target = self
        blinkSpeedPopup.action = #selector(blinkSpeedChanged)
        blinkSpeedRow.addArrangedSubview(blinkSpeedPopup)
        stack.addArrangedSubview(blinkSpeedRow)

        let blinkNote = NSTextField(wrappingLabelWithString: L("Blinking redraws the menu bar up to 30 times per second while traffic is active, which increases CPU usage and battery drain. Turn it off to save power."))
        blinkNote.isEditable = false
        blinkNote.textColor = .secondaryLabelColor
        blinkNote.font = .systemFont(ofSize: 11)
        blinkNote.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(blinkNote)

        // Layout
        let layoutRow = makeRow(L("Layout:"))
        layoutSegment = NSSegmentedControl(labels: [L("Vertical"), L("Horizontal")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        // Font
        let fontRow = makeRow(L("Font:"))
        fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)

        availableFonts = []
        fontPopup.addItem(withTitle: "System Monospace")
        let manager = NSFontManager.shared
        let monoFonts = (manager.availableFontNames(with: .fixedPitchFontMask) ?? []).sorted()
        let seen = Set<String>()
        var uniqueFamilies: [String] = []
        for fontName in monoFonts {
            if let font = NSFont(name: fontName, size: 12) {
                let family = font.familyName ?? fontName
                if !seen.contains(family) && !uniqueFamilies.contains(family) {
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

        // Preview
        let previewBox = NSBox()
        previewBox.title = "Preview"
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewLabel = NSTextField(labelWithString: "")
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewBox.contentView?.addSubview(previewLabel)
        if let content = previewBox.contentView {
            NSLayoutConstraint.activate([
                previewLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
                previewLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
                previewLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -8),
                previewLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            ])
        }
        NSLayoutConstraint.activate([
            previewBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        stack.addArrangedSubview(previewBox)

        // Restore Defaults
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
        symbolPopup.selectItem(at: s.symbolStyle.rawValue)
        updateCustomFieldVisibility()
        customUpField.stringValue = s.customUpSymbol
        customDownField.stringValue = s.customDownSymbol
        blinkCheckbox.state = s.blinkEnabled ? .on : .off
        blinkSpeedPopup.selectItem(at: max(0, s.blinkSpeed - 1))
        updateBlinkSpeedEnabled()
        layoutSegment.selectedSegment = s.networkLayoutStyle.rawValue

        if let name = s.fontName, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }

        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.fontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        decimalsPopup.selectItem(at: Settings.decimalsOptions.firstIndex(of: s.networkDecimals) ?? 1)
        intDigitsPopup.selectItem(at: Settings.intDigitsOptions.firstIndex(of: s.networkIntDigits) ?? 0)
        if s.networkUnitFontSize > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(s.networkUnitFontSize)) {
            unitSizePopup.selectItem(at: ui + 1)
        } else {
            unitSizePopup.selectItem(at: 0)
        }

        let intervalIdx = Self.intervalOptions.firstIndex(where: { $0.value == s.updateInterval }) ?? 5
        intervalPopup.selectItem(at: intervalIdx)

        updatePreview()
    }

    private func updateCustomFieldVisibility() {
        let isCustom = symbolPopup.indexOfSelectedItem == SymbolStyle.custom.rawValue
        customLabel.isHidden = !isCustom
        customUpField.isHidden = !isCustom
        customDownField.isHidden = !isCustom
        customUpField.superview?.isHidden = !isCustom
    }

    private func updatePreview() {
        let s = Settings.shared
        let font = s.resolvedFont
        let syms = s.resolvedSymbols

        let upPrefix = syms.up.isEmpty ? "" : "\(syms.up) "
        let downPrefix = syms.down.isEmpty ? "" : "\(syms.down) "

        let text: String
        if s.networkLayoutStyle == .horizontal {
            text = "\(upPrefix)1.2 KB/s  \(downPrefix)3.4 MB/s"
        } else {
            text = "\(upPrefix)1.2 KB/s\n\(downPrefix)3.4 MB/s"
        }

        previewLabel.font = font
        previewLabel.stringValue = text
    }

    // MARK: - Actions

    @objc private func symbolChanged() {
        Settings.shared.symbolStyle = SymbolStyle(rawValue: symbolPopup.indexOfSelectedItem) ?? .arrow
        updateCustomFieldVisibility()
        updatePreview()
    }

    @objc private func customSymbolChanged() {
        Settings.shared.customUpSymbol = customUpField.stringValue
        Settings.shared.customDownSymbol = customDownField.stringValue
        updatePreview()
    }

    @objc private func blinkChanged() {
        Settings.shared.blinkEnabled = blinkCheckbox.state == .on
        updateBlinkSpeedEnabled()
    }

    @objc private func blinkSpeedChanged() {
        Settings.shared.blinkSpeed = blinkSpeedPopup.indexOfSelectedItem + 1
    }

    private func updateBlinkSpeedEnabled() {
        let enabled = blinkCheckbox.state == .on
        blinkSpeedPopup.isEnabled = enabled
        blinkSpeedLabel.textColor = enabled ? .labelColor : .disabledControlTextColor
    }

    @objc private func layoutChanged() {
        Settings.shared.networkLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        if idx == 0 {
            Settings.shared.fontName = nil
        } else {
            Settings.shared.fontName = availableFonts[idx - 1]
        }
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.fontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.networkDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }
    @objc private func intDigitsChanged() {
        Settings.shared.networkIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.networkUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func intervalChanged() {
        let idx = intervalPopup.indexOfSelectedItem
        Settings.shared.updateInterval = Self.intervalOptions[idx].value
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreNetworkDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
