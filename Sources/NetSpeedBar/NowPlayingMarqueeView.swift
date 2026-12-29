import AppKit
import QuartzCore

/// 菜单栏 Now Playing 歌名 / 歌词 GPU CALayer 覆盖视图。
///
/// 职责：
/// - 文本/字体/对齐/尺寸/外观变化时，一次性将上栏文字光栅化为 Retina CGImage 存入 CALayer；
/// - 30fps 滚动与 20fps 卡拉 OK 擦除填充每帧仅更新 layer 坐标与 mask 宽度，
///   彻底绕开 `button.image = ...` 引发的 AppKit `_updateReplicants` 全栏快照与 XPC 同步风暴。
final class NowPlayingMarqueeView: NSView {

    private let dimLayer = CALayer()
    private let litLayer = CALayer()
    private let litMaskLayer = CALayer()
    private let litShapeMaskLayer = CAShapeLayer()

    private var cachedConfigKey: String = ""
    private var currentMetrics: ComponentRenderer.NowPlayingTitleMetrics?
    private var renderedImageWidth: CGFloat = 0
    private var lastBaseDrawX: CGFloat = 0
    private var lastKaraoke: Bool = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true

        dimLayer.anchorPoint = .zero
        litLayer.anchorPoint = .zero
        litMaskLayer.anchorPoint = .zero
        litMaskLayer.backgroundColor = NSColor.black.cgColor
        litShapeMaskLayer.fillColor = NSColor.black.cgColor
        litLayer.mask = litMaskLayer
        litLayer.isHidden = true

        layer?.addSublayer(dimLayer)
        layer?.addSublayer(litLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 点击穿透至底层的 NSStatusBarButton 以弹出下拉菜单
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let m = currentMetrics {
            rebuildBitmaps(metrics: m)
        }
    }

    /// 配置文本与布局度量；仅在文本/样式/尺寸/外观变化时重新光栅化位图。
    func configure(metrics: ComponentRenderer.NowPlayingTitleMetrics, isKaraoke: Bool) {
        let appearanceName = effectiveAppearance.name.rawValue
        let font = metrics.titleAttrs[.font] as? NSFont
        let kern = (metrics.titleAttrs[.kern] as? CGFloat) ?? 0
        let scale = ComponentRenderer.currentBackingScale
        let key = "\(metrics.drawnTitle)|\(font?.fontName ?? "")|\(font?.pointSize ?? 0)|\(kern)|\(metrics.textRegionW)|\(metrics.titleClipH)|\(metrics.titleLocalY)|\(metrics.titleScroll ? 1 : 0)|\(isKaraoke ? 1 : 0)|\(appearanceName)|\(scale)"

        currentMetrics = metrics
        lastKaraoke = isKaraoke

        if key != cachedConfigKey {
            cachedConfigKey = key
            rebuildBitmaps(metrics: metrics)
        }

        let offset = Self.computeScrollOffset(
            metrics: metrics,
            isKaraoke: isKaraoke,
            karaokeProgress: metrics.karaokeProgress,
            wordProgresses: metrics.wordProgresses
        )
        updateMotion(
            offset: offset,
            karaokeProgress: isKaraoke ? metrics.karaokeProgress : nil,
            wordProgresses: isKaraoke ? metrics.wordProgresses : nil
        )
    }

    /// 每帧高频更新：仅修改 layer 位置与遮罩（连续单段走 frame，多段非连续走 CAShapeLayer），零 CPU 光栅化。
    func updateMotion(offset: CGFloat, karaokeProgress: Double?, wordProgresses: [Double]? = nil) {
        guard let metrics = currentMetrics else { return }
        let drawX = metrics.titleScroll ? -offset : metrics.titleLocalX

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.position = CGPoint(x: drawX, y: 0)
        if lastKaraoke {
            if let spans = metrics.wordSpans, let progresses = wordProgresses, !spans.isEmpty {
                let wh = ComponentRenderer.computeWordHighlight(spans: spans, progresses: progresses, maxX: metrics.visualTitleW)
                if wh.ranges.isEmpty || wh.frontierX <= 0.5 {
                    litLayer.isHidden = true
                } else if wh.isContiguousFromZero {
                    if litLayer.mask !== litMaskLayer { litLayer.mask = litMaskLayer }
                    litLayer.isHidden = false
                    litLayer.position = CGPoint(x: drawX, y: 0)
                    litMaskLayer.frame = CGRect(x: 0, y: 0, width: wh.frontierX, height: metrics.titleClipH)
                } else {
                    if litLayer.mask !== litShapeMaskLayer { litLayer.mask = litShapeMaskLayer }
                    let path = CGMutablePath()
                    for seg in wh.ranges where seg.end - seg.start > 0.05 {
                        path.addRect(CGRect(x: seg.start, y: 0, width: seg.end - seg.start, height: metrics.titleClipH))
                    }
                    litShapeMaskLayer.path = path
                    litLayer.isHidden = false
                    litLayer.position = CGPoint(x: drawX, y: 0)
                }
            } else if let p = karaokeProgress {
                if litLayer.mask !== litMaskLayer { litLayer.mask = litMaskLayer }
                let clamped = min(max(p, 0), 1)
                let litW = metrics.visualTitleW * CGFloat(clamped)
                litLayer.isHidden = litW <= 0.5
                litLayer.position = CGPoint(x: drawX, y: 0)
                litMaskLayer.frame = CGRect(x: 0, y: 0, width: litW, height: metrics.titleClipH)
            } else {
                litLayer.isHidden = true
            }
        } else {
            litLayer.isHidden = true
        }
        CATransaction.commit()
    }

