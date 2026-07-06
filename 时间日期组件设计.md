# 设计文档：日期时间组件（Clock）

## 1. 目标

新增第四个菜单栏组件 **日期时间（clock）**，与 Network / CPU / Power 并列，接入现有 `componentOrder`
排序、分离模式、字体/间距体系。功能对标 macOS 系统菜单栏时钟（系统设置 → 控制中心 → 时钟），
做到「能开的开关系统都有」，并沿用本项目的双行菜单栏风格。

### 首要目标：完全替代并超越系统时钟

目标是让用户**可以关闭系统菜单栏的时钟**，本组件承担全部显示+交互：
1. **显示对齐**：24/12 制、AM/PM、星期、日期、秒、闪烁分隔符——系统时钟选项里的开关本组件全有（§2）。
2. **交互对齐**：系统时钟点击弹出的是通知中心/日历。本组件下拉菜单提供**日历弹出视图（月历，
   `NSDatePicker` graphical 或自绘）**，替代点击行为，见 §7。
3. **超越系统**之处：
   - **自定义格式串**（系统只有固定几个开关，本组件可任意 Unicode 格式，如 `EEE HH:mm:ss`）。
   - **独立单/双行布局** + 自定义字体/字号（系统只有单行）。
   - 下拉可展示**多时区时钟、周数、农历/节气**等系统时钟看不到的信息（渐进增强）。
   - 与其它组件同排，统一模板色深浅适配。

### 已确认决策（拍板于设计评审）

- **A. 布局**：clock 使用**独立**的 `clockLayoutStyle`（单行/双行各自配置），不复用 network 的全局
  `layoutStyle`。
- **B. 模拟表盘**：**不做** Analog 模式，仅实现数字（Digital）时钟。
- **C. 自定义格式串**：**支持** `clockCustomFormat`（如 `EEE HH:mm:ss`）；非空时优先于各开关拼装。

## 2. macOS 系统时钟功能对标基线

系统「时钟选项」暴露的可配置项，作为本组件必须覆盖的功能清单：

| # | 系统功能 | 说明 |
|---|----------|------|
| 1 | 显示样式：数字 / 模拟 | Digital（文字）；Analog（表盘）**本组件不做**，见 §10-B |
| 2 | 24 小时制开关 | 12h 带 AM/PM，或 24h |
| 3 | 显示 AM/PM | 仅 12 小时制下有效 |
| 4 | 显示星期几 | Mon / 周一 等 |
| 5 | 显示日期 | 月/日，随 locale 格式 |
| 6 | 显示秒 | 秒数每秒刷新 |
| 7 | 闪烁时间分隔符 | `:` 每秒闪烁 |
| 8 | 使用 24 小时 / locale 自适应 | 跟随系统区域或强制 |
| 9 | （语音）报时 | **超出范围**，见 §9 不做 |

本组件额外增强（沿用项目既有能力）：可选字体/字号、可调组件内间距、**独立的**布局（单行/双行）、
可自定义日期时间格式串。

## 3. 架构对齐

完全复用 Power 组件走过的路径，新增 3 个文件 + 改动 4 个文件：

**新增**
- `Sources/NetSpeedBar/ClockFormatter.swift` — 纯格式化，`Date → 显示字符串`
- `Sources/NetSpeedBar/ClockSettingsView.swift` — 设置面板（对标 §2 每一项）
- （无需 `ClockMonitor`：时间不需要差分采样，直接读 `Date()`；相关只读逻辑并入 Formatter）

**改动**
- `Settings.swift` — 新增 clock 相关键、默认值、`componentOrder` 加 `"clock"`、迁移补齐、`restoreClockDefaults()`
- `StatusBarController.swift` — 渲染 clock 段、刷新节奏、分隔符闪烁、接入 `renderCombined` 与分离模式
- `SettingsWindowController.swift` — 新增 "Clock" 工具栏标签页（SF Symbol `clock`）
- `GeneralSettingsView.swift` — `componentNames` 加 `"clock": "Date & Time"`

## 4. 数据源

无系统私有 API，纯 Foundation：

- 当前时间：`Date()`
- 格式化：`DateFormatter`（缓存实例，`locale`/`dateFormat` 变化时重建）
- 区域自适应：默认 `Locale.autoupdatingCurrent` + `Calendar.autoupdatingCurrent`
- 12/24 制：由 `dateFormat` 模板决定，或用 `DateFormatter.dateFormat(fromTemplate:)` 让 locale 决定
- 自定义格式串：`clockCustomFormat` 非空时直接作为 `dateFormat`，跳过开关拼装（见 §5.2）

> 性能：`DateFormatter` 创建昂贵，必须缓存为成员；仅在设置变化时 `rebuildFormatter()`。

