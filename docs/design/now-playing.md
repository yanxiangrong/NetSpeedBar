# 设计文档：正在播放组件（Now Playing）

## 1. 目标

新增菜单栏组件 **正在播放（nowPlaying）**，接入 `componentOrder` 排序/分离模式/字体体系。
通过私有框架 `MediaRemoteAdapter.framework` 读取 **Music.app / 系统音量控制中心** 当前播放
歌曲信息（歌名、艺人、专辑、封面、播放位置），在菜单栏以 **上下两栏** 呈现，并提供
**播放控制**下拉菜单。

### 已确认决策（用户评审）

- **上下两栏布局**：上栏歌名单行，下栏进度条，各占菜单栏一半高度（22px → 每栏 11px），
  互不挤压、无额外垂直间距。
- **歌名**：不加粗、非等宽字体（默认 9pt 系统普通字体，行高 11px）。
- **进度条行位置可控**：进度条在**底部**（歌名在上）或**顶部**（歌名在下），二选一。
- **左右时间独立选择**：左侧/右侧都各自可选 播放时间 / 总时长 / 剩余时间 / 不显示。
- **两种进度条布局**（可切换）：
  - **时间在两侧**（老布局）：`[左时间][进度条][右时间]` 同行，进度条标准 2px。
  - **时间在上方**（新布局）：数字在进度条上方一行，进度条细 1px、满宽、靠底。
- 关闭「无播放内容时隐藏」时：未播放则显示 ♪ 占位。
- 下拉菜单提供 上一首 / 播放·暂停 / 下一首 控制。

## 2. 数据源：MediaRemote 私有框架

```

Vendor/mediaremote-adapter/
  mediaremote-adapter.pl        // perl CLI：stream / send
  MediaRemoteAdapter.framework  // 私服框架封装，含 MediaRemoteAdapter.h

stream --debounce=150           // 以 JSON 行流式接收状态变更
send <N>                        // 发送 MRACommand 控制命令（一次性子进程）
```

`NowPlayingAdapter` 在单一 generation 会话中缓存最近一份 `NowPlayingSample`
（歌名/艺人/封面/时长/已播），并做 debounce（150ms）。控制命令经一次性 `send` 进程：
`kMRAPreviousTrack=5`、`kMRATogglePlayPause=2`、`kMRANextTrack=4`。
进程持有于 `commandProcesses`，退出时清理，输出丢弃。

## 3. 布局规格（当前设置下的实测尺寸）

基准：菜单栏高度 22px；歌名字号 9pt（行高 11px）；测试字体 `("0:00")@7pt` 高 9px。

```
┌──────────────────────────── 22px ────────────────────────────┐
│ 上栏（11px）歌名 9pt  → [10,21]（顶边距 pad=1）                  │
│                                                              │
│ 下栏（11px）进度行 [0,11]                                      │
│   · 布局「时间在上方」：                                         │
│       数字行 9px(y 2..11) → 0.5px 间隙 → 1px 细条(y 0.5..1.5) → 0.5px 底边 │
│   · 布局「时间在两侧」：时间与 2px 条同行垂直居中，条被固定时间槽夹住    │
└───────────────────────────────────────────────────────────────┘
```

关键常量/规则：

- **行高**：`rowH` 按下栏内容推算，无时间=条+1.5px；「上方」布局有时间为
  `timeProbeH(9) + 0.5 + 1 + 0.5 = 11px`；「两侧」布局无间隙、也收敛到 11px。
- **进度行位置**：`rowY = progressPos == .top ? 22 - rowH : 0`（y 向上，非翻转坐标）。
- **歌名锚定**：进度条在底部 → 歌名贴顶（`y = 22 - titleH - 1`）；进度条在顶部 → 歌名贴底。
- **歌名**：9pt 系统普通字体（不加粗、非等宽），行高 11px，正好占满半栏。
- **时间字体**：`monospacedDigitSystemFont(尺寸 = 歌字号-2，范围 6...9)` → 当前 7pt。
- **进度条宽度** = 文字区固定宽 `nowPlayingTextWidth`（默认约 60px），两端到边。
- **左右时间与进度条间距**：0.5px。
- **固定文本区**：组件总宽 = 封面槽(14px + 3px 间隙) + 固定文本宽，不随歌名/数字长度跳动。

### 两种布局实现差异

| 布局 | 垂直排布 | 条宽 | 条高 | 时间防抖 |
|------|----------|------|------|----------|
| `beside`（时间在两侧） | 时间与条同行，条垂直居中 | 左右时间槽（固定锚宽）之间 | 2px | 固定槽宽 |
| `above`（时间在上方） | 数字在上、条靠底 | 满宽 textRegionW | 1px（细分） | 不依赖槽宽 |

## 4. 进度条颜色

三选一：主题色（`controlAccentColor`）/ 自定义（hex，如 `#FF9F0A`）/ 纯白。
非主题色时 `isTemplate = !hasArtwork && !forceColor`，`forceColor = showProgress && color != .accent`
——否则模板图会把颜色画成 alpha，丢失所选颜色。

## 5. 歌名过长

`nowPlayingOverflow`：省略号（二分截断，含 …）或 滚动（写满文字区、clip 边界，
`CFAbsoluteTimeGetCurrent()*18px/s` 循环，周期 = rawW + 24，30fps `scrollTimer`）。

