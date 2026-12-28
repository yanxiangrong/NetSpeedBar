import AppKit
import QuartzCore

/// 频谱样式枚举
enum AudioVisualizerStyle: Int, CaseIterable {
    case spectrum = 0    // 经典柱状频谱 ▁▃▇█▅▂▄▆
    case mirror = 1      // 对称镜像 ▁▃▆██▆▃▁
    case waveform = 2    // 平滑波形线条 ∿∿∿∿∿∿∿
    case minimal = 3     // 极简微型柱状 ▂▅█▃▆
}

/// 频谱色彩风格
enum AudioColorMode: Int, CaseIterable {
    case system = 0      // 系统单色（随深色/浅色菜单栏自适应）
    case gradient = 1    // 彩色渐变（频段色彩）
    case accent = 2      // 系统强调色 (Accent Color)
}

/// 状态栏音频频谱可视化视图：纯 Core Animation 驱动的高性能 30/60 FPS 渲染
final class SpectrumView: NSView {

    /// 频谱底部边距与基线（精确对齐周围两行组件数字基线及 CPU 核心栅格底边的 1.5 pt / 3 物理像素）
    static let verticalPadding: CGFloat = 1.5

    /// 计算消除左右侧内边距后的最佳组件宽度。
    /// 第一根柱子从 x = 0 开始，最后一根柱子恰好结束于视图右边界（左右内边距均为 0）。
    static func actualWidth(for requestedWidth: CGFloat, style: AudioVisualizerStyle, bandCount: Int) -> CGFloat {
        switch style {
        case .spectrum, .mirror, .minimal:
            let effectiveBands = (style == .minimal) ? min(8, bandCount) : bandCount
            guard effectiveBands > 0 else { return requestedWidth }
            let spacing: CGFloat = (style == .minimal) ? 2.5 : 1.5
            let totalSpacing = CGFloat(effectiveBands - 1) * spacing
            // 柱宽按 0.5 pt（Retina 像素）对齐，确保边缘清晰且贴近期望宽度
            let rawBarW = max(1.5, (requestedWidth - totalSpacing) / CGFloat(effectiveBands))
            let barW = max(1.5, (rawBarW * 2).rounded() / 2.0)
            return CGFloat(effectiveBands) * barW + totalSpacing
        case .waveform:
            return ceil(requestedWidth)
        }
    }

    private var barLayers: [CALayer] = []
    private var waveformLayer: CAShapeLayer?
    private var currentValues: [Float] = []

