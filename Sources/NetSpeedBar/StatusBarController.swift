import AppKit
import CoreAudio
import IOKit.ps

final class StatusBarController: NSObject, NSMenuDelegate {

    private var mainStatusItem: NSStatusItem?
    private var networkStatusItem: NSStatusItem?
    private var cpuStatusItem: NSStatusItem?
    private var powerStatusItem: NSStatusItem?
    private var clockStatusItem: NSStatusItem?
    private var wifiStatusItem: NSStatusItem?
    private var volumeStatusItem: NSStatusItem?
    private var proxyStatusItem: NSStatusItem?
    private var imeStatusItem: NSStatusItem?
    private var audioVisualizerStatusItem: NSStatusItem?
    private var nowPlayingStatusItem: NSStatusItem?

    /// 每个组件独立菜单（分开模式）；合并模式用 combinedMenu
    private var networkMenu: NSMenu!
    private var cpuMenu: NSMenu!
    private var powerMenu: NSMenu!
    private var clockMenu: NSMenu!
    private var wifiMenu: NSMenu!
    private var volumeMenu: NSMenu!
    private var proxyMenu: NSMenu!
    private var imeMenu: NSMenu!
    private var audioVisualizerMenu: NSMenu!
    private var nowPlayingMenu: NSMenu!
    private var combinedMenu: NSMenu!

    private var timer: Timer?

    private var previousSnapshot: NetworkSnapshot?
    private var cumulativeIn: [String: UInt64] = [:]
    private var cumulativeOut: [String: UInt64] = [:]

    private var blinkTimer: Timer?
    private var scrollTimer: Timer?
    private var scrollTimerInterval: Double = 0
    private var upPhase: Double = 0
    private var downPhase: Double = 0
    private var lastUploadSpeed: Double = 0
    private var lastDownloadSpeed: Double = 0
    private var smoothUpFreq: Double = 0
    private var smoothDownFreq: Double = 0
    private var displayUploadSpeed: Double = 0
    private var displayDownloadSpeed: Double = 0
    private var tickCount: Int = 0
    private var accDeltaIn: UInt64 = 0
    private var accDeltaOut: UInt64 = 0
    private var accElapsed: Double = 0

    private var previousCPUSnapshot: CPUSnapshot?
    private var displayCPUUsage: Double = 0
    private var accCPUSnapshots: [CPUSnapshot] = []

    private var previousPerCoreSnapshot: PerCoreCPUSnapshot?
    private var displayPerCoreUsage: [Double] = []
    private var accPerCoreSnapshots: [PerCoreCPUSnapshot] = []

    private var displayEveryN: Int = 8
    private var cpuDisplayEveryN: Int = 8
    private var cpuTickCount: Int = 0

    private var powerTickCount: Int = 0
    private var powerDisplayEveryN: Int = 8
    private var recentPowerWatts: [Double] = []
    private var displayPowerWatts: Double = 0
    private var displayPowerPercentage: Int = 0
    private var displayPowerCharging: Bool = false
    private var displayPowerAdapterConnected: Bool = false
    private var latestPowerSample: PowerSample?
    private var powerHasBattery: Bool = PowerMonitor.hasBattery
    private var powerSourceRunLoop: CFRunLoopSource?
    /// 缓存的低电量模式状态（由 NSProcessInfoPowerStateDidChange 通知实时更新）
    private var lowPowerModeOn: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var imeTickCount: Int = 0
    private var lastNowPlayingProgressRender: CFAbsoluteTime = 0
    private var lastRenderedSymbols: (up: String, down: String)?

    // 分组件位图缓存与脏标记：合并模式下仅重绘数据发生变化的组件
    private var cachedSegments: [String: (image: NSImage, isTemplate: Bool)] = [:]
    private var dirtyComponents: Set<String> = []
    private var combinedNeedsComposite: Bool = true
    private var lastMenuBarHeight: CGFloat = 0
    private var lastBackingScale: CGFloat = 0
    private var lastAppearanceName: NSAppearance.Name?

    // Power animation
    private var powerAnimTimer: Timer?
    private var powerAnimPhase: Int = 0

    // Clock
    private let clockFormatter = ClockFormatter()
    private var clockTickCount: Int = 0
    private var clockFlashOn: Bool = false

    // Wi-Fi
    private var latestWiFiSample: WiFiSample?
    private var wifiHasHardware: Bool = WiFiMonitor.hasWiFi
    private var wifiEventMonitor: WiFiEventMonitor?
    private var wifiConnectingTimer: Timer?
    private var wifiAnimPhase: Int = 0
    private var wifiGraceRecheckWork: DispatchWorkItem?

    // Volume
    private var latestVolumeSample: VolumeSample?
    private var volumeHasDevice: Bool = VolumeMonitor.hasOutputDevice
    private var volumeObserver: VolumeObserverToken?

    // Proxy
    private var proxyMonitor: ProxyMonitor?
    private var proxyStatus: ProxyStatus = ProxyStatus()

    // IME
    private var latestIMESample: IMESample?
    private var imeObserver: NSObjectProtocol?

    // Now Playing
    private var latestNowPlayingSample: NowPlayingSample?
    private var lyricsStore = LyricsStore()
    private var nextLyricWork: DispatchWorkItem?

    // Audio Visualizer
    private var audioTapManager: AudioTapManager?
    private let audioRingBuffer = AudioRingBuffer(capacity: 16384)
    private let audioFFTAnalyzer = AudioFFTAnalyzer()
    private var visualizerTimer: Timer?
    private var visualizerInterval: Double = 0
    private var audioVisualizerInLowPower: Bool = false
    private var audioSilentSince: CFAbsoluteTime = 0
    private var audioPausedForSilence: Bool = false
    private var audioSilencePauseRequireSound: Bool = false
    private var audioSilencePauseSuppressedUntil: CFAbsoluteTime = 0
    private var isScreenLocked: Bool = false
    private var isSystemSleeping: Bool = false
    private static let audioSilencePauseDelay: Double = 15.0
    private var lastVisualizerValues: [Float] = []
    private var lastAudioVisualizerVisible: Bool?

    // GPU CALayer 原生覆盖视图：
    // 1. CoreGridView 提供 0.25s easeOut 过渡动画，更新不触发 button.image 重绘
    // 2. SpectrumView 走 GPU CALayer 合成，60fps 更新不触发 NSStatusItem _updateReplicants 快照风暴
    // 3. NowPlayingMarqueeView 走 GPU CALayer 滚动与卡拉 OK 擦除，不再触发全栏快照
    // 4. NowPlayingProgressView 走 GPU CALayer 进度条与时间文字，不再每 0.5s~1s 触发全栏快照
    // 5. NetworkBlinkOverlayView 走 GPU CALayer 闪烁符号，不再在流量波动时频繁触发全栏快照
    private let coreGridView = CoreGridView()
    private let spectrumView = SpectrumView()
    private let nowPlayingMarqueeView = NowPlayingMarqueeView()
    private let nowPlayingProgressView = NowPlayingProgressView()
    private let networkBlinkOverlayView = NetworkBlinkOverlayView()
    private var coreGridBlocks: [BlockLayout] = []
    private var coreGridWidth: CGFloat = 0
    private var coreGridIsGradient: Bool = false
    private var coreGridConfigKey: String = ""
    private var spectrumWidth: CGFloat = 0
    private var spectrumConfigKey: String = ""
    private var lastCombinedCoreGridOffset: CGFloat?
    private var lastCombinedSpectrumOffset: CGFloat?
    private var lastCombinedNowPlayingOffset: CGFloat?
    private var lastCombinedNetworkOffset: CGFloat?
    private var lastNetworkLockDX: CGFloat = 0
    private var lastNetworkSymbolMetrics: ComponentRenderer.NetworkSymbolSlotMetrics?
    private var lastNowPlayingLockDX: CGFloat = 0
    private var lastNowPlayingMetrics: ComponentRenderer.NowPlayingTitleMetrics?
    private var lastNowPlayingProgressMetrics: ComponentRenderer.NowPlayingProgressMetrics?
    private var lastNowPlayingIsKaraoke: Bool = false
    private var lastNowPlayingRenderedKey: String = ""
    private var lastCombinedImageWidth: CGFloat = 0
    private var isShutDown: Bool = false

    // 组件宽度记忆：防止数字宽度变化导致菜单栏抽动，锁定为历史最大宽度
    private var lockedWidths: [String: CGFloat] = [:]

