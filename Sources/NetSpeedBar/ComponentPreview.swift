import AppKit

/// 设置页预览用的样例数据。
///
/// 与真实监控数据同类型，但取值固定，保证预览不会随实时负载跳动。
enum PreviewSamples {

    // MARK: - Network

    static let networkUpSpeed: Double = 1.2 * 1024          // 1.2 KB/s
    static let networkDownSpeed: Double = 3.4 * 1024 * 1024 // 3.4 MB/s

    static func networkSymbols() -> (up: String, down: String) {
        Settings.shared.resolvedSymbols
    }

    // MARK: - CPU

    static let cpuUsage: Double = 42

    /// 按真实拓扑生成有梯度的每核负载；无拓扑信息时退回 8 核
    static var cpuPerCoreUsage: [Double] {
        let topo = CPUMonitor.topology
        let pCount = topo.pCoreCount > 0 ? topo.pCoreCount : 8
        let eCount = CPUMonitor.hasHeterogeneousCores ? topo.eCoreCount : 0

        var usages: [Double] = []
        usages.reserveCapacity(pCount + eCount)
        for i in 0..<pCount {
            usages.append(Double(20 + (i * 37) % 65))
        }
        for i in 0..<eCount {
            usages.append(Double(10 + (i * 53) % 40))
        }
        return usages
    }

    // MARK: - Power

    /// 未充电、78% 电量、约 12W
    static let power = ComponentRenderer.PowerContext(
        watts: 12.3,
        percentage: 78,
        charging: false,
        adapterConnected: false,
        lowPowerMode: false
    )

    // MARK: - Wi-Fi

    static let wifi = WiFiSample(
        timestamp: 0,
        isPresent: true,
        isPoweredOn: true,
        isConnected: true,
        state: .connected,
        ipAddress: "192.168.1.42",
        errorMessage: nil,
        rssi: -54,
        signalBars: 3,
        signalPercent: 72,
        ssid: "Home-5G",
        txRate: 866.0,
        channelInfo: "149",
        security: "WPA3"
    )

    // MARK: - Volume

    static let volume = VolumeSample(
        timestamp: 0,
        isPresent: true,
        deviceID: 0,
        kind: .builtInSpeaker,
        deviceName: "Built-in Speakers",
        volume: 0.65,
        isMuted: false,
        hasVolumeControl: true,
        isVolumeSettable: true,
        sampleRate: 48000
    )

    // MARK: - Proxy

    /// 已连接、rule 模式、上下行约 860 KB/s
    static let proxy = ProxyStatus(connected: true,
                                   traffic: ProxyTraffic(up: 128 * 1024, down: 880 * 1024),
                                   uploadTotal: 3.4 * 1024 * 1024 * 1024,
                                   downloadTotal: 41.2 * 1024 * 1024 * 1024,
                                   connectionCount: 24,
                                   memory: 62 * 1024 * 1024,
                                   version: "1.18.0",
                                   mode: "rule",
                                   lastError: "")

    // MARK: - IME

    static let ime = IMESample(
        timestamp: 0,
        id: "com.apple.keylayout.ABC",
        localizedName: "ABC",
        shortName: "ABC",
        isCJK: false
    )

    // MARK: - Now Playing

    static let nowPlaying = NowPlayingSample(
        timestamp: CFAbsoluteTimeGetCurrent(),
        title: "Shape of You",
        artist: "Ed Sheeran",
        album: "÷ (Divide)",
        artwork: nil,
        duration: 234,
        elapsed: 71,
        rate: 1.0,
        isPlaying: true,
        appPID: 0,
        appDisplayName: "Music"
    )

    // MARK: - Clock

    static func clockText() -> String {
        ClockFormatter.previewText()
    }
}

/// 菜单栏高度，用于预览渲染
enum PreviewLayout {
    /// 固定预览高度，避免跟随用户屏幕菜单栏高度造成跳变
    static let menuBarHeight: CGFloat = 22
}

/// 组件预览渲染：把 `ComponentRenderer` 的真实渲染结果按当前组件顺序拼成一条。
///
/// 与 `StatusBarController.renderCombined` 使用同一套 `ComponentRenderer`，
/// 因此 General 页预览即菜单栏组合模式的真实效果。
enum ComponentPreview {

