# 设计文档：输入法状态组件（Input Source）

## 1. 目标

新增菜单栏组件 **输入法状态（input）**，与 Network / CPU / Power / Clock / WiFi / Volume 并列，
接入现有 `componentOrder` 排序、分离模式、字体/间距体系。菜单栏显示**当前键盘输入源**（拼音 /
ABC / 英文 / 日文 等），一切换输入法即时更新。始终可用（任何 Mac 都有输入源），无需隐藏逻辑。

### 首要目标：完全替代系统输入法指示器

用户目标是用本组件**完全取代** macOS 右上角的系统输入法指示器，做完即可在
「系统设置 → 键盘 → 文本输入 → 编辑… → 在菜单栏中显示输入菜单」里**关闭系统图标**。为此本组件
必须对齐系统指示器的全部日常能力：

1. **显示当前输入源**（短标签/名称/图标）——即时反映切换。
2. **点击下拉可切换**——列出所有已启用输入源，点击即切（`TISSelectInputSource`）。
3. **图标辨识度**——中/英/日等一眼可辨，样式不弱于系统。
4. **下拉附加项**（对齐系统菜单）：显示「显示器/表情与符号」等系统项属**超范围**，仅做输入源
   列表切换 + 可选「打开键盘设置…」入口。

### 已确认决策（设计评审）

- **A. 菜单栏显示形式**：✅ 三种样式全做（短标签 / 完整名称 / 图标+短标签），默认短标签。见 §5.2。
- **B. 下拉菜单切换**：✅ 做。下拉列出所有可选输入源，当前项打勾，点击调 `TISSelectInputSource`
  切换。见 §7。

## 2. 数据源：Text Input Sources API（Carbon / HIToolbox）

纯系统框架 `import Carbon`（HIToolbox），无私有 API、**无需权限**：

```
TISCopyCurrentKeyboardInputSource() -> TISInputSource   // 当前输入源
TISGetInputSourceProperty(src, key) -> 属性

关键属性：
  kTISPropertyLocalizedName          // 本地化名："拼音 - 简体" / "ABC" / "U.S."
  kTISPropertyInputSourceID          // ID："com.apple.inputmethod.SCIM.ITABC"
  kTISPropertyInputSourceLanguages   // 语言码数组：["zh-Hans"] / ["en"] / ["ja"]
  kTISPropertyInputSourceCategory    // 类别：键盘布局 vs 输入法

列出可选输入源（切换列表用）：
  TISCreateInputSourceList(nil, false) -> CFArray<TISInputSource>
  仅取 category = kTISCategoryKeyboardInputSource 且 isSelectable=true 的

切换输入源：
  TISSelectInputSource(src)
```

**即时刷新（核心）**：`DistributedNotificationCenter` 监听
`kTISNotifySelectedKeyboardInputSourceChanged`，回调里读当前输入源并刷新显示。无需轮询（可保留
极低频兜底）。

## 3. 输入源识别与标签映射

由 `InputSourceID` + 语言码归一到内部枚举 `InputKind`，并给出短标签：

| Kind | 判定（ID 前缀 / 语言码） | 短标签 | 完整名（本地化名兜底） |
|------|--------------------------|--------|------------------------|
| `pinyinSimplified` | `...SCIM.ITABC` / `...pinyin`，zh-Hans | `拼` | 拼音 |
| `pinyinTraditional` / `zhuyin` | `...TCIM.*` / `...Zhuyin`，zh-Hant | `注`/`繁` | 注音/繁体 |
| `english` | `com.apple.keylayout.ABC` / `.US` | `A` | ABC / U.S. |
| `japanese` | `...Kotoeri.*` / `...Japanese`，ja | `あ` | 日本語 |
| `korean` | `...Korean.*`，ko | `한` | 한국어 |
| `wubi` / `shuangpin` 等中文变体 | `...SCIM.WBX` / 双拼子模式 | `五`/`拼` | 五笔/双拼 |
| `other` | 其它 | 取本地化名首字/语言码 | 本地化名 |

> 短标签优先用「语言/输入法的代表字」，无法归类时回退：取 `LocalizedName` 首字符，或 `Languages`
> 首个语言码大写（如 `EN`/`FR`）。映射表可扩展，未知一律走 `other` 兜底不崩。

**中/英快速区分**（很多用户只关心这个）：语言码含 `zh` → 中文类；`en` 且是键盘布局 → 英文。

