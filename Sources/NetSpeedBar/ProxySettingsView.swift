import AppKit

final class ProxySettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var modeSegment: NSSegmentedControl!
    private var socketPathField: NSTextField!
    private var urlField: NSTextField!
    private var secretField: NSSecureTextField!
    private var intervalPopup: NSPopUpButton!
    private var hideOfflineCheckbox: NSButton!
    private var displaySegment: NSSegmentedControl!
    private var layoutSegment: NSSegmentedControl!
    private var showLabelCheckbox: NSButton!
    private var showModeIconCheckbox: NSButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private var decimalsPopup: NSPopUpButton!
    private var intDigitsPopup: NSPopUpButton!
    private var unitSizePopup: NSPopUpButton!
    private var socketRow: NSStackView!
    private var urlRow: NSStackView!
    private var availableFonts: [String] = []

    /// 代理通过长连接订阅 + 定时拉取，刷新间隔选项更粗
    private static let proxyIntervalOptions: [(label: String, value: Double)] = [
        ("1s", 1.0), ("2s", 2.0), ("3s", 3.0), ("5s", 5.0), ("10s", 10.0),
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
        // 显示开关 + 说明
        showCheckbox = makeCheckbox(L("Show Proxy Speed in Menu Bar"), target: self, action: #selector(showChanged))
        let note = makeNote(L("Reads live traffic from a mihomo (Clash) core via its RESTful API (e.g. Clash Verge Rev, Mihomo Party)."))
        addSection(title: L("General"), rows: [showCheckbox, note])

        // 控制器连接（内容）
        modeSegment = makeSegmented(
            [L("Unix Socket"), L("HTTP (TCP)")],
            target: self,
            action: #selector(modeChanged)
        )
        socketPathField = makeTextField(width: 260, target: self, action: #selector(socketChanged))
        socketPathField.placeholderString = "/tmp/verge/verge-mihomo.sock"
        socketRow = makeRow(L("Socket Path:"), control: socketPathField)

        urlField = makeTextField(width: 260, target: self, action: #selector(urlChanged))
        urlField.placeholderString = "http://127.0.0.1:9090"
        urlRow = makeRow(L("Controller URL:"), control: urlField)

        secretField = NSSecureTextField(string: "")
        secretField.placeholderString = L("optional API secret")
        secretField.target = self
        secretField.action = #selector(secretChanged)
        NSLayoutConstraint.activate([
            secretField.widthAnchor.constraint(equalToConstant: 260),
        ])

        hideOfflineCheckbox = makeCheckbox(
            L("Hide component when disconnected"),
            target: self,
            action: #selector(hideOfflineChanged)
        )
        showModeIconCheckbox = makeCheckbox(L("Show mode icon"), target: self, action: #selector(showModeIconChanged))

        addSection(title: L("Controller:"), rows: [
            makeRow(L("Connection:"), control: modeSegment),
            socketRow,
            urlRow,
            makeRow(L("Secret:"), control: secretField),
            hideOfflineCheckbox,
            showModeIconCheckbox,
        ])

        // 内容样式：速度显示方式
        displaySegment = makeSegmented(
            [L("Up / Down"), L("Combined")],
            target: self,
            action: #selector(displayChanged)
        )
        showLabelCheckbox = makeCheckbox(L("Show \"proxy\" label"), target: self, action: #selector(showLabelChanged))
        addSection(title: L("Content"), rows: [
            makeRow(L("Speed Display:"), control: displaySegment),
            showLabelCheckbox,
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
        let interval = makeOptionRow(
            L("Poll Interval:"),
            items: Self.proxyIntervalOptions.map { $0.label },
            target: self,
            action: #selector(intervalChanged)
        )
        intervalPopup = interval.popup
        addSection(title: L("Update Interval:"), rows: [interval.row])

        addRestoreButton(action: #selector(restoreDefaults))
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showProxy ? .on : .off
        modeSegment.selectedSegment = s.proxyControllerMode.rawValue
        socketPathField.stringValue = s.proxySocketPath
        urlField.stringValue = s.proxyControllerURL
        secretField.stringValue = s.proxySecret
        let idx = Self.proxyIntervalOptions.firstIndex(where: { $0.value == s.proxyConnectionsInterval }) ?? 1
        intervalPopup.selectItem(at: idx)
        hideOfflineCheckbox.state = s.proxyHideWhenOffline ? .on : .off
        displaySegment.selectedSegment = s.proxyDisplayMode.rawValue
        layoutSegment.selectedSegment = s.proxyLayoutStyle.rawValue
        showLabelCheckbox.state = s.proxyShowLabel ? .on : .off
        showModeIconCheckbox.state = s.proxyShowModeIcon ? .on : .off

        selectFont(fontPopup, name: s.proxyFontName, availableFonts: availableFonts)
        selectFontSize(sizePopup, size: s.proxyFontSize)
        selectPrecision(
            decimals: decimalsPopup, decimalsValue: s.proxyDecimals,
            intDigits: intDigitsPopup, intDigitsValue: s.proxyIntDigits,
            unitSize: unitSizePopup, unitSizeValue: s.proxyUnitFontSize
        )

        updateEnabled()
    }

    override func updatePreview() {
        let s = Settings.shared
        guard s.showProxy else {
            setPreviewMessage(L("Not available"))
            return
        }
        let ctx = ComponentRenderer.ProxyContext(status: PreviewSamples.proxy)
        setPreviewImage(ComponentRenderer.renderProxy(ctx: ctx, menuBarHeight: PreviewLayout.menuBarHeight))
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        let on = showCheckbox.state == .on
        let isSocket = Settings.shared.proxyControllerMode == .unixSocket

        socketRow.isHidden = !isSocket
        urlRow.isHidden = isSocket

        modeSegment.isEnabled = on
        socketPathField.isEnabled = on
        urlField.isEnabled = on
        secretField.isEnabled = on
        intervalPopup.isEnabled = on
        hideOfflineCheckbox.isEnabled = on
        showModeIconCheckbox.isEnabled = on
        displaySegment.isEnabled = on
        layoutSegment.isEnabled = on
        showLabelCheckbox.isEnabled = on
        fontPopup.isEnabled = on
        sizePopup.isEnabled = on
        decimalsPopup.isEnabled = on
        intDigitsPopup.isEnabled = on
        unitSizePopup.isEnabled = on
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showProxy = showCheckbox.state == .on
        updateEnabled()
        updatePreview()
    }

    @objc private func modeChanged() {
        Settings.shared.proxyControllerMode = ProxyControllerMode(rawValue: modeSegment.selectedSegment) ?? .unixSocket
        updateEnabled()
    }

    @objc private func socketChanged() {
        Settings.shared.proxySocketPath = socketPathField.stringValue
    }

    @objc private func urlChanged() {
        Settings.shared.proxyControllerURL = urlField.stringValue
    }

    @objc private func secretChanged() {
        Settings.shared.proxySecret = secretField.stringValue
    }

    @objc private func intervalChanged() {
        Settings.shared.proxyConnectionsInterval = Self.proxyIntervalOptions[intervalPopup.indexOfSelectedItem].value
    }

    @objc private func hideOfflineChanged() {
        Settings.shared.proxyHideWhenOffline = hideOfflineCheckbox.state == .on
        updatePreview()
    }

    @objc private func displayChanged() {
        Settings.shared.proxyDisplayMode = ProxyDisplayMode(rawValue: displaySegment.selectedSegment) ?? .upDown
        updatePreview()
    }

    @objc private func layoutChanged() {
        Settings.shared.proxyLayoutStyle = LayoutStyle(rawValue: layoutSegment.selectedSegment) ?? .vertical
        updatePreview()
    }

    @objc private func showLabelChanged() {
        Settings.shared.proxyShowLabel = showLabelCheckbox.state == .on
        updatePreview()
    }

    @objc private func showModeIconChanged() {
        Settings.shared.proxyShowModeIcon = showModeIconCheckbox.state == .on
        updatePreview()
    }

    @objc private func fontChanged() {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.proxyFontName = idx == 0 ? nil : availableFonts[idx - 1]
        updatePreview()
    }

    @objc private func sizeChanged() {
        Settings.shared.proxyFontSize = CGFloat(Settings.fontSizeOptions[sizePopup.indexOfSelectedItem])
        updatePreview()
    }

    @objc private func decimalsChanged() {
        Settings.shared.proxyDecimals = Settings.decimalsOptions[decimalsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func intDigitsChanged() {
        Settings.shared.proxyIntDigits = Settings.intDigitsOptions[intDigitsPopup.indexOfSelectedItem]
        updatePreview()
    }

    @objc private func unitSizeChanged() {
        let idx = unitSizePopup.indexOfSelectedItem
        Settings.shared.proxyUnitFontSize = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
        updatePreview()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreProxyDefaults()
        reloadFromSettings()
    }
}
