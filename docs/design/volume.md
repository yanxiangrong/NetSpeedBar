# 设计文档：音量组件（Volume）

## 1. 目标

新增菜单栏组件 **音量（volume）**，与 Network / CPU / Power / Clock / WiFi 并列，接入现有
`componentOrder` 排序、分离模式、字体/间距体系。菜单栏显示 **① 设备类型图标 + ② 音量百分比/条**，
图标随当前输出设备类型变化（扬声器 / 耳机 / 蓝牙 / USB / HDMI / AirPlay），静音时带斜杠。
设备名等详情放到下拉菜单。无音频输出设备时自动隐藏。

### 首要目标：完全替代并超越系统音量菜单项

目标是让用户**可以关闭系统控制中心里的「声音」菜单栏项**，本组件承担全部读+写交互：
1. **读**：显示当前输出设备类型图标 + 音量 + 静音状态（系统只给一个喇叭图标，本组件的图标能区分
   扬声器/耳机/蓝牙/USB/HDMI/AirPlay，信息量已超系统）。
2. **写**：下拉菜单里可**拖动滑块调音量**、**一键静音/取消静音**、**切换输出设备**——等价于系统「声音」
   下拉，见 §11 对照表。
3. **超越系统**之处：设备类型可视化区分、可选百分比/条/dBm 样式、可与其它组件同排布局、下拉里还展示
   实时采样率/位深等系统菜单看不到的细节。

### 已确认决策（设计评审）

- **菜单栏显示**：设备类型图标 + 音量百分比/条。
- **不在菜单栏显示**：设备名称文本（放下拉菜单）。
- **完整控制（读+写）**：下拉菜单提供音量滑块、静音开关、输出设备切换，完全替代系统「声音」菜单，见 §11。

## 2. 数据源：CoreAudio

纯系统框架 `import CoreAudio`（+ `AudioToolbox`），无私有 API、无需权限：

```
// 默认输出设备
AudioObjectGetPropertyData(kAudioObjectSystemObject,
    kAudioHardwarePropertyDefaultOutputDevice) -> AudioDeviceID

// 音量（主通道标量 0.0...1.0）
kAudioDevicePropertyVolumeScalar (scope=Output, element=Master/0)
// 部分设备无主通道 → 回退读 L/R 通道(1,2)取均值

// 静音
kAudioDevicePropertyMute (scope=Output)

// 设备类型（关键——区分扬声器/耳机/蓝牙…）
kAudioDevicePropertyTransportType -> UInt32
  kAudioDeviceTransportTypeBuiltIn     // 内置
  kAudioDeviceTransportTypeBluetooth   // 蓝牙 / AirPods
  kAudioDeviceTransportTypeUSB         // USB
  kAudioDeviceTransportTypeHDMI        // HDMI
  kAudioDeviceTransportTypeDisplayPort
  kAudioDeviceTransportTypeAirPlay     // AirPlay
  kAudioDeviceTransportTypeThunderbolt
  kAudioDeviceTransportTypeVirtual/Aggregate // 虚拟/聚合

// 内置设备再细分：扬声器 vs 耳机口
kAudioDevicePropertyDataSource (scope=Output) + Translate 到名称
  'ispk' 内置扬声器；'hdpn' 耳机

// 设备名（菜单详情用）
kAudioObjectPropertyName / kAudioDevicePropertyDeviceNameCFString
```

**变化监听（即时刷新）**：`AudioObjectAddPropertyListenerBlock` 监听
`kAudioHardwarePropertyDefaultOutputDevice`（换设备）、`VolumeScalar`、`Mute`，回调里刷新显示。
兜底仍保留低频轮询（见 §7），双保险。