    private var style: AudioVisualizerStyle = .spectrum
    private var colorMode: AudioColorMode = .system
    private var bandCount: Int = 24
    private var visualizerWidth: CGFloat = 80.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 点击穿透：让鼠标点击穿透至底层的 NSStatusBarButton 以弹出下拉菜单或响应事件
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: visualizerWidth, height: NSStatusBar.system.thickness)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSystemColors()
    }

    private func refreshSystemColors() {
        guard colorMode == .system else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let col = NSColor.controlTextColor.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in barLayers { l.backgroundColor = col }
            waveformLayer?.strokeColor = col
            CATransaction.commit()
        }
    }

    /// 配置布局参数并重构 CALayer 树
    func configure(
        width: CGFloat,
        height: CGFloat,
        style: AudioVisualizerStyle,
        colorMode: AudioColorMode,
        bandCount: Int
    ) {
        let effectiveWidth = Self.actualWidth(for: width, style: style, bandCount: bandCount)
        self.visualizerWidth = effectiveWidth
        self.style = style
        self.colorMode = colorMode
        self.bandCount = (style == .minimal) ? min(8, bandCount) : bandCount

        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        barLayers.removeAll()
        waveformLayer = nil

        let totalWidth = effectiveWidth
        let menuBarHeight = height

        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch style {
            case .spectrum, .mirror, .minimal:
                let effectiveBands = (style == .minimal) ? min(8, bandCount) : bandCount
                let spacing: CGFloat = (style == .minimal) ? 2.5 : 1.5
                let totalSpacing = CGFloat(effectiveBands - 1) * spacing
                let rawBarW = max(1.5, (totalWidth - totalSpacing) / CGFloat(effectiveBands))
                let barW = max(1.5, (rawBarW * 2).rounded() / 2.0)

                // 无左右内边距：第一根柱子从 x = 0 开始，最后一根柱子右边缘恰好贴合 totalWidth
                for i in 0..<effectiveBands {
                    let l = CALayer()
                    l.cornerRadius = (barW >= 3.0) ? 1.0 : 0.5
                    l.backgroundColor = resolveColor(bandIndex: i, totalBands: effectiveBands)
                    let x = CGFloat(i) * (barW + spacing)
                    l.frame = CGRect(x: x, y: Self.verticalPadding, width: barW, height: 1)
                    layer?.addSublayer(l)
                    barLayers.append(l)
                }

            case .waveform:
                let shape = CAShapeLayer()
                shape.frame = CGRect(x: 0, y: 0, width: totalWidth, height: menuBarHeight)
                shape.lineWidth = 1.5
                shape.lineCap = .round
                shape.lineJoin = .round
                shape.fillColor = CGColor.clear
                shape.strokeColor = (colorMode == .accent) ? NSColor.controlAccentColor.cgColor : NSColor.controlTextColor.cgColor
                layer?.addSublayer(shape)
                self.waveformLayer = shape
            }
        }

        invalidateIntrinsicContentSize()

        if !currentValues.isEmpty {
            update(values: currentValues, animated: false)
        }
    }

    /// 更新当前频谱能量值
    func update(values: [Float], animated: Bool = false) {
        self.currentValues = values
        guard !values.isEmpty else { return }

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.08)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }

        let menuBarHeight = bounds.height > 0 ? bounds.height : NSStatusBar.system.thickness
        let verticalPadding: CGFloat = Self.verticalPadding
        let maxHeight = max(4.0, menuBarHeight - verticalPadding * 2)

        switch style {
        case .spectrum:
            let count = min(barLayers.count, values.count)
            let baseY = verticalPadding
            for i in 0..<count {
                let v = CGFloat(min(1.0, max(0.0, values[i])))
                let h = max(1.0, v * maxHeight)
                var f = barLayers[i].frame
                f.origin.y = baseY
                f.size.height = h
                barLayers[i].frame = f
            }

        case .mirror:
            let count = min(barLayers.count, values.count)
            let centerY = menuBarHeight / 2.0
            for i in 0..<count {
                let v = CGFloat(min(1.0, max(0.0, values[i])))
                let h = max(1.0, v * maxHeight)
                var f = barLayers[i].frame
                f.origin.y = centerY - (h / 2.0)
                f.size.height = h
                barLayers[i].frame = f
            }

        case .minimal:
            let count = min(barLayers.count, values.count)
            let step = max(1, values.count / count)
            let baseY = verticalPadding
            for i in 0..<count {
                let valIndex = min(values.count - 1, i * step)
                let v = CGFloat(min(1.0, max(0.0, values[valIndex])))
                let h = max(1.5, v * maxHeight)
                var f = barLayers[i].frame
                f.origin.y = baseY
                f.size.height = h
                barLayers[i].frame = f
            }

        case .waveform:
            guard let wave = waveformLayer else { break }
            let path = CGMutablePath()
            let w = visualizerWidth
            let centerY = menuBarHeight / 2.0
            let count = min(values.count, 24)
            guard count > 1 else { break }

            let stepX = w / CGFloat(count - 1)
            var start = true

            for i in 0..<count {
                let x = CGFloat(i) * stepX
                let v = CGFloat(min(1.0, max(0.0, values[i])))
                // 对称起伏波形
                let sign: CGFloat = (i % 2 == 0) ? 1.0 : -1.0
                let y = centerY + sign * (v * (maxHeight / 2.0) * 0.9)
                if start {
                    path.move(to: CGPoint(x: x, y: y))
                    start = false
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            wave.path = path
        }

        CATransaction.commit()
    }

    private func resolveColor(bandIndex: Int, totalBands: Int) -> CGColor {
        switch colorMode {
        case .system:
            return NSColor.controlTextColor.cgColor
        case .accent:
            return NSColor.controlAccentColor.cgColor
        case .gradient:
            // 频谱频段从低频至高频：青蓝 (180°) -> 翠绿 (120°) -> 鲜橙 (35°) -> 品红 (320°)
            let progress = CGFloat(bandIndex) / CGFloat(max(1, totalBands - 1))
            let hue = (0.55 - progress * 0.55).truncatingRemainder(dividingBy: 1.0)
            let positiveHue = hue < 0 ? (hue + 1.0) : hue
            return NSColor(hue: positiveHue, saturation: 0.9, brightness: 0.95, alpha: 1.0).cgColor
        }
    }
}
