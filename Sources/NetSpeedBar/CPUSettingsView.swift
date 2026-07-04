import AppKit

final class CPUSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var displayModeSegment: NSSegmentedControl!
    private var colorStyleLabel: NSTextField!
    private var colorStyleSegment: NSSegmentedControl!
    private var gridRowsLabel: NSTextField!
    private var gridRowsPopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!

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

        showCheckbox = NSButton(checkboxWithTitle: "Show CPU Usage in Menu Bar", target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        let modeRow = makeRow("Display Mode:")
        displayModeSegment = NSSegmentedControl(labels: ["Core Grid", "Percentage"], trackingMode: .selectOne, target: self, action: #selector(displayModeChanged))
        modeRow.addArrangedSubview(displayModeSegment)
        stack.addArrangedSubview(modeRow)

        let colorRow = NSStackView()
        colorRow.orientation = .horizontal
        colorRow.spacing = 8
        colorRow.alignment = .centerY
        colorStyleLabel = NSTextField(labelWithString: "Color Style:")
        colorStyleLabel.isEditable = false
        colorStyleLabel.isBordered = false
        colorStyleLabel.backgroundColor = .clear
        colorRow.addArrangedSubview(colorStyleLabel)
        colorStyleSegment = NSSegmentedControl(labels: ["Fill", "Color Gradient"], trackingMode: .selectOne, target: self, action: #selector(colorStyleChanged))
        colorRow.addArrangedSubview(colorStyleSegment)
        stack.addArrangedSubview(colorRow)

        let gridRowsRow = makeRow("Grid Rows:")
        gridRowsLabel = (gridRowsRow.arrangedSubviews.first as! NSTextField)
        gridRowsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for n in 1...4 {
            gridRowsPopup.addItem(withTitle: "\(n)")
        }
        gridRowsPopup.target = self
        gridRowsPopup.action = #selector(gridRowsChanged)
        gridRowsRow.addArrangedSubview(gridRowsPopup)
        stack.addArrangedSubview(gridRowsRow)

        // Update Interval
        let intervalRow = makeRow("Update Interval:")
        intervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for interval in Self.intervalOptions {
            intervalPopup.addItem(withTitle: interval.label)
        }
        intervalPopup.target = self
        intervalPopup.action = #selector(intervalChanged)
        intervalRow.addArrangedSubview(intervalPopup)
        stack.addArrangedSubview(intervalRow)

        // Font
        let fontRow = makeRow("Font:")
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

        let sizeLabel = makeLabel("Size:")
        fontRow.addArrangedSubview(sizeLabel)
        sizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for size in [7, 8, 9, 10, 11, 12] {
            sizePopup.addItem(withTitle: "\(size)")
        }
        sizePopup.target = self
        sizePopup.action = #selector(sizeChanged)
        fontRow.addArrangedSubview(sizePopup)
        stack.addArrangedSubview(fontRow)

        let desc = NSTextField(wrappingLabelWithString: "Core Grid shows a small square for each CPU core. Percentage shows overall CPU utilization.")
        desc.isEditable = false
        desc.textColor = .secondaryLabelColor
        desc.preferredMaxLayoutWidth = 360
        stack.addArrangedSubview(desc)

        let restoreButton = NSButton(title: "Restore Defaults", target: self, action: #selector(restoreDefaults))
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
        colorStyleSegment.selectedSegment = s.coreColorStyle.rawValue

        let rowIdx = max(0, min(s.coreGridRows - 1, 3))
        gridRowsPopup.selectItem(at: rowIdx)

        let intervalIdx = Self.intervalOptions.firstIndex(where: { $0.value == s.cpuUpdateInterval }) ?? 5
        intervalPopup.selectItem(at: intervalIdx)

        if let name = s.cpuFontName, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }

        let sizeIdx = [7, 8, 9, 10, 11, 12].firstIndex(of: Int(s.cpuFontSize)) ?? 2
        sizePopup.selectItem(at: sizeIdx)

        updateEnabled()
    }

    private func updateEnabled() {
        let enabled = showCheckbox.state == .on
        displayModeSegment.isEnabled = enabled
        intervalPopup.isEnabled = enabled
        fontPopup.isEnabled = enabled
        sizePopup.isEnabled = enabled
        let isCoreGrid = displayModeSegment.selectedSegment == CPUDisplayMode.coreGrid.rawValue
        colorStyleSegment.isEnabled = enabled && isCoreGrid
        colorStyleLabel.textColor = (enabled && isCoreGrid) ? .labelColor : .disabledControlTextColor
        gridRowsPopup.isEnabled = enabled && isCoreGrid
        gridRowsLabel.textColor = (enabled && isCoreGrid) ? .labelColor : .disabledControlTextColor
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

    @objc private func gridRowsChanged() {
        Settings.shared.coreGridRows = gridRowsPopup.indexOfSelectedItem + 1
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
        let sizes: [CGFloat] = [7, 8, 9, 10, 11, 12]
        Settings.shared.cpuFontSize = sizes[sizePopup.indexOfSelectedItem]
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreCPUDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
