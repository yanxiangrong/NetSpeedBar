import AppKit

final class GeneralSettingsView: NSView {

    private var launchAtLoginCheckbox: NSButton!
    private var separateCheckbox: NSButton!
    private var gapSlider: NSSlider!
    private var gapValueLabel: NSTextField!
    private var unitGapSlider: NSSlider!
    private var unitGapValueLabel: NSTextField!
    private var sectionGapSlider: NSSlider!
    private var sectionGapValueLabel: NSTextField!
    private var systemSpacingPopup: NSPopUpButton!
    private var systemSpacingNote: NSTextField!
    private var orderLabels: [NSTextField] = []
    private var orderMoveUpButtons: [NSButton] = []
    private var orderMoveDownButtons: [NSButton] = []
    private var orderStack: NSStackView!
    private var languagePopup: NSPopUpButton!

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

        launchAtLoginCheckbox = NSButton(checkboxWithTitle: L("Launch at Login"), target: self, action: #selector(launchAtLoginChanged))
        stack.addArrangedSubview(launchAtLoginCheckbox)

        // 界面语言
        let langRow = makeRow(L("Interface Language:"))
        languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        languagePopup.addItem(withTitle: L("Follow System"))
        languagePopup.addItem(withTitle: "English")
        languagePopup.addItem(withTitle: "简体中文")
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        langRow.addArrangedSubview(languagePopup)
        stack.addArrangedSubview(langRow)

        let orderLabel = makeLabel(L("Component Order:"))
        stack.addArrangedSubview(orderLabel)

        orderStack = NSStackView()
        orderStack.orientation = .vertical
        orderStack.spacing = 4
        stack.addArrangedSubview(orderStack)

        separateCheckbox = NSButton(checkboxWithTitle: L("Show as separate menu bar items"), target: self, action: #selector(separateChanged))
        stack.addArrangedSubview(separateCheckbox)

        // 全局间距设置（符号 ↔ 数字）
        let gapRow = makeRow("Symbol Gap:")
        gapSlider = NSSlider(value: 4, minValue: 0, maxValue: 12, target: self, action: #selector(gapChanged))
        gapSlider.numberOfTickMarks = 13
        gapSlider.allowsTickMarkValuesOnly = true
        gapSlider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            gapSlider.widthAnchor.constraint(equalToConstant: 140),
        ])
        gapValueLabel = makeLabel("4 px")
        gapRow.addArrangedSubview(gapSlider)
        gapRow.addArrangedSubview(gapValueLabel)
        stack.addArrangedSubview(gapRow)

        // 全局间距设置（数字 ↔ 单位）
        let unitGapRow = makeRow("Unit Gap:")
        unitGapSlider = NSSlider(value: 4, minValue: 0, maxValue: 12, target: self, action: #selector(unitGapChanged))
        unitGapSlider.numberOfTickMarks = 13
        unitGapSlider.allowsTickMarkValuesOnly = true
        unitGapSlider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            unitGapSlider.widthAnchor.constraint(equalToConstant: 140),
        ])
        unitGapValueLabel = makeLabel("4 px")
        unitGapRow.addArrangedSubview(unitGapSlider)
        unitGapRow.addArrangedSubview(unitGapValueLabel)
        stack.addArrangedSubview(unitGapRow)

