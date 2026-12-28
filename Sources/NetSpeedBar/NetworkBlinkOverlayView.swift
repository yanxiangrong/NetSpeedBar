import AppKit
import QuartzCore

/// 菜单栏网速闪烁符号 GPU CALayer 覆盖视图。
///
/// 职责：
/// - 仅在字体/样式/布局/外观变化时，一次性将上下行的「亮/灭」符号光栅化为 Retina CGImage；
/// - `blinkTick()` 切换闪烁状态时只替换 CALayer.contents 或 isHidden，
///   彻底绕开 `button.image = ...` 引发的 AppKit `_updateReplicants` 全栏快照风暴。
final class NetworkBlinkOverlayView: NSView {

    private let upLayer = CALayer()
    private let downLayer = CALayer()

    private var cachedConfigKey: String = ""
    private var currentMetrics: ComponentRenderer.NetworkSymbolSlotMetrics?

    private var upInactiveImage: CGImage?
    private var upActiveImage: CGImage?
    private var downInactiveImage: CGImage?
    private var downActiveImage: CGImage?

    private var lastUpOn: Bool?
    private var lastDownOn: Bool?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false

        upLayer.anchorPoint = .zero
        downLayer.anchorPoint = .zero

        layer?.addSublayer(upLayer)
        layer?.addSublayer(downLayer)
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
            applyState(upOn: lastUpOn ?? false, downOn: lastDownOn ?? false, force: true)
        }
    }

    /// 配置符号槽布局与样式；仅在参数或外观变化时重建位图。
    func configure(metrics: ComponentRenderer.NetworkSymbolSlotMetrics, upOn: Bool, downOn: Bool) {
        let appearanceName = effectiveAppearance.name.rawValue
        let scale = ComponentRenderer.currentBackingScale
        let key = "\(metrics.upInactive)|\(metrics.upActive)|\(metrics.downInactive)|\(metrics.downActive)|\(metrics.font.fontName)|\(metrics.font.pointSize)|\(metrics.upRect)|\(metrics.downRect)|\(appearanceName)|\(scale)"

        currentMetrics = metrics
        if key != cachedConfigKey {
            cachedConfigKey = key
            rebuildBitmaps(metrics: metrics)
            applyState(upOn: upOn, downOn: downOn, force: true)
        } else {
            applyState(upOn: upOn, downOn: downOn, force: false)
        }
    }

    /// 高频闪烁切换：仅切换预光栅化的 CGImage 或 hidden 状态。
    func setActive(up upOn: Bool, down downOn: Bool) {
        applyState(upOn: upOn, downOn: downOn, force: false)
    }

    private func applyState(upOn: Bool, downOn: Bool, force: Bool) {
        let upChanged = force || lastUpOn != upOn
        let downChanged = force || lastDownOn != downOn
        guard upChanged || downChanged else { return }

        lastUpOn = upOn
        lastDownOn = downOn

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if upChanged {
            let img = upOn ? upActiveImage : upInactiveImage
            upLayer.contents = img
            upLayer.isHidden = (img == nil)
        }
        if downChanged {
            let img = downOn ? downActiveImage : downInactiveImage
            downLayer.contents = img
            downLayer.isHidden = (img == nil)
        }

        CATransaction.commit()
    }

    private func rebuildBitmaps(metrics: ComponentRenderer.NetworkSymbolSlotMetrics) {
        let scale = ComponentRenderer.currentBackingScale
        let rightAlign = metrics.rightAlign

        func rasterize(_ symbol: String, slot: CGRect) -> CGImage? {
            guard !symbol.isEmpty, symbol != " ", slot.width > 0.5, slot.height > 0.5 else {
                return nil
            }
            var cg: CGImage?
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: metrics.font,
                    .foregroundColor: NSColor.controlTextColor
                ]
                let symSize = (symbol as NSString).size(withAttributes: attrs)
                let drawX = rightAlign ? (slot.width - symSize.width) : 0
                let img = ComponentRenderer.makeBitmapImage(size: slot.size, isTemplate: false) {
                    (symbol as NSString).draw(at: NSPoint(x: drawX, y: 0), withAttributes: attrs)
                }
                var rect = NSRect(origin: .zero, size: img.size)
                cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
            return cg
        }

        upInactiveImage = rasterize(metrics.upInactive, slot: metrics.upRect)
        upActiveImage = rasterize(metrics.upActive, slot: metrics.upRect)
        downInactiveImage = rasterize(metrics.downInactive, slot: metrics.downRect)
        downActiveImage = rasterize(metrics.downActive, slot: metrics.downRect)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        upLayer.frame = metrics.upRect
        upLayer.contentsScale = scale
        downLayer.frame = metrics.downRect
        downLayer.contentsScale = scale
        CATransaction.commit()
    }
}
