import AppKit

final class IMESettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var showLabelCheckbox: NSButton!
    private var iconStyleSegment: NSSegmentedControl!
    private var currentLabel: NSTextField!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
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
        // 显示开关 + 能力（当前输入法）
        showCheckbox = makeCheckbox(L("Show Input Source in Menu Bar"), target: self, action: #selector(showChanged))
        currentLabel = makeLabel("—")
        addSection(title: L("General"), rows: [
            showCheckbox,
            makeRow(L("Current:"), control: currentLabel),
        ])

        // 内容样式
        showLabelCheckbox = makeCheckbox(L("Show input source name"), target: self, action: #selector(showLabelChanged))
        iconStyleSegment = makeSegmented(
            [L("System Icon"), L("Custom")],
            target: self,
            action: #selector(iconStyleChanged)
        )
        let note = makeNote(L("Input source switches instantly on system events. Click the menu-bar item to cycle input sources."))

        addSection(title: L("Content"), rows: [
            showLabelCheckbox,
            makeRow(L("Icon Style:"), control: iconStyleSegment),
            note,
        ])

        // 字体
        let font = makeFontRow(
            target: self,
            fontAction: #selector(fontChanged),
            sizeAction: #selector(sizeChanged)
        )
        fontPopup = font.fontPopup
        sizePopup = font.sizePopup
        availableFonts = font.availableFonts
        addSection(title: L("Appearance"), rows: [font.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showIME ? .on : .off
        showLabelCheckbox.state = s.imeShowLabel ? .on : .off
        iconStyleSegment.selectedSegment = s.imeIconStyle.rawValue
        currentLabel.stringValue = IMEMonitor.snapshot()?.localizedName ?? "—"

        selectFont(fontPopup, name: s.imeFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.imeFontSize)

        updateEnabled()
    }

    override func updatePreview() {
        guard Settings.shared.showIME else {
            setPreviewMessage(L("Not available"))
            return
        }
        let sample = IMEMonitor.snapshot() ?? PreviewSamples.ime
        let ctx = ComponentRenderer.IMEContext(sample: sample, systemIcon: IMEMonitor.currentIconImage())
        setPreviewImage(ComponentRenderer.renderIME(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        showLabelCheckbox.isEnabled = on
        iconStyleSegment.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showIME = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func showLabelChanged() {
        Settings.shared.imeShowLabel = showLabelCheckbox.state == .on
        updatePreview()
    }

    @objc private func iconStyleChanged() {
        Settings.shared.imeIconStyle = IMEIconStyle(rawValue: iconStyleSegment.selectedSegment) ?? .custom
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.imeFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.imeFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreIMEDefaults()
        reloadFromSettings()
    }
}
