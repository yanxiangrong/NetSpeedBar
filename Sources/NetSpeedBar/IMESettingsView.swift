import AppKit

final class IMESettingsView: NSView {

    private var showCheckbox: NSButton!
    private var showLabelCheckbox: NSButton!
    private var iconStyleSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var currentLabel: NSTextField!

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

        showCheckbox = NSButton(checkboxWithTitle: L("Show Input Source in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        showLabelCheckbox = NSButton(checkboxWithTitle: L("Show input source name"), target: self, action: #selector(showLabelChanged))
        stack.addArrangedSubview(showLabelCheckbox)

        let iconStyleRow = makeRow(L("Icon Style:"))
        iconStyleSegment = NSSegmentedControl(labels: [L("System Icon"), L("Custom")], trackingMode: .selectOne, target: self, action: #selector(iconStyleChanged))
        iconStyleRow.addArrangedSubview(iconStyleSegment)
        stack.addArrangedSubview(iconStyleRow)

        let currentRow = makeRow(L("Current:"))
        currentLabel = makeLabel("—")
        currentRow.addArrangedSubview(currentLabel)
        stack.addArrangedSubview(currentRow)

        let note = NSTextField(wrappingLabelWithString: L("Input source switches instantly on system events. Click the menu-bar item to cycle input sources."))
        note.isEditable = false
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(note)

        let fontRow = makeRow(L("Font:"))
        fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        availableFonts = []
        fontPopup.addItem(withTitle: L("System Monospace"))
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
        showCheckbox.state = s.showIME ? .on : .off
        showLabelCheckbox.state = s.imeShowLabel ? .on : .off
        iconStyleSegment.selectedSegment = s.imeIconStyle.rawValue
        currentLabel.stringValue = IMEMonitor.snapshot()?.localizedName ?? "—"

        if let name = s.imeFontName, let i = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: i + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.imeFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)
        updateEnabled()
    }

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        showLabelCheckbox.isEnabled = on
        iconStyleSegment.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
    }

    @objc private func showChanged() { Settings.shared.showIME = showCheckbox.state == .on; updateEnabled() }
    @objc private func showLabelChanged() { Settings.shared.imeShowLabel = showLabelCheckbox.state == .on }
    @objc private func iconStyleChanged() { Settings.shared.imeIconStyle = IMEIconStyle(rawValue: iconStyleSegment.selectedSegment) ?? .custom }
    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.imeFontName = idx == 0 ? nil : availableFonts[idx - 1]
    }
    @objc private func sizeChanged() {
        Settings.shared.imeFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }
    @objc private func restoreDefaults() { Settings.shared.restoreIMEDefaults(); loadSettings() }
    @objc private func refreshFromSettings() { loadSettings() }
}
