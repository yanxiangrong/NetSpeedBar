import AppKit
import QuartzCore

final class CoreGridView: NSView {

    private struct BlockLayers {
        let border: CALayer
        let fill: CALayer
    }

    private var blockLayers: [BlockLayers] = []
    private var currentUsages: [Double] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    // Called whenever layout or settings change — rebuilds CALayer tree
    func configure(coreCount: Int, blocks: [BlockLayout], menuBarHeight: CGFloat, isGradient: Bool) {
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        blockLayers.removeAll()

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
                border.borderColor = NSColor.controlTextColor.withAlphaComponent(0.3).cgColor
                border.borderWidth = 1

                let fill = CALayer()
                fill.backgroundColor = NSColor.controlTextColor.cgColor
                fill.frame = CGRect(x: 1, y: 1, width: b.rect.width - 2, height: 0)
                border.addSublayer(fill)
                layer?.addSublayer(border)
                blockLayers.append(BlockLayers(border: border, fill: fill))
            }
        }

        // Apply current usages without animation on first configure
        if !currentUsages.isEmpty {
            update(usages: currentUsages, blocks: blocks, isGradient: isGradient, animated: false)
        }
    }

    func update(usages: [Double], blocks: [BlockLayout], isGradient: Bool, animated: Bool = true) {
        currentUsages = usages
        guard blockLayers.count == usages.count else { return }

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.25)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }

        for i in 0..<min(usages.count, blockLayers.count) {
            let usage = min(usages[i], 100) / 100.0
            let b = blocks[i]
            let layers = blockLayers[i]

            if isGradient {
                layers.border.backgroundColor = gradientColor(usage: usage)
            } else {
                let innerHeight = b.rect.height - 2
                let fillH = usage > 0 ? max(1, innerHeight * CGFloat(usage)) : 0
                layers.fill.frame = CGRect(x: 1, y: 1, width: b.rect.width - 2, height: fillH)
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
