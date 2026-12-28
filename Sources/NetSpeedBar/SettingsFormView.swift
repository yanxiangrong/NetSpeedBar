import AppKit

/// 设置页面的统一基类。
///
/// 统一了所有设置页的结构、间距、标签列宽和控件样式，并提供统一的预览框与
/// "恢复默认"按钮。区块顺序约定为：
///
/// ```
/// 预览 → 显示开关 → 能力/描述 → 内容样式 → 布局 → 字体与精度 → 刷新间隔 → 恢复默认
/// ```
///
/// 子类在 `init` 中调用 `super.init(frame:)` 之后再往 `formStack` / `previewArea`
/// 里加内容，或使用 `addSection` 系列方法。
class SettingsFormView: NSView {

    // MARK: - Layout constants

    /// 页面外边距
    static let pageInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    /// 区块之间的间距
    static let sectionSpacing: CGFloat = 16
    /// 同一区块内行与行的间距
    static let rowSpacing: CGFloat = 10
    /// 标签与控件的间距
    static let controlSpacing: CGFloat = 8
    /// 标签列固定宽度，保证所有区块的控件左边缘对齐
    static let labelColumnWidth: CGFloat = 108

    /// 预览区域高度（模拟菜单栏）
    static let previewHeight: CGFloat = 40

    /// 所有刷新间隔选项，各页面共享
    static let intervalOptions: [(label: String, value: Double)] = [
        ("0.25s", 0.25), ("0.5s", 0.5), ("0.75s", 0.75),
        ("1s", 1.0), ("1.5s", 1.5), ("2s", 2.0),
        ("3s", 3.0), ("4s", 4.0), ("5s", 5.0),
    ]

    // MARK: - Views

    /// 页面主纵向容器，子类往这里添加区块
    let formStack = NSStackView()
    /// 预览框的内容视图，子类往这里添加预览内容
    private(set) var previewArea: NSView!
    /// 预览框，标题统一为 L("Preview")
    private(set) var previewBox: NSBox!

    /// 当前加载设置是否由 `loadSettings()` 触发。
    ///
    /// 批量写入设置时 `Settings.postChange()` 会在第一次写入后立刻发通知，
    /// 此时控件还处于"半更新"状态。子类可以在 `refreshFromSettings()` 中
    /// 通过这个标志跳过中间态，避免回环与视觉抖动。
    private(set) var isLoadingSettings = false

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayout()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: .settingsDidChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Layout

    private func setupLayout() {
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = Self.sectionSpacing
        formStack.edgeInsets = Self.pageInsets
        formStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(formStack)
        NSLayoutConstraint.activate([
            formStack.topAnchor.constraint(equalTo: topAnchor),
            formStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            formStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            formStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        previewBox = NSBox()
        previewBox.title = L("Preview")
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewArea = previewBox.contentView!
        formStack.addArrangedSubview(previewBox)
        NSLayoutConstraint.activate([
            previewBox.widthAnchor.constraint(equalTo: formStack.widthAnchor, constant: -(Self.pageInsets.left + Self.pageInsets.right)),
            previewArea.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.previewHeight),
        ])
    }

    /// 在预览之前插入内容（子类用它保证"预览 → 恢复默认"的顺序）
    func addBeforePreview(_ view: NSView) {
        let idx = formStack.arrangedSubviews.firstIndex(of: previewBox) ?? formStack.arrangedSubviews.count
        formStack.insertArrangedSubview(view, at: idx)
    }

    /// 追加"恢复默认"按钮，必须在所有区块添加完毕后调用。
    ///
    /// - Parameter action: 目标动作，通常是子类的 `restoreDefaults()`。
    func addRestoreButton(action: Selector) {
        let button = NSButton(title: L("Restore Defaults"), target: self, action: action)
        button.bezelStyle = .rounded
        formStack.addArrangedSubview(button)
    }

    // MARK: - Widget factories

    func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        return label
    }

