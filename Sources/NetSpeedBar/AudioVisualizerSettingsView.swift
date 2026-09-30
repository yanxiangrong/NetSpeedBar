import AppKit

final class AudioVisualizerSettingsView: NSView {

    private var showCheckbox: NSButton!
    private var statusLabel: NSTextField!
    private var styleSegment: NSSegmentedControl!
    private var bandsPopup: NSPopUpButton!
    private var widthSlider: NSSlider!
    private var widthValueLabel: NSTextField!
    private var sensitivitySlider: NSSlider!
    private var sensitivityValueLabel: NSTextField!
    private var colorSegment: NSSegmentedControl!
    private var autoGainCheckbox: NSButton!
    private var fpsSegment: NSSegmentedControl!

    private var previewBox: NSBox!
    private var previewSpectrumView: SpectrumView!
    private var previewTimer: Timer?
    private var previewPhase: Double = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        loadSettings()
        startPreviewAnimation()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFromSettings), name: .settingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        previewTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        showCheckbox = NSButton(checkboxWithTitle: L("Show Audio Visualizer in Menu Bar"), target: self, action: #selector(showChanged))
        stack.addArrangedSubview(showCheckbox)

        if AudioTapManager.isSupported {
            statusLabel = NSTextField(wrappingLabelWithString: L("Captures system audio using Core Audio Process Tap (macOS 14.2+). Zero virtual drivers required."))
            statusLabel.isEditable = false
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.preferredMaxLayoutWidth = 460
            stack.addArrangedSubview(statusLabel)
        } else {
            statusLabel = NSTextField(wrappingLabelWithString: L("Requires macOS 14.2 or newer for Core Audio Tap."))
            statusLabel.isEditable = false
            statusLabel.textColor = .systemOrange
            statusLabel.preferredMaxLayoutWidth = 460
            stack.addArrangedSubview(statusLabel)
        }

        // 实时预览框
        let previewRow = makeRow(L("Preview:"))
        previewBox = NSBox()
        previewBox.boxType = .custom
        previewBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6)
        previewBox.borderColor = NSColor.separatorColor
        previewBox.borderWidth = 1
        previewBox.cornerRadius = 6
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.widthAnchor.constraint(equalToConstant: 240).isActive = true
        previewBox.heightAnchor.constraint(equalToConstant: 36).isActive = true

        previewSpectrumView = SpectrumView(frame: NSRect(x: 10, y: 4, width: 220, height: 28))
        previewSpectrumView.translatesAutoresizingMaskIntoConstraints = false
        previewBox.addSubview(previewSpectrumView)
        NSLayoutConstraint.activate([
            previewSpectrumView.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            previewSpectrumView.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
            previewSpectrumView.widthAnchor.constraint(equalToConstant: 220),
            previewSpectrumView.heightAnchor.constraint(equalToConstant: 28),
        ])
        previewRow.addArrangedSubview(previewBox)
        stack.addArrangedSubview(previewRow)

        // 样式选择
        let styleRow = makeRow(L("Visualizer Style:"))
        styleSegment = NSSegmentedControl(
            labels: [L("Spectrum (Bars)"), L("Mirror Spectrum"), L("Waveform"), L("Minimal")],
            trackingMode: .selectOne,
            target: self,
            action: #selector(styleChanged)
        )
        styleRow.addArrangedSubview(styleSegment)
        stack.addArrangedSubview(styleRow)

        // 色彩模式
        let colorRow = makeRow(L("Color Mode:"))
        colorSegment = NSSegmentedControl(
            labels: [L("System Monochrome"), L("Frequency Gradient"), L("Accent Color")],
            trackingMode: .selectOne,
            target: self,
            action: #selector(colorChanged)
        )
        colorRow.addArrangedSubview(colorSegment)
        stack.addArrangedSubview(colorRow)

        // 频段数
        let bandsRow = makeRow(L("Bands:"))
        bandsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for b in [16, 24, 32] {
            bandsPopup.addItem(withTitle: "\(b)")
        }
        bandsPopup.target = self
        bandsPopup.action = #selector(bandsChanged)
        bandsRow.addArrangedSubview(bandsPopup)

        // 刷新率
        bandsRow.addArrangedSubview(makeLabel(L("Refresh Rate:")))
        fpsSegment = NSSegmentedControl(
            labels: [L("30 FPS"), L("60 FPS")],
            trackingMode: .selectOne,
            target: self,
            action: #selector(fpsChanged)
        )
        bandsRow.addArrangedSubview(fpsSegment)
        stack.addArrangedSubview(bandsRow)

        // 宽度调节
        let widthRow = makeRow(L("Width (px):"))
        widthSlider = NSSlider(value: 80, minValue: 40, maxValue: 180, target: self, action: #selector(widthChanged))
        widthSlider.translatesAutoresizingMaskIntoConstraints = false
        widthSlider.widthAnchor.constraint(equalToConstant: 160).isActive = true
        widthRow.addArrangedSubview(widthSlider)

        widthValueLabel = makeLabel("80 px")
        widthRow.addArrangedSubview(widthValueLabel)
        stack.addArrangedSubview(widthRow)

        // 灵敏度调节
        let sensRow = makeRow(L("Sensitivity:"))
        sensitivitySlider = NSSlider(value: 1.2, minValue: 0.5, maxValue: 3.0, target: self, action: #selector(sensitivityChanged))
        sensitivitySlider.translatesAutoresizingMaskIntoConstraints = false
        sensitivitySlider.widthAnchor.constraint(equalToConstant: 160).isActive = true
        sensRow.addArrangedSubview(sensitivitySlider)

        sensitivityValueLabel = makeLabel("1.2x")
        sensRow.addArrangedSubview(sensitivityValueLabel)
        stack.addArrangedSubview(sensRow)

        // 自动增益
        autoGainCheckbox = NSButton(checkboxWithTitle: L("Auto Gain Control"), target: self, action: #selector(autoGainChanged))
        stack.addArrangedSubview(autoGainCheckbox)

        // 底部重置按钮
        let resetBtn = NSButton(title: L("Restore Defaults"), target: self, action: #selector(restoreDefaults))
        resetBtn.bezelStyle = .rounded
        stack.addArrangedSubview(resetBtn)
    }

    private func makeRow(_ labelText: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        let label = makeLabel(labelText)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 120).isActive = true
        row.addArrangedSubview(label)
        return row
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        return label
    }

    private func loadSettings() {
        let s = Settings.shared
        showCheckbox.state = s.showAudioVisualizer ? .on : .off
        styleSegment.selectedSegment = s.audioVisualizerStyle.rawValue
        colorSegment.selectedSegment = s.audioVisualizerColorMode.rawValue

        let bIndex = [16, 24, 32].firstIndex(of: s.audioVisualizerBands) ?? 1
        bandsPopup.selectItem(at: bIndex)

        fpsSegment.selectedSegment = (s.audioVisualizerFPS == 60) ? 1 : 0

        widthSlider.doubleValue = Double(s.audioVisualizerWidth)
        widthValueLabel.stringValue = "\(Int(s.audioVisualizerWidth)) px"

        sensitivitySlider.doubleValue = s.audioVisualizerSensitivity
        sensitivityValueLabel.stringValue = String(format: "%.1fx", s.audioVisualizerSensitivity)

        autoGainCheckbox.state = s.audioVisualizerAutoGain ? .on : .off

        updatePreviewConfiguration()
    }

    private func updatePreviewConfiguration() {
        let s = Settings.shared
        previewSpectrumView.configure(
            width: 220,
            height: 28,
            style: s.audioVisualizerStyle,
            colorMode: s.audioVisualizerColorMode,
            bandCount: s.audioVisualizerBands
        )
    }

    private func startPreviewAnimation() {
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.previewPhase += 0.08
            let bands = Settings.shared.audioVisualizerBands
            var values = [Float](repeating: 0, count: bands)
            for i in 0..<bands {
                let p = Double(i) / Double(bands)
                let wave1 = sin(self.previewPhase * 2.0 + p * 6.28) * 0.4 + 0.5
                let wave2 = cos(self.previewPhase * 3.5 - p * 3.14) * 0.3 + 0.3
                let v = Float(max(0.05, min(1.0, (wave1 + wave2) * 0.6)))
                values[i] = v
            }
            self.previewSpectrumView.update(values: values, animated: false)
        }
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }

    @objc private func showChanged() {
        Settings.shared.showAudioVisualizer = showCheckbox.state == .on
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
        let options = [16, 24, 32]
        let idx = bandsPopup.indexOfSelectedItem
        if idx >= 0 && idx < options.count {
            Settings.shared.audioVisualizerBands = options[idx]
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
        loadSettings()
    }
}