    override init() {
        super.init()

        buildMenus()
        setupProxyMonitorIfNeeded()
        setupVolumeListenersIfNeeded()
        setupWiFiMonitorIfNeeded()
        setupIMEMonitorIfNeeded()
        setupAudioVisualizerIfNeeded()
        setupNowPlayingMonitorIfNeeded()
        rebuildStatusItems()
        applySettings()
        startTimer()

        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: .settingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(powerStateDidChange),
            name: .NSProcessInfoPowerStateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidLock),
            name: NSNotification.Name("com.apple.screenIsLocked"), object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidUnlock),
            name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemWillSleep),
            name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification, object: nil
        )

        setupPowerSourceNotification()
    }

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        timer?.invalidate(); timer = nil
        blinkTimer?.invalidate(); blinkTimer = nil
        scrollTimer?.invalidate(); scrollTimer = nil
        nowPlayingHideWork?.cancel(); nowPlayingHideWork = nil
        nextLyricWork?.cancel(); nextLyricWork = nil
        LyricsWebSocketServer.shared.onCommand = nil
        LyricsWebSocketServer.shared.stop()
        wifiConnectingTimer?.invalidate(); wifiConnectingTimer = nil
        wifiGraceRecheckWork?.cancel(); wifiGraceRecheckWork = nil
        powerAnimTimer?.invalidate(); powerAnimTimer = nil
        stopVisualizerTimer()
        audioTapManager?.stop()
        proxyMonitor?.stop()
        volumeObserver?.stop()
        wifiEventMonitor?.stop()
        if let token = imeObserver { IMEMonitor.removeObserver(token); imeObserver = nil }
        NowPlayingMonitor.stop()
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let src = powerSourceRunLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
            powerSourceRunLoop = nil
        }
    }

    deinit {
        shutdown()
    }

    // MARK: - Status Items

    private var networkVisible: Bool {
        Settings.shared.showNetwork
    }

    private var powerVisible: Bool {
        Settings.shared.showPower && powerHasBattery
    }

    private var clockVisible: Bool {
        Settings.shared.showClock
    }

    private var wifiVisible: Bool {
        Settings.shared.showWiFi && wifiHasHardware
    }

    private var volumeVisible: Bool {
        Settings.shared.showVolume && volumeHasDevice
    }

    private var proxyVisible: Bool {
        guard Settings.shared.showProxy else { return false }
        if Settings.shared.proxyHideWhenOffline { return proxyStatus.connected }
        return true
    }

    private var imeVisible: Bool {
        Settings.shared.showIME
    }

    private var audioVisualizerVisible: Bool {
        Settings.shared.showAudioVisualizer && AudioTapManager.isSupported
    }

    private var nowPlayingVisible: Bool {
        guard Settings.shared.showNowPlaying else { return false }
        if Settings.shared.nowPlayingHideWhenIdle {
            return latestNowPlayingSample?.isPlaying ?? false
        }
        return true
    }

    private func removeAllStatusItems() {
        coreGridView.removeFromSuperview()
        spectrumView.removeFromSuperview()
        nowPlayingMarqueeView.removeFromSuperview()
        nowPlayingProgressView.removeFromSuperview()
        networkBlinkOverlayView.removeFromSuperview()
        lastCombinedCoreGridOffset = nil
        lastCombinedSpectrumOffset = nil
        lastCombinedNowPlayingOffset = nil
        lastCombinedNetworkOffset = nil
        for item in [mainStatusItem, networkStatusItem, cpuStatusItem, powerStatusItem,
                     clockStatusItem, wifiStatusItem, volumeStatusItem, proxyStatusItem, imeStatusItem, audioVisualizerStatusItem, nowPlayingStatusItem] {
            if let item = item { NSStatusBar.system.removeStatusItem(item) }
        }
        mainStatusItem = nil
        networkStatusItem = nil
        cpuStatusItem = nil
        powerStatusItem = nil
        clockStatusItem = nil
        wifiStatusItem = nil
        volumeStatusItem = nil
        proxyStatusItem = nil
        imeStatusItem = nil
        audioVisualizerStatusItem = nil
        nowPlayingStatusItem = nil
    }

    private func rebuildStatusItems() {
        let settings = Settings.shared
        removeAllStatusItems()

        if settings.separateComponents {
            let order = settings.componentOrder
            for id in order.reversed() {
                switch id {
                case "network":
                    if networkVisible {
                        networkStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        networkStatusItem?.autosaveName = "NetSpeedBar.network"
                        networkStatusItem?.menu = networkMenu
                    }
                case "cpu":
                    if settings.showCPU {
                        cpuStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        cpuStatusItem?.autosaveName = "NetSpeedBar.cpu"
                        cpuStatusItem?.menu = cpuMenu
                    }
                case "power":
                    if powerVisible {
                        powerStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        powerStatusItem?.autosaveName = "NetSpeedBar.power"
                        powerStatusItem?.menu = powerMenu
                    }
                case "clock":
                    if clockVisible {
                        clockStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        clockStatusItem?.autosaveName = "NetSpeedBar.clock"
                        clockStatusItem?.menu = clockMenu
                    }
                case "wifi":
                    if wifiVisible {
                        wifiStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        wifiStatusItem?.autosaveName = "NetSpeedBar.wifi"
                        wifiStatusItem?.menu = wifiMenu
                    }
                case "volume":
                    if volumeVisible {
                        volumeStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        volumeStatusItem?.autosaveName = "NetSpeedBar.volume"
                        volumeStatusItem?.menu = volumeMenu
                    }
                case "proxy":
                    if proxyVisible {
                        proxyStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        proxyStatusItem?.autosaveName = "NetSpeedBar.proxy"
                        proxyStatusItem?.menu = proxyMenu
                    }
                case "ime":
                    if imeVisible {
                        imeStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        imeStatusItem?.autosaveName = "NetSpeedBar.ime"
                        imeStatusItem?.menu = imeMenu
                    }
                case "audioVisualizer":
                    if audioVisualizerVisible {
                        audioVisualizerStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        audioVisualizerStatusItem?.autosaveName = "NetSpeedBar.audioVisualizer"
                        audioVisualizerStatusItem?.menu = audioVisualizerMenu
                    }
                case "nowPlaying":
                    // 只要开关打开就创建 item，播放状态靠 isVisible 切换，
                    // 避免换歌瞬间 remove/重建导致整条菜单栏闪烁
                    if settings.showNowPlaying {
                        nowPlayingStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        nowPlayingStatusItem?.autosaveName = "NetSpeedBar.nowPlaying"
                        nowPlayingStatusItem?.menu = nowPlayingMenu
                        nowPlayingStatusItem?.isVisible = nowPlayingVisible
                    }
                default: break
                }
            }
        } else {
            mainStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            mainStatusItem?.autosaveName = "NetSpeedBar.main"
            mainStatusItem?.menu = combinedMenu
        }
    }

    // MARK: - Menu construction

    private func buildMenus() {
        networkMenu = NSMenu(); networkMenu.delegate = self
        cpuMenu = NSMenu(); cpuMenu.delegate = self
        powerMenu = NSMenu(); powerMenu.delegate = self
        clockMenu = NSMenu(); clockMenu.delegate = self
        wifiMenu = NSMenu(); wifiMenu.delegate = self
        volumeMenu = NSMenu(); volumeMenu.delegate = self
        proxyMenu = NSMenu(); proxyMenu.delegate = self
        imeMenu = NSMenu(); imeMenu.delegate = self
        audioVisualizerMenu = NSMenu(); audioVisualizerMenu.delegate = self
        nowPlayingMenu = NSMenu(); nowPlayingMenu.delegate = self
        combinedMenu = NSMenu(); combinedMenu.delegate = self
    }

    private func setupProxyMonitorIfNeeded() {
        let settings = Settings.shared
        if settings.showProxy {
            if proxyMonitor == nil {
                let monitor = ProxyMonitor(settings: settings)
                monitor.onUpdate = { [weak self] in
                    guard let self = self else { return }
                    self.proxyStatus = monitor.snapshot()
                    let wasVisible = self.proxyStatusItem != nil
                    if settings.proxyHideWhenOffline && wasVisible != self.proxyVisible {
                        self.rebuildStatusItems()
                    }
                    self.markDirty("proxy")
                    self.renderStatusBar()
                }
                proxyMonitor = monitor
                monitor.start(pollInterval: settings.proxyConnectionsInterval)
            }
        } else {
            proxyMonitor?.stop()
            proxyMonitor = nil
            proxyStatus = ProxyStatus()
        }
    }

    private func setupVolumeListenersIfNeeded() {
        volumeObserver?.stop()
        volumeObserver = nil
        guard Settings.shared.showVolume else { return }
        volumeObserver = VolumeMonitor.startObserving { [weak self] sample in
            guard let self = self else { return }
            self.latestVolumeSample = sample
            self.volumeHasDevice = (sample != nil)
            if self.lastShowVolume != self.volumeVisible {
                self.lastShowVolume = self.volumeVisible
                self.rebuildStatusItems()
            }
            self.markDirty("volume")
            self.renderStatusBar()
        }
    }

    /// Wi-Fi 事件监听：用 CoreWLAN + SCDynamicStore + NWPathMonitor 事件替代定时轮询
    private func setupWiFiMonitorIfNeeded() {
        wifiEventMonitor?.stop()
        wifiEventMonitor = nil
        wifiConnectingTimer?.invalidate()
        wifiConnectingTimer = nil
        wifiGraceRecheckWork?.cancel()
        wifiGraceRecheckWork = nil
        guard Settings.shared.showWiFi, WiFiMonitor.hasWiFi else { return }
        let monitor = WiFiEventMonitor { [weak self] in
            self?.refreshWiFiState()
        }
        monitor.start()
        wifiEventMonitor = monitor
        latestWiFiSample = WiFiMonitor.snapshot()
        updateWiFiStateTimers()
    }

    private func refreshWiFiState() {
        guard !isShutDown else { return }
        latestWiFiSample = WiFiMonitor.snapshot()
        updateWiFiStateTimers()
        markDirty("wifi")
        renderStatusBar()
    }

    private func updateWiFiStateTimers() {
        guard wifiVisible, let sample = latestWiFiSample else {
            wifiConnectingTimer?.invalidate()
            wifiConnectingTimer = nil
            wifiAnimPhase = 0
            wifiGraceRecheckWork?.cancel()
            wifiGraceRecheckWork = nil
            return
        }

        if sample.state == .connecting {
            if wifiConnectingTimer == nil {
                let t = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
                    guard let self = self, !self.isShutDown else { return }
                    self.wifiAnimPhase = (self.wifiAnimPhase + 1) % 4
                    self.latestWiFiSample = WiFiMonitor.snapshot()
                    if self.latestWiFiSample?.state != .connecting {
                        self.updateWiFiStateTimers()
                    }
                    self.markDirty("wifi")
                    self.renderStatusBar()
                }
                RunLoop.main.add(t, forMode: .common)
                wifiConnectingTimer = t
            }
        } else {
            wifiConnectingTimer?.invalidate()
            wifiConnectingTimer = nil
            wifiAnimPhase = 0
        }

        // 在刚开机、刚连上 IP 或连接失败 TTL 期间安排一次延迟复检，避免缺少系统事件时漏掉状态转换
        wifiGraceRecheckWork?.cancel()
        wifiGraceRecheckWork = nil
        let recheckDelay: TimeInterval?
        switch sample.state {
        case .connected, .disconnected:
            recheckDelay = 2.3
        case .warning(.connectFailed):
            recheckDelay = 12.3
        default:
            recheckDelay = nil
        }
        if let delay = recheckDelay {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, !self.isShutDown else { return }
                let updated = WiFiMonitor.snapshot()
                if updated?.state != self.latestWiFiSample?.state {
                    self.latestWiFiSample = updated
                    self.updateWiFiStateTimers()
                    self.markDirty("wifi")
                    self.renderStatusBar()
                }
            }
            wifiGraceRecheckWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// 输入法监听：监听系统输入法切换的分布式通知
    private func setupIMEMonitorIfNeeded() {
        if let token = imeObserver { IMEMonitor.removeObserver(token); imeObserver = nil }
        guard Settings.shared.showIME else { return }
        imeObserver = IMEMonitor.addObserver { [weak self] in
            guard let self = self else { return }
            self.latestIMESample = IMEMonitor.snapshot()
            self.markDirty("ime")
            self.renderStatusBar()
        }
        latestIMESample = IMEMonitor.snapshot()
    }

    /// 换歌瞬间 helper 常短暂推送「空 / 未播放」状态，若立即隐藏会让整个组件（分离模式下
    /// 甚至是整条菜单栏）消失再出现。这里给「变不可见」的更新加宽限期，期间恢复播放则取消。
    private static let nowPlayingHideGrace: TimeInterval = 1.2
    private var nowPlayingHideWork: DispatchWorkItem?

    private func applyNowPlayingSample(_ sample: NowPlayingSample?) {
        nowPlayingHideWork?.cancel()
        nowPlayingHideWork = nil

        let previous = latestNowPlayingSample
        let isPlaying = sample?.isPlaying == true
        if isPlaying || previous == nil {
            latestNowPlayingSample = sample
            let settings = Settings.shared
            if settings.nowPlayingLyricsEnabled {
                _ = lyricsStore.handleNowPlayingUpdate(sample)
                LyricsWebSocketServer.shared.handleNowPlayingUpdate(sample, activeLyric: currentActiveLyric())
                scheduleNextLyricTransition()
            }
            lastNowPlayingProgressRender = CFAbsoluteTimeGetCurrent()

            // 若底座位图（播放状态、封面、时长布局）未变化且 CALayer 覆盖视图已挂载，
            // 直接在图层上更新进度条/标题，跳过 markDirty("nowPlaying") 与整栏快照重拍。
            if let prev = previous,
               let cur = sample,
               prev.isPlaying,
               cur.isPlaying,
               nowPlayingVisible,
               nowPlayingMarqueeView.superview != nil,
               lastNowPlayingMetrics != nil,
               (!settings.nowPlayingShowArtwork || prev.artwork === cur.artwork),
               (!settings.nowPlayingShowProgress || (nowPlayingProgressView.superview != nil && lastNowPlayingProgressMetrics != nil)),
               Int(prev.duration.rounded()) == Int(cur.duration.rounded()) {
                if settings.nowPlayingShowProgress {
                    nowPlayingProgressView.update(sample: cur)
                }
                let menuBarHeight = NSStatusBar.system.thickness
                let ctx = makeNowPlayingContext(omitTitle: true, omitProgress: true)
                let expectedText = ComponentRenderer.resolvedNowPlayingText(sample: cur, lyric: ctx.lyric)
                let expectedKaraoke = (ctx.lyric != nil && ctx.lyricProgress != nil)
                if expectedText != lastNowPlayingRenderedKey || expectedKaraoke != lastNowPlayingIsKaraoke {
                    if let metrics = ComponentRenderer.nowPlayingTitleMetrics(ctx: ctx, menuBarHeight: menuBarHeight) {
                        let isKaraoke = (ctx.lyric != nil && metrics.karaokeProgress != nil)
                        lastNowPlayingMetrics = metrics
                        lastNowPlayingIsKaraoke = isKaraoke
                        lastNowPlayingRenderedKey = expectedText
                        nowPlayingMarqueeView.configure(metrics: metrics, isKaraoke: isKaraoke)
                    }
                    updateScrollTimer()
                }
                return
            }

            markDirty("nowPlaying")
            renderStatusBar()
            return
        }

        let pending = sample
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.nowPlayingHideWork = nil
            self.latestNowPlayingSample = pending
            if Settings.shared.nowPlayingLyricsEnabled {
                _ = self.lyricsStore.handleNowPlayingUpdate(pending)
                LyricsWebSocketServer.shared.handleNowPlayingUpdate(pending, activeLyric: self.currentActiveLyric())
                self.scheduleNextLyricTransition()
            }
            self.markDirty("nowPlaying")
            self.renderStatusBar()
        }
        nowPlayingHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.nowPlayingHideGrace, execute: work)
    }

    /// Now Playing 监听：helper 进程流式推送状态变更，无需轮询拉取
    private func setupNowPlayingMonitorIfNeeded() {
        guard Settings.shared.showNowPlaying, NowPlayingMonitor.isSupported else {
            NowPlayingMonitor.stop()
            nowPlayingHideWork?.cancel()
            nowPlayingHideWork = nil
            nextLyricWork?.cancel()
            nextLyricWork = nil
            lyricsStore.clear()
            LyricsWebSocketServer.shared.onCommand = nil
            LyricsWebSocketServer.shared.stop()
            latestNowPlayingSample = nil
            return
        }
        setupLyricsServerIfNeeded()
        NowPlayingMonitor.start { [weak self] sample in
            self?.applyNowPlayingSample(sample)
        }
    }

    private func setupLyricsServerIfNeeded() {
        let settings = Settings.shared
        guard settings.showNowPlaying, settings.nowPlayingLyricsEnabled else {
            nextLyricWork?.cancel()
            nextLyricWork = nil
            lyricsStore.clear()
            LyricsWebSocketServer.shared.onCommand = nil
            if LyricsWebSocketServer.shared.status != .stopped {
                LyricsWebSocketServer.shared.stop()
            }
            return
        }
        LyricsWebSocketServer.shared.onCommand = { [weak self] cmd in
            self?.handleLyricsCommand(cmd)
        }
        LyricsWebSocketServer.shared.handleNowPlayingUpdate(latestNowPlayingSample, activeLyric: currentActiveLyric())
        LyricsWebSocketServer.shared.start(port: settings.nowPlayingLyricsPort)
        scheduleNextLyricTransition()
    }

    private func handleLyricsCommand(_ command: LyricsWebSocketServer.IncomingCommand) {
        guard Settings.shared.showNowPlaying, Settings.shared.nowPlayingLyricsEnabled else { return }
        switch command {
        case .setTimeline(let timeline):
            lyricsStore.setTimeline(timeline, currentSample: latestNowPlayingSample)
        case .clear:
            lyricsStore.clear()
        }
        scheduleNextLyricTransition()
        markDirty("nowPlaying")
        renderStatusBar()
    }

    private func currentActiveLyricState() -> ActiveLyric? {
        guard Settings.shared.nowPlayingLyricsEnabled else { return nil }
        return lyricsStore.activeLyricState(for: latestNowPlayingSample)
    }

    private func currentActiveLyric() -> String? {
        currentActiveLyricState()?.text
    }

    /// 精确调度下一次 LRC 歌词切换（无歌词/暂停/未启用时不占任何定时器）
    private func scheduleNextLyricTransition() {
        nextLyricWork?.cancel()
        nextLyricWork = nil
        guard Settings.shared.showNowPlaying,
              Settings.shared.nowPlayingLyricsEnabled,
              let delay = lyricsStore.delayUntilNextLine(for: latestNowPlayingSample) else {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isShutDown else { return }
            self.nextLyricWork = nil
            self.markDirty("nowPlaying")
            self.renderStatusBar()
            self.scheduleNextLyricTransition()
        }
        nextLyricWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }



    /// 注册 IOKit 电源状态通知：充电器插拔时立即刷新充电图标
    private func setupPowerSourceNotification() {
        // 移除旧的监听
        if let src = powerSourceRunLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
            powerSourceRunLoop = nil
        }
        guard powerHasBattery else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx = ctx else { return }
            let controller = Unmanaged<StatusBarController>.fromOpaque(ctx).takeUnretainedValue()
            controller.onPowerSourceChanged()
        }, context)

        if let src = src {
            powerSourceRunLoop = src.takeRetainedValue()
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSourceRunLoop, .defaultMode)
        }
    }

    private func onPowerSourceChanged() {
        guard powerVisible, let sample = PowerMonitor.snapshot() else { return }
        latestPowerSample = sample
        displayPowerCharging = sample.isCharging
        displayPowerAdapterConnected = sample.isAdapterConnected
        displayPowerPercentage = sample.percentage
        updatePowerAnimTimer()
        markDirty("power")
        renderStatusBar()
    }

    private func updatePowerAnimTimer() {
        let settings = Settings.shared
        let shouldAnimate = !isShutDown
            && !isScreenLocked
            && !isSystemSleeping
            && powerVisible
            && displayPowerCharging
            && settings.powerPercentStyle == .batteryIcon
            && settings.chargingAnimationStyle != .none

        if shouldAnimate {
            if powerAnimTimer == nil {
                let t = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
                    guard let self, !self.isShutDown else { return }
                    self.powerAnimPhase = (self.powerAnimPhase + 1) % 12
                    self.markDirty("power")
                    self.renderStatusBar()
                }
                t.tolerance = 0.08
                RunLoop.main.add(t, forMode: .common)
                powerAnimTimer = t
            }
        } else {
            powerAnimTimer?.invalidate()
            powerAnimTimer = nil
            powerAnimPhase = 0
        }
    }

    @objc private func powerStateDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let enabled = PowerMonitor.isLowPowerMode()
            if enabled != self.lowPowerModeOn {
                self.lowPowerModeOn = enabled
                self.markDirty("power")
                self.renderStatusBar()
            }
        }
    }

    @objc private func screenParametersDidChange() {
        ComponentRenderer.invalidateScreenCache()
        markAllDirty()
        renderStatusBar()
    }

    private func markDirty(_ id: String) {
        dirtyComponents.insert(id)
        combinedNeedsComposite = true
    }

    private func markAllDirty() {
        cachedSegments.removeAll()
        dirtyComponents = ["network", "cpu", "power", "clock", "wifi", "volume", "proxy", "ime", "audioVisualizer", "nowPlaying"]
        combinedNeedsComposite = true
    }

    private func applyImage(_ image: NSImage, to button: NSStatusBarButton?) {
        guard let button = button else { return }
        button.image = image
        // 仅在 title 非空时才清空，避免每帧触发 NSStatusItem _adjustLength / AutoLayout
        if !button.title.isEmpty {
            button.title = ""
        }
    }

    // MARK: - Timers

    // 闪烁开启时的基础采样周期：需要较细粒度以驱动闪烁频率平滑。
    private static let blinkSampleInterval: Double = 0.25
    private static let blinkTickInterval: Double = 1.0 / 30.0
    private static let smoothingFactor: Double = 0.15

    // 实际采样周期。闪烁开启时固定为 blinkSampleInterval；关闭时与各组件的刷新间隔同步
    // （取活跃组件间隔的最大公约数），避免空闲时无谓的高频采样与重绘。
    private var sampleInterval: Double = blinkSampleInterval

    /// 计算与当前活跃组件刷新间隔同步的基础采样周期。
    /// 所有可选间隔都是 0.25 的整数倍，故用 0.25 为单位求最大公约数可无损同步，
    /// 各组件抽取倍数（everyN）仍为精确整数。
    private func computeSampleInterval() -> Double {
        // 闪烁需要细粒度采样来平滑更新闪烁频率
        if Settings.shared.blinkActive { return Self.blinkSampleInterval }

        let settings = Settings.shared
        // 以 0.25s 为单位（tick）收集各活跃组件所需的刷新周期
        let unit = 0.25
        func ticks(_ seconds: Double) -> Int { max(1, Int((seconds / unit).rounded())) }

        var intervals: [Int] = [ticks(settings.updateInterval)] // 网络始终显示
        if settings.showCPU { intervals.append(ticks(settings.cpuUpdateInterval)) }
        if powerVisible { intervals.append(ticks(settings.powerUpdateInterval)) }
        if clockVisible {
            let needsFastClock = settings.clockShowSeconds || settings.clockFlashSeparator
            intervals.append(ticks(needsFastClock ? 0.5 : 1.0))
        }
        if imeVisible { intervals.append(ticks(0.5)) }

        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = intervals.reduce(intervals.first ?? 1) { gcd($0, $1) }
        return Double(max(1, g)) * unit
    }

    private func startTimer() {
        previousSnapshot = NetworkMonitor.snapshot()
        initCPUSnapshots()
        sampleInterval = computeSampleInterval()
        displayEveryN = max(1, Int(Settings.shared.updateInterval / sampleInterval))
        cpuDisplayEveryN = max(1, Int(Settings.shared.cpuUpdateInterval / sampleInterval))
        powerDisplayEveryN = max(1, Int(Settings.shared.powerUpdateInterval / sampleInterval))
        // 让第一次 tick 就触发 CPU 采样显示，不用等满一个完整间隔
        tickCount = displayEveryN
        cpuTickCount = cpuDisplayEveryN
        powerTickCount = powerDisplayEveryN
        timer = Timer.scheduledTimer(withTimeInterval: sampleInterval, repeats: true) { [weak self] _ in
            self?.update()
        }
        timer?.tolerance = sampleInterval * 0.1
    }

    private func initCPUSnapshots() {
        guard Settings.shared.showCPU else { return }
        if Settings.shared.cpuDisplayMode == .coreGrid {
            previousPerCoreSnapshot = CPUMonitor.perCoreSnapshot()
        } else {
            previousCPUSnapshot = CPUMonitor.snapshot()
        }
    }

    // MARK: - Update

    private func update() {
        let current = NetworkMonitor.snapshot()
        guard let previous = previousSnapshot else {
            previousSnapshot = current
            return
        }

        let elapsed = current.timestamp - previous.timestamp
        guard elapsed > 0 else { return }

        let prevByName = Dictionary(previous.interfaces.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })

        var totalDeltaIn: UInt64 = 0
        var totalDeltaOut: UInt64 = 0

        for iface in current.interfaces {
            if let prev = prevByName[iface.name] {
                let deltaIn = iface.bytesIn >= prev.bytesIn ? iface.bytesIn - prev.bytesIn : 0
                let deltaOut = iface.bytesOut >= prev.bytesOut ? iface.bytesOut - prev.bytesOut : 0

                if NetworkMonitor.isDisplayInterface(iface.name) {
                    cumulativeIn[iface.name, default: 0] += deltaIn
                    cumulativeOut[iface.name, default: 0] += deltaOut

                    totalDeltaIn += deltaIn
                    totalDeltaOut += deltaOut
                }
            }
        }

        let downloadSpeed = Double(totalDeltaIn) / elapsed
        let uploadSpeed = Double(totalDeltaOut) / elapsed

        lastUploadSpeed = uploadSpeed
        lastDownloadSpeed = downloadSpeed

        accDeltaIn += totalDeltaIn
        accDeltaOut += totalDeltaOut
        accElapsed += elapsed
        tickCount += 1

        let settings = Settings.shared
        if settings.showCPU {
            if settings.cpuDisplayMode == .coreGrid {
                if let snap = CPUMonitor.perCoreSnapshot() {
                    accPerCoreSnapshots.append(snap)
                    if previousPerCoreSnapshot == nil {
                        previousPerCoreSnapshot = snap
                    }
                }
            } else {
                if let snap = CPUMonitor.snapshot() {
                    accCPUSnapshots.append(snap)
                    if previousCPUSnapshot == nil {
                        previousCPUSnapshot = snap
                    }
                }
            }
        }

        cpuTickCount += 1

        // 电池功率仅在显示周期到期时采样（避免 blinkActive 0.25s 带来 20x IOKit 过采样）
        powerTickCount += 1
        var updatePower = false
        if powerTickCount >= powerDisplayEveryN {
            powerTickCount = 0
            if powerVisible, let sample = PowerMonitor.snapshot() {
                latestPowerSample = sample
                recentPowerWatts.append(sample.watts(for: settings.powerMetric))
                // 滑动平均：保留最近 3 次采样
                if recentPowerWatts.count > 3 {
                    recentPowerWatts.removeFirst(recentPowerWatts.count - 3)
                }
                let fallback = sample.watts(for: settings.powerMetric)
                let avg = recentPowerWatts.isEmpty ? fallback : recentPowerWatts.reduce(0, +) / Double(recentPowerWatts.count)
                displayPowerWatts = avg
                displayPowerPercentage = sample.percentage
                displayPowerCharging = sample.isCharging
                displayPowerAdapterConnected = sample.isAdapterConnected
                updatePowerAnimTimer()
                updatePower = true
            }
        }

        // Wi-Fi 由 CoreWLAN 事件驱动（见 setupWiFiMonitorIfNeeded），不在此轮询

        // Clock：闪烁分隔符或显示秒时需要每秒/每 tick 刷新
        var updateClock = false
        if clockVisible {
            clockTickCount += 1
            let needsFastClock = settings.clockShowSeconds || settings.clockFlashSeparator
            let clockEveryN = needsFastClock ? max(1, Int(0.5 / sampleInterval)) : max(1, Int(1.0 / sampleInterval))
            if clockTickCount >= clockEveryN {
                clockTickCount = 0
                if settings.clockFlashSeparator { clockFlashOn.toggle() } else { clockFlashOn = false }
                updateClock = true
            }
        }


        // 输入法：分布式通知偶发丢失（尤其同一输入法内中/英切换），此处低频轮询兜底
        var updateIME = false
        if imeVisible {
            imeTickCount += 1
            if imeTickCount >= max(1, Int(0.5 / sampleInterval)) {
                imeTickCount = 0
                let latest = IMEMonitor.snapshot()
                if latest?.id != latestIMESample?.id {
                    latestIMESample = latest
                    updateIME = true
                }
            }
        }

        // Now Playing：helper 推送状态更新；播放中优先通过 CALayer 推进进度条/时间（零 button.image 重绘）
        var updateNowPlaying = false
        if settings.showNowPlaying,
           nowPlayingVisible,
           let sample = latestNowPlayingSample,
           sample.isPlaying {
            let now = CFAbsoluteTimeGetCurrent()
            let hasTimes = settings.nowPlayingShowProgress &&
                (settings.nowPlayingLeftTime != .hidden || settings.nowPlayingRightTime != .hidden)
            let minInterval: TimeInterval = hasTimes ? 0.5 : 1.0
            if now - lastNowPlayingProgressRender >= minInterval {
                lastNowPlayingProgressRender = now
                if nowPlayingProgressView.superview != nil && lastNowPlayingProgressMetrics != nil {
                    nowPlayingProgressView.update(sample: sample)
                } else {
                    updateNowPlaying = true
                }
            }
        }

        let updateDisplay = tickCount >= displayEveryN
        if updateDisplay {
            tickCount = 0
            displayDownloadSpeed = accElapsed > 0 ? Double(accDeltaIn) / accElapsed : 0
            displayUploadSpeed = accElapsed > 0 ? Double(accDeltaOut) / accElapsed : 0
            accDeltaIn = 0
            accDeltaOut = 0
            accElapsed = 0
        }

        let updateCPU = cpuTickCount >= cpuDisplayEveryN
        var cpuNeedsBitmapRender = false
        if updateCPU {
            cpuTickCount = 0
            if settings.cpuDisplayMode == .coreGrid {
                if let first = previousPerCoreSnapshot, let last = accPerCoreSnapshots.last {
                    displayPerCoreUsage = CPUMonitor.perCoreUsage(previous: first, current: last)
                    previousPerCoreSnapshot = last
                    // 若 CoreGridView 已配置且已挂载，直接通过 CALayer 过渡动画更新（0.25s easeOut）
                    if settings.showCPU, coreGridView.superview != nil, !coreGridBlocks.isEmpty,
                       coreGridBlocks.count == displayPerCoreUsage.count {
                        coreGridView.update(
                            usages: displayPerCoreUsage,
                            blocks: coreGridBlocks,
                            isGradient: coreGridIsGradient,
                            animated: true
                        )
                    } else {
                        cpuNeedsBitmapRender = true
                    }
                }
                accPerCoreSnapshots.removeAll()
            } else {
                if let first = previousCPUSnapshot, let last = accCPUSnapshots.last {
                    displayCPUUsage = CPUMonitor.usage(previous: first, current: last)
                    previousCPUSnapshot = last
                    cpuNeedsBitmapRender = true
                }
                accCPUSnapshots.removeAll()
            }
        }

        if updateDisplay { markDirty("network") }
        if cpuNeedsBitmapRender { markDirty("cpu") }
        if updatePower { markDirty("power") }
        if updateClock { markDirty("clock") }
        if updateIME { markDirty("ime") }
        if updateNowPlaying { markDirty("nowPlaying") }

        if updateDisplay || cpuNeedsBitmapRender || updatePower || updateClock || updateIME || updateNowPlaying {
            renderStatusBar()
        }

        previousSnapshot = current
    }

    // MARK: - Blink

    private static func blinkFrequency(forSpeed bytesPerSec: Double, speed: Double) -> Double {
        guard bytesPerSec >= 1024 else { return 0 }
        let log = log10(bytesPerSec / 1024)
        let t = min(log / 4.1, 1.0)
        return 0.3 + (14.7 / speed) * t * t * t
    }

    @objc private func blinkTick() {
        let dt = Self.blinkTickInterval
        let speed = Double(max(1, Settings.shared.blinkSpeed))
        let targetUpFreq = Self.blinkFrequency(forSpeed: lastUploadSpeed, speed: speed)
        let targetDownFreq = Self.blinkFrequency(forSpeed: lastDownloadSpeed, speed: speed)

        smoothUpFreq += (targetUpFreq - smoothUpFreq) * Self.smoothingFactor
        smoothDownFreq += (targetDownFreq - smoothDownFreq) * Self.smoothingFactor

        if smoothUpFreq > 0.01 {
            upPhase = (upPhase.isNaN ? 0 : upPhase) + smoothUpFreq * dt
        } else {
            smoothUpFreq = 0
            upPhase = .nan
        }
        if smoothDownFreq > 0.01 {
            downPhase = (downPhase.isNaN ? 0 : downPhase) + smoothDownFreq * dt
        } else {
            smoothDownFreq = 0
            downPhase = .nan
        }
        // 优先走 GPU CALayer 覆盖层：只切换预光栅化符号位图，不触发 button.image 全栏快照
        if networkBlinkOverlayView.superview != nil && lastNetworkSymbolMetrics != nil {
            let state = resolveBlinkState()
            networkBlinkOverlayView.setActive(up: state.upOn, down: state.downOn)
            return
        }
        // 仅在闪烁符号实际发生变化时才标脏并重绘，静止/无流量时零渲染开销
        let symbols = resolveSymbols()
        if lastRenderedSymbols?.up != symbols.up || lastRenderedSymbols?.down != symbols.down {
            markDirty("network")
            renderStatusBar()
        }
    }

    private func startBlinkTimer() {
        guard blinkTimer == nil else { return }
        upPhase = 0
        downPhase = 0
        let t = Timer.scheduledTimer(
            timeInterval: Self.blinkTickInterval,
            target: self,
            selector: #selector(blinkTick),
            userInfo: nil,
            repeats: true
        )
        t.tolerance = Self.blinkTickInterval * 0.1
        blinkTimer = t
        RunLoop.current.add(t, forMode: .common)
    }

    private func stopBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil
    }

    // MARK: - Scrolling title

    /// 超长歌名滚动 / 歌词卡拉 OK 擦除填充驱动定时器：GPU CALayer 驱动，统一 30fps 平滑更新。
    private static let scrollTickInterval: Double = 1.0 / 30.0
    private static let karaokeTickInterval: Double = 1.0 / 30.0

    @objc private func scrollTick() {
        // 优先走 GPU CALayer 覆盖层：只更新 layer 坐标与 mask 宽度，彻底避免 button.image 快照风暴
        guard nowPlayingMarqueeView.superview != nil,
              nowPlayingVisible,
              let sample = latestNowPlayingSample,
              sample.isPlaying else {
            return
        }
        let settings = Settings.shared
        let activeLyric: ActiveLyric? = settings.nowPlayingLyricsEnabled
            ? lyricsStore.activeLyricState(for: sample)
            : nil
        let isKaraoke = settings.nowPlayingLyricsEnabled && settings.nowPlayingLyricsKaraoke && activeLyric?.text != nil
        let expectedText = ComponentRenderer.resolvedNowPlayingText(sample: sample, lyric: activeLyric?.text)
        let wordCount = activeLyric?.words?.count ?? 0
        let cachedWordCount = lastNowPlayingMetrics?.wordSpans?.count ?? 0

        if let m = lastNowPlayingMetrics,
           expectedText == lastNowPlayingRenderedKey,
           isKaraoke == lastNowPlayingIsKaraoke,
           wordCount == cachedWordCount {
            let progress: Double? = isKaraoke ? activeLyric?.progress : nil
            let wordProgresses: [Double]? = isKaraoke ? activeLyric?.words?.map(\.progress) : nil
            let offset = NowPlayingMarqueeView.computeScrollOffset(
                metrics: m,
                isKaraoke: isKaraoke,
                karaokeProgress: progress,
                wordProgresses: wordProgresses
            )
            nowPlayingMarqueeView.updateMotion(offset: offset, karaokeProgress: progress, wordProgresses: wordProgresses)
        } else {
            // 歌词切换或模式变化：仅重光栅化文字 CALayer，仍不重绘整张 button.image
            let menuBarHeight = NSStatusBar.system.thickness
            let ctx = makeNowPlayingContext(omitTitle: true)
            if let metrics = ComponentRenderer.nowPlayingTitleMetrics(ctx: ctx, menuBarHeight: menuBarHeight) {
                lastNowPlayingMetrics = metrics
                lastNowPlayingIsKaraoke = (ctx.lyric != nil && metrics.karaokeProgress != nil)
                lastNowPlayingRenderedKey = expectedText
                nowPlayingMarqueeView.configure(metrics: metrics, isKaraoke: lastNowPlayingIsKaraoke)
            }
        }
    }

    private func updateScrollTimer() {
        let activeLyric = currentActiveLyricState()
        let needsScroll = nowPlayingVisible
            && ComponentRenderer.nowPlayingNeedsScroll(sample: latestNowPlayingSample, lyric: activeLyric?.text)
        let needsKaraoke = nowPlayingVisible
            && Settings.shared.nowPlayingLyricsEnabled
            && Settings.shared.nowPlayingLyricsKaraoke
            && (latestNowPlayingSample?.isPlaying ?? false)
            && (activeLyric?.isDynamicProgress == true)

        let targetInterval: Double
        if needsScroll {
            targetInterval = Self.scrollTickInterval
        } else if needsKaraoke {
            targetInterval = Self.karaokeTickInterval
        } else {
            targetInterval = 0
        }

        if targetInterval > 0 {
            if scrollTimer != nil && abs(scrollTimerInterval - targetInterval) < 1e-6 {
                return
            }
            scrollTimer?.invalidate()
            scrollTimerInterval = targetInterval
            let t = Timer.scheduledTimer(
                timeInterval: targetInterval,
                target: self,
                selector: #selector(scrollTick),
                userInfo: nil,
                repeats: true
            )
            t.tolerance = targetInterval * 0.1
            scrollTimer = t
            RunLoop.current.add(t, forMode: .common)
        } else {
            scrollTimer?.invalidate()
            scrollTimer = nil
            scrollTimerInterval = 0
        }
    }

    // MARK: - Rendering

    private func resolveBlinkState() -> (upOn: Bool, downOn: Bool) {
        let settings = Settings.shared
        guard settings.blinkActive else { return (false, false) }
        let speed = Double(max(1, settings.blinkSpeed))
        let onFraction = Self.blinkTickInterval * speed
        let upOn = upPhase.isNaN ? false : upPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothUpFreq
        let downOn = downPhase.isNaN ? false : downPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothDownFreq
        return (upOn, downOn)
    }

    private func resolveSymbols() -> (up: String, down: String) {
        let settings = Settings.shared
        let base = settings.resolvedSymbols

        guard settings.blinkActive else { return base }

        let (upOn, downOn) = resolveBlinkState()

        // on = 亮（active flash），off = 正常静止状态
        let upSym: String
        let downSym: String
        switch settings.symbolStyle {
        case .hollowDot:
            // 静止=○，亮=●
            upSym   = upOn   ? "●" : "○"
            downSym = downOn ? "●" : "○"
        case .solidDot:
            // 静止=●，亮=○
            upSym   = upOn   ? "○" : "●"
            downSym = downOn ? "○" : "●"
        case .arrow:
            // 静止=显示箭头，亮=隐藏
            upSym   = upOn   ? " " : base.up
            downSym = downOn ? " " : base.down
        case .custom:
            // 静止=显示自定义，亮=隐藏
            upSym   = upOn   ? " " : base.up
            downSym = downOn ? " " : base.down
        case .none:
            return base
        }

        return (upSym, downSym)
    }

    // MARK: - Component Rendering
    //
    // 渲染实现已抽到 ComponentRenderer（样式读 Settings，动态数据走 context），
    // 设置页预览复用同一份代码。这里只负责把控制器的实时状态打包成 context。

    private var networkContext: ComponentRenderer.NetworkContext {
        ComponentRenderer.NetworkContext(
            upSpeed: displayUploadSpeed,
            downSpeed: displayDownloadSpeed,
            symbols: resolveSymbols()
        )
    }

    private var cpuContext: ComponentRenderer.CPUContext {
        ComponentRenderer.CPUContext(usage: displayCPUUsage, perCoreUsage: displayPerCoreUsage)
    }

    private var powerContext: ComponentRenderer.PowerContext {
        ComponentRenderer.PowerContext(
            watts: displayPowerWatts,
            percentage: displayPowerPercentage,
            charging: displayPowerCharging,
            adapterConnected: displayPowerAdapterConnected,
            lowPowerMode: lowPowerModeOn,
            chargingAnimPhase: powerAnimPhase
        )
    }

    private var wifiContext: ComponentRenderer.WiFiContext {
        ComponentRenderer.WiFiContext(sample: latestWiFiSample, connectingPhase: wifiAnimPhase)
    }

    private var volumeContext: ComponentRenderer.VolumeContext {
        ComponentRenderer.VolumeContext(sample: latestVolumeSample)
    }

    private var proxyContext: ComponentRenderer.ProxyContext {
        ComponentRenderer.ProxyContext(status: proxyStatus)
    }

    private var imeContext: ComponentRenderer.IMEContext {
        ComponentRenderer.IMEContext(sample: latestIMESample, systemIcon: IMEMonitor.currentIconImage())
    }

    private func makeNowPlayingContext(omitTitle: Bool = false, omitProgress: Bool = false) -> ComponentRenderer.NowPlayingContext {
        guard Settings.shared.nowPlayingLyricsEnabled else {
            return ComponentRenderer.NowPlayingContext(sample: latestNowPlayingSample, omitTitle: omitTitle, omitProgress: omitProgress)
        }
        let active = lyricsStore.activeLyricState(for: latestNowPlayingSample)
        let scrollStart: CFAbsoluteTime?
        if let sample = latestNowPlayingSample, sample.isPlaying {
            let displayed = ComponentRenderer.resolvedNowPlayingText(sample: sample, lyric: active?.text)
            scrollStart = lyricsStore.recordDisplayedText(displayed)
        } else {
            scrollStart = nil
        }
        let karaokeOn = Settings.shared.nowPlayingLyricsKaraoke
        let progress: Double? = karaokeOn ? active?.progress : nil
        let words: [ActiveWordProgress]? = karaokeOn ? active?.words : nil
        return ComponentRenderer.NowPlayingContext(
            sample: latestNowPlayingSample,
            lyric: active?.text,
            lyricProgress: progress,
            lyricWords: words,
            scrollStartTime: scrollStart,
            omitTitle: omitTitle,
            omitProgress: omitProgress
        )
    }

    private func renderNetworkImage(menuBarHeight: CGFloat) -> NSImage {
        let symbols = resolveSymbols()
        lastRenderedSymbols = symbols
        let useBlinkOverlay = Settings.shared.blinkActive && Settings.shared.symbolStyle != .none
        let ctx = ComponentRenderer.NetworkContext(
            upSpeed: displayUploadSpeed,
            downSpeed: displayDownloadSpeed,
            symbols: symbols,
            omitSymbols: useBlinkOverlay
        )
        let result = ComponentRenderer.renderNetworkWithMetrics(ctx: ctx, menuBarHeight: menuBarHeight)
        if let metrics = result.metrics {
            let state = resolveBlinkState()
            lastNetworkSymbolMetrics = metrics
            networkBlinkOverlayView.configure(metrics: metrics, upOn: state.upOn, downOn: state.downOn)
        } else {
            lastNetworkSymbolMetrics = nil
        }
        return result.image
    }

    private func renderCPUImage(menuBarHeight: CGFloat) -> (NSImage, Bool)? {
        if Settings.shared.cpuDisplayMode == .coreGrid {
            let usages: [Double]
            if displayPerCoreUsage.isEmpty {
                let topo = CPUMonitor.topology
                let count = max(1, topo.pCoreCount + topo.eCoreCount)
                usages = Array(repeating: 0, count: count)
            } else {
                usages = displayPerCoreUsage
            }
            let ctx = ComponentRenderer.CPUContext(usage: displayCPUUsage, perCoreUsage: usages)
            guard let img = ComponentRenderer.renderCoreGrid(ctx: ctx, menuBarHeight: menuBarHeight) else { return nil }
            return (img, img.isTemplate)
        }
        return (ComponentRenderer.renderCPU(ctx: cpuContext, menuBarHeight: menuBarHeight), true)
    }

    private func renderPowerImage(menuBarHeight: CGFloat) -> (NSImage, Bool) {
        ComponentRenderer.renderPower(ctx: powerContext, menuBarHeight: menuBarHeight)
    }

    private func renderClockImage(menuBarHeight: CGFloat) -> NSImage {
        let text = clockFormatter.string(from: Date(), flashOff: clockFlashOn)
        return ComponentRenderer.renderClock(text: text, menuBarHeight: menuBarHeight)
    }

    private func renderWiFiImage(menuBarHeight: CGFloat) -> NSImage {
        ComponentRenderer.renderWiFi(ctx: wifiContext, menuBarHeight: menuBarHeight)
    }

    private func renderVolumeImage(menuBarHeight: CGFloat) -> NSImage {
        ComponentRenderer.renderVolume(ctx: volumeContext, menuBarHeight: menuBarHeight)
    }

    private func renderProxyImage(menuBarHeight: CGFloat) -> NSImage {
        ComponentRenderer.renderProxy(ctx: proxyContext, menuBarHeight: menuBarHeight)
    }

    private func renderIMEImage(menuBarHeight: CGFloat) -> NSImage {
        ComponentRenderer.renderIME(ctx: imeContext, menuBarHeight: menuBarHeight)
    }

    private func renderAudioVisualizerImage(menuBarHeight: CGFloat) -> (NSImage, Bool) {
        ComponentRenderer.renderAudioVisualizer(values: lastVisualizerValues, menuBarHeight: menuBarHeight)
    }

    private func renderNowPlayingImage(menuBarHeight: CGFloat) -> (NSImage, Bool) {
        let ctx = makeNowPlayingContext(omitTitle: true, omitProgress: true)
        if let sample = ctx.sample, sample.isPlaying {
            if let metrics = ComponentRenderer.nowPlayingTitleMetrics(ctx: ctx, menuBarHeight: menuBarHeight) {
                let isKaraoke = (ctx.lyric != nil && metrics.karaokeProgress != nil)
                lastNowPlayingMetrics = metrics
                lastNowPlayingIsKaraoke = isKaraoke
                lastNowPlayingRenderedKey = ComponentRenderer.resolvedNowPlayingText(sample: sample, lyric: ctx.lyric)
                nowPlayingMarqueeView.configure(metrics: metrics, isKaraoke: isKaraoke)
            } else {
                lastNowPlayingMetrics = nil
                lastNowPlayingIsKaraoke = false
                lastNowPlayingRenderedKey = ""
            }
            if let progressMetrics = ComponentRenderer.nowPlayingProgressMetrics(ctx: ctx, menuBarHeight: menuBarHeight) {
                lastNowPlayingProgressMetrics = progressMetrics
                nowPlayingProgressView.configure(metrics: progressMetrics, sample: sample)
            } else {
                lastNowPlayingProgressMetrics = nil
            }
        } else {
            lastNowPlayingMetrics = nil
            lastNowPlayingProgressMetrics = nil
            lastNowPlayingIsKaraoke = false
            lastNowPlayingRenderedKey = ""
        }
        return ComponentRenderer.renderNowPlaying(ctx: ctx, menuBarHeight: menuBarHeight)
    }

    // MARK: - CALayer Overlays (CoreGridView & SpectrumView)

    private func emptyPlaceholderImage(width: CGFloat, height: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: max(1, ceil(width)), height: height))
        img.isTemplate = true
        return img
    }

    private func currentCoreCount() -> Int {
        if !displayPerCoreUsage.isEmpty { return displayPerCoreUsage.count }
        let topo = CPUMonitor.topology
        return max(1, topo.pCoreCount + topo.eCoreCount)
    }

    private func ensureCoreGridConfigured(menuBarHeight: CGFloat) {
        let settings = Settings.shared
        let count = currentCoreCount()
        let key = "\(count)|\(menuBarHeight)|\(settings.coreGridRows)|\(settings.cpuPCoreWidth)|\(settings.cpuECoreWidth)|\(settings.coreColorStyle.rawValue)"
        guard key != coreGridConfigKey else { return }
        coreGridConfigKey = key
        let layout = ComponentRenderer.coreGridLayout(coreCount: count, menuBarHeight: menuBarHeight)
        coreGridBlocks = layout.blocks
        coreGridWidth = ceil(layout.gridWidth)
        coreGridIsGradient = layout.isGradient
        coreGridView.configure(
            coreCount: count,
            blocks: layout.blocks,
            menuBarHeight: menuBarHeight,
            isGradient: layout.isGradient
        )
        let usages = displayPerCoreUsage.count == count ? displayPerCoreUsage : Array(repeating: 0, count: count)
        coreGridView.update(usages: usages, blocks: layout.blocks, isGradient: layout.isGradient, animated: false)
    }

    private func ensureSpectrumConfigured(menuBarHeight: CGFloat) {
        let settings = Settings.shared
        let style = settings.audioVisualizerStyle
        let colorMode = settings.audioVisualizerColorMode
        let bands = settings.audioVisualizerBands
        let reqWidth = settings.audioVisualizerWidth
        let key = "\(menuBarHeight)|\(style.rawValue)|\(colorMode.rawValue)|\(bands)|\(reqWidth)"
        guard key != spectrumConfigKey else { return }
        spectrumConfigKey = key
        spectrumWidth = ceil(SpectrumView.actualWidth(for: reqWidth, style: style, bandCount: bands))
        spectrumView.configure(
            width: reqWidth,
            height: menuBarHeight,
            style: style,
            colorMode: colorMode,
            bandCount: bands
        )
        if !lastVisualizerValues.isEmpty {
            spectrumView.update(values: lastVisualizerValues, animated: false)
        }
    }

    private func imageOriginX(in button: NSStatusBarButton, imageWidth: CGFloat) -> CGFloat {
        button.layoutSubtreeIfNeeded()
        if let cell = button.cell as? NSButtonCell {
            let rect = cell.imageRect(forBounds: button.bounds)
            if rect.width > 0 {
                return round(rect.minX + (rect.width - imageWidth) / 2)
            }
        }
        return round((button.bounds.width - imageWidth) / 2)
    }

    private func attachOverlay(_ view: NSView, to button: NSStatusBarButton?, x: CGFloat, width: CGFloat, height: CGFloat) {
        guard let button = button else {
            view.removeFromSuperview()
            return
        }
        if view.superview !== button {
            view.removeFromSuperview()
            button.addSubview(view)
        }
        let y = round((button.bounds.height - height) / 2)
        let target = NSRect(x: x, y: y, width: width, height: height)
        if view.frame != target {
            view.frame = target
        }
    }

    private func attachMarqueeOverlay(to button: NSStatusBarButton?, baseX: CGFloat, menuBarHeight: CGFloat) {
        guard let button = button, let m = lastNowPlayingMetrics else {
            nowPlayingMarqueeView.removeFromSuperview()
            return
        }
        if nowPlayingMarqueeView.superview !== button {
            nowPlayingMarqueeView.removeFromSuperview()
            button.addSubview(nowPlayingMarqueeView)
        }
        let imgTopY = (button.bounds.height - menuBarHeight) / 2
        let y = button.isFlipped
            ? imgTopY + (menuBarHeight - m.titleClipY - m.titleClipH)
            : imgTopY + m.titleClipY
        let target = NSRect(x: round(baseX + m.textX), y: round(y), width: m.textRegionW, height: m.titleClipH)
        if nowPlayingMarqueeView.frame != target {
            nowPlayingMarqueeView.frame = target
        }
    }

    private func attachProgressOverlay(to button: NSStatusBarButton?, baseX: CGFloat, menuBarHeight: CGFloat) {
        guard let button = button, let m = lastNowPlayingProgressMetrics else {
            nowPlayingProgressView.removeFromSuperview()
            return
        }
        attachOverlay(nowPlayingProgressView, to: button, x: round(baseX + m.textX), width: m.textRegionW, height: menuBarHeight)
    }

    private func attachNetworkBlinkOverlay(to button: NSStatusBarButton?, baseX: CGFloat, menuBarHeight: CGFloat) {
        guard let button = button, let m = lastNetworkSymbolMetrics else {
            networkBlinkOverlayView.removeFromSuperview()
            return
        }
        attachOverlay(networkBlinkOverlayView, to: button, x: round(baseX), width: m.totalWidth, height: menuBarHeight)
    }

    private func repositionCombinedOverlays(menuBarHeight: CGFloat) {
        guard let button = mainStatusItem?.button else { return }
        let baseX = imageOriginX(in: button, imageWidth: lastCombinedImageWidth)
        if let off = lastCombinedCoreGridOffset {
            attachOverlay(coreGridView, to: button, x: baseX + off, width: coreGridWidth, height: menuBarHeight)
        } else {
            coreGridView.removeFromSuperview()
        }
        if let off = lastCombinedSpectrumOffset {
            attachOverlay(spectrumView, to: button, x: baseX + off, width: spectrumWidth, height: menuBarHeight)
        } else {
            spectrumView.removeFromSuperview()
        }
        if let off = lastCombinedNowPlayingOffset, lastNowPlayingMetrics != nil {
            attachMarqueeOverlay(to: button, baseX: baseX + off + lastNowPlayingLockDX, menuBarHeight: menuBarHeight)
        } else {
            nowPlayingMarqueeView.removeFromSuperview()
        }
        if let off = lastCombinedNowPlayingOffset, lastNowPlayingProgressMetrics != nil {
            attachProgressOverlay(to: button, baseX: baseX + off + lastNowPlayingLockDX, menuBarHeight: menuBarHeight)
        } else {
            nowPlayingProgressView.removeFromSuperview()
        }
        if let off = lastCombinedNetworkOffset, lastNetworkSymbolMetrics != nil {
            attachNetworkBlinkOverlay(to: button, baseX: baseX + off + lastNetworkLockDX, menuBarHeight: menuBarHeight)
        } else {
            networkBlinkOverlayView.removeFromSuperview()
        }
    }

    private func renderStatusBar() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let settings = Settings.shared
        let showCPU = settings.showCPU
        let menuBarHeight = NSStatusBar.system.thickness
        let backingScale = ComponentRenderer.currentBackingScale
        let appearanceName = NSApp?.effectiveAppearance.name

        if menuBarHeight != lastMenuBarHeight || backingScale != lastBackingScale || appearanceName != lastAppearanceName {
            lastMenuBarHeight = menuBarHeight
            lastBackingScale = backingScale
            lastAppearanceName = appearanceName
            markAllDirty()
        }

        if settings.separateComponents {
            lastCombinedCoreGridOffset = nil
            lastCombinedSpectrumOffset = nil
            lastCombinedNowPlayingOffset = nil
            lastCombinedNetworkOffset = nil

            if networkVisible, let button = networkStatusItem?.button {
                if dirtyComponents.contains("network") {
                    let rawNet = renderNetworkImage(menuBarHeight: menuBarHeight)
                    let netImage = lockedImage(id: "network", image: rawNet, menuBarHeight: menuBarHeight)
                    lastNetworkLockDX = max(0, netImage.size.width - rawNet.size.width)
                    netImage.isTemplate = true
                    applyImage(netImage, to: button)
                }
                if lastNetworkSymbolMetrics != nil {
                    let imgW = button.image?.size.width ?? 0
                    let baseX = imageOriginX(in: button, imageWidth: imgW) + lastNetworkLockDX
                    attachNetworkBlinkOverlay(to: button, baseX: baseX, menuBarHeight: menuBarHeight)
                } else {
                    networkBlinkOverlayView.removeFromSuperview()
                }
            } else {
                networkBlinkOverlayView.removeFromSuperview()
            }

            if showCPU {
                if settings.cpuDisplayMode == .coreGrid {
                    let prevKey = coreGridConfigKey
                    ensureCoreGridConfigured(menuBarHeight: menuBarHeight)
                    if let item = cpuStatusItem, let button = item.button {
                        if prevKey != coreGridConfigKey || button.image?.size.width != coreGridWidth {
                            applyImage(emptyPlaceholderImage(width: coreGridWidth, height: menuBarHeight), to: button)
                        }
                        let x = imageOriginX(in: button, imageWidth: coreGridWidth)
                        attachOverlay(coreGridView, to: button, x: x, width: coreGridWidth, height: menuBarHeight)
                        if dirtyComponents.contains("cpu") && !displayPerCoreUsage.isEmpty {
                            coreGridView.update(usages: displayPerCoreUsage, blocks: coreGridBlocks, isGradient: coreGridIsGradient, animated: true)
                        }
                    }
                } else {
                    coreGridView.removeFromSuperview()
                    if dirtyComponents.contains("cpu"), let (cpuImg, isTemplate) = renderCPUImage(menuBarHeight: menuBarHeight) {
                        let cpuImage = lockedImage(id: "cpu", image: cpuImg, menuBarHeight: menuBarHeight)
                        cpuImage.isTemplate = isTemplate
                        applyImage(cpuImage, to: cpuStatusItem?.button)
                    }
                }
            } else {
                coreGridView.removeFromSuperview()
            }

            if powerVisible && dirtyComponents.contains("power") {
                let (powerImg, isTemplate) = renderPowerImage(menuBarHeight: menuBarHeight)
                let powerImage = lockedImage(id: "power", image: powerImg, menuBarHeight: menuBarHeight)
                powerImage.isTemplate = isTemplate
                applyImage(powerImage, to: powerStatusItem?.button)
            }

            if clockVisible && dirtyComponents.contains("clock"), let item = clockStatusItem {
                let img = lockedImage(id: "clock", image: renderClockImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                applyImage(img, to: item.button)
            }
            if wifiVisible && dirtyComponents.contains("wifi"), let item = wifiStatusItem {
                let img = lockedImage(id: "wifi", image: renderWiFiImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                applyImage(img, to: item.button)
            }
            if volumeVisible && dirtyComponents.contains("volume"), let item = volumeStatusItem {
                let img = lockedImage(id: "volume", image: renderVolumeImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                applyImage(img, to: item.button)
            }
            if proxyVisible && dirtyComponents.contains("proxy"), let item = proxyStatusItem {
                let img = lockedImage(id: "proxy", image: renderProxyImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                applyImage(img, to: item.button)
            }
            if imeVisible && dirtyComponents.contains("ime"), let item = imeStatusItem {
                let img = lockedImage(id: "ime", image: renderIMEImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight, align: .center)
                img.isTemplate = true
                applyImage(img, to: item.button)
            }
            if audioVisualizerVisible {
                let prevKey = spectrumConfigKey
                ensureSpectrumConfigured(menuBarHeight: menuBarHeight)
                if let item = audioVisualizerStatusItem, let button = item.button {
                    if prevKey != spectrumConfigKey || button.image?.size.width != spectrumWidth {
                        applyImage(emptyPlaceholderImage(width: spectrumWidth, height: menuBarHeight), to: button)
                    }
                    let x = imageOriginX(in: button, imageWidth: spectrumWidth)
                    attachOverlay(spectrumView, to: button, x: x, width: spectrumWidth, height: menuBarHeight)
                    if dirtyComponents.contains("audioVisualizer") && !lastVisualizerValues.isEmpty {
                        spectrumView.update(values: lastVisualizerValues, animated: false)
                    }
                }
            } else {
                spectrumView.removeFromSuperview()
            }
            if let item = nowPlayingStatusItem {
                // 播放/空闲只切换可见性，不重建 status item（重建会让整条菜单栏闪没）
                let visible = nowPlayingVisible
                if item.isVisible != visible { item.isVisible = visible }
                if visible, let button = item.button {
                    if dirtyComponents.contains("nowPlaying") {
                        let (npImage, isTemplate) = renderNowPlayingImage(menuBarHeight: menuBarHeight)
                        let locked = lockNowPlayingImage(npImage, menuBarHeight: menuBarHeight)
                        locked.isTemplate = isTemplate
                        applyImage(locked, to: button)
                    }
                    if lastNowPlayingMetrics != nil {
                        let imgW = button.image?.size.width ?? 0
                        let baseX = imageOriginX(in: button, imageWidth: imgW) + lastNowPlayingLockDX
                        attachMarqueeOverlay(to: button, baseX: baseX, menuBarHeight: menuBarHeight)
                    } else {
                        nowPlayingMarqueeView.removeFromSuperview()
                    }
                    if lastNowPlayingProgressMetrics != nil {
                        let imgW = button.image?.size.width ?? 0
                        let baseX = imageOriginX(in: button, imageWidth: imgW) + lastNowPlayingLockDX
                        attachProgressOverlay(to: button, baseX: baseX, menuBarHeight: menuBarHeight)
                    } else {
                        nowPlayingProgressView.removeFromSuperview()
                    }
                } else {
                    nowPlayingMarqueeView.removeFromSuperview()
                    nowPlayingProgressView.removeFromSuperview()
                    if !visible && item.button?.image != nil {
                        item.button?.image = nil
                    }
                }
            }
            dirtyComponents.removeAll()
        } else {
            renderCombined(menuBarHeight: menuBarHeight, showCPU: showCPU)
        }

        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        if ms > 30 {
            NSLog("NetSpeedBar: slow render %.1fms", ms)
        }

        // 滚动模式下保持 30fps 重绘（时间驱动，无需额外状态）
        updateScrollTimer()
    }

    // MARK: - Combined Rendering (order-driven)

    /// 正在播放组件：无封面且选择「不占位」时不锁定历史宽度，
    /// 否则封面缺失时仍会残留一个封面槽的空隙。
    private func lockNowPlayingImage(_ image: NSImage, menuBarHeight: CGFloat) -> NSImage {
        let s = Settings.shared
        if s.nowPlayingShowArtwork && s.nowPlayingArtworkFallback == .collapse {
            lastNowPlayingLockDX = 0
            return image
        }
        let locked = lockedImage(id: "nowPlaying", image: image, menuBarHeight: menuBarHeight)
        lastNowPlayingLockDX = max(0, locked.size.width - image.size.width)
        return locked
    }

    /// 把组件图像锁定到历史最大宽度，防止数字宽度变化导致菜单栏抽动。
    /// align: .right（默认，数字类右对齐）或 .center（图标类居中）
    private func lockedImage(id: String, image: NSImage, menuBarHeight: CGFloat, align: LockAlign = .right) -> NSImage {
        let current = image.size.width
        let locked = max(lockedWidths[id] ?? 0, current)
        lockedWidths[id] = locked
        if abs(locked - current) < 0.5 {
            return image
        }
        let dx = align == .center ? (locked - current) / 2 : (locked - current)
        // 对齐绘制到更宽的位图画布
        return ComponentRenderer.makeBitmapImage(
            size: NSSize(width: ceil(locked), height: menuBarHeight),
            isTemplate: image.isTemplate
        ) {
            image.draw(at: NSPoint(x: dx, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }

    private enum LockAlign { case right, center }

    private struct RenderSegment {
        let id: String
        let image: NSImage
        let width: CGFloat
    }

    private func renderCombined(menuBarHeight: CGFloat, showCPU: Bool) {
        let settings = Settings.shared
        let sectionGap: CGFloat = settings.sectionGap

        var segments: [RenderSegment] = []
        var allTemplate = true
        var anyReRendered = false
        var hasCoreGrid = false
        var hasSpectrum = false

        func cachedOrRender(_ id: String, produce: () -> (image: NSImage, isTemplate: Bool)?) {
            if !dirtyComponents.contains(id), let cached = cachedSegments[id] {
                if !cached.isTemplate { allTemplate = false }
                segments.append(RenderSegment(id: id, image: cached.image, width: cached.image.size.width))
                return
            }
            guard let rendered = produce() else {
                cachedSegments.removeValue(forKey: id)
                return
            }
            rendered.image.isTemplate = rendered.isTemplate
            cachedSegments[id] = rendered
            if !rendered.isTemplate { allTemplate = false }
            segments.append(RenderSegment(id: id, image: rendered.image, width: rendered.image.size.width))
            anyReRendered = true
        }

        for id in settings.componentOrder {
            switch id {
            case "network":
                guard networkVisible else { continue }
                cachedOrRender(id) {
                    let rawNet = renderNetworkImage(menuBarHeight: menuBarHeight)
                    let netImage = lockedImage(id: "network", image: rawNet, menuBarHeight: menuBarHeight)
                    lastNetworkLockDX = max(0, netImage.size.width - rawNet.size.width)
                    return (netImage, true)
                }
            case "cpu":
                guard showCPU else { continue }
                if settings.cpuDisplayMode == .coreGrid {
                    hasCoreGrid = true
                    ensureCoreGridConfigured(menuBarHeight: menuBarHeight)
                    // 使用透明占位槽，实际绘制交由 CoreGridView (CALayer + 0.25s easeOut 动画)
                    segments.append(RenderSegment(id: id, image: emptyPlaceholderImage(width: coreGridWidth, height: menuBarHeight), width: coreGridWidth))
                } else {
                    cachedOrRender(id) {
                        guard let (cpuImg, isTemplate) = renderCPUImage(menuBarHeight: menuBarHeight) else { return nil }
                        let cpuImage = lockedImage(id: "cpu", image: cpuImg, menuBarHeight: menuBarHeight)
                        return (cpuImage, isTemplate)
                    }
                }
            case "power":
                guard powerVisible else { continue }
                cachedOrRender(id) {
                    let (powerImg, isTemplate) = renderPowerImage(menuBarHeight: menuBarHeight)
                    let powerImage = lockedImage(id: "power", image: powerImg, menuBarHeight: menuBarHeight)
                    return (powerImage, isTemplate)
                }
            case "clock":
                guard clockVisible else { continue }
                cachedOrRender(id) {
                    let img = lockedImage(id: "clock", image: renderClockImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                    return (img, true)
                }
            case "wifi":
                guard wifiVisible else { continue }
                cachedOrRender(id) {
                    let img = lockedImage(id: "wifi", image: renderWiFiImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                    return (img, true)
                }
            case "volume":
                guard volumeVisible else { continue }
                cachedOrRender(id) {
                    let img = lockedImage(id: "volume", image: renderVolumeImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                    return (img, true)
                }
            case "proxy":
                guard proxyVisible else { continue }
                cachedOrRender(id) {
                    let img = lockedImage(id: "proxy", image: renderProxyImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                    return (img, true)
                }
            case "ime":
                guard imeVisible else { continue }
                cachedOrRender(id) {
                    let img = lockedImage(id: "ime", image: renderIMEImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight, align: .center)
                    return (img, true)
                }
            case "audioVisualizer":
                guard audioVisualizerVisible else { continue }
                hasSpectrum = true
                ensureSpectrumConfigured(menuBarHeight: menuBarHeight)
                // 使用透明占位槽，实际绘制交由 SpectrumView (GPU CALayer，绕开 60fps button.image 重绘风暴)
                segments.append(RenderSegment(id: id, image: emptyPlaceholderImage(width: spectrumWidth, height: menuBarHeight), width: spectrumWidth))
            case "nowPlaying":
                guard nowPlayingVisible else { continue }
                cachedOrRender(id) {
                    let (npImage, isTemplate) = renderNowPlayingImage(menuBarHeight: menuBarHeight)
                    let npLocked = lockNowPlayingImage(npImage, menuBarHeight: menuBarHeight)
                    return (npLocked, isTemplate)
                }
            default:
                break
            }
        }

        dirtyComponents.removeAll()
        let hasNowPlaying = segments.contains { $0.id == "nowPlaying" }
        let hasNetwork = segments.contains { $0.id == "network" }
        if !hasCoreGrid { coreGridView.removeFromSuperview(); lastCombinedCoreGridOffset = nil }
        if !hasSpectrum { spectrumView.removeFromSuperview(); lastCombinedSpectrumOffset = nil }
        if !hasNowPlaying {
            nowPlayingMarqueeView.removeFromSuperview()
            nowPlayingProgressView.removeFromSuperview()
            lastCombinedNowPlayingOffset = nil
        }
        if !hasNetwork {
            networkBlinkOverlayView.removeFromSuperview()
            lastCombinedNetworkOffset = nil
        }
        guard !segments.isEmpty else { return }

        // 计算每个段的 x 偏移
        var offsets: [CGFloat] = []
        var x: CGFloat = 0
        var newCoreGridOffset: CGFloat?
        var newSpectrumOffset: CGFloat?
        var newNowPlayingOffset: CGFloat?
        var newNetworkOffset: CGFloat?
        for (i, seg) in segments.enumerated() {
            offsets.append(x)
            if seg.id == "cpu" && hasCoreGrid { newCoreGridOffset = x }
            if seg.id == "audioVisualizer" && hasSpectrum { newSpectrumOffset = x }
            if seg.id == "nowPlaying" { newNowPlayingOffset = x }
            if seg.id == "network" { newNetworkOffset = x }
            x += seg.width
            if i < segments.count - 1 {
                x += sectionGap
            }
        }
        let totalWidth = ceil(x)
        let offsetsChanged = newCoreGridOffset != lastCombinedCoreGridOffset
            || newSpectrumOffset != lastCombinedSpectrumOffset
            || newNowPlayingOffset != lastCombinedNowPlayingOffset
            || newNetworkOffset != lastCombinedNetworkOffset
            || abs(totalWidth - lastCombinedImageWidth) > 0.5
        lastCombinedCoreGridOffset = newCoreGridOffset
        lastCombinedSpectrumOffset = newSpectrumOffset
        lastCombinedNowPlayingOffset = newNowPlayingOffset
        lastCombinedNetworkOffset = newNetworkOffset
        lastCombinedImageWidth = totalWidth

        if anyReRendered || combinedNeedsComposite || offsetsChanged {
            combinedNeedsComposite = false
            let combined = ComponentRenderer.makeBitmapImage(
                size: NSSize(width: totalWidth, height: menuBarHeight),
                isTemplate: allTemplate
            ) {
                for (i, seg) in segments.enumerated() {
                    if seg.id == "cpu" && hasCoreGrid { continue }
                    if seg.id == "audioVisualizer" && hasSpectrum { continue }
                    seg.image.draw(at: NSPoint(x: offsets[i], y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
                }
            }
            applyImage(combined, to: mainStatusItem?.button)
            repositionCombinedOverlays(menuBarHeight: menuBarHeight)
            // NSStatusItem 窗口宽度可能在下一次 runloop 才完成调整，补一次对齐确保像素严丝合缝
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !Settings.shared.separateComponents else { return }
                self.repositionCombinedOverlays(menuBarHeight: NSStatusBar.system.thickness)
            }
        }
    }

    // MARK: - Settings

    @objc private func settingsChanged() {
        applySettings()
    }

    private var lastSeparate: Bool?
    private var lastComponentOrder: [String]?
    private var lastShowNetwork: Bool?
    private var lastShowCPU: Bool?
    private var lastShowPower: Bool?
    private var lastShowClock: Bool?
    private var lastShowWiFi: Bool?
    private var lastShowVolume: Bool?
    private var lastProxyVisible: Bool?
    private var lastShowIME: Bool?
    private var lastPowerMetric: PowerMetric?
    private var lastShowNowPlaying: Bool?

    private func applySettings() {
        let settings = Settings.shared

        // 设置变化可能改变字体/布局，历史宽度与组件位图缓存失效，全部重绘
        lockedWidths.removeAll()
        lastRenderedSymbols = nil
        markAllDirty()

        // 重新检测硬件存在性
        powerHasBattery = PowerMonitor.hasBattery
        wifiHasHardware = WiFiMonitor.hasWiFi

        // 时钟格式随设置变化重建
        clockFormatter.rebuild()

        // 代理监控随设置启停/重配
        setupProxyMonitorIfNeeded()
        if let monitor = proxyMonitor {
            monitor.updateConfig(settings)
        }
        // 音量监听随设置启停
        setupVolumeListenersIfNeeded()
        // Wi-Fi 事件监听随设置启停
        setupWiFiMonitorIfNeeded()
        // 输入法监听随设置启停
        setupIMEMonitorIfNeeded()
        // 音频频谱随设置启停
        setupAudioVisualizerIfNeeded()
        // 正在播放监听随设置启停
        setupNowPlayingMonitorIfNeeded()

        let needsRebuild = lastSeparate != settings.separateComponents
            || lastComponentOrder != settings.componentOrder
            || lastShowNetwork != networkVisible
            || lastShowCPU != settings.showCPU
            || lastShowPower != powerVisible
            || lastShowClock != clockVisible
            || lastShowWiFi != wifiVisible
            || lastShowVolume != volumeVisible
            || lastProxyVisible != proxyVisible
            || lastShowIME != imeVisible
            || lastAudioVisualizerVisible != audioVisualizerVisible
            || lastShowNowPlaying != settings.showNowPlaying
        lastSeparate = settings.separateComponents
        lastComponentOrder = settings.componentOrder
        lastShowNetwork = networkVisible
        lastShowCPU = settings.showCPU
        lastShowPower = powerVisible
        lastShowClock = clockVisible
        lastShowWiFi = wifiVisible
        lastShowVolume = volumeVisible
        lastProxyVisible = proxyVisible
        lastShowIME = imeVisible
        lastAudioVisualizerVisible = audioVisualizerVisible
        lastShowNowPlaying = settings.showNowPlaying

        if needsRebuild {
            rebuildStatusItems()
        }

        // 重算基础采样周期：闪烁开启时细粒度，关闭时与组件刷新同步。
        // 若周期变化，重建采样定时器（否则沿用旧频率，无法生效）。
        let newSampleInterval = computeSampleInterval()
        if abs(newSampleInterval - sampleInterval) > 1e-6 {
            sampleInterval = newSampleInterval
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: sampleInterval, repeats: true) { [weak self] _ in
                self?.update()
            }
            timer?.tolerance = sampleInterval * 0.1
        }

        displayEveryN = max(1, Int(settings.updateInterval / sampleInterval))
        cpuDisplayEveryN = max(1, Int(settings.cpuUpdateInterval / sampleInterval))
        powerDisplayEveryN = max(1, Int(settings.powerUpdateInterval / sampleInterval))

        if settings.blinkActive {
            startBlinkTimer()
        } else {
            stopBlinkTimer()
        }

        updatePowerAnimTimer()

        if settings.showCPU {
            if settings.cpuDisplayMode == .coreGrid {
                if previousPerCoreSnapshot == nil {
                    previousPerCoreSnapshot = CPUMonitor.perCoreSnapshot()
                }
            } else {
                if previousCPUSnapshot == nil {
                    previousCPUSnapshot = CPUMonitor.snapshot()
                }
            }
        } else {
            previousCPUSnapshot = nil
            accCPUSnapshots.removeAll()
            displayCPUUsage = 0
            previousPerCoreSnapshot = nil
            accPerCoreSnapshots.removeAll()
            displayPerCoreUsage = []
        }

        if powerVisible {
            // Power Source（metric）切换时立即重新采样并清空均值缓冲，避免沿用旧指标数据
            lowPowerModeOn = PowerMonitor.isLowPowerMode()
            if lastPowerMetric != settings.powerMetric {
                lastPowerMetric = settings.powerMetric
                recentPowerWatts.removeAll()
                if let sample = PowerMonitor.snapshot() {
                    latestPowerSample = sample
                    let w = sample.watts(for: settings.powerMetric)
                    recentPowerWatts.append(w)
                    displayPowerWatts = w
                    displayPowerPercentage = sample.percentage
                    displayPowerCharging = sample.isCharging
                    displayPowerAdapterConnected = sample.isAdapterConnected
                }
            } else if latestPowerSample == nil, let sample = PowerMonitor.snapshot() {
                latestPowerSample = sample
                displayPowerWatts = sample.watts(for: settings.powerMetric)
                displayPowerPercentage = sample.percentage
                displayPowerCharging = sample.isCharging
                displayPowerAdapterConnected = sample.isAdapterConnected
            }
        } else {
            latestPowerSample = nil
            recentPowerWatts.removeAll()
            displayPowerWatts = 0
            displayPowerPercentage = 0
        }

        if wifiVisible {
            if latestWiFiSample == nil { latestWiFiSample = WiFiMonitor.snapshot() }
        } else {
            latestWiFiSample = nil
        }

        if volumeVisible {
            if latestVolumeSample == nil {
                VolumeMonitor.snapshotAsync { [weak self] sample in
                    guard let self = self else { return }
                    self.latestVolumeSample = sample
                    self.volumeHasDevice = (sample != nil)
                    if self.lastShowVolume != self.volumeVisible {
                        self.lastShowVolume = self.volumeVisible
                        self.rebuildStatusItems()
                    }
                    self.markDirty("volume")
                    self.renderStatusBar()
                }
            }
        } else {
            latestVolumeSample = nil
        }

        renderStatusBar()
    }

    // MARK: - Menu

    private let menuFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private let menuHeaderFont = NSFont.boldSystemFont(ofSize: 12)

    func menuWillOpen(_ menu: NSMenu) {
        let t0 = CFAbsoluteTimeGetCurrent()
        menu.removeAllItems()

        if menu === combinedMenu {
            buildCombinedMenu(menu)
        } else if menu === networkMenu {
            buildNetworkSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === cpuMenu {
            buildCPUSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === powerMenu {
            buildPowerSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === clockMenu {
            buildClockSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === wifiMenu {
            buildWiFiSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === volumeMenu {
            buildVolumeSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === proxyMenu {
            buildProxySection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === imeMenu {
            buildIMESection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === audioVisualizerMenu {
            buildAudioVisualizerSection(menu, showHeader: false)
            appendFooter(menu)
        } else if menu === nowPlayingMenu {
            buildNowPlayingSection(menu, showHeader: false)
            appendFooter(menu)
        }

        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        if ms > 15 {
            NSLog("NetSpeedBar: slow menu build %.1fms (%@)", ms, menuName(for: menu))
        }
    }

    private func menuName(for menu: NSMenu) -> String {
        if menu === combinedMenu { return "combined" }
        if menu === networkMenu { return "network" }
        if menu === cpuMenu { return "cpu" }
        if menu === powerMenu { return "power" }
        if menu === clockMenu { return "clock" }
        if menu === wifiMenu { return "wifi" }
        if menu === volumeMenu { return "volume" }
        if menu === proxyMenu { return "proxy" }
        if menu === imeMenu { return "ime" }
        if menu === audioVisualizerMenu { return "audioVisualizer" }
        if menu === nowPlayingMenu { return "nowPlaying" }
        return "unknown"
    }

    /// 合并菜单：每个可见组件做成一个带标题的子菜单，避免主菜单过长
    private func buildCombinedMenu(_ menu: NSMenu) {
        let settings = Settings.shared

        let header = disabledItem("NetSpeedBar", font: menuHeaderFont)
        menu.addItem(header)
        menu.addItem(.separator())

        for id in settings.componentOrder {
            switch id {
            case "network":
                guard networkVisible else { continue }
                addSubmenu(to: menu, title: L("Network"), symbol: "network") { self.buildNetworkSection($0, showHeader: false) }
            case "cpu":
                guard settings.showCPU else { continue }
                addSubmenu(to: menu, title: L("CPU"), symbol: "cpu") { self.buildCPUSection($0, showHeader: false) }
            case "power":
                guard powerVisible else { continue }
                addSubmenu(to: menu, title: L("Battery"), symbol: "bolt.fill") { self.buildPowerSection($0, showHeader: false) }
            case "clock":
                guard clockVisible else { continue }
                addSubmenu(to: menu, title: L("Clock"), symbol: "clock") { self.buildClockSection($0, showHeader: false) }
            case "wifi":
                guard wifiVisible else { continue }
                addSubmenu(to: menu, title: L("Wi-Fi"), symbol: "wifi") { self.buildWiFiSection($0, showHeader: false) }
            case "volume":
                guard volumeVisible else { continue }
                let volSymbol = ComponentRenderer.volumeSymbolName(
                    for: latestVolumeSample?.kind ?? .builtInSpeaker,
                    muted: latestVolumeSample?.effectivelyMuted ?? false,
                    isPresent: latestVolumeSample?.isPresent ?? volumeHasDevice
                )
                addSubmenu(to: menu, title: L("Volume"), symbol: volSymbol) { self.buildVolumeSection($0, showHeader: false) }
            case "proxy":
                guard proxyVisible else { continue }
                addSubmenu(to: menu, title: L("Proxy"), symbol: "shippingbox") { self.buildProxySection($0, showHeader: false) }
            case "ime":
                guard imeVisible else { continue }
                addSubmenu(to: menu, title: L("Input Source"), symbol: "keyboard") { self.buildIMESection($0, showHeader: false) }
            case "audioVisualizer":
                guard audioVisualizerVisible else { continue }
                addSubmenu(to: menu, title: L("Audio Visualizer"), symbol: "waveform") { self.buildAudioVisualizerSection($0, showHeader: false) }
            case "nowPlaying":
                guard nowPlayingVisible else { continue }
                addSubmenu(to: menu, title: L("Now Playing"), symbol: "music.note") { self.buildNowPlayingSection($0, showHeader: false) }
            default: break
            }
        }
        appendFooter(menu)
    }

    private func addSubmenu(to menu: NSMenu, title: String, symbol: String, build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            item.image = img
        }
        let sub = NSMenu()
        build(sub)
        item.submenu = sub
        menu.addItem(item)
    }

    private func appendFooter(_ menu: NSMenu) {
        menu.addItem(.separator())
        let checkUpdateItem = NSMenuItem(title: L("Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: "")
        checkUpdateItem.target = self
        menu.addItem(checkUpdateItem)
        let settingsItem = NSMenuItem(title: L("Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let quitItem = NSMenuItem(title: L("Quit NetSpeedBar"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Menu item helpers

    private func disabledItem(_ text: String, font: NSFont? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        // 用正常前景色绘制（非灰色）：不可点击的信息行不应显示为禁用灰
        item.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: font ?? menuFont, .foregroundColor: NSColor.labelColor]
        )
        return item
    }

    @discardableResult
    private func actionItem(_ text: String, _ selector: Selector, represented: Any? = nil, state: NSControl.StateValue = .off) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: selector, keyEquivalent: "")
        item.target = self
        item.representedObject = represented
        item.state = state
        return item
    }

    // MARK: - Section builders

    private func buildNetworkSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Network", font: menuHeaderFont)); menu.addItem(.separator()) }

        menu.addItem(disabledItem("Now:  ↑ \(SpeedFormatter.formatSpeed(displayUploadSpeed))  ↓ \(SpeedFormatter.formatSpeed(displayDownloadSpeed))"))
        menu.addItem(.separator())

        let sortedNames = cumulativeIn.keys.sorted().filter {
            cumulativeIn[$0, default: 0] > 0 || cumulativeOut[$0, default: 0] > 0
        }
        for name in sortedNames {
            let inBytes = cumulativeIn[name, default: 0]
            let outBytes = cumulativeOut[name, default: 0]
            menu.addItem(disabledItem("\(name):  ↑ \(SpeedFormatter.formatBytes(outBytes))  ↓ \(SpeedFormatter.formatBytes(inBytes))"))
        }
        if !sortedNames.isEmpty { menu.addItem(.separator()) }

        let totalIn = cumulativeIn.values.reduce(0, +)
        let totalOut = cumulativeOut.values.reduce(0, +)
        menu.addItem(disabledItem("Total:  ↑ \(SpeedFormatter.formatBytes(totalOut))  ↓ \(SpeedFormatter.formatBytes(totalIn))"))
    }

    private func buildCPUSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("CPU", font: menuHeaderFont)); menu.addItem(.separator()) }
        let topo = CPUMonitor.topology
        // 显示用量：coreGrid 模式从 per-core 均值计算，percentage 模式直接用 displayCPUUsage
        let usageValue: Double
        if Settings.shared.cpuDisplayMode == .coreGrid && !displayPerCoreUsage.isEmpty {
            usageValue = displayPerCoreUsage.reduce(0, +) / Double(displayPerCoreUsage.count)
        } else {
            usageValue = displayCPUUsage
        }
        menu.addItem(disabledItem("\(L("Usage:")):  \(CPUFormatter.formatCPU(usageValue))"))
        if CPUMonitor.hasHeterogeneousCores {
            menu.addItem(disabledItem("\(L("Cores:")):  \(topo.pCoreCount)P + \(topo.eCoreCount)E"))
        } else {
            menu.addItem(disabledItem("\(L("Cores:")):  \(topo.pCoreCount + topo.eCoreCount)"))
        }
        if !displayPerCoreUsage.isEmpty {
            let avg = displayPerCoreUsage.reduce(0, +) / Double(displayPerCoreUsage.count)
            menu.addItem(disabledItem("\(L("Per-core avg.")):  \(CPUFormatter.formatCPU(avg))"))
        }
    }

    private func buildPowerSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem(L("Battery"), font: menuHeaderFont)); menu.addItem(.separator()) }
        guard let sample = latestPowerSample else {
            menu.addItem(disabledItem(L("No data")))
            return
        }
        menu.addItem(disabledItem("\(L("Charge:"))  \(sample.percentage)%"))
        menu.addItem(disabledItem("\(L("State:"))  \(sample.isCharging ? L("Charging") : L("Discharging"))"))
        if lowPowerModeOn { menu.addItem(disabledItem("⚡︎ \(L("Low Power Mode On"))")) }
        menu.addItem(.separator())
        menu.addItem(disabledItem(String(format: "\(L("Battery")):  %.1f W", abs(sample.batteryWatts))))
        menu.addItem(disabledItem(String(format: "\(L("Adapter")):  %.1f W", sample.adapterWatts)))
        menu.addItem(disabledItem(String(format: "\(L("System")):  %.1f W", sample.systemWatts)))
        menu.addItem(.separator())

        // 耗电 App Top（按 CPU 占用近似）
        let apps = PowerMonitor.topEnergyApps(limit: 5)
        if !apps.isEmpty {
            menu.addItem(disabledItem(L("Using Significant Energy"), font: menuHeaderFont))
            for app in apps {
                menu.addItem(disabledItem(String(format: "  %@   %.0f%%", app.name, app.cpuPercent)))
            }
            menu.addItem(.separator())
        }

        // 低电量模式开关
        menu.addItem(actionItem(L("Low Power Mode"), #selector(toggleLowPowerMode), state: lowPowerModeOn ? .on : .off))
        menu.addItem(.separator())
        menu.addItem(actionItem(L("Open Battery Settings…"), #selector(openBatterySettings)))
    }

    private func buildClockSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Clock", font: menuHeaderFont)); menu.addItem(.separator()) }
        let df = DateFormatter()
        df.locale = Locale.autoupdatingCurrent
        df.dateStyle = .full
        df.timeStyle = .medium
        menu.addItem(disabledItem(df.string(from: Date())))
        menu.addItem(.separator())
        let open = actionItem("Open Date & Time Settings…", #selector(openDateTimeSettings))
        menu.addItem(open)
    }

    private func wifiIssueDescription(_ issue: WiFiIssue) -> String {
        switch issue {
        case .noIP: return L("No IP Address (DHCP timeout)")
        case .selfAssignedIP: return L("Self-Assigned IP (No DHCP)")
        case .captivePortal: return L("Captive Portal Login Required")
        case .noInternet: return L("No Internet Connection")
        case .serviceInactive: return L("Wi-Fi Service Inactive")
        case .connectFailed: return L("Connection Failed")
        case .subsystemError: return L("Wi-Fi Subsystem Interrupted")
        }
    }

    private func buildWiFiSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Wi-Fi", font: menuHeaderFont)); menu.addItem(.separator()) }
        let sample = latestWiFiSample ?? WiFiMonitor.snapshot()
        let poweredOn = sample?.isPoweredOn ?? false

        // 开关
        let toggle = actionItem(poweredOn ? L("Turn Wi-Fi Off") : L("Turn Wi-Fi On"), #selector(toggleWiFiPower))
        menu.addItem(toggle)
        menu.addItem(.separator())

        if poweredOn, let s = sample {
            switch s.state {
            case .connecting:
                if let ssid = s.ssid, !ssid.isEmpty {
                    menu.addItem(disabledItem(String(format: L("Connecting to %@…"), ssid)))
                } else {
                    menu.addItem(disabledItem(L("Connecting…")))
                }
                if s.isConnected {
                    menu.addItem(disabledItem(L("Obtaining IP address…")))
                    menu.addItem(disabledItem("Signal:  \(s.signalPercent)%  (\(s.rssi) dBm)"))
                    menu.addItem(.separator())
                    menu.addItem(actionItem(L("Disconnect"), #selector(disconnectWiFi)))
                }
            case .warning(let issue):
                menu.addItem(disabledItem("⚠ \(wifiIssueDescription(issue))"))
                if let msg = s.errorMessage, !msg.isEmpty {
                    menu.addItem(disabledItem(msg))
                }
                if s.isConnected {
                    menu.addItem(.separator())
                    menu.addItem(disabledItem("Network:  \(s.ssid ?? "—")"))
                    if let ip = s.ipAddress { menu.addItem(disabledItem("IP:  \(ip)")) }
                    menu.addItem(disabledItem("Signal:  \(s.signalPercent)%  (\(s.rssi) dBm)"))
                    if let ch = s.channelInfo { menu.addItem(disabledItem("Channel:  \(ch)")) }
                    if let sec = s.security ?? WiFiMonitor.currentSecurity() { menu.addItem(disabledItem("Security:  \(sec)")) }
                    menu.addItem(.separator())
                    menu.addItem(actionItem(L("Disconnect"), #selector(disconnectWiFi)))
                }
            case .connected:
                menu.addItem(disabledItem("Network:  \(s.ssid ?? "—")"))
                if let ip = s.ipAddress { menu.addItem(disabledItem("IP:  \(ip)")) }
                menu.addItem(disabledItem("Signal:  \(s.signalPercent)%  (\(s.rssi) dBm)"))
                if let ch = s.channelInfo { menu.addItem(disabledItem("Channel:  \(ch)")) }
                if let sec = s.security ?? WiFiMonitor.currentSecurity() { menu.addItem(disabledItem("Security:  \(sec)")) }
                if s.txRate > 0 { menu.addItem(disabledItem(String(format: "Tx Rate:  %.0f Mbps", s.txRate))) }
                menu.addItem(.separator())
                menu.addItem(actionItem(L("Disconnect"), #selector(disconnectWiFi)))
            case .disconnected, .off:
                menu.addItem(disabledItem(L("Not connected")))
            }
            menu.addItem(.separator())
            // 附近网络扫描
            if WiFiMonitor.locationAuthorized {
                let networks = WiFiMonitor.scan()
                if networks.isEmpty {
                    menu.addItem(disabledItem(L("No networks found")))
                } else {
                    let sub = disabledItem(L("Nearby Networks"))
                    menu.addItem(sub)
                    for net in networks.prefix(12) {
                        let mark = (s.ssid == net.ssid) ? "✓ " : "  "
                        let lock = net.isSecure ? " 🔒" : ""
                        let item = actionItem("\(mark)\(net.ssid)  [\(net.signalBars)/4]\(lock)", #selector(connectWiFi(_:)), represented: net)
                        menu.addItem(item)
                    }
                }
            } else {
                menu.addItem(disabledItem(L("Enable Location access to scan")))
            }
        }
        menu.addItem(.separator())
        menu.addItem(actionItem(L("Open Network Settings…"), #selector(openNetworkSettings)))
    }

    private func buildVolumeSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem(L("Volume"), font: menuHeaderFont)); menu.addItem(.separator()) }
        let sample = latestVolumeSample ?? VolumeMonitor.snapshot()
        guard let s = sample else { menu.addItem(disabledItem(L("No output device"))); return }

        let devInfo = disabledItem("\(s.deviceName)")
        devInfo.image = ComponentRenderer.volumeMenuIcon(
            for: s.kind,
            level: s.volume,
            muted: s.effectivelyMuted,
            hasVolumeControl: s.hasVolumeControl,
            isPresent: s.isPresent,
            pointSize: 13
        )
        menu.addItem(devInfo)
        menu.addItem(disabledItem("\(L("Type:"))  \(s.kind.displayName)"))
        if s.hasVolumeControl {
            menu.addItem(disabledItem("\(L("Level:"))  \(s.volumePercent)%\(s.isMuted ? "  (\(L("muted")))" : "")"))
        } else {
            menu.addItem(disabledItem("\(L("Level:"))  \(L("Fixed (device controlled)"))"))
        }
        menu.addItem(.separator())

        // 音量快捷档位与静音开关
        let hasAnyControl = s.hasVolumeControl || VolumeMonitor.hasMuteControl(s.deviceID)
        if s.hasVolumeControl {
            let levelSub = NSMenuItem(title: L("Set Volume"), action: nil, keyEquivalent: "")
            let levelMenu = NSMenu()
            for pct in [0, 25, 50, 75, 100] {
                let item = actionItem("\(pct)%", #selector(setVolumeLevel(_:)), represented: pct,
                                      state: abs(s.volume * 100 - Double(pct)) < 12.5 ? .on : .off)
                item.isEnabled = s.isVolumeSettable
                levelMenu.addItem(item)
            }
            levelSub.submenu = levelMenu
            levelSub.isEnabled = s.isVolumeSettable
            menu.addItem(levelSub)
        }

        if VolumeMonitor.hasMuteControl(s.deviceID) {
            let muteItem = actionItem(s.isMuted ? L("Unmute") : L("Mute"), #selector(toggleMute))
            muteItem.isEnabled = VolumeMonitor.isMuteSettable(s.deviceID)
            menu.addItem(muteItem)
        }
        if hasAnyControl {
            menu.addItem(.separator())
        }

        // 输出设备切换（附带设备类型图标，对齐 macOS 声音菜单）
        let devices = VolumeMonitor.listOutputDevices()
        if devices.count > 1 {
            let devSub = NSMenuItem(title: L("Output Device"), action: nil, keyEquivalent: "")
            let devMenu = NSMenu()
            for dev in devices {
                let isCurrent = dev.id == s.deviceID
                let item = actionItem(dev.name, #selector(selectOutputDevice(_:)), represented: NSNumber(value: dev.id),
                                      state: isCurrent ? .on : .off)
                item.image = ComponentRenderer.volumeMenuIcon(
                    for: dev.kind,
                    level: isCurrent ? s.volume : 0.7,
                    muted: isCurrent ? s.effectivelyMuted : false,
                    hasVolumeControl: isCurrent ? s.hasVolumeControl : true,
                    isPresent: true,
                    pointSize: 13
                )
                devMenu.addItem(item)
            }
            devSub.submenu = devMenu
            menu.addItem(devSub)
            menu.addItem(.separator())
        }
        menu.addItem(actionItem(L("Open Sound Settings…"), #selector(openSoundSettings)))
    }

    private func buildProxySection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Proxy", font: menuHeaderFont)); menu.addItem(.separator()) }
        let st = proxyStatus
        if st.connected {
            menu.addItem(disabledItem("↑ \(ProxyFormatter.rate(st.traffic.up))   ↓ \(ProxyFormatter.rate(st.traffic.down))"))
            menu.addItem(.separator())
            menu.addItem(disabledItem("Total ↑:  \(ProxyFormatter.bytes(st.uploadTotal))"))
            menu.addItem(disabledItem("Total ↓:  \(ProxyFormatter.bytes(st.downloadTotal))"))
            menu.addItem(disabledItem("Connections:  \(st.connectionCount)"))
            if st.memory > 0 { menu.addItem(disabledItem("Memory:  \(ProxyFormatter.bytes(st.memory))")) }
            if !st.version.isEmpty { menu.addItem(disabledItem("Core:  mihomo \(st.version)")) }
        } else {
            menu.addItem(disabledItem("Disconnected"))
            if !st.lastError.isEmpty { menu.addItem(disabledItem(st.lastError)) }
        }
        menu.addItem(.separator())
        menu.addItem(actionItem("Test Connection", #selector(testProxyConnection)))
    }

    private func buildIMESection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem(L("Input Source"), font: menuHeaderFont)); menu.addItem(.separator()) }
        let current = latestIMESample ?? IMEMonitor.snapshot()
        let currentID = current?.id
        let sources = IMEMonitor.selectableSources()
        if sources.isEmpty {
            menu.addItem(disabledItem(current?.localizedName ?? "—"))
        } else {
            for src in sources {
                let item = actionItem(src.localizedName, #selector(selectIMESource(_:)),
                                      represented: src.id,
                                      state: src.id == currentID ? .on : .off)
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(actionItem(L("Show Emoji & Symbols"), #selector(showEmojiPalette)))
        menu.addItem(actionItem(L("Show Keyboard Viewer"), #selector(showKeyboardViewer)))
        menu.addItem(.separator())
        menu.addItem(actionItem(L("Open Keyboard Settings…"), #selector(openKeyboardSettings)))
    }

    private func buildNowPlayingSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader {
            menu.addItem(disabledItem(L("Now Playing"), font: menuHeaderFont))
            menu.addItem(.separator())
        }
        guard let s = latestNowPlayingSample else {
            menu.addItem(disabledItem(L("Not Playing")))
            return
        }

        // 大封面（自定义 view，突破菜单项最大高度限制）
        if let art = s.artwork {
            addArtworkMenuImage(art, to: menu)
        }

        let titleItem = disabledItem(s.title.isEmpty ? "—" : s.title, font: menuHeaderFont)
        menu.addItem(titleItem)
        if !s.artist.isEmpty {
            menu.addItem(disabledItem(s.artist))
        }
        if !s.album.isEmpty {
            menu.addItem(disabledItem(s.album))
        }
        menu.addItem(.separator())

        if s.duration > 0 {
            let elapsed = s.extrapolatedElapsed()
            menu.addItem(disabledItem("\(formatTime(elapsed))  /  \(formatTime(s.duration))"))
        }
        menu.addItem(disabledItem(s.isPlaying ? L("Playing") : L("Paused")))
        if Settings.shared.nowPlayingLyricsEnabled {
            switch LyricsWebSocketServer.shared.status {
            case .listening(let port, let clients):
                menu.addItem(disabledItem(String(format: L("Lyrics WS: 127.0.0.1:%d (%d connected)"), port, clients)))
            case .starting(let port):
                menu.addItem(disabledItem(String(format: L("Lyrics WS: starting on %d…"), port)))
            case .failed(_, let message):
                menu.addItem(disabledItem(String(format: L("Lyrics WS error: %@"), message)))
            case .stopped:
                menu.addItem(disabledItem(L("Lyrics WS: Stopped")))
            }
        }
        menu.addItem(.separator())

        // 播放控制：上一首 / 播放或暂停 / 下一首
        let symbolSize = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let prev = actionItem(L("Previous"), #selector(nowPlayingPrevious))
        prev.image = NSImage(systemSymbolName: "backward.fill", accessibilityDescription: nil)?.withSymbolConfiguration(symbolSize)
        menu.addItem(prev)
        let toggle = actionItem(L("Play/Pause"), #selector(nowPlayingTogglePlayPause))
        toggle.image = NSImage(systemSymbolName: s.isPlaying ? "pause.fill" : "play.fill", accessibilityDescription: nil)?.withSymbolConfiguration(symbolSize)
        menu.addItem(toggle)
        let next = actionItem(L("Next"), #selector(nowPlayingNext))
        next.image = NSImage(systemSymbolName: "forward.fill", accessibilityDescription: nil)?.withSymbolConfiguration(symbolSize)
        menu.addItem(next)
        menu.addItem(.separator())

        if s.appPID > 0, NSRunningApplication(processIdentifier: pid_t(s.appPID)) != nil {
            let name = s.appDisplayName.isEmpty ? L("Music App") : s.appDisplayName
            menu.addItem(actionItem(String(format: L("Open %@…"), name), #selector(openNowPlayingApp)))
        }
    }

    /// 在菜单中插入一张大尺寸封面图
    private func addArtworkMenuImage(_ image: NSImage, to menu: NSMenu) {
        let size: CGFloat = 128
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false

        let imageView = NSImageView(frame: NSRect(x: 24, y: 8, width: size, height: size))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 10
        imageView.layer?.masksToBounds = true

        let container = NSView(frame: NSRect(x: 0, y: 0, width: size + 40, height: size + 16))
        container.addSubview(imageView)
        item.view = container
        menu.addItem(item)
    }

    private func formatTime(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Actions

    @objc private func checkForUpdates() {
        AppUpdater.shared.checkForUpdates(interactive: true)
    }

    @objc private func openSettings() {
        SettingsWindowController.show()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func openDateTimeSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openNowPlayingApp() {
        guard let pid = latestNowPlayingSample?.appPID, pid > 0,
              let app = NSRunningApplication(processIdentifier: pid_t(pid)) else { return }
        app.activate(options: [.activateAllWindows])
    }

    @objc private func nowPlayingPrevious() {
        NowPlayingAdapter.send(command: 5) // kMRAPreviousTrack
    }

    @objc private func nowPlayingTogglePlayPause() {
        NowPlayingAdapter.send(command: 2) // kMRATogglePlayPause
    }

    @objc private func nowPlayingNext() {
        NowPlayingAdapter.send(command: 4) // kMRANextTrack
    }

    @objc private func toggleWiFiPower() {
        let on = latestWiFiSample?.isPoweredOn ?? false
        WiFiMonitor.setPower(!on)
        refreshWiFiSoon(delay: 0.3)
    }

    @objc private func disconnectWiFi() {
        WiFiMonitor.disconnect()
        refreshWiFiSoon(delay: 0.3)
    }

    @objc private func connectWiFi(_ sender: NSMenuItem) {
        guard let net = sender.representedObject as? WiFiNetwork else { return }
        if net.isSecure {
            promptPasswordAndConnect(net)
        } else {
            performWiFiConnect(net, password: nil, promptOnFailure: true)
        }
    }

    private func promptPasswordAndConnect(_ net: WiFiNetwork) {
        let alert = NSAlert()
        alert.messageText = String(format: L("Connect to %@"), net.ssid)
        alert.informativeText = L("Enter the Wi-Fi password.")
        alert.addButton(withTitle: L("Join"))
        alert.addButton(withTitle: L("Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            performWiFiConnect(net, password: field.stringValue, promptOnFailure: false)
        }
    }

    private func performWiFiConnect(_ net: WiFiNetwork, password: String?, promptOnFailure: Bool) {
        WiFiMonitor.beginConnecting(ssid: net.ssid)
        refreshWiFiState()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = WiFiMonitor.connect(to: net.network, password: password)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isShutDown else { return }
                WiFiMonitor.endConnecting(error: result.ok ? nil : (result.error ?? L("Unknown error")))
                self.refreshWiFiState()
                if !result.ok {
                    if promptOnFailure {
                        self.promptPasswordAndConnect(net)
                    } else {
                        let err = NSAlert()
                        err.messageText = L("Could not connect")
                        err.informativeText = result.error ?? L("Unknown error")
                        err.runModal()
                    }
                } else {
                    self.refreshWiFiSoon(delay: 0.5)
                }
            }
        }
    }

    private func refreshWiFiSoon(delay: TimeInterval = 0.5) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.refreshWiFiState()
        }
    }

    @objc private func setVolumeLevel(_ sender: NSMenuItem) {
        guard let pct = sender.representedObject as? Int,
              let dev = latestVolumeSample?.deviceID ?? Optional(VolumeMonitor.defaultOutputDevice) else { return }
        if VolumeMonitor.readMute(dev), pct > 0 { VolumeMonitor.setMute(false, device: dev) }
        VolumeMonitor.setVolume(Double(pct) / 100.0, device: dev)
        latestVolumeSample = VolumeMonitor.snapshot()
        markDirty("volume")
        renderStatusBar()
    }

    @objc private func toggleMute() {
        let dev = latestVolumeSample?.deviceID ?? VolumeMonitor.defaultOutputDevice
        let muted = VolumeMonitor.readMute(dev)
        VolumeMonitor.setMute(!muted, device: dev)
        latestVolumeSample = VolumeMonitor.snapshot()
        markDirty("volume")
        renderStatusBar()
    }

    @objc private func selectOutputDevice(_ sender: NSMenuItem) {
        guard let num = sender.representedObject as? NSNumber else { return }
        VolumeMonitor.setDefaultOutputDevice(AudioDeviceID(num.uint32Value))
        VolumeMonitor.snapshotAsync { [weak self] sample in
            guard let self = self else { return }
            self.latestVolumeSample = sample
            self.volumeHasDevice = (sample != nil)
            self.markDirty("volume")
            self.renderStatusBar()
        }
    }

    @objc private func testProxyConnection() {
        proxyMonitor?.testConnection { ok, version in
            let alert = NSAlert()
            if ok {
                alert.messageText = "Connected"
                alert.informativeText = "mihomo \(version)"
            } else {
                alert.messageText = "Connection Failed"
                alert.informativeText = "Could not reach the controller. Check the socket path or URL in Settings."
            }
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func selectIMESource(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if let src = IMEMonitor.selectableSources().first(where: { $0.id == id }) {
            IMEMonitor.select(src)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.latestIMESample = IMEMonitor.snapshot()
                self?.markDirty("ime")
                self?.renderStatusBar()
            }
        }
    }

    @objc private func showEmojiPalette() {
        NSApp.activate(ignoringOtherApps: true)
        IMEMonitor.showEmojiPalette()
    }

    @objc private func showKeyboardViewer() {
        IMEMonitor.showKeyboardViewer()
    }

    @objc private func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLowPowerMode() {
        PowerMonitor.setLowPowerMode(!lowPowerModeOn)
        // 提权命令异步返回，稍后刷新缓存与显示
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.lowPowerModeOn = PowerMonitor.isLowPowerMode()
            self?.markDirty("power")
            self?.renderStatusBar()
        }
    }

    @objc private func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Audio Visualizer

    @objc private func screenDidLock() {
        isScreenLocked = true
        pauseAudioVisualizerForSystemState()
        updatePowerAnimTimer()
    }

    @objc private func screenDidUnlock() {
        isScreenLocked = false
        resumeAudioVisualizerAfterSystemState()
        updatePowerAnimTimer()
    }

    @objc private func systemWillSleep() {
        isSystemSleeping = true
        pauseAudioVisualizerForSystemState()
        updatePowerAnimTimer()
    }

    @objc private func systemDidWake() {
        isSystemSleeping = false
        resumeAudioVisualizerAfterSystemState()
        updatePowerAnimTimer()
    }

    private func pauseAudioVisualizerForSystemState() {
        stopVisualizerTimer()
        audioPausedForSilence = false
        audioTapManager?.pause(monitorOutputActivity: false)
    }

    private func resumeAudioVisualizerAfterSystemState() {
        guard !isShutDown, !isScreenLocked, !isSystemSleeping, audioVisualizerVisible else { return }
        audioPausedForSilence = false
        audioSilentSince = 0
        audioSilencePauseRequireSound = false
        audioSilencePauseSuppressedUntil = 0
        setupAudioVisualizerIfNeeded()
    }

    private func setupAudioVisualizerIfNeeded() {
        guard audioVisualizerVisible else {
            audioPausedForSilence = false
            stopVisualizerTimer()
            audioTapManager?.stop()
            return
        }

        if isScreenLocked || isSystemSleeping {
            stopVisualizerTimer()
            audioTapManager?.pause(monitorOutputActivity: false)
            return
        }

        if audioTapManager == nil {
            let manager = AudioTapManager(ringBuffer: audioRingBuffer)
            manager.onSampleRateChange = { [weak self] rate in
                self?.audioFFTAnalyzer.setSampleRate(rate)
            }
            manager.onOutputActivityDetected = { [weak self] in
                guard let self, !self.isShutDown, !self.isScreenLocked, !self.isSystemSleeping, self.audioVisualizerVisible else { return }
                self.audioPausedForSilence = false
                self.audioSilentSince = 0
                self.audioSilencePauseRequireSound = false
                self.audioSilencePauseSuppressedUntil = 0
                self.startVisualizerTimer(lowPower: false)
            }
            manager.onSilencePauseAborted = { [weak self] in
                guard let self, !self.isShutDown, !self.isScreenLocked, !self.isSystemSleeping, self.audioVisualizerVisible else { return }
                self.audioPausedForSilence = false
                // 仍有应用占用音频输出（如静音通话）：下次必须先检测到声音再尝试静音暂停，且至少间隔 60s
                self.audioSilencePauseRequireSound = true
                self.audioSilencePauseSuppressedUntil = CFAbsoluteTimeGetCurrent() + 60.0
                self.startVisualizerTimer(lowPower: true)
            }
            audioTapManager = manager
        }

        if let manager = audioTapManager {
            if manager.isPaused {
                audioPausedForSilence = false
                manager.resume()
            } else if !manager.isRunning {
                manager.start()
            }
        }

        startVisualizerTimer(lowPower: audioVisualizerInLowPower)
    }

    private func startVisualizerTimer(lowPower: Bool = false) {
        let settings = Settings.shared
        let fps = Double(settings.audioVisualizerFPS)
        let targetInterval = lowPower ? 0.1 : max(0.016, 1.0 / max(10.0, fps))
        if visualizerTimer != nil && audioVisualizerInLowPower == lowPower && abs(visualizerInterval - targetInterval) < 1e-4 {
            return
        }
        visualizerTimer?.invalidate()
        audioVisualizerInLowPower = lowPower
        visualizerInterval = targetInterval

        let t = Timer.scheduledTimer(withTimeInterval: targetInterval, repeats: true) { [weak self] _ in
            self?.tickAudioVisualizer()
        }
        t.tolerance = lowPower ? 0.02 : targetInterval * 0.1
        visualizerTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func stopVisualizerTimer() {
        visualizerTimer?.invalidate()
        visualizerTimer = nil
        visualizerInterval = 0
        audioVisualizerInLowPower = false
        audioSilentSince = 0
    }

    private func tickAudioVisualizer() {
        guard audioVisualizerVisible else { return }
        let settings = Settings.shared

        let values = audioFFTAnalyzer.process(
            ringBuffer: audioRingBuffer,
            bandCount: settings.audioVisualizerBands,
            sensitivity: settings.audioVisualizerSensitivity,
            autoGain: settings.audioVisualizerAutoGain
        )

        let changed = values.count != lastVisualizerValues.count
            || zip(values, lastVisualizerValues).contains { abs($0 - $1) >= 0.002 }

        if audioFFTAnalyzer.isSilent {
            let now = CFAbsoluteTimeGetCurrent()
            if audioSilentSince == 0 {
                audioSilentSince = now
            } else if !changed && now - audioSilentSince >= 1.0 && !audioVisualizerInLowPower {
                // 连续静音超过 1s 且频段已归零：降频至 10Hz 探测，检测到声音立即恢复全速 FPS
                startVisualizerTimer(lowPower: true)
            }
            if !changed,
               !audioPausedForSilence,
               !audioSilencePauseRequireSound,
               now >= audioSilencePauseSuppressedUntil,
               now - audioSilentSince >= Self.audioSilencePauseDelay {
                // 连续静音超过 15s：暂停 AudioTap 释放 PreventUserIdleSystemSleep 休眠断言
                audioPausedForSilence = true
                stopVisualizerTimer()
                audioTapManager?.pause(monitorOutputActivity: true)
                return
            }
        } else {
            audioSilentSince = 0
            audioSilencePauseRequireSound = false
            audioSilencePauseSuppressedUntil = 0
            if audioVisualizerInLowPower {
                startVisualizerTimer(lowPower: false)
            }
        }

        guard changed else { return }
        lastVisualizerValues = values

        // 直接更新 GPU CALayer 驱动的 SpectrumView，彻底避免 60fps 赋值 button.image
        if spectrumView.superview != nil {
            spectrumView.update(values: values, animated: false)
        } else {
            markDirty("audioVisualizer")
            renderStatusBar()
        }
    }

    // MARK: - Audio Visualizer Menu

    private func buildAudioVisualizerSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader {
            menu.addItem(disabledItem(L("Audio Visualizer"), font: menuHeaderFont))
            menu.addItem(.separator())
        }

        if let snap = latestVolumeSample ?? VolumeMonitor.snapshot() {
            menu.addItem(disabledItem("\(L("Output:"))  \(snap.deviceName)"))
        }
        let statusText = (audioTapManager?.isRunning ?? false) ? L("Audio Capture Active") : L("Audio Capture Inactive")
        menu.addItem(disabledItem("Status:  \(statusText)"))
        menu.addItem(.separator())

        // 样式快捷选择
        let styleMenu = NSMenu()
        for st in AudioVisualizerStyle.allCases {
            let title: String
            switch st {
            case .spectrum: title = L("Spectrum (Bars)")
            case .mirror: title = L("Mirror Spectrum")
            case .waveform: title = L("Waveform")
            case .minimal: title = L("Minimal")
            }
            let item = actionItem(title, #selector(selectAudioVisualizerStyle(_:)), state: Settings.shared.audioVisualizerStyle == st ? .on : .off)
            item.representedObject = st.rawValue
            styleMenu.addItem(item)
        }
        let styleItem = NSMenuItem(title: L("Visualizer Style:"), action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        // 频段快捷选择
        let bandsMenu = NSMenu()
        for b in [16, 24, 32] {
            let label = "\(b) " + L("Bands:").replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "：", with: "")
            let item = actionItem(label, #selector(selectAudioVisualizerBands(_:)), state: Settings.shared.audioVisualizerBands == b ? .on : .off)
            item.representedObject = b
            bandsMenu.addItem(item)
        }
        let bandsItem = NSMenuItem(title: L("Bands:"), action: nil, keyEquivalent: "")
        bandsItem.submenu = bandsMenu
        menu.addItem(bandsItem)

        // 灵敏度快捷选择
        let sensMenu = NSMenu()
        for s in [0.8, 1.0, 1.2, 1.5, 2.0] {
            let item = actionItem(String(format: "%.1fx", s), #selector(selectAudioVisualizerSensitivity(_:)), state: abs(Settings.shared.audioVisualizerSensitivity - s) < 0.05 ? .on : .off)
            item.representedObject = s
            sensMenu.addItem(item)
        }
        let sensItem = NSMenuItem(title: L("Sensitivity:"), action: nil, keyEquivalent: "")
        sensItem.submenu = sensMenu
        menu.addItem(sensItem)

        menu.addItem(.separator())
        menu.addItem(actionItem(L("Open Sound Settings…"), #selector(openSoundSettings)))
    }

    @objc private func selectAudioVisualizerStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Int, let st = AudioVisualizerStyle(rawValue: raw) {
            Settings.shared.audioVisualizerStyle = st
        }
    }

    @objc private func selectAudioVisualizerBands(_ sender: NSMenuItem) {
        if let b = sender.representedObject as? Int {
            Settings.shared.audioVisualizerBands = b
        }
    }

    @objc private func selectAudioVisualizerSensitivity(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? Double {
            Settings.shared.audioVisualizerSensitivity = s
        }
    }
}
