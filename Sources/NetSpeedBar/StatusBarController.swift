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
    /// 缓存的低电量模式状态（低频轮询更新，用于电池填充变橙）
    private var lowPowerModeOn: Bool = false
    private var lowPowerTickCount: Int = 0
    private var imeTickCount: Int = 0

    // Clock
    private let clockFormatter = ClockFormatter()
    private var clockTickCount: Int = 0
    private var clockFlashOn: Bool = false

    // Wi-Fi
    private var latestWiFiSample: WiFiSample?
    private var wifiHasHardware: Bool = WiFiMonitor.hasWiFi
    private var wifiEventMonitor: WiFiEventMonitor?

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

    // Audio Visualizer
    private var audioTapManager: AudioTapManager?
    private let audioRingBuffer = AudioRingBuffer(capacity: 16384)
    private let audioFFTAnalyzer = AudioFFTAnalyzer()
    private var spectrumView: SpectrumView?
    private var spectrumConfigured: Bool = false
    private var visualizerTimer: Timer?
    private var lastVisualizerValues: [Float] = []
    private var lastAudioStyle: AudioVisualizerStyle?
    private var lastAudioBands: Int?
    private var lastAudioWidth: CGFloat?
    private var lastAudioColorMode: AudioColorMode?
    private var lastAudioVisualizerVisible: Bool?

    // 组件宽度记忆：防止数字宽度变化导致菜单栏抽动，锁定为历史最大宽度
    private var lockedWidths: [String: CGFloat] = [:]

    private var coreGridView: CoreGridView?
    private var coreGridConfigured = false
    private var lastCoreGridBlocks: [BlockLayout] = []
    private var lastCoreGridIsGradient: Bool = false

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

        setupPowerSourceNotification()
    }

    deinit {
        timer?.invalidate()
        blinkTimer?.invalidate()
        scrollTimer?.invalidate()
        stopVisualizerTimer()
        audioTapManager?.stop()
        detachSpectrumView()
        proxyMonitor?.stop()
        volumeObserver?.stop()
        wifiEventMonitor?.stop()
        if let token = imeObserver { IMEMonitor.removeObserver(token) }
        NowPlayingMonitor.stop()
        NotificationCenter.default.removeObserver(self)
        if let src = powerSourceRunLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
        }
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
            self.renderStatusBar()
        }
    }

    /// Wi-Fi 事件监听：用 CoreWLAN 事件（电源/连接/RSSI）替代定时轮询
    private func setupWiFiMonitorIfNeeded() {
        wifiEventMonitor?.stop()
        wifiEventMonitor = nil
        guard Settings.shared.showWiFi, WiFiMonitor.hasWiFi else { return }
        let monitor = WiFiEventMonitor { [weak self] in
            guard let self = self else { return }
            self.latestWiFiSample = WiFiMonitor.snapshot()
            self.renderStatusBar()
        }
        monitor.start()
        wifiEventMonitor = monitor
        latestWiFiSample = WiFiMonitor.snapshot()
    }

    /// 输入法监听：监听系统输入法切换的分布式通知
    private func setupIMEMonitorIfNeeded() {
        if let token = imeObserver { IMEMonitor.removeObserver(token); imeObserver = nil }
        guard Settings.shared.showIME else { return }
        imeObserver = IMEMonitor.addObserver { [weak self] in
            guard let self = self else { return }
            self.latestIMESample = IMEMonitor.snapshot()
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

        let isPlaying = sample?.isPlaying == true
        if isPlaying || latestNowPlayingSample == nil {
            latestNowPlayingSample = sample
            renderStatusBar()
            return
        }

        let pending = sample
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.nowPlayingHideWork = nil
            self.latestNowPlayingSample = pending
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
            latestNowPlayingSample = nil
            return
        }
        NowPlayingMonitor.start { [weak self] sample in
            self?.applyNowPlayingSample(sample)
        }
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
        renderStatusBar()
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

        if powerVisible {
            if let sample = PowerMonitor.snapshot() {
                latestPowerSample = sample
                recentPowerWatts.append(sample.watts(for: settings.powerMetric))
                // 滑动平均：保留最近 3 次采样
                if recentPowerWatts.count > 3 {
                    recentPowerWatts.removeFirst(recentPowerWatts.count - 3)
                }
            }
            // 低电量模式状态低频刷新（约每 10s）
            lowPowerTickCount += 1
            if lowPowerTickCount >= max(1, Int(10.0 / sampleInterval)) {
                lowPowerTickCount = 0
                lowPowerModeOn = PowerMonitor.isLowPowerMode()
            }
        }
        powerTickCount += 1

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

        // Now Playing：helper 推送状态更新；播放中每个 tick 重绘，推动进度条平滑前移
        var updateNowPlaying = false
        if settings.showNowPlaying,
           nowPlayingVisible,
           (latestNowPlayingSample?.isPlaying ?? false) {
            updateNowPlaying = true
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
        if updateCPU {
            cpuTickCount = 0
            if settings.cpuDisplayMode == .coreGrid {
                if let first = previousPerCoreSnapshot, let last = accPerCoreSnapshots.last {
                    displayPerCoreUsage = CPUMonitor.perCoreUsage(previous: first, current: last)
                    previousPerCoreSnapshot = last
                }
                accPerCoreSnapshots.removeAll()
            } else {
                if let first = previousCPUSnapshot, let last = accCPUSnapshots.last {
                    displayCPUUsage = CPUMonitor.usage(previous: first, current: last)
                    previousCPUSnapshot = last
                }
                accCPUSnapshots.removeAll()
            }
        }

        var updatePower = false
        if powerTickCount >= powerDisplayEveryN {
            powerTickCount = 0
            if powerVisible, let sample = latestPowerSample {
                let fallback = sample.watts(for: settings.powerMetric)
                let avg = recentPowerWatts.isEmpty ? fallback : recentPowerWatts.reduce(0, +) / Double(recentPowerWatts.count)
                displayPowerWatts = avg
                displayPowerPercentage = sample.percentage
                displayPowerCharging = sample.isCharging
                displayPowerAdapterConnected = sample.isAdapterConnected
                updatePower = true
            }
        }

        if settings.blinkActive {
            // blink timer handles rendering
        } else if updateDisplay || updateCPU || updatePower || updateClock || updateIME || updateNowPlaying {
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
        renderStatusBar()
    }

    private func startBlinkTimer() {
        guard blinkTimer == nil else { return }
        upPhase = 0
        downPhase = 0
        blinkTimer = Timer.scheduledTimer(
            timeInterval: Self.blinkTickInterval,
            target: self,
            selector: #selector(blinkTick),
            userInfo: nil,
            repeats: true
        )
        RunLoop.current.add(blinkTimer!, forMode: .common)
    }

    private func stopBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil
    }

    // MARK: - Scrolling title

    /// 超长歌名滚动模式下的驱动定时器：以 30fps 重绘，画面随绝对时间平滑移动。
    private static let scrollTickInterval: Double = 1.0 / 30.0

    @objc private func scrollTick() {
        renderStatusBar()
    }

    private func updateScrollTimer() {
        let shouldRun = Settings.shared.nowPlayingOverflow == .scroll
            && nowPlayingVisible
            && (latestNowPlayingSample?.isPlaying ?? false)
        if shouldRun {
            guard scrollTimer == nil else { return }
            scrollTimer = Timer.scheduledTimer(
                timeInterval: Self.scrollTickInterval,
                target: self,
                selector: #selector(scrollTick),
                userInfo: nil,
                repeats: true
            )
            RunLoop.current.add(scrollTimer!, forMode: .common)
        } else {
            scrollTimer?.invalidate()
            scrollTimer = nil
        }
    }

    // MARK: - Rendering

    private func resolveSymbols() -> (up: String, down: String) {
        let settings = Settings.shared
        let base = settings.resolvedSymbols

        guard settings.blinkActive else { return base }

        let speed = Double(max(1, settings.blinkSpeed))
        let onFraction = Self.blinkTickInterval * speed
        let upOn = upPhase.isNaN ? false : upPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothUpFreq
        let downOn = downPhase.isNaN ? false : downPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothDownFreq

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
            lowPowerMode: lowPowerModeOn
        )
    }

    private var wifiContext: ComponentRenderer.WiFiContext {
        ComponentRenderer.WiFiContext(sample: latestWiFiSample)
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

    private var nowPlayingContext: ComponentRenderer.NowPlayingContext {
        ComponentRenderer.NowPlayingContext(sample: latestNowPlayingSample)
    }

    private func renderNetworkImage(menuBarHeight: CGFloat) -> NSImage {
        ComponentRenderer.renderNetwork(ctx: networkContext, menuBarHeight: menuBarHeight)
    }

    /// coreGrid 模式由 CoreGridView 实时叠加，此处返回 nil。
    private func renderCPUImage(menuBarHeight: CGFloat) -> (NSImage, Bool)? {
        guard Settings.shared.cpuDisplayMode != .coreGrid else { return nil }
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

    private func renderNowPlayingImage(menuBarHeight: CGFloat) -> (NSImage, Bool) {
        ComponentRenderer.renderNowPlaying(ctx: nowPlayingContext, menuBarHeight: menuBarHeight)
    }

    private func renderStatusBar() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let settings = Settings.shared
        let showCPU = settings.showCPU
        let menuBarHeight = NSStatusBar.system.thickness

        let isCoreGrid = settings.cpuDisplayMode == .coreGrid

        if settings.separateComponents {
            if networkVisible {
                let netImage = lockedImage(id: "network", image: renderNetworkImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                netImage.isTemplate = true
                networkStatusItem?.button?.image = netImage
                networkStatusItem?.button?.title = ""
            }

            if showCPU {
                if isCoreGrid {
                    let (_, gridWidth, _) = ComponentRenderer.coreGridLayout(coreCount: displayPerCoreUsage.count, menuBarHeight: menuBarHeight)
                    let placeholder = NSImage(size: NSSize(width: ceil(gridWidth), height: menuBarHeight), flipped: false) { _ in true }
                    placeholder.isTemplate = true
                    cpuStatusItem?.button?.image = placeholder
                    cpuStatusItem?.button?.title = ""
                    updateCoreGridView(animated: true)
                } else if let (cpuImg, isTemplate) = renderCPUImage(menuBarHeight: menuBarHeight) {
                    detachCoreGridView()
                    let cpuImage = lockedImage(id: "cpu", image: cpuImg, menuBarHeight: menuBarHeight)
                    cpuImage.isTemplate = isTemplate
                    cpuStatusItem?.button?.image = cpuImage
                    cpuStatusItem?.button?.title = ""
                }
            }

            if powerVisible {
                let (powerImg, isTemplate) = renderPowerImage(menuBarHeight: menuBarHeight)
                let powerImage = lockedImage(id: "power", image: powerImg, menuBarHeight: menuBarHeight)
                powerImage.isTemplate = isTemplate
                powerStatusItem?.button?.image = powerImage
                powerStatusItem?.button?.title = ""
            }

            if clockVisible, let item = clockStatusItem {
                let img = lockedImage(id: "clock", image: renderClockImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                item.button?.image = img
                item.button?.title = ""
            }
            if wifiVisible, let item = wifiStatusItem {
                let img = lockedImage(id: "wifi", image: renderWiFiImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                item.button?.image = img
                item.button?.title = ""
            }
            if volumeVisible, let item = volumeStatusItem {
                let img = lockedImage(id: "volume", image: renderVolumeImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                item.button?.image = img
                item.button?.title = ""
            }
            if proxyVisible, let item = proxyStatusItem {
                let img = lockedImage(id: "proxy", image: renderProxyImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                img.isTemplate = true
                item.button?.image = img
                item.button?.title = ""
            }
            if imeVisible, let item = imeStatusItem {
                let img = lockedImage(id: "ime", image: renderIMEImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight, align: .center)
                img.isTemplate = true
                item.button?.image = img
                item.button?.title = ""
            }
            if audioVisualizerVisible, let item = audioVisualizerStatusItem {
                let w = SpectrumView.actualWidth(for: settings.audioVisualizerWidth, style: settings.audioVisualizerStyle, bandCount: settings.audioVisualizerBands)
                let placeholder = NSImage(size: NSSize(width: ceil(w), height: menuBarHeight), flipped: false) { _ in true }
                placeholder.isTemplate = true
                item.button?.image = placeholder
                item.button?.title = ""
                updateSpectrumView(animated: false, xOffset: 0)
            } else if settings.separateComponents {
                detachSpectrumView()
            }
            if let item = nowPlayingStatusItem {
                // 播放/空闲只切换可见性，不重建 status item（重建会让整条菜单栏闪没）
                let visible = nowPlayingVisible
                if item.isVisible != visible { item.isVisible = visible }
                if visible {
                    let (npImage, isTemplate) = renderNowPlayingImage(menuBarHeight: menuBarHeight)
                    let locked = lockNowPlayingImage(npImage, menuBarHeight: menuBarHeight)
                    locked.isTemplate = isTemplate
                    item.button?.image = locked
                    item.button?.title = ""
                } else if item.button?.image != nil {
                    item.button?.image = nil
                }
            }
        } else {
            renderCombined(menuBarHeight: menuBarHeight, showCPU: showCPU, isCoreGrid: isCoreGrid)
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
            return image
        }
        return lockedImage(id: "nowPlaying", image: image, menuBarHeight: menuBarHeight)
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
        // 对齐绘制到更宽的画布
        let padded = NSImage(size: NSSize(width: ceil(locked), height: menuBarHeight), flipped: false) { _ in
            image.draw(at: NSPoint(x: dx, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        padded.isTemplate = image.isTemplate
        return padded
    }

    private enum LockAlign { case right, center }

    private struct RenderSegment {
        let id: String
        let image: NSImage?   // nil => coreGrid live overlay
        let width: CGFloat
    }

    private func renderCombined(menuBarHeight: CGFloat, showCPU: Bool, isCoreGrid: Bool) {
        let settings = Settings.shared
        let sectionGap: CGFloat = settings.sectionGap

        var segments: [RenderSegment] = []
        var hasCoreGrid = false
        var hasAudioVisualizer = false
        var allTemplate = true

        for id in settings.componentOrder {
            switch id {
            case "network":
                guard networkVisible else { continue }
                let netImage = lockedImage(id: "network", image: renderNetworkImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: netImage, width: netImage.size.width))
            case "cpu":
                guard showCPU else { continue }
                if isCoreGrid {
                    let (_, gridWidth, _) = ComponentRenderer.coreGridLayout(coreCount: displayPerCoreUsage.count, menuBarHeight: menuBarHeight)
                    segments.append(RenderSegment(id: id, image: nil, width: ceil(gridWidth)))
                    hasCoreGrid = true
                } else if let (cpuImg, _) = renderCPUImage(menuBarHeight: menuBarHeight) {
                    let cpuImage = lockedImage(id: "cpu", image: cpuImg, menuBarHeight: menuBarHeight)
                    segments.append(RenderSegment(id: id, image: cpuImage, width: cpuImage.size.width))
                }
            case "power":
                guard powerVisible else { continue }
                let (powerImg, isTemplate) = renderPowerImage(menuBarHeight: menuBarHeight)
                if !isTemplate { allTemplate = false }
                let powerImage = lockedImage(id: "power", image: powerImg, menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: powerImage, width: powerImage.size.width))
            case "clock":
                guard clockVisible else { continue }
                let img = lockedImage(id: "clock", image: renderClockImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: img, width: img.size.width))
            case "wifi":
                guard wifiVisible else { continue }
                let img = lockedImage(id: "wifi", image: renderWiFiImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: img, width: img.size.width))
            case "volume":
                guard volumeVisible else { continue }
                let img = lockedImage(id: "volume", image: renderVolumeImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: img, width: img.size.width))
            case "proxy":
                guard proxyVisible else { continue }
                let img = lockedImage(id: "proxy", image: renderProxyImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: img, width: img.size.width))
            case "ime":
                guard imeVisible else { continue }
                let img = lockedImage(id: "ime", image: renderIMEImage(menuBarHeight: menuBarHeight), menuBarHeight: menuBarHeight, align: .center)
                segments.append(RenderSegment(id: id, image: img, width: img.size.width))
            case "audioVisualizer":
                guard audioVisualizerVisible else { continue }
                let width = SpectrumView.actualWidth(for: settings.audioVisualizerWidth, style: settings.audioVisualizerStyle, bandCount: settings.audioVisualizerBands)
                segments.append(RenderSegment(id: id, image: nil, width: ceil(width)))
                hasAudioVisualizer = true
            case "nowPlaying":
                guard nowPlayingVisible else { continue }
                let (npImage, isTemplate) = renderNowPlayingImage(menuBarHeight: menuBarHeight)
                if !isTemplate { allTemplate = false }
                let npLocked = lockNowPlayingImage(npImage, menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: npLocked, width: npLocked.size.width))
            default:
                break
            }
        }

        if !hasCoreGrid {
            detachCoreGridView()
        }
        if !hasAudioVisualizer {
            detachSpectrumView()
        }

        guard !segments.isEmpty else { return }

        // 计算每个段的 x 偏移
        var offsets: [CGFloat] = []
        var x: CGFloat = 0
        for (i, seg) in segments.enumerated() {
            offsets.append(x)
            x += seg.width
            if i < segments.count - 1 {
                x += sectionGap
            }
        }
        let totalWidth = x

        let combined = NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
            for (i, seg) in segments.enumerated() {
                if let image = seg.image {
                    image.draw(at: NSPoint(x: offsets[i], y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
                }
            }
            return true
        }
        combined.isTemplate = allTemplate
        mainStatusItem?.button?.image = combined
        mainStatusItem?.button?.title = ""

        if hasCoreGrid, let idx = segments.firstIndex(where: { $0.id == "cpu" && $0.image == nil }) {
            updateCoreGridView(animated: true, xOffset: offsets[idx])
        }
        if hasAudioVisualizer, let idx = segments.firstIndex(where: { $0.id == "audioVisualizer" }) {
            updateSpectrumView(animated: false, xOffset: offsets[idx])
        }
    }



    private func updateCoreGridView(animated: Bool, xOffset: CGFloat = 0) {
        let settings = Settings.shared
        let usages = displayPerCoreUsage
        let menuBarHeight = NSStatusBar.system.thickness
        guard !usages.isEmpty else { return }

        let (blocks, gridWidth, isGradient) = ComponentRenderer.coreGridLayout(coreCount: usages.count, menuBarHeight: menuBarHeight)

        let targetButton: NSButton?
        if settings.separateComponents {
            targetButton = cpuStatusItem?.button
        } else {
            targetButton = mainStatusItem?.button
        }
        guard let button = targetButton else { return }

        if coreGridView == nil {
            let v = CoreGridView(frame: .zero)
            coreGridView = v
            coreGridConfigured = false
        }
        let view = coreGridView!

        if view.superview !== button {
            view.removeFromSuperview()
            button.addSubview(view)
            coreGridConfigured = false
        }

        // Align to the actual image rect inside the button (accounts for button insets)
        let imageRect = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
        let viewFrame = CGRect(x: imageRect.minX + xOffset, y: 0, width: ceil(gridWidth), height: menuBarHeight)
        if view.frame != viewFrame {
            view.frame = viewFrame
            coreGridConfigured = false
        }

        let needsReconfigure = !coreGridConfigured
            || lastCoreGridBlocks.count != blocks.count
            || lastCoreGridIsGradient != isGradient

        if needsReconfigure {
            view.configure(coreCount: usages.count, blocks: blocks, menuBarHeight: menuBarHeight, isGradient: isGradient)
            lastCoreGridBlocks = blocks
            lastCoreGridIsGradient = isGradient
            coreGridConfigured = true
        }

        view.update(usages: usages, blocks: blocks, isGradient: isGradient, animated: animated)
    }

    private func detachCoreGridView() {
        coreGridView?.removeFromSuperview()
        coreGridConfigured = false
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

        // 设置变化可能改变字体/布局，历史宽度失效，清空重新累计
        lockedWidths.removeAll()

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
            detachSpectrumView()
            detachCoreGridView()
            rebuildStatusItems()
            coreGridConfigured = false
            spectrumConfigured = false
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
        }

        displayEveryN = max(1, Int(settings.updateInterval / sampleInterval))
        cpuDisplayEveryN = max(1, Int(settings.cpuUpdateInterval / sampleInterval))
        powerDisplayEveryN = max(1, Int(settings.powerUpdateInterval / sampleInterval))

        if settings.blinkActive {
            startBlinkTimer()
        } else {
            stopBlinkTimer()
        }

        if settings.showCPU {
            if settings.cpuDisplayMode == .coreGrid {
                if previousPerCoreSnapshot == nil {
                    previousPerCoreSnapshot = CPUMonitor.perCoreSnapshot()
                }
            } else {
                detachCoreGridView()
                if previousCPUSnapshot == nil {
                    previousCPUSnapshot = CPUMonitor.snapshot()
                }
            }
            coreGridConfigured = false
        } else {
            detachCoreGridView()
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
                addSubmenu(to: menu, title: L("Volume"), symbol: "speaker.wave.2.fill") { self.buildVolumeSection($0, showHeader: false) }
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

    private func buildWiFiSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Wi-Fi", font: menuHeaderFont)); menu.addItem(.separator()) }
        let sample = latestWiFiSample ?? WiFiMonitor.snapshot()
        let poweredOn = sample?.isPoweredOn ?? false

        // 开关
        let toggle = actionItem(poweredOn ? "Turn Wi-Fi Off" : "Turn Wi-Fi On", #selector(toggleWiFiPower))
        menu.addItem(toggle)
        menu.addItem(.separator())

        if poweredOn {
            if let s = sample, s.isConnected {
                menu.addItem(disabledItem("Network:  \(s.ssid ?? "—")"))
                menu.addItem(disabledItem("Signal:  \(s.signalPercent)%  (\(s.rssi) dBm)"))
                if let ch = s.channelInfo { menu.addItem(disabledItem("Channel:  \(ch)")) }
                if let sec = s.security { menu.addItem(disabledItem("Security:  \(sec)")) }
                if s.txRate > 0 { menu.addItem(disabledItem(String(format: "Tx Rate:  %.0f Mbps", s.txRate))) }
                menu.addItem(.separator())
                menu.addItem(actionItem("Disconnect", #selector(disconnectWiFi)))
            } else {
                menu.addItem(disabledItem("Not connected"))
            }
            menu.addItem(.separator())
            // 附近网络扫描
            if WiFiMonitor.locationAuthorized {
                let networks = WiFiMonitor.scan()
                if networks.isEmpty {
                    menu.addItem(disabledItem("No networks found"))
                } else {
                    let sub = disabledItem("Nearby Networks")
                    menu.addItem(sub)
                    for net in networks.prefix(12) {
                        let mark = (sample?.ssid == net.ssid) ? "✓ " : "  "
                        let lock = net.isSecure ? " 🔒" : ""
                        let item = actionItem("\(mark)\(net.ssid)  [\(net.signalBars)/4]\(lock)", #selector(connectWiFi(_:)), represented: net)
                        menu.addItem(item)
                    }
                }
            } else {
                menu.addItem(disabledItem("Enable Location access to scan"))
            }
        }
        menu.addItem(.separator())
        menu.addItem(actionItem("Open Network Settings…", #selector(openNetworkSettings)))
    }

    private func buildVolumeSection(_ menu: NSMenu, showHeader: Bool) {
        if showHeader { menu.addItem(disabledItem("Volume", font: menuHeaderFont)); menu.addItem(.separator()) }
        let sample = latestVolumeSample ?? VolumeMonitor.snapshot()
        guard let s = sample else { menu.addItem(disabledItem("No output device")); return }

        menu.addItem(disabledItem("Device:  \(s.deviceName)"))
        menu.addItem(disabledItem("Level:  \(s.volumePercent)%\(s.isMuted ? "  (muted)" : "")"))
        menu.addItem(.separator())

        // 音量快捷档位
        let levelSub = NSMenuItem(title: "Set Volume", action: nil, keyEquivalent: "")
        let levelMenu = NSMenu()
        for pct in [0, 25, 50, 75, 100] {
            let item = actionItem("\(pct)%", #selector(setVolumeLevel(_:)), represented: pct,
                                  state: abs(s.volume * 100 - Double(pct)) < 12.5 ? .on : .off)
            levelMenu.addItem(item)
        }
        levelSub.submenu = levelMenu
        menu.addItem(levelSub)

        menu.addItem(actionItem(s.isMuted ? "Unmute" : "Mute", #selector(toggleMute)))
        menu.addItem(.separator())

        // 输出设备切换
        let devices = VolumeMonitor.listOutputDevices()
        if devices.count > 1 {
            let devSub = NSMenuItem(title: "Output Device", action: nil, keyEquivalent: "")
            let devMenu = NSMenu()
            for dev in devices {
                let item = actionItem(dev.name, #selector(selectOutputDevice(_:)), represented: NSNumber(value: dev.id),
                                      state: dev.id == s.deviceID ? .on : .off)
                devMenu.addItem(item)
            }
            devSub.submenu = devMenu
            menu.addItem(devSub)
            menu.addItem(.separator())
        }
        menu.addItem(actionItem("Open Sound Settings…", #selector(openSoundSettings)))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.latestWiFiSample = WiFiMonitor.snapshot()
            self?.renderStatusBar()
        }
    }

    @objc private func disconnectWiFi() {
        WiFiMonitor.disconnect()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.latestWiFiSample = WiFiMonitor.snapshot()
            self?.renderStatusBar()
        }
    }

    @objc private func connectWiFi(_ sender: NSMenuItem) {
        guard let net = sender.representedObject as? WiFiNetwork else { return }
        // 先尝试无密码连接；若失败或是加密网络则弹出密码框
        if net.isSecure {
            promptPasswordAndConnect(net)
        } else {
            let result = WiFiMonitor.connect(to: net.network, password: nil)
            if !result.ok { promptPasswordAndConnect(net) }
            refreshWiFiSoon()
        }
    }

    private func promptPasswordAndConnect(_ net: WiFiNetwork) {
        let alert = NSAlert()
        alert.messageText = "Connect to \(net.ssid)"
        alert.informativeText = "Enter the Wi-Fi password."
        alert.addButton(withTitle: "Join")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let result = WiFiMonitor.connect(to: net.network, password: field.stringValue)
            if !result.ok {
                let err = NSAlert()
                err.messageText = "Could not connect"
                err.informativeText = result.error ?? "Unknown error"
                err.runModal()
            }
            refreshWiFiSoon()
        }
    }

    private func refreshWiFiSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.latestWiFiSample = WiFiMonitor.snapshot()
            self?.renderStatusBar()
        }
    }

    @objc private func setVolumeLevel(_ sender: NSMenuItem) {
        guard let pct = sender.representedObject as? Int,
              let dev = latestVolumeSample?.deviceID ?? Optional(VolumeMonitor.defaultOutputDevice) else { return }
        if VolumeMonitor.readMute(dev), pct > 0 { VolumeMonitor.setMute(false, device: dev) }
        VolumeMonitor.setVolume(Double(pct) / 100.0, device: dev)
        latestVolumeSample = VolumeMonitor.snapshot()
        renderStatusBar()
    }

    @objc private func toggleMute() {
        let dev = latestVolumeSample?.deviceID ?? VolumeMonitor.defaultOutputDevice
        let muted = VolumeMonitor.readMute(dev)
        VolumeMonitor.setMute(!muted, device: dev)
        latestVolumeSample = VolumeMonitor.snapshot()
        renderStatusBar()
    }

    @objc private func selectOutputDevice(_ sender: NSMenuItem) {
        guard let num = sender.representedObject as? NSNumber else { return }
        VolumeMonitor.setDefaultOutputDevice(AudioDeviceID(num.uint32Value))
        VolumeMonitor.snapshotAsync { [weak self] sample in
            guard let self = self else { return }
            self.latestVolumeSample = sample
            self.volumeHasDevice = (sample != nil)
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
            self?.renderStatusBar()
        }
    }

    @objc private func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Audio Visualizer View Management

    private func updateSpectrumView(animated: Bool, xOffset: CGFloat = 0) {
        let settings = Settings.shared
        guard audioVisualizerVisible else {
            detachSpectrumView()
            return
        }

        let targetButton: NSButton?
        if settings.separateComponents {
            targetButton = audioVisualizerStatusItem?.button
        } else {
            targetButton = mainStatusItem?.button
        }
        guard let button = targetButton else { return }

        if spectrumView == nil {
            let v = SpectrumView(frame: .zero)
            spectrumView = v
            spectrumConfigured = false
        }
        let view = spectrumView!

        if view.superview !== button {
            view.removeFromSuperview()
            button.addSubview(view)
            spectrumConfigured = false
        }

        let menuBarHeight = NSStatusBar.system.thickness
        let width = SpectrumView.actualWidth(for: settings.audioVisualizerWidth, style: settings.audioVisualizerStyle, bandCount: settings.audioVisualizerBands)
        let imageRect = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
        let viewFrame = CGRect(x: imageRect.minX + xOffset, y: 0, width: ceil(width), height: menuBarHeight)
        if view.frame != viewFrame {
            view.frame = viewFrame
            spectrumConfigured = false
        }

        let needsReconfig = !spectrumConfigured
            || lastAudioStyle != settings.audioVisualizerStyle
            || lastAudioColorMode != settings.audioVisualizerColorMode
            || lastAudioBands != settings.audioVisualizerBands
            || lastAudioWidth != width

        if needsReconfig {
            view.configure(
                width: width,
                height: menuBarHeight,
                style: settings.audioVisualizerStyle,
                colorMode: settings.audioVisualizerColorMode,
                bandCount: settings.audioVisualizerBands
            )
            lastAudioStyle = settings.audioVisualizerStyle
            lastAudioColorMode = settings.audioVisualizerColorMode
            lastAudioBands = settings.audioVisualizerBands
            lastAudioWidth = width
            spectrumConfigured = true
        }

        if !lastVisualizerValues.isEmpty {
            view.update(values: lastVisualizerValues, animated: animated)
        }
    }

    private func detachSpectrumView() {
        spectrumView?.removeFromSuperview()
        spectrumConfigured = false
    }

    private func setupAudioVisualizerIfNeeded() {
        guard audioVisualizerVisible else {
            stopVisualizerTimer()
            audioTapManager?.stop()
            detachSpectrumView()
            return
        }

        if audioTapManager == nil {
            let manager = AudioTapManager(ringBuffer: audioRingBuffer)
            manager.onSampleRateChange = { [weak self] rate in
                self?.audioFFTAnalyzer.setSampleRate(rate)
            }
            audioTapManager = manager
        }

        if let manager = audioTapManager, !manager.isRunning {
            manager.start()
        }

        startVisualizerTimer()
    }

    private func startVisualizerTimer() {
        visualizerTimer?.invalidate()
        let settings = Settings.shared
        let fps = Double(settings.audioVisualizerFPS)
        let interval = max(0.016, 1.0 / max(10.0, fps))

        visualizerTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickAudioVisualizer()
        }
        if let t = visualizerTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    private func stopVisualizerTimer() {
        visualizerTimer?.invalidate()
        visualizerTimer = nil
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
        lastVisualizerValues = values
        spectrumView?.update(values: values, animated: false)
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