        // 全局间距设置（组件 ↔ 组件）
        let sectionGapRow = makeRow("Component Gap:")
        sectionGapSlider = NSSlider(value: 8, minValue: 0, maxValue: 24, target: self, action: #selector(sectionGapChanged))
        sectionGapSlider.numberOfTickMarks = 13
        sectionGapSlider.allowsTickMarkValuesOnly = true
        sectionGapSlider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sectionGapSlider.widthAnchor.constraint(equalToConstant: 140),
        ])
        sectionGapValueLabel = makeLabel("8 px")
        sectionGapRow.addArrangedSubview(sectionGapSlider)
        sectionGapRow.addArrangedSubview(sectionGapValueLabel)
        stack.addArrangedSubview(sectionGapRow)

        // macOS 系统菜单栏项间距
        let sysRow = makeRow(L("System Item Spacing:"))
        systemSpacingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for v in Self.systemSpacingOptions {
            systemSpacingPopup.addItem(withTitle: v < 0 ? L("System Default") : "\(v) px")
        }
        systemSpacingPopup.target = self
        systemSpacingPopup.action = #selector(systemSpacingChanged)
        sysRow.addArrangedSubview(systemSpacingPopup)
        stack.addArrangedSubview(sysRow)

        systemSpacingNote = NSTextField(wrappingLabelWithString: L("Applies to all menu bar apps. Log out and back in for the change to fully take effect."))
        systemSpacingNote.isEditable = false
        systemSpacingNote.textColor = .secondaryLabelColor
        systemSpacingNote.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(systemSpacingNote)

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

    private static let systemSpacingOptions: [Int] = [-1, 0, 2, 4, 6, 8, 10, 12, 16]

    private static let componentNames: [String: String] = [
        "network": "Network Speed",
        "cpu": "CPU Usage",
        "power": "Battery Power",
        "clock": "Clock",
        "wifi": "Wi-Fi",
        "volume": "Volume",
        "proxy": "Proxy Speed",
        "ime": "Input Source",
        "audioVisualizer": "Audio Visualizer",
    ]

    private func rebuildOrderUI() {
        for view in orderStack.arrangedSubviews {
            orderStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        orderLabels.removeAll()
        orderMoveUpButtons.removeAll()
        orderMoveDownButtons.removeAll()

        let order = Settings.shared.componentOrder
        for (i, id) in order.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .centerY

            let name = Self.componentNames[id].map { L($0) } ?? id
            let label = makeLabel(name)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.widthAnchor.constraint(equalToConstant: 120),
            ])
            row.addArrangedSubview(label)
            orderLabels.append(label)

            let upBtn = NSButton(title: "▲", target: self, action: #selector(orderMoveUp(_:)))
            upBtn.bezelStyle = .smallSquare
            upBtn.tag = i
            upBtn.isEnabled = i > 0
            upBtn.controlSize = .mini
            row.addArrangedSubview(upBtn)
            orderMoveUpButtons.append(upBtn)

            let downBtn = NSButton(title: "▼", target: self, action: #selector(orderMoveDown(_:)))
            downBtn.bezelStyle = .smallSquare
            downBtn.tag = i
            downBtn.isEnabled = i < order.count - 1
            downBtn.controlSize = .mini
            row.addArrangedSubview(downBtn)
            orderMoveDownButtons.append(downBtn)

            orderStack.addArrangedSubview(row)
        }
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        return label
    }

    private func loadSettings() {
        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
        separateCheckbox.state = Settings.shared.separateComponents ? .on : .off
        let s = Settings.shared
        switch s.appLanguage {
        case .system: languagePopup.selectItem(at: 0)
        case .english: languagePopup.selectItem(at: 1)
        case .chinese: languagePopup.selectItem(at: 2)
        }
        gapSlider.doubleValue = Double(s.componentGap)
        gapValueLabel.stringValue = "\(Int(s.componentGap)) px"
        unitGapSlider.doubleValue = Double(s.unitGap)
        unitGapValueLabel.stringValue = "\(Int(s.unitGap)) px"
        sectionGapSlider.doubleValue = Double(s.sectionGap)
        sectionGapValueLabel.stringValue = "\(Int(s.sectionGap)) px"
        let spacingIdx = Self.systemSpacingOptions.firstIndex(of: s.systemItemSpacing) ?? 0
        systemSpacingPopup.selectItem(at: spacingIdx)
        rebuildOrderUI()
    }

    // MARK: - Actions

    @objc private func gapChanged() {
        let value = CGFloat(Int(gapSlider.doubleValue))
        Settings.shared.componentGap = value
        gapValueLabel.stringValue = "\(Int(value)) px"
    }

    @objc private func unitGapChanged() {
        let value = CGFloat(Int(unitGapSlider.doubleValue))
        Settings.shared.unitGap = value
        unitGapValueLabel.stringValue = "\(Int(value)) px"
    }

    @objc private func sectionGapChanged() {
        let value = CGFloat(Int(sectionGapSlider.doubleValue))
        Settings.shared.sectionGap = value
        sectionGapValueLabel.stringValue = "\(Int(value)) px"
    }

    @objc private func systemSpacingChanged() {
        Settings.shared.systemItemSpacing = Self.systemSpacingOptions[systemSpacingPopup.indexOfSelectedItem]
    }

    @objc private func launchAtLoginChanged() {
        LaunchAtLoginManager.toggle()
        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    @objc private func separateChanged() {
        Settings.shared.separateComponents = separateCheckbox.state == .on
    }

    @objc private func languageChanged() {
        let lang: AppLanguage
        switch languagePopup.indexOfSelectedItem {
        case 1: lang = .english
        case 2: lang = .chinese
        default: lang = .system
        }
        Settings.shared.appLanguage = lang
        // 通知设置窗口重建全部标签页/工具栏文案
        NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
    }

    @objc private func orderMoveUp(_ sender: NSButton) {
        var order = Settings.shared.componentOrder
        let i = sender.tag
        guard i > 0 else { return }
        order.swapAt(i, i - 1)
        Settings.shared.componentOrder = order
        rebuildOrderUI()
    }

    @objc private func orderMoveDown(_ sender: NSButton) {
        var order = Settings.shared.componentOrder
        let i = sender.tag
        guard i < order.count - 1 else { return }
        order.swapAt(i, i + 1)
        Settings.shared.componentOrder = order
        rebuildOrderUI()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreGeneralDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
