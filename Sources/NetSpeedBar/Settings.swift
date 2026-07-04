import AppKit

enum SymbolStyle: Int, CaseIterable {
    case arrow = 0
    case hollowDot = 1
    case solidDot = 2
    case custom = 3
    case none = 4
}

enum LayoutStyle: Int, CaseIterable {
    case vertical = 0
    case horizontal = 1
}

enum CPUDisplayMode: Int, CaseIterable {
    case coreGrid = 0
    case percentage = 1
}

enum CoreColorStyle: Int, CaseIterable {
    case fill = 0
    case gradient = 1
}

extension Notification.Name {
    static let settingsDidChange = Notification.Name("SettingsDidChange")
}

final class Settings {

    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private init() {
        migrateOldKeys()
    }

    func registerDefaults() {
        defaults.register(defaults: [
            "componentOrder": ["network", "cpu"],
            "separateComponents": false,
            "symbolStyle": SymbolStyle.arrow.rawValue,
            "customUpSymbol": "↑",
            "customDownSymbol": "↓",
            "blinkEnabled": true,
            "blinkSpeed": 1,
            "layoutStyle": LayoutStyle.vertical.rawValue,
            "fontSize": 9.0,
            "componentGap": 4.0,
            "updateInterval": 2.0,
            "showCPU": false,
            "cpuDisplayMode": CPUDisplayMode.coreGrid.rawValue,
            "coreColorStyle": CoreColorStyle.fill.rawValue,
            "cpuUpdateInterval": 2.0,
            "cpuFontSize": 9.0,
            "coreGridRows": 2,
        ])
    }

    // MARK: - General Settings

    var componentOrder: [String] {
        get { defaults.stringArray(forKey: "componentOrder") ?? ["network", "cpu"] }
        set { defaults.set(newValue, forKey: "componentOrder"); postChange() }
    }

    var separateComponents: Bool {
        get { defaults.bool(forKey: "separateComponents") }
        set { defaults.set(newValue, forKey: "separateComponents"); postChange() }
    }

    // MARK: - Network Settings

    var symbolStyle: SymbolStyle {
        get { SymbolStyle(rawValue: defaults.integer(forKey: "symbolStyle")) ?? .arrow }
        set { defaults.set(newValue.rawValue, forKey: "symbolStyle"); postChange() }
    }

    var customUpSymbol: String {
        get { defaults.string(forKey: "customUpSymbol") ?? "↑" }
        set { defaults.set(newValue, forKey: "customUpSymbol"); postChange() }
    }

    var customDownSymbol: String {
        get { defaults.string(forKey: "customDownSymbol") ?? "↓" }
        set { defaults.set(newValue, forKey: "customDownSymbol"); postChange() }
    }

    var blinkEnabled: Bool {
        get { defaults.bool(forKey: "blinkEnabled") }
        set { defaults.set(newValue, forKey: "blinkEnabled"); postChange() }
    }

    var blinkSpeed: Int {
        get { max(1, defaults.integer(forKey: "blinkSpeed")) }
        set { defaults.set(newValue, forKey: "blinkSpeed"); postChange() }
    }

    var layoutStyle: LayoutStyle {
        get { LayoutStyle(rawValue: defaults.integer(forKey: "layoutStyle")) ?? .vertical }
        set { defaults.set(newValue.rawValue, forKey: "layoutStyle"); postChange() }
    }

    var fontName: String? {
        get { defaults.string(forKey: "fontName") }
        set { defaults.set(newValue, forKey: "fontName"); postChange() }
    }

