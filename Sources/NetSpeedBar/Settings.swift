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

/// 正在播放组件：歌名/进度条区域的对齐方式
enum NowPlayingTextAlign: Int, CaseIterable {
    case left = 0        // 靠左
    case center = 1      // 居中
    case right = 2       // 靠右
    case justified = 3   // 两端对齐（拉伸字间距填满区域）
}

/// 进度条两侧的时间显示：播放时间 / 总时长 / 剩余时间 / 不显示
enum NowPlayingTimeMode: Int, CaseIterable {
    case elapsed = 0   // 播放时间
    case duration = 1  // 总时长
    case remaining = 2 // 剩余时间
    case hidden = 3    // 不显示
}

/// 进度条颜色
enum NowPlayingProgressColor: Int, CaseIterable {
    case accent = 0   // 主题强调色
    case custom = 1   // 自定义颜色
    case white = 2    // 纯白
}

/// 两栏布局中进度条所在行：下栏（歌名在上） / 上栏（歌名在下）
enum NowPlayingProgressPos: Int, CaseIterable {
    case bottom = 0
    case top = 1
}

/// 进度条布局：时间在进度条两侧（标准 2px） / 时间在进度条上方（细 1px）
enum NowPlayingProgressLayout: Int, CaseIterable {
    case beside = 0   // 老布局：时间在进度条两侧
    case above = 1    // 新布局：时间在进度条上方，进度条细
}

/// 超长歌名处理：省略号 / 滚动
enum NowPlayingOverflow: Int, CaseIterable {
    case ellipsis = 0
    case scroll = 1
}

/// 无封面时封面槽的处理：显示默认图 / 收起该位置
enum NowPlayingArtworkFallback: Int, CaseIterable {
    case placeholder = 0  // 显示默认封面图
    case collapse = 1     // 不占位置
}

enum CPUDisplayMode: Int, CaseIterable {
    case coreGrid = 0
    case percentage = 1
}

enum CoreColorStyle: Int, CaseIterable {
    case fill = 0
    case gradient = 1
}

enum PowerPercentStyle: Int, CaseIterable {
    case batteryIcon = 0
    case percentage = 1
}

/// 电池图标右边缘样式：直角 或 斜切（更炫酷）
enum BatteryEdgeStyle: Int, CaseIterable {
    case straight = 0
    case slanted = 1
}

/// 充电器图标样式
enum ChargingIconStyle: Int, CaseIterable {
    case bolt = 0       // 竖向闪电（默认，经典）
    case boltH = 1      // 横向闪电
    case plug = 2       // 插头侧视图
    case plugFront = 3  // 插头正面视图（Windows 风格）
    case none = 4       // 不显示充电图标
    case chevrons = 5   // 双箭头能量流 ▸▸
    case magSafe = 6    // MagSafe 磁吸头
    case plus = 7       // 极简加号 +
    case doubleBolt = 8 // 双闪电（快充风格）
    case dot = 9        // 实心圆点 ●
    case ring = 10      // 空心圆环 ◎
    case usbc = 11      // USB-C 接口
}

/// 充电图标位置与融合方式
enum ChargingIconPosition: Int, CaseIterable {
    case trailing = 0        // 电池右侧（默认）
    case leading = 1         // 电池左侧（对齐功率符号列）
    case overlay = 2         // 电池内嵌反色（零额外宽度）
    case replaceTerminal = 3 // 替代正极端子
    case frameOnly = 4       // 仅外框变化（无独立图标）
}

/// 充电动效样式
enum ChargingAnimationStyle: Int, CaseIterable {
    case none = 0     // 无动画（默认，省电）
    case shimmer = 1  // 流光扫过电池填充区
    case flow = 2     // 图标相位流动/呼吸
}

/// 输入法菜单栏图标样式：与系统一致 或 我们自定义的缩写
enum IMEIconStyle: Int, CaseIterable {
    case system = 0   // 与系统菜单栏输入法图标一致
    case custom = 1   // 自定义缩写（A/拼/中/あ…）
}

enum PowerMetric: Int, CaseIterable {
    case battery = 0     // 电池充/放电功率
    case adapter = 1     // 充电器（适配器）输入功率
    case system = 2      // 整机实时负载
}

enum WiFiSignalStyle: Int, CaseIterable {
    case bars = 0
    case percent = 1
    case dBm = 2
    case hidden = 3      // 不显示信号数值/格数文本
}

/// Wi-Fi 图标风格：自绘同心弧 或 实心扇形（系统风格）
enum WiFiIconStyle: Int, CaseIterable {
    case arcs = 0        // 现有同心弧
    case filledFan = 1   // 实心扇形（系统/WP 风格）
    case cornerDot = 2   // Windows 风格：圆点在左下角、扇形向右上展开
}

/// Wi-Fi 图标垂直对齐（横向布局下相对数值的对齐方式）
enum WiFiIconAlign: Int, CaseIterable {
    case center = 0      // 垂直居中
    case bottom = 1      // 向下对齐（与数值基线/底部对齐）
}

/// Proxy 速度显示模式
enum ProxyDisplayMode: Int, CaseIterable {
    case upDown = 0      // 分别显示上行/下行
    case combined = 1    // 合并总速度（上+下）
}

enum VolumeValueStyle: Int, CaseIterable {
    case percent = 0
    case bar = 1
    case hidden = 2
}

enum ProxyControllerMode: Int, CaseIterable {
    case unixSocket = 0
    case tcp = 1
}

/// 应用界面语言。system 表示跟随系统（回落英文）。
enum AppLanguage: String, CaseIterable {
    case system = "system"
    case english = "en"
    case chinese = "zh"
}

extension Notification.Name {
    static let settingsDidChange = Notification.Name("SettingsDidChange")
}

final class Settings {

    static let shared = Settings()

    /// 各组件字体大小的可选项（菜单栏空间有限，上限 24）
    static let fontSizeOptions: [Int] = [7, 8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24]

    /// 小数位可选项（-1 = 自动精度：整数<10 显示 1 位小数，否则整数；恒为 3 字符宽，最大 999）
    static let decimalsOptions: [Int] = [-1, 0, 1, 2, 3]

    /// 整数最小位数可选项（1 = 不补齐；>1 时前面补空格右对齐）
    static let intDigitsOptions: [Int] = [1, 2, 3, 4, 5]

    /// CPU 核心网格块宽度可选项（像素）
    static let coreWidthOptions: [Int] = [2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 18, 20]

