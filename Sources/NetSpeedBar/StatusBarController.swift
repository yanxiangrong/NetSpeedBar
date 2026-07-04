import AppKit

final class StatusBarController: NSObject, NSMenuDelegate {

    private var mainStatusItem: NSStatusItem?
    private var networkStatusItem: NSStatusItem?
    private var cpuStatusItem: NSStatusItem?
    private let menu: NSMenu
    private var timer: Timer?

    private var previousSnapshot: NetworkSnapshot?
    private var cumulativeIn: [String: UInt64] = [:]
    private var cumulativeOut: [String: UInt64] = [:]

    private var interfaceMenuItems: [NSMenuItem] = []
    private var totalMenuItem: NSMenuItem!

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

    private var coreGridView: CoreGridView?
    private var coreGridConfigured = false
    private var lastCoreGridBlocks: [BlockLayout] = []
    private var lastCoreGridIsGradient: Bool = false

    override init() {
        menu = NSMenu()
        super.init()

        setupMenu()
        rebuildStatusItems()
        applySettings()
        startTimer()

        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: .settingsDidChange, object: nil
        )
    }

    deinit {
        timer?.invalidate()
        blinkTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Status Items

    private func rebuildStatusItems() {
        let settings = Settings.shared

        if let item = mainStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            mainStatusItem = nil
        }
        if let item = networkStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            networkStatusItem = nil
        }
        if let item = cpuStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            cpuStatusItem = nil
        }

        if settings.separateComponents {
            let order = settings.componentOrder
            for id in order.reversed() {
                switch id {
                case "network":
                    networkStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                    networkStatusItem?.menu = menu
                case "cpu":
                    if settings.showCPU {
                        cpuStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        cpuStatusItem?.menu = menu
                    }
                default: break
                }
            }
        } else {
            mainStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            mainStatusItem?.menu = menu
        }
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

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Timers

    private static let sampleInterval: Double = 0.25
    private static let blinkTickInterval: Double = 1.0 / 30.0
    private static let smoothingFactor: Double = 0.15

    private func startTimer() {
        previousSnapshot = NetworkMonitor.snapshot()
        initCPUSnapshots()
        displayEveryN = max(1, Int(Settings.shared.updateInterval / Self.sampleInterval))
        cpuDisplayEveryN = max(1, Int(Settings.shared.cpuUpdateInterval / Self.sampleInterval))
        // 让第一次 tick 就触发 CPU 采样显示，不用等满一个完整间隔
        tickCount = displayEveryN
        cpuTickCount = cpuDisplayEveryN
        timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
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

        if settings.blinkActive {
            // blink timer handles rendering
        } else if updateDisplay || updateCPU {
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

    private func measureSpeedLine(_ line: SpeedLine, attrs: [NSAttributedString.Key: Any]) -> (symW: CGFloat, numW: CGFloat, unitW: CGFloat) {
        let symW = line.symbol.isEmpty ? 0 : (line.symbol as NSString).size(withAttributes: attrs).width
        let numW = (line.number as NSString).size(withAttributes: attrs).width
        let unitW = (line.unit as NSString).size(withAttributes: attrs).width
        return (symW, numW, unitW)
    }

    private func drawSpeedLine(_ line: SpeedLine, at y: CGFloat, symColW: CGFloat, numColW: CGFloat, unitColW: CGFloat, baseX: CGFloat, attrs: [NSAttributedString.Key: Any]) {
        let gap = componentGap
        var x = baseX

        if !line.symbol.isEmpty {
            let symW = (line.symbol as NSString).size(withAttributes: attrs).width
            (line.symbol as NSString).draw(at: NSPoint(x: x + (symColW - symW), y: y), withAttributes: attrs)
            x += symColW + gap
        }

        let numW = (line.number as NSString).size(withAttributes: attrs).width
        (line.number as NSString).draw(at: NSPoint(x: x + (numColW - numW), y: y), withAttributes: attrs)
        x += numColW + gap

        let unitW = (line.unit as NSString).size(withAttributes: attrs).width
        (line.unit as NSString).draw(at: NSPoint(x: x + (unitColW - unitW), y: y), withAttributes: attrs)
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
            let netImage = renderNetworkImage(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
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
                } else if let (cpuImage, isTemplate) = renderCPUImage(font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight) {
                    detachCoreGridView()
                    cpuStatusItem?.button?.image = cpuImage
                    cpuStatusItem?.button?.title = ""
                    cpuImage.isTemplate = isTemplate
                }
            }
        } else {
            if isCoreGrid && showCPU {
                let netImage = renderNetworkImage(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
                let netWidth = netImage.size.width
                let sectionGap: CGFloat = settings.layoutStyle == .horizontal ? 8 : 6
                let (_, gridWidth, _) = buildCoreGridLayout(coreCount: displayPerCoreUsage.count, menuBarHeight: menuBarHeight)
                let order = settings.componentOrder
                let netFirst = order.first == "network"
                let totalWidth = netWidth + sectionGap + gridWidth
                let netOffset: CGFloat = netFirst ? 0 : gridWidth + sectionGap
                let cpuOffset: CGFloat = netFirst ? netWidth + sectionGap : 0

                let combined = NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
                    netImage.draw(at: NSPoint(x: netOffset, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
                    return true
                }
                combined.isTemplate = true
                mainStatusItem?.button?.image = combined
                mainStatusItem?.button?.title = ""
                updateCoreGridView(animated: true, xOffset: cpuOffset)
            } else {
                detachCoreGridView()
                if settings.layoutStyle == .horizontal {
                    renderCombinedHorizontal(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, showCPU: showCPU, lineHeight: lineHeight)
                } else {
                    renderCombinedVertical(symbols: symbols, font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight, showCPU: showCPU)
                }
            }
        }
    }

    // MARK: - Network Image

    private func renderNetworkImage(symbols: (up: String, down: String), font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        if settings.layoutStyle == .horizontal {
            return renderNetworkHorizontal(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight)
        } else {
            return renderNetworkVertical(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
        }
    }

    private func renderNetworkVertical(symbols: (up: String, down: String), attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat) -> NSImage {
        let gap = componentGap
        let upComp = SpeedFormatter.paddedSpeedComponents(displayUploadSpeed)
        let downComp = SpeedFormatter.paddedSpeedComponents(displayDownloadSpeed)

        let upLine = SpeedLine(symbol: symbols.up, number: upComp.number, unit: upComp.unit)
        let downLine = SpeedLine(symbol: symbols.down, number: downComp.number, unit: downComp.unit)

        let upM = measureSpeedLine(upLine, attrs: attrs)
        let downM = measureSpeedLine(downLine, attrs: attrs)

        let symColW = max(upM.symW, downM.symW)
        let numColW = max(upM.numW, downM.numW)
        let unitColW = max(upM.unitW, downM.unitW)

        let hasSymbol = symColW > 0
        let netWidth = (hasSymbol ? symColW + gap : 0) + numColW + gap + unitColW

        let totalTextHeight = lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2

        return NSImage(size: NSSize(width: ceil(netWidth), height: menuBarHeight), flipped: false) { [self] _ in
            drawSpeedLine(upLine, at: topPadding + lineHeight, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs)
            drawSpeedLine(downLine, at: topPadding, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs)
            return true
        }
    }

    private func renderNetworkHorizontal(symbols: (up: String, down: String), attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat) -> NSImage {
        let gap = componentGap
        let upComp = SpeedFormatter.paddedSpeedComponents(displayUploadSpeed)
        let downComp = SpeedFormatter.paddedSpeedComponents(displayDownloadSpeed)

        var segments: [(String, CGFloat)] = []
        appendSpeedSegments(symbol: symbols.up, number: upComp.number, unit: upComp.unit, attrs: attrs, gap: gap, into: &segments)
        segments.append(("", 8))
        appendSpeedSegments(symbol: symbols.down, number: downComp.number, unit: downComp.unit, attrs: attrs, gap: gap, into: &segments)

        return renderSegmentsImage(segments, attrs: attrs, menuBarHeight: menuBarHeight)
    }

    private func appendSpeedSegments(symbol: String, number: String, unit: String, attrs: [NSAttributedString.Key: Any], gap: CGFloat, into segments: inout [(String, CGFloat)]) {
        if !symbol.isEmpty {
            let symW = (symbol as NSString).size(withAttributes: attrs).width
            segments.append((symbol, symW))
            segments.append(("", gap))
        }
        let numW = (number as NSString).size(withAttributes: attrs).width
        segments.append((number, numW))
        segments.append(("", gap))
        let unitW = (unit as NSString).size(withAttributes: attrs).width
        segments.append((unit, unitW))
    }

    private func renderSegmentsImage(_ segments: [(String, CGFloat)], attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat) -> NSImage {
        let totalWidth = segments.reduce(CGFloat(0)) { $0 + $1.1 }
        let textHeight = ("X" as NSString).size(withAttributes: attrs).height
        let yOffset = (menuBarHeight - textHeight) / 2

        return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
            var x: CGFloat = 0
            for (text, width) in segments {
                if !text.isEmpty {
                    (text as NSString).draw(at: NSPoint(x: x, y: yOffset), withAttributes: attrs)
                }
                x += width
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
        let cpuLine1 = "CPU"
        let cpuLine2 = CPUFormatter.formatCPU(displayCPUUsage)
        let s1 = (cpuLine1 as NSString).size(withAttributes: attrs)
        let s2 = (cpuLine2 as NSString).size(withAttributes: attrs)
        let cpuWidth = max(s1.width, s2.width)

        if settings.layoutStyle == .vertical {
            let totalTextHeight = lineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            return NSImage(size: NSSize(width: ceil(cpuWidth), height: menuBarHeight), flipped: false) { _ in
                let c1Point = NSPoint(x: cpuWidth - s1.width, y: topPadding + lineHeight)
                let c2Point = NSPoint(x: cpuWidth - s2.width, y: topPadding)
                (cpuLine1 as NSString).draw(at: c1Point, withAttributes: attrs)
                (cpuLine2 as NSString).draw(at: c2Point, withAttributes: attrs)
                return true
            }
        } else {
            let text = "CPU"
            let value = CPUFormatter.formatCPU(displayCPUUsage)
            let gap = componentGap
            let tw = (text as NSString).size(withAttributes: attrs).width
            let vw = (value as NSString).size(withAttributes: attrs).width
            let totalWidth = tw + gap + vw
            let textHeight = ("X" as NSString).size(withAttributes: attrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            return NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                (value as NSString).draw(at: NSPoint(x: tw + gap, y: yOffset), withAttributes: attrs)
                return true
            }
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
        let pBlockWidth = blockHeight
        let eBlockWidth = max(2, ceil(blockHeight * 0.7))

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

    // MARK: - Combined Rendering

    private func renderCombinedVertical(symbols: (up: String, down: String), font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, lineHeight: CGFloat, showCPU: Bool) {
        let netImage = renderNetworkVertical(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
        let netWidth = netImage.size.width
        let sectionGap: CGFloat = 6

        if !showCPU {
            netImage.isTemplate = true
            mainStatusItem?.button?.image = netImage
            mainStatusItem?.button?.title = ""
            return
        }

        guard let (cpuImage, cpuIsTemplate) = renderCPUImage(font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight) else { return }
        let cpuWidth = cpuImage.size.width

        let order = Settings.shared.componentOrder
        let netFirst = (order.first == "network")

        let totalWidth = netWidth + sectionGap + cpuWidth
        let firstOffset: CGFloat = 0
        let secondOffset = (netFirst ? netWidth : cpuWidth) + sectionGap

        let netOffset = netFirst ? firstOffset : secondOffset
        let cpuOffset = netFirst ? secondOffset : firstOffset

        let combined = NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
            netImage.draw(at: NSPoint(x: netOffset, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            cpuImage.draw(at: NSPoint(x: cpuOffset, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        combined.isTemplate = cpuIsTemplate
        mainStatusItem?.button?.image = combined
        mainStatusItem?.button?.title = ""
    }

    private func renderCombinedHorizontal(symbols: (up: String, down: String), font: NSFont, attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat, showCPU: Bool, lineHeight: CGFloat) {
        let netImage = renderNetworkHorizontal(symbols: symbols, attrs: attrs, menuBarHeight: menuBarHeight)
        let netWidth = netImage.size.width
        let sectionGap: CGFloat = 8

        if !showCPU {
            netImage.isTemplate = true
            mainStatusItem?.button?.image = netImage
            mainStatusItem?.button?.title = ""
            return
        }

        guard let (cpuImage, cpuIsTemplate) = renderCPUImage(font: font, attrs: attrs, menuBarHeight: menuBarHeight, lineHeight: lineHeight) else { return }
        let cpuWidth = cpuImage.size.width

        let order = Settings.shared.componentOrder
        let netFirst = (order.first == "network")

        let totalWidth = netWidth + sectionGap + cpuWidth
        let netOffset: CGFloat = netFirst ? 0 : cpuWidth + sectionGap
        let cpuOffset: CGFloat = netFirst ? netWidth + sectionGap : 0

        let combined = NSImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), flipped: false) { _ in
            netImage.draw(at: NSPoint(x: netOffset, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            cpuImage.draw(at: NSPoint(x: cpuOffset, y: 0), from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        combined.isTemplate = cpuIsTemplate
        mainStatusItem?.button?.image = combined
        mainStatusItem?.button?.title = ""
    }

    // MARK: - Settings

    @objc private func settingsChanged() {
        applySettings()
    }

    private var lastSeparate: Bool?
    private var lastComponentOrder: [String]?
    private var lastShowCPU: Bool?

    private func applySettings() {
        let settings = Settings.shared

        let needsRebuild = lastSeparate != settings.separateComponents
            || lastComponentOrder != settings.componentOrder
            || lastShowCPU != settings.showCPU
        lastSeparate = settings.separateComponents
        lastComponentOrder = settings.componentOrder
        lastShowCPU = settings.showCPU

        if needsRebuild {
            detachCoreGridView()
            rebuildStatusItems()
            coreGridConfigured = false
        }

        displayEveryN = max(1, Int(settings.updateInterval / Self.sampleInterval))
        cpuDisplayEveryN = max(1, Int(settings.cpuUpdateInterval / Self.sampleInterval))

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

        renderStatusBar()
    }

    // MARK: - Menu

    func menuWillOpen(_ menu: NSMenu) {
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

    // MARK: - Actions

    @objc private func openSettings() {
        SettingsWindowController.show()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
