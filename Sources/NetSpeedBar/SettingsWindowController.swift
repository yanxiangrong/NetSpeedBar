import AppKit

final class SettingsWindowController: NSWindowController, NSWindowDelegate {

    private static var instance: SettingsWindowController?

    private var generalView: GeneralSettingsView!
    private var networkView: NetworkSettingsView!
    private var cpuView: CPUSettingsView!
    private var currentTab = "general"

    static func show() {
        if let existing = instance {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = SettingsWindowController()
        instance = controller
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        self.init(window: window)

        window.delegate = self

        generalView = GeneralSettingsView()
        networkView = NetworkSettingsView()
        cpuView = CPUSettingsView()

        setupToolbar()
        showTab("general", animate: false)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = NSToolbarItem.Identifier("general")
        window?.toolbar = toolbar
    }

    private func showTab(_ tab: String, animate: Bool = true) {
        currentTab = tab
        let newView: NSView
        switch tab {
        case "network": newView = networkView
        case "cpu": newView = cpuView
        default: newView = generalView
        }

        let contentSize = newView.fittingSize
        let newSize = NSSize(width: max(420, contentSize.width + 40), height: contentSize.height + 40)

        guard let window = window else { return }

        let oldFrame = window.frame
        var newFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: newSize))
        newFrame.origin.x = oldFrame.origin.x
        newFrame.origin.y = oldFrame.maxY - newFrame.height

        window.contentView = newView
        window.setFrame(newFrame, display: true, animate: animate)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Self.instance = nil
    }
}

extension SettingsWindowController: NSToolbarDelegate {

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu")]
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("general"), .init("network"), .init("cpu")]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier.rawValue {
        case "general":
            item.label = "General"
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "General")
            item.target = self
            item.action = #selector(toolbarItemClicked(_:))
        case "network":
            item.label = "Network"
            item.image = NSImage(systemSymbolName: "network", accessibilityDescription: "Network")
            item.target = self
            item.action = #selector(toolbarItemClicked(_:))
        case "cpu":
            item.label = "CPU"
            item.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: "CPU")
            item.target = self
            item.action = #selector(toolbarItemClicked(_:))
        default:
            return nil
        }
        return item
    }

    @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
        showTab(sender.itemIdentifier.rawValue)
    }
}
