# 设计文档：Wi-Fi 组件（WiFi）

## 1. 目标

新增菜单栏组件 **Wi-Fi（wifi）**，与 Network / CPU / Power / Clock 并列，接入现有 `componentOrder`
排序、分离模式、字体/间距体系。菜单栏显示 **信号强度 + 连接状态图标**；下拉菜单提供**完整的 Wi-Fi
控制**（开关、断开、扫描并连接网络）+ 详细连接信息。无 Wi-Fi 硬件时自动隐藏（类比 Power 无电池）。

### 首要目标：完全替代并超越系统 Wi-Fi 菜单项

目标是让用户**可以关闭系统菜单栏的 Wi-Fi 图标**，本组件承担全部读+写交互：
1. **读**：菜单栏显示信号强度 + 连接状态图标（可选 bars/percent/dBm，比系统的固定扇形更灵活）。
2. **写**：下拉菜单里可**开/关 Wi-Fi、断开当前网络、扫描附近网络并连接（含密码输入）**——等价于系统
   Wi-Fi 下拉，见 §11 对照表。
3. **超越系统**之处：信号可显示精确 %/dBm、下拉里展示 Tx Rate / 信道 / 频段 / 安全类型等系统菜单点开
   才看到甚至看不到的细节、可与其它组件同排布局。
4. **权限现实**：SSID 显示与网络扫描在 macOS 13+ 需**定位权限**（见 §9）。菜单栏纯显示不需权限；一旦
   用户要用「扫描并连接」功能，才按需申请定位权限。未授权时该功能优雅降级（仅列已知网络/走系统）。

### 已确认决策（设计评审）

- **显示内容**：菜单栏只显示 **① 信号强度** 与 **② 连接状态图标**。
- **不在菜单栏显示**：SSID（涉及定位权限，见 §9）、链路速率（Tx Rate）——这些放到下拉菜单里展示。
- **完整控制（读+写）**：下拉提供 Wi-Fi 开关 / 断开 / 扫描连接，替代系统 Wi-Fi 菜单，见 §11。

## 2. 数据源：CoreWLAN

纯系统框架，`import CoreWLAN`，无私有 API：

```
let client = CWWiFiClient.shared()
let iface  = client.interface()          // 默认 Wi-Fi 网卡（可能为 nil）
iface?.rssiValue()      // Int, dBm，未连接约 0；典型 -30(强) ~ -90(弱)
iface?.transmitRate()   // Double, Mbps（菜单里展示）
iface?.ssid()           // String?，Sonoma+ 需定位权限，否则 nil（见 §9）
iface?.wlanChannel()    // CWChannel?，信道/频段（菜单里展示）
iface?.security()       // CWSecurity（菜单里展示）
iface?.powerOn()        // Bool，Wi-Fi 是否开启
iface?.interfaceName    // 如 en0；nil 表示无 Wi-Fi 硬件
```

**权限**：RSSI / transmitRate / powerOn / channel **不需要**特殊权限；仅 SSID/BSSID 在 macOS 13+
受定位服务限制。本组件菜单栏只用不需权限的字段，因此无需申请任何权限即可正常显示。

**写操作（CoreWLAN，`CWInterface` 可变方法）**：
```
iface.setPower(_:error:)                       // 开/关 Wi-Fi（true/false）
iface.disassociate()                           // 断开当前网络
iface.scanForNetworks(withSSID:error:)         // 扫描 → [CWNetwork]（需定位权限）
iface.associate(to:password:error:)            // 连接指定 CWNetwork（+ 密码）
```
> **权限边界**：`setPower` / `disassociate` **不需要**定位权限，可无条件提供。`scanForNetworks` /
> 读取扫描结果的 SSID 在 macOS 13+ **需定位权限**（`CLLocationManager` 授权）；未授权时「扫描连接」
> 项置灰并提示，或回退为「打开系统 Wi-Fi 设置」。连接已知网络（钥匙串已存密码）由系统自动完成。
> 写操作可能抛错（错误网络/密码），需 `error` 兜底与用户反馈。