    /// 图标缩放可选项（label, 倍数）
    static let iconScaleOptions: [(label: String, value: CGFloat)] = [
        ("50%", 0.5), ("75%", 0.75), ("100%", 1.0), ("125%", 1.25),
        ("150%", 1.5), ("175%", 1.75), ("200%", 2.0),
    ]

    private let defaults = UserDefaults.standard

    private init() {
        migrateOldKeys()
    }

    func registerDefaults() {
        defaults.register(defaults: [
            "componentOrder": ["network", "cpu", "power", "clock", "wifi", "volume", "proxy", "ime", "audioVisualizer", "nowPlaying"],
            "separateComponents": false,
            "appLanguage": AppLanguage.system.rawValue,
            "symbolStyle": SymbolStyle.arrow.rawValue,
            "customUpSymbol": "↑",
            "customDownSymbol": "↓",
            "blinkEnabled": true,
            "blinkSpeed": 2,
            "layoutStyle": LayoutStyle.vertical.rawValue,
            "fontSize": 9.0,
            "networkDecimals": 1,
            "networkIntDigits": 1,
            "networkUnitFontSize": 0.0,
            "componentGap": 4.0,
            "unitGap": 2.0,
            "sectionGap": 8.0,
            "systemItemSpacing": -1,
            "updateInterval": 2.0,
            "showNetwork": true,
            "showCPU": false,
            "cpuDisplayMode": CPUDisplayMode.coreGrid.rawValue,
            "coreColorStyle": CoreColorStyle.fill.rawValue,
            "cpuUpdateInterval": 5.0,
            "cpuFontSize": 9.0,
            "cpuDecimals": 0,
            "cpuIntDigits": 1,
            "cpuUnitFontSize": 0.0,
            "coreGridRows": 2,
            "cpuPCoreWidth": 6,
            "cpuECoreWidth": 4,
            "showPower": false,
            "powerUpdateInterval": 5.0,
            "powerFontSize": 9.0,
            "powerDecimals": 1,
            "powerIntDigits": 1,
            "powerUnitFontSize": 0.0,
            "powerPercentStyle": PowerPercentStyle.batteryIcon.rawValue,
            "powerMetric": PowerMetric.battery.rawValue,
            "batteryShowTerminal": true,
            "batteryRoundedCorners": false,
            "batteryEdgeStyle": BatteryEdgeStyle.straight.rawValue,
            "batteryColorWhenLow": true,
            "batteryColorWhenCharging": false,
            "chargingIconStyle": ChargingIconStyle.bolt.rawValue,
            "chargingIconPosition": ChargingIconPosition.trailing.rawValue,
            "chargingDualState": false,
            "chargingPowerScale": false,
            "chargingAnimationStyle": ChargingAnimationStyle.none.rawValue,
            // Clock
            "showClock": false,
            "clockUse24Hour": DateFormatter.usesLocale24Hour,
            "clockShowAMPM": true,
            "clockShowWeekday": true,
            "clockShowDate": true,
            "clockShowSeconds": false,
            "clockFlashSeparator": false,
            "clockLayoutStyle": LayoutStyle.vertical.rawValue,
            "clockFontSize": 9.0,
            "clockCustomFormat": "",
            // Wi-Fi
            "showWiFi": false,
            "wifiSignalStyle": WiFiSignalStyle.bars.rawValue,
            "wifiIconStyle": WiFiIconStyle.arcs.rawValue,
            "wifiShowIcon": true,
            "wifiLayoutStyle": LayoutStyle.vertical.rawValue,
            "wifiIconAlign": WiFiIconAlign.center.rawValue,
            "wifiUpdateInterval": 5.0,
            "wifiFontSize": 9.0,
            "wifiDecimals": 0,
            "wifiIntDigits": 1,
            "wifiUnitFontSize": 0.0,
            "wifiIconScale": 1.0,
            // Volume
            "showVolume": false,
            "volumeValueStyle": VolumeValueStyle.percent.rawValue,
            "volumeShowIcon": true,
            "volumeLayoutStyle": LayoutStyle.vertical.rawValue,
            "volumeUpdateInterval": 2.0,
            "volumeFontSize": 9.0,
            "volumeDecimals": 0,
            "volumeIntDigits": 1,
            "volumeUnitFontSize": 0.0,
            "volumeIconScale": 1.0,
            // Proxy
            "showProxy": false,
            "proxyControllerMode": ProxyControllerMode.unixSocket.rawValue,
            "proxyDisplayMode": ProxyDisplayMode.upDown.rawValue,
            "proxySocketPath": "/tmp/verge/verge-mihomo.sock",
            "proxyControllerURL": "http://127.0.0.1:9090",
            "proxySecret": "",
            "proxyConnectionsInterval": 2.0,
            "proxyFontSize": 9.0,
            "proxyDecimals": 1,
            "proxyIntDigits": 1,
            "proxyUnitFontSize": 0.0,
            "proxyHideWhenOffline": false,
            "proxyShowLabel": false,
            "proxyShowModeIcon": false,
            // IME (输入法)
            "showIME": false,
            "imeShowLabel": true,
            "imeLayoutStyle": LayoutStyle.horizontal.rawValue,
            "imeFontSize": 9.0,
            "imeIconStyle": IMEIconStyle.custom.rawValue,
            // Audio Visualizer (音频频谱)
            "showAudioVisualizer": false,
            "audioVisualizerStyle": AudioVisualizerStyle.spectrum.rawValue,
            "audioVisualizerColorMode": AudioColorMode.system.rawValue,
            "audioVisualizerBands": 24,
            "audioVisualizerWidth": 80.0,
            "audioVisualizerSensitivity": 1.2,
            "audioVisualizerAutoGain": true,
            "audioVisualizerFPS": 30,
            // Now Playing (正在播放)
            "showNowPlaying": false,
            "nowPlayingHideWhenIdle": true,
            "nowPlayingFontName": "",
            "nowPlayingFontSize": 9.0,
            "nowPlayingShowArtwork": true,
            "nowPlayingArtworkFallback": NowPlayingArtworkFallback.placeholder.rawValue,
            "nowPlayingShowProgress": true,
            "nowPlayingTextWidth": 84.0,
            "nowPlayingTextAlign": NowPlayingTextAlign.left.rawValue,
            "nowPlayingLeftTime": NowPlayingTimeMode.hidden.rawValue,
            "nowPlayingRightTime": NowPlayingTimeMode.hidden.rawValue,
            "nowPlayingProgressPos": NowPlayingProgressPos.bottom.rawValue,
            "nowPlayingProgressLayout": NowPlayingProgressLayout.beside.rawValue,
            "nowPlayingProgressColor": NowPlayingProgressColor.accent.rawValue,
            "nowPlayingProgressCustomColor": "#FF9F0A",
            "nowPlayingOverflow": NowPlayingOverflow.ellipsis.rawValue,
            "nowPlayingLyricsEnabled": false,
            "nowPlayingLyricsPort": 27699,
            "nowPlayingLyricsKaraoke": true,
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

    var appLanguage: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "appLanguage"); postChange() }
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

    /// 每个组件独立的布局方向。未显式设置时回退到共享的 layoutStyle，
    /// 以保留旧版本用户的既有选择。
    private func componentLayout(_ key: String) -> LayoutStyle {
        if let raw = defaults.object(forKey: key) as? Int, let style = LayoutStyle(rawValue: raw) {
            return style
        }
        return layoutStyle
    }

    var networkLayoutStyle: LayoutStyle {
        get { componentLayout("networkLayoutStyle") }
        set { defaults.set(newValue.rawValue, forKey: "networkLayoutStyle"); postChange() }
    }

    var cpuLayoutStyle: LayoutStyle {
        get { componentLayout("cpuLayoutStyle") }
        set { defaults.set(newValue.rawValue, forKey: "cpuLayoutStyle"); postChange() }
    }

    var powerLayoutStyle: LayoutStyle {
        get { componentLayout("powerLayoutStyle") }
        set { defaults.set(newValue.rawValue, forKey: "powerLayoutStyle"); postChange() }
    }

    var proxyLayoutStyle: LayoutStyle {
        get { componentLayout("proxyLayoutStyle") }
        set { defaults.set(newValue.rawValue, forKey: "proxyLayoutStyle"); postChange() }
    }

    var fontName: String? {
        get { defaults.string(forKey: "fontName") }
        set { defaults.set(newValue, forKey: "fontName"); postChange() }
    }

    var fontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "fontSize")) }
        set { defaults.set(Double(newValue), forKey: "fontSize"); postChange() }
    }

    var networkDecimals: Int {
        get { defaults.integer(forKey: "networkDecimals") }
        set { defaults.set(newValue, forKey: "networkDecimals"); postChange() }
    }
    var networkIntDigits: Int {
        get { max(1, defaults.integer(forKey: "networkIntDigits")) }
        set { defaults.set(newValue, forKey: "networkIntDigits"); postChange() }
    }

    var networkUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "networkUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "networkUnitFontSize"); postChange() }
    }

    var componentGap: CGFloat {
        get { CGFloat(defaults.double(forKey: "componentGap")) }
        set { defaults.set(Double(newValue), forKey: "componentGap"); postChange() }
    }

    var unitGap: CGFloat {
        get { CGFloat(defaults.double(forKey: "unitGap")) }
        set { defaults.set(Double(newValue), forKey: "unitGap"); postChange() }
    }

    var sectionGap: CGFloat {
        get { CGFloat(defaults.double(forKey: "sectionGap")) }
        set { defaults.set(Double(newValue), forKey: "sectionGap"); postChange() }
    }

    /// macOS 系统菜单栏项间距（写入全局域 NSStatusItemSpacing / NSStatusItemSelectionPadding）。
    /// -1 表示不覆盖系统默认值。修改后需注销/重启菜单栏才生效。
    var systemItemSpacing: Int {
        get {
            if defaults.object(forKey: "systemItemSpacing") == nil { return -1 }
            return defaults.integer(forKey: "systemItemSpacing")
        }
        set {
            defaults.set(newValue, forKey: "systemItemSpacing")
            Settings.applySystemItemSpacing(newValue)
            postChange()
        }
    }

    /// 将系统菜单栏项间距写入全局域（等价于 `defaults -currentHost write -globalDomain ...`）。
    /// value < 0 时移除覆盖，恢复系统默认。修改后需注销/重启菜单栏才生效。
    ///
    /// 注意：必须写入 kCFPreferencesAnyApplication + kCFPreferencesCurrentHost，
    /// 而不是本应用自己的域——macOS 仅从 currentHost 全局域读取这两个键。
    static func applySystemItemSpacing(_ value: Int) {
        let keys = ["NSStatusItemSpacing", "NSStatusItemSelectionPadding"]
        for key in keys {
            let cfValue: CFNumber? = value < 0 ? nil : value as CFNumber
            CFPreferencesSetValue(
                key as CFString,
                cfValue,
                kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesCurrentHost
            )
        }
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
    }

    var updateInterval: Double {
        get { defaults.double(forKey: "updateInterval") }
        set { defaults.set(newValue, forKey: "updateInterval"); postChange() }
    }

    // MARK: - Network Settings

    var showNetwork: Bool {
        get { defaults.bool(forKey: "showNetwork") }
        set { defaults.set(newValue, forKey: "showNetwork"); postChange() }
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

    var cpuDecimals: Int {
        get { defaults.integer(forKey: "cpuDecimals") }
        set { defaults.set(newValue, forKey: "cpuDecimals"); postChange() }
    }
    var cpuIntDigits: Int {
        get { max(1, defaults.integer(forKey: "cpuIntDigits")) }
        set { defaults.set(newValue, forKey: "cpuIntDigits"); postChange() }
    }

    var cpuUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "cpuUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "cpuUnitFontSize"); postChange() }
    }

    var coreGridRows: Int {
        get { max(1, defaults.integer(forKey: "coreGridRows")) }
        set { defaults.set(newValue, forKey: "coreGridRows"); postChange() }
    }
    var cpuPCoreWidth: Int {
        get { let v = defaults.integer(forKey: "cpuPCoreWidth"); return v > 0 ? v : 6 }
        set { defaults.set(newValue, forKey: "cpuPCoreWidth"); postChange() }
    }
    var cpuECoreWidth: Int {
        get { let v = defaults.integer(forKey: "cpuECoreWidth"); return v > 0 ? v : 4 }
        set { defaults.set(newValue, forKey: "cpuECoreWidth"); postChange() }
    }

    // MARK: - Power Settings

    var showPower: Bool {
        get { defaults.bool(forKey: "showPower") }
        set { defaults.set(newValue, forKey: "showPower"); postChange() }
    }

    var powerUpdateInterval: Double {
        get { defaults.double(forKey: "powerUpdateInterval") }
        set { defaults.set(newValue, forKey: "powerUpdateInterval"); postChange() }
    }

    var powerFontName: String? {
        get { defaults.string(forKey: "powerFontName") }
        set { defaults.set(newValue, forKey: "powerFontName"); postChange() }
    }

    var powerFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "powerFontSize")) }
        set { defaults.set(Double(newValue), forKey: "powerFontSize"); postChange() }
    }

    var powerDecimals: Int {
        get { defaults.integer(forKey: "powerDecimals") }
        set { defaults.set(newValue, forKey: "powerDecimals"); postChange() }
    }
    var powerIntDigits: Int {
        get { max(1, defaults.integer(forKey: "powerIntDigits")) }
        set { defaults.set(newValue, forKey: "powerIntDigits"); postChange() }
    }

    var powerUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "powerUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "powerUnitFontSize"); postChange() }
    }

    var powerPercentStyle: PowerPercentStyle {
        get { PowerPercentStyle(rawValue: defaults.integer(forKey: "powerPercentStyle")) ?? .batteryIcon }
        set { defaults.set(newValue.rawValue, forKey: "powerPercentStyle"); postChange() }
    }

    var powerMetric: PowerMetric {
        get { PowerMetric(rawValue: defaults.integer(forKey: "powerMetric")) ?? .battery }
        set { defaults.set(newValue.rawValue, forKey: "powerMetric"); postChange() }
    }

    var batteryShowTerminal: Bool {
        get { defaults.bool(forKey: "batteryShowTerminal") }
        set { defaults.set(newValue, forKey: "batteryShowTerminal"); postChange() }
    }

    var batteryRoundedCorners: Bool {
        get { defaults.bool(forKey: "batteryRoundedCorners") }
        set { defaults.set(newValue, forKey: "batteryRoundedCorners"); postChange() }
    }

    /// 电池图标右边缘样式（直角 / 斜切）
    var batteryEdgeStyle: BatteryEdgeStyle {
        get { BatteryEdgeStyle(rawValue: defaults.integer(forKey: "batteryEdgeStyle")) ?? .straight }
        set { defaults.set(newValue.rawValue, forKey: "batteryEdgeStyle"); postChange() }
    }

    /// 电量低时电池填充显示红色（与 macOS 一致；低电量模式下为橙色）
    var batteryColorWhenLow: Bool {
        get { defaults.bool(forKey: "batteryColorWhenLow") }
        set { defaults.set(newValue, forKey: "batteryColorWhenLow"); postChange() }
    }

    /// 充电时电池填充显示绿色
    var batteryColorWhenCharging: Bool {
        get { defaults.bool(forKey: "batteryColorWhenCharging") }
        set { defaults.set(newValue, forKey: "batteryColorWhenCharging"); postChange() }
    }

    var chargingIconStyle: ChargingIconStyle {
        get { ChargingIconStyle(rawValue: defaults.integer(forKey: "chargingIconStyle")) ?? .bolt }
        set { defaults.set(newValue.rawValue, forKey: "chargingIconStyle"); postChange() }
    }

    /// 充电图标位置与融合方式
    var chargingIconPosition: ChargingIconPosition {
        get { ChargingIconPosition(rawValue: defaults.integer(forKey: "chargingIconPosition")) ?? .trailing }
        set { defaults.set(newValue.rawValue, forKey: "chargingIconPosition"); postChange() }
    }

    /// 双态切换：已接电源但未充电（满电/限充）时自动显示插头/圆环
    var chargingDualState: Bool {
        get { defaults.bool(forKey: "chargingDualState") }
        set { defaults.set(newValue, forKey: "chargingDualState"); postChange() }
    }

    /// 按充电功率分级（<10W 细/单，≥45W 粗/双）
    var chargingPowerScale: Bool {
        get { defaults.bool(forKey: "chargingPowerScale") }
        set { defaults.set(newValue, forKey: "chargingPowerScale"); postChange() }
    }

    /// 充电动效样式
    var chargingAnimationStyle: ChargingAnimationStyle {
        get { ChargingAnimationStyle(rawValue: defaults.integer(forKey: "chargingAnimationStyle")) ?? .none }
        set { defaults.set(newValue.rawValue, forKey: "chargingAnimationStyle"); postChange() }
    }

    // MARK: - Clock Settings

    var showClock: Bool {
        get { defaults.bool(forKey: "showClock") }
        set { defaults.set(newValue, forKey: "showClock"); postChange() }
    }
    var clockUse24Hour: Bool {
        get { defaults.bool(forKey: "clockUse24Hour") }
        set { defaults.set(newValue, forKey: "clockUse24Hour"); postChange() }
    }
    var clockShowAMPM: Bool {
        get { defaults.bool(forKey: "clockShowAMPM") }
        set { defaults.set(newValue, forKey: "clockShowAMPM"); postChange() }
    }
    var clockShowWeekday: Bool {
        get { defaults.bool(forKey: "clockShowWeekday") }
        set { defaults.set(newValue, forKey: "clockShowWeekday"); postChange() }
    }
    var clockShowDate: Bool {
        get { defaults.bool(forKey: "clockShowDate") }
        set { defaults.set(newValue, forKey: "clockShowDate"); postChange() }
    }
    var clockShowSeconds: Bool {
        get { defaults.bool(forKey: "clockShowSeconds") }
        set { defaults.set(newValue, forKey: "clockShowSeconds"); postChange() }
    }
    var clockFlashSeparator: Bool {
        get { defaults.bool(forKey: "clockFlashSeparator") }
        set { defaults.set(newValue, forKey: "clockFlashSeparator"); postChange() }
    }
    var clockLayoutStyle: LayoutStyle {
        get { LayoutStyle(rawValue: defaults.integer(forKey: "clockLayoutStyle")) ?? .vertical }
        set { defaults.set(newValue.rawValue, forKey: "clockLayoutStyle"); postChange() }
    }
    var clockFontName: String? {
        get { defaults.string(forKey: "clockFontName") }
        set { defaults.set(newValue, forKey: "clockFontName"); postChange() }
    }
    var clockFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "clockFontSize")) }
        set { defaults.set(Double(newValue), forKey: "clockFontSize"); postChange() }
    }
    var clockCustomFormat: String {
        get { defaults.string(forKey: "clockCustomFormat") ?? "" }
        set { defaults.set(newValue, forKey: "clockCustomFormat"); postChange() }
    }

    // MARK: - Wi-Fi Settings

    var showWiFi: Bool {
        get { defaults.bool(forKey: "showWiFi") }
        set { defaults.set(newValue, forKey: "showWiFi"); postChange() }
    }
    var wifiSignalStyle: WiFiSignalStyle {
        get { WiFiSignalStyle(rawValue: defaults.integer(forKey: "wifiSignalStyle")) ?? .bars }
        set { defaults.set(newValue.rawValue, forKey: "wifiSignalStyle"); postChange() }
    }
    var wifiIconStyle: WiFiIconStyle {
        get { WiFiIconStyle(rawValue: defaults.integer(forKey: "wifiIconStyle")) ?? .arcs }
        set { defaults.set(newValue.rawValue, forKey: "wifiIconStyle"); postChange() }
    }
    var wifiShowIcon: Bool {
        get { defaults.bool(forKey: "wifiShowIcon") }
        set { defaults.set(newValue, forKey: "wifiShowIcon"); postChange() }
    }
    var wifiLayoutStyle: LayoutStyle {
        get { LayoutStyle(rawValue: defaults.integer(forKey: "wifiLayoutStyle")) ?? .vertical }
        set { defaults.set(newValue.rawValue, forKey: "wifiLayoutStyle"); postChange() }
    }
    var wifiIconAlign: WiFiIconAlign {
        get { WiFiIconAlign(rawValue: defaults.integer(forKey: "wifiIconAlign")) ?? .center }
        set { defaults.set(newValue.rawValue, forKey: "wifiIconAlign"); postChange() }
    }
    var wifiUpdateInterval: Double {
        get { defaults.double(forKey: "wifiUpdateInterval") }
        set { defaults.set(newValue, forKey: "wifiUpdateInterval"); postChange() }
    }
    var wifiFontName: String? {
        get { defaults.string(forKey: "wifiFontName") }
        set { defaults.set(newValue, forKey: "wifiFontName"); postChange() }
    }
    var wifiFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "wifiFontSize")) }
        set { defaults.set(Double(newValue), forKey: "wifiFontSize"); postChange() }
    }

    var wifiDecimals: Int {
        get { defaults.integer(forKey: "wifiDecimals") }
        set { defaults.set(newValue, forKey: "wifiDecimals"); postChange() }
    }
    var wifiIntDigits: Int {
        get { max(1, defaults.integer(forKey: "wifiIntDigits")) }
        set { defaults.set(newValue, forKey: "wifiIntDigits"); postChange() }
    }

    var wifiUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "wifiUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "wifiUnitFontSize"); postChange() }
    }
    /// Wi-Fi 图标相对默认大小的缩放倍数（0.5…2.0）
    var wifiIconScale: CGFloat {
        get { let v = CGFloat(defaults.double(forKey: "wifiIconScale")); return v <= 0 ? 1.0 : v }
        set { defaults.set(Double(newValue), forKey: "wifiIconScale"); postChange() }
    }

    // MARK: - Volume Settings

    var showVolume: Bool {
        get { defaults.bool(forKey: "showVolume") }
        set { defaults.set(newValue, forKey: "showVolume"); postChange() }
    }
    var volumeValueStyle: VolumeValueStyle {
        get { VolumeValueStyle(rawValue: defaults.integer(forKey: "volumeValueStyle")) ?? .percent }
        set { defaults.set(newValue.rawValue, forKey: "volumeValueStyle"); postChange() }
    }
    var volumeShowIcon: Bool {
        get { defaults.bool(forKey: "volumeShowIcon") }
        set { defaults.set(newValue, forKey: "volumeShowIcon"); postChange() }
    }
    var volumeLayoutStyle: LayoutStyle {
        get { LayoutStyle(rawValue: defaults.integer(forKey: "volumeLayoutStyle")) ?? .vertical }
        set { defaults.set(newValue.rawValue, forKey: "volumeLayoutStyle"); postChange() }
    }
    var volumeUpdateInterval: Double {
        get { defaults.double(forKey: "volumeUpdateInterval") }
        set { defaults.set(newValue, forKey: "volumeUpdateInterval"); postChange() }
    }
    var volumeFontName: String? {
        get { defaults.string(forKey: "volumeFontName") }
        set { defaults.set(newValue, forKey: "volumeFontName"); postChange() }
    }
    var volumeFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "volumeFontSize")) }
        set { defaults.set(Double(newValue), forKey: "volumeFontSize"); postChange() }
    }

    var volumeDecimals: Int {
        get { defaults.integer(forKey: "volumeDecimals") }
        set { defaults.set(newValue, forKey: "volumeDecimals"); postChange() }
    }
    var volumeIntDigits: Int {
        get { max(1, defaults.integer(forKey: "volumeIntDigits")) }
        set { defaults.set(newValue, forKey: "volumeIntDigits"); postChange() }
    }

    var volumeUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "volumeUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "volumeUnitFontSize"); postChange() }
    }
    /// 音量图标相对默认大小的缩放倍数（0.5…2.0）
    var volumeIconScale: CGFloat {
        get { let v = CGFloat(defaults.double(forKey: "volumeIconScale")); return v <= 0 ? 1.0 : v }
        set { defaults.set(Double(newValue), forKey: "volumeIconScale"); postChange() }
    }

    // MARK: - Proxy Settings

    var showProxy: Bool {
        get { defaults.bool(forKey: "showProxy") }
        set { defaults.set(newValue, forKey: "showProxy"); postChange() }
    }
    var proxyControllerMode: ProxyControllerMode {
        get { ProxyControllerMode(rawValue: defaults.integer(forKey: "proxyControllerMode")) ?? .unixSocket }
        set { defaults.set(newValue.rawValue, forKey: "proxyControllerMode"); postChange() }
    }
    var proxyDisplayMode: ProxyDisplayMode {
        get { ProxyDisplayMode(rawValue: defaults.integer(forKey: "proxyDisplayMode")) ?? .upDown }
        set { defaults.set(newValue.rawValue, forKey: "proxyDisplayMode"); postChange() }
    }
    var proxySocketPath: String {
        get { defaults.string(forKey: "proxySocketPath") ?? "/tmp/verge/verge-mihomo.sock" }
        set { defaults.set(newValue, forKey: "proxySocketPath"); postChange() }
    }
    var proxyControllerURL: String {
        get { defaults.string(forKey: "proxyControllerURL") ?? "http://127.0.0.1:9090" }
        set { defaults.set(newValue, forKey: "proxyControllerURL"); postChange() }
    }
    var proxySecret: String {
        get { defaults.string(forKey: "proxySecret") ?? "" }
        set { defaults.set(newValue, forKey: "proxySecret"); postChange() }
    }
    var proxyConnectionsInterval: Double {
        get { defaults.double(forKey: "proxyConnectionsInterval") }
        set { defaults.set(newValue, forKey: "proxyConnectionsInterval"); postChange() }
    }
    var proxyFontName: String? {
        get { defaults.string(forKey: "proxyFontName") }
        set { defaults.set(newValue, forKey: "proxyFontName"); postChange() }
    }
    var proxyFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "proxyFontSize")) }
        set { defaults.set(Double(newValue), forKey: "proxyFontSize"); postChange() }
    }

    var proxyDecimals: Int {
        get { defaults.integer(forKey: "proxyDecimals") }
        set { defaults.set(newValue, forKey: "proxyDecimals"); postChange() }
    }
    var proxyIntDigits: Int {
        get { max(1, defaults.integer(forKey: "proxyIntDigits")) }
        set { defaults.set(newValue, forKey: "proxyIntDigits"); postChange() }
    }

    var proxyUnitFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "proxyUnitFontSize")) }
        set { defaults.set(Double(newValue), forKey: "proxyUnitFontSize"); postChange() }
    }
    var proxyHideWhenOffline: Bool {
        get { defaults.bool(forKey: "proxyHideWhenOffline") }
        set { defaults.set(newValue, forKey: "proxyHideWhenOffline"); postChange() }
    }
    /// 是否显示 "proxy" 文字标识
    var proxyShowLabel: Bool {
        get { defaults.bool(forKey: "proxyShowLabel") }
        set { defaults.set(newValue, forKey: "proxyShowLabel"); postChange() }
    }
    /// 是否显示代理模式图标（常规/系统代理/TUN）
    var proxyShowModeIcon: Bool {
        get { defaults.bool(forKey: "proxyShowModeIcon") }
        set { defaults.set(newValue, forKey: "proxyShowModeIcon"); postChange() }
    }

    // MARK: - IME Settings

    var showIME: Bool {
        get { defaults.bool(forKey: "showIME") }
        set { defaults.set(newValue, forKey: "showIME"); postChange() }
    }
    /// 是否显示输入法名称文字（关闭则仅图标/缩写）
    var imeShowLabel: Bool {
        get { defaults.bool(forKey: "imeShowLabel") }
        set { defaults.set(newValue, forKey: "imeShowLabel"); postChange() }
    }
    var imeLayoutStyle: LayoutStyle {
        get { componentLayout("imeLayoutStyle") }
        set { defaults.set(newValue.rawValue, forKey: "imeLayoutStyle"); postChange() }
    }
    var imeFontName: String? {
        get { defaults.string(forKey: "imeFontName") }
        set { defaults.set(newValue, forKey: "imeFontName"); postChange() }
    }
    var imeFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "imeFontSize")) }
        set { defaults.set(Double(newValue), forKey: "imeFontSize"); postChange() }
    }
    /// 输入法菜单栏图标样式（系统一致 / 自定义缩写）
    var imeIconStyle: IMEIconStyle {
        get { IMEIconStyle(rawValue: defaults.integer(forKey: "imeIconStyle")) ?? .custom }
        set { defaults.set(newValue.rawValue, forKey: "imeIconStyle"); postChange() }
    }

    // MARK: - Audio Visualizer Settings

    var showAudioVisualizer: Bool {
        get { defaults.bool(forKey: "showAudioVisualizer") }
        set { defaults.set(newValue, forKey: "showAudioVisualizer"); postChange() }
    }

    var audioVisualizerStyle: AudioVisualizerStyle {
        get { AudioVisualizerStyle(rawValue: defaults.integer(forKey: "audioVisualizerStyle")) ?? .spectrum }
        set { defaults.set(newValue.rawValue, forKey: "audioVisualizerStyle"); postChange() }
    }

    var audioVisualizerColorMode: AudioColorMode {
        get { AudioColorMode(rawValue: defaults.integer(forKey: "audioVisualizerColorMode")) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "audioVisualizerColorMode"); postChange() }
    }

    var audioVisualizerBands: Int {
        get {
            let b = defaults.integer(forKey: "audioVisualizerBands")
            return b > 0 ? b : 24
        }
        set { defaults.set(newValue, forKey: "audioVisualizerBands"); postChange() }
    }

    var audioVisualizerWidth: CGFloat {
        get {
            let w = defaults.double(forKey: "audioVisualizerWidth")
            return w > 0 ? CGFloat(w) : 80.0
        }
        set { defaults.set(Double(newValue), forKey: "audioVisualizerWidth"); postChange() }
    }

    var audioVisualizerSensitivity: Double {
        get {
            let s = defaults.double(forKey: "audioVisualizerSensitivity")
            return s > 0 ? s : 1.2
        }
        set { defaults.set(newValue, forKey: "audioVisualizerSensitivity"); postChange() }
    }

    var audioVisualizerAutoGain: Bool {
        get { defaults.bool(forKey: "audioVisualizerAutoGain") }
        set { defaults.set(newValue, forKey: "audioVisualizerAutoGain"); postChange() }
    }

    var audioVisualizerFPS: Int {
        get {
            let fps = defaults.integer(forKey: "audioVisualizerFPS")
            return fps > 0 ? fps : 30
        }
        set { defaults.set(newValue, forKey: "audioVisualizerFPS"); postChange() }
    }

    // MARK: - Now Playing Settings

    var showNowPlaying: Bool {
        get { defaults.bool(forKey: "showNowPlaying") }
        set { defaults.set(newValue, forKey: "showNowPlaying"); postChange() }
    }
    /// 没有播放内容时隐藏组件（否则显示占位 ♪）
    var nowPlayingHideWhenIdle: Bool {
        get { defaults.bool(forKey: "nowPlayingHideWhenIdle") }
        set { defaults.set(newValue, forKey: "nowPlayingHideWhenIdle"); postChange() }
    }
    var nowPlayingFontName: String? {
        get { defaults.string(forKey: "nowPlayingFontName") }
        set { defaults.set(newValue, forKey: "nowPlayingFontName"); postChange() }
    }
    var nowPlayingFontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "nowPlayingFontSize")) }
        set { defaults.set(Double(newValue), forKey: "nowPlayingFontSize"); postChange() }
    }
    /// 在菜单栏显示封面缩略图
    var nowPlayingShowArtwork: Bool {
        get { defaults.bool(forKey: "nowPlayingShowArtwork") }
        set { defaults.set(newValue, forKey: "nowPlayingShowArtwork"); postChange() }
    }
    /// 无封面时：显示默认图 / 收起封面位置
    var nowPlayingArtworkFallback: NowPlayingArtworkFallback {
        get { NowPlayingArtworkFallback(rawValue: defaults.integer(forKey: "nowPlayingArtworkFallback")) ?? .placeholder }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingArtworkFallback"); postChange() }
    }
    /// 在菜单栏显示播放进度条
    var nowPlayingShowProgress: Bool {
        get { defaults.bool(forKey: "nowPlayingShowProgress") }
        set { defaults.set(newValue, forKey: "nowPlayingShowProgress"); postChange() }
    }
    /// 歌名/进度条区域固定宽度（像素）。固定后组件总宽不再随歌名长短跳动。
    var nowPlayingTextWidth: CGFloat {
        get {
            let v = defaults.double(forKey: "nowPlayingTextWidth")
            return v >= 30 && v <= 400 ? CGFloat(v) : 84
        }
        set { defaults.set(Double(newValue), forKey: "nowPlayingTextWidth"); postChange() }
    }
    /// 歌名/进度条区域内文字的对齐方式
    var nowPlayingTextAlign: NowPlayingTextAlign {
        get { NowPlayingTextAlign(rawValue: defaults.integer(forKey: "nowPlayingTextAlign")) ?? .left }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingTextAlign"); postChange() }
    }
    /// 进度条左侧时间：播放时间 / 总时长 / 剩余时间 / 不显示
    var nowPlayingLeftTime: NowPlayingTimeMode {
        get { NowPlayingTimeMode(rawValue: defaults.integer(forKey: "nowPlayingLeftTime")) ?? .hidden }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingLeftTime"); postChange() }
    }
    /// 进度条右侧时间：播放时间 / 总时长 / 剩余时间 / 不显示
    var nowPlayingRightTime: NowPlayingTimeMode {
        get { NowPlayingTimeMode(rawValue: defaults.integer(forKey: "nowPlayingRightTime")) ?? .hidden }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingRightTime"); postChange() }
    }
    /// 两栏中进度条所在行：底部（歌名在上） / 顶部（歌名在下）
    var nowPlayingProgressPos: NowPlayingProgressPos {
        get { NowPlayingProgressPos(rawValue: defaults.integer(forKey: "nowPlayingProgressPos")) ?? .bottom }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingProgressPos"); postChange() }
    }
    /// 进度条布局：时间在两侧（标准 2px） / 时间在上方（细 1px）
    var nowPlayingProgressLayout: NowPlayingProgressLayout {
        get { NowPlayingProgressLayout(rawValue: defaults.integer(forKey: "nowPlayingProgressLayout")) ?? .beside }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingProgressLayout"); postChange() }
    }
    /// 进度条颜色：主题色 / 自定义 / 纯白
    var nowPlayingProgressColor: NowPlayingProgressColor {
        get { NowPlayingProgressColor(rawValue: defaults.integer(forKey: "nowPlayingProgressColor")) ?? .accent }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingProgressColor"); postChange() }
    }
    /// 进度条自定义颜色（"#RRGGBB"）
    var nowPlayingProgressCustomColor: String {
        get { defaults.string(forKey: "nowPlayingProgressCustomColor") ?? "#FF9F0A" }
        set { defaults.set(newValue, forKey: "nowPlayingProgressCustomColor"); postChange() }
    }
    /// 超长歌名处理：省略号 / 滚动
    var nowPlayingOverflow: NowPlayingOverflow {
        get { NowPlayingOverflow(rawValue: defaults.integer(forKey: "nowPlayingOverflow")) ?? .ellipsis }
        set { defaults.set(newValue.rawValue, forKey: "nowPlayingOverflow"); postChange() }
    }
    /// 是否启用本地 WebSocket 歌词服务（仅监听 127.0.0.1）
    var nowPlayingLyricsEnabled: Bool {
        get { defaults.bool(forKey: "nowPlayingLyricsEnabled") }
        set { defaults.set(newValue, forKey: "nowPlayingLyricsEnabled"); postChange() }
    }
    /// 本地 WebSocket 歌词服务端口（1024...65535）
    var nowPlayingLyricsPort: Int {
        get {
            let v = defaults.integer(forKey: "nowPlayingLyricsPort")
            return (1024...65535).contains(v) ? v : 27699
        }
        set {
            let clamped = max(1024, min(65535, newValue))
            defaults.set(clamped, forKey: "nowPlayingLyricsPort")
            postChange()
        }
    }
    /// 歌词是否启用卡拉 OK 擦除填充进度效果
    var nowPlayingLyricsKaraoke: Bool {
        get { defaults.bool(forKey: "nowPlayingLyricsKaraoke") }
        set { defaults.set(newValue, forKey: "nowPlayingLyricsKaraoke"); postChange() }
    }

    // MARK: - Derived

    private var fontCache: [String: NSFont] = [:]

    private func cachedFont(name: String?, size: CGFloat, monospaced: Bool = true) -> NSFont {
        let clamped = max(6, min(size, 24))
        let key = "\(name ?? "")|\(clamped)|\(monospaced ? 1 : 0)"
        if let hit = fontCache[key] { return hit }
        let font: NSFont
        if let name = name, let custom = NSFont(name: name, size: clamped) {
            font = custom
        } else if monospaced {
            font = NSFont.monospacedSystemFont(ofSize: clamped, weight: .regular)
        } else {
            font = .systemFont(ofSize: clamped, weight: .regular)
        }
        fontCache[key] = font
        return font
    }

    var resolvedFont: NSFont { cachedFont(name: fontName, size: fontSize) }
    var resolvedCPUFont: NSFont { cachedFont(name: cpuFontName, size: cpuFontSize) }
    var resolvedPowerFont: NSFont { cachedFont(name: powerFontName, size: powerFontSize) }
    var resolvedClockFont: NSFont { cachedFont(name: clockFontName, size: clockFontSize) }
    var resolvedWiFiFont: NSFont { cachedFont(name: wifiFontName, size: wifiFontSize) }
    var resolvedVolumeFont: NSFont { cachedFont(name: volumeFontName, size: volumeFontSize) }
    var resolvedProxyFont: NSFont { cachedFont(name: proxyFontName, size: proxyFontSize) }
    var resolvedIMEFont: NSFont { cachedFont(name: imeFontName, size: imeFontSize) }
    var resolvedNowPlayingFont: NSFont { cachedFont(name: nowPlayingFontName, size: nowPlayingFontSize, monospaced: false) }

    /// 根据组件字体名与单位字号解析单位字体。unitSize<=0 表示跟随数字字号。
    private func resolveUnitFont(name: String?, unitSize: CGFloat, numberSize: CGFloat) -> NSFont {
        cachedFont(name: name, size: unitSize > 0 ? unitSize : numberSize)
    }

    var resolvedNetworkUnitFont: NSFont { resolveUnitFont(name: fontName, unitSize: networkUnitFontSize, numberSize: fontSize) }
    var resolvedCPUUnitFont: NSFont { resolveUnitFont(name: cpuFontName, unitSize: cpuUnitFontSize, numberSize: cpuFontSize) }
    var resolvedPowerUnitFont: NSFont { resolveUnitFont(name: powerFontName, unitSize: powerUnitFontSize, numberSize: powerFontSize) }
    var resolvedWiFiUnitFont: NSFont { resolveUnitFont(name: wifiFontName, unitSize: wifiUnitFontSize, numberSize: wifiFontSize) }
    var resolvedVolumeUnitFont: NSFont { resolveUnitFont(name: volumeFontName, unitSize: volumeUnitFontSize, numberSize: volumeFontSize) }
    var resolvedProxyUnitFont: NSFont { resolveUnitFont(name: proxyFontName, unitSize: proxyUnitFontSize, numberSize: proxyFontSize) }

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
        for key in ["componentOrder", "separateComponents", "componentGap", "unitGap", "sectionGap", "systemItemSpacing"] {
            defaults.removeObject(forKey: key)
        }
        Settings.applySystemItemSpacing(-1)
        postChange()
    }

    func restoreNetworkDefaults() {
        for key in ["showNetwork", "symbolStyle", "customUpSymbol", "customDownSymbol", "blinkEnabled", "blinkSpeed", "layoutStyle", "networkLayoutStyle", "fontName", "fontSize", "networkDecimals", "networkIntDigits", "networkUnitFontSize", "updateInterval"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreCPUDefaults() {
        for key in ["showCPU", "cpuDisplayMode", "coreColorStyle", "cpuUpdateInterval", "cpuFontName", "cpuFontSize", "cpuDecimals", "cpuIntDigits", "cpuUnitFontSize", "coreGridRows", "cpuPCoreWidth", "cpuECoreWidth", "cpuLayoutStyle"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restorePowerDefaults() {
        for key in ["showPower", "powerUpdateInterval", "powerFontName", "powerFontSize", "powerDecimals", "powerIntDigits", "powerUnitFontSize", "powerPercentStyle", "powerMetric", "batteryShowTerminal", "batteryRoundedCorners", "batteryEdgeStyle", "batteryColorWhenLow", "batteryColorWhenCharging", "chargingIconStyle", "chargingIconPosition", "chargingDualState", "chargingPowerScale", "chargingAnimationStyle", "powerLayoutStyle"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreClockDefaults() {
        for key in ["showClock", "clockUse24Hour", "clockShowAMPM", "clockShowWeekday", "clockShowDate", "clockShowSeconds", "clockFlashSeparator", "clockLayoutStyle", "clockFontName", "clockFontSize", "clockCustomFormat"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreWiFiDefaults() {
        for key in ["showWiFi", "wifiSignalStyle", "wifiIconStyle", "wifiShowIcon", "wifiLayoutStyle", "wifiIconAlign", "wifiUpdateInterval", "wifiFontName", "wifiFontSize", "wifiDecimals", "wifiIntDigits", "wifiUnitFontSize", "wifiIconScale"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreVolumeDefaults() {
        for key in ["showVolume", "volumeValueStyle", "volumeShowIcon", "volumeLayoutStyle", "volumeUpdateInterval", "volumeFontName", "volumeFontSize", "volumeDecimals", "volumeIntDigits", "volumeUnitFontSize", "volumeIconScale"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreProxyDefaults() {
        for key in ["showProxy", "proxyControllerMode", "proxyDisplayMode", "proxySocketPath", "proxyControllerURL", "proxySecret", "proxyConnectionsInterval", "proxyFontName", "proxyFontSize", "proxyDecimals", "proxyIntDigits", "proxyUnitFontSize", "proxyHideWhenOffline", "proxyLayoutStyle", "proxyShowLabel", "proxyShowModeIcon"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreIMEDefaults() {
        for key in ["showIME", "imeShowLabel", "imeLayoutStyle", "imeFontName", "imeFontSize", "imeIconStyle"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreAudioVisualizerDefaults() {
        for key in ["showAudioVisualizer", "audioVisualizerStyle", "audioVisualizerColorMode", "audioVisualizerBands", "audioVisualizerWidth", "audioVisualizerSensitivity", "audioVisualizerAutoGain", "audioVisualizerFPS"] {
            defaults.removeObject(forKey: key)
        }
        postChange()
    }

    func restoreNowPlayingDefaults() {
        for key in ["showNowPlaying", "nowPlayingHideWhenIdle", "nowPlayingFontName", "nowPlayingFontSize", "nowPlayingShowArtwork", "nowPlayingArtworkFallback", "nowPlayingShowProgress", "nowPlayingTextWidth", "nowPlayingTextAlign", "nowPlayingLeftTime", "nowPlayingRightTime", "nowPlayingProgressPos", "nowPlayingProgressLayout", "nowPlayingProgressColor", "nowPlayingProgressCustomColor", "nowPlayingOverflow", "nowPlayingLyricsEnabled", "nowPlayingLyricsPort", "nowPlayingLyricsKaraoke"] {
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
        // 已有用户的 componentOrder 可能缺少后加入的组件，按顺序补齐到末尾
        if var order = defaults.stringArray(forKey: "componentOrder") {
            var changed = false
            for id in ["power", "clock", "wifi", "volume", "proxy", "ime", "audioVisualizer", "nowPlaying"] where !order.contains(id) {
                order.append(id)
                changed = true
            }
            if changed {
                defaults.set(order, forKey: "componentOrder")
            }
        }
    }
}

extension NSColor {
    /// 解析 "#RRGGBB"（也接受 "#RGB"、无 # 前缀）；失败返回 nil
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }

    /// 输出 "#RRGGBB"
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#FFFFFF" }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

extension DateFormatter {
    /// 当前区域是否默认使用 24 小时制
    static var usesLocale24Hour: Bool {
        let fmt = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Locale.autoupdatingCurrent) ?? ""
        return !fmt.contains("a")
    }
}
