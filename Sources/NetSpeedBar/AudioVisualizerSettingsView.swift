import AppKit

final class AudioVisualizerSettingsView: SettingsFormView {

    private var showCheckbox: NSButton!
    private var styleSegment: NSSegmentedControl!
    private var bandsPopup: NSPopUpButton!
    private var fpsSegment: NSSegmentedControl!
    private var widthSlider: NSSlider!
    private var widthValueLabel: NSTextField!
    private var sensitivitySlider: NSSlider!
    private var sensitivityValueLabel: NSTextField!
    private var colorSegment: NSSegmentedControl!
    private var autoGainCheckbox: NSButton!

    private var previewSpectrumView: SpectrumView?
    private var previewTimer: Timer?
    private var previewPhase: Double = 0

    private static let bandOptions = [16, 24, 32]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        reloadFromSettings()
        startPreviewAnimation()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        previewTimer?.invalidate()
    }

    // MARK: - Setup

    private func setup() {
        // 显示开关 + 硬件/系统能力
        showCheckbox = makeCheckbox(L("Show Audio Visualizer in Menu Bar"), target: self, action: #selector(showChanged))
        let capabilityNote = makeNote(
            AudioTapManager.isSupported
                ? L("Captures system audio using Core Audio Process Tap (macOS 14.2+). Zero virtual drivers required.")
                : L("Requires macOS 14.2 or newer for Core Audio Tap.")
        )
        if !AudioTapManager.isSupported {
            capabilityNote.textColor = .systemOrange
        }
        addSection(title: L("General"), rows: [showCheckbox, capabilityNote])

        // 内容样式
        styleSegment = makeSegmented(
            [L("Spectrum (Bars)"), L("Mirror Spectrum"), L("Waveform"), L("Minimal")],
            target: self,
            action: #selector(styleChanged)
        )
        colorSegment = makeSegmented(
            [L("System Monochrome"), L("Frequency Gradient"), L("Accent Color")],
            target: self,
            action: #selector(colorChanged)
        )
        addSection(title: L("Content"), rows: [
            makeRow(L("Visualizer Style:"), control: styleSegment),
            makeRow(L("Color Mode:"), control: colorSegment),
        ])

        // 布局：宽度
        widthSlider = makeSlider(value: 80, minValue: 40, maxValue: 180, width: 160, action: #selector(widthChanged))
        widthValueLabel = makeLabel("80 px")
        let widthRow = makeRow(L("Width (px):"), control: widthSlider)
        widthRow.addArrangedSubview(widthValueLabel)

        sensitivitySlider = makeSlider(value: 1.2, minValue: 0.5, maxValue: 3.0, width: 160, action: #selector(sensitivityChanged))
        sensitivityValueLabel = makeLabel("1.2x")
        let sensitivityRow = makeRow(L("Sensitivity:"), control: sensitivitySlider)
        sensitivityRow.addArrangedSubview(sensitivityValueLabel)

        addSection(title: L("Layout"), rows: [widthRow, sensitivityRow])

        // 频段数 + 自动增益
        bandsPopup = makePopup(target: self, action: #selector(bandsChanged))
        for b in Self.bandOptions { bandsPopup.addItem(withTitle: "\(b)") }
        autoGainCheckbox = makeCheckbox(L("Auto Gain Control"), target: self, action: #selector(autoGainChanged))
        addSection(title: L("Bands:"), rows: [
            makeRow(L("Bands:"), control: bandsPopup),
            autoGainCheckbox,
        ])

        // 刷新率
        fpsSegment = makeSegmented(
            [L("30 FPS"), L("60 FPS")],
            target: self,
            action: #selector(fpsChanged)
        )
        addSection(title: L("Update Interval:"), rows: [
            makeRow(L("Refresh Rate:"), control: fpsSegment),
        ])

        // 预览：用真实的 SpectrumView 做动画演示（放在恢复默认之前）
        installSpectrumPreview()
        addRestoreButton(action: #selector(restoreDefaults))
    }

    /// 在基类预览框内放入真实的 SpectrumView，按当前设置做动画。
    ///
    /// 频谱没有固定样例数据，用合成波形驱动，便于观察样式/色彩/频段变化。
    private func installSpectrumPreview() {
        let spectrum = SpectrumView(frame: .zero)
        spectrum.translatesAutoresizingMaskIntoConstraints = false
        previewSpectrumView = spectrum

        clearPreview()
        previewArea.addSubview(spectrum)
        NSLayoutConstraint.activate([
            spectrum.centerXAnchor.constraint(equalTo: previewArea.centerXAnchor),
            spectrum.centerYAnchor.constraint(equalTo: previewArea.centerYAnchor),
            spectrum.heightAnchor.constraint(equalToConstant: 28),
            spectrum.topAnchor.constraint(greaterThanOrEqualTo: previewArea.topAnchor, constant: 6),
            spectrum.bottomAnchor.constraint(lessThanOrEqualTo: previewArea.bottomAnchor, constant: -6),
            spectrum.widthAnchor.constraint(lessThanOrEqualTo: previewArea.widthAnchor, constant: -24),
        ])
        updatePreviewConfiguration()
    }

    private func makeSlider(value: Double, minValue: Double, maxValue: Double, width: CGFloat, action: Selector) -> NSSlider {
        let slider = NSSlider(value: value, minValue: minValue, maxValue: maxValue, target: self, action: action)
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: width).isActive = true
        return slider
    }

    // MARK: - Settings

    override func loadSettings() {
        let s = Settings.shared

        showCheckbox.state = s.showAudioVisualizer ? .on : .off
        styleSegment.selectedSegment = s.audioVisualizerStyle.rawValue
        colorSegment.selectedSegment = s.audioVisualizerColorMode.rawValue

        bandsPopup.selectItem(at: Self.bandOptions.firstIndex(of: s.audioVisualizerBands) ?? 1)
        fpsSegment.selectedSegment = (s.audioVisualizerFPS == 60) ? 1 : 0

        widthSlider.doubleValue = Double(s.audioVisualizerWidth)
        widthValueLabel.stringValue = "\(Int(s.audioVisualizerWidth)) px"

        sensitivitySlider.doubleValue = s.audioVisualizerSensitivity
        sensitivityValueLabel.stringValue = String(format: "%.1fx", s.audioVisualizerSensitivity)

        autoGainCheckbox.state = s.audioVisualizerAutoGain ? .on : .off

        updateEnabled()
        updatePreviewConfiguration()
    }

    override func updatePreview() {
        // 频谱预览是动画，不在此处重建；设置变更已在 loadSettings 中同步到 SpectrumView。
    }

    // MARK: - Dependent state

    private func updateEnabled() {
        // Core Audio Tap 不可用时整个组件无法工作
        let enabled = AudioTapManager.isSupported
        showCheckbox.isEnabled = enabled
        let on = enabled && showCheckbox.state == .on

        styleSegment.isEnabled = on
        colorSegment.isEnabled = on
        bandsPopup.isEnabled = on
        fpsSegment.isEnabled = on
        widthSlider.isEnabled = on
        sensitivitySlider.isEnabled = on
        autoGainCheckbox.isEnabled = on

        previewSpectrumView?.alphaValue = on ? 1.0 : 0.25
    }

    private func updatePreviewConfiguration() {
        guard let previewSpectrumView else { return }
        let s = Settings.shared
        let maxW = previewArea.bounds.width > 0
            ? previewArea.bounds.width - 24
            : SettingsWindowController.contentWidth - Self.pageInsets.left - Self.pageInsets.right - 36
        let width = min(maxW, CGFloat(s.audioVisualizerWidth))
        let actualW = SpectrumView.actualWidth(for: max(40, width), style: s.audioVisualizerStyle, bandCount: s.audioVisualizerBands)
        previewSpectrumView.configure(
            width: actualW,
            height: 28,
            style: s.audioVisualizerStyle,
            colorMode: s.audioVisualizerColorMode,
            bandCount: s.audioVisualizerBands
        )
    }

    private func startPreviewAnimation() {
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self, let spectrum = self.previewSpectrumView else { return }
            self.previewPhase += 0.08
            let bands = Settings.shared.audioVisualizerBands
            var values = [Float](repeating: 0, count: bands)
            for i in 0..<bands {
                let p = Double(i) / Double(bands)
                let wave1 = sin(self.previewPhase * 2.0 + p * 6.28) * 0.4 + 0.5
                let wave2 = cos(self.previewPhase * 3.5 - p * 3.14) * 0.3 + 0.3
                values[i] = Float(max(0.05, min(1.0, (wave1 + wave2) * 0.6)))
            }
            spectrum.update(values: values, animated: false)
        }
    }

    // MARK: - Actions

    @objc private func showChanged() {
        Settings.shared.showAudioVisualizer = showCheckbox.state == .on
        updateEnabled()
    }

    @objc private func styleChanged() {
        if let st = AudioVisualizerStyle(rawValue: styleSegment.selectedSegment) {
            Settings.shared.audioVisualizerStyle = st
            updatePreviewConfiguration()
        }
    }

    @objc private func colorChanged() {
        if let c = AudioColorMode(rawValue: colorSegment.selectedSegment) {
            Settings.shared.audioVisualizerColorMode = c
            updatePreviewConfiguration()
        }
    }

    @objc private func bandsChanged() {
        let idx = bandsPopup.indexOfSelectedItem
        if idx >= 0 && idx < Self.bandOptions.count {
            Settings.shared.audioVisualizerBands = Self.bandOptions[idx]
            updatePreviewConfiguration()
        }
    }

    @objc private func fpsChanged() {
        Settings.shared.audioVisualizerFPS = (fpsSegment.selectedSegment == 1) ? 60 : 30
    }

    @objc private func widthChanged() {
        let w = CGFloat(widthSlider.intValue)
        Settings.shared.audioVisualizerWidth = w
        widthValueLabel.stringValue = "\(Int(w)) px"
        updatePreviewConfiguration()
    }

    @objc private func sensitivityChanged() {
        let s = sensitivitySlider.doubleValue
        Settings.shared.audioVisualizerSensitivity = s
        sensitivityValueLabel.stringValue = String(format: "%.1fx", s)
    }

    @objc private func autoGainChanged() {
        Settings.shared.audioVisualizerAutoGain = autoGainCheckbox.state == .on
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreAudioVisualizerDefaults()
        reloadFromSettings()
    }
}
