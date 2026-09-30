import AppKit

final class NetworkSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var symbolPopup: NSPopUpButton!
    private var customRow: NSStackView!
    private var customLabel: NSTextField!
    private var customUpField: NSTextField!
    private var customDownField: NSTextField!
    private var blinkCheckbox: NSButton!
    private var blinkSpeedPopup: NSPopUpButton!
    private var layoutSegment: NSSegmentedControl!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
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
        showCheckbox = makeCheckbox(
            L("Show network speed in the menu bar"),
            target: self,
            action: #selector(showChanged)
        )
        addSection(title: L("General"), rows: [showCheckbox])

        // 内容样式
        let symbolRow = makeRow(L("Symbol Style:"), control: nil)
        symbolPopup = makePopup(target: self, action: #selector(symbolChanged))
        symbolPopup.addItems(withTitles: [
            L("Arrow (↑↓)"), L("Hollow Dot (○)"), L("Solid Dot (●)"),
            L("Custom"), L("None"),
        ])
        symbolRow.addArrangedSubview(symbolPopup)

        customLabel = makeLabel(L("Up:"))
        customUpField = makeTextField(width: 40, target: self, action: #selector(customSymbolChanged))
        customUpField.placeholderString = "↑"
        let downLabel = makeLabel(L("Down:"))
        customDownField = makeTextField(width: 40, target: self, action: #selector(customSymbolChanged))
        customDownField.placeholderString = "↓"

        customRow = NSStackView()
        customRow.orientation = .horizontal
        customRow.spacing = Self.controlSpacing
        customRow.alignment = .centerY
        customRow.addArrangedSubview(customLabel)
        customRow.addArrangedSubview(customUpField)
        customRow.addArrangedSubview(downLabel)
        customRow.addArrangedSubview(customDownField)

        blinkCheckbox = makeCheckbox(L("Blink when active"), target: self, action: #selector(blinkChanged))
        let blinkSpeed = makeOptionRow(
            L("Blink Speed:"),
            items: ["1× (fastest)", "1/2×", "1/3×", "1/4×", "1/5×"],
            target: self,
            action: #selector(blinkSpeedChanged)
        )
        blinkSpeedPopup = blinkSpeed.popup

        let blinkNote = makeNote(L("Blinking redraws the menu bar up to 30 times per second while traffic is active, which increases CPU usage and battery drain. Turn it off to save power."))

        addSection(title: L("Content"), rows: [
            symbolRow, customRow, blinkCheckbox, blinkSpeed.row, blinkNote,
        ])

        // 布局
        layoutSegment = makeSegmented(
            [L("Vertical"), L("Horizontal")],
            target: self,
            action: #selector(layoutChanged)
        )
        addSection(title: L("Layout"), rows: [
            makeRow(L("Layout:"), control: layoutSegment),
        ])

        // 字体与精度
        let font = makeFontRow(
            target: self,
            fontAction: #selector(fontChanged),
            sizeAction: #selector(sizeChanged)
        )
        fontPopup = font.fontPopup
        sizePopup = font.sizePopup
        availableFonts = font.availableFonts

        let precision = makePrecisionRow(
            target: self,
            decimalsAction: #selector(decimalsChanged),
            intDigitsAction: #selector(intDigitsChanged),
            unitSizeAction: #selector(unitSizeChanged)
        )
        decimalsPopup = precision.decimalsPopup
        intDigitsPopup = precision.intDigitsPopup
        unitSizePopup = precision.unitSizePopup

        addSection(title: L("Appearance"), rows: [font.row, precision.row])

        // 刷新间隔
        let interval = makeIntervalRow(target: self, action: #selector(intervalChanged))
        intervalPopup = interval.popup
        addSection(title: L("Update Interval:"), rows: [interval.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showNetwork ? .on : .off

        symbolPopup.selectItem(at: s.symbolStyle.rawValue)
        updateCustomFieldVisibility()
        customUpField.stringValue = s.customUpSymbol
        customDownField.stringValue = s.customDownSymbol

        blinkCheckbox.state = s.blinkEnabled ? .on : .off
        blinkSpeedPopup.selectItem(at: max(0, s.blinkSpeed - 1))
        updateBlinkSpeedEnabled()

        layoutSegment.selectedSegment = s.networkLayoutStyle.rawValue

        selectFont(fontPopup, name: s.fontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.fontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.networkDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.networkIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.networkUnitFontSize
        )

        selectInterval(intervalPopup, value: s.updateInterval)
    }

    override func updatePreview() {
        let s = Settings.shared
        guard s.showNetwork else {
            setPreviewMessage(L("Not available"))
            return
        }
        let ctx = ComponentRenderer.NetworkContext(
            upSpeed: PreviewSamples.networkUpSpeed,
            downSpeed: PreviewSamples.networkDownSpeed,
            symbols: PreviewSamples.networkSymbols()
        )
        setPreviewImage(ComponentRenderer.renderNetwork(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateCustomFieldVisibility() {
        let isCustom = symbolPopup.indexOfSelectedItem == SymbolStyle.custom.rawValue
        customRow.isHidden = !isCustom
    }

    private func updateBlinkSpeedEnabled() {
        let enabled = blinkCheckbox.state == .on
        blinkSpeedPopup.isEnabled = enabled
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showNetwork = showCheckbox.state == .on
        updatePreview()
    }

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

    @objc private func layoutChanged() {
        Settings.shared.networkLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
        updatePreview()
    }

    @objc private func fontChanged() {
        writeFont(fontPopup, availableFonts: availableFonts)
        updatePreview()
    }

    @objc private func sizeChanged() {
        writeFontSize(sizePopup)
        updatePreview()
    }

    @objc private func decimalsChanged() {
        writeDecimals(decimalsPopup, keyPath: \.networkDecimals)
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        writeIntDigits(intDigitsPopup, keyPath: \.networkIntDigits)
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        writeUnitSize(unitSizePopup, keyPath: \.networkUnitFontSize)
        updatePreview()
    }

    @objc private func intervalChanged() {
        writeInterval(intervalPopup, keyPath: \.updateInterval)
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreNetworkDefaults()
        reloadFromSettings()
    }
}
