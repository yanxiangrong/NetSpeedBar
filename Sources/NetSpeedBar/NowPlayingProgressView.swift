import AppKit
import QuartzCore

/// 菜单栏 Now Playing 进度条与时间文字 GPU CALayer 覆盖视图。
///
/// 职责：
/// - 0.5s~1.0s 推进播放进度/时间时，仅更新 CALayer 宽度或替换单侧时间小图，
///   彻底绕开 `button.image = ...` 引发的 AppKit `_updateReplicants` 全栏快照风暴。
final class NowPlayingProgressView: NSView {

    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let leftTimeLayer = CALayer()
    private let rightTimeLayer = CALayer()

    private var cachedConfigKey: String = ""
    private var currentMetrics: ComponentRenderer.NowPlayingProgressMetrics?

    private var lastLeftStr: String = ""
    private var lastRightStr: String = ""
    private var lastFillW: CGFloat = -1

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false

        trackLayer.anchorPoint = .zero
        fillLayer.anchorPoint = .zero
        leftTimeLayer.anchorPoint = .zero
        rightTimeLayer.anchorPoint = .zero

        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)
        layer?.addSublayer(leftTimeLayer)
        layer?.addSublayer(rightTimeLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 点击穿透至底层的 NSStatusBarButton 以弹出下拉菜单
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard let m = currentMetrics else { return }
        applyColors(metrics: m)
        if !lastLeftStr.isEmpty {
            updateTimeLayer(leftTimeLayer, text: lastLeftStr, metrics: m, isRight: false, force: true)
        }
        if !lastRightStr.isEmpty {
            updateTimeLayer(rightTimeLayer, text: lastRightStr, metrics: m, isRight: true, force: true)
        }
    }

    /// 配置布局度量与颜色，并同步当前样本的进度与时间。
    func configure(metrics: ComponentRenderer.NowPlayingProgressMetrics, sample: NowPlayingSample) {
        let appearanceName = effectiveAppearance.name.rawValue
        let scale = ComponentRenderer.currentBackingScale
        let key = "\(metrics.textX)|\(metrics.textRegionW)|\(metrics.barX)|\(metrics.barY)|\(metrics.barW)|\(metrics.progressH)|\(metrics.timeY)|\(metrics.timeFont.fontName)|\(metrics.timeFont.pointSize)|\(metrics.leftMode.rawValue)|\(metrics.rightMode.rawValue)|\(metrics.showProgress ? 1 : 0)|\(metrics.barColorMode.rawValue)|\(metrics.barCustomColorHex)|\(metrics.rightSlotX)|\(metrics.isAboveLayout ? 1 : 0)|\(appearanceName)|\(scale)"

        currentMetrics = metrics
        if key != cachedConfigKey {
            cachedConfigKey = key
            lastLeftStr = ""
            lastRightStr = ""
            lastFillW = -1

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let localBarX = metrics.barX - metrics.textX
            trackLayer.frame = CGRect(x: localBarX, y: metrics.barY, width: metrics.barW, height: metrics.progressH)
            trackLayer.isHidden = !metrics.showProgress
            fillLayer.frame = CGRect(x: localBarX, y: metrics.barY, width: 0, height: metrics.progressH)
            fillLayer.isHidden = true
            leftTimeLayer.contents = nil
            leftTimeLayer.isHidden = true
            rightTimeLayer.contents = nil
            rightTimeLayer.isHidden = true
            applyColors(metrics: metrics)
            CATransaction.commit()
        }

        update(sample: sample)
    }

    /// 高频更新：仅推进 fillLayer 宽度及在秒数真正变化时更新对应侧时间位图。
    func update(sample: NowPlayingSample) {
        guard let m = currentMetrics else { return }

        let leftStr = Self.formatTime(mode: m.leftMode, sample: sample)
        let rightStr = Self.formatTime(mode: m.rightMode, sample: sample)
        let progress = m.showProgress ? sample.extrapolatedProgress() : 0
        let targetFillW: CGFloat = (m.showProgress && progress > 0.01) ? (m.barW * CGFloat(min(max(progress, 0), 1))) : 0

        let leftChanged = leftStr != lastLeftStr
        let rightChanged = rightStr != lastRightStr
        let fillChanged = m.showProgress && (lastFillW < 0 || abs(targetFillW - lastFillW) >= 0.25)

        guard leftChanged || rightChanged || fillChanged else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if leftChanged {
            lastLeftStr = leftStr
            updateTimeLayer(leftTimeLayer, text: leftStr, metrics: m, isRight: false, force: true)
        }
        if rightChanged {
            lastRightStr = rightStr
            updateTimeLayer(rightTimeLayer, text: rightStr, metrics: m, isRight: true, force: true)
        }
        if fillChanged {
            lastFillW = targetFillW
            if targetFillW > 0 {
                let localBarX = m.barX - m.textX
                fillLayer.frame = CGRect(x: localBarX, y: m.barY, width: targetFillW, height: m.progressH)
                fillLayer.isHidden = false
            } else {
                fillLayer.isHidden = true
            }
        }

        CATransaction.commit()
    }

    private func applyColors(metrics: ComponentRenderer.NowPlayingProgressMetrics) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.3).cgColor
            let barColor: NSColor
            switch metrics.barColorMode {
            case .accent: barColor = .controlAccentColor
            case .white: barColor = .white
            case .custom: barColor = NSColor(hex: metrics.barCustomColorHex) ?? .controlAccentColor
            }
            fillLayer.backgroundColor = barColor.cgColor
        }
    }

    private func updateTimeLayer(
        _ targetLayer: CALayer,
        text: String,
        metrics: ComponentRenderer.NowPlayingProgressMetrics,
        isRight: Bool,
        force: Bool
    ) {
        guard !text.isEmpty else {
            targetLayer.contents = nil
            targetLayer.isHidden = true
            return
        }

        let scale = ComponentRenderer.currentBackingScale
        var cg: CGImage?
        var imgSize: NSSize = .zero
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: metrics.timeFont,
                .foregroundColor: NSColor.labelColor
            ]
            let s = (text as NSString).size(withAttributes: attrs)
            imgSize = NSSize(width: max(1, ceil(s.width)), height: max(1, ceil(s.height)))
            let img = ComponentRenderer.makeBitmapImage(size: imgSize, isTemplate: false) {
                (text as NSString).draw(at: .zero, withAttributes: attrs)
            }
            var rect = NSRect(origin: .zero, size: img.size)
            cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }

        guard let cg else {
            targetLayer.contents = nil
            targetLayer.isHidden = true
            return
        }

        let localX: CGFloat
        if isRight {
            if metrics.isAboveLayout {
                localX = metrics.textRegionW - imgSize.width
            } else {
                localX = metrics.rightSlotX - metrics.textX
            }
        } else {
            localX = 0
        }

        targetLayer.contents = cg
        targetLayer.contentsScale = scale
        targetLayer.frame = CGRect(x: localX, y: metrics.timeY, width: imgSize.width, height: imgSize.height)
        targetLayer.isHidden = false
    }

    private static func formatTime(mode: NowPlayingTimeMode, sample: NowPlayingSample) -> String {
        switch mode {
        case .elapsed:
            return ComponentRenderer.formatNowPlayingTime(sample.extrapolatedElapsed())
        case .duration:
            return sample.duration > 0 ? ComponentRenderer.formatNowPlayingTime(sample.duration) : ""
        case .remaining:
            return sample.duration > 0 ? "-" + ComponentRenderer.formatNowPlayingTime(max(0, sample.duration - sample.extrapolatedElapsed())) : ""
        case .hidden:
            return ""
        }
    }
}