**写操作（`AudioObjectSetPropertyData`，无需权限）**：
```
// 设音量（0.0...1.0）；无主通道时对 L/R 通道分别写
kAudioDevicePropertyVolumeScalar (scope=Output, element=Master/0) ← Float32
// 静音开关
kAudioDevicePropertyMute (scope=Output) ← UInt32 (0/1)
// 切换默认输出设备
kAudioHardwarePropertyDefaultOutputDevice ← AudioDeviceID
// 枚举可选输出设备（供下拉列表）
kAudioHardwarePropertyDevices → [AudioDeviceID]，过滤出有 Output 流的设备
```
> 写 VolumeScalar 前先 `AudioObjectHasProperty` + `IsSettable` 检测；不可写设备的滑块置灰。
> 写后 CoreAudio 会回调监听 block，UI 自动回读刷新，形成闭环（不需手动同步显示状态）。

**硬件检测**：默认输出设备无效（`kAudioObjectUnknown`）→ `volumeVisible=false`，组件隐藏
（复用 Power 的 `powerVisible` 模式）。

## 3. 设备类型判定与图标映射

综合 `TransportType`（+ 内置的 `DataSource`）归一到内部枚举 `OutputDeviceKind`：

| Kind | 判定 | SF Symbol（自绘或系统符号） |
|------|------|------------------------------|
| `builtInSpeaker` | BuiltIn + DataSource=`ispk` | `speaker.wave.2` |
| `headphones` | BuiltIn + DataSource=`hdpn`（有线耳机口） | `headphones` |
| `bluetooth` | Bluetooth（AirPods/蓝牙耳机音箱） | `headphones`（AirPods 可用 `airpods`） |
| `usb` | USB | `speaker.wave.2` / `hifispeaker` |
| `hdmi` / `displayPort` | HDMI/DP | `tv` / `display` |
| `airplay` | AirPlay | `airplayaudio` |
| `other` | 其它/虚拟/聚合 | `speaker.wave.2` |

> 名称含 “AirPods” 时优先用 `airpods` 系列符号，更直观（字符串匹配兜底）。
> 静音或音量 0 时叠加斜杠：`speaker.slash`。

图标获取：优先 `NSImage(systemSymbolName:)`（模板色，适配深浅色）；音量弧数（`wave.1/2/3`）可
按当前音量档位切换，模拟系统音量图标观感。

## 4. 数据模型

```swift
enum OutputDeviceKind {
    case builtInSpeaker, headphones, bluetooth, usb, hdmi, displayPort, airplay, other
}

struct VolumeSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool       // 有默认输出设备
    let kind: OutputDeviceKind
    let deviceName: String    // 菜单详情用，如 "AirPods Pro"
    let volume: Double        // 0.0...1.0
    let isMuted: Bool
    var volumePercent: Int { Int((volume * 100).rounded()) }
    // 有效“听感静音”：isMuted || volume == 0
    var effectivelyMuted: Bool { isMuted || volume <= 0.0001 }
}
```

## 5. 显示设计

菜单栏 = **设备类型图标 + 音量强度**，跟随 volume 独立布局（单/双行，见 §6）。

### 5.1 图标（§3 映射）
- 按 `kind` 选符号；`effectivelyMuted` → 斜杠符号
- 音量档位可驱动 `speaker.wave.1/2/3`（低/中/高），无声=`speaker`、静音=`speaker.slash`
- `isTemplate = true` 适配深浅色

### 5.2 音量强度样式 `volumeValueStyle`
- **百分比**（默认）：`65%`
- **音量条**：自绘 `▁▂▃▄▅▆▇` 或矩形填充条（复用 CoreGrid 自绘思路），静音显示空条/斜杠
- **隐藏数值**：仅图标（图标已含 wave 档位信息）

### 5.3 布局
- **双行（vertical，默认）**
  ```
  [🔈 图标]      ← 第 1 行：设备类型图标（含 wave 档位/斜杠）
  65%            ← 第 2 行：音量（按 valueStyle）
  ```
- **单行（horizontal）**
  ```
  [🔈] 65%
  ```

