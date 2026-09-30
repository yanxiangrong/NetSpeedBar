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
    private var combinedMenu: NSMenu!

    private var timer: Timer?

    private var previousSnapshot: NetworkSnapshot?
    private var cumulativeIn: [String: UInt64] = [:]
    private var cumulativeOut: [String: UInt64] = [:]

    private var blinkTimer: Timer?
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
    private var volumeListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    // Proxy
    private var proxyMonitor: ProxyMonitor?
    private var proxyStatus: ProxyStatus = ProxyStatus()

    // IME
    private var latestIMESample: IMESample?
    private var imeObserver: NSObjectProtocol?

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
        stopVisualizerTimer()
        audioTapManager?.stop()
        detachSpectrumView()
        proxyMonitor?.stop()
        VolumeMonitor.removeListeners(volumeListeners)
        wifiEventMonitor?.stop()
        if let token = imeObserver { IMEMonitor.removeObserver(token) }
        NotificationCenter.default.removeObserver(self)
        if let src = powerSourceRunLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    // MARK: - Status Items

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
        Settings.shared.showVolume && VolumeMonitor.hasOutputDevice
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

    private func removeAllStatusItems() {
        for item in [mainStatusItem, networkStatusItem, cpuStatusItem, powerStatusItem,
                     clockStatusItem, wifiStatusItem, volumeStatusItem, proxyStatusItem, imeStatusItem, audioVisualizerStatusItem] {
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
    }

    private func rebuildStatusItems() {
        let settings = Settings.shared
        removeAllStatusItems()

        if settings.separateComponents {
            let order = settings.componentOrder
            for id in order.reversed() {
                switch id {
                case "network":
                    networkStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                    networkStatusItem?.autosaveName = "NetSpeedBar.network"
                    networkStatusItem?.menu = networkMenu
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
        VolumeMonitor.removeListeners(volumeListeners)
        volumeListeners = []
        guard Settings.shared.showVolume else { return }
        volumeListeners = VolumeMonitor.addListeners { [weak self] in
            guard let self = self else { return }
            self.latestVolumeSample = VolumeMonitor.snapshot()
            self.renderStatusBar()
        }
        latestVolumeSample = VolumeMonitor.snapshot()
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
        } else if updateDisplay || updateCPU || updatePower || updateClock || updateIME {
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

    private var componentGap: CGFloat { Settings.shared.componentGap }

    private struct SpeedLine {
        let symbol: String
        let number: String
        let unit: String
    }

    private func measureSpeedLine(_ line: SpeedLine, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]? = nil) -> (symW: CGFloat, numW: CGFloat, unitW: CGFloat) {
        let uAttrs = unitAttrs ?? attrs
        let symW = line.symbol.isEmpty ? 0 : (line.symbol as NSString).size(withAttributes: attrs).width
        let numW = (line.number as NSString).size(withAttributes: attrs).width
        let unitW = (line.unit as NSString).size(withAttributes: uAttrs).width
        return (symW, numW, unitW)
    }

    /// 单位相对数字的基线对齐偏移：单位字号较小时抬高，使基线与数字对齐。
    private func unitBaselineOffset(attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]?) -> CGFloat {
        guard let unitAttrs = unitAttrs,
              let numFont = attrs[.font] as? NSFont,
              let unitFont = unitAttrs[.font] as? NSFont else { return 0 }
        return unitFont.descender - numFont.descender
    }

    private func drawSpeedLine(_ line: SpeedLine, at y: CGFloat, symColW: CGFloat, numColW: CGFloat, unitColW: CGFloat, baseX: CGFloat, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]? = nil) {
        let symGap = componentGap
        let unitGap = Settings.shared.unitGap
        let uAttrs = unitAttrs ?? attrs
        let unitY = y + unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        var x = baseX

        if !line.symbol.isEmpty {
            let symW = (line.symbol as NSString).size(withAttributes: attrs).width
            (line.symbol as NSString).draw(at: NSPoint(x: x + (symColW - symW), y: y), withAttributes: attrs)
            x += symColW + symGap
        }

        let numW = (line.number as NSString).size(withAttributes: attrs).width
        (line.number as NSString).draw(at: NSPoint(x: x + (numColW - numW), y: y), withAttributes: attrs)
        x += numColW + unitGap

        let unitW = (line.unit as NSString).size(withAttributes: uAttrs).width
        (line.unit as NSString).draw(at: NSPoint(x: x + (unitColW - unitW), y: unitY), withAttributes: uAttrs)
    }

    private func renderStatusBar() {
        let settings = Settings.shared
        let font = settings.resolvedFont
        let fontSize = settings.fontSize
        let lineHeight = fontSize + 2
        let symbols = resolveSymbols()
        let showCPU = settings.showCPU
        let menuBarHeight = NSStatusBar.system.thickness

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]

        let isCoreGrid = settings.cpuDisplayMode == .coreGrid

        if settings.separateComponents {
            let netImage = lockedImage(id: "network", image: renderNetworkImage(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight), menuBarHeight: menuBarHeight)
            netImage.isTemplate = true
            networkStatusItem?.button?.image = netImage
            networkStatusItem?.button?.title = ""

            if showCPU {
                if isCoreGrid {
                    let (_, gridWidth, _) = buildCoreGridLayout(coreCount: displayPerCoreUsage.count, menuBarHeight: menuBarHeight)
                    let placeholder = NSImage(size: NSSize(width: ceil(gridWidth), height: menuBarHeight), flipped: false) { _ in true }
                    placeholder.isTemplate = true
                    cpuStatusItem?.button?.image = placeholder
                    cpuStatusItem?.button?.title = ""
                    updateCoreGridView(animated: true)
                } else if let (cpuImg, isTemplate) = renderCPUImage(font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight) {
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
                let w = settings.audioVisualizerWidth
                let placeholder = NSImage(size: NSSize(width: ceil(w), height: menuBarHeight), flipped: false) { _ in true }
                placeholder.isTemplate = true
                item.button?.image = placeholder
                item.button?.title = ""
                updateSpectrumView(animated: false, xOffset: 0)
            } else if settings.separateComponents {
                detachSpectrumView()
            }
        } else {
            renderCombined(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight, showCPU: showCPU, isCoreGrid: isCoreGrid)
        }
    }

    // MARK: - Combined Rendering (order-driven)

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

    private func renderCombined(symbols: (up: String, down: String), font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat, showCPU: Bool, isCoreGrid: Bool) {
        let settings = Settings.shared
        let sectionGap: CGFloat = settings.sectionGap

        var segments: [RenderSegment] = []
        var hasCoreGrid = false
        var hasAudioVisualizer = false
        var allTemplate = true

        for id in settings.componentOrder {
            switch id {
            case "network":
                let netImage = lockedImage(id: "network", image: renderNetworkImage(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight), menuBarHeight: menuBarHeight)
                segments.append(RenderSegment(id: id, image: netImage, width: netImage.size.width))
            case "cpu":
                guard showCPU else { continue }
                if isCoreGrid {
                    let (_, gridWidth, _) = buildCoreGridLayout(coreCount: displayPerCoreUsage.count, menuBarHeight: menuBarHeight)
                    segments.append(RenderSegment(id: id, image: nil, width: ceil(gridWidth)))
                    hasCoreGrid = true
                } else if let (cpuImg, _) = renderCPUImage(font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight) {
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
                let width = settings.audioVisualizerWidth
                segments.append(RenderSegment(id: id, image: nil, width: ceil(width)))
                hasAudioVisualizer = true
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


    // MARK: - Network Image

    private func renderNetworkImage(symbols: (up: String, down: String), font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        if settings.networkLayoutStyle == .horizontal {
            return renderNetworkHorizontal(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight)
        } else {
            return renderNetworkVertical(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
        }
    }

    private func renderNetworkVertical(symbols: (up: String, down: String), attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let unitAttrs = networkUnitAttrs(base: attrs)
        let symGap = componentGap
        let unitGap = settings.unitGap
        let upComp = SpeedFormatter.paddedSpeedComponents(displayUploadSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)
        let downComp = SpeedFormatter.paddedSpeedComponents(displayDownloadSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)

        let upLine = SpeedLine(symbol: symbols.up, number: upComp.number, unit: upComp.unit)
        let downLine = SpeedLine(symbol: symbols.down, number: downComp.number, unit: downComp.unit)

        let upM = measureSpeedLine(upLine, attrs: attrs, unitAttrs: unitAttrs)
        let downM = measureSpeedLine(downLine, attrs: attrs, unitAttrs: unitAttrs)

        let symColW = max(upM.symW, downM.symW)
        let numColW = max(upM.numW, downM.numW)
        let unitColW = max(upM.unitW, downM.unitW)

        let hasSymbol = symColW > 0
        let netWidth = (hasSymbol ? symColW + symGap : 0) + numColW + unitGap + unitColW

        let totalTextHeight = lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2

        return NSImage(size: NSSize(width: ceil(netWidth), height: menuBarHeight), flipped: false) { [self] _ in
            drawSpeedLine(upLine, at: topPadding + lineHeight, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
            drawSpeedLine(downLine, at: topPadding, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
            return true
        }
    }

    private func renderNetworkHorizontal(symbols: (up: String, down: String), attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let unitAttrs = networkUnitAttrs(base: attrs)
        let symGap = componentGap
        let unitGap = settings.unitGap
        let upComp = SpeedFormatter.paddedSpeedComponents(displayUploadSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)
        let downComp = SpeedFormatter.paddedSpeedComponents(displayDownloadSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)

        var segments: [Segment] = []
        appendSpeedSegments(symbol: symbols.up, number: upComp.number, unit: upComp.unit, attrs: attrs, unitAttrs: unitAttrs, symGap: symGap, unitGap: unitGap, into: &segments)
        segments.append(Segment(text: "", width: 8, attrs: attrs, yAdjust: 0))
        appendSpeedSegments(symbol: symbols.down, number: downComp.number, unit: downComp.unit, attrs: attrs, unitAttrs: unitAttrs, symGap: symGap, unitGap: unitGap, into: &segments)

        return renderSegmentsImage(segments, attrs: attrs, menuBarHeight: menuBarHeight)
    }

    /// 网速单位属性（含单位字体）。若单位字号跟随数字则返回 base。
    private func networkUnitAttrs(base: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var a = base
        a[.font] = Settings.shared.resolvedNetworkUnitFont
        return a
    }

    private struct Segment {
        let text: String
        let width: CGFloat
        let attrs: [NSAttributedString.Key: Any]
        let yAdjust: CGFloat
    }

    private func appendSpeedSegments(symbol: String, number: String, unit: String, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any], symGap: CGFloat, unitGap: CGFloat, into segments: inout [Segment]) {
        if !symbol.isEmpty {
            let symW = (symbol as NSString).size(withAttributes: attrs).width
            segments.append(Segment(text: symbol, width: symW, attrs: attrs, yAdjust: 0))
            segments.append(Segment(text: "", width: symGap, attrs: attrs, yAdjust: 0))
        }
        let numW = (number as NSString).size(withAttributes: attrs).width
        segments.append(Segment(text: number, width: numW, attrs: attrs, yAdjust: 0))
        segments.append(Segment(text: "", width: unitGap, attrs: attrs, yAdjust: 0))
        let unitW = (unit as NSString).size(withAttributes: unitAttrs).width
        let yAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        segments.append(Segment(text: unit, width: unitW, attrs: unitAttrs, yAdjust: yAdj))
    }

    private func renderSegmentsImage(_ segments: [Segment], attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat) -> NSImage {
        let totalWidth = segments.reduce(CGFloat(0)) { $0 + $1.width }
        let textHeight = ("X" as NSString).size(withAttributes: attrs).height
        let yOffset = (menuBarHeight - textHeight) / 2

        return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
            var x: CGFloat = 0
            for seg in segments {
                if !seg.text.isEmpty {
                    (seg.text as NSString).draw(at: NSPoint(x: x, y: yOffset + seg.yAdjust), withAttributes: seg.attrs)
                }
                x += seg.width
            }
            return true
        }
    }

    // MARK: - CPU Image

    private func renderCPUImage(font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> (NSImage, Bool)? {
        let settings = Settings.shared
        let cpuFont = settings.resolvedCPUFont
        let cpuFontSize = settings.cpuFontSize
        let cpuLineHeight = cpuFontSize + 2
        let cpuAttrs: [NSAttributedString.Key: Any] = [
            .font: cpuFont,
            .foregroundColor: NSColor.controlTextColor,
        ]
        if settings.cpuDisplayMode == .coreGrid {
            return nil  // handled by CoreGridView
        } else {
            return (renderCPUPercentageImage(attrs: cpuAttrs, menuBarHeight: menuBarHeight, lineHeight: cpuLineHeight), true)
        }
    }

    private func renderCPUPercentageImage(attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        var unitAttrs = attrs
        unitAttrs[.font] = settings.resolvedCPUUnitFont
        let unitYAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)

        let cpuLine1 = "CPU"
        let numText = formatNumber(min(displayCPUUsage, 100), decimals: settings.cpuDecimals, intDigits: settings.cpuIntDigits)
        let unitText = "%"
        let s1 = (cpuLine1 as NSString).size(withAttributes: attrs)
        let numW = (numText as NSString).size(withAttributes: attrs).width
        let unitW = (unitText as NSString).size(withAttributes: unitAttrs).width
        let valueW = numW + unitW

        if settings.cpuLayoutStyle == .vertical {
            let cpuWidth = max(s1.width, valueW)
            let totalTextHeight = lineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            return NSImage(size: NSSize(width: ceil(cpuWidth), height: menuBarHeight), flipped: false) { _ in
                let c1Point = NSPoint(x: cpuWidth - s1.width, y: topPadding + lineHeight)
                (cpuLine1 as NSString).draw(at: c1Point, withAttributes: attrs)
                let valX = cpuWidth - valueW
                (numText as NSString).draw(at: NSPoint(x: valX, y: topPadding), withAttributes: attrs)
                (unitText as NSString).draw(at: NSPoint(x: valX + numW, y: topPadding + unitYAdj), withAttributes: unitAttrs)
                return true
            }
        } else {
            let text = "CPU"
            let gap = componentGap
            let tw = (text as NSString).size(withAttributes: attrs).width
            let totalWidth = tw + gap + valueW
            let textHeight = ("X" as NSString).size(withAttributes: attrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                (numText as NSString).draw(at: NSPoint(x: tw + gap, y: yOffset), withAttributes: attrs)
                (unitText as NSString).draw(at: NSPoint(x: tw + gap + numW, y: yOffset + unitYAdj), withAttributes: unitAttrs)
                return true
            }
        }
    }

    // MARK: - Power Image

    /// 进度条总宽度，用于布局测量
    private func batteryGlyphWidth(height: CGFloat) -> CGFloat {
        let body = round(height * 3.2)
        let terminal = Settings.shared.batteryShowTerminal ? round(height * 0.28) + 1 : 0
        let iconW = chargingIconWidth(height: height)
        return body + terminal + iconW
    }

    /// 充电图标预留宽度（含间隔），不显示则为 0
    private func chargingIconWidth(height: CGFloat) -> CGFloat {
        guard displayPowerAdapterConnected else { return 0 }
        let style = Settings.shared.chargingIconStyle
        switch style {
        case .none:      return 0
        case .bolt:      return round(height * 0.62) + 2
        case .boltH:     return round(height * 1.1) + 2
        case .plug:      return round(height * 0.75) + 2
        case .plugFront: return round(height * 0.7) + 2
        }
    }

    /// 竖向闪电符号
    private func drawBoltVertical(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x + w * 0.58, y: y + h))
        path.line(to: NSPoint(x: x + w * 0.10, y: y + h * 0.52))
        path.line(to: NSPoint(x: x + w * 0.44, y: y + h * 0.52))
        path.line(to: NSPoint(x: x + w * 0.30, y: y))
        path.line(to: NSPoint(x: x + w * 0.90, y: y + h * 0.56))
        path.line(to: NSPoint(x: x + w * 0.54, y: y + h * 0.56))
        path.close()
        color.setFill(); path.fill()
    }

    /// 横向闪电符号（旋转90°的闪电，左尖右宽）
    private func drawBoltHorizontal(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        // 镜像竖闪电的 x/y 坐标，做横向版本：左侧为尖端，右侧为宽端
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: y + h * 0.42))           // 左尖
        path.line(to: NSPoint(x: x + w * 0.48, y: y + h * 0.90)) // 右上
        path.line(to: NSPoint(x: x + w * 0.48, y: y + h * 0.56)) // 折回
        path.line(to: NSPoint(x: x + w, y: y + h * 0.58))        // 右下宽端
        path.line(to: NSPoint(x: x + w * 0.52, y: y + h * 0.10)) // 右上
        path.line(to: NSPoint(x: x + w * 0.52, y: y + h * 0.44)) // 折回
        path.close()
        color.setFill(); path.fill()
    }

    /// 插头图标（矩形主体 + 两根插脚）
    private func drawPlugIcon(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        color.setFill()

        // 插头主体（矩形，右侧）
        let bodyW = w * 0.55
        let bodyH = h * 0.7
        let bodyX = x + w - bodyW
        let bodyY = y + (h - bodyH) / 2
        NSBezierPath(roundedRect: NSRect(x: bodyX, y: bodyY, width: bodyW, height: bodyH),
                     xRadius: max(1, h * 0.08), yRadius: max(1, h * 0.08)).fill()

        // 两根插脚（短矩形，从主体左侧伸出）
        let pinW = w * 0.28
        let pinH = h * 0.13
        let pinGap = h * 0.22
        let pinY1 = y + h / 2 + pinGap / 2
        let pinY2 = y + h / 2 - pinGap / 2 - pinH
        NSBezierPath(rect: NSRect(x: x, y: pinY1, width: pinW, height: pinH)).fill()
        NSBezierPath(rect: NSRect(x: x, y: pinY2, width: pinW, height: pinH)).fill()

        // 主体左侧到插脚的连接线（短横条）
        let connW = w * 0.2
        let connH = pinGap + pinH * 2
        let connX = x + pinW
        let connY = pinY2
        NSBezierPath(rect: NSRect(x: connX, y: connY, width: connW, height: connH)).fill()
    }

    /// 插头正面视图（Windows 风格：主体在上，两脚向下伸出）
    private func drawPlugFrontIcon(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        color.setFill()

        // 主体：圆角矩形，占上方约55%高度
        let bodyH = round(h * 0.55)
        let bodyW = w
        let bodyY = y + h - bodyH
        let radius = max(1, round(h * 0.10))
        NSBezierPath(roundedRect: NSRect(x: x, y: bodyY, width: bodyW, height: bodyH),
                     xRadius: radius, yRadius: radius).fill()

        // 两根插脚：从主体底部向下伸出，左右各一
        let pinW = max(1, round(w * 0.22))
        let pinH = round(h * 0.38)
        let pinGap = round(w * 0.18)
        let pin1X = x + w / 2 - pinGap / 2 - pinW
        let pin2X = x + w / 2 + pinGap / 2
        NSBezierPath(rect: NSRect(x: pin1X, y: y, width: pinW, height: pinH)).fill()
        NSBezierPath(rect: NSRect(x: pin2X, y: y, width: pinW, height: pinH)).fill()
    }

    /// 分发绘制充电图标
    private func drawChargingIcon(in rect: NSRect, color: NSColor) {
        switch Settings.shared.chargingIconStyle {
        case .none:      break
        case .bolt:      drawBoltVertical(in: rect, color: color)
        case .boltH:     drawBoltHorizontal(in: rect, color: color)
        case .plug:      drawPlugIcon(in: rect, color: color)
        case .plugFront: drawPlugFrontIcon(in: rect, color: color)
        }
    }

    /// 绘制一个电量比例填充的进度条。
    /// - color: 边框/充电图标颜色（模板前景色）
    /// - fillColor: 电量填充颜色（低电量红 / 低电量模式橙 / 否则同 color）
    private func drawBatteryGlyph(at origin: CGPoint, height: CGFloat, percentage: Int, color: NSColor, fillColor: NSColor? = nil) {
        let settings = Settings.shared
        let fill = fillColor ?? color
        let lineWidth: CGFloat = 1
        let slanted = settings.batteryEdgeStyle == .slanted
        // 充电图标预留区（充电器接上才显示）
        let iconReserve = chargingIconWidth(height: height)
        let fullWidth = batteryGlyphWidth(height: height) - iconReserve

        // 正极小方块尺寸
        let showTerminal = settings.batteryShowTerminal
        let terminalW = showTerminal ? round(height * 0.28) : 0
        let terminalH = round(height * 0.4)
        let radius: CGFloat = settings.batteryRoundedCorners ? max(1, round(height * 0.18)) : 0
        // 斜切量：仅内部进度条右边缘倾斜，外框保持矩形
        let slant: CGFloat = slanted ? max(2, round(height * 0.35)) : 0
        // 主体矩形宽度只扣除正极方块，外框不因斜切外扩
        let bodyWidth = fullWidth - (showTerminal ? terminalW + 1 : 0)

        let barRect = NSRect(
            x: origin.x + lineWidth / 2,
            y: origin.y + lineWidth / 2,
            width: bodyWidth - lineWidth,
            height: height - lineWidth
        )

        // 边框路径：始终为矩形（斜切只影响内部进度条）
        let border: NSBezierPath
        if radius > 0 {
            border = NSBezierPath(roundedRect: barRect, xRadius: radius, yRadius: radius)
        } else {
            border = NSBezierPath(rect: barRect)
        }
        border.lineWidth = lineWidth
        color.setStroke()
        border.stroke()

        // 正极小方块（贴在电池主体右侧，垂直居中）
        if showTerminal {
            let termX = barRect.maxX + 1
            let termRect = NSRect(
                x: termX,
                y: origin.y + (height - terminalH) / 2,
                width: terminalW,
                height: terminalH
            )
            color.setFill()
            NSBezierPath(rect: termRect).fill()
        }

        // 内部按电量比例填充
        let inset: CGFloat = lineWidth + 0.5
        let fillMaxW = barRect.width - inset * 2
        let pct = CGFloat(min(max(percentage, 0), 100)) / 100
        let fillW = fillMaxW * pct
        if fillW > 0.5 {
            fill.setFill()
            if slant > 0 {
                // 斜切填充：右边缘倾斜，倾斜量随填充宽度线性缩放，且不越过外框内边缘
                let x0 = barRect.minX + inset
                let yb = barRect.minY + inset
                let yt = barRect.maxY - inset
                let localSlant = min(slant, fillMaxW - fillW) * pct
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x0, y: yb))
                p.line(to: NSPoint(x: x0 + fillW, y: yb))
                p.line(to: NSPoint(x: x0 + fillW + localSlant, y: yt))
                p.line(to: NSPoint(x: x0, y: yt))
                p.close()
                p.fill()
            } else {
                let fillRect = NSRect(
                    x: barRect.minX + inset,
                    y: barRect.minY + inset,
                    width: fillW,
                    height: barRect.height - inset * 2
                )
                let fillRadius = radius > 0 ? max(0, radius - inset) : 0
                let fillPath = fillRadius > 0
                    ? NSBezierPath(roundedRect: fillRect, xRadius: fillRadius, yRadius: fillRadius)
                    : NSBezierPath(rect: fillRect)
                fillPath.fill()
            }
        }

        // 充电器接上时在电池图标右侧绘制充电图标
        if displayPowerAdapterConnected && iconReserve > 0 {
            let style = settings.chargingIconStyle
            let iconGap: CGFloat = 2
            let iconX = origin.x + fullWidth + iconGap
            let iconRect: NSRect
            switch style {
            case .bolt:
                let boltW = round(height * 0.55)
                let boltH = round(height * 0.9)
                iconRect = NSRect(x: iconX, y: origin.y + (height - boltH) / 2, width: boltW, height: boltH)
            case .boltH:
                let boltW = round(height * 1.05)
                let boltH = round(height * 0.6)
                iconRect = NSRect(x: iconX, y: origin.y + (height - boltH) / 2, width: boltW, height: boltH)
            case .plug:
                let plugW = round(height * 0.7)
                let plugH = round(height * 0.85)
                iconRect = NSRect(x: iconX, y: origin.y + (height - plugH) / 2, width: plugW, height: plugH)
            case .plugFront:
                let plugW = round(height * 0.65)
                let plugH = round(height * 0.92)
                iconRect = NSRect(x: iconX, y: origin.y + (height - plugH) / 2, width: plugW, height: plugH)
            case .none:
                iconRect = .zero
            }
            if style != .none {
                drawChargingIcon(in: iconRect, color: color)
            }
        }
    }

    /// 根据电量、充电、低电量模式计算电池填充颜色；返回 nil 表示用模板前景色。
    private func batteryFillColor(percentage: Int) -> NSColor? {
        let settings = Settings.shared
        if lowPowerModeOn {
            return .systemOrange   // 低电量模式：橙色（与 macOS 一致）
        }
        if settings.batteryColorWhenLow && !displayPowerCharging && percentage <= 20 {
            return .systemRed      // 电量低：红色（与 macOS 一致）
        }
        return nil
    }

    private func renderPowerImage(menuBarHeight: CGFloat) -> (NSImage, Bool) {
        let settings = Settings.shared
        let powerFont = settings.resolvedPowerFont
        let powerFontSize = settings.powerFontSize
        let powerLineHeight = powerFontSize + 2
        let color = NSColor.controlTextColor
        let symGap = settings.componentGap
        let unitGap = settings.unitGap
        let attrs: [NSAttributedString.Key: Any] = [
            .font: powerFont,
            .foregroundColor: color,
        ]
        var unitAttrs = attrs
        unitAttrs[.font] = settings.resolvedPowerUnitFont
        let unitYAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)

        // 第一行：符号 | 数字 | 单位（分列对齐，沿用网速风格）
        // 电池模式：充电 = +，放电 = -，功率≈0 不显示符号
        // 充电器/整机模式：只是输入/负载功率，不显示 +/- 符号
        let symbol: String
        if settings.powerMetric != .battery || displayPowerWatts < 0.05 {
            symbol = ""
        } else {
            symbol = displayPowerCharging ? "+" : "-"
        }
        let pd = max(0, min(settings.powerDecimals, 3))
        var number = formatNumber(displayPowerWatts, decimals: settings.powerDecimals, intDigits: settings.powerIntDigits)
        // 优化：0 位小数 + ≥2 位整数时，若功率不为 0 但四舍五入显示为 0，改用 "<1" 表示微小功率
        if settings.powerDecimals == 0, settings.powerIntDigits >= 2,
           displayPowerWatts > 0, displayPowerWatts.rounded() == 0 {
            let approx = "<1"
            number = number.count > approx.count
                ? String(repeating: " ", count: number.count - approx.count) + approx
                : approx
        }
        let unit = "W"

        // 固定数字列宽：按最宽的数字形态预留，保证左对齐后不同数值列宽一致
        let numTemplate: String
        if settings.powerDecimals < 0 {
            numTemplate = "88.8"   // 自动精度恒为 3 可见字符（含小数点最宽为 "8.8"→按 "88.8" 预留更稳妥）
        } else {
            numTemplate = displayPowerWatts >= 100 ? "888" : "88"
        }
        let fixedNumW = ((settings.powerDecimals < 0 || pd == 0 ? numTemplate : numTemplate + "." + String(repeating: "8", count: pd)) as NSString).size(withAttributes: attrs).width

        let line1 = SpeedLine(symbol: symbol, number: number, unit: unit)
        let m = measureSpeedLine(line1, attrs: attrs, unitAttrs: unitAttrs)
        let numColW = max(m.numW, fixedNumW)
        let hasSymbol = m.symW > 0
        let line1W = (hasSymbol ? m.symW + symGap : 0) + numColW + unitGap + m.unitW

        // 第二行：电池图标 或 百分比数字（二选一）
        let showBattery = settings.powerPercentStyle == .batteryIcon
        let pctNum = formatNumber(Double(min(max(displayPowerPercentage, 0), 100)), decimals: settings.powerDecimals, intDigits: settings.powerIntDigits)
        let pctUnit = "%"
        let sNum = (pctNum as NSString).size(withAttributes: attrs)
        let pctNumW = sNum.width
        let pctUnitW = (pctUnit as NSString).size(withAttributes: unitAttrs).width
        let batteryH = max(5, round(sNum.height * 0.62))
        let batteryW = batteryGlyphWidth(height: batteryH)
        let line2W = showBattery ? batteryW : (pctNumW + pctUnitW)

        // 电池填充颜色：低电量红 / 低电量模式橙。着色时整张图非模板绘制。
        let fillColor = showBattery ? batteryFillColor(percentage: displayPowerPercentage) : nil
        let isTemplate = (fillColor == nil)

        if settings.powerLayoutStyle == .vertical {
            let width = max(line1W, line2W)
            let totalTextHeight = powerLineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            let image = NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { [self] _ in
                // 第一行左对齐绘制（数字用固定列宽，右对齐进列以保持单位 W 位置稳定）
                drawSpeedLine(line1, at: topPadding + powerLineHeight, symColW: m.symW, numColW: numColW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
                // 第二行左对齐：电池图标或百分比
                if showBattery {
                    let batteryY = topPadding + (powerLineHeight - batteryH) / 2
                    drawBatteryGlyph(at: NSPoint(x: 0, y: batteryY), height: batteryH, percentage: displayPowerPercentage, color: color, fillColor: fillColor)
                } else {
                    (pctNum as NSString).draw(at: NSPoint(x: 0, y: topPadding), withAttributes: attrs)
                    (pctUnit as NSString).draw(at: NSPoint(x: pctNumW, y: topPadding + unitYAdj), withAttributes: unitAttrs)
                }
                return true
            }
            return (image, isTemplate)
        } else {
            let sectionGap: CGFloat = 6
            let totalWidth = line1W + sectionGap + line2W
            let textHeight = ("X" as NSString).size(withAttributes: attrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            let image = NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { [self] _ in
                drawSpeedLine(line1, at: yOffset, symColW: m.symW, numColW: numColW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
                let x = line1W + sectionGap
                if showBattery {
                    let batteryY = yOffset + (textHeight - batteryH) / 2
                    drawBatteryGlyph(at: NSPoint(x: x, y: batteryY), height: batteryH, percentage: displayPowerPercentage, color: color, fillColor: fillColor)
                } else {
                    (pctNum as NSString).draw(at: NSPoint(x: x, y: yOffset), withAttributes: attrs)
                    (pctUnit as NSString).draw(at: NSPoint(x: x + pctNumW, y: yOffset + unitYAdj), withAttributes: unitAttrs)
                }
                return true
            }
            return (image, isTemplate)
        }
    }

    // MARK: - Clock Image

    private func renderClockImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let font = settings.resolvedClockFont
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]
        let text = clockFormatter.string(from: Date(), flashOff: clockFlashOn)
        let lines = text.components(separatedBy: "\n")

        if lines.count >= 2 {
            let lineHeight = settings.clockFontSize + 2
            let widths = lines.map { ($0 as NSString).size(withAttributes: attrs).width }
            let width = widths.max() ?? 0
            let totalTextHeight = lineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            return NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { _ in
                // 居中对齐两行
                (lines[0] as NSString).draw(at: NSPoint(x: (width - widths[0]) / 2, y: topPadding + lineHeight), withAttributes: attrs)
                (lines[1] as NSString).draw(at: NSPoint(x: (width - widths[1]) / 2, y: topPadding), withAttributes: attrs)
                return true
            }
        } else {
            let size = (text as NSString).size(withAttributes: attrs)
            let yOffset = (menuBarHeight - size.height) / 2
            return NSImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), flipped: false) { _ in
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                return true
            }
        }
    }

    // MARK: - Wi-Fi Image

    /// 绘制 Wi-Fi 扇形信号图标（0...4 格），template 风格
    private func drawWiFiGlyph(at origin: CGPoint, size: CGFloat, bars: Int, poweredOn: Bool, color: NSColor) {
        switch Settings.shared.wifiIconStyle {
        case .filledFan:
            drawWiFiFilledFan(at: origin, size: size, bars: bars, poweredOn: poweredOn, color: color)
            return
        case .cornerDot:
            drawWiFiCornerDot(at: origin, size: size, bars: bars, poweredOn: poweredOn, color: color)
            return
        case .arcs:
            break
        }
        let arcCount = 3
        let center = NSPoint(x: origin.x + size / 2, y: origin.y + size * 0.16)
        let dotRadius = max(1.0, size * 0.09)

        // 中心点：关机时淡显，与文字 off 一致
        (poweredOn ? color : color.withAlphaComponent(0.28)).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - dotRadius, y: center.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)).fill()

        // 三段圆弧，bars>=2/3/4 对应点亮外圈
        for i in 0..<arcCount {
            let radius = size * (0.28 + 0.22 * CGFloat(i))
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: 45, endAngle: 135)
            path.lineWidth = max(1.0, size * 0.08)
            // 点亮阈值：i=0→bars>=2, i=1→bars>=3, i=2→bars>=4
            let lit = poweredOn && bars >= (i + 2)
            (lit ? color : color.withAlphaComponent(0.28)).setStroke()
            path.stroke()
        }
    }

    /// 实心扇形 Wi-Fi 图标（系统/WP 风格）：整块填充的扇形，按信号强弱决定填充部分
    private func drawWiFiFilledFan(at origin: CGPoint, size: CGFloat, bars: Int, poweredOn: Bool, color: NSColor) {
        // 扇形顶点在底部中心，向上张开
        let apex = NSPoint(x: origin.x + size / 2, y: origin.y + size * 0.12)
        let outerR = size * 0.82
        let startAngle: CGFloat = 55
        let endAngle: CGFloat = 125

        func wedge(radius: CGFloat) -> NSBezierPath {
            let p = NSBezierPath()
            p.move(to: apex)
            p.appendArc(withCenter: apex, radius: radius, startAngle: startAngle, endAngle: endAngle)
            p.close()
            return p
        }

        // 底色（未点亮）整块淡显
        (poweredOn ? color.withAlphaComponent(0.28) : color.withAlphaComponent(0.18)).setFill()
        wedge(radius: outerR).fill()

        guard poweredOn && bars > 0 else { return }
        // 点亮：按格数比例填充内部扇形（bars 0...4）
        let ratio = CGFloat(min(max(bars, 0), 4)) / 4.0
        color.setFill()
        wedge(radius: outerR * ratio).fill()
    }

    /// Windows 风格 Wi-Fi 图标：圆点在左下角，扇形圆弧向右上方展开（完整 90°，含描边不超出 size 方框）
    private func drawWiFiCornerDot(at origin: CGPoint, size: CGFloat, bars: Int, poweredOn: Bool, color: NSColor) {
        let lineWidth = max(1.0, size * 0.08)
        // 顶点（圆弧圆心）锚定在真实左下角，仅留半个描边宽的余量，避免圆点被画布边界裁切
        let inset = lineWidth / 2
        let apex = NSPoint(x: origin.x + inset, y: origin.y + inset)
        // 外弧半径最大化：最外圈描边外缘恰好落在方框右/上内边缘，消除右侧空白
        let outerR = size - lineWidth

        // 左下角实心 1/4 圆（与弧形同心，0°→90°）；关机时同样淡显，与文字 off 一致
        let dotRadius = max(1.5, outerR * 0.2)
        (poweredOn ? color : color.withAlphaComponent(0.28)).setFill()
        let dot = NSBezierPath()
        dot.move(to: apex)
        dot.appendArc(withCenter: apex, radius: dotRadius, startAngle: 0, endAngle: 90)
        dot.close()
        dot.fill()

        // 三段 0°→90° 完整圆弧（水平到垂直）
        let arcCount = 3
        for i in 0..<arcCount {
            let radius = outerR * (0.45 + 0.275 * CGFloat(i))   // 0.45 / 0.725 / 1.0
            let path = NSBezierPath()
            path.appendArc(withCenter: apex, radius: radius, startAngle: 0, endAngle: 90)
            path.lineWidth = lineWidth
            let lit = poweredOn && bars >= (i + 2)
            (lit ? color : color.withAlphaComponent(0.28)).setStroke()
            path.stroke()
        }
    }

    private func renderWiFiImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let font = settings.resolvedWiFiFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
        ]
        var unitAttrs = attrs
        unitAttrs[.font] = settings.resolvedWiFiUnitFont
        let unitYAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        let sample = latestWiFiSample
        let poweredOn = sample?.isPoweredOn ?? false
        let connected = sample?.isConnected ?? false
        let bars = sample?.signalBars ?? 0

        // 文本值：分成数字与单位两部分（单位可用独立字体/字号）
        var numText: String
        var unitText: String = ""
        if settings.wifiSignalStyle == .hidden {
            numText = ""
        } else if !poweredOn {
            numText = "off"
        } else if !connected {
            numText = "--"
        } else {
            switch settings.wifiSignalStyle {
            case .bars: numText = "\(bars)/4"
            case .percent: numText = formatNumber(Double(sample?.signalPercent ?? 0), decimals: settings.wifiDecimals, intDigits: settings.wifiIntDigits); unitText = "%"
            case .dBm: numText = formatNumber(Double(sample?.rssi ?? 0), decimals: settings.wifiDecimals, intDigits: settings.wifiIntDigits); unitText = "dBm"
            case .hidden: numText = ""
            }
        }

        // 信号值隐藏时强制显示图标（否则组件将没有任何可见内容）
        let iconOnly = settings.wifiSignalStyle == .hidden
        let showIcon = settings.wifiShowIcon || iconOnly
        // 图标大小 = 基准 * 用户缩放（不再因单行/多行自动放大）
        let baseIconSize = max(9, round(menuBarHeight * 0.62))
        let iconSize = max(6, round(baseIconSize * settings.wifiIconScale))
        let numW = (numText as NSString).size(withAttributes: attrs).width
        let unitW = unitText.isEmpty ? 0 : (unitText as NSString).size(withAttributes: unitAttrs).width
        let valWidth = numW + unitW
        let valHeight = (numText as NSString).size(withAttributes: attrs).height

        func drawValue(atX x: CGFloat, y: CGFloat) {
            (numText as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            if !unitText.isEmpty {
                (unitText as NSString).draw(at: NSPoint(x: x + numW, y: y + unitYAdj), withAttributes: unitAttrs)
            }
        }

        if settings.wifiLayoutStyle == .vertical && showIcon {
            // 上图标下数值
            let width = max(iconSize, valWidth)
            let contentH = iconSize + valHeight
            let topPadding = (menuBarHeight - contentH) / 2
            return NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { [self] _ in
                drawWiFiGlyph(at: NSPoint(x: (width - iconSize) / 2, y: topPadding + valHeight), size: iconSize, bars: bars, poweredOn: poweredOn, color: color)
                drawValue(atX: (width - valWidth) / 2, y: topPadding)
                return true
            }
        } else {
            // 横向：图标 + 数值
            let gap: CGFloat = showIcon ? 3 : 0
            let iconW = showIcon ? iconSize : 0
            let totalWidth = iconW + gap + valWidth
            let yOffset = (menuBarHeight - valHeight) / 2
            // 图标垂直对齐：居中，或向下对齐（图标底边与其他两行组件第二行文字的可见底部/基线对齐）
            let refLineHeight = settings.fontSize + 2
            let refTopPadding = (menuBarHeight - refLineHeight * 2) / 2
            // 第二行文字基线 = 该行绘制原点 + |descender|，数字的可见底部即落在基线上
            let baseline = refTopPadding + abs(settings.resolvedFont.descender)
            let iconY: CGFloat = settings.wifiIconAlign == .bottom
                ? baseline
                : (menuBarHeight - iconSize) / 2
            return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { [self] _ in
                if showIcon {
                    drawWiFiGlyph(at: NSPoint(x: 0, y: iconY), size: iconSize, bars: bars, poweredOn: poweredOn, color: color)
                }
                drawValue(atX: iconW + gap, y: yOffset)
                return true
            }
        }
    }

    // MARK: - Volume Image

    private func drawVolumeGlyph(at origin: CGPoint, size: CGFloat, level: Double, muted: Bool, color: NSColor) {
        // 喇叭主体
        let spkW = size * 0.4
        let spkH = size * 0.5
        let bodyX = origin.x
        let bodyY = origin.y + (size - spkH) / 2
        let path = NSBezierPath()
        // 方块 + 三角组成喇叭
        let boxW = spkW * 0.45
        path.appendRect(NSRect(x: bodyX, y: bodyY + spkH * 0.28, width: boxW, height: spkH * 0.44))
        path.move(to: NSPoint(x: bodyX + boxW, y: bodyY + spkH * 0.28))
        path.line(to: NSPoint(x: bodyX + spkW, y: bodyY))
        path.line(to: NSPoint(x: bodyX + spkW, y: bodyY + spkH))
        path.line(to: NSPoint(x: bodyX + boxW, y: bodyY + spkH * 0.72))
        path.close()
        color.setFill()
        path.fill()

        let waveX = bodyX + spkW + size * 0.06
        let waveCenterY = origin.y + size / 2
        if muted {
            // 画叉
            let x1 = waveX + size * 0.02
            let s = size * 0.22
            let cross = NSBezierPath()
            cross.lineWidth = max(1.0, size * 0.08)
            cross.move(to: NSPoint(x: x1, y: waveCenterY - s))
            cross.line(to: NSPoint(x: x1 + s * 2, y: waveCenterY + s))
            cross.move(to: NSPoint(x: x1, y: waveCenterY + s))
            cross.line(to: NSPoint(x: x1 + s * 2, y: waveCenterY - s))
            color.setStroke()
            cross.stroke()
        } else {
            // 根据音量画 1~2 条弧
            let waveCount = level > 0.66 ? 2 : (level > 0.05 ? 1 : 0)
            for i in 0..<waveCount {
                let r = size * (0.16 + 0.16 * CGFloat(i))
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: waveX, y: waveCenterY), radius: r, startAngle: -55, endAngle: 55)
                arc.lineWidth = max(1.0, size * 0.07)
                color.setStroke()
                arc.stroke()
            }
        }
    }

    private func renderVolumeImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let font = settings.resolvedVolumeFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
        ]
        var unitAttrs = attrs
        unitAttrs[.font] = settings.resolvedVolumeUnitFont
        let unitYAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        let sample = latestVolumeSample
        let level = sample?.volume ?? 0
        let muted = sample?.effectivelyMuted ?? false

        var numText = ""
        var unitText = ""
        switch settings.volumeValueStyle {
        case .percent:
            numText = formatNumber(muted ? 0 : Double(sample?.volumePercent ?? 0), decimals: settings.volumeDecimals, intDigits: settings.volumeIntDigits)
            unitText = "%"
        case .bar, .hidden: break
        }

        let showIcon = settings.volumeShowIcon
        let hasText = !numText.isEmpty
        // 图标大小 = 基准 * 用户缩放（不再因 Icon Only 自动放大）
        let baseIconSize = max(9, round(menuBarHeight * 0.62))
        let iconSize = max(6, round(baseIconSize * settings.volumeIconScale))
        let numW = hasText ? (numText as NSString).size(withAttributes: attrs).width : 0
        let unitW = (hasText && !unitText.isEmpty) ? (unitText as NSString).size(withAttributes: unitAttrs).width : 0
        let valWidth = numW + unitW
        let valHeight = hasText ? (numText as NSString).size(withAttributes: attrs).height : 0

        func drawValue(atX x: CGFloat, y: CGFloat) {
            (numText as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            if !unitText.isEmpty {
                (unitText as NSString).draw(at: NSPoint(x: x + numW, y: y + unitYAdj), withAttributes: unitAttrs)
            }
        }

        // 音量条样式
        if settings.volumeValueStyle == .bar {
            let barW = round(menuBarHeight * 1.6)
            let barH = max(3, round(menuBarHeight * 0.16))
            let gap: CGFloat = showIcon ? 3 : 0
            let iconW = showIcon ? iconSize : 0
            let totalWidth = iconW + gap + barW
            return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { [self] _ in
                if showIcon {
                    drawVolumeGlyph(at: NSPoint(x: 0, y: (menuBarHeight - iconSize) / 2), size: iconSize, level: level, muted: muted, color: color)
                }
                let barY = (menuBarHeight - barH) / 2
                let track = NSBezierPath(roundedRect: NSRect(x: iconW + gap, y: barY, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2)
                color.withAlphaComponent(0.28).setFill(); track.fill()
                let fillW = barW * CGFloat(muted ? 0 : level)
                if fillW > 0.5 {
                    let fill = NSBezierPath(roundedRect: NSRect(x: iconW + gap, y: barY, width: fillW, height: barH), xRadius: barH / 2, yRadius: barH / 2)
                    color.setFill(); fill.fill()
                }
                return true
            }
        }

        if settings.volumeLayoutStyle == .vertical && showIcon && hasText {
            let width = max(iconSize, valWidth)
            let contentH = iconSize + valHeight
            let topPadding = (menuBarHeight - contentH) / 2
            return NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { [self] _ in
                drawVolumeGlyph(at: NSPoint(x: (width - iconSize) / 2, y: topPadding + valHeight), size: iconSize, level: level, muted: muted, color: color)
                drawValue(atX: (width - valWidth) / 2, y: topPadding)
                return true
            }
        } else {
            let gap: CGFloat = (showIcon && hasText) ? 3 : 0
            let iconW = showIcon ? iconSize : 0
            let totalWidth = iconW + gap + valWidth
            return NSImage(size: NSSize(width: ceil(max(totalWidth, iconW)), height: menuBarHeight), flipped: false) { [self] _ in
                if showIcon {
                    drawVolumeGlyph(at: NSPoint(x: 0, y: (menuBarHeight - iconSize) / 2), size: iconSize, level: level, muted: muted, color: color)
                }
                if hasText {
                    drawValue(atX: iconW + gap, y: (menuBarHeight - valHeight) / 2)
                }
                return true
            }
        }
    }

    // MARK: - Proxy Image

    /// 绘制代理模式图标（常规=菱形规则、全局=地球、TUN=隧道）
    private func drawProxyModeGlyph(at origin: CGPoint, size: CGFloat, mode: String, color: NSColor) {
        color.setStroke()
        color.setFill()
        let lw = max(1.0, size * 0.09)
        let cx = origin.x + size / 2
        let cy = origin.y + size / 2
        switch mode {
        case "global":
            // 地球：圆 + 一条经线 + 一条纬线
            let r = size * 0.42
            let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            circle.lineWidth = lw; circle.stroke()
            let vert = NSBezierPath(ovalIn: NSRect(x: cx - r * 0.5, y: cy - r, width: r, height: r * 2))
            vert.lineWidth = lw; vert.stroke()
            let h = NSBezierPath()
            h.move(to: NSPoint(x: cx - r, y: cy)); h.line(to: NSPoint(x: cx + r, y: cy))
            h.lineWidth = lw; h.stroke()
        case "tun":
            // 隧道：拱形门 + 底线
            let r = size * 0.4
            let arch = NSBezierPath()
            arch.appendArc(withCenter: NSPoint(x: cx, y: cy - r * 0.2), radius: r, startAngle: 0, endAngle: 180)
            arch.line(to: NSPoint(x: cx - r, y: cy - r * 0.9))
            arch.line(to: NSPoint(x: cx + r, y: cy - r * 0.9))
            arch.close()
            arch.lineWidth = lw; arch.stroke()
            let inner = NSBezierPath()
            inner.appendArc(withCenter: NSPoint(x: cx, y: cy - r * 0.2), radius: r * 0.45, startAngle: 0, endAngle: 180)
            inner.line(to: NSPoint(x: cx - r * 0.45, y: cy - r * 0.9))
            inner.line(to: NSPoint(x: cx + r * 0.45, y: cy - r * 0.9))
            inner.close()
            inner.fill()
        default:
            // rule/常规：菱形（规则分流）
            let r = size * 0.42
            let diamond = NSBezierPath()
            diamond.move(to: NSPoint(x: cx, y: cy + r))
            diamond.line(to: NSPoint(x: cx + r, y: cy))
            diamond.line(to: NSPoint(x: cx, y: cy - r))
            diamond.line(to: NSPoint(x: cx - r, y: cy))
            diamond.close()
            diamond.lineWidth = lw; diamond.stroke()
        }
    }

    private func renderProxyImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let speedImage = renderProxySpeedImage(menuBarHeight: menuBarHeight)

        // 无需前缀（标识/图标）时直接返回速度图
        guard settings.proxyShowLabel || settings.proxyShowModeIcon else { return speedImage }

        let font = settings.resolvedProxyFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]

        let showIcon = settings.proxyShowModeIcon
        let iconSize = showIcon ? max(9, round(menuBarHeight * 0.5)) : 0
        let labelText = settings.proxyShowLabel ? "proxy" : ""
        let labelSize = labelText.isEmpty ? .zero : (labelText as NSString).size(withAttributes: attrs)
        let iconGap: CGFloat = (showIcon && !labelText.isEmpty) ? 2 : 0
        let prefixGap: CGFloat = 3
        let prefixW = iconSize + iconGap + labelSize.width
        let totalW = prefixW + prefixGap + speedImage.size.width
        let mode = proxyStatus.connected ? proxyStatus.mode : ""

        return NSImage(size: NSSize(width: ceil(totalW), height: menuBarHeight), flipped: false) { [self] _ in
            var x: CGFloat = 0
            if showIcon {
                drawProxyModeGlyph(at: NSPoint(x: x, y: (menuBarHeight - iconSize) / 2), size: iconSize, mode: mode, color: color)
                x += iconSize + iconGap
            }
            if !labelText.isEmpty {
                (labelText as NSString).draw(at: NSPoint(x: x, y: (menuBarHeight - labelSize.height) / 2), withAttributes: attrs)
                x += labelSize.width
            }
            x += prefixGap
            speedImage.draw(at: NSPoint(x: x, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
    }

    private func renderProxySpeedImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let font = settings.resolvedProxyFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
        ]
        var unitAttrs = attrs
        unitAttrs[.font] = settings.resolvedProxyUnitFont
        let pd = settings.proxyDecimals
        // 自动精度（pd<0）时 ProxyFormatter.value 已定宽，无需再补整数位
        func proxyNum(_ v: Double) -> String {
            let s = ProxyFormatter.value(v, decimals: pd)
            return pd < 0 ? s : padIntegerDigits(s, minIntDigits: settings.proxyIntDigits)
        }
        let connected = proxyStatus.connected
        let up = proxyStatus.traffic.up
        let down = proxyStatus.traffic.down

        // 合并总速度模式：单一 ↕ 总吞吐（上+下），忽略上下分列
        if settings.proxyDisplayMode == .combined {
            let total = up + down
            let totalNum = connected ? proxyNum(total) : "--"
            let totalUnit = connected ? ProxyFormatter.unit(total * 8) : ""
            let totalLine = SpeedLine(symbol: "↕", number: totalNum, unit: totalUnit)
            let m = measureSpeedLine(totalLine, attrs: attrs, unitAttrs: unitAttrs)
            let symGap = settings.componentGap
            let unitGap = settings.unitGap

            if settings.proxyLayoutStyle == .horizontal {
                let text = connected ? "↕\(totalNum)\(totalUnit)" : "proxy --"
                let size = (text as NSString).size(withAttributes: attrs)
                let yOffset = (menuBarHeight - size.height) / 2
                return NSImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), flipped: false) { _ in
                    (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                    return true
                }
            }

            // 垂直模式下也是单行（总速度只有一行），垂直居中
            let width = (m.symW + symGap) + m.numW + unitGap + m.unitW
            let lh = settings.proxyFontSize + 2
            let yOffset = (menuBarHeight - lh) / 2
            return NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { [self] _ in
                drawSpeedLine(totalLine, at: yOffset, symColW: m.symW, numColW: m.numW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
                return true
            }
        }

        // 两行：↑ 速率 / ↓ 速率（沿用网速的分列对齐）
        let symGap = settings.componentGap
        let unitGap = settings.unitGap

        let upNum = connected ? proxyNum(up) : "--"
        let upUnit = connected ? ProxyFormatter.unit(up * 8) : ""
        let downNum = connected ? proxyNum(down) : "--"
        let downUnit = connected ? ProxyFormatter.unit(down * 8) : ""

        let upLine = SpeedLine(symbol: "↑", number: upNum, unit: upUnit)
        let downLine = SpeedLine(symbol: "↓", number: downNum, unit: downUnit)
        let upM = measureSpeedLine(upLine, attrs: attrs, unitAttrs: unitAttrs)
        let downM = measureSpeedLine(downLine, attrs: attrs, unitAttrs: unitAttrs)
        let symColW = max(upM.symW, downM.symW)
        let numColW = max(upM.numW, downM.numW)
        let unitColW = max(upM.unitW, downM.unitW)

        let lineHeight = settings.proxyFontSize + 2

        if settings.proxyLayoutStyle == .horizontal {
            // 单行：↑n ↓n
            let text = connected ? "↑\(upNum)\(upUnit) ↓\(downNum)\(downUnit)" : "proxy --"
            let size = (text as NSString).size(withAttributes: attrs)
            let yOffset = (menuBarHeight - size.height) / 2
            return NSImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), flipped: false) { _ in
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                return true
            }
        }

        let width = (symColW + symGap) + numColW + unitGap + unitColW
        let totalTextHeight = lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2
        return NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { [self] _ in
            drawSpeedLine(upLine, at: topPadding + lineHeight, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
            drawSpeedLine(downLine, at: topPadding, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
            return true
        }
    }

    // MARK: - IME Image

    private func renderIMEImage(menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let sample = latestIMESample ?? IMEMonitor.snapshot()
        let font = settings.resolvedIMEFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]

        // 系统图标样式：直接使用系统提供的输入源图标（与系统菜单栏一致）
        if settings.imeIconStyle == .system, let icon = IMEMonitor.currentIconImage() {
            let iconH = max(10, round(menuBarHeight * (0.62 + 0.02 * (settings.imeFontSize - 9))))
            let aspect = icon.size.width > 0 ? icon.size.width / max(1, icon.size.height) : 1
            let iconW = max(8, round(iconH * aspect))
            let imgW = max(iconW, round(iconH))
            let img = NSImage(size: NSSize(width: imgW, height: menuBarHeight), flipped: false) { _ in
                let rect = NSRect(x: (imgW - iconW) / 2, y: (menuBarHeight - iconH) / 2, width: iconW, height: iconH)
                icon.draw(in: rect)
                return true
            }
            img.isTemplate = icon.isTemplate
            return img
        }

        // 显示名称则用本地化全名，否则用简短标识
        let text: String
        if settings.imeShowLabel {
            text = sample?.localizedName ?? sample?.shortName ?? "?"
        } else {
            text = sample?.shortName ?? "?"
        }
        let size = (text as NSString).size(withAttributes: attrs)
        let imgWidth = ceil(max(size.width, 8))
        let yOffset = (menuBarHeight - size.height) / 2
        let xOffset = (imgWidth - size.width) / 2
        return NSImage(size: NSSize(width: imgWidth, height: menuBarHeight), flipped: false) { _ in
            (text as NSString).draw(at: NSPoint(x: xOffset, y: yOffset), withAttributes: attrs)
            return true
        }
    }

    // MARK: - Core Grid Layout

    private func buildCoreGridLayout(coreCount: Int, menuBarHeight: CGFloat) -> (blocks: [BlockLayout], gridWidth: CGFloat, isGradient: Bool) {
        let settings = Settings.shared
        let rows = max(1, settings.coreGridRows)
        let spacing: CGFloat = 1

        let availableHeight = menuBarHeight - 2
        let blockHeight = max(3, floor((availableHeight - CGFloat(rows - 1) * spacing) / CGFloat(rows)))

        let topo = CPUMonitor.topology
        let hetero = CPUMonitor.hasHeterogeneousCores && topo.pCoreCount + topo.eCoreCount == coreCount
        let pBlockWidth = max(2, CGFloat(settings.cpuPCoreWidth))
        let eBlockWidth = max(2, CGFloat(hetero ? settings.cpuECoreWidth : settings.cpuPCoreWidth))

        let gridHeight = CGFloat(rows) * blockHeight + CGFloat(max(0, rows - 1)) * spacing
        let topPadding = (menuBarHeight - gridHeight) / 2

        var result: [BlockLayout] = []
        var currentRow = 0
        var colX: CGFloat = 0
        var prevColWidth: CGFloat = 0

        for i in 0..<coreCount {
            let isECore = hetero && i >= topo.pCoreCount
            let w = isECore ? eBlockWidth : pBlockWidth

            if i > 0 && currentRow == 0 {
                colX += prevColWidth + spacing
            }

            let y = topPadding + CGFloat(rows - 1 - currentRow) * (blockHeight + spacing)
            result.append(BlockLayout(rect: CGRect(x: colX, y: y, width: w, height: blockHeight)))
            prevColWidth = w

            currentRow += 1
            if currentRow >= rows {
                currentRow = 0
            }
        }

        let gridWidth = result.last.map { $0.rect.maxX } ?? 0
        return (result, gridWidth, settings.coreColorStyle == .gradient)
    }

    private func updateCoreGridView(animated: Bool, xOffset: CGFloat = 0) {
        let settings = Settings.shared
        let usages = displayPerCoreUsage
        let menuBarHeight = NSStatusBar.system.thickness
        guard !usages.isEmpty else { return }

        let (blocks, gridWidth, isGradient) = buildCoreGridLayout(coreCount: usages.count, menuBarHeight: menuBarHeight)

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
    private var lastShowCPU: Bool?
    private var lastShowPower: Bool?
    private var lastShowClock: Bool?
    private var lastShowWiFi: Bool?
    private var lastShowVolume: Bool?
    private var lastProxyVisible: Bool?
    private var lastShowIME: Bool?
    private var lastPowerMetric: PowerMetric?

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

        let needsRebuild = lastSeparate != settings.separateComponents
            || lastComponentOrder != settings.componentOrder
            || lastShowCPU != settings.showCPU
            || lastShowPower != powerVisible
            || lastShowClock != clockVisible
            || lastShowWiFi != wifiVisible
            || lastShowVolume != volumeVisible
            || lastProxyVisible != proxyVisible
            || lastShowIME != imeVisible
            || lastAudioVisualizerVisible != audioVisualizerVisible
        lastSeparate = settings.separateComponents
        lastComponentOrder = settings.componentOrder
        lastShowCPU = settings.showCPU
        lastShowPower = powerVisible
        lastShowClock = clockVisible
        lastShowWiFi = wifiVisible
        lastShowVolume = volumeVisible
        lastProxyVisible = proxyVisible
        lastShowIME = imeVisible
        lastAudioVisualizerVisible = audioVisualizerVisible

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
            if latestVolumeSample == nil { latestVolumeSample = VolumeMonitor.snapshot() }
        } else {
            latestVolumeSample = nil
        }

        renderStatusBar()
    }

    // MARK: - Menu

    private let menuFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private let menuHeaderFont = NSFont.boldSystemFont(ofSize: 12)

    func menuWillOpen(_ menu: NSMenu) {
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
        }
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

    // MARK: - Actions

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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.setupVolumeListenersIfNeeded()
            self?.latestVolumeSample = VolumeMonitor.snapshot()
            self?.renderStatusBar()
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
        let width = settings.audioVisualizerWidth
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
            audioTapManager = AudioTapManager(ringBuffer: audioRingBuffer)
        }

        if let manager = audioTapManager, !manager.isRunning {
            let ok = manager.start()
            if ok {
                audioFFTAnalyzer.setSampleRate(manager.sampleRate)
            }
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

        if let snap = VolumeMonitor.snapshot() {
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
