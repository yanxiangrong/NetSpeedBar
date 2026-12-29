import AppKit

final class SettingsWindowController: NSWindowController, NSWindowDelegate {

    /// 内容宽度。留足 11 个工具栏标签（含英文）完整平铺，避免溢出折叠按钮
    static let contentWidth: CGFloat = 720

    private static var instance: SettingsWindowController?

    private var generalView: GeneralSettingsView!
    private var networkView: NetworkSettingsView!
    private var cpuView: CPUSettingsView!
    private var powerView: PowerSettingsView!
    private var clockView: ClockSettingsView!
    private var wifiView: WiFiSettingsView!
    private var volumeView: VolumeSettingsView!
    private var proxyView: ProxySettingsView!
    private var imeView: IMESettingsView!
    private var audioVisualizerView: AudioVisualizerSettingsView!
    private var nowPlayingView: NowPlayingSettingsView!
    private var scrollView: NSScrollView!
    private var currentTab = "general"

    /// 翻转坐标系容器，确保内容高度小于窗口时仍贴顶对齐
    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    static func show() {
        if let existing = instance {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = SettingsWindowController()
        instance = controller
        NSApp.setActivationPolicy(.regular)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsWindowController.contentWidth, height: 300),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("NetSpeedBar Settings")
        window.contentMinSize = NSSize(width: 520, height: 280)
        window.center()
        self.init(window: window)

        window.delegate = self

        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        window.contentView = scrollView

        generalView = GeneralSettingsView()
        networkView = NetworkSettingsView()
        cpuView = CPUSettingsView()
        powerView = PowerSettingsView()
        clockView = ClockSettingsView()
        wifiView = WiFiSettingsView()
        volumeView = VolumeSettingsView()
        proxyView = ProxySettingsView()
imeView = IMESettingsView()
        audioVisualizerView = AudioVisualizerSettingsView()
        nowPlayingView = NowPlayingSettingsView()
        setupToolbar()
        showTab("general", animate: false)

        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange), name: .appLanguageDidChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func languageDidChange() {
        // 重建工具栏文案与全部标签页视图（视图内静态标签在 setup() 时用 L() 固化，需重建才能刷新）
        window?.title = L("NetSpeedBar Settings")
        if let toolbar = window?.toolbar {
            for item in toolbar.items {
                item.label = Self.toolbarLabel(item.itemIdentifier.rawValue)
            }
        }
        generalView = GeneralSettingsView()
        networkView = NetworkSettingsView()
        cpuView = CPUSettingsView()
        powerView = PowerSettingsView()
        clockView = ClockSettingsView()
        wifiView = WiFiSettingsView()
        volumeView = VolumeSettingsView()
        proxyView = ProxySettingsView()
        imeView = IMESettingsView()
        audioVisualizerView = AudioVisualizerSettingsView()
        nowPlayingView = NowPlayingSettingsView()
        showTab(currentTab, animate: false)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = NSToolbarItem.Identifier("general")
        window?.toolbar = toolbar
        // 图标行位于标题下方（System Settings 风格），留出更多内容空间
        window?.toolbarStyle = .preference
    }

    private func showTab(_ tab: String, animate: Bool = true) {
        currentTab = tab
        let newView: NSView
        switch tab {
        case "network": newView = networkView
        case "cpu": newView = cpuView
        case "power": newView = powerView
        case "clock": newView = clockView
        case "wifi": newView = wifiView
        case "volume": newView = volumeView
        case "proxy": newView = proxyView
        case "ime": newView = imeView
        case "audioVisualizer": newView = audioVisualizerView
        case "nowPlaying": newView = nowPlayingView
        default: newView = generalView
        }

        guard let window = window else { return }

        // 先从旧的 documentView 摘除并固定当前内容宽度测量高度：
        // 切换标签页时保留用户调整过的窗口宽度，高度按内容自适应并限制在屏幕可见高度内。
        newView.removeFromSuperview()
        let currentWidth = window.contentLayoutRect.width
        let targetWidth = max(window.contentMinSize.width, currentWidth > 0 ? currentWidth : Self.contentWidth)
        newView.translatesAutoresizingMaskIntoConstraints = false
        let widthConstraint = newView.widthAnchor.constraint(equalToConstant: targetWidth)
        widthConstraint.isActive = true
        newView.layoutSubtreeIfNeeded()
        let fittingHeight = newView.fittingSize.height
        widthConstraint.isActive = false

        let maxContentHeight: CGFloat
        if let screen = window.screen ?? NSScreen.main {
            let chromeHeight = max(0, window.frame.height - window.contentLayoutRect.height)
            maxContentHeight = max(window.contentMinSize.height, screen.visibleFrame.height - chromeHeight - 20)
        } else {
            maxContentHeight = max(window.contentMinSize.height, ceil(fittingHeight))
        }
        let newSize = NSSize(width: targetWidth, height: max(window.contentMinSize.height, min(ceil(fittingHeight), maxContentHeight)))

        let docView = FlippedDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(newView)
        scrollView.documentView = docView
        NSLayoutConstraint.activate([
            newView.topAnchor.constraint(equalTo: docView.topAnchor),
            newView.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            newView.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            newView.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
        ])
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)

        let oldFrame = window.frame
        var newFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: newSize))
        newFrame.origin.x = oldFrame.origin.x
        newFrame.origin.y = oldFrame.maxY - newFrame.height

        window.setFrame(newFrame, display: true, animate: animate)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Self.instance = nil
    }
}

extension SettingsWindowController: NSToolbarDelegate {

    static func toolbarLabel(_ id: String) -> String {
        switch id {
        case "general": return L("General")
        case "network": return L("Network")
        case "cpu": return L("CPU")
        case "power": return L("Battery")
        case "clock": return L("Clock")
        case "wifi": return L("Wi-Fi")
        case "volume": return L("Volume")
        case "proxy": return L("Proxy")
        case "ime": return L("Input Source")
        case "audioVisualizer": return L("Audio Visualizer")
        case "nowPlaying": return L("Now Playing")
        default: return id
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu"), .init("power"), .init("clock"), .init("wifi"), .init("volume"), .init("proxy"), .init("ime"), .init("audioVisualizer"), .init("nowPlaying")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu"), .init("power"), .init("clock"), .init("wifi"), .init("volume"), .init("proxy"), .init("ime"), .init("audioVisualizer"), .init("nowPlaying")]
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu"), .init("power"), .init("clock"), .init("wifi"), .init("volume"), .init("proxy"), .init("ime"), .init("audioVisualizer"), .init("nowPlaying")]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        let symbol: String
        switch itemIdentifier.rawValue {
        case "general": symbol = "gearshape"
        case "network": symbol = "network"
        case "cpu": symbol = "cpu"
        case "power": symbol = "bolt.fill"
        case "clock": symbol = "clock"
        case "wifi": symbol = "wifi"
        case "volume": symbol = "speaker.wave.2.fill"
        case "proxy": symbol = "shippingbox"
        case "ime": symbol = "keyboard"
        case "audioVisualizer": symbol = "waveform"
        case "nowPlaying": symbol = "music.note"
        default: return nil
        }
        item.label = Self.toolbarLabel(itemIdentifier.rawValue)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(toolbarItemClicked(_:))
        return item
    }

    @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
        showTab(sender.itemIdentifier.rawValue)
    }
}
