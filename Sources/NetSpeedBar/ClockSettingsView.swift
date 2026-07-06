import AppKit

final class ClockSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var use24HourCheckbox: NSButton!
    private var showAMPMCheckbox: NSButton!
    private var showWeekdayCheckbox: NSButton!
    private var showDateCheckbox: NSButton!
    private var showSecondsCheckbox: NSButton!
    private var flashCheckbox: NSButton!
    private var layoutSegment: NSSegmentedControl!
    private var customFormatField: NSTextField!
    private var previewLabel: NSTextField!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!

    private var availableFonts: [String] = []

    /// 写入设置时置位，抑制自身对 .settingsDidChange 的回环刷新
    /// （否则批量写入的第一次 postChange() 会同步触发 loadSettings，
    ///   把尚未保存的勾选状态回退，导致“显示秒/闪烁冒号”打不开）
    private var isApplying = false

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

        showCheckbox = NSButton(checkboxWithTitle: L("Show Clock in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        use24HourCheckbox = NSButton(checkboxWithTitle: L("Use 24-hour time"), target: self, action: #selector(anyToggle))
        showAMPMCheckbox = NSButton(checkboxWithTitle: L("Show AM/PM (12-hour)"), target: self, action: #selector(anyToggle))
        showWeekdayCheckbox = NSButton(checkboxWithTitle: L("Show weekday"), target: self, action: #selector(anyToggle))
        showDateCheckbox = NSButton(checkboxWithTitle: L("Show date"), target: self, action: #selector(anyToggle))
        showSecondsCheckbox = NSButton(checkboxWithTitle: L("Show seconds"), target: self, action: #selector(anyToggle))
        flashCheckbox = NSButton(checkboxWithTitle: L("Flash separator (:)"), target: self, action: #selector(anyToggle))
        for cb in [use24HourCheckbox, showAMPMCheckbox, showWeekdayCheckbox, showDateCheckbox, showSecondsCheckbox, flashCheckbox] {
            stack.addArrangedSubview(cb!)
        }

        let layoutRow = makeRow(L("Layout:"))
        layoutSegment = NSSegmentedControl(labels: [L("Two Lines"), L("One Line")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged))
        layoutRow.addArrangedSubview(layoutSegment)
        stack.addArrangedSubview(layoutRow)

        let customRow = makeRow(L("Custom Format:"))
        customFormatField = NSTextField(string: "")
        customFormatField.placeholderString = L("e.g. EEE HH:mm  (empty = use options)")
        customFormatField.target = self
        customFormatField.action = #selector(customFormatChanged)
        customFormatField.translatesAutoresizingMaskIntoConstraints = false
        customFormatField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        customRow.addArrangedSubview(customFormatField)
        stack.addArrangedSubview(customRow)

        previewLabel = makeLabel(L("Preview: —"))
        previewLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(previewLabel)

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
                if !uniqueFamilies.contains(family) { uniqueFamilies.append(family) }
            }
        }
        for family in uniqueFamilies {
            fontPopup.addItem(withTitle: family)
            availableFonts.append(family)
        }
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
        showCheckbox.state = s.showClock ? .on : .off
        use24HourCheckbox.state = s.clockUse24Hour ? .on : .off
        showAMPMCheckbox.state = s.clockShowAMPM ? .on : .off
        showWeekdayCheckbox.state = s.clockShowWeekday ? .on : .off
        showDateCheckbox.state = s.clockShowDate ? .on : .off
        showSecondsCheckbox.state = s.clockShowSeconds ? .on : .off
        flashCheckbox.state = s.clockFlashSeparator ? .on : .off
        layoutSegment.selectedSegment = s.clockLayoutStyle == .vertical ? 0 : 1
        customFormatField.stringValue = s.clockCustomFormat

        if let name = s.clockFontName, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
        let sizeIdx = Settings.fontSizeOptions.firstIndex(of: Int(s.clockFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        updateEnabled()
        updatePreview()
    }

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        let hasCustom = !customFormatField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        for cb in [use24HourCheckbox, showAMPMCheckbox, showWeekdayCheckbox, showDateCheckbox, showSecondsCheckbox] {
            cb!.isEnabled = on && !hasCustom
        }
        flashCheckbox.isEnabled = on
        layoutSegment.isEnabled = on && !hasCustom
        customFormatField.isEnabled = on
        showAMPMCheckbox.isEnabled = on && !hasCustom && use24HourCheckbox.state == .off
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
    }

    private func updatePreview() {
        previewLabel.stringValue = "Preview: " + ClockFormatter.previewText().replacingOccurrences(of: "\n", with: "  ")
    }

    @objc private func showChanged() {
        Settings.shared.showClock = showCheckbox.state == .on
        updateEnabled()
    }

    @objc private func anyToggle() {
        isApplying = true
        let s = Settings.shared
        s.clockUse24Hour = use24HourCheckbox.state == .on
        s.clockShowAMPM = showAMPMCheckbox.state == .on
        s.clockShowWeekday = showWeekdayCheckbox.state == .on
        s.clockShowDate = showDateCheckbox.state == .on
        s.clockShowSeconds = showSecondsCheckbox.state == .on
        s.clockFlashSeparator = flashCheckbox.state == .on
        isApplying = false
        updateEnabled()
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.clockLayoutStyle = layoutSegment.selectedSegment == 0 ? .vertical : .horizontal
        updatePreview()
    }

    @objc private func customFormatChanged() {
        Settings.shared.clockCustomFormat = customFormatField.stringValue
        updateEnabled()
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.clockFontName = idx == 0 ? nil : availableFonts[idx - 1]
    }

    @objc private func sizeChanged() {
        Settings.shared.clockFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreClockDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        if isApplying { return }
        loadSettings()
    }
}
