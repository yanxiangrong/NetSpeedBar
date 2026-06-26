import AppKit

enum DisplayMode: Int {
    case speed = 0
    case dot = 1
}

final class StatusBarController: NSObject, NSMenuDelegate {

    private let statusItem: NSStatusItem
    private let menu: NSMenu
    private var timer: Timer?

    private var previousSnapshot: NetworkSnapshot?
    private var cumulativeIn: [String: UInt64] = [:]
    private var cumulativeOut: [String: UInt64] = [:]

    private var interfaceMenuItems: [NSMenuItem] = []
    private var totalMenuItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var displayModeItem: NSMenuItem!

    private var displayMode: DisplayMode {
        get { DisplayMode(rawValue: UserDefaults.standard.integer(forKey: "displayMode")) ?? .speed }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "displayMode") }
    }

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

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu = NSMenu()
        super.init()

        setupStatusItem()
        setupMenu()
        startTimer()
    }

    deinit {
        timer?.invalidate()
        blinkTimer?.invalidate()
    }

    private static let fontSize: CGFloat = 9
    private static let lineHeight: CGFloat = 11

    private func setupStatusItem() {
        applyDisplayMode()
        statusItem.menu = menu
    }

    private func setupMenu() {
        menu.delegate = self

        let header = NSMenuItem(title: "NetSpeedBar", action: nil, keyEquivalent: "")
        header.isEnabled = false
        let headerFont = NSFont.boldSystemFont(ofSize: 13)
        header.attributedTitle = NSAttributedString(
            string: "NetSpeedBar",
            attributes: [.font: headerFont]
        )
        menu.addItem(header)
        menu.addItem(.separator())

        totalMenuItem = NSMenuItem(title: "Total: ↑ 0 B  ↓ 0 B", action: nil, keyEquivalent: "")
        totalMenuItem.isEnabled = false

        menu.addItem(.separator())
        menu.addItem(totalMenuItem)
        menu.addItem(.separator())

        displayModeItem = NSMenuItem(title: "Dot Mode", action: #selector(toggleDisplayMode), keyEquivalent: "")
        displayModeItem.target = self
        menu.addItem(displayModeItem)

        launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private static let sampleInterval: Double = 0.25
    private static let displayEveryN: Int = 8

    private func startTimer() {
        previousSnapshot = NetworkMonitor.snapshot()
        timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            self?.update()
        }
    }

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

                cumulativeIn[iface.name, default: 0] += deltaIn
                cumulativeOut[iface.name, default: 0] += deltaOut

                if NetworkMonitor.isDisplayInterface(iface.name) {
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

        let updateDisplay = tickCount >= Self.displayEveryN
        if updateDisplay {
            tickCount = 0
            displayDownloadSpeed = accElapsed > 0 ? Double(accDeltaIn) / accElapsed : 0
            displayUploadSpeed = accElapsed > 0 ? Double(accDeltaOut) / accElapsed : 0
            accDeltaIn = 0
            accDeltaOut = 0
            accElapsed = 0
        }

        switch displayMode {
        case .speed:
            if updateDisplay {
                updateStatusBarImage(uploadSpeed: displayUploadSpeed, downloadSpeed: displayDownloadSpeed)
            }
        case .dot:
            if updateDisplay {
                drawDotImage()
            }
        }

        previousSnapshot = current
    }

    func menuWillOpen(_ menu: NSMenu) {
        displayModeItem.state = displayMode == .dot ? .on : .off
        launchAtLoginItem.state = LaunchAtLoginManager.isEnabled ? .on : .off

        for item in interfaceMenuItems {
            menu.removeItem(item)
        }
        interfaceMenuItems.removeAll()

        let insertIndex = 2

        let sortedNames = cumulativeIn.keys.sorted().filter {
            cumulativeIn[$0, default: 0] > 0 || cumulativeOut[$0, default: 0] > 0
        }
        for (i, name) in sortedNames.enumerated() {
            let inBytes = cumulativeIn[name, default: 0]
            let outBytes = cumulativeOut[name, default: 0]

            let title = "\(name):  ↑ \(SpeedFormatter.formatBytes(outBytes))  ↓ \(SpeedFormatter.formatBytes(inBytes))"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false

            let itemFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            item.attributedTitle = NSAttributedString(string: title, attributes: [.font: itemFont])

            menu.insertItem(item, at: insertIndex + i)
            interfaceMenuItems.append(item)
        }

        let totalIn = cumulativeIn.values.reduce(0, +)
        let totalOut = cumulativeOut.values.reduce(0, +)
        totalMenuItem.title = "Total:  ↑ \(SpeedFormatter.formatBytes(totalOut))  ↓ \(SpeedFormatter.formatBytes(totalIn))"
        let totalFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        totalMenuItem.attributedTitle = NSAttributedString(
            string: totalMenuItem.title,
            attributes: [.font: totalFont]
        )
    }

    private func updateStatusBarImage(uploadSpeed: Double, downloadSpeed: Double) {
        let upText = "↑ \(SpeedFormatter.formatSpeedPadded(uploadSpeed))"
        let downText = "↓ \(SpeedFormatter.formatSpeedPadded(downloadSpeed))"

        let font = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]

        let upSize = (upText as NSString).size(withAttributes: attrs)
        let downSize = (downText as NSString).size(withAttributes: attrs)
        let width = max(upSize.width, downSize.width)
        let menuBarHeight = NSStatusBar.system.thickness
        let totalTextHeight = Self.lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2

        let image = NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { rect in
            let upPoint = NSPoint(x: rect.width - upSize.width, y: topPadding + Self.lineHeight)
            let downPoint = NSPoint(x: rect.width - downSize.width, y: topPadding)
            (upText as NSString).draw(at: upPoint, withAttributes: attrs)
            (downText as NSString).draw(at: downPoint, withAttributes: attrs)
            return true
        }
        image.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.title = ""
    }

    private static let blinkTickInterval: Double = 1.0 / 30.0

    private static func blinkFrequency(forSpeed bytesPerSec: Double) -> Double {
        guard bytesPerSec >= 1024 else { return 0 }
        let log = log10(bytesPerSec / 1024)
        let t = min(log / 4.1, 1.0)
        return 0.3 + 14.7 * t * t * t
    }

    private func drawDotImage() {
        let onFraction = Self.blinkTickInterval
        let upOn = upPhase.isNaN ? false : upPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothUpFreq
        let downOn = downPhase.isNaN ? false : downPhase.truncatingRemainder(dividingBy: 1.0) < onFraction * smoothDownFreq

        let upSymbol = upOn ? "●" : "○"
        let downSymbol = downOn ? "●" : "○"
        let upText = "\(upSymbol) \(SpeedFormatter.formatSpeedPadded(displayUploadSpeed))"
        let downText = "\(downSymbol) \(SpeedFormatter.formatSpeedPadded(displayDownloadSpeed))"

        let font = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]

        let upSize = (upText as NSString).size(withAttributes: attrs)
        let downSize = (downText as NSString).size(withAttributes: attrs)
        let width = max(upSize.width, downSize.width)
        let menuBarHeight = NSStatusBar.system.thickness
        let totalTextHeight = Self.lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2

        let image = NSImage(size: NSSize(width: ceil(width), height: menuBarHeight), flipped: false) { rect in
            let upPoint = NSPoint(x: rect.width - upSize.width, y: topPadding + Self.lineHeight)
            let downPoint = NSPoint(x: rect.width - downSize.width, y: topPadding)
            (upText as NSString).draw(at: upPoint, withAttributes: attrs)
            (downText as NSString).draw(at: downPoint, withAttributes: attrs)
            return true
        }
        image.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.title = ""
    }

    private static let smoothingFactor: Double = 0.15

    @objc private func blinkTick() {
        let dt = Self.blinkTickInterval
        let targetUpFreq = Self.blinkFrequency(forSpeed: lastUploadSpeed)
        let targetDownFreq = Self.blinkFrequency(forSpeed: lastDownloadSpeed)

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
        drawDotImage()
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

    private func applyDisplayMode() {
        switch displayMode {
        case .speed:
            stopBlinkTimer()
            updateStatusBarImage(uploadSpeed: lastUploadSpeed, downloadSpeed: lastDownloadSpeed)
        case .dot:
            startBlinkTimer()
            drawDotImage()
        }
    }

    @objc private func toggleDisplayMode() {
        displayMode = displayMode == .speed ? .dot : .speed
        applyDisplayMode()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLoginManager.toggle()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