## 5. 显示设计

### 5.1 数字模式（仅此一种）
clock 用**独立**的 `clockLayoutStyle`（不跟随 network）：

- **双行（vertical，默认）**
  ```
  周一 12/25      ← 第 1 行：星期 + 日期（可各自开关）
  14:30:45        ← 第 2 行：时间
  ```
- **单行（horizontal）**
  ```
  周一 12/25 14:30:45
  ```
- 分隔符闪烁开启时，`:` 在整秒交替显示为 `:` / ` `（空格占位保持宽度不跳动，复用 network 的 blink tick）

### 5.2 自定义格式串
- `clockCustomFormat` 非空时，直接作为 `DateFormatter.dateFormat` 使用，**跳过** §6 的星期/日期/秒/
  24h/AM-PM 等拼装开关（这些控件在自定义生效时置灰，见 §6 联动规则）。
- 采用标准 Unicode `dateFormat` 语法，例如：
  - `HH:mm` → `14:30`
  - `EEE HH:mm:ss` → `周一 14:30:45`
  - `yyyy-MM-dd` → `2025-12-25`
- 双行模式下，允许用**换行符 `\n`** 在格式串里手动分行；不含换行则单行渲染。
- 非法格式串：`DateFormatter` 会输出空串或异常结果，面板对空输出做兜底（回退到按开关拼装），并在
  预览区实时反馈，避免菜单栏显示空白。

### 5.3 与其它组件的一致性
- 用 `resolvedClockFont`（默认等宽 `monospacedSystemFont`，避免数字跳宽）
- 组件内元素间距用 `componentGap`；组件间距用现有 `sectionGap`（横 8 / 竖 6）
- 模板图渲染，走 `renderCombined` 的通用 `RenderSegment` 合成器（已支持任意排序）

## 6. 设置项清单（对标 §2 逐条落地）

`ClockSettingsView` 面板控件（无 Digital/Analog 分段——仅数字）：

| UI 控件 | 绑定 Settings 键 | 默认 |
|---------|-----------------|------|
| ☑︎ Show Date & Time in Menu Bar | `showClock` | false |
| ☑︎ Use 24-Hour Time | `clockUse24Hour` | 跟随 locale |
| ☑︎ Show AM/PM（12h 时可用） | `clockShowAMPM` | true |
| ☑︎ Show Day of Week | `clockShowWeekday` | true |
| ☑︎ Show Date | `clockShowDate` | true |
| ☑︎ Show Seconds | `clockShowSeconds` | false |
| ☑︎ Flash the time separators | `clockFlashSeparator` | false |
| 布局 分段：单行 / 双行 | `clockLayoutStyle` | vertical |
| Font / Size 下拉 | `clockFontName` / `clockFontSize` | System Mono / 9 |
| 自定义格式串输入（可空） | `clockCustomFormat` | 空=按开关自动拼 |
| Restore Defaults 按钮 | `restoreClockDefaults()` | — |
| 实时 Preview | — | 复用 network 预览风格 |

**联动置灰规则**（参考 `CPUSettingsView.updateEnabled()`）：
- 未勾选 Show → 全部置灰
- `Use 24-Hour` 开启 → `Show AM/PM` 置灰
- **自定义格式串非空** → 星期/日期/秒/24h/AM-PM/分隔符闪烁全部置灰（格式串完全接管拼装）；
  仅保留布局、字体/字号、格式串输入本身可用

## 7. StatusBarController 接入

- **刷新节奏**：复用 0.25s 主 `timer`。
  - 显示秒：每秒刷新 clock 段（tick 累计到 1s）
  - 不显示秒：每分钟对齐刷新（每秒判断分钟是否变化再重绘，省重绘）
  - 分隔符闪烁开启：复用 `blinkTimer`（30fps）或每 0.5s 翻转，仅重绘 clock 段字符串
- **状态**：`displayClockText`（数字文本，双行时含 `\n` 或拆两行）、`clockTickCount`、`lastMinute`（省重绘用）
- **渲染**：新增 `renderClockImage(menuBarHeight:)`，返回 `NSImage`（模板色）；双行/单行按
  `clockLayoutStyle` 走类似 network 的 `renderNetworkVertical/Horizontal` 排版
- **接入点**：
  - `rebuildStatusItems()` 加 `case "clock"`（分离模式独立 `clockStatusItem`）
  - `renderCombined` 的 `switch id` 加 `"clock"` 分支
  - 分离模式渲染块加 clock 分支
  - `applySettings()` 加 clock 的重建判定（`lastShowClock`）与刷新间隔重算
