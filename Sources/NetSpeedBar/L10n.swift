import AppKit

extension Notification.Name {
    /// 界面语言变化，设置窗口据此重建视图/工具栏文案
    static let appLanguageDidChange = Notification.Name("AppLanguageDidChange")
}

/// 运行时可切换的本地化。回落英文（key 即英文文案）。
/// 用法：L("Show Wi-Fi in Menu Bar")。中文表中缺失的 key 直接回退到英文原文。
enum L10n {

    /// 当前生效语言：跟随系统时，中文区域返回 .chinese，否则 .english
    static var current: AppLanguage {
        switch Settings.shared.appLanguage {
        case .english: return .english
        case .chinese: return .chinese
        case .system:
            let code = Locale.preferredLanguages.first ?? "en"
            return code.lowercased().hasPrefix("zh") ? .chinese : .english
        }
    }

    static func string(_ key: String) -> String {
        guard current == .chinese else { return key }
        return zh[key] ?? key
    }

    // 中文映射表；未列出的 key 使用英文原文
    private static let zh: [String: String] = [
        // General / toolbar
        "General": "通用",
        "Network": "网络",
        "CPU": "处理器",
        "Power": "电源",
        "Clock": "时钟",
        "Wi-Fi": "无线网络",
        "Volume": "音量",
        "Proxy": "代理",
        "Input Source": "输入法",
        "Audio Visualizer": "音频频谱",
        "Spectrum": "频谱",
        "Language": "语言",
        "NetSpeedBar Settings": "NetSpeedBar 设置",

        // Language options
        "Follow System": "跟随系统",
        "English": "English",
        "简体中文": "简体中文",
        "Interface Language:": "界面语言：",
        "Language changes apply immediately across the app.": "语言更改会立即应用于整个应用。",

        // Common
        "Restore Defaults": "恢复默认",
        "Preview": "预览",
        "Appearance": "外观",
        "Content": "内容",
        "Permissions": "权限",
        "Layout": "布局",
        "Not available": "不可用",
        "Show network speed in the menu bar": "在菜单栏显示网络速度",
        "Font:": "字体：",
        "Size:": "字号：",
        "Decimals:": "小数位：",
        "Auto": "自动",
        "Width:": "宽度：",
        "P-Core Width:": "大核宽度：",
        "E-Core Width:": "小核宽度：",
        "Int Digits:": "整数位：",
        "Unit Size:": "单位字号：",
        "Same": "跟随数字",
        "Layout:": "布局：",
        "System Monospace": "系统等宽字体",
        "Icon + Value stacked": "图标+数值（上下）",
        "Side by side": "并排（左右）",
        "Arrow (↑↓)": "箭头 (↑↓)",
        "Hollow Dot (○)": "空心圆 (○)",
        "Solid Dot (●)": "实心圆 (●)",
        "Show icon": "显示图标",
        "Quit NetSpeedBar": "退出 NetSpeedBar",
        "Settings…": "设置…",
        "Open Settings…": "打开设置…",

        // General page
        "Component Order": "组件顺序",
        "Separate menu bar items": "分离为独立菜单栏项",
        "Drag to reorder. Toggle each component in its own tab.": "拖动可排序。在各自标签页中开关组件。",
        "Launch at Login": "登录时启动",
        "Show in menu bar:": "在菜单栏显示：",
        "Component Order:": "组件顺序：",
        "Show as separate menu bar items": "分离为独立菜单栏项",
        "Symbol Gap:": "符号间距：",
        "Unit Gap:": "单位间距：",
        "Component Gap:": "组件间距：",
        "Network Speed": "网络速度",
        "CPU Usage": "CPU 使用率",
        "Battery Power": "电池功率",
        "Proxy Speed": "代理速度",

        // Network
        "Show Network Speed": "显示网络速度",
        "Symbol Style:": "符号样式：",
        "Up:": "上行：",
        "Down:": "下行：",
        "Blink on activity": "活动时闪烁",
        "Blink when active": "活动时闪烁",
        "Blink Speed:": "闪烁速度：",
        "Blinking redraws the menu bar up to 30 times per second while traffic is active, which increases CPU usage and battery drain. Turn it off to save power.": "闪烁在有流量时每秒最多重绘菜单栏 30 次，会增加 CPU 占用和耗电。关闭可省电。",
        "Vertical": "垂直",
        "Horizontal": "水平",
        "Update Interval:": "刷新间隔：",

        // CPU
        "Show CPU in Menu Bar": "在菜单栏显示 CPU",
        "Show CPU Usage in Menu Bar": "在菜单栏显示 CPU 使用率",
        "Usage:": "使用率：",
        "Cores:": "核心数：",
        "Per-core avg.": "单核均值",
        "Display Mode:": "显示模式：",
        "Core Grid": "核心网格",
        "Percentage": "百分比",
        "Color Style:": "颜色样式：",
        "Fill": "填充",
        "Color Gradient": "渐变色",
        "Grid Rows:": "网格行数：",
        "Core Grid shows a small square for each CPU core. Percentage shows overall CPU utilization.": "核心网格为每个 CPU 核心显示一个小方块。百分比显示整体 CPU 利用率。",

        // Power
        "Show Power in Menu Bar": "在菜单栏显示电源",
        "Show Battery Power in Menu Bar": "在菜单栏显示电池功率",
        "No battery detected on this Mac. The battery power component will stay hidden.": "此 Mac 未检测到电池，电池功率组件将保持隐藏。",
        "Charging Icon:": "充电图标：",
        "Bolt": "闪电",
        "Bolt H": "横闪电",
        "Plug Side": "插头（侧视）",
        "Plug Front": "插头（正视）",
        "None": "无",
        "Output:": "输出：",
        "Open Sound Settings…": "打开声音设置…",
        "Power Source:": "电源指标：",
        "Battery": "电池",
        "Adapter": "适配器",
        "System": "整机",
        "Charge Display:": "电量显示：",
        "Battery Icon": "电池图标",
        "Show battery percentage": "显示电池百分比",
        "Show positive terminal": "显示正极端子",
        "Rounded corners": "圆角",
        "Battery Edge:": "电池边缘：",
        "Straight": "平直",
        "Slanted": "倾斜",
        "Turn red when battery is low": "电量低时变红",
        "Low Power Mode": "低电量模式",
        "Low Power Mode On": "低电量模式已开启",
        "Using Significant Energy": "正在大量耗电",
        "Open Battery Settings…": "打开电池设置…",
        "No data": "暂无数据",
        "Charge:": "电量：",
        "State:": "状态：",
        "Charging": "充电中",
        "Discharging": "放电中",
        "Shows battery power in watts (↑ charging / ↓ discharging) over the charge percentage. Power is averaged over recent samples to reduce jitter.": "在电量百分比上方显示电池功率（瓦特，↑ 充电 / ↓ 放电）。功率会对最近采样取平均以减少抖动。",

        // Clock
        "Show Clock in Menu Bar": "在菜单栏显示时钟",
        "24-Hour Time": "24 小时制",
        "Use 24-hour time": "使用 24 小时制",
        "Show AM/PM": "显示上午/下午",
        "Show AM/PM (12-hour)": "显示上午/下午（12 小时制）",
        "Show Weekday": "显示星期",
        "Show weekday": "显示星期",
        "Show Date": "显示日期",
        "Show date": "显示日期",
        "Show Seconds": "显示秒",
        "Show seconds": "显示秒",
        "Flash Separator": "冒号闪烁",
        "Flash separator (:)": "冒号（:）闪烁",
        "Two Lines": "两行",
        "One Line": "一行",
        "Custom Format:": "自定义格式：",
        "e.g. EEE HH:mm  (empty = use options)": "例如 EEE HH:mm （留空则使用上方选项）",
        "Preview: —": "预览：—",

        // Wi-Fi
        "Show Wi-Fi in Menu Bar": "在菜单栏显示 Wi-Fi",
        "No Wi-Fi hardware detected. The Wi-Fi component will stay hidden.": "未检测到 Wi-Fi 硬件，Wi-Fi 组件将保持隐藏。",
        "Wi-Fi updates automatically on system events (power, connection, signal changes).": "Wi-Fi 会在系统事件（开关、连接、信号变化）时自动更新。",
        "Denied — enable in System Settings": "已拒绝 — 请在系统设置中开启",
        "Signal Value:": "信号值：",
        "Bars": "格数",
        "Percent": "百分比",
        "dBm": "dBm",
        "Icon Only": "仅图标",
        "Icon Style:": "图标样式：",
        "Icon Size:": "图标大小：",
        "System Item Spacing:": "系统项间距：",
        "System Default": "系统默认",
        "Applies to all menu bar apps. Log out and back in for the change to fully take effect.": "作用于所有菜单栏应用。需注销并重新登录后才能完全生效。",
        "Icon Align:": "图标对齐：",
        "Center": "居中",
        "Bottom": "向下",
        "System Icon": "系统图标",
        "Custom": "自定义",
        "Arcs": "弧线",
        "Filled Fan": "实心扇形",
        "Corner Dot": "左下角圆点",
        "Show signal icon": "显示信号图标",
        "Scan Access:": "扫描权限：",
        "Request Location Access": "请求位置权限",
        "Granted": "已授权",
        "Not granted": "未授权",
        "macOS requires Location access to read nearby network names for the scan/connect menu.": "macOS 需要位置权限才能读取附近网络名称，用于扫描/连接菜单。",

        // Volume
        "Show Volume in Menu Bar": "在菜单栏显示音量",
        "No audio output device detected.": "未检测到音频输出设备。",
        "Value Style:": "数值样式：",
        "Value:": "数值：",
        "Bar": "进度条",
        "Hidden": "隐藏",
        "Show volume icon": "显示音量图标",
        "Show speaker icon": "显示扬声器图标",
        "Volume updates instantly via system listeners.": "音量通过系统监听即时更新。",

        // Proxy
        "Show Proxy in Menu Bar": "在菜单栏显示代理",
        "Show Proxy Speed in Menu Bar": "在菜单栏显示代理速度",
        "Reads live traffic from a mihomo (Clash) core via its RESTful API (e.g. Clash Verge Rev, Mihomo Party).": "通过 RESTful API 读取 mihomo (Clash) 内核的实时流量（如 Clash Verge Rev、Mihomo Party）。",
        "Connection:": "连接方式：",
        "Socket Path:": "Socket 路径：",
        "Controller URL:": "控制器地址：",
        "Secret:": "密钥：",
        "optional API secret": "可选的 API 密钥",
        "Hide component when disconnected": "未连接时隐藏组件",
        "Poll Interval:": "轮询间隔：",
        "HTTP (TCP)": "HTTP (TCP)",
        "Controller:": "控制器：",
        "Unix Socket": "Unix Socket",
        "TCP": "TCP",
        "Speed Display:": "速度显示：",
        "Up / Down": "上行/下行",
        "Combined": "合并总速度",
        "Show \"proxy\" label": "显示 “proxy” 文字标识",
        "Show mode icon": "显示模式图标",
        "Hide when offline": "离线时隐藏",
        "Rule": "规则",
        "Global": "全局",
        "Direct": "直连",

        // IME
        "Show Input Source in Menu Bar": "在菜单栏显示输入法",
        "Show input source name": "显示输入法名称",
        "Input source switches instantly on system events. Click the menu-bar item to cycle input sources.": "输入法在系统事件时即时更新。点击菜单栏项可循环切换输入法。",
        "Switch Input Source": "切换输入法",
        "Show Emoji & Symbols": "显示表情与符号",
        "Show Keyboard Viewer": "显示虚拟键盘",
        "Open Keyboard Settings…": "打开键盘设置…",
        "Current:": "当前：",

        // Audio Visualizer
        "Show Audio Visualizer in Menu Bar": "在菜单栏显示音频频谱",
        "Visualizer Style:": "频谱样式：",
        "Bands:": "频段数：",
        "Width (px):": "宽度 (像素)：",
        "Sensitivity:": "灵敏度：",
        "Color Mode:": "色彩模式：",
        "Color:": "色彩：",
        "Refresh Rate:": "刷新帧率：",
        "Spectrum (Bars)": "柱状频谱",
        "Mirror Spectrum": "对称镜像",
        "Waveform": "波形线条",
        "Minimal": "极简柱状",
        "System Monochrome": "系统单色",
        "Frequency Gradient": "频段渐变",
        "Accent Color": "强调色",
        "Auto Gain Control": "自动增益控制 (AGC)",
        "Captures system audio using Core Audio Process Tap (macOS 14.2+). Zero virtual drivers required.": "使用 Core Audio Process Tap (macOS 14.2+) 捕获系统播放声音，无需安装任何虚拟声卡驱动。",
        "Requires macOS 14.2 or newer for Core Audio Tap.": "系统音频捕获功能需要 macOS 14.2 或更高版本系统支持。",
        "Audio Capture Active": "音频捕获运行中",
        "Audio Capture Inactive": "音频捕获已停止",
        "Audio Visualizer Settings": "音频频谱设置",
        "30 FPS": "30 FPS",
        "60 FPS": "60 FPS",
    ]
}

/// 便捷函数
func L(_ key: String) -> String { L10n.string(key) }

/// 小数位下拉标题：-1 显示为「Auto/自动」，否则数字本身
func decimalsOptionLabel(_ d: Int) -> String { d < 0 ? L("Auto") : "\(d)" }