    /// 一行"标签 + 控件"，标签宽度固定对齐。
    ///
    /// - Parameters:
    ///   - labelText: 标签文本。
    ///   - control: 放在标签右侧的控件，可为 nil（只放一个空标签占位）。
    func makeRow(_ labelText: String, control: NSView? = nil) -> NSStackView {
        let row = makeRow(labelText)
        if let control { row.addArrangedSubview(control) }
        return row
    }

    private func makeRow(_ labelText: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = Self.controlSpacing
        row.alignment = .centerY
        let label = makeLabel(labelText)
        label.alignment = .right
        NSLayoutConstraint.activate([
            label.widthAnchor.constraint(equalToConstant: Self.labelColumnWidth),
        ])
        row.addArrangedSubview(label)
        return row
    }

    func makeCheckbox(_ title: String, target: AnyObject?, action: Selector) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: target, action: action)
        return box
    }

    func makeSegmented(_ labels: [String], target: AnyObject?, action: Selector) -> NSSegmentedControl {
        NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: target, action: action)
    }

    func makePopup(target: AnyObject?, action: Selector) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.target = target
        popup.action = action
        return popup
    }

    func makeTextField(width: CGFloat = 60, target: AnyObject?, action: Selector) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 22))
        field.target = target
        field.action = action
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: width),
        ])
        return field
    }

    /// 多行说明文字（灰字、自动换行）
    func makeNote(_ text: String) -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.isEditable = false
        note.isBordered = false
        note.backgroundColor = .clear
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 11)
        note.preferredMaxLayoutWidth = Self.pageInsets.left + Self.pageInsets.right + 460
        return note
    }

    /// 一段"字间距标题"的内容区块：标题字 + 内容视图。
    func addSection(title: String, content: NSView) {
        let header = makeLabel(title)
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .secondaryLabelColor
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = Self.rowSpacing
        container.addArrangedSubview(header)
        container.addArrangedSubview(content)
        formStack.addArrangedSubview(container)
    }

    /// 一段由若干行组成的区块
    func addSection(title: String, rows: [NSView]) {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = Self.rowSpacing
        for row in rows { container.addArrangedSubview(row) }
        addSection(title: title, content: container)
    }

    // MARK: - Shared option builders

    /// 单选行：标签 + popup
    func makeOptionRow(_ labelText: String, items: [String], target: AnyObject?, action: Selector)
        -> (row: NSStackView, popup: NSPopUpButton)
    {
        let popup = makePopup(target: target, action: action)
        popup.addItems(withTitles: items)
        let row = makeRow(labelText, control: popup)
        return (row, popup)
    }

    /// 字体行："Font:" + 字体 popup + "Size:" + 字号 popup。
    ///
    /// 字体列表第一项固定为"系统等宽"，其余按系统已安装的等宽字体家族排序。
    ///
    /// - Returns: 字体家族列表（`availableFonts` 不含第一项），供读写设置时索引换算。
    func makeFontRow(target: AnyObject?, fontAction: Selector, sizeAction: Selector)
        -> (row: NSStackView, fontPopup: NSPopUpButton, sizePopup: NSPopUpButton, availableFonts: [String])
    {
        let fontPopup = makePopup(target: target, action: fontAction)
        fontPopup.addItem(withTitle: L("System Monospace"))

        let manager = NSFontManager.shared
        let monoFonts = (manager.availableFontNames(with: .fixedPitchFontMask) ?? []).sorted()
        var seen = Set<String>()
        var availableFonts: [String] = []
        for fontName in monoFonts {
            if let font = NSFont(name: fontName, size: 12) {
                let family = font.familyName ?? fontName
                if !seen.contains(family) && !availableFonts.contains(family) {
                    seen.insert(family)
                    availableFonts.append(family)
                }
            }
        }
        for family in availableFonts {
            fontPopup.addItem(withTitle: family)
        }

        let sizePopup = makePopup(target: target, action: sizeAction)
        for size in Settings.fontSizeOptions {
            sizePopup.addItem(withTitle: "\(size)")
        }

        let row = makeRow(L("Font:"))
        row.addArrangedSubview(fontPopup)
        row.addArrangedSubview(makeLabel(L("Size:")))
        row.addArrangedSubview(sizePopup)
        return (row, fontPopup, sizePopup, availableFonts)
    }

    /// 精度行："Decimals:" + 小数位 + "Int Digits:" + 整数位 + "Unit Size:" + 单位字号。
    func makePrecisionRow(target: AnyObject?, decimalsAction: Selector, intDigitsAction: Selector, unitSizeAction: Selector)
        -> (row: NSStackView, decimalsPopup: NSPopUpButton, intDigitsPopup: NSPopUpButton, unitSizePopup: NSPopUpButton)
    {
        let decimalsPopup = makePopup(target: target, action: decimalsAction)
        for d in Settings.decimalsOptions {
            decimalsPopup.addItem(withTitle: decimalsOptionLabel(d))
        }

        let intDigitsPopup = makePopup(target: target, action: intDigitsAction)
        for n in Settings.intDigitsOptions {
            intDigitsPopup.addItem(withTitle: "\(n)")
        }

        let unitSizePopup = makePopup(target: target, action: unitSizeAction)
        unitSizePopup.addItem(withTitle: L("Same"))
        for size in Settings.fontSizeOptions {
            unitSizePopup.addItem(withTitle: "\(size)")
        }

        let row = makeRow(L("Decimals:"))
        row.addArrangedSubview(decimalsPopup)
        row.addArrangedSubview(makeLabel(L("Int Digits:")))
        row.addArrangedSubview(intDigitsPopup)
        row.addArrangedSubview(makeLabel(L("Unit Size:")))
        row.addArrangedSubview(unitSizePopup)
        return (row, decimalsPopup, intDigitsPopup, unitSizePopup)
    }

    /// 刷新间隔行
    func makeIntervalRow(target: AnyObject?, action: Selector)
        -> (row: NSStackView, popup: NSPopUpButton)
    {
        return makeOptionRow(
            L("Update Interval:"),
            items: Self.intervalOptions.map { $0.label },
            target: target,
            action: action
        )
    }

    // MARK: - Settings loading

    /// 载入设置到控件。子类必须重写。
    func loadSettings() {}

    /// 刷新预览。子类必须重写（若该页面无预览则不必重写）。
    func updatePreview() {}

    @objc private func settingsDidChange() {
        // 延迟到本次 runloop 结束，让"批量写入"的多条 postChange 只触发一次重载
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadFromSettings()
        }
    }

    /// 从 Settings 重新载入并刷新预览。
    ///
    /// 用 `isLoadingSettings` 标记，避免子类在 `loadSettings()` 里写设置造成回环。
    func reloadFromSettings() {
        isLoadingSettings = true
        loadSettings()
        isLoadingSettings = false
        updatePreview()
    }

    // MARK: - Font helpers

    /// 按 `fontName` 选中字体 popup 的项
    func selectFont(_ fontPopup: NSPopUpButton, name: String?, availableFonts: [String]) {
        if let name, let idx = availableFonts.firstIndex(of: name) {
            fontPopup.selectItem(at: idx + 1)
        } else {
            fontPopup.selectItem(at: 0)
        }
    }

    /// 按当前设置选中字号 popup 的项
    func selectFontSize(_ popup: NSPopUpButton, size: CGFloat) {
        let idx = Settings.fontSizeOptions.firstIndex(of: Int(size)) ?? 2
        popup.selectItem(at: idx)
    }

    /// 按当前设置选中精度相关 popup 的项
    func selectPrecision(decimals: NSPopUpButton, decimalsValue: Int,
                         intDigits: NSPopUpButton, intDigitsValue: Int,
                         unitSize: NSPopUpButton, unitSizeValue: CGFloat)
    {
        decimals.selectItem(at: Settings.decimalsOptions.firstIndex(of: decimalsValue) ?? 1)
        intDigits.selectItem(at: Settings.intDigitsOptions.firstIndex(of: intDigitsValue) ?? 0)
        if unitSizeValue > 0, let ui = Settings.fontSizeOptions.firstIndex(of: Int(unitSizeValue)) {
            unitSize.selectItem(at: ui + 1)
        } else {
            unitSize.selectItem(at: 0)
        }
    }

    /// 按当前设置选中刷新间隔 popup 的项
    func selectInterval(_ popup: NSPopUpButton, value: Double) {
        let idx = Self.intervalOptions.firstIndex(where: { $0.value == value }) ?? 5
        popup.selectItem(at: idx)
    }

    // MARK: - Settings writing helpers

    /// 写字体设置，`fontPopup` 第 0 项代表"系统等宽"（存 nil）
    func writeFont(_ fontPopup: NSPopUpButton, availableFonts: [String]) {
        let idx = fontPopup.indexOfSelectedItem
        Settings.shared.fontName = idx == 0 ? nil : availableFonts[idx - 1]
    }

    func writeFontSize(_ popup: NSPopUpButton) {
        Settings.shared.fontSize = CGFloat(Settings.fontSizeOptions[popup.indexOfSelectedItem])
    }

    func writeDecimals(_ popup: NSPopUpButton, keyPath: ReferenceWritableKeyPath<Settings, Int>) {
        Settings.shared[keyPath: keyPath] = Settings.decimalsOptions[popup.indexOfSelectedItem]
    }

    func writeIntDigits(_ popup: NSPopUpButton, keyPath: ReferenceWritableKeyPath<Settings, Int>) {
        Settings.shared[keyPath: keyPath] = Settings.intDigitsOptions[popup.indexOfSelectedItem]
    }

    func writeUnitSize(_ popup: NSPopUpButton, keyPath: ReferenceWritableKeyPath<Settings, CGFloat>) {
        let idx = popup.indexOfSelectedItem
        Settings.shared[keyPath: keyPath] = idx == 0 ? 0 : CGFloat(Settings.fontSizeOptions[idx - 1])
    }

    func writeInterval(_ popup: NSPopUpButton, keyPath: ReferenceWritableKeyPath<Settings, Double>) {
        Settings.shared[keyPath: keyPath] = Self.intervalOptions[popup.indexOfSelectedItem].value
    }

    // MARK: - Preview helpers

    /// 清空预览区域并返回它，供子类放置自定义预览内容。
    @discardableResult
    func clearPreview() -> NSView {
        for sub in previewArea.subviews {
            sub.removeFromSuperview()
        }
        return previewArea
    }

    /// 在预览区域放置一张按菜单栏高度渲染的图片（居中）。
    func setPreviewImage(_ image: NSImage) {
        clearPreview()
        let imageView = NSImageView()
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        previewArea.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: previewArea.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: previewArea.centerYAnchor),
            imageView.leadingAnchor.constraint(greaterThanOrEqualTo: previewArea.leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(lessThanOrEqualTo: previewArea.trailingAnchor, constant: -8),
            imageView.topAnchor.constraint(greaterThanOrEqualTo: previewArea.topAnchor, constant: 6),
            imageView.bottomAnchor.constraint(lessThanOrEqualTo: previewArea.bottomAnchor, constant: -6),
        ])
    }

    /// 预览框显示占位说明（组件未启用 / 硬件不可用时）
    func setPreviewMessage(_ text: String) {
        clearPreview()
        let label = makeLabel(text)
        label.textColor = .tertiaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        previewArea.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: previewArea.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: previewArea.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: previewArea.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: previewArea.trailingAnchor, constant: -8),
            label.topAnchor.constraint(greaterThanOrEqualTo: previewArea.topAnchor, constant: 6),
            label.bottomAnchor.constraint(lessThanOrEqualTo: previewArea.bottomAnchor, constant: -6),
        ])
    }
}