**硬件检测**：`CWWiFiClient.shared().interface()?.interfaceName == nil` → 无 Wi-Fi 硬件 →
`hasWiFi = false`，组件自动隐藏（复用 Power 的 `powerVisible` 模式，命名 `wifiVisible`）。

## 3. 架构对齐

复用 Power / Clock 走过的路径：新增 2 个文件 + 改动 4 个文件。

**新增**
- `Sources/NetSpeedBar/WiFiMonitor.swift` — `enum`，封装 CoreWLAN 读取，输出 `WiFiSample`
- `Sources/NetSpeedBar/WiFiSettingsView.swift` — 设置面板

> 图标绘制并入 `StatusBarController` 的 `renderWiFiImage`（自绘信号弧/格）；格式化逻辑简单，
> 并入 `WiFiMonitor` 或就地处理，不单列 Formatter（与 Power 一致）。

**改动**
- `Settings.swift` — 新增 wifi 键、默认值、`componentOrder` 加 `"wifi"`、迁移补齐、`restoreWiFiDefaults()`
- `StatusBarController.swift` — 采样、`renderWiFiImage`、接入 `renderCombined` 与分离模式、菜单详情
- `SettingsWindowController.swift` — 新增 "Wi-Fi" 工具栏标签页（SF Symbol `wifi`）
- `GeneralSettingsView.swift` — `componentNames` 加 `"wifi": "Wi-Fi"`

## 4. 数据模型

```swift
struct WiFiSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool      // 有 Wi-Fi 硬件
    let isPoweredOn: Bool    // Wi-Fi 开关是否打开
    let isConnected: Bool    // 是否已连接（rssi != 0 且有 ssid/channel）
    let rssi: Int            // dBm
    let signalBars: Int      // 0...4，由 rssi 分档
    let signalPercent: Int   // 0...100
    // 详情（菜单用）
    let ssid: String?        // 可能为 nil（无权限/未连接）
    let txRate: Double       // Mbps
    let channelInfo: String? // 如 "149 (5 GHz)"
    let security: String?    // 如 "WPA3 Personal"
}
```

**RSSI → 信号分档**（工业界常用阈值）：

| RSSI (dBm) | 档位 bars | 百分比映射 |
|-----------|-----------|-----------|
| ≥ -50 | 4（满） | 90–100% |
| -50 ~ -60 | 3 | 70–90% |
| -60 ~ -70 | 2 | 50–70% |
| -70 ~ -80 | 1 | 30–50% |
| < -80 | 0/1（弱） | <30% |

百分比换算用线性映射：`percent = clamp(2 * (rssi + 100), 0, 100)`（-100dBm→0%，-50dBm→100%）。

## 5. 显示设计

菜单栏 = **状态图标 + 信号强度**，跟随 wifi 独立布局（单/双行，见 §6）。

### 5.1 状态图标（自绘，模板色）
三种状态：
- **已连接**：Wi-Fi 扇形信号图标，按 `signalBars` 点亮弧数（类似系统 Wi-Fi 图标）
- **未连接 / Wi-Fi 关闭**：灰显扇形或带斜杠的图标
- **无硬件**：整个组件隐藏（`wifiVisible == false`），不渲染

绘制方式：`NSImage(size:flipped:)` 内用 `NSBezierPath` 画 3~4 条同心弧 + 底部圆点，按档位设
`controlTextColor` / 半透明（未点亮弧）。`isTemplate = true` 适配深浅色。参考 `CoreGridView`
的自绘思路。

### 5.2 信号强度文本（可选样式）
`wifiSignalStyle`：
- **格数**（默认）：仅图标弧数表示，文本区可留空或显示 `▂▄▆█` 条
- **百分比**：`85%`
- **dBm**：`-52`

### 5.3 布局
- **双行（vertical，默认）**
  ```
  [扇形图标]      ← 第 1 行：状态图标
  85%            ← 第 2 行：信号强度（按 signalStyle）
  ```
  或图标与文本并排（单行内），双行更贴合项目风格——具体：第 1 行图标，第 2 行强度文本。
- **单行（horizontal）**
  ```
  [扇形图标] 85%
  ```