## 4. 数据模型

```swift
enum InputKind {
    case pinyinSimplified, pinyinTraditional, zhuyin, wubi
    case english, japanese, korean, other
}

struct InputSourceSample {
    let kind: InputKind
    let shortLabel: String    // "拼" / "A" / "あ"（§3 映射）
    let localizedName: String // "拼音 - 简体" / "ABC"（菜单/完整名样式用）
    let sourceID: String      // 原始 ID（调试/精确匹配）
    let languageCode: String? // "zh-Hans" / "en"
}

// 切换列表项
struct InputSourceEntry {
    let localizedName: String
    let sourceID: String
    let isCurrent: Bool
    // 持有 TISInputSource 引用用于 TISSelectInputSource
}
```

## 5. 显示设计

菜单栏 = **输入源标签**（可选图标），跟随 input 独立布局（单/双行，见 §6）。中英切换时宽度会变，
用等宽字体 + 定宽策略减小跳动。

### 5.1 一致性
- `resolvedInputFont`（默认等宽）、间距 `componentGap`、组件间距 `sectionGap`
- 走 `renderCombined` 的通用 `RenderSegment` 合成器（支持任意排序）
- `isTemplate = true` 适配深浅色；文本渲染为模板图

### 5.2 显示样式 `inputDisplayStyle`
- **短标签**（默认）：`拼` / `A` / `あ`（最省空间，类似系统输入法指示器）
- **完整名称**：`拼音` / `ABC`（可能较宽）
- **图标 + 短标签**：中文/英文/日文用不同 SF Symbol（如 `character`/`textformat`）+ 短标签

### 5.3 布局
- **双行（vertical）**：与其它组件对齐时，可上行放固定小标题（如 `IME`）下行放标签；或**默认单行**
  （输入法标签本身很短，双行意义不大）。
- **单行（horizontal，默认）**：
  ```
  拼      // 或 A / あ / 拼音
  ```

> 因内容短，**默认单行**；仍提供 `inputLayoutStyle` 以便与其它组件双行风格统一。

## 6. 设置项清单

`InputSourceSettingsView` 面板控件：

| UI 控件 | 绑定 Settings 键 | 默认 |
|---------|-----------------|------|
| ☑︎ Show Input Source in Menu Bar | `showInput` | false |
| 样式 分段：Short / Full name / Icon+Short | `inputDisplayStyle` | short |
| 布局 分段：单行 / 双行 | `inputLayoutStyle` | horizontal |
| Font / Size 下拉 | `inputFontName` / `inputFontSize` | System Mono / 9 |
| Restore Defaults 按钮 | `restoreInputDefaults()` | — |
| 说明：可替代系统输入法指示器；启用后可在 系统设置 → 键盘 关闭系统图标 | — | — |

**联动置灰**（参考 `PowerSettingsView.updateEnabled()`）：
- 未勾选 Show → 其余全部置灰

## 7. StatusBarController 接入

- **刷新**：事件驱动为主——`DistributedNotificationCenter` 监听
  `kTISNotifySelectedKeyboardInputSourceChanged` → 主线程刷新 input 段。无需常规轮询（可选极低频
  兜底防漏事件）。
- **状态**：`latestInputSample`、监听 observer 句柄
- **渲染**：`renderInputImage(menuBarHeight:)` 返回 `(NSImage, isTemplate)`，按 `inputDisplayStyle`
  与 `inputLayoutStyle`
- **接入点**（与 Power 对称）：
  - `rebuildStatusItems()` 加 `case "input"`（分离模式独立 `inputStatusItem`）
  - `renderCombined` 的 `switch id` 加 `"input"` 分支
  - 分离模式渲染块加 input 分支
  - `applySettings()` 加 `lastShowInput` 重建判定
  - `deinit` / 关闭时移除通知监听
- **下拉菜单（切换 + 替代系统菜单）**：所有组件共用同一个 `menu`。`menuWillOpen` 中动态插入
  「输入法」子区：
  - 列出 `TISCreateInputSourceList` 里可选的键盘输入源（`isSelectable && category==键盘输入源`），
    当前项打勾（`state = .on`）。
  - 点击某项 → `TISSelectInputSource(src)` 切换；系统会发通知，回调即刷新菜单栏标签。
  - 末尾附「打开键盘设置…」项，跳
    `x-apple.systempreferences:com.apple.Keyboard-Settings.extension`（对齐系统菜单的设置入口）。
  - 明细行每次 `menuWillOpen` 重建（复用现有 network 明细行的动态插入/清理模式）。