### 5.4 一致性
- `resolvedVolumeFont`（默认等宽）、间距 `componentGap`、组件间距 `sectionGap`
- 走 `renderCombined` 的通用 `RenderSegment` 合成器（支持任意排序）
- 图标尺寸随 `NSStatusBar.system.thickness` 自适应

## 6. 设置项清单

`VolumeSettingsView` 面板控件：

| UI 控件 | 绑定 Settings 键 | 默认 |
|---------|-----------------|------|
| ☑︎ Show Volume in Menu Bar | `showVolume` | false |
| 无输出设备提示（橙字，置灰开关） | — | — |
| 音量样式 分段：Percent / Bar / Hidden | `volumeValueStyle` | percent |
| ☑︎ Show device-type icon | `volumeShowIcon` | true |
| 布局 分段：单行 / 双行 | `volumeLayoutStyle` | vertical |
| Update Interval 下拉（轮询兜底） | `volumeUpdateInterval` | 2s |
| Font / Size 下拉 | `volumeFontName` / `volumeFontSize` | System Mono / 9 |
| Restore Defaults 按钮 | `restoreVolumeDefaults()` | — |

**联动置灰**（参考 `PowerSettingsView.updateEnabled()`）：
- 无输出设备 → Show 开关置灰 + 橙提示
- 未勾选 Show → 其余置灰
- `Show icon` 关 + 样式 Hidden → 提示至少留一项（否则空白），强制回退百分比

## 7. StatusBarController 接入

- **刷新**：事件驱动为主（§2 的 `AudioObjectAddPropertyListenerBlock` → 主线程刷新 volume 段），
  低频轮询兜底（默认 `volumeUpdateInterval = 2s`，复用 0.25s 主 `timer` + `volumeDisplayEveryN`）。
- **状态**：`latestVolumeSample`、`volumeTickCount`、`volumeDisplayEveryN`、`volumeHasDevice`、
  监听 block 的注册/注销句柄
- **渲染**：`renderVolumeImage(menuBarHeight:)` 返回 `(NSImage, isTemplate)`，单/双行按 `volumeLayoutStyle`
- **接入点**（与 Power 完全对称）：
  - `rebuildStatusItems()` 加 `case "volume"`（分离模式独立 `volumeStatusItem`）
  - `renderCombined` 的 `switch id` 加 `"volume"` 分支
  - 分离模式渲染块加 volume 分支
  - `applySettings()` 加 `lastShowVolume`（= `volumeVisible`）重建判定 + 间隔重算 + 设备存在性刷新
  - `deinit` / 组件关闭时注销 CoreAudio 监听 block（避免泄漏/野回调）
- **下拉菜单（完整控制，替代系统「声音」菜单）**：`menuWillOpen` 构建以下交互项——
  - **音量滑块**：`NSSlider` 嵌入 `NSMenuItem`（自定义 view），拖动实时写 `VolumeScalar`；
    不可写设备置灰。滑块旁显示当前 %。
  - **静音开关**：一个可勾选菜单项（`state = .on` 表示已静音），点击翻转 `Mute`。
  - **输出设备列表**：枚举所有输出设备，当前设备打勾（`state = .on`），点击写
    `kAudioHardwarePropertyDefaultOutputDevice` 切换；每项前置设备类型图标（复用 §3 映射）。
  - **明细行**：当前设备名、类型、音量 %、静音状态、采样率/位深（只读，超越系统显示）。
  - **“打开声音设置…”**：`x-apple.systempreferences:com.apple.Sound-Settings.extension` 兜底入口。

## 8. Settings 变更

```
registerDefaults 增补：
  "componentOrder": ["network","cpu","power","clock","wifi","volume"]
  "showVolume": false
  "volumeValueStyle": 0       // 0=percent 1=bar 2=hidden
  "volumeShowIcon": true
  "volumeLayoutStyle": 0      // 0=vertical 1=horizontal
  "volumeUpdateInterval": 2.0
  "volumeFontSize": 9.0
  // volumeFontName 为可空字符串

migrateOldKeys()：componentOrder 缺 "volume" 时补加末尾（与 power/clock/wifi 同法）
新增 restoreVolumeDefaults()
```

