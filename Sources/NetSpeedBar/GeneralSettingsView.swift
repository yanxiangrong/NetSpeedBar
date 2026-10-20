import AppKit

final class GeneralSettingsView: SettingsFormView {

    private var launchAtLoginCheckbox: NSButton!
    private var separateCheckbox: NSButton!
    private var gapSlider: NSSlider!
    private var gapValueLabel: NSTextField!
    private var unitGapSlider: NSSlider!
    private var unitGapValueLabel: NSTextField!
    private var sectionGapSlider: NSSlider!
    private var sectionGapValueLabel: NSTextField!
    private var systemSpacingPopup: NSPopUpButton!
    private var orderStack: NSStackView!
    private var languagePopup: NSPopUpButton!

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
        "nowPlaying": "Now Playing",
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
        launchAtLoginCheckbox = makeCheckbox(L("Launch at Login"), target: self, action: #selector(launchAtLoginChanged))
        separateCheckbox = makeCheckbox(L("Show as separate menu bar items"), target: self, action: #selector(separateChanged))
        addSection(title: L("General"), rows: [launchAtLoginCheckbox, separateCheckbox])

        // 内容样式：组件顺序
        orderStack = NSStackView()
        orderStack.orientation = .vertical
        orderStack.alignment = .leading
        orderStack.spacing = 4
        let orderNote = makeNote(L("Drag to reorder. Toggle each component in its own tab."))
        let orderContainer = NSStackView()
        orderContainer.orientation = .vertical
        orderContainer.alignment = .leading
        orderContainer.spacing = Self.rowSpacing
        orderContainer.addArrangedSubview(orderStack)
        orderContainer.addArrangedSubview(orderNote)
        addSection(title: L("Component Order:"), content: orderContainer)

        // 布局：全局间距
        gapSlider = makeTickSlider(0...12, value: 4, action: #selector(gapChanged))
        gapValueLabel = makeLabel("4 px")
        let gapRow = makeRow(L("Symbol Gap:"), control: gapSlider)
        gapRow.addArrangedSubview(gapValueLabel)

        unitGapSlider = makeTickSlider(0...12, value: 4, action: #selector(unitGapChanged))
        unitGapValueLabel = makeLabel("4 px")
        let unitGapRow = makeRow(L("Unit Gap:"), control: unitGapSlider)
        unitGapRow.addArrangedSubview(unitGapValueLabel)

        sectionGapSlider = makeTickSlider(0...24, value: 8, action: #selector(sectionGapChanged))
        sectionGapValueLabel = makeLabel("8 px")
        let sectionGapRow = makeRow(L("Component Gap:"), control: sectionGapSlider)
        sectionGapRow.addArrangedSubview(sectionGapValueLabel)

        systemSpacingPopup = makePopup(target: self, action: #selector(systemSpacingChanged))
        for v in Self.systemSpacingOptions {
            systemSpacingPopup.addItem(withTitle: v < 0 ? L("System Default") : "\(v) px")
        }
        let systemSpacingNote = makeNote(L("Applies to all menu bar apps. Log out and back in for the change to fully take effect."))

        let layoutContainer = NSStackView()
        layoutContainer.orientation = .vertical
        layoutContainer.alignment = .leading
        layoutContainer.spacing = Self.rowSpacing
        layoutContainer.addArrangedSubview(gapRow)
        layoutContainer.addArrangedSubview(unitGapRow)
        layoutContainer.addArrangedSubview(sectionGapRow)
        layoutContainer.addArrangedSubview(makeRow(L("System Item Spacing:"), control: systemSpacingPopup))
        layoutContainer.addArrangedSubview(systemSpacingNote)
        addSection(title: L("Layout"), content: layoutContainer)

        // 语言
        languagePopup = makePopup(target: self, action: #selector(languageChanged))
        languagePopup.addItems(withTitles: [L("Follow System"), L("English"), "简体中文"])
        addSection(title: L("Language"), rows: [
            makeRow(L("Interface Language:"), control: languagePopup),
            makeNote(L("Language changes apply immediately across the app.")),
        ])

        // 关于与更新
        let checkUpdateBtn = NSButton(title: L("Check for Updates…"), target: self, action: #selector(checkUpdatesClicked))
        checkUpdateBtn.bezelStyle = .rounded
        let versionLabel = makeLabel(String(format: L("Version %@"), AppUpdater.currentVersion))
        let updateRow = NSStackView()
        updateRow.orientation = .horizontal
        updateRow.spacing = Self.controlSpacing
        updateRow.alignment = .centerY
        updateRow.addArrangedSubview(versionLabel)
        updateRow.addArrangedSubview(checkUpdateBtn)

        addSection(title: L("About"), rows: [
            updateRow
        ])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    private func makeTickSlider(_ range: ClosedRange<Int>, value: Double, action: Selector) -> NSSlider {
        let slider = NSSlider(value: value, minValue: Double(range.lowerBound), maxValue: Double(range.upperBound), target: self, action: action)
        slider.numberOfTickMarks = range.count
        slider.allowsTickMarkValuesOnly = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return slider
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
        separateCheckbox.state = s.separateComponents ? .on : .off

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

    override func updatePreview() {
        // 分离为独立菜单栏项时没有"组合"概念，预览无意义
        if Settings.shared.separateComponents {
            setPreviewMessage(L("Not available"))
            return
        }
        if let image = ComponentPreview.combined() {
            setPreviewImage(image)
        } else {
            setPreviewMessage(L("Not available"))
        }
    }

    // MARK: - Component order UI

    private func rebuildOrderUI() {
        for view in orderStack.arrangedSubviews {
            orderStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let order = Settings.shared.componentOrder
        for (i, id) in order.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = Self.controlSpacing
            row.alignment = .centerY

            let name = Self.componentNames[id].map { L($0) } ?? id
            let label = makeLabel(name)
            label.alignment = .right
            NSLayoutConstraint.activate([
                label.widthAnchor.constraint(equalToConstant: Self.labelColumnWidth),
            ])
            row.addArrangedSubview(label)

            let upBtn = NSButton(title: "▲", target: self, action: #selector(orderMoveUp(_:)))
            upBtn.bezelStyle = .smallSquare
            upBtn.tag = i
            upBtn.isEnabled = i > 0
            upBtn.controlSize = .mini
            row.addArrangedSubview(upBtn)

            let downBtn = NSButton(title: "▼", target: self, action: #selector(orderMoveDown(_:)))
            downBtn.bezelStyle = .smallSquare
            downBtn.tag = i
            downBtn.isEnabled = i < order.count - 1
            downBtn.controlSize = .mini
            row.addArrangedSubview(downBtn)

            orderStack.addArrangedSubview(row)
        }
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
        updatePreview()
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

    @objc private func checkUpdatesClicked() {
        AppUpdater.shared.checkForUpdates(interactive: true)
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreGeneralDefaults()
        reloadFromSettings()
    }
}
