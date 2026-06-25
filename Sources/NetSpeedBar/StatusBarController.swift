import AppKit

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
    }

    private static let fontSize: CGFloat = 9
    private static let lineHeight: CGFloat = 11

    private func setupStatusItem() {
        updateStatusBarImage(uploadSpeed: 0, downloadSpeed: 0)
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

        launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func startTimer() {
        previousSnapshot = NetworkMonitor.snapshot()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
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

        updateStatusBarImage(uploadSpeed: uploadSpeed, downloadSpeed: downloadSpeed)

        previousSnapshot = current
    }

    func menuWillOpen(_ menu: NSMenu) {
        launchAtLoginItem.state = LaunchAtLoginManager.isEnabled ? .on : .off

        for item in interfaceMenuItems {
            menu.removeItem(item)
        }
        interfaceMenuItems.removeAll()

        let insertIndex = 2

        let sortedNames = cumulativeIn.keys.sorted()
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

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLoginManager.toggle()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
