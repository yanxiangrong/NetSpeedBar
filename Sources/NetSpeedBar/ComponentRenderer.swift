import AppKit

/// 菜单栏组件的真实渲染实现。
///
/// 所有函数都是 `static`：样式全部读自 `Settings.shared`，动态数据（速率、样本值、
/// 闪烁相位等）通过显式传入的 context 结构体提供。这样设置页可以用同一套渲染代码
/// 渲染"预览"——只需喂入样例数据，而非直接复用 StatusBarController 的私有状态。
enum ComponentRenderer {

    // MARK: - Eager Bitmap Rasterization

    /// 缓存的屏幕缩放倍率与色彩空间（避免每次绘制查询 NSScreen）
    private static var cachedScale: CGFloat = 0
    private static var cachedColorSpace: CGColorSpace?

    static func invalidateScreenCache() {
        cachedScale = 0
        cachedColorSpace = nil
    }

    /// 当前屏幕最大缩放倍率（保底 2.0，保证 Retina 锐利显示）
    static var currentBackingScale: CGFloat {
        if cachedScale > 0 { return cachedScale }
        let maxScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2.0
        cachedScale = max(1.0, maxScale)
        return cachedScale
    }

    /// 当前主显示器色彩空间，与 QuartzCore Backing Store 匹配以避免每次合成触发 vImageConvert_AnyToAny
    private static var currentColorSpace: CGColorSpace {
        if let cs = cachedColorSpace { return cs }
        let cs = NSScreen.main?.colorSpace?.cgColorSpace
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        cachedColorSpace = cs
        return cs
    }

    /// 立即将绘图闭包光栅化为 RGBA premultiplied 位图 NSImage：
    /// 1. 避免惰性 NSImage 在 CA::Layer::display 与 NSStatusItem _updateReplicant 中被重复光栅化两遍；
    /// 2. 匹配主屏色彩空间，避免 QuartzCore 合成时做不必要的色彩空间转换。
    static func makeBitmapImage(size: NSSize, isTemplate: Bool = false, draw: () -> Void) -> NSImage {
        let logicalW = ceil(size.width)
        let logicalH = ceil(size.height)
        guard logicalW > 0, logicalH > 0 else {
            let empty = NSImage(size: size)
            empty.isTemplate = isTemplate
            return empty
        }
        let scale = currentBackingScale
        let pxW = max(1, Int((logicalW * scale).rounded()))
        let pxH = max(1, Int((logicalH * scale).rounded()))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let logicalSize = NSSize(width: logicalW, height: logicalH)

        guard let cgCtx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: currentColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            let empty = NSImage(size: logicalSize)
            empty.isTemplate = isTemplate
            return empty
        }

        cgCtx.scaleBy(x: scale, y: scale)
        let prevContext = NSGraphicsContext.current
        let nsCtx = NSGraphicsContext(cgContext: cgCtx, flipped: false)
        NSGraphicsContext.current = nsCtx
        cgCtx.saveGState()
        defer {
            cgCtx.restoreGState()
            NSGraphicsContext.current = prevContext
        }

        if let appearance = NSApp?.effectiveAppearance {
            appearance.performAsCurrentDrawingAppearance {
                draw()
            }
        } else {
            draw()
        }
        nsCtx.flushGraphics()