> 替代性说明：系统输入菜单还含「显示器镜像/表情符号」等项，属系统级功能，**超出本组件范围**；
> 本组件覆盖输入源切换这一核心日常操作，足以让用户关闭系统图标。

## 8. Settings 变更

```
registerDefaults 增补：
  "componentOrder": ["network","cpu","power","clock","wifi","volume","input"]
  "showInput": false
  "inputDisplayStyle": 0     // 0=short 1=fullName 2=iconShort
  "inputLayoutStyle": 1      // 0=vertical 1=horizontal（默认单行）
  "inputFontSize": 9.0
  // inputFontName 为可空字符串

migrateOldKeys()：componentOrder 缺 "input" 时补加末尾（与 power/clock/wifi/volume 同法）
新增 restoreInputDefaults()
```

## 9. 边界与挑战

| 问题 | 处理 |
|------|------|
| 输入源种类繁多、ID 不统一 | 映射表覆盖常见（中/英/日/韩/注音/五笔），未知走 `other` 取本地化名首字兜底 |
| 中文含大量输入法变体 | 语言码 `zh` 优先归中文类；细分尽力而为 |
| CJK 字形在等宽字体下宽度不一 | 单行为主；双行/多组件并排时用定宽列（类似 network padded 列） |
| 通知回调线程 | `DistributedNotificationCenter` 回调切 `DispatchQueue.main` 再刷新 UI |
| 与系统输入法指示器重复 | 定位为**替代**（§11）：做完可关系统图标，非并存 |
| 短标签「代表字」主观 | 映射表可配置；提供「完整名称」样式给不喜欢代表字的用户 |
| 无（几乎不存在无输入源的 Mac） | 不做隐藏；极端 nil 时显示 `--` |
| 深浅色适配 | 文本渲染 `isTemplate = true` |

## 10. 实现步骤

1. `InputSourceMonitor.swift`：TIS 读当前输入源 → `InputSourceSample`；`InputKind` 归一 + 短标签映射；
   列出可选输入源 `entries()`；`select(_:)` 切换；注册/注销通知的 API
2. `Settings.swift`：键 + 默认 + 迁移 + `restoreInputDefaults()`
3. `StatusBarController.swift`：状态 + `renderInputImage`（三种样式）+ 三处接入 + 通知接线 +
   菜单切换列表（当前项打勾 + 点击切换 + 打开键盘设置入口）+ deinit 注销
4. `InputSourceSettingsView.swift`：面板 + 样式/布局/字体 + 联动置灰 + 替代系统图标说明
5. `SettingsWindowController.swift` + `GeneralSettingsView.swift`：Input 标签页（SF Symbol
   `keyboard` / `globe`）+ 排序名 `"input": "Input Source"`
6. 构建 → 打包 .app → 装 /Applications → 验证（切换拼音/ABC/日文…、各样式、单双行、菜单点击切换、
   打勾正确、打开键盘设置、排序）→ 关闭系统输入法图标做端到端替代验证

## 11. 与系统输入法指示器的关系：完全替代

**目标是取代**系统右上角的输入法指示器，做完后用户可在 系统设置 → 键盘 → 文本输入 → 输入菜单
里关闭系统图标。对齐清单：

| 系统指示器能力 | 本组件 | 说明 |
|----------------|--------|------|
| 显示当前输入源 | ✅ | §5，短标签/名称/图标三样式 |
| 切换时即时更新 | ✅ | §7 通知驱动 |
| 点击下拉切换输入源 | ✅ | §7 `TISSelectInputSource` |
| 当前项打勾 | ✅ | §7 `state = .on` |
| 打开键盘设置入口 | ✅ | §7 跳系统设置 |
| 图标辨识中/英/日 | ✅ | §3 映射 + §5.2 图标样式 |
| 显示器镜像/表情符号等系统项 | ❌ 超范围 | 属系统级功能，非输入源，不覆盖 |

覆盖了输入源切换这一核心日常操作后，用户即可放心关闭系统图标。额外收益：统一进本 App、可与
网速/CPU/时钟等**并排排序**、自定义样式与字体。