## 6. 占位 / 隐藏

未播放（无 sample 或 `!isPlaying`）：
- `nowPlayingHideWhenIdle = true` → 组件隐藏；
- `false` → 显示 ♪（垂直居中，模板图）。
`updateScrollTimer()` 在 `renderStatusBar` 末尾更新：滚动仅当 滚动模式 && 可见 && 播放中。

## 7. Settings 键

```
registerDefaults / migrateOldKeys：
  showNowPlaying: false, nowPlayingHideWhenIdle: true, nowPlayingFontName: "",
  nowPlayingFontSize: 9.0, nowPlayingShowArtwork: true, nowPlayingShowProgress: true,
  nowPlayingArtworkFallback: 0, // 0=无封面显示默认图 1=无封面收起封面位置
  nowPlayingTextWidth: 60.0, nowPlayingTextAlign: 0,
  nowPlayingLeftTime: 3, nowPlayingRightTime: 3,   // 0=播放 1=总长 2=剩余 3=不显示
  nowPlayingProgressPos: 0,   // 0=底部(歌名在上) 1=顶部(歌名在下)
  nowPlayingProgressLayout: 0,// 0=时间在两侧(2px) 1=时间在上方(1px)
  nowPlayingProgressColor: 0, // 0=主题色 1=自定义 2=纯白
  nowPlayingProgressCustomColor: "#FF9F0A",
  nowPlayingOverflow: 0       // 0=省略号 1=滚动
restore 列表含以上全部键
```

枚举：`NowPlayingTimeMode / NowPlayingProgressPos / NowPlayingProgressLayout /
NowPlayingProgressColor / NowPlayingOverflow / NowPlayingArtworkFallback`。已移除历史键：`nowPlayingLayoutStyle`、
`nowPlayingShowElapsed`、旧 `nowPlayingRightTime`、旧 `nowPlayingProgressStyle`。
`NSColor.init?(hex:)` / `hexString` 扩展在 Settings.swift。

## 8. 下拉菜单

构建顺序：状态行（播放中/暂停 + 曲目·艺人）→ 播放控制（上一首 / 播放·暂停 / 下一首，
SF Symbol，pointSize 13）→ 分隔线 → 「打开 Music」。菜单项随 `isPlaying` 切换
play.fill / pause.fill 图标。

## 9. 边界与挑战

| 问题 | 处理 |
|------|------|
| 封面到达/缺失导致总宽跳动 | 无封面时可选「默认图」（保留槽位，宽度稳定）或「不占位」（收起；该模式下不锁定历史宽度） |
| 数字位数变化导致进度条抖动 | 「两侧」布局用固定时间槽；「上方」布局条与数字分离 |
| 模板图吞颜色 | 非主题色时强制非模板图 |
| 歌名字号/宽度超高 | 行高按 11px 收紧（gap 0.5 / bottom 0.5），两栏刚好拼满 22px |
| 老用户存值迁移 | 旧 progressPos 前枚举 top=0/bottom=1，新枚举 bottom=0/top=1，0 恰好映射底部 |

## 10. 歌词功能：评估后放弃

> 决策日期：2026-10-09 · 结论：**不做**，不进入实现。

**需求**：在 Now Playing 内滚动显示正在播放歌曲的歌词（QQ 音乐可显示桌面歌词/状态栏歌词）。

**评估结论**
- MediaRemote（含任何私有框架）**不暴露歌词**，无法截获 QQ 音乐正在显示的那一颗词。
- 唯一可行路径是 **网络歌词 API**（按当前 歌名+歌手+时长 匹配后另行取词）：
  - 网易云 / Lrclib.net / QQ 音乐 web 接口均可，内容与 QQ 桌面歌词同源，可实现同款效果；
  - 但 QQ 接口需要 sign / 登录态 / 设备指纹，有**限流**，闭源侧一改即失效（历史上多轮失效）；
  - 匹配非 100%，翻唱/未收录曲目必须降级隐藏；
  - 读 QQ 音乐本地歌词缓存（App 容器内，可能 .qrc 加密，版本更新即坏）不可靠，排除。
- 因需额外联网、稳定性差、仅在极小空间展示一行，性价比低 → 用户拍板放弃。

**保留的空间代价**：菜单栏仅 22px，若将来重启此需求，落地形态仍是「歌词行与歌名行切换」或
当下歌行覆盖歌名滚动，详情放下拉菜单。

## 11. 相关文件

- `Sources/NetSpeedBar/ComponentRenderer.swift`：`renderNowPlaying`（两栏布局主体）、
  `nowPlayingTruncate`、封面裁剪绘制
- `Sources/NetSpeedBar/Settings.swift`：枚举、属性、默认值/restore、NSColor hex 扩展、`resolvedNowPlayingFont`
- `Sources/NetSpeedBar/StatusBarController.swift`：`scrollTimer`/`updateScrollTimer`、
  `buildNowPlayingSection`、nowPlaying 播放控制动作
- `Sources/NetSpeedBar/NowPlayingAdapter.swift`：stream 流式读取 + `send(command:)` 控制
- `Sources/NetSpeedBar/NowPlayingSettingsView.swift` + `L10n.swift`：设置界面与文案
- `Vendor/mediaremote-adapter/`：perl CLI + MediaRemoteAdapter.framework