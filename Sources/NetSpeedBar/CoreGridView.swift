import AppKit
import QuartzCore

final class CoreGridView: NSView {

    private struct BlockLayers {
        let border: CALayer
        let fill: CALayer
    }

    private var blockLayers: [BlockLayers] = []
    private var currentUsages: [Double] = []
    private var currentBlocks: [BlockLayout] = []
    private var isGradientMode: Bool = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 点击穿透：让鼠标点击穿透至底层的 NSStatusBarButton 以弹出下拉菜单
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard !isGradientMode else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let borderCol = NSColor.controlTextColor.withAlphaComponent(0.3).cgColor
            let fillCol = NSColor.controlTextColor.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layers in blockLayers {
                layers.border.borderColor = borderCol
                layers.fill.backgroundColor = fillCol
            }
            CATransaction.commit()
        }
    }

    // Called whenever layout or settings change — rebuilds CALayer tree
    func configure(coreCount: Int, blocks: [BlockLayout], menuBarHeight: CGFloat, isGradient: Bool) {
        self.currentBlocks = blocks
        self.isGradientMode = isGradient
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        blockLayers.removeAll()

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let borderCol = NSColor.controlTextColor.withAlphaComponent(0.3).cgColor
            let fillCol = NSColor.controlTextColor.cgColor

            for b in blocks {
                if isGradient {
                    let l = CALayer()
                    l.frame = b.rect
                    l.cornerRadius = 0
                    l.backgroundColor = gradientColor(usage: 0)
                    layer?.addSublayer(l)
                    blockLayers.append(BlockLayers(border: l, fill: l))
                } else {
                    let border = CALayer()
                    border.frame = b.rect
                    border.backgroundColor = CGColor.clear
                    border.borderColor = borderCol
                    border.borderWidth = 1

                    let fill = CALayer()
                    fill.backgroundColor = fillCol
                    // 底部锚点固定，过渡动画时从底向上平滑伸缩，避免亚像素抖动
                    fill.anchorPoint = CGPoint(x: 0.5, y: 0)
                    let innerW = max(0, b.rect.width - 2)
                    fill.bounds = CGRect(x: 0, y: 0, width: innerW, height: 0)
                    fill.position = CGPoint(x: b.rect.width / 2, y: 1)
                    border.addSublayer(fill)
                    layer?.addSublayer(border)
                    blockLayers.append(BlockLayers(border: border, fill: fill))
                }
            }
        }

        // Apply current usages without animation on first configure
        if !currentUsages.isEmpty {
            update(usages: currentUsages, blocks: blocks, isGradient: isGradient, animated: false)
        }
    }

    func update(usages: [Double], blocks: [BlockLayout], isGradient: Bool, animated: Bool = true) {
        currentUsages = usages
        guard blockLayers.count == usages.count, blocks.count == usages.count else { return }

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.25)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }

        for i in 0..<min(usages.count, blockLayers.count) {
            let usage = min(max(usages[i], 0), 100) / 100.0
            let b = blocks[i]
            let layers = blockLayers[i]

            if isGradient {
                layers.border.backgroundColor = gradientColor(usage: usage)
            } else {
                let innerHeight = max(0, b.rect.height - 2)
                let fillH = usage > 0 ? max(1, innerHeight * CGFloat(usage)) : 0
                let innerW = max(0, b.rect.width - 2)
                layers.fill.bounds = CGRect(x: 0, y: 0, width: innerW, height: fillH)
            }
        }

        CATransaction.commit()
    }

    private func gradientColor(usage: Double) -> CGColor {
        let hue = CGFloat((1.0 - usage) * 120.0 / 360.0)
        return NSColor(hue: hue, saturation: 0.85, brightness: 0.9, alpha: 1.0).cgColor
    }
}

struct BlockLayout {
    let rect: CGRect
}