## 9. 边界与挑战

| 问题 | 处理 |
|------|------|
| 部分设备无主音量通道 | 回退读 L/R 通道均值；再不行显示图标+“--” |
| 设备不支持读音量（如某些 HDMI/数字输出） | `HasProperty` 检测，无则隐藏数值只留图标 |
| 静音 vs 音量为 0 | 合并为 `effectivelyMuted`，都显示斜杠 |
| 换设备后 AudioDeviceID 失效 | 监听默认设备变化事件，重新解析 + 重注册音量/静音监听 |
| AirPods 识别 | TransportType=Bluetooth；名称含 AirPods 时用 `airpods` 符号 |
| 无输出设备（罕见） | `volumeVisible=false` 隐藏 |
| 监听回调线程 | CoreAudio 回调可能非主线程 → `DispatchQueue.main` 切回再刷新 UI |
| 深浅色适配 | 图标 `isTemplate = true` |

## 10. 实现步骤

1. `VolumeMonitor.swift`：CoreAudio 读默认设备/音量/静音/TransportType/DataSource/名称 → `VolumeSample`；
   `hasOutputDevice`；类型归一 `OutputDeviceKind`；注册/注销监听 block 的 API；**写 API**（setVolume /
   setMute / setDefaultDevice）+ 输出设备枚举 `listOutputDevices()`
2. `Settings.swift`：键 + 默认 + 迁移 + `restoreVolumeDefaults()`
3. `StatusBarController.swift`：状态 + `renderVolumeImage`（图标映射 + 音量样式）+ 三处接入 +
   事件监听接线 + 轮询兜底 + **下拉控制菜单（滑块/静音/设备列表/明细/打开设置）** + deinit 注销
4. `VolumeSettingsView.swift`：面板 + 无设备提示 + 联动置灰
5. `SettingsWindowController.swift` + `GeneralSettingsView.swift`：Volume 标签页（SF Symbol `speaker.wave.2`）
   + 排序名 `"volume": "Volume"`
6. 构建 → 打包 .app → 装 /Applications → 验证（切换扬声器/耳机/AirPods/USB/HDMI、**下拉调音量/静音/
   切设备**、各样式、单双行、排序）

## 11. 完全替代系统音量菜单：能力对照

目标——用户可**关闭系统控制中心「声音」菜单栏项**，全部功能由本组件承担并超越：

| 系统「声音」菜单能力 | 本组件 | 备注 |
|----------------------|--------|------|
| 喇叭图标（单一样式） | ✅ 且**区分设备类型**（扬声器/耳机/蓝牙/USB/HDMI/AirPlay） | 超越 |
| 音量滑块拖动 | ✅ 下拉内 `NSSlider` 写 `VolumeScalar` | 对齐 |
| 静音开关 | ✅ 下拉勾选项写 `Mute` | 对齐 |
| 切换输出设备 | ✅ 下拉设备列表写默认设备 | 对齐 |
| 键盘音量键联动 | ✅ 事件监听自动回读刷新 | 对齐 |
| — 音量百分比数值 | ✅ 菜单栏可显示 %/条/隐藏 | 超越 |
| — 设备采样率/位深 | ✅ 下拉明细只读展示 | 超越 |
| — 与其它组件同排、自定义字体/布局 | ✅ | 超越 |
| 输入（麦克风）音量 | ⛔ 暂不做（本组件聚焦输出） | 范围外 |
| 声音效果/提示音音量 | ⛔ 走系统设置 | 范围外 |

**结论**：输出音量的显示与控制本组件全覆盖并超越，用户可安全关闭系统「声音」菜单项。输入音量与
系统提示音属边缘功能，暂列范围外（可二期补）。