    /// 与原 ComponentRenderer.renderNowPlaying 完全一致的滚动偏移计算。
    static func computeScrollOffset(
        metrics: ComponentRenderer.NowPlayingTitleMetrics,
        isKaraoke: Bool,
        karaokeProgress: Double?,
        wordProgresses: [Double]? = nil,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) -> CGFloat {
        guard metrics.titleScroll else { return 0 }
        if metrics.freezeScroll { return 0 }
        if isKaraoke {
            if let spans = metrics.wordSpans, let progresses = wordProgresses, !spans.isEmpty {
                let wh = ComponentRenderer.computeWordHighlight(spans: spans, progresses: progresses, maxX: metrics.visualTitleW)
                return ComponentRenderer.computeKaraokeScrollOffset(
                    focusX: wh.frontierX,
                    visualTitleW: metrics.visualTitleW,
                    textRegionW: metrics.textRegionW
                )
            }
            if let p = karaokeProgress {
                let clamped = CGFloat(min(max(p, 0), 1))
                return ComponentRenderer.computeKaraokeScrollOffset(
                    focusX: metrics.visualTitleW * clamped,
                    visualTitleW: metrics.visualTitleW,
                    textRegionW: metrics.textRegionW
                )
            }
        }
        let gap: CGFloat = 24
        let cycle = metrics.naturalTitleW + gap
        if let start = metrics.scrollStartTime {
            // 新歌词/歌名出现后短暂停留 0.6s，再从头开始滚动
            let elapsed = max(0, now - start - 0.6)
            return (CGFloat(elapsed) * 18).truncatingRemainder(dividingBy: cycle)
        }
        return (CGFloat(now) * 18).truncatingRemainder(dividingBy: cycle)
    }

    private func rebuildBitmaps(metrics: ComponentRenderer.NowPlayingTitleMetrics) {
        let imgW = max(1, ceil(metrics.visualTitleW + 2))
        let imgH = max(1, ceil(metrics.titleClipH))
        renderedImageWidth = imgW

        let scale = ComponentRenderer.currentBackingScale
        let textColor = NSColor.controlTextColor
        var solidAttrs = metrics.titleAttrs
        solidAttrs[.foregroundColor] = textColor

        let drawText: ([NSAttributedString.Key: Any]) -> CGImage? = { [weak self] attrs in
            guard let self else { return nil }
            var cg: CGImage?
            self.effectiveAppearance.performAsCurrentDrawingAppearance {
                let img = ComponentRenderer.makeBitmapImage(size: NSSize(width: imgW, height: imgH), isTemplate: false) {
                    (metrics.drawnTitle as NSString).draw(at: NSPoint(x: 0, y: metrics.titleLocalY), withAttributes: attrs)
                }
                var rect = NSRect(origin: .zero, size: img.size)
                cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
            return cg
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if lastKaraoke {
            var dimAttrs = solidAttrs
            dimAttrs[.foregroundColor] = textColor.withAlphaComponent(0.5)
            dimLayer.contents = drawText(dimAttrs)
            dimLayer.contentsScale = scale
            dimLayer.bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)

            litLayer.contents = drawText(solidAttrs)
            litLayer.contentsScale = scale
            litLayer.bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
            litLayer.isHidden = false
        } else {
            dimLayer.contents = drawText(solidAttrs)
            dimLayer.contentsScale = scale
            dimLayer.bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)

            litLayer.contents = nil
            litLayer.isHidden = true
        }

        CATransaction.commit()
    }
}