        guard let cgImage = cgCtx.makeImage() else {
            let empty = NSImage(size: logicalSize)
            empty.isTemplate = isTemplate
            return empty
        }
        let image = NSImage(cgImage: cgImage, size: logicalSize)
        image.isTemplate = isTemplate
        return image
    }

    // MARK: - Contexts

    /// 网速组件的动态数据
    struct NetworkContext {
        var upSpeed: Double
        var downSpeed: Double
        /// 已应用闪烁后的上下行符号
        var symbols: (up: String, down: String)
        /// 菜单栏实时闪烁模式下置为 true：预留符号槽位宽度但不绘制符号，交由 NetworkBlinkOverlayView 叠加
        var omitSymbols: Bool = false
    }

    /// 网速闪烁符号槽位的共享布局度量（renderNetwork 与 NetworkBlinkOverlayView 共用）
    struct NetworkSymbolSlotMetrics {
        let totalWidth: CGFloat
        let upRect: CGRect
        let downRect: CGRect
        let upInactive: String
        let upActive: String
        let downInactive: String
        let downActive: String
        let font: NSFont
        let rightAlign: Bool
    }

    /// 计算当前样式下闪烁符号的「静止 / 高亮」字形对（与 StatusBarController.resolveSymbols 保持一致）
    static func networkBlinkSymbolPair() -> (upInactive: String, upActive: String, downInactive: String, downActive: String)? {
        let settings = Settings.shared
        guard settings.blinkActive, settings.symbolStyle != .none else { return nil }
        let base = settings.resolvedSymbols
        switch settings.symbolStyle {
        case .hollowDot:
            return ("○", "●", "○", "●")
        case .solidDot:
            return ("●", "○", "●", "○")
        case .arrow, .custom:
            return (base.up, " ", base.down, " ")
        case .none:
            return nil
        }
    }

    /// CPU 组件的动态数据
    struct CPUContext {
        /// 整体使用率 0...100
        var usage: Double
        /// 每核心使用率 0...100（仅 coreGrid 模式需要）
        var perCoreUsage: [Double]
    }

    /// 电源组件的动态数据
    struct PowerContext {
        var watts: Double
        var percentage: Int
        var charging: Bool
        var adapterConnected: Bool
        var lowPowerMode: Bool
        /// 充电动效相位（0...5，无动画时为 0）
        var chargingAnimPhase: Int = 0
    }

    /// Wi-Fi 组件的动态数据
    struct WiFiContext {
        var sample: WiFiSample?
        /// 连接中动画相位（0...3）
        var connectingPhase: Int = 0
    }

    /// 音量组件的动态数据
    struct VolumeContext {
        var sample: VolumeSample?
    }

    /// 代理组件的动态数据
    struct ProxyContext {
        var status: ProxyStatus
    }

    /// 输入法组件的动态数据
    struct IMEContext {
        var sample: IMESample?
        /// imeIconStyle == .system 时使用的系统图标
        var systemIcon: NSImage?
    }

    /// 正在播放组件的动态数据
    struct NowPlayingContext {
        var sample: NowPlayingSample?
        /// 当前要显示的歌词（为空或 nil 时回退显示歌名）
        var lyric: String? = nil
        /// 当前歌词行进度（0...1）；非 nil 且开启卡拉 OK 模式时按进度从左到右擦除填充
        var lyricProgress: Double? = nil
        /// v2 逐字分段进度（非空时每段独立高亮渲染）
        var lyricWords: [ActiveWordProgress]? = nil
        /// 当前文本切换的时间戳（提供时滚动会先停顿片刻再从头开始）
        var scrollStartTime: CFAbsoluteTime? = nil
        /// 静态预览时固定滚动偏移为 0，避免截取到任意滚动中段
        var freezeScroll: Bool = false
        /// 菜单栏实时模式下置为 true：跳过上栏歌名/歌词绘制，交由 NowPlayingMarqueeView (CALayer) 叠加
        var omitTitle: Bool = false
        /// 菜单栏实时模式下置为 true：跳过下栏时间与进度条绘制，交由 NowPlayingProgressView (CALayer) 叠加
        var omitProgress: Bool = false
    }

    /// 正在播放组件下栏时间与进度条的共享布局度量（renderNowPlaying 与 NowPlayingProgressView 共用）
    struct NowPlayingProgressMetrics {
        let textX: CGFloat
        let textRegionW: CGFloat
        let showProgress: Bool
        let barX: CGFloat
        let barY: CGFloat
        let barW: CGFloat
        let progressH: CGFloat
        let timeY: CGFloat
        let timeFont: NSFont
        let leftMode: NowPlayingTimeMode
        let rightMode: NowPlayingTimeMode
        let rightSlotX: CGFloat
        let isAboveLayout: Bool
        let barColorMode: NowPlayingProgressColor
        let barCustomColorHex: String
    }

    /// 单段逐字歌词在渲染行内的水平像素区间
    struct WordSpan: Equatable {
        let start: CGFloat
        let end: CGFloat
    }

    /// 正在播放组件上栏歌名/歌词的共享布局度量（renderNowPlaying 与 NowPlayingMarqueeView 共用）
    struct NowPlayingTitleMetrics {
        let totalWidth: CGFloat
        let textX: CGFloat
        let textRegionW: CGFloat
        let titleClipY: CGFloat
        let titleClipH: CGFloat
        let titleY: CGFloat          // 在整张菜单栏图像坐标系（非翻转）中的 y
        let titleLocalY: CGFloat     // 在裁剪视图（titleClipY..+titleClipH）内的本地 y
        let titleLocalX: CGFloat     // 非滚动模式在裁剪视图内的本地 x
        let drawnTitle: String
        let titleAttrs: [NSAttributedString.Key: Any]
        let naturalTitleW: CGFloat
        let visualTitleW: CGFloat
        let titleScroll: Bool
        let karaokeProgress: Double?
        let wordSpans: [WordSpan]?
        let wordProgresses: [Double]?
        let scrollStartTime: CFAbsoluteTime?
        let freezeScroll: Bool
    }

    /// 将 v2 逐字分段顺序对齐到实际渲染文本，测量每段精确像素区间（兼容含 kerning / 省略空格的歌词）。
    static func computeWordSpans(text: String, words: [ActiveWordProgress], attrs: [NSAttributedString.Key: Any], maxX: CGFloat) -> [WordSpan]? {
        guard !text.isEmpty, !words.isEmpty else { return nil }
        let nsText = text as NSString
        var searchLocation = 0
        var spans: [WordSpan] = []
        spans.reserveCapacity(words.count)

        for word in words {
            if word.text.isEmpty {
                let x = searchLocation > 0
                    ? min(maxX, (nsText.substring(to: searchLocation) as NSString).size(withAttributes: attrs).width)
                    : 0
                spans.append(WordSpan(start: x, end: x))
                continue
            }

            let remaining = NSRange(location: searchLocation, length: max(0, nsText.length - searchLocation))
            let found = nsText.range(of: word.text, options: [], range: remaining)
            guard found.location != NSNotFound else {
                // 若遇到截断（…）或文本不一致：截断时保留已匹配段，未匹配段钳位到末尾
                let clampedEnd = maxX
                spans.append(WordSpan(start: clampedEnd, end: clampedEnd))
                continue
            }

            let startW = found.location > 0
                ? (nsText.substring(to: found.location) as NSString).size(withAttributes: attrs).width
                : 0
            let endIdx = found.location + found.length
            let endW = (nsText.substring(to: endIdx) as NSString).size(withAttributes: attrs).width
            spans.append(WordSpan(start: min(maxX, max(0, startW)), end: min(maxX, max(startW, endW))))
            searchLocation = endIdx
        }

        return spans
    }

    /// 合并当前激活的逐字高亮区间，返回合并后的水平区间、当前擦除前沿 x 以及是否是从 0 连续单段。
    static func computeWordHighlight(spans: [WordSpan], progresses: [Double], maxX: CGFloat) -> (ranges: [(start: CGFloat, end: CGFloat)], frontierX: CGFloat, isContiguousFromZero: Bool) {
        let count = min(spans.count, progresses.count)
        guard count > 0 else { return ([], 0, true) }

        var raw: [(start: CGFloat, end: CGFloat)] = []
        raw.reserveCapacity(count)
        for i in 0..<count {
            let p = min(max(progresses[i], 0), 1)
            guard p > 0 else { continue }
            let s = spans[i]
            let litEnd = min(maxX, s.start + (s.end - s.start) * CGFloat(p))
            if litEnd - s.start > 0.05 {
                raw.append((start: s.start, end: litEnd))
            }
        }
        guard !raw.isEmpty else { return ([], 0, true) }

        raw.sort { $0.start < $1.start }
        var merged: [(start: CGFloat, end: CGFloat)] = [raw[0]]
        for seg in raw.dropFirst() {
            if seg.start <= merged[merged.count - 1].end + 0.5 {
                merged[merged.count - 1].end = max(merged[merged.count - 1].end, seg.end)
            } else {
                merged.append(seg)
            }
        }
        let frontierX = merged.last?.end ?? 0
        let contiguous = merged.count == 1 && merged[0].start <= 0.5
        return (merged, frontierX, contiguous)
    }

    /// 按显示区域划分 25% / 55% / 20% 计算卡拉 OK 滚动偏移。
    static func computeKaraokeScrollOffset(focusX: CGFloat, visualTitleW: CGFloat, textRegionW: CGFloat) -> CGFloat {
        let maxOffset = max(0, visualTitleW - textRegionW)
        guard maxOffset > 0 else { return 0 }
        let leftLead = textRegionW * 0.25
        let rightTrail = textRegionW * 0.20
        let span = visualTitleW - leftLead - rightTrail
        guard span > 0 else {
            let ratio = visualTitleW > 0 ? min(max(focusX / visualTitleW, 0), 1) : 0
            return maxOffset * ratio
        }
        let t = min(max((focusX - leftLead) / span, 0), 1)
        return maxOffset * t
    }

    // MARK: - Shared Text Layout

    struct SpeedLine {
        let symbol: String
        let number: String
        let unit: String
    }

    private struct Segment {
        let text: String
        let width: CGFloat
        let attrs: [NSAttributedString.Key: Any]
        let yAdjust: CGFloat
    }

    private static var componentGap: CGFloat { Settings.shared.componentGap }

    private static func measureSpeedLine(_ line: SpeedLine, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]? = nil) -> (symW: CGFloat, numW: CGFloat, unitW: CGFloat) {
        let uAttrs = unitAttrs ?? attrs
        let symW = line.symbol.isEmpty ? 0 : (line.symbol as NSString).size(withAttributes: attrs).width
        let numW = (line.number as NSString).size(withAttributes: attrs).width
        let unitW = (line.unit as NSString).size(withAttributes: uAttrs).width
        return (symW, numW, unitW)
    }

    /// 单位相对数字的基线对齐偏移：单位字号较小时抬高，使基线与数字对齐。
    private static func unitBaselineOffset(attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]?) -> CGFloat {
        guard let unitAttrs = unitAttrs,
              let numFont = attrs[.font] as? NSFont,
              let unitFont = unitAttrs[.font] as? NSFont else { return 0 }
        return unitFont.descender - numFont.descender
    }

    private static func drawSpeedLine(_ line: SpeedLine, at y: CGFloat, symColW: CGFloat, numColW: CGFloat, unitColW: CGFloat, baseX: CGFloat, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any]? = nil, omitSymbol: Bool = false) {
        let symGap = componentGap
        let unitGap = Settings.shared.unitGap
        let uAttrs = unitAttrs ?? attrs
        let unitY = y + unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        var x = baseX

        if symColW > 0 {
            if !omitSymbol && !line.symbol.isEmpty {
                let symW = (line.symbol as NSString).size(withAttributes: attrs).width
                (line.symbol as NSString).draw(at: NSPoint(x: x + (symColW - symW), y: y), withAttributes: attrs)
            }
            x += symColW + symGap
        }

        let numW = (line.number as NSString).size(withAttributes: attrs).width
        (line.number as NSString).draw(at: NSPoint(x: x + (numColW - numW), y: y), withAttributes: attrs)
        x += numColW + unitGap

        let unitW = (line.unit as NSString).size(withAttributes: uAttrs).width
        (line.unit as NSString).draw(at: NSPoint(x: x + (unitColW - unitW), y: unitY), withAttributes: uAttrs)
    }

    private static func appendSpeedSegments(symbol: String, reservedSymbolWidth: CGFloat? = nil, number: String, unit: String, attrs: [NSAttributedString.Key: Any], unitAttrs: [NSAttributedString.Key: Any], symGap: CGFloat, unitGap: CGFloat, omitSymbol: Bool = false, into segments: inout [Segment]) -> CGFloat? {
        var symStartX: CGFloat?
        let symW = reservedSymbolWidth ?? (symbol.isEmpty ? 0 : (symbol as NSString).size(withAttributes: attrs).width)
        if symW > 0 {
            symStartX = segments.reduce(CGFloat(0)) { $0 + $1.width }
            segments.append(Segment(text: omitSymbol ? "" : symbol, width: symW, attrs: attrs, yAdjust: 0))
            segments.append(Segment(text: "", width: symGap, attrs: attrs, yAdjust: 0))
        }
        let numW = (number as NSString).size(withAttributes: attrs).width
        segments.append(Segment(text: number, width: numW, attrs: attrs, yAdjust: 0))
        segments.append(Segment(text: "", width: unitGap, attrs: attrs, yAdjust: 0))
        let unitW = (unit as NSString).size(withAttributes: unitAttrs).width
        let yAdj = unitBaselineOffset(attrs: attrs, unitAttrs: unitAttrs)
        segments.append(Segment(text: unit, width: unitW, attrs: unitAttrs, yAdjust: yAdj))
        return symStartX
    }

    private static func renderSegmentsImage(_ segments: [Segment], attrs: [NSAttributedString.Key: Any], menuBarHeight: CGFloat) -> NSImage {
        let totalWidth = segments.reduce(CGFloat(0)) { $0 + $1.width }
        let textHeight = ("X" as NSString).size(withAttributes: attrs).height
        let yOffset = (menuBarHeight - textHeight) / 2

        return makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: true) {
            var x: CGFloat = 0
            for seg in segments {
                if !seg.text.isEmpty {
                    (seg.text as NSString).draw(at: NSPoint(x: x, y: yOffset + seg.yAdjust), withAttributes: seg.attrs)
                }
                x += seg.width
            }
        }
    }

    // MARK: - Network

    static func renderNetwork(ctx: NetworkContext, menuBarHeight: CGFloat) -> NSImage {
        renderNetworkWithMetrics(ctx: ctx, menuBarHeight: menuBarHeight).image
    }

    static func renderNetworkWithMetrics(ctx: NetworkContext, menuBarHeight: CGFloat) -> (image: NSImage, metrics: NetworkSymbolSlotMetrics?) {
        let lineHeight = Settings.shared.fontSize + 2
        if Settings.shared.networkLayoutStyle == .horizontal {
            return renderNetworkHorizontal(ctx: ctx, menuBarHeight: menuBarHeight)
        } else {
            return renderNetworkVertical(ctx: ctx, menuBarHeight: menuBarHeight, lineHeight: lineHeight)
        }
    }

    private static func renderNetworkVertical(ctx: NetworkContext, menuBarHeight: CGFloat, lineHeight: CGFloat) -> (image: NSImage, metrics: NetworkSymbolSlotMetrics?) {
        let settings = Settings.shared
        let font = settings.resolvedFont
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]
        let unitAttrs = networkUnitAttrs(base: attrs)
        let symGap = componentGap
        let unitGap = settings.unitGap
        let upComp = SpeedFormatter.paddedSpeedComponents(ctx.upSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)
        let downComp = SpeedFormatter.paddedSpeedComponents(ctx.downSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)

        let upLine = SpeedLine(symbol: ctx.symbols.up, number: upComp.number, unit: upComp.unit)
        let downLine = SpeedLine(symbol: ctx.symbols.down, number: downComp.number, unit: downComp.unit)

        let upM = measureSpeedLine(upLine, attrs: attrs, unitAttrs: unitAttrs)
        let downM = measureSpeedLine(downLine, attrs: attrs, unitAttrs: unitAttrs)

        let blinkPair = ctx.omitSymbols ? networkBlinkSymbolPair() : nil
        let symColW: CGFloat
        if let pair = blinkPair {
            let ws = [pair.upInactive, pair.upActive, pair.downInactive, pair.downActive]
                .map { ($0.isEmpty || $0 == " ") ? CGFloat(0) : ($0 as NSString).size(withAttributes: attrs).width }
            symColW = ws.max() ?? 0
        } else {
            symColW = max(upM.symW, downM.symW)
        }
        let numColW = max(upM.numW, downM.numW)
        let unitColW = max(upM.unitW, downM.unitW)

        let hasSymbol = symColW > 0
        let netWidth = ceil((hasSymbol ? symColW + symGap : 0) + numColW + unitGap + unitColW)

        let totalTextHeight = lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2
        let omitSym = ctx.omitSymbols && blinkPair != nil

        let img = makeBitmapImage(size: NSSize(width: netWidth, height: menuBarHeight), isTemplate: true) {
            drawSpeedLine(upLine, at: topPadding + lineHeight, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs, omitSymbol: omitSym)
            drawSpeedLine(downLine, at: topPadding, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs, omitSymbol: omitSym)
        }

        let metrics: NetworkSymbolSlotMetrics?
        if let pair = blinkPair, symColW > 0 {
            let glyphH = ceil(max(
                ("○" as NSString).size(withAttributes: attrs).height,
                ("X" as NSString).size(withAttributes: attrs).height
            ))
            let slotW = ceil(symColW)
            metrics = NetworkSymbolSlotMetrics(
                totalWidth: netWidth,
                upRect: CGRect(x: 0, y: topPadding + lineHeight, width: slotW, height: glyphH),
                downRect: CGRect(x: 0, y: topPadding, width: slotW, height: glyphH),
                upInactive: pair.upInactive,
                upActive: pair.upActive,
                downInactive: pair.downInactive,
                downActive: pair.downActive,
                font: font,
                rightAlign: true
            )
        } else {
            metrics = nil
        }
        return (img, metrics)
    }

    private static func renderNetworkHorizontal(ctx: NetworkContext, menuBarHeight: CGFloat) -> (image: NSImage, metrics: NetworkSymbolSlotMetrics?) {
        let settings = Settings.shared
        let font = settings.resolvedFont
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]
        let unitAttrs = networkUnitAttrs(base: attrs)
        let symGap = componentGap
        let unitGap = settings.unitGap
        let upComp = SpeedFormatter.paddedSpeedComponents(ctx.upSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)
        let downComp = SpeedFormatter.paddedSpeedComponents(ctx.downSpeed, decimals: settings.networkDecimals, intDigits: settings.networkIntDigits)

        let blinkPair = ctx.omitSymbols ? networkBlinkSymbolPair() : nil
        let omitSym = ctx.omitSymbols && blinkPair != nil
        let upReservedW: CGFloat? = blinkPair.map { pair in
            max(
                (pair.upInactive.isEmpty || pair.upInactive == " ") ? 0 : (pair.upInactive as NSString).size(withAttributes: attrs).width,
                (pair.upActive.isEmpty || pair.upActive == " ") ? 0 : (pair.upActive as NSString).size(withAttributes: attrs).width
            )
        }
        let downReservedW: CGFloat? = blinkPair.map { pair in
            max(
                (pair.downInactive.isEmpty || pair.downInactive == " ") ? 0 : (pair.downInactive as NSString).size(withAttributes: attrs).width,
                (pair.downActive.isEmpty || pair.downActive == " ") ? 0 : (pair.downActive as NSString).size(withAttributes: attrs).width
            )
        }

        var segments: [Segment] = []
        let upX = appendSpeedSegments(symbol: ctx.symbols.up, reservedSymbolWidth: upReservedW, number: upComp.number, unit: upComp.unit, attrs: attrs, unitAttrs: unitAttrs, symGap: symGap, unitGap: unitGap, omitSymbol: omitSym, into: &segments)
        segments.append(Segment(text: "", width: 8, attrs: attrs, yAdjust: 0))
        let downX = appendSpeedSegments(symbol: ctx.symbols.down, reservedSymbolWidth: downReservedW, number: downComp.number, unit: downComp.unit, attrs: attrs, unitAttrs: unitAttrs, symGap: symGap, unitGap: unitGap, omitSymbol: omitSym, into: &segments)

        let img = renderSegmentsImage(segments, attrs: attrs, menuBarHeight: menuBarHeight)

        let metrics: NetworkSymbolSlotMetrics?
        if let pair = blinkPair, let ux = upX, let dx = downX, let uw = upReservedW, let dw = downReservedW, (uw > 0 || dw > 0) {
            let textHeight = ("X" as NSString).size(withAttributes: attrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            let glyphH = ceil(max(("○" as NSString).size(withAttributes: attrs).height, textHeight))
            metrics = NetworkSymbolSlotMetrics(
                totalWidth: img.size.width,
                upRect: CGRect(x: ux, y: yOffset, width: ceil(uw), height: glyphH),
                downRect: CGRect(x: dx, y: yOffset, width: ceil(dw), height: glyphH),
                upInactive: pair.upInactive,
                upActive: pair.upActive,
                downInactive: pair.downInactive,
                downActive: pair.downActive,
                font: font,
                rightAlign: false
            )
        } else {
            metrics = nil
        }
        return (img, metrics)
    }

    /// 网速单位属性（含单位字体）。若单位字号跟随数字则返回 base。
    private static func networkUnitAttrs(base: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var a = base
        a[.font] = Settings.shared.resolvedNetworkUnitFont
        return a
    }

    // MARK: - CPU

    /// 百分比模式渲染。coreGrid 模式由 CoreGridView 实时叠加，不走此处。
    static func renderCPU(ctx: CPUContext, menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let cpuFontSize = settings.cpuFontSize
        let cpuLineHeight = cpuFontSize + 2
        let cpuAttrs: [NSAttributedString.Key: Any] = [
            .font: settings.resolvedCPUFont,
            .foregroundColor: NSColor.controlTextColor,
        ]

        var unitAttrs = cpuAttrs
        unitAttrs[.font] = settings.resolvedCPUUnitFont
        let unitYAdj = unitBaselineOffset(attrs: cpuAttrs, unitAttrs: unitAttrs)

        let cpuLine1 = "CPU"
        let numText = formatNumber(min(ctx.usage, 100), decimals: settings.cpuDecimals, intDigits: settings.cpuIntDigits)
        let unitText = "%"
        let s1 = (cpuLine1 as NSString).size(withAttributes: cpuAttrs)
        let numW = (numText as NSString).size(withAttributes: cpuAttrs).width
        let unitW = (unitText as NSString).size(withAttributes: unitAttrs).width
        let valueW = numW + unitW

        if settings.cpuLayoutStyle == .vertical {
            let cpuWidth = max(s1.width, valueW)
            let totalTextHeight = cpuLineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            return makeBitmapImage(size: NSSize(width: ceil(cpuWidth), height: menuBarHeight), isTemplate: true) {
                let c1Point = NSPoint(x: cpuWidth - s1.width, y: topPadding + cpuLineHeight)
                (cpuLine1 as NSString).draw(at: c1Point, withAttributes: cpuAttrs)
                let valX = cpuWidth - valueW
                (numText as NSString).draw(at: NSPoint(x: valX, y: topPadding), withAttributes: cpuAttrs)
                (unitText as NSString).draw(at: NSPoint(x: valX + numW, y: topPadding + unitYAdj), withAttributes: unitAttrs)
            }
        } else {
            let text = "CPU"
            let gap = componentGap
            let tw = (text as NSString).size(withAttributes: cpuAttrs).width
            let totalWidth = tw + gap + valueW
            let textHeight = ("X" as NSString).size(withAttributes: cpuAttrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            return makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: true) {
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: cpuAttrs)
                (numText as NSString).draw(at: NSPoint(x: tw + gap, y: yOffset), withAttributes: cpuAttrs)
                (unitText as NSString).draw(at: NSPoint(x: tw + gap + numW, y: yOffset + unitYAdj), withAttributes: unitAttrs)
            }
        }
    }

    /// 核心网格方块布局。Core Grid 预览与菜单栏实时绘制共用。
    ///
    /// 菜单栏里由 CoreGridView 逐帧更新 CALayer；设置页预览用 `renderCoreGrid`
    /// 把同一套布局一次性画进 NSImage。
    static func coreGridLayout(coreCount: Int, menuBarHeight: CGFloat) -> (blocks: [BlockLayout], gridWidth: CGFloat, isGradient: Bool) {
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

    /// 核心网格静态渲染（设置页预览与菜单栏共用）。
    ///
    /// 用 `coreGridLayout` 算出的同一套方块布局，配合每核负载一次性绘制；
    /// 单色填充模式设为 `isTemplate = true` 以随系统在非活动屏幕变暗，渐变色模式保留彩色（`isTemplate = false`）。
    static func renderCoreGrid(ctx: CPUContext, menuBarHeight: CGFloat) -> NSImage? {
        let coreCount = ctx.perCoreUsage.count
        guard coreCount > 0 else { return nil }

        let (blocks, gridWidth, isGradient) = coreGridLayout(coreCount: coreCount, menuBarHeight: menuBarHeight)
        let width = ceil(gridWidth)
        let usages = ctx.perCoreUsage

        return makeBitmapImage(size: NSSize(width: width, height: menuBarHeight), isTemplate: !isGradient) {
            for (i, block) in blocks.enumerated() {
                let usage = min(max(usages[i], 0), 100) / 100.0
                let rect = block.rect

                if isGradient {
                    NSColor(hue: CGFloat((1.0 - usage) * 120.0 / 360.0),
                            saturation: 0.85, brightness: 0.9, alpha: 1.0)
                        .setFill()
                    NSBezierPath(rect: rect).fill()
                } else {
                    let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
                    border.lineWidth = 1
                    NSColor.controlTextColor.withAlphaComponent(0.3).setStroke()
                    border.stroke()

                    let innerHeight = rect.height - 2
                    let fillH = usage > 0 ? max(1, innerHeight * CGFloat(usage)) : 0
                    guard fillH > 0 else { continue }
                    NSColor.controlTextColor.setFill()
                    NSBezierPath(rect: NSRect(x: rect.minX + 1, y: rect.minY + 1,
                                              width: rect.width - 2, height: fillH)).fill()
                }
            }
        }
    }

    // MARK: - Power

    private enum ChargingPowerTier {
        case low     // < 10W（涓流/慢充）
        case normal  // 10W ..< 45W
        case high    // >= 45W（快充）
    }

    private struct ResolvedChargingIcon {
        let style: ChargingIconStyle
        let position: ChargingIconPosition
        let tier: ChargingPowerTier
        let isIdlePlug: Bool
    }

    /// 根据设置与当前电源状态解析实际要绘制的充电图标形态
    private static func resolveChargingIcon(ctx: PowerContext) -> ResolvedChargingIcon {
        let settings = Settings.shared
        let position = settings.chargingIconPosition
        let rawStyle = settings.chargingIconStyle

        guard ctx.adapterConnected, position != .frameOnly, rawStyle != .none else {
            return ResolvedChargingIcon(style: .none, position: position, tier: .normal, isIdlePlug: false)
        }

        // 功率分级仅在充电中生效
        let tier: ChargingPowerTier
        if settings.chargingPowerScale && ctx.charging {
            if ctx.watts < 10 {
                tier = .low
            } else if ctx.watts >= 45 {
                tier = .high
            } else {
                tier = .normal
            }
        } else {
            tier = .normal
        }

        // 双态切换：已接电源但未充电（满电/限充）时改用更克制的插头/圆环符号
        if settings.chargingDualState && !ctx.charging {
            let idleStyle: ChargingIconStyle
            switch rawStyle {
            case .dot, .ring: idleStyle = .ring
            case .plugFront:  idleStyle = .plugFront
            case .usbc:       idleStyle = .usbc
            case .magSafe:    idleStyle = .magSafe
            default:          idleStyle = .plug
            }
            return ResolvedChargingIcon(style: idleStyle, position: position, tier: .normal, isIdlePlug: true)
        }

        // 按功率分级：竖闪电在快充时升级为双闪电
        let effectiveStyle: ChargingIconStyle
        if settings.chargingPowerScale && ctx.charging && rawStyle == .bolt && tier == .high {
            effectiveStyle = .doubleBolt
        } else {
            effectiveStyle = rawStyle
        }
        return ResolvedChargingIcon(style: effectiveStyle, position: position, tier: tier, isIdlePlug: false)
    }

    /// 计算单个充电图标的绘制尺寸（不含外间距）
    private static func chargingIconSize(style: ChargingIconStyle, tier: ChargingPowerTier, height: CGFloat, isOverlay: Bool) -> NSSize {
        let hScale: CGFloat = isOverlay ? 0.84 : 1.0
        let h = height * hScale
        switch style {
        case .none:
            return .zero
        case .bolt:
            let wFactor: CGFloat = tier == .low ? 0.38 : 0.48
            return NSSize(width: max(3, round(h * wFactor)), height: max(4, round(h * 0.90)))
        case .boltH:
            return NSSize(width: max(5, round(h * 1.05)), height: max(3, round(h * 0.62)))
        case .plug:
            return NSSize(width: max(4, round(h * 0.72)), height: max(4, round(h * 0.85)))
        case .plugFront:
            return NSSize(width: max(4, round(h * 0.66)), height: max(4, round(h * 0.92)))
        case .chevrons:
            let wFactor: CGFloat
            switch tier {
            case .low:    wFactor = 0.54
            case .normal: wFactor = 0.92
            case .high:   wFactor = 1.24
            }
            return NSSize(width: max(4, round(h * wFactor)), height: max(4, round(h * 0.78)))
        case .magSafe:
            return NSSize(width: max(5, round(h * 0.96)), height: max(4, round(h * 0.80)))
        case .plus:
            let scale: CGFloat = tier == .low ? 0.62 : (tier == .high ? 0.82 : 0.72)
            let side = max(4, round(h * scale))
            return NSSize(width: side, height: side)
        case .doubleBolt:
            return NSSize(width: max(6, round(h * 1.02)), height: max(4, round(h * 0.90)))
        case .dot:
            let scale: CGFloat = tier == .low ? 0.48 : (tier == .high ? 0.68 : 0.58)
            let side = max(3, round(h * scale))
            return NSSize(width: side, height: side)
        case .ring:
            let scale: CGFloat = tier == .low ? 0.62 : (tier == .high ? 0.82 : 0.72)
            let side = max(4, round(h * scale))
            return NSSize(width: side, height: side)
        case .usbc:
            return NSSize(width: max(5, round(h * 1.02)), height: max(4, round(h * 0.64)))
        }
    }

    /// 充电图标与电池主体之间的水平间距
    private static func chargingIconGap(resolved: ResolvedChargingIcon) -> CGFloat {
        switch resolved.position {
        case .trailing:
            // 竖闪电自身较窄，贴近电池/正极绘制以避免撑宽布局
            if resolved.style == .bolt {
                return Settings.shared.batteryShowTerminal ? 0.5 : 1.0
            }
            return 2.0
        case .leading:
            return 2.0
        case .replaceTerminal:
            return 1.0
        case .overlay, .frameOnly:
            return 0
        }
    }

    /// 充电图标在电池外占用的宽度（含间距）；overlay / frameOnly / none 为 0
    private static func chargingIconReserveWidth(resolved: ResolvedChargingIcon, height: CGFloat) -> CGFloat {
        guard resolved.style != .none else { return 0 }
        switch resolved.position {
        case .trailing, .leading, .replaceTerminal:
            let sz = chargingIconSize(style: resolved.style, tier: resolved.tier, height: height, isOverlay: false)
            return sz.width + chargingIconGap(resolved: resolved)
        case .overlay, .frameOnly:
            return 0
        }
    }

    /// 电池进度条总宽度，用于布局测量
    private static func batteryGlyphWidth(height: CGFloat, ctx: PowerContext) -> CGFloat {
        let body = round(height * 3.2)
        let resolved = resolveChargingIcon(ctx: ctx)
        let iconW = chargingIconReserveWidth(resolved: resolved, height: height)
        let hideTerminal = resolved.position == .replaceTerminal && resolved.style != .none
        let terminal = (Settings.shared.batteryShowTerminal && !hideTerminal) ? round(height * 0.28) + 1 : 0
        return body + terminal + iconW
    }

    /// 竖向闪电符号
    private static func drawBoltVertical(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x + w * 0.60, y: y + h))
        path.line(to: NSPoint(x: x + w * 0.02, y: y + h * 0.52))
        path.line(to: NSPoint(x: x + w * 0.43, y: y + h * 0.52))
        path.line(to: NSPoint(x: x + w * 0.28, y: y))
        path.line(to: NSPoint(x: x + w * 0.98, y: y + h * 0.56))
        path.line(to: NSPoint(x: x + w * 0.56, y: y + h * 0.56))
        path.close()
        color.setFill(); path.fill()
    }

    /// 横向闪电符号（旋转90°的闪电，左尖右宽）
    private static func drawBoltHorizontal(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: y + h * 0.42))
        path.line(to: NSPoint(x: x + w * 0.48, y: y + h * 0.90))
        path.line(to: NSPoint(x: x + w * 0.48, y: y + h * 0.56))
        path.line(to: NSPoint(x: x + w, y: y + h * 0.58))
        path.line(to: NSPoint(x: x + w * 0.52, y: y + h * 0.10))
        path.line(to: NSPoint(x: x + w * 0.52, y: y + h * 0.44))
        path.close()
        color.setFill(); path.fill()
    }

    /// 双闪电（快充风格）
    private static func drawDoubleBolt(in rect: NSRect, color: NSColor, animPhase: Int, animateFlow: Bool) {
        let gap = max(0.5, rect.width * 0.08)
        let eachW = (rect.width - gap) / 2
        let leftRect = NSRect(x: rect.minX, y: rect.minY, width: eachW, height: rect.height)
        let rightRect = NSRect(x: rect.minX + eachW + gap, y: rect.minY, width: eachW, height: rect.height)
        if animateFlow {
            let phase = animPhase % 2
            drawBoltVertical(in: leftRect, color: color.withAlphaComponent(phase == 0 ? 1.0 : 0.35))
            drawBoltVertical(in: rightRect, color: color.withAlphaComponent(phase == 1 ? 1.0 : 0.35))
        } else {
            drawBoltVertical(in: leftRect, color: color)
            drawBoltVertical(in: rightRect, color: color)
        }
    }

    /// 箭头能量流（按功率分级 1/2/3 个右尖括号，支持 flow 动效）
    private static func drawChevrons(in rect: NSRect, color: NSColor, tier: ChargingPowerTier, animPhase: Int, animateFlow: Bool) {
        let count: Int
        switch tier {
        case .low:    count = 1
        case .normal: count = 2
        case .high:   count = 3
        }
        let strokeW = max(1.0, min(1.6, rect.height * 0.22))
        let halfStroke = strokeW / 2
        let topY = rect.maxY - halfStroke
        let botY = rect.minY + halfStroke
        let midY = rect.midY
        let usableW = max(2, rect.width - strokeW)
        let stepX = count == 1 ? 0 : usableW / CGFloat(count)
        let tipW = count == 1 ? usableW : max(1.8, stepX * 0.85)
        let activeIdx = animateFlow ? (animPhase % count) : -1

        for i in 0..<count {
            let startX = rect.minX + halfStroke + CGFloat(i) * (count == 1 ? 0 : (usableW - tipW) / CGFloat(count - 1))
            let p = NSBezierPath()
            p.move(to: NSPoint(x: startX, y: topY))
            p.line(to: NSPoint(x: startX + tipW, y: midY))
            p.line(to: NSPoint(x: startX, y: botY))
            p.lineWidth = strokeW
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            let alpha: CGFloat = (animateFlow && count > 1) ? (i == activeIdx ? 1.0 : 0.32) : 1.0
            color.withAlphaComponent(alpha).setStroke()
            p.stroke()
        }
    }

    /// MagSafe 磁吸头（左侧扁平磁吸头 + 右侧短线缆）
    private static func drawMagSafe(in rect: NSRect, color: NSColor) {
        let w = rect.width; let h = rect.height
        let x = rect.minX; let y = rect.minY
        color.setFill()

        // 磁吸触点边（左细条）
        let lipW = max(1.0, w * 0.15)
        NSBezierPath(roundedRect: NSRect(x: x, y: y + h * 0.08, width: lipW, height: h * 0.84),
                     xRadius: max(0.5, lipW * 0.3), yRadius: max(0.5, lipW * 0.3)).fill()

        // 磁吸头主体（圆角矩形）
        let headX = x + lipW + max(0.5, w * 0.05)
        let headW = w * 0.45
        let headH = h * 0.72
        let headY = y + (h - headH) / 2
        let headRect = NSRect(x: headX, y: headY, width: headW, height: headH)
        NSBezierPath(roundedRect: headRect, xRadius: max(1, h * 0.14), yRadius: max(1, h * 0.14)).fill()

        // 磁吸指示小点（中间透明打孔）
        if headH >= 4 && headW >= 3 {
            let dotR = max(0.5, min(headW, headH) * 0.18)
            let dotRect = NSRect(x: headRect.midX - dotR, y: headRect.midY - dotR, width: dotR * 2, height: dotR * 2)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        // 右侧线缆短柄
        let cordX = headRect.maxX
        let cordW = max(1, x + w - cordX)
        let cordH = max(1.1, h * 0.24)
        let cordY = y + (h - cordH) / 2
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: cordX, y: cordY, width: cordW, height: cordH),
                     xRadius: cordH / 2, yRadius: cordH / 2).fill()
    }

    /// 极简加号 +
    private static func drawPlus(in rect: NSRect, color: NSColor) {
        let thickness = max(1.1, min(rect.width, rect.height) * 0.28)
        let hBar = NSRect(x: rect.minX, y: rect.midY - thickness / 2, width: rect.width, height: thickness)
        let vBar = NSRect(x: rect.midX - thickness / 2, y: rect.minY, width: thickness, height: rect.height)
        let r = thickness * 0.25
        color.setFill()
        NSBezierPath(roundedRect: hBar, xRadius: r, yRadius: r).fill()
        NSBezierPath(roundedRect: vBar, xRadius: r, yRadius: r).fill()
    }

    /// 实心圆点 ●
    private static func drawDot(in rect: NSRect, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    /// 圆环 ◎（高度较大时加中心小点）
    private static func drawRing(in rect: NSRect, color: NSColor) {
        let lineW = max(1.0, min(rect.width, rect.height) * 0.22)
        let insetRect = rect.insetBy(dx: lineW / 2, dy: lineW / 2)
        let p = NSBezierPath(ovalIn: insetRect)
        p.lineWidth = lineW
        color.setStroke()
        p.stroke()
        if min(rect.width, rect.height) >= 6.5 {
            let dotR = max(0.7, min(rect.width, rect.height) * 0.16)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - dotR, y: rect.midY - dotR, width: dotR * 2, height: dotR * 2)).fill()
        }
    }

    /// USB-C 胶囊接口（圆角外框 + 内部横芯）
    private static func drawUSBC(in rect: NSRect, color: NSColor) {
        let lineW = max(0.9, min(rect.height * 0.22, 1.3))
        let outer = rect.insetBy(dx: lineW / 2, dy: lineW / 2)
        let p = NSBezierPath(roundedRect: outer, xRadius: outer.height / 2, yRadius: outer.height / 2)
        p.lineWidth = lineW
        color.setStroke()
        p.stroke()

        // 内部横芯条
        let barW = max(1.5, outer.width * 0.56)
        let barH = max(0.9, lineW * 0.9)
        let bar = NSRect(x: rect.midX - barW / 2, y: rect.midY - barH / 2, width: barW, height: barH)
        color.setFill()
        NSBezierPath(roundedRect: bar, xRadius: barH / 2, yRadius: barH / 2).fill()
    }

    /// 插头图标（矩形主体 + 两根插脚）
    private static func drawPlugIcon(in rect: NSRect, color: NSColor) {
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
    private static func drawPlugFrontIcon(in rect: NSRect, color: NSColor) {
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
    private static func drawChargingIcon(
        style: ChargingIconStyle,
        tier: ChargingPowerTier,
        in rect: NSRect,
        color: NSColor,
        animPhase: Int = 0,
        animateFlow: Bool = false
    ) {
        let drawColor: NSColor
        if animateFlow && style != .chevrons && style != .doubleBolt {
            let alphas: [CGFloat] = [1.0, 0.72, 0.42, 0.72]
            drawColor = color.withAlphaComponent(alphas[animPhase % alphas.count])
        } else {
            drawColor = color
        }

        switch style {
        case .none:       break
        case .bolt:       drawBoltVertical(in: rect, color: drawColor)
        case .boltH:      drawBoltHorizontal(in: rect, color: drawColor)
        case .plug:       drawPlugIcon(in: rect, color: drawColor)
        case .plugFront:  drawPlugFrontIcon(in: rect, color: drawColor)
        case .chevrons:   drawChevrons(in: rect, color: color, tier: tier, animPhase: animPhase, animateFlow: animateFlow)
        case .magSafe:    drawMagSafe(in: rect, color: drawColor)
        case .plus:       drawPlus(in: rect, color: drawColor)
        case .doubleBolt: drawDoubleBolt(in: rect, color: color, animPhase: animPhase, animateFlow: animateFlow)
        case .dot:        drawDot(in: rect, color: drawColor)
        case .ring:       drawRing(in: rect, color: drawColor)
        case .usbc:       drawUSBC(in: rect, color: drawColor)
        }
    }

    /// 绘制一个电量比例填充的进度条。
    /// - color: 边框/充电图标颜色（模板前景色）
    /// - fillColor: 电量填充颜色（低电量红 / 低电量模式橙 / 充电绿 / 否则同 color）
    private static func drawBatteryGlyph(at origin: CGPoint, height: CGFloat, ctx: PowerContext, color: NSColor, fillColor: NSColor? = nil) {
        let settings = Settings.shared
        let fill = fillColor ?? color
        let resolved = resolveChargingIcon(ctx: ctx)
        let animateShimmer = ctx.charging && settings.chargingAnimationStyle == .shimmer
        let animateFlow = ctx.charging && settings.chargingAnimationStyle == .flow && !resolved.isIdlePlug
        let isFrameOnly = resolved.position == .frameOnly
        let lineWidth: CGFloat
        if isFrameOnly && ctx.charging {
            lineWidth = 1.5
        } else if isFrameOnly && ctx.adapterConnected {
            lineWidth = 1.25
        } else {
            lineWidth = 1.0
        }

        let slanted = settings.batteryEdgeStyle == .slanted
        let iconReserve = chargingIconReserveWidth(resolved: resolved, height: height)
        let fullBatteryWidth = batteryGlyphWidth(height: height, ctx: ctx) - iconReserve
        let bodyOriginX: CGFloat = (resolved.position == .leading && iconReserve > 0) ? (origin.x + iconReserve) : origin.x

        // 正极小方块尺寸（replaceTerminal 启用充电图标时让位）
        let hideTerminal = resolved.position == .replaceTerminal && resolved.style != .none
        let showTerminal = settings.batteryShowTerminal && !hideTerminal
        let terminalW = showTerminal ? round(height * 0.28) : 0
        let terminalH = round(height * 0.4)
        let radius: CGFloat = settings.batteryRoundedCorners ? max(1, round(height * 0.18)) : 0
        // 斜切量：仅内部进度条右边缘倾斜，外框保持矩形
        let slant: CGFloat = slanted ? max(2, round(height * 0.35)) : 0
        // 主体矩形宽度只扣除正极方块，外框不因斜切外扩
        let bodyWidth = fullBatteryWidth - (showTerminal ? terminalW + 1 : 0)

        let barRect = NSRect(
            x: bodyOriginX + lineWidth / 2,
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

        // 仅外框变化模式：充电时在上下中心加极简能量刻度
        if isFrameOnly && ctx.charging {
            let tickW = max(3, round(barRect.width * 0.32))
            let tickH = max(0.8, 1.0)
            let tickX = barRect.midX - tickW / 2
            color.setFill()
            NSBezierPath(rect: NSRect(x: tickX, y: origin.y, width: tickW, height: tickH)).fill()
            NSBezierPath(rect: NSRect(x: tickX, y: origin.y + height - tickH, width: tickW, height: tickH)).fill()
        }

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
        let fillMaxW = max(0, barRect.width - inset * 2)
        let pct = CGFloat(min(max(ctx.percentage, 0), 100)) / 100
        let fillW = fillMaxW * pct
        if fillW > 0.5 {
            let fillPath: NSBezierPath
            if slant > 0 {
                // 斜切填充：右边缘保持固定倾斜量，仅在接近满电时裁剪以防越过外框内边缘
                let x0 = barRect.minX + inset
                let yb = barRect.minY + inset
                let yt = barRect.maxY - inset
                let localSlant = min(slant, fillMaxW - fillW)
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x0, y: yb))
                p.line(to: NSPoint(x: x0 + fillW, y: yb))
                p.line(to: NSPoint(x: x0 + fillW + localSlant, y: yt))
                p.line(to: NSPoint(x: x0, y: yt))
                p.close()
                fillPath = p
            } else {
                let fillRect = NSRect(
                    x: barRect.minX + inset,
                    y: barRect.minY + inset,
                    width: fillW,
                    height: max(0.5, barRect.height - inset * 2)
                )
                let fillRadius = radius > 0 ? max(0, radius - inset) : 0
                fillPath = fillRadius > 0
                    ? NSBezierPath(roundedRect: fillRect, xRadius: fillRadius, yRadius: fillRadius)
                    : NSBezierPath(rect: fillRect)
            }
            fill.setFill()
            fillPath.fill()

            // 流光扫过动效（用半透明 destinationOut 形成适配深浅模式的透光高光带）
            if animateShimmer {
                let phase = CGFloat(ctx.chargingAnimPhase % 6) / 5.0
                let bandW = max(2.0, barRect.width * 0.24)
                let sweepStart = barRect.minX - bandW
                let sweepSpan = fillW + bandW * 2
                let bx = sweepStart + sweepSpan * phase
                let skew = max(1.0, barRect.height * 0.35)
                let band = NSBezierPath()
                band.move(to: NSPoint(x: bx, y: barRect.minY))
                band.line(to: NSPoint(x: bx + bandW, y: barRect.minY))
                band.line(to: NSPoint(x: bx + bandW + skew, y: barRect.maxY))
                band.line(to: NSPoint(x: bx + skew, y: barRect.maxY))
                band.close()

                NSGraphicsContext.saveGraphicsState()
                fillPath.addClip()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.withAlphaComponent(0.38).setFill()
                band.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        // 绘制充电图标
        guard resolved.style != .none else { return }
        let isOverlay = resolved.position == .overlay
        let iconSize = chargingIconSize(style: resolved.style, tier: resolved.tier, height: height, isOverlay: isOverlay)

        switch resolved.position {
        case .trailing:
            let iconRect = NSRect(
                x: bodyOriginX + fullBatteryWidth + chargingIconGap(resolved: resolved),
                y: origin.y + (height - iconSize.height) / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            drawChargingIcon(style: resolved.style, tier: resolved.tier, in: iconRect, color: color, animPhase: ctx.chargingAnimPhase, animateFlow: animateFlow)

        case .leading:
            let iconRect = NSRect(
                x: origin.x,
                y: origin.y + (height - iconSize.height) / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            drawChargingIcon(style: resolved.style, tier: resolved.tier, in: iconRect, color: color, animPhase: ctx.chargingAnimPhase, animateFlow: animateFlow)

        case .replaceTerminal:
            let iconRect = NSRect(
                x: barRect.maxX + 1,
                y: origin.y + (height - iconSize.height) / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            drawChargingIcon(style: resolved.style, tier: resolved.tier, in: iconRect, color: color, animPhase: ctx.chargingAnimPhase, animateFlow: animateFlow)

        case .overlay:
            let iconRect = NSRect(
                x: barRect.midX - iconSize.width / 2,
                y: barRect.midY - iconSize.height / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            // macOS 风格透明描边光环：先在四周打出一圈细透明缝，再绘制实心图标，任何电量百分比下都清晰
            let haloOffsets: [NSPoint] = [
                NSPoint(x: -0.6, y: 0), NSPoint(x: 0.6, y: 0),
                NSPoint(x: 0, y: -0.6), NSPoint(x: 0, y: 0.6),
                NSPoint(x: 0, y: 0)
            ]
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            for offset in haloOffsets {
                drawChargingIcon(
                    style: resolved.style,
                    tier: resolved.tier,
                    in: iconRect.offsetBy(dx: offset.x, dy: offset.y),
                    color: .black,
                    animPhase: ctx.chargingAnimPhase,
                    animateFlow: false
                )
            }
            NSGraphicsContext.restoreGraphicsState()
            drawChargingIcon(style: resolved.style, tier: resolved.tier, in: iconRect, color: color, animPhase: ctx.chargingAnimPhase, animateFlow: animateFlow)

        case .frameOnly:
            break
        }
    }

    /// 根据电量、充电、低电量模式计算电池填充颜色；返回 nil 表示用模板前景色。
    private static func batteryFillColor(ctx: PowerContext) -> NSColor? {
        let settings = Settings.shared
        if ctx.lowPowerMode {
            return .systemOrange   // 低电量模式：橙色（与 macOS 一致）
        }
        if settings.batteryColorWhenLow && !ctx.charging && ctx.percentage <= 20 {
            return .systemRed      // 电量低：红色（与 macOS 一致）
        }
        if settings.batteryColorWhenCharging && ctx.charging {
            return .systemGreen    // 充电中：绿色
        }
        return nil
    }

    /// 返回图像与是否为模板图（着色电池时为 false）
    static func renderPower(ctx: PowerContext, menuBarHeight: CGFloat) -> (image: NSImage, isTemplate: Bool) {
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
        if settings.powerMetric != .battery || ctx.watts < 0.05 {
            symbol = ""
        } else {
            symbol = ctx.charging ? "+" : "-"
        }
        let pd = max(0, min(settings.powerDecimals, 3))
        var number = formatNumber(ctx.watts, decimals: settings.powerDecimals, intDigits: settings.powerIntDigits)
        // 优化：0 位小数 + ≥2 位整数时，若功率不为 0 但四舍五入显示为 0，改用 "<1" 表示微小功率
        if settings.powerDecimals == 0, settings.powerIntDigits >= 2,
           ctx.watts > 0, ctx.watts.rounded() == 0 {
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
            numTemplate = ctx.watts >= 100 ? "888" : "88"
        }
        let fixedNumW = ((settings.powerDecimals < 0 || pd == 0 ? numTemplate : numTemplate + "." + String(repeating: "8", count: pd)) as NSString).size(withAttributes: attrs).width

        let line1 = SpeedLine(symbol: symbol, number: number, unit: unit)
        let m = measureSpeedLine(line1, attrs: attrs, unitAttrs: unitAttrs)
        let numColW = max(m.numW, fixedNumW)
        let hasSymbol = m.symW > 0
        let line1W = (hasSymbol ? m.symW + symGap : 0) + numColW + unitGap + m.unitW

        // 第二行：电池图标 或 百分比数字（二选一）
        let showBattery = settings.powerPercentStyle == .batteryIcon
        let pctNum = formatNumber(Double(min(max(ctx.percentage, 0), 100)), decimals: settings.powerDecimals, intDigits: settings.powerIntDigits)
        let pctUnit = "%"
        let sNum = (pctNum as NSString).size(withAttributes: attrs)
        let pctNumW = sNum.width
        let pctUnitW = (pctUnit as NSString).size(withAttributes: unitAttrs).width
        let batteryH = max(5, round(sNum.height * 0.62))
        let batteryW = batteryGlyphWidth(height: batteryH, ctx: ctx)
        let line2W = showBattery ? batteryW : (pctNumW + pctUnitW)

        // 电池填充颜色：低电量红 / 低电量模式橙 / 充电绿。着色时整张图非模板绘制。
        let fillColor = showBattery ? batteryFillColor(ctx: ctx) : nil
        let isTemplate = (fillColor == nil)

        if settings.powerLayoutStyle == .vertical {
            let width = max(line1W, line2W)
            let totalTextHeight = powerLineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            let image = makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: isTemplate) {
                // 第一行左对齐绘制（数字用固定列宽，右对齐进列以保持单位 W 位置稳定）
                drawSpeedLine(line1, at: topPadding + powerLineHeight, symColW: m.symW, numColW: numColW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
                // 第二行左对齐：电池图标或百分比
                if showBattery {
                    let batteryY = topPadding + (powerLineHeight - batteryH) / 2
                    drawBatteryGlyph(at: NSPoint(x: 0, y: batteryY), height: batteryH, ctx: ctx, color: color, fillColor: fillColor)
                } else {
                    (pctNum as NSString).draw(at: NSPoint(x: 0, y: topPadding), withAttributes: attrs)
                    (pctUnit as NSString).draw(at: NSPoint(x: pctNumW, y: topPadding + unitYAdj), withAttributes: unitAttrs)
                }
            }
            return (image, isTemplate)
        } else {
            let sectionGap: CGFloat = 6
            let totalWidth = line1W + sectionGap + line2W
            let textHeight = ("X" as NSString).size(withAttributes: attrs).height
            let yOffset = (menuBarHeight - textHeight) / 2
            let image = makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: isTemplate) {
                drawSpeedLine(line1, at: yOffset, symColW: m.symW, numColW: numColW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
                let x = line1W + sectionGap
                if showBattery {
                    let batteryY = yOffset + (textHeight - batteryH) / 2
                    drawBatteryGlyph(at: NSPoint(x: x, y: batteryY), height: batteryH, ctx: ctx, color: color, fillColor: fillColor)
                } else {
                    (pctNum as NSString).draw(at: NSPoint(x: x, y: yOffset), withAttributes: attrs)
                    (pctUnit as NSString).draw(at: NSPoint(x: x + pctNumW, y: yOffset + unitYAdj), withAttributes: unitAttrs)
                }
            }
            return (image, isTemplate)
        }
    }

    // MARK: - Clock

    /// text 为已完成格式化的时钟文本（可含换行符分隔的两行）
    static func renderClock(text: String, menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let font = settings.resolvedClockFont
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.controlTextColor,
        ]
        let lines = text.components(separatedBy: "\n")

        if lines.count >= 2 {
            let lineHeight = settings.clockFontSize + 2
            let widths = lines.map { ($0 as NSString).size(withAttributes: attrs).width }
            let width = widths.max() ?? 0
            let totalTextHeight = lineHeight * 2
            let topPadding = (menuBarHeight - totalTextHeight) / 2
            return makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: true) {
                // 居中对齐两行
                (lines[0] as NSString).draw(at: NSPoint(x: (width - widths[0]) / 2, y: topPadding + lineHeight), withAttributes: attrs)
                (lines[1] as NSString).draw(at: NSPoint(x: (width - widths[1]) / 2, y: topPadding), withAttributes: attrs)
            }
        } else {
            let size = (text as NSString).size(withAttributes: attrs)
            let yOffset = (menuBarHeight - size.height) / 2
            return makeBitmapImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), isTemplate: true) {
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
            }
        }
    }

    // MARK: - Wi-Fi

    /// 绘制 Wi-Fi 扇形信号图标（0...4 格），template 风格。
    /// - `.off`：全灰显 + 斜杠
    /// - `.disconnected`：全灰显、无点亮格（避免误显为一格信号）
    /// - `.connecting`：按动画相位脉冲点亮 1→4 格
    /// - `.warning`：绘制当前信号格（已关联时）或灰显（未关联时）+ 右侧感叹号角标
    /// - `.connected`：按 bars（0...4）点亮对应格数
    private static func drawWiFiGlyph(at origin: CGPoint, size: CGFloat, bars: Int, state: WiFiConnectionState, connected: Bool, connectingPhase: Int, color: NSColor) {
        let poweredOn = (state != .off)
        let effectiveBars: Int
        let activeForBars: Bool
        switch state {
        case .off, .disconnected:
            effectiveBars = 0
            activeForBars = false
        case .connecting:
            effectiveBars = (abs(connectingPhase) % 4) + 1
            activeForBars = true
        case .connected:
            effectiveBars = bars
            activeForBars = connected
        case .warning:
            effectiveBars = connected ? bars : 0
            activeForBars = connected
        }

        let style = Settings.shared.wifiIconStyle
        switch style {
        case .filledFan:
            drawWiFiFilledFan(at: origin, size: size, bars: effectiveBars, poweredOn: poweredOn, connected: activeForBars, color: color)
        case .cornerDot:
            drawWiFiCornerDot(at: origin, size: size, bars: effectiveBars, poweredOn: poweredOn, connected: activeForBars, color: color)
        case .arcs:
            let arcCount = 3
            let center = NSPoint(x: origin.x + size / 2, y: origin.y + size * 0.16)
            let dotRadius = max(1.0, size * 0.09)

            // 中心点：仅已连接（或连接中动画）且 effectiveBars >= 1 时点亮，未连接或关机时与外圈同灰显
            let dotLit = poweredOn && activeForBars && effectiveBars >= 1
            (dotLit ? color : color.withAlphaComponent(0.28)).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - dotRadius, y: center.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)).fill()

            // 三段圆弧，bars>=2/3/4 对应点亮外圈
            for i in 0..<arcCount {
                let radius = size * (0.28 + 0.22 * CGFloat(i))
                let path = NSBezierPath()
                path.appendArc(withCenter: center, radius: radius, startAngle: 45, endAngle: 135)
                path.lineWidth = max(1.0, size * 0.08)
                // 点亮阈值：i=0→bars>=2, i=1→bars>=3, i=2→bars>=4
                let lit = poweredOn && activeForBars && effectiveBars >= (i + 2)
                (lit ? color : color.withAlphaComponent(0.28)).setStroke()
                path.stroke()
            }
        }

        switch state {
        case .off:
            drawWiFiSlash(at: origin, size: size, color: color)
        case .warning:
            drawWiFiWarningBadge(at: origin, size: size, style: style, color: color)
        case .disconnected, .connecting, .connected:
            break
        }
    }

    /// Wi-Fi 关闭时的斜杠标识，用于区分「已关闭」与「已开启但未连接」
    private static func drawWiFiSlash(at origin: CGPoint, size: CGFloat, color: NSColor) {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: origin.x + size * 0.14, y: origin.y + size * 0.86))
        slash.line(to: NSPoint(x: origin.x + size * 0.86, y: origin.y + size * 0.14))
        slash.lineWidth = max(1.1, size * 0.09)
        slash.lineCapStyle = .round
        color.withAlphaComponent(0.8).setStroke()
        slash.stroke()
    }

    /// Wi-Fi 异常状态时的「！」角标（避开弧线与扇形区域，保持 template 清晰可读）
    private static func drawWiFiWarningBadge(at origin: CGPoint, size: CGFloat, style: WiFiIconStyle, color: NSColor) {
        let x: CGFloat
        let dotY: CGFloat
        let stemBottomY: CGFloat
        let stemTopY: CGFloat

        switch style {
        case .cornerDot:
            // 左下角 90° 弧形外侧的右上角空白区
            x = origin.x + size * 0.86
            dotY = origin.y + size * 0.62
            stemBottomY = origin.y + size * 0.77
            stemTopY = origin.y + size * 0.94
        case .arcs, .filledFan:
            // 居中扇形右下角空白区
            x = origin.x + size * 0.84
            dotY = origin.y + size * 0.14
            stemBottomY = origin.y + size * 0.30
            stemTopY = origin.y + size * 0.56
        }

        let dotR = max(0.75, size * 0.065)
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: x - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2)).fill()

        let stem = NSBezierPath()
        stem.move(to: NSPoint(x: x, y: stemBottomY))
        stem.line(to: NSPoint(x: x, y: stemTopY))
        stem.lineWidth = max(1.2, size * 0.10)
        stem.lineCapStyle = .round
        color.setStroke()
        stem.stroke()
    }

    /// 实心扇形 Wi-Fi 图标（系统/WP 风格）：整块填充的扇形，按信号强弱决定填充部分
    private static func drawWiFiFilledFan(at origin: CGPoint, size: CGFloat, bars: Int, poweredOn: Bool, connected: Bool, color: NSColor) {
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
        (poweredOn ? color.withAlphaComponent(0.28) : color.withAlphaComponent(0.20)).setFill()
        wedge(radius: outerR).fill()

        guard poweredOn && connected && bars > 0 else { return }
        // 点亮：按格数比例填充内部扇形（bars 0...4）
        let ratio = CGFloat(min(max(bars, 0), 4)) / 4.0
        color.setFill()
        wedge(radius: outerR * ratio).fill()
    }

    /// Windows 风格 Wi-Fi 图标：圆点在左下角，扇形圆弧向右上方展开（完整 90°，含描边不超出 size 方框）
    private static func drawWiFiCornerDot(at origin: CGPoint, size: CGFloat, bars: Int, poweredOn: Bool, connected: Bool, color: NSColor) {
        let lineWidth = max(1.0, size * 0.08)
        // 顶点（圆弧圆心）锚定在真实左下角，仅留半个描边宽的余量，避免圆点被画布边界裁切
        let inset = lineWidth / 2
        let apex = NSPoint(x: origin.x + inset, y: origin.y + inset)
        // 外弧半径最大化：最外圈描边外缘恰好落在方框右/上内边缘，消除右侧空白
        let outerR = size - lineWidth

        // 左下角实心 1/4 圆（与弧形同心，0°→90°）；仅已连接且 bars >= 1 时点亮
        let dotRadius = max(1.5, outerR * 0.2)
        let dotLit = poweredOn && connected && bars >= 1
        (dotLit ? color : color.withAlphaComponent(0.28)).setFill()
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
            let lit = poweredOn && connected && bars >= (i + 2)
            (lit ? color : color.withAlphaComponent(0.28)).setStroke()
            path.stroke()
        }
    }

    static func renderWiFi(ctx: WiFiContext, menuBarHeight: CGFloat) -> NSImage {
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
        let sample = ctx.sample
        let connected = sample?.isConnected ?? false
        let state = sample?.state ?? .off
        let bars = sample?.signalBars ?? 0

        // 文本值：分成数字与单位两部分（单位可用独立字体/字号）
        var numText: String
        var unitText: String = ""
        if settings.wifiSignalStyle == .hidden {
            numText = ""
        } else {
            switch state {
            case .off:
                numText = "off"
            case .disconnected:
                numText = "--"
            case .connecting:
                numText = "..."
            case .warning:
                numText = "err"
            case .connected:
                switch settings.wifiSignalStyle {
                case .bars: numText = "\(bars)/4"
                case .percent: numText = formatNumber(Double(sample?.signalPercent ?? 0), decimals: settings.wifiDecimals, intDigits: settings.wifiIntDigits); unitText = "%"
                case .dBm: numText = formatNumber(Double(sample?.rssi ?? 0), decimals: settings.wifiDecimals, intDigits: settings.wifiIntDigits); unitText = "dBm"
                case .hidden: numText = ""
                }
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
            return makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: true) {
                drawWiFiGlyph(at: NSPoint(x: (width - iconSize) / 2, y: topPadding + valHeight), size: iconSize, bars: bars, state: state, connected: connected, connectingPhase: ctx.connectingPhase, color: color)
                drawValue(atX: (width - valWidth) / 2, y: topPadding)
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
            return makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: true) {
                if showIcon {
                    drawWiFiGlyph(at: NSPoint(x: 0, y: iconY), size: iconSize, bars: bars, state: state, connected: connected, connectingPhase: ctx.connectingPhase, color: color)
                }
                drawValue(atX: iconW + gap, y: yOffset)
            }
        }
    }

    // MARK: - Volume

    private struct ResolvedVolumeSymbol {
        let image: NSImage
        let needsOverlaySlash: Bool
        let alpha: CGFloat
        let isSpeakerSlot: Bool
        let speakerSlotSize: NSSize
    }

    private static func firstAvailableSymbol(_ candidates: [String], variableValue: Double? = nil, config: NSImage.SymbolConfiguration) -> NSImage? {
        for name in candidates {
            let base: NSImage?
            if let v = variableValue {
                base = NSImage(systemSymbolName: name, variableValue: v, accessibilityDescription: nil)
            } else {
                base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            }
            if let img = base?.withSymbolConfiguration(config) {
                return img
            }
        }
        return nil
    }

    /// 供菜单标题等处复用的设备图标 SF Symbol 名称
    static func volumeSymbolName(for kind: OutputDeviceKind, muted: Bool = false, isPresent: Bool = true) -> String {
        guard isPresent else { return "speaker.slash.fill" }
        if kind.isSpeakerGlyph && muted { return "speaker.slash.fill" }
        for name in kind.symbolCandidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        return "speaker.wave.2.fill"
    }

    private static func volumeWaveVariableValue(for level: Double) -> Double {
        if level <= 0.0001 { return 0.0 }
        if level <= 0.33 { return 0.33 }
        if level <= 0.66 { return 0.66 }
        return 1.0
    }

    private static func resolveVolumeSymbol(kind: OutputDeviceKind, level: Double, muted: Bool, hasVolumeControl: Bool, isPresent: Bool, pointSize: CGFloat, weight: NSFont.Weight = .medium) -> ResolvedVolumeSymbol? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let refSpeaker = firstAvailableSymbol(["speaker.wave.3.fill", "speaker.wave.2.fill"], config: config)
        let refSize = refSpeaker?.size ?? NSSize(width: ceil(pointSize * 1.6), height: ceil(pointSize * 1.15))

        if !isPresent {
            guard let img = firstAvailableSymbol(["speaker.slash.fill", "speaker.slash"], config: config) else { return nil }
            return ResolvedVolumeSymbol(image: img, needsOverlaySlash: false, alpha: 0.4, isSpeakerSlot: true, speakerSlotSize: refSize)
        }

        if kind.isSpeakerGlyph {
            if muted {
                guard let img = firstAvailableSymbol(["speaker.slash.fill", "speaker.slash"], config: config) else { return nil }
                return ResolvedVolumeSymbol(image: img, needsOverlaySlash: false, alpha: 1.0, isSpeakerSlot: true, speakerSlotSize: refSize)
            }
            if !hasVolumeControl {
                guard let img = firstAvailableSymbol(["speaker.wave.2.fill", "speaker.fill"], config: config) else { return nil }
                return ResolvedVolumeSymbol(image: img, needsOverlaySlash: false, alpha: 1.0, isSpeakerSlot: true, speakerSlotSize: refSize)
            }
            let vv = volumeWaveVariableValue(for: level)
            guard let img = firstAvailableSymbol(["speaker.wave.3.fill", "speaker.wave.2.fill"], variableValue: vv, config: config) else { return nil }
            return ResolvedVolumeSymbol(image: img, needsOverlaySlash: false, alpha: 1.0, isSpeakerSlot: true, speakerSlotSize: refSize)
        }

        // 具体硬件设备图标（AirPods / 耳机 / HomePod / 显示器 / AirPlay 等）
        guard let img = firstAvailableSymbol(kind.symbolCandidates + ["headphones", "speaker.wave.2.fill"], config: config) else { return nil }
        return ResolvedVolumeSymbol(
            image: img,
            needsOverlaySlash: muted,
            alpha: muted ? 0.65 : 1.0,
            isSpeakerSlot: false,
            speakerSlotSize: img.size
        )
    }

    /// 带透明镂空边的斜杠（从左上到右下），适配深浅色菜单栏的 template 图标。
    private static func drawKnockoutSlash(in rect: NSRect, color: NSColor) {
        let insetX = rect.width * 0.14
        let insetY = rect.height * 0.12
        let start = NSPoint(x: rect.minX + insetX, y: rect.maxY - insetY)
        let end = NSPoint(x: rect.maxX - insetX, y: rect.minY + insetY)

        let lineWidth = max(1.0, min(rect.width, rect.height) * 0.08)
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineCapStyle = .round

        if let cgCtx = NSGraphicsContext.current?.cgContext {
            cgCtx.saveGState()
            cgCtx.setBlendMode(.clear)
            path.lineWidth = lineWidth + max(1.2, lineWidth * 1.15)
            path.stroke()
            cgCtx.restoreGState()
        }

        color.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }

    /// 将模板 SF Symbol 按当前外观的 `color` 直接着色绘制到上下文，避免在非模板合成图（如深色模式 + 彩色封面/进度条）中退化为纯黑不可见。
    private static func drawTintedSymbol(_ image: NSImage, in rect: NSRect, color: NSColor, alpha: CGFloat) {
        if let cgCtx = NSGraphicsContext.current?.cgContext {
            cgCtx.saveGState()
            cgCtx.beginTransparencyLayer(in: rect.insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
            cgCtx.setBlendMode(.sourceIn)
            cgCtx.setFillColor(color.cgColor)
            cgCtx.fill(rect.insetBy(dx: -1, dy: -1))
            cgCtx.endTransparencyLayer()
            cgCtx.restoreGState()
        } else {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
        }
    }

    /// 供下拉菜单使用的设备类型状态图标（template 位图）。
    static func volumeMenuIcon(for kind: OutputDeviceKind, level: Double = 0.7, muted: Bool = false, hasVolumeControl: Bool = true, isPresent: Bool = true, pointSize: CGFloat = 13) -> NSImage? {
        guard let resolved = resolveVolumeSymbol(
            kind: kind,
            level: level,
            muted: muted,
            hasVolumeControl: hasVolumeControl,
            isPresent: isPresent,
            pointSize: pointSize,
            weight: .medium
        ) else { return nil }

        let size = resolved.image.size
        return makeBitmapImage(size: size, isTemplate: true) {
            let rect = NSRect(origin: .zero, size: size)
            drawTintedSymbol(resolved.image, in: rect, color: .controlTextColor, alpha: resolved.alpha)
            if resolved.needsOverlaySlash {
                drawKnockoutSlash(in: rect, color: .controlTextColor)
            }
        }
    }

    private static func volumeGlyphMetrics(sample: VolumeSample?, iconSize: CGFloat) -> (symbol: ResolvedVolumeSymbol?, width: CGFloat, height: CGFloat) {
        let pointSize = max(6, (iconSize * 0.92 * 2).rounded() / 2)
        let isPresent = sample?.isPresent ?? false
        let kind = sample?.kind ?? .builtInSpeaker
        let level = sample?.volume ?? 0
        let muted = sample?.effectivelyMuted ?? false
        let hasVol = sample?.hasVolumeControl ?? false
        guard let resolved = resolveVolumeSymbol(
            kind: kind,
            level: level,
            muted: muted,
            hasVolumeControl: hasVol,
            isPresent: isPresent,
            pointSize: pointSize,
            weight: .medium
        ) else {
            return (nil, iconSize, iconSize)
        }
        let w = resolved.isSpeakerSlot ? resolved.speakerSlotSize.width : resolved.image.size.width
        let h = max(iconSize, resolved.image.size.height)
        return (resolved, ceil(w), h)
    }

    private static func drawVolumeGlyph(resolved: ResolvedVolumeSymbol, in slotRect: NSRect, color: NSColor, centerInSlot: Bool) {
        let imgSize = resolved.image.size
        let drawX: CGFloat
        if centerInSlot || !resolved.isSpeakerSlot {
            drawX = slotRect.minX + (slotRect.width - imgSize.width) / 2
        } else {
            // 喇叭模式横向布局：左对齐固定槽位，保证静音/调音量时喇叭主体位置不抖动
            drawX = slotRect.minX
        }
        let drawY = slotRect.minY + (slotRect.height - imgSize.height) / 2
        let drawRect = NSRect(x: drawX, y: drawY, width: imgSize.width, height: imgSize.height)

        drawTintedSymbol(resolved.image, in: drawRect, color: color, alpha: resolved.alpha)
        if resolved.needsOverlaySlash {
            drawKnockoutSlash(in: drawRect, color: color)
        }
    }

    static func renderVolume(ctx: VolumeContext, menuBarHeight: CGFloat) -> NSImage {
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
        let sample = ctx.sample
        let level = sample?.volume ?? 0
        let muted = sample?.effectivelyMuted ?? false
        let hasVol = sample?.hasVolumeControl ?? false

        var numText = ""
        var unitText = ""
        switch settings.volumeValueStyle {
        case .percent:
            if sample == nil || !hasVol {
                numText = "--"
                unitText = ""
            } else {
                numText = formatNumber(muted ? 0 : Double(sample?.volumePercent ?? 0), decimals: settings.volumeDecimals, intDigits: settings.volumeIntDigits)
                unitText = "%"
            }
        case .bar, .hidden: break
        }

        let showIcon = settings.volumeShowIcon
        let hasText = !numText.isEmpty
        // 图标大小 = 基准 * 用户缩放（不再因 Icon Only 自动放大）
        let baseIconSize = max(9, round(menuBarHeight * 0.62))
        let iconSize = max(6, round(baseIconSize * settings.volumeIconScale))
        let glyph = showIcon ? volumeGlyphMetrics(sample: sample, iconSize: iconSize) : (symbol: nil, width: 0, height: 0)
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
            let iconW = showIcon ? glyph.width : 0
            let totalWidth = iconW + gap + barW
            return makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: true) {
                if showIcon, let sym = glyph.symbol {
                    let slot = NSRect(x: 0, y: (menuBarHeight - glyph.height) / 2, width: glyph.width, height: glyph.height)
                    drawVolumeGlyph(resolved: sym, in: slot, color: color, centerInSlot: false)
                }
                let barY = (menuBarHeight - barH) / 2
                let track = NSBezierPath(roundedRect: NSRect(x: iconW + gap, y: barY, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2)
                color.withAlphaComponent(0.28).setFill(); track.fill()
                let fillW = barW * CGFloat((muted || !hasVol) ? 0 : level)
                if fillW > 0.5 {
                    let fill = NSBezierPath(roundedRect: NSRect(x: iconW + gap, y: barY, width: fillW, height: barH), xRadius: barH / 2, yRadius: barH / 2)
                    color.setFill(); fill.fill()
                }
            }
        }

        if settings.volumeLayoutStyle == .vertical && showIcon && hasText {
            let width = max(glyph.width, valWidth)
            let contentH = glyph.height + valHeight
            let topPadding = (menuBarHeight - contentH) / 2
            return makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: true) {
                if let sym = glyph.symbol {
                    let slot = NSRect(x: (width - glyph.width) / 2, y: topPadding + valHeight, width: glyph.width, height: glyph.height)
                    drawVolumeGlyph(resolved: sym, in: slot, color: color, centerInSlot: true)
                }
                drawValue(atX: (width - valWidth) / 2, y: topPadding)
            }
        } else {
            let gap: CGFloat = (showIcon && hasText) ? 3 : 0
            let iconW = showIcon ? glyph.width : 0
            let totalWidth = iconW + gap + valWidth
            return makeBitmapImage(size: NSSize(width: ceil(max(totalWidth, iconW)), height: menuBarHeight), isTemplate: true) {
                if showIcon, let sym = glyph.symbol {
                    let slot = NSRect(x: 0, y: (menuBarHeight - glyph.height) / 2, width: glyph.width, height: glyph.height)
                    drawVolumeGlyph(resolved: sym, in: slot, color: color, centerInSlot: false)
                }
                if hasText {
                    drawValue(atX: iconW + gap, y: (menuBarHeight - valHeight) / 2)
                }
            }
        }
    }

    // MARK: - Proxy

    /// 绘制代理模式图标（常规=菱形规则、全局=地球、TUN=隧道）
    private static func drawProxyModeGlyph(at origin: CGPoint, size: CGFloat, mode: String, color: NSColor) {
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

    static func renderProxy(ctx: ProxyContext, menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let speedImage = renderProxySpeed(ctx: ctx, menuBarHeight: menuBarHeight)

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
        let mode = ctx.status.connected ? ctx.status.mode : ""

        return makeBitmapImage(size: NSSize(width: ceil(totalW), height: menuBarHeight), isTemplate: true) {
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
        }
    }

    private static func renderProxySpeed(ctx: ProxyContext, menuBarHeight: CGFloat) -> NSImage {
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
        let connected = ctx.status.connected
        let up = ctx.status.traffic.up
        let down = ctx.status.traffic.down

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
                return makeBitmapImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), isTemplate: true) {
                    (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
                }
            }

            // 垂直模式下也是单行（总速度只有一行），垂直居中
            let width = (m.symW + symGap) + m.numW + unitGap + m.unitW
            let lh = settings.proxyFontSize + 2
            let yOffset = (menuBarHeight - lh) / 2
            return makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: true) {
                drawSpeedLine(totalLine, at: yOffset, symColW: m.symW, numColW: m.numW, unitColW: m.unitW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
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
            return makeBitmapImage(size: NSSize(width: ceil(size.width), height: menuBarHeight), isTemplate: true) {
                (text as NSString).draw(at: NSPoint(x: 0, y: yOffset), withAttributes: attrs)
            }
        }

        let width = (symColW + symGap) + numColW + unitGap + unitColW
        let totalTextHeight = lineHeight * 2
        let topPadding = (menuBarHeight - totalTextHeight) / 2
        return makeBitmapImage(size: NSSize(width: ceil(width), height: menuBarHeight), isTemplate: true) {
            drawSpeedLine(upLine, at: topPadding + lineHeight, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
            drawSpeedLine(downLine, at: topPadding, symColW: symColW, numColW: numColW, unitColW: unitColW, baseX: 0, attrs: attrs, unitAttrs: unitAttrs)
        }
    }

    // MARK: - IME

    static func renderIME(ctx: IMEContext, menuBarHeight: CGFloat) -> NSImage {
        let settings = Settings.shared
        let sample = ctx.sample
        let font = settings.resolvedIMEFont
        let color = NSColor.controlTextColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]

        // 系统图标样式：直接使用系统提供的输入源图标（与系统菜单栏一致）
        if settings.imeIconStyle == .system, let icon = ctx.systemIcon {
            let iconH = max(10, round(menuBarHeight * (0.62 + 0.02 * (settings.imeFontSize - 9))))
            let aspect = icon.size.width > 0 ? icon.size.width / max(1, icon.size.height) : 1
            let iconW = max(8, round(iconH * aspect))
            let imgW = max(iconW, round(iconH))
            return makeBitmapImage(size: NSSize(width: imgW, height: menuBarHeight), isTemplate: icon.isTemplate) {
                let rect = NSRect(x: (imgW - iconW) / 2, y: (menuBarHeight - iconH) / 2, width: iconW, height: iconH)
                icon.draw(in: rect)
            }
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
        return makeBitmapImage(size: NSSize(width: imgWidth, height: menuBarHeight), isTemplate: true) {
            (text as NSString).draw(at: NSPoint(x: xOffset, y: yOffset), withAttributes: attrs)
        }
    }

    // MARK: - Now Playing

    /// 封面缩略图最大边长（菜单栏空间有限）
    private static let nowPlayingArtworkSize = 18
    /// 顶部进度条高度
    private static let nowPlayingProgressHeight: CGFloat = 2

    private static func nowPlayingTruncate(_ text: String, font: NSFont, maxWidth: CGFloat) -> String {
        guard !text.isEmpty else { return text }
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        if (text as NSString).size(withAttributes: attrs).width <= maxWidth { return text }
        var result = text
        while result.count > 1 {
            result = String(result.dropLast())
            let candidate = result + "…"
            if (candidate as NSString).size(withAttributes: attrs).width <= maxWidth { return candidate }
        }
        return "…"
    }

    private static func drawNowPlayingArtwork(at origin: CGPoint, size: CGFloat, image: NSImage) {
        let rect = NSRect(x: origin.x, y: origin.y, width: size, height: size)
        let radius = max(3, size * 0.16)
        let clip = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        // 裁剪仅作用于封面自身，避免泄漏到歌名/进度条的绘制
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor.controlColor.setFill()
        clip.fill()
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 无封面时的默认封面图：圆角底 + 音符
    private static func drawNowPlayingPlaceholderArtwork(at origin: CGPoint, size: CGFloat, color: NSColor) {
        let rect = NSRect(x: origin.x, y: origin.y, width: size, height: size)
        let radius = max(3, size * 0.16)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.withAlphaComponent(0.18).setFill()
        path.fill()

        let glyph = "♪"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size * 0.62),
            .foregroundColor: color,
        ]
        let glyphSize = (glyph as NSString).size(withAttributes: attrs)
        (glyph as NSString).draw(
            at: NSPoint(x: origin.x + (size - glyphSize.width) / 2,
                        y: origin.y + (size - glyphSize.height) / 2),
            withAttributes: attrs
        )
    }

    /// 单行化菜单栏播放标题（处理 Chrome/抖音/B站等来源自带的换行符）：
    /// - 不长（合并后 ≤ 24 字符）：方案 1，换行替换为空格并合并成一行；
    /// - 很长（合并后 > 24 字符）：方案 2，仅保留首个非空行，避免话题标签拖长标题。
    static func normalizeNowPlayingTitle(_ raw: String) -> String {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else { return lines.first ?? "" }
        let joined = lines.joined(separator: " ")
        return joined.count <= 24 ? joined : lines[0]
    }

    /// 解析歌名栏实际显示文本：有非空歌词时优先显示歌词，否则回退显示歌名。
    static func resolvedNowPlayingText(sample: NowPlayingSample, lyric: String?) -> String {
        if let lyric = lyric {
            let normalized = normalizeNowPlayingTitle(lyric)
            if !normalized.isEmpty {
                return normalized
            }
        }
        return normalizeNowPlayingTitle(sample.title)
    }

    /// 判断当前曲目是否需要滚动（仅在开启滚动模式且实际显示文本超出宽度时才需要 30fps 驱动）
    static func nowPlayingNeedsScroll(sample: NowPlayingSample?, lyric: String? = nil) -> Bool {
        let settings = Settings.shared
        guard settings.nowPlayingOverflow == .scroll,
              let sample = sample, sample.isPlaying else { return false }
        let textRegionW = settings.nowPlayingTextWidth
        guard textRegionW > 0 else { return false }
        let title = resolvedNowPlayingText(sample: sample, lyric: lyric)
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: settings.resolvedNowPlayingFont]
        return (title as NSString).size(withAttributes: titleAttrs).width > textRegionW
    }

    /// 计算正在播放组件上栏歌名/歌词的布局度量（仅播放中返回非 nil）。
    static func nowPlayingTitleMetrics(ctx: NowPlayingContext, menuBarHeight: CGFloat) -> NowPlayingTitleMetrics? {
        guard let sample = ctx.sample, sample.isPlaying else { return nil }
        let settings = Settings.shared
        let font = settings.resolvedNowPlayingFont
        let textColor = NSColor.labelColor
        let title = resolvedNowPlayingText(sample: sample, lyric: ctx.lyric)

        let showProgress = settings.nowPlayingShowProgress
        let artSlotOn = settings.nowPlayingShowArtwork
        let hasArtwork = artSlotOn && sample.artwork != nil
        let artFallback = settings.nowPlayingArtworkFallback
        let showArtSlot = artSlotOn && (hasArtwork || artFallback == .placeholder)
        let artSize: CGFloat = showArtSlot ? CGFloat(nowPlayingArtworkSize) : 0
        let artGap: CGFloat = showArtSlot ? 3 : 0

        let textRegionW = settings.nowPlayingTextWidth
        let textX = artSize + artGap
        let totalWidth = textRegionW > 0 ? artSize + artGap + textRegionW : artSize + artGap

        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: min(9, max(6, font.pointSize - 2)), weight: .regular)
        let timeAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: textColor]
        let timeProbeH = ("0:00" as NSString).size(withAttributes: timeAttrs).height

        let leftMode: NowPlayingTimeMode = showProgress ? settings.nowPlayingLeftTime : .hidden
        let rightMode: NowPlayingTimeMode = showProgress ? settings.nowPlayingRightTime : .hidden
        let hasLeft = leftMode == .elapsed || (leftMode == .duration && sample.duration > 0) || (leftMode == .remaining && sample.duration > 0)
        let hasRight = rightMode == .elapsed || (rightMode == .duration && sample.duration > 0) || (rightMode == .remaining && sample.duration > 0)
        let timesVisible = hasLeft || hasRight

        let layout = settings.nowPlayingProgressLayout
        let timeGapToBar: CGFloat = 0.5
        let barBottomPad: CGFloat = 0.5
        let progressH: CGFloat = showProgress ? (layout == .above ? 1 : nowPlayingProgressHeight) : 0

        let rowH: CGFloat
        if !showProgress {
            rowH = 0
        } else if layout == .above && timesVisible {
            rowH = timeProbeH + timeGapToBar + progressH + barBottomPad
        } else if timesVisible {
            rowH = max(timeProbeH + 2, progressH + 1.5)
        } else {
            rowH = progressH + 1.5
        }

        let titleFont = font
        var titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: textColor]

        let scrollMode = settings.nowPlayingOverflow == .scroll
        let titleRawW = (title as NSString).size(withAttributes: titleAttrs).width
        let titleScroll = scrollMode && titleRawW > textRegionW && textRegionW > 0
        let drawnTitle: String = titleScroll ? title : nowPlayingTruncate(title, font: titleFont, maxWidth: textRegionW)
        let naturalTitleW = titleScroll ? titleRawW : (drawnTitle as NSString).size(withAttributes: titleAttrs).width

        if !titleScroll, settings.nowPlayingTextAlign == .justified, !drawnTitle.isEmpty, drawnTitle.count > 1, naturalTitleW < textRegionW {
            titleAttrs[.kern] = (textRegionW - naturalTitleW) / CGFloat(drawnTitle.count)
        }

        let titleLocalX: CGFloat
        if titleScroll {
            titleLocalX = 0
        } else {
            switch settings.nowPlayingTextAlign {
            case .center: titleLocalX = (textRegionW - naturalTitleW) / 2
            case .right: titleLocalX = textRegionW - naturalTitleW
            case .left, .justified: titleLocalX = 0
            }
        }

        let titleH = (drawnTitle as NSString).size(withAttributes: titleAttrs).height
        let pad: CGFloat = 1
        let titleY = settings.nowPlayingProgressPos == .bottom
            ? max(pad, menuBarHeight - titleH - pad)
            : max(rowH + pad, pad)

        let clipInset: CGFloat = 1.5
        let titleClipY: CGFloat = settings.nowPlayingProgressPos == .bottom ? max(0, rowH - clipInset) : 0
        let titleClipH: CGFloat = max(0, menuBarHeight - titleClipY - (settings.nowPlayingProgressPos == .top ? max(0, rowH - clipInset) : 0))

        let karaokeProgress: Double? = (ctx.lyric != nil && !drawnTitle.isEmpty)
            ? ctx.lyricProgress.map { min(max($0, 0), 1) }
            : nil
        let visualTitleW = (!titleScroll && settings.nowPlayingTextAlign == .justified && titleAttrs[.kern] != nil)
            ? textRegionW
            : naturalTitleW
        let wordSpans: [WordSpan]?
        let wordProgresses: [Double]?
        if karaokeProgress != nil, let words = ctx.lyricWords, !words.isEmpty,
           let spans = computeWordSpans(text: drawnTitle, words: words, attrs: titleAttrs, maxX: visualTitleW) {
            wordSpans = spans
            wordProgresses = words.map(\.progress)
        } else {
            wordSpans = nil
            wordProgresses = nil
        }

        return NowPlayingTitleMetrics(
            totalWidth: totalWidth,
            textX: textX,
            textRegionW: textRegionW,
            titleClipY: titleClipY,
            titleClipH: titleClipH,
            titleY: titleY,
            titleLocalY: titleY - titleClipY,
            titleLocalX: titleLocalX,
            drawnTitle: drawnTitle,
            titleAttrs: titleAttrs,
            naturalTitleW: naturalTitleW,
            visualTitleW: visualTitleW,
            titleScroll: titleScroll,
            karaokeProgress: karaokeProgress,
            wordSpans: wordSpans,
            wordProgresses: wordProgresses,
            scrollStartTime: ctx.scrollStartTime,
            freezeScroll: ctx.freezeScroll
        )
    }

    /// 渲染正在播放组件；返回图像与是否为模板图（含彩色封面或自定义进度条颜色时为 false）。
    static func renderNowPlaying(ctx: NowPlayingContext, menuBarHeight: CGFloat) -> (image: NSImage, isTemplate: Bool) {
        let settings = Settings.shared
        let font = settings.resolvedNowPlayingFont
        let textColor = NSColor.labelColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]

        // 未播放（占位模式）。关闭「无播放内容时隐藏」时组件常驻，用 ♪ 占位。
        guard let sample = ctx.sample, sample.isPlaying else {
            let glyph = "♪"
            let size = (glyph as NSString).size(withAttributes: attrs)
            let img = makeBitmapImage(size: NSSize(width: ceil(size.width + 2), height: menuBarHeight), isTemplate: true) {
                (glyph as NSString).draw(at: NSPoint(x: 1, y: (menuBarHeight - size.height) / 2), withAttributes: attrs)
            }
            return (img, true)
        }

        let title = resolvedNowPlayingText(sample: sample, lyric: ctx.lyric)

        // 封面槽位：有封面时占位；无封面时按设置显示默认图或收起该位置
        let showProgress = settings.nowPlayingShowProgress
        let artSlotOn = settings.nowPlayingShowArtwork
        let hasArtwork = artSlotOn && sample.artwork != nil
        let artFallback = settings.nowPlayingArtworkFallback
        let showArtSlot = artSlotOn && (hasArtwork || artFallback == .placeholder)
        let artSize: CGFloat = showArtSlot ? CGFloat(nowPlayingArtworkSize) : 0
        let artGap: CGFloat = showArtSlot ? 3 : 0

        // 歌名/进度条区域为固定宽度，组件总宽 = 封面槽 + 固定宽度，不再随歌名长短变化
        let textRegionW = settings.nowPlayingTextWidth
        let textX = artSize + artGap
        let totalWidth = textRegionW > 0 ? artSize + artGap + textRegionW : artSize + artGap

        // ---- 上下两栏布局：上栏歌名（单行），下栏进度条 + 可选的左右时间 ----
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: min(9, max(6, font.pointSize - 2)), weight: .regular)
        let timeAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: textColor]
        let timeProbeH = ("0:00" as NSString).size(withAttributes: timeAttrs).height

        // 两侧时间选项相同：播放时间 / 总时长 / 剩余时间 / 不显示
        let leftMode: NowPlayingTimeMode = showProgress ? settings.nowPlayingLeftTime : .hidden
        let rightMode: NowPlayingTimeMode = showProgress ? settings.nowPlayingRightTime : .hidden
        func timeText(_ mode: NowPlayingTimeMode) -> String {
            switch mode {
            case .elapsed: return formatNowPlayingTime(sample.extrapolatedElapsed())
            case .duration: return sample.duration > 0 ? formatNowPlayingTime(sample.duration) : ""
            case .remaining: return sample.duration > 0 ? "-" + formatNowPlayingTime(max(0, sample.duration - sample.extrapolatedElapsed())) : ""
            case .hidden: return ""
            }
        }
        let leftStr = timeText(leftMode)
        let rightStr = timeText(rightMode)
        let rightW = rightStr.isEmpty ? 0 : (rightStr as NSString).size(withAttributes: timeAttrs).width
        let timesVisible = !leftStr.isEmpty || !rightStr.isEmpty

        // 两种进度条布局：
        //   beside（老布局）：时间在进度条两侧同行，进度条标准 2px
        //   above（新布局）：时间在进度条上方，进度条细 1px、靠底
        let layout = settings.nowPlayingProgressLayout
        let timeGapToBar: CGFloat = 0.5
        let barBottomPad: CGFloat = 0.5
        let progressH: CGFloat = showProgress ? (layout == .above ? 1 : nowPlayingProgressHeight) : 0

        // 进度行高度：数字行(9px) + 间隙 + 进度条 + 底部留白 = 恰好 11px，一栏即 22/2
        let rowH: CGFloat
        if !showProgress {
            rowH = 0
        } else if layout == .above && timesVisible {
            rowH = timeProbeH + timeGapToBar + progressH + barBottomPad
        } else if timesVisible {
            rowH = max(timeProbeH + 2, progressH + 1.5)
        } else {
            rowH = progressH + 1.5
        }

        // 进度行固定在顶部或底部（非翻转坐标：y 向上延伸），歌名锚定在另一栏
        let rowY: CGFloat = settings.nowPlayingProgressPos == .top ? menuBarHeight - rowH : 0

        var barX = textX
        var barW = textRegionW
        var barY: CGFloat = 0
        var timeY: CGFloat = 0
        var rightX = textX + textRegionW - rightW
        if !showProgress {
            barX = 0; barW = 0
        } else if layout == .above {
            // 新布局：数字在上、进度条靠底、满宽
            barY = rowY + barBottomPad
            timeY = barY + progressH + timeGapToBar
        } else {
            // 老布局：时间与进度条同行，时间槽固定宽度避免进度条抖动
            barY = rowY + (rowH - progressH) / 2
            timeY = rowY + (rowH - timeProbeH) / 2
            let anchorTimeStr = formatNowPlayingTime(sample.duration > 0 ? sample.duration : sample.extrapolatedElapsed())
            let anchorW = (anchorTimeStr as NSString).size(withAttributes: timeAttrs).width
            let minusW = ("-" as NSString).size(withAttributes: timeAttrs).width
            let leftSlotW = leftStr.isEmpty ? 0 : anchorW
            let rightSlotW = rightStr.isEmpty ? 0 : (rightMode == .remaining ? anchorW + minusW : anchorW)
            let timeGap: CGFloat = 3
            if !leftStr.isEmpty {
                barX += leftSlotW + timeGap
                barW -= leftSlotW + timeGap
            }
            if !rightStr.isEmpty { barW -= rightSlotW + timeGap }
            barW = max(6, barW)
            rightX = textX + textRegionW - rightSlotW
        }

        // ---- 上栏：歌名单行，在进度行之上垂直居中 ----
        let titleFont = font
        var titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: textColor]

        let scrollMode = settings.nowPlayingOverflow == .scroll
        let titleRawW = (title as NSString).size(withAttributes: titleAttrs).width
        let titleScroll = scrollMode && titleRawW > textRegionW && textRegionW > 0
        let drawnTitle: String = titleScroll ? title : nowPlayingTruncate(title, font: titleFont, maxWidth: textRegionW)
        let naturalTitleW = titleScroll ? titleRawW : (drawnTitle as NSString).size(withAttributes: titleAttrs).width

        // 两端对齐：未截断时用字间距把文字拉伸到整个区域宽度（Cocoa 的 kern 加在每个字符之后）
        if !titleScroll, settings.nowPlayingTextAlign == .justified, !drawnTitle.isEmpty, drawnTitle.count > 1, naturalTitleW < textRegionW {
            titleAttrs[.kern] = (textRegionW - naturalTitleW) / CGFloat(drawnTitle.count)
        }

        func xFor(_ natural: CGFloat) -> CGFloat {
            switch settings.nowPlayingTextAlign {
            case .center: return textX + (textRegionW - natural) / 2
            case .right: return textX + textRegionW - natural
            case .left, .justified: return textX
            }
        }
        let titleX = titleScroll ? textX : xFor(naturalTitleW)

        let titleH = (drawnTitle as NSString).size(withAttributes: titleAttrs).height
        // 进度条在底部 → 歌名靠在上面；进度条在顶部 → 歌名靠在下面
        let pad: CGFloat = 1
        let titleY = settings.nowPlayingProgressPos == .bottom
            ? max(pad, menuBarHeight - titleH - pad)
            : max(rowH + pad, pad)

        let barColor: NSColor
        switch settings.nowPlayingProgressColor {
        case .accent: barColor = .controlAccentColor
        case .white: barColor = .white
        case .custom: barColor = NSColor(hex: settings.nowPlayingProgressCustomColor) ?? .controlAccentColor
        }
        let forceColor = showProgress && !ctx.omitProgress && settings.nowPlayingProgressColor != .accent

        let isTemplate = !hasArtwork && !forceColor
        let img = makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: isTemplate) {
            if hasArtwork, let art = sample.artwork {
                let artY = (menuBarHeight - artSize) / 2
                drawNowPlayingArtwork(at: NSPoint(x: 0, y: artY), size: artSize, image: art)
            } else if showArtSlot {
                let artY = (menuBarHeight - artSize) / 2
                drawNowPlayingPlaceholderArtwork(at: NSPoint(x: 0, y: artY), size: artSize, color: textColor)
            }

            // 上栏：歌名 / 歌词（omitTitle == true 时交由 NowPlayingMarqueeView CALayer 叠加绘制）
            if !ctx.omitTitle {
                let clipInset: CGFloat = 1.5
                let titleClipY: CGFloat = settings.nowPlayingProgressPos == .bottom ? max(0, rowH - clipInset) : 0
                let titleClipH: CGFloat = max(0, menuBarHeight - titleClipY - (settings.nowPlayingProgressPos == .top ? max(0, rowH - clipInset) : 0))
                let karaokeProgress: Double? = (ctx.lyric != nil && !drawnTitle.isEmpty)
                    ? ctx.lyricProgress.map { min(max($0, 0), 1) }
                    : nil
                let visualTitleW = (!titleScroll && settings.nowPlayingTextAlign == .justified && titleAttrs[.kern] != nil)
                    ? textRegionW
                    : naturalTitleW
                let wordHighlight: (ranges: [(start: CGFloat, end: CGFloat)], frontierX: CGFloat, isContiguousFromZero: Bool)?
                if karaokeProgress != nil, let words = ctx.lyricWords, !words.isEmpty,
                   let spans = computeWordSpans(text: drawnTitle, words: words, attrs: titleAttrs, maxX: visualTitleW) {
                    wordHighlight = computeWordHighlight(spans: spans, progresses: words.map(\.progress), maxX: visualTitleW)
                } else {
                    wordHighlight = nil
                }

                let drawX: CGFloat
                if titleScroll {
                    let gap: CGFloat = 24
                    let cycle = naturalTitleW + gap
                    let offset: CGFloat
                    if ctx.freezeScroll {
                        offset = 0
                    } else if let wh = wordHighlight {
                        offset = computeKaraokeScrollOffset(focusX: wh.frontierX, visualTitleW: visualTitleW, textRegionW: textRegionW)
                    } else if let p = karaokeProgress {
                        offset = computeKaraokeScrollOffset(focusX: visualTitleW * CGFloat(p), visualTitleW: visualTitleW, textRegionW: textRegionW)
                    } else if let start = ctx.scrollStartTime {
                        // 新歌词/歌名出现后短暂停留 0.6s，再从头开始滚动
                        let elapsed = max(0, CFAbsoluteTimeGetCurrent() - start - 0.6)
                        offset = (CGFloat(elapsed) * 18).truncatingRemainder(dividingBy: cycle)
                    } else {
                        offset = (CGFloat(CFAbsoluteTimeGetCurrent()) * 18).truncatingRemainder(dividingBy: cycle)
                    }
                    drawX = textX - offset
                } else {
                    drawX = titleX
                }

                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: textX, y: titleClipY, width: textRegionW, height: titleClipH)).addClip()
                if let p = karaokeProgress {
                    // 底层：未唱部分半透明（小字号笔画较细，0.5 保证可读性同时与 1.0 已唱部分拉开对比）
                    var dimAttrs = titleAttrs
                    dimAttrs[.foregroundColor] = NSColor.controlTextColor.withAlphaComponent(0.5)
                    (drawnTitle as NSString).draw(at: NSPoint(x: drawX, y: titleY), withAttributes: dimAttrs)

                    // 顶层：逐字多段裁剪或整行擦除裁剪为 100% 实色
                    if let wh = wordHighlight {
                        let clipPath = NSBezierPath()
                        for seg in wh.ranges where seg.end - seg.start > 0.5 {
                            clipPath.appendRect(NSRect(x: drawX + seg.start, y: titleClipY, width: seg.end - seg.start, height: titleClipH))
                        }
                        if !clipPath.isEmpty {
                            NSGraphicsContext.saveGraphicsState()
                            clipPath.addClip()
                            (drawnTitle as NSString).draw(at: NSPoint(x: drawX, y: titleY), withAttributes: titleAttrs)
                            NSGraphicsContext.restoreGraphicsState()
                        }
                    } else {
                        let litW = visualTitleW * CGFloat(p)
                        if litW > 0.5 {
                            NSGraphicsContext.saveGraphicsState()
                            NSBezierPath(rect: NSRect(x: drawX, y: titleClipY, width: litW, height: titleClipH)).addClip()
                            (drawnTitle as NSString).draw(at: NSPoint(x: drawX, y: titleY), withAttributes: titleAttrs)
                            NSGraphicsContext.restoreGraphicsState()
                        }
                    }
                } else {
                    (drawnTitle as NSString).draw(at: NSPoint(x: drawX, y: titleY), withAttributes: titleAttrs)
                }
                NSGraphicsContext.restoreGraphicsState()
            }

            // 进度行：时间数字 + 进度条（omitProgress == true 时交由 NowPlayingProgressView CALayer 叠加绘制）
            if !ctx.omitProgress {
                if !leftStr.isEmpty {
                    (leftStr as NSString).draw(at: NSPoint(x: textX, y: timeY), withAttributes: timeAttrs)
                }
                if !rightStr.isEmpty {
                    (rightStr as NSString).draw(at: NSPoint(x: rightX, y: timeY), withAttributes: timeAttrs)
                }
                if showProgress {
                    let progress = sample.extrapolatedProgress()
                    NSColor.controlTextColor.withAlphaComponent(0.3).setFill()
                    NSBezierPath(rect: NSRect(x: barX, y: barY, width: barW, height: progressH)).fill()
                    if progress > 0.01 {
                        barColor.setFill()
                        NSBezierPath(rect: NSRect(x: barX, y: barY, width: barW * CGFloat(progress), height: progressH)).fill()
                    }
                }
            }
        }
        return (img, isTemplate)
    }

    /// 计算正在播放组件下栏进度条与时间的布局度量（仅播放中且需要显示进度条或时间时返回非 nil）。
    static func nowPlayingProgressMetrics(ctx: NowPlayingContext, menuBarHeight: CGFloat) -> NowPlayingProgressMetrics? {
        guard let sample = ctx.sample, sample.isPlaying else { return nil }
        let settings = Settings.shared
        let showProgress = settings.nowPlayingShowProgress
        guard showProgress else { return nil }

        let font = settings.resolvedNowPlayingFont
        let textColor = NSColor.labelColor
        let artSlotOn = settings.nowPlayingShowArtwork
        let hasArtwork = artSlotOn && sample.artwork != nil
        let artFallback = settings.nowPlayingArtworkFallback
        let showArtSlot = artSlotOn && (hasArtwork || artFallback == .placeholder)
        let artSize: CGFloat = showArtSlot ? CGFloat(nowPlayingArtworkSize) : 0
        let artGap: CGFloat = showArtSlot ? 3 : 0
        let textRegionW = settings.nowPlayingTextWidth
        let textX = artSize + artGap

        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: min(9, max(6, font.pointSize - 2)), weight: .regular)
        let timeAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: textColor]
        let timeProbeH = ("0:00" as NSString).size(withAttributes: timeAttrs).height

        let leftMode: NowPlayingTimeMode = settings.nowPlayingLeftTime
        let rightMode: NowPlayingTimeMode = settings.nowPlayingRightTime
        let hasLeft = leftMode == .elapsed || (leftMode == .duration && sample.duration > 0) || (leftMode == .remaining && sample.duration > 0)
        let hasRight = rightMode == .elapsed || (rightMode == .duration && sample.duration > 0) || (rightMode == .remaining && sample.duration > 0)
        let timesVisible = hasLeft || hasRight

        let layout = settings.nowPlayingProgressLayout
        let timeGapToBar: CGFloat = 0.5
        let barBottomPad: CGFloat = 0.5
        let progressH: CGFloat = layout == .above ? 1 : nowPlayingProgressHeight

        let rowH: CGFloat
        if layout == .above && timesVisible {
            rowH = timeProbeH + timeGapToBar + progressH + barBottomPad
        } else if timesVisible {
            rowH = max(timeProbeH + 2, progressH + 1.5)
        } else {
            rowH = progressH + 1.5
        }
        let rowY: CGFloat = settings.nowPlayingProgressPos == .top ? menuBarHeight - rowH : 0

        var barX = textX
        var barW = textRegionW
        let barY: CGFloat
        let timeY: CGFloat
        var rightSlotX = textX + textRegionW
        if layout == .above {
            barY = rowY + barBottomPad
            timeY = barY + progressH + timeGapToBar
        } else {
            barY = rowY + (rowH - progressH) / 2
            timeY = rowY + (rowH - timeProbeH) / 2
            let anchorTimeStr = formatNowPlayingTime(sample.duration > 0 ? sample.duration : sample.extrapolatedElapsed())
            let anchorW = (anchorTimeStr as NSString).size(withAttributes: timeAttrs).width
            let minusW = ("-" as NSString).size(withAttributes: timeAttrs).width
            let leftSlotW = hasLeft ? anchorW : 0
            let rightSlotW = hasRight ? (rightMode == .remaining ? anchorW + minusW : anchorW) : 0
            let timeGap: CGFloat = 3
            if hasLeft {
                barX += leftSlotW + timeGap
                barW -= leftSlotW + timeGap
            }
            if hasRight { barW -= rightSlotW + timeGap }
            barW = max(6, barW)
            rightSlotX = textX + textRegionW - rightSlotW
        }

        return NowPlayingProgressMetrics(
            textX: textX,
            textRegionW: textRegionW,
            showProgress: showProgress,
            barX: barX,
            barY: barY,
            barW: barW,
            progressH: progressH,
            timeY: timeY,
            timeFont: timeFont,
            leftMode: leftMode,
            rightMode: rightMode,
            rightSlotX: rightSlotX,
            isAboveLayout: layout == .above,
            barColorMode: settings.nowPlayingProgressColor,
            barCustomColorHex: settings.nowPlayingProgressCustomColor
        )
    }

    // MARK: - Audio Visualizer

    private static func audioVisualizerColor(mode: AudioColorMode, bandIndex: Int, totalBands: Int) -> NSColor {
        switch mode {
        case .system:
            return .controlTextColor
        case .accent:
            return .controlAccentColor
        case .gradient:
            let progress = CGFloat(bandIndex) / CGFloat(max(1, totalBands - 1))
            let hue = (0.55 - progress * 0.55).truncatingRemainder(dividingBy: 1.0)
            let positiveHue = hue < 0 ? (hue + 1.0) : hue
            return NSColor(hue: positiveHue, saturation: 0.9, brightness: 0.95, alpha: 1.0)
        }
    }

    /// 音频频谱静态/逐帧渲染：系统单色模式输出模板图（支持非活动屏幕变暗），彩色/强调色模式保留彩色。
    static func renderAudioVisualizer(values: [Float], menuBarHeight: CGFloat) -> (image: NSImage, isTemplate: Bool) {
        let settings = Settings.shared
        let style = settings.audioVisualizerStyle
        let colorMode = settings.audioVisualizerColorMode
        let bandCount = settings.audioVisualizerBands
        let totalWidth = SpectrumView.actualWidth(for: settings.audioVisualizerWidth, style: style, bandCount: bandCount)
        let verticalPadding = SpectrumView.verticalPadding
        let maxHeight = max(4.0, menuBarHeight - verticalPadding * 2)
        let isTemplate = (colorMode == .system || (style == .waveform && colorMode == .gradient))

        let img = makeBitmapImage(size: NSSize(width: ceil(totalWidth), height: menuBarHeight), isTemplate: isTemplate) {
            switch style {
            case .spectrum, .mirror, .minimal:
                let effectiveBands = (style == .minimal) ? min(8, bandCount) : bandCount
                guard effectiveBands > 0 else { return }
                let spacing: CGFloat = (style == .minimal) ? 2.5 : 1.5
                let totalSpacing = CGFloat(effectiveBands - 1) * spacing
                let rawBarW = max(1.5, (totalWidth - totalSpacing) / CGFloat(effectiveBands))
                let barW = max(1.5, (rawBarW * 2).rounded() / 2.0)
                let radius: CGFloat = (barW >= 3.0) ? 1.0 : 0.5
                let minH: CGFloat = (style == .minimal) ? 1.5 : 1.0
                let step = (style == .minimal && !values.isEmpty) ? max(1, values.count / effectiveBands) : 1

                for i in 0..<effectiveBands {
                    let rawV: Float
                    if values.isEmpty {
                        rawV = 0
                    } else if style == .minimal {
                        rawV = values[min(values.count - 1, i * step)]
                    } else {
                        rawV = i < values.count ? values[i] : 0
                    }
                    let v = min(1.0, max(0.0, CGFloat(rawV)))
                    let h = max(minH, v * maxHeight)
                    let x = CGFloat(i) * (barW + spacing)
                    let y: CGFloat = (style == .mirror) ? (menuBarHeight - h) / 2.0 : verticalPadding
                    audioVisualizerColor(mode: colorMode, bandIndex: i, totalBands: effectiveBands).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: h),
                                 xRadius: radius, yRadius: radius).fill()
                }

            case .waveform:
                let path = NSBezierPath()
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                let centerY = menuBarHeight / 2.0
                let count = min(values.count, 24)
                if count > 1 {
                    let stepX = totalWidth / CGFloat(count - 1)
                    for i in 0..<count {
                        let x = CGFloat(i) * stepX
                        let v = min(1.0, max(0.0, CGFloat(values[i])))
                        let sign: CGFloat = (i % 2 == 0) ? 1.0 : -1.0
                        let y = centerY + sign * (v * (maxHeight / 2.0) * 0.9)
                        if i == 0 {
                            path.move(to: NSPoint(x: x, y: y))
                        } else {
                            path.line(to: NSPoint(x: x, y: y))
                        }
                    }
                } else {
                    path.move(to: NSPoint(x: 0, y: centerY))
                    path.line(to: NSPoint(x: totalWidth, y: centerY))
                }
                let strokeColor: NSColor = (colorMode == .accent) ? .controlAccentColor : .controlTextColor
                strokeColor.setStroke()
                path.stroke()
            }
        }
        return (img, isTemplate)
    }

    /// 把秒数格式化为 m:ss
    static func formatNowPlayingTime(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