### 5.4 与其它组件一致性
- 用 `resolvedWiFiFont`（默认等宽），间距用 `componentGap`，组件间距用 `sectionGap`
- 走 `renderCombined` 的通用 `RenderSegment` 合成器（已支持任意排序）
- 图标随 `NSStatusBar.system.thickness` 自适应尺寸

## 6. 设置项清单

`WiFiSettingsView` 面板控件：

| UI 控件 | 绑定 Settings 键 | 默认 |
|---------|-----------------|------|
| ☑︎ Show Wi-Fi in Menu Bar | `showWiFi` | false |
| 无 Wi-Fi 硬件提示（橙字，置灰开关） | — | — |
| 信号样式 分段：Bars / Percent / dBm | `wifiSignalStyle` | bars |
| ☑︎ Show icon | `wifiShowIcon` | true |
| 布局 分段：单行 / 双行 | `wifiLayoutStyle` | vertical |
| Update Interval 下拉 | `wifiUpdateInterval` | 5s |
| Font / Size 下拉 | `wifiFontName` / `wifiFontSize` | System Mono / 9 |
| Restore Defaults 按钮 | `restoreWiFiDefaults()` | — |

**联动置灰**（参考 `PowerSettingsView.updateEnabled()`）：
- 无 Wi-Fi 硬件 → Show 开关置灰 + 橙色提示
- 未勾选 Show → 其余全部置灰
- `Show icon` 关闭且样式为 Bars → 提示至少保留一项（否则空白），或强制回退百分比

## 7. StatusBarController 接入

- **采样节奏**：Wi-Fi 变化慢，默认 `wifiUpdateInterval = 5s`（复用 0.25s 主 `timer` + tick 计数，
  `wifiDisplayEveryN`），避免高频调用 CoreWLAN。
- **状态**：`latestWiFiSample`、`wifiTickCount`、`wifiDisplayEveryN`、`wifiHasWiFi`
- **渲染**：`renderWiFiImage(menuBarHeight:)` 返回 `(NSImage, isTemplate)`，单/双行按 `wifiLayoutStyle`
- **接入点**（与 Power 完全对称）：
  - `rebuildStatusItems()` 加 `case "wifi"`（分离模式独立 `wifiStatusItem`）
  - `renderCombined` 的 `switch id` 加 `"wifi"` 分支
  - 分离模式渲染块加 wifi 分支
  - `applySettings()` 加 `lastShowWiFi`（= `wifiVisible`）重建判定 + 间隔重算 + `wifiHasWiFi` 刷新
- **下拉菜单（完整控制，替代系统 Wi-Fi 菜单）**：`menuWillOpen` 构建以下交互项——
  - **Wi-Fi 开关**：可勾选项，`state` 反映 `powerOn`，点击 `setPower` 翻转（无需定位权限）。
  - **当前连接行**：SSID（有权限时）/ RSSI / Tx Rate / 信道+频段 / 安全类型（只读明细，超越系统）。
  - **断开**：点击 `disassociate()`（无需定位权限）。
  - **附近网络列表**：`scanForNetworks` 结果，按信号排序，每项显示 SSID + 信号图标 + 锁图标；点击
    `associate`。**需定位权限**——未授权时该区块置灰，显示「需要定位权限以扫描网络」+ 一键去授权。
    已连接网络打勾。连接受保护网络时弹 `NSAlert` 收密码。
  - **“打开 Wi-Fi 设置…”**：`x-apple.systempreferences:com.apple.wifi-settings-extension` 兜底入口。
  - SSID 无权限且未连接时明细行显示占位（如 “Wi-Fi (name hidden)”）。

## 8. Settings 变更

```
registerDefaults 增补：
  "componentOrder": ["network","cpu","power","clock","wifi"]
  "showWiFi": false
  "wifiSignalStyle": 0        // 0=bars 1=percent 2=dBm
  "wifiShowIcon": true
  "wifiLayoutStyle": 0        // 0=vertical 1=horizontal
  "wifiUpdateInterval": 5.0
  "wifiFontSize": 9.0
  // wifiFontName 为可空字符串

migrateOldKeys()：componentOrder 缺 "wifi" 时补加末尾（与 power/clock 同法）
新增 restoreWiFiDefaults()
```

