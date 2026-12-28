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
    private var currentTab = "general"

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
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("NetSpeedBar Settings")
        window.center()
        self.init(window: window)

        window.delegate = self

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

        // 先固定内容宽度再测量高度：含自动换行文字的视图在宽度未定时 fittingSize 高度会算错。
        // 关键：measure 前必须关闭 translatesAutoresizingMaskIntoConstraints，
        // 否则零尺寸 frame 生成的必需约束会把 fittingSize 高度压成 0，导致内容被截断。
        let targetWidth: CGFloat = Self.contentWidth
        newView.translatesAutoresizingMaskIntoConstraints = false
        let widthConstraint = newView.widthAnchor.constraint(equalToConstant: targetWidth)
        widthConstraint.isActive = true
        newView.layoutSubtreeIfNeeded()
        let fittingHeight = newView.fittingSize.height
        widthConstraint.isActive = false
        let newSize = NSSize(width: targetWidth, height: max(200, ceil(fittingHeight)))

        guard let window = window else { return }

        let oldFrame = window.frame
        var newFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: newSize))
        newFrame.origin.x = oldFrame.origin.x
        newFrame.origin.y = oldFrame.maxY - newFrame.height

        window.contentView = newView
        newView.translatesAutoresizingMaskIntoConstraints = true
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