    var fontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "fontSize")) }
        set { defaults.set(Double(newValue), forKey: "fontSize"); postChange() }
    }

    var componentGap: CGFloat {
        get { CGFloat(defaults.double(forKey: "componentGap")) }
        set { defaults.set(Double(newValue), forKey: "componentGap"); postChange() }
    }

    var updateInterval: Double {
        get { defaults.double(forKey: "updateInterval") }
        set { defaults.set(newValue, forKey: "updateInterval"); postChange() }
    }

    // MARK: - CPU Settings

    var showCPU: Bool {
        get { defaults.bool(forKey: "showCPU") }
        set { defaults.set(newValue, forKey: "showCPU"); postChange() }
    }

    var cpuDisplayMode: CPUDisplayMode {
        get { CPUDisplayMode(rawValue: defaults.integer(forKey: "cpuDisplayMode")) ?? .coreGrid }
        set { defaults.set(newValue.rawValue, forKey: "cpuDisplayMode"); postChange() }
    }

    var coreColorStyle: CoreColorStyle {
        get { CoreColorStyle(rawValue: defaults.integer(forKey: "coreColorStyle")) ?? .fill }
        set { defaults.set(newValue.rawValue, forKey: "coreColorStyle"); postChange() }
    }

    var cpuUpdateInterval: Double {
        get { defaults.double(forKey: "cpuUpdateInterval") }
        set { defaults.set(newValue, forKey: "cpuUpdateInterval"); postChange() }
    }

    var cpuFontName: String? {
        get { defaults.string(forKey: "cpuFontName") }
        set { defaults.set(newValue, forKey: "cpuFontName"); postChange() }
    }

    var cpuFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "cpuFontSize")) }
        set { defaults.set(Double(newValue), forKey: "cpuFontSize"); postChange() }
    }

    var coreGridRows: Int {
        get { max(1, defaults.integer(forKey: "coreGridRows")) }
        set { defaults.set(newValue, forKey: "coreGridRows"); postChange() }
    }

    // MARK: - Derived

    var resolvedFont: NSFont {
        let size = max(6, min(fontSize, 18))
        if let name = fontName, let font = NSFont(name: name, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var resolvedCPUFont: NSFont {
        let size = max(6, min(cpuFontSize, 18))
        if let name = cpuFontName, let font = NSFont(name: name, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var resolvedSymbols: (up: String, down: String) {
        switch symbolStyle {
        case .arrow: return ("↑", "↓")
        case .hollowDot: return ("○", "○")
        case .solidDot: return ("●", "●")
        case .custom: return (customUpSymbol, customDownSymbol)
        case .none: return ("", "")
        }
    }

    var blinkActive: Bool {
        blinkEnabled && symbolStyle != .none
    }

    // MARK: - Restore Defaults

    func restoreGeneralDefaults() {
        for key in ["componentOrder", "separateComponents"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreNetworkDefaults() {
        for key in ["symbolStyle", "customUpSymbol", "customDownSymbol", "blinkEnabled", "blinkSpeed", "layoutStyle", "fontName", "fontSize", "componentGap", "updateInterval"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreCPUDefaults() {
        for key in ["showCPU", "cpuDisplayMode", "coreColorStyle", "cpuUpdateInterval", "cpuFontName", "cpuFontSize", "coreGridRows"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    // MARK: - Private

    private func postChange() {
        NotificationCenter.default.post(name: .settingsDidChange, object: nil)
    }

    private func migrateOldKeys() {
        if defaults.object(forKey: "displayMode") != nil {
            let old = defaults.integer(forKey: "displayMode")
            if old == 1 {
                defaults.set(SymbolStyle.hollowDot.rawValue, forKey: "symbolStyle")
                defaults.set(true, forKey: "blinkEnabled")
            } else {
                defaults.set(SymbolStyle.arrow.rawValue, forKey: "symbolStyle")
                defaults.set(false, forKey: "blinkEnabled")
            }
            defaults.removeObject(forKey: "displayMode")
        }
        if defaults.object(forKey: "cpuPosition") != nil {
            let pos = defaults.integer(forKey: "cpuPosition")
            if pos == 0 {
                defaults.set(["cpu", "network"], forKey: "componentOrder")
            } else {
                defaults.set(["network", "cpu"], forKey: "componentOrder")
            }
            defaults.removeObject(forKey: "cpuPosition")
        }
    }
}