- **下拉菜单（替代系统时钟点击行为）**：`menuWillOpen` 构建——
  - **月历视图**：`NSDatePicker`（`.graphical` 样式）嵌入自定义 `NSMenuItem`，显示当月日历、高亮今天。
  - **完整日期时间行**（长格式，如“2025年12月25日 周一 14:30:45”）。
  - 渐进增强（可选）：多时区时钟行、当前周数、农历/节气。
  - **“打开日期与时间设置…”**：`x-apple.systempreferences:com.apple.Date-Time-Settings.extension` 入口。

## 8. Settings 变更

```
registerDefaults 增补：
  "componentOrder": ["network","cpu","power","clock"]
  "showClock": false
  "clockUse24Hour": <locale 默认>
  "clockShowAMPM": true
  "clockShowWeekday": true
  "clockShowDate": true
  "clockShowSeconds": false
  "clockFlashSeparator": false
  "clockLayoutStyle": 0            // 0=vertical 1=horizontal
  "clockFontSize": 9.0
  // clockFontName / clockCustomFormat 为可空字符串（clockCustomFormat 空=按开关拼装）

migrateOldKeys()：componentOrder 缺 "clock" 时补加到末尾（与 power 迁移同法）
新增 restoreClockDefaults()
```

## 9. 边界与挑战

| 问题 | 处理 |
|------|------|
| 系统 12/24、日期顺序随区域不同 | 默认用 `Locale.autoupdatingCurrent`，`Use 24-Hour` 作为覆盖开关 |
| `DateFormatter` 创建开销大 | 缓存实例，仅设置变化时重建 |
| 不显示秒时避免每秒无谓重绘 | 按分钟变化判定重绘；显示秒才每秒重绘 |
| 双行宽度随时间数字变化跳动 | 用等宽字体 + 分隔符闪烁用空格占位 |
| 时区/夏令时/跨天切换 | 依赖系统 `Calendar`，无需手动处理 |
| 自定义格式串非法/输出空 | 兜底回退到按开关拼装，预览区实时反馈 |
| 语音报时 | **不做**（属系统辅助功能，超出菜单栏显示范围） |
| 深浅色适配 | `isTemplate = true`，随浅/深色菜单栏自适应 |

## 10. 决策记录（已确认）

- **A. 布局**：✅ 独立的 `clockLayoutStyle`（单/双行各自配置），不复用 network 全局布局。
- **B. 模拟表盘**：✅ 不做，仅数字模式。相关 `clockDisplayMode` 键、`ClockAnalogView` 均不引入。
- **C. 自定义格式串**：✅ 支持 `clockCustomFormat`，非空时接管拼装并置灰相关开关。

## 11. 实现步骤

1. `ClockFormatter.swift`：按开关拼 `dateFormat`（或直接用自定义串）→ 输出单行/双行文本；缓存 formatter，
   设置变化时 `rebuild`；空输出兜底
2. `Settings.swift`：键 + 默认 + 迁移 + `restoreClockDefaults()`
3. `StatusBarController.swift`：状态 + `renderClockImage`（单/双行） + 三处接入 + 刷新节奏 + 分隔符闪烁
4. `ClockSettingsView.swift`：面板 + 联动置灰（含自定义串接管） + 实时预览
5. `SettingsWindowController.swift` + `GeneralSettingsView.swift`：Clock 标签页（SF Symbol `clock`）+ 排序名
6. 构建 → 打包 .app → 装 /Applications → 验证各开关组合（12/24、星期、日期、秒、闪烁、自定义串、单/双行、
   排序、**下拉月历**）

## 12. 完全替代系统时钟：能力对照

目标——用户可**关闭系统菜单栏时钟**，功能由本组件承担并超越：

| 系统时钟能力 | 本组件 | 备注 |
|--------------|--------|------|
| 24/12 制、AM/PM | ✅ | 对齐 |
| 星期 / 日期 / 秒 | ✅ 各自独立开关 | 对齐 |
| 闪烁分隔符 | ✅ | 对齐 |
| 点击弹出日历/通知中心 | ✅ 下拉月历（`NSDatePicker` graphical） | 对齐 |
| 数字时钟 | ✅ | 对齐（模拟表盘按决策 B 不做） |
| — 任意自定义格式串 | ✅ `clockCustomFormat` | 超越 |
| — 独立单/双行 + 自定义字体/字号 | ✅ | 超越 |
| — 多时区/周数/农历（渐进） | ✅ 下拉可选 | 超越 |
| — 与其它组件同排 | ✅ | 超越 |
| 语音报时 | ⛔ 属辅助功能 | 范围外 |
| 模拟表盘 | ⛔ 决策 B 不做 | 主动取舍 |

**结论**：系统时钟的显示与点击交互本组件全覆盖并超越（自定义格式/布局/多时区）。语音报时与模拟
表盘属主动取舍的范围外项，用户可安全关闭系统时钟。
```
