import AppKit

final class ClockSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var use24HourCheckbox: NSButton!
    private var showAMPMCheckbox: NSButton!
    private var showWeekdayCheckbox: NSButton!
    private var showDateCheckbox: NSButton!
    private var showSecondsCheckbox: NSButton!
    private var flashCheckbox: NSButton!
    private var layoutSegment: NSSegmentedControl!
    private var customFormatField: NSTextField!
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
        // 显示开关
        showCheckbox = makeCheckbox(L("Show Clock in Menu Bar"), target: self, action: #selector(showChanged))
        addSection(title: L("General"), rows: [showCheckbox])

        // 内容样式
        use24HourCheckbox = makeCheckbox(L("Use 24-hour time"), target: self, action: #selector(anyToggle))
        showAMPMCheckbox = makeCheckbox(L("Show AM/PM (12-hour)"), target: self, action: #selector(anyToggle))
        showWeekdayCheckbox = makeCheckbox(L("Show weekday"), target: self, action: #selector(anyToggle))
        showDateCheckbox = makeCheckbox(L("Show date"), target: self, action: #selector(anyToggle))
        showSecondsCheckbox = makeCheckbox(L("Show seconds"), target: self, action: #selector(anyToggle))
        flashCheckbox = makeCheckbox(L("Flash separator (:)"), target: self, action: #selector(anyToggle))

        addSection(title: L("Content"), rows: [
            use24HourCheckbox,
            showAMPMCheckbox,
            showWeekdayCheckbox,
            showDateCheckbox,
            showSecondsCheckbox,
            flashCheckbox,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Two Lines"), L("One Line")],
            target: self,
            action: #selector(layoutChanged)
        )
        customFormatField = makeTextField(width: 220, target: self, action: #selector(customFormatChanged))
        customFormatField.placeholderString = L("e.g. EEE HH:mm  (empty = use options)")

        addSection(title: L("Layout"), rows: [
            makeRow(L("Layout:"), control: layoutSegment),
            makeRow(L("Custom Format:"), control: customFormatField),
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

        showCheckbox.state = s.showClock ? .on : .off
        use24HourCheckbox.state = s.clockUse24Hour ? .on : .off
        showAMPMCheckbox.state = s.clockShowAMPM ? .on : .off
        showWeekdayCheckbox.state = s.clockShowWeekday ? .on : .off
        showDateCheckbox.state = s.clockShowDate ? .on : .off
        showSecondsCheckbox.state = s.clockShowSeconds ? .on : .off
        flashCheckbox.state = s.clockFlashSeparator ? .on : .off
        layoutSegment.selectedSegment = s.clockLayoutStyle == .vertical ? 0 : 1
        customFormatField.stringValue = s.clockCustomFormat

        selectFont(fontPopup, name: s.clockFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.clockFontSize)

        updateEnabled()
    }

    override func updatePreview() {
        guard Settings.shared.showClock else {
            setPreviewMessage(L("Not available"))
            return
        }
        setPreviewImage(ComponentRenderer.renderClock(text: PreviewSamples.clockText(), menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        let hasCustom = !customFormatField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        // 自定义格式接管全部时间组合，此时这些选项无意义
        let useOptions = on && !hasCustom

        use24HourCheckbox.isEnabled = useOptions
        showWeekdayCheckbox.isEnabled = useOptions
        showDateCheckbox.isEnabled = useOptions
        showSecondsCheckbox.isEnabled = useOptions
        showAMPMCheckbox.isEnabled = useOptions && use24HourCheckbox.state == .off

        flashCheckbox.isEnabled = on
        layoutSegment.isEnabled = useOptions
        customFormatField.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showClock = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    /// 一次性写入所有时间选项。
    ///
    /// 基类会把批量写入产生的多条 `postChange()` 合并到下一次 runloop 再重载控件，
    /// 因此不会出现"第一次写入就同步回读、把后面的勾选回退"的中间态问题。
    @objc private func anyToggle() {
        let s = Settings.shared
        s.clockUse24Hour = use24HourCheckbox.state == .on
        s.clockShowAMPM = showAMPMCheckbox.state == .on
        s.clockShowWeekday = showWeekdayCheckbox.state == .on
        s.clockShowDate = showDateCheckbox.state == .on
        s.clockShowSeconds = showSecondsCheckbox.state == .on
        s.clockFlashSeparator = flashCheckbox.state == .on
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
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.clockFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreClockDefaults()
        reloadFromSettings()
    }
}