## 9. 边界与挑战

| 问题 | 处理 |
|------|------|
| SSID 在 macOS 13+ 需定位权限 | 菜单栏**不显示 SSID**，仅用 RSSI/图标；菜单里 SSID 为 nil 时占位 |
| 台式机无 Wi-Fi（网线/无网卡） | `interfaceName == nil` → `wifiVisible=false` 自动隐藏 |
| Wi-Fi 关闭但有硬件 | 显示“关闭/斜杠”图标，强度留空 |
| RSSI 抖动 | 分档阈值带回差；或对 percent 做最近 3 次滑动平均（复用 Power 手法） |
| CoreWLAN 调用开销 | 默认 5s 采样，不做高频轮询 |
| 未连接时 rssi=0 | 判定 `isConnected` 结合 rssi≠0 与 channel 存在 |
| 深浅色适配 | 图标 `isTemplate = true` |
| 断网/切换网络事件 | 轮询即可覆盖；如需即时可选接 `CWWiFiClient` 事件（二期，非必须） |

## 10. 实现步骤

1. `WiFiMonitor.swift`：`CWWiFiClient` 读取 → `WiFiSample`；`hasWiFi`；RSSI 分档/百分比换算；
   **写 API**（setPower / disassociate / scanForNetworks / associate）+ 定位权限检测封装
2. `Settings.swift`：键 + 默认 + 迁移 + `restoreWiFiDefaults()`
3. `StatusBarController.swift`：状态 + `renderWiFiImage`（自绘扇形图标 + 强度文本）+ 三处接入 +
   采样节奏 + **下拉控制菜单（开关/断开/扫描连接/明细/打开设置）** + 密码弹窗 + 定位权限降级
4. `WiFiSettingsView.swift`：面板 + 无硬件提示 + 联动置灰
5. `SettingsWindowController.swift` + `GeneralSettingsView.swift`：Wi-Fi 标签页（SF Symbol `wifi`）+ 排序名
6. 构建 → 打包 .app → 装 /Applications → 验证（连接/断开/**开关 Wi-Fi**/**扫描连接**/信号变化/各样式/单双行/排序）

## 11. 完全替代系统 Wi-Fi 菜单：能力对照

目标——用户可**关闭系统菜单栏 Wi-Fi 图标**，功能由本组件承担并超越：

| 系统 Wi-Fi 菜单能力 | 本组件 | 权限 | 备注 |
|---------------------|--------|------|------|
| 信号扇形图标 | ✅ 可选 bars/percent/dBm | 无 | 超越（可显精确值） |
| 开/关 Wi-Fi | ✅ `setPower` | 无 | 对齐 |
| 断开当前网络 | ✅ `disassociate` | 无 | 对齐 |
| 扫描附近网络并连接 | ✅ `scanForNetworks`+`associate`（含密码弹窗） | **定位** | 对齐（需授权） |
| 显示当前 SSID | ✅ 下拉展示 | **定位** | 对齐（需授权） |
| — Tx Rate / 信道 / 频段 / 安全类型 | ✅ 下拉明细 | 无 | 超越 |
| — 与其它组件同排、自定义字体/布局 | ✅ | 无 | 超越 |
| 个人热点连接 | ⛔ 走系统 | — | 范围外 |
| 已知网络管理/顺序 | ⛔ 走系统 Wi-Fi 设置 | — | 范围外 |

**权限策略**：菜单栏显示与「开关/断开」零权限即可完全替代系统的**基础**交互；「扫描并连接新网络」
按需申请定位权限，未授权时优雅降级（置灰 + 引导授权 / 打开系统设置）。因此即便用户拒绝定位，也能
关闭系统图标用本组件做显示+开关+断开，仅"连新网络"回退系统——替代度已很高。

**结论**：Wi-Fi 的显示与主要控制本组件覆盖并超越；扫描连接受定位权限约束，做优雅降级。