    /// 单个组件的预览图；`ignoreEnabled` 为 false 时，未启用的组件返回 nil（供 General 组合预览使用）。
    static func image(for id: String, ignoreEnabled: Bool = false) -> NSImage? {
        let s = Settings.shared
        let h = PreviewLayout.menuBarHeight

        switch id {
        case "network":
            guard ignoreEnabled || s.showNetwork else { return nil }
            let ctx = ComponentRenderer.NetworkContext(
                upSpeed: PreviewSamples.networkUpSpeed,
                downSpeed: PreviewSamples.networkDownSpeed,
                symbols: PreviewSamples.networkSymbols()
            )
            return ComponentRenderer.renderNetwork(ctx: ctx, menuBarHeight: h)

        case "cpu":
            guard ignoreEnabled || s.showCPU else { return nil }
            if s.cpuDisplayMode == .coreGrid {
                let ctx = ComponentRenderer.CPUContext(usage: 0, perCoreUsage: PreviewSamples.cpuPerCoreUsage)
                return ComponentRenderer.renderCoreGrid(ctx: ctx, menuBarHeight: h)
            }
            let ctx = ComponentRenderer.CPUContext(usage: PreviewSamples.cpuUsage, perCoreUsage: [])
            return ComponentRenderer.renderCPU(ctx: ctx, menuBarHeight: h)

        case "power":
            guard ignoreEnabled || s.showPower else { return nil }
            return ComponentRenderer.renderPower(ctx: PreviewSamples.power, menuBarHeight: h).image

        case "clock":
            guard ignoreEnabled || s.showClock else { return nil }
            return ComponentRenderer.renderClock(text: PreviewSamples.clockText(), menuBarHeight: h)

        case "wifi":
            guard ignoreEnabled || s.showWiFi else { return nil }
            let ctx = ComponentRenderer.WiFiContext(sample: PreviewSamples.wifi)
            return ComponentRenderer.renderWiFi(ctx: ctx, menuBarHeight: h)

        case "volume":
            guard ignoreEnabled || s.showVolume else { return nil }
            let ctx = ComponentRenderer.VolumeContext(sample: PreviewSamples.volume)
            return ComponentRenderer.renderVolume(ctx: ctx, menuBarHeight: h)

        case "proxy":
            guard ignoreEnabled || s.showProxy else { return nil }
            let ctx = ComponentRenderer.ProxyContext(status: PreviewSamples.proxy)
            return ComponentRenderer.renderProxy(ctx: ctx, menuBarHeight: h)

        case "ime":
            guard ignoreEnabled || s.showIME else { return nil }
            let ctx = ComponentRenderer.IMEContext(sample: PreviewSamples.ime, systemIcon: IMEMonitor.currentIconImage())
            return ComponentRenderer.renderIME(ctx: ctx, menuBarHeight: h)

        case "nowPlaying":
            guard ignoreEnabled || s.showNowPlaying else { return nil }
            let ctx = ComponentRenderer.NowPlayingContext(sample: PreviewSamples.nowPlaying, freezeScroll: true)
            return ComponentRenderer.renderNowPlaying(ctx: ctx, menuBarHeight: h).image

        default:
            return nil
        }
    }

    /// 按 `Settings.componentOrder` 拼接全部已启用组件。
    ///
    /// - Returns: 组合预览图；没有可用组件时返回 nil。
    static func combined() -> NSImage? {
        let h = PreviewLayout.menuBarHeight
        let gap = Settings.shared.sectionGap

        var images: [NSImage] = []
        var allTemplate = true
        for id in Settings.shared.componentOrder {
            if let image = image(for: id) {
                if !image.isTemplate { allTemplate = false }
                images.append(image)
            }
        }
        guard !images.isEmpty else { return nil }

        var x: CGFloat = 0
        for (i, image) in images.enumerated() {
            x += image.size.width
            if i < images.count - 1 { x += gap }
        }

        return ComponentRenderer.makeBitmapImage(size: NSSize(width: ceil(x), height: h), isTemplate: allTemplate) {
            var cursor: CGFloat = 0
            for (i, image) in images.enumerated() {
                image.draw(at: NSPoint(x: cursor, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
                cursor += image.size.width
                if i < images.count - 1 { cursor += gap }
            }
        }
    }
}
