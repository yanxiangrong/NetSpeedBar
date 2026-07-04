import AppKit

final class GeneralSettingsView: NSView {

    private var launchAtLoginCheckbox: NSButton!
    private var separateCheckbox: NSButton!
    private var orderLabels: [NSTextField] = []
    private var orderMoveUpButtons: [NSButton] = []
    private var orderMoveDownButtons: [NSButton] = []
    private var orderStack: NSStackView!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        loadSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFromSettings), name: .settingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        launchAtLoginCheckbox = NSButton(checkboxWithTitle: "Launch at Login", target: self, action: #selector(launchAtLoginChanged))
        stack.addArrangedSubview(launchAtLoginCheckbox)

        let orderLabel = makeLabel("Component Order:")
        stack.addArrangedSubview(orderLabel)

        orderStack = NSStackView()
        orderStack.orientation = .vertical
        orderStack.spacing = 4
        stack.addArrangedSubview(orderStack)

        separateCheckbox = NSButton(checkboxWithTitle: "Show as separate menu bar items", target: self, action: #selector(separateChanged))
        stack.addArrangedSubview(separateCheckbox)

        let restoreButton = NSButton(title: "Restore Defaults", target: self, action: #selector(restoreDefaults))
        restoreButton.bezelStyle = .rounded
        stack.addArrangedSubview(restoreButton)
    }

    private static let componentNames: [String: String] = [
        "network": "Network Speed",
        "cpu": "CPU Usage",
    ]

    private func rebuildOrderUI() {
        for view in orderStack.arrangedSubviews {
            orderStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        orderLabels.removeAll()
        orderMoveUpButtons.removeAll()
        orderMoveDownButtons.removeAll()

        let order = Settings.shared.componentOrder
        for (i, id) in order.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .centerY

            let name = Self.componentNames[id] ?? id
            let label = makeLabel(name)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.widthAnchor.constraint(equalToConstant: 120),
            ])
            row.addArrangedSubview(label)
            orderLabels.append(label)

            let upBtn = NSButton(title: "▲", target: self, action: #selector(orderMoveUp(_:)))
            upBtn.bezelStyle = .smallSquare
            upBtn.tag = i
            upBtn.isEnabled = i > 0
            upBtn.controlSize = .mini
            row.addArrangedSubview(upBtn)
            orderMoveUpButtons.append(upBtn)

            let downBtn = NSButton(title: "▼", target: self, action: #selector(orderMoveDown(_:)))
            downBtn.bezelStyle = .smallSquare
            downBtn.tag = i
            downBtn.isEnabled = i < order.count - 1
            downBtn.controlSize = .mini
            row.addArrangedSubview(downBtn)
            orderMoveDownButtons.append(downBtn)

            orderStack.addArrangedSubview(row)
        }
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        return label
    }

    private func loadSettings() {
        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
        separateCheckbox.state = Settings.shared.separateComponents ? .on : .off
        rebuildOrderUI()
    }

    // MARK: - Actions

    @objc private func launchAtLoginChanged() {
        LaunchAtLoginManager.toggle()
        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    @objc private func separateChanged() {
        Settings.shared.separateComponents = separateCheckbox.state == .on
    }

    @objc private func orderMoveUp(_ sender: NSButton) {
        var order = Settings.shared.componentOrder
        let i = sender.tag
        guard i > 0 else { return }
        order.swapAt(i, i - 1)
        Settings.shared.componentOrder = order
        rebuildOrderUI()
    }

    @objc private func orderMoveDown(_ sender: NSButton) {
        var order = Settings.shared.componentOrder
        let i = sender.tag
        guard i < order.count - 1 else { return }
        order.swapAt(i, i + 1)
        Settings.shared.componentOrder = order
        rebuildOrderUI()
    }

    @objc private func restoreDefaults() {
        Settings.shared.restoreGeneralDefaults()
        loadSettings()
    }

    @objc private func refreshFromSettings() {
        loadSettings()
    }
}
