# NetSpeedBar 耗电问题排查报告

## 1. 现象与实测数据

对当前正在运行的进程（PID `44164`，`/Applications/NetSpeedBar.app/Contents/MacOS/NetSpeedBar`）进行采样与配置检查：

- **CPU 占用**：`47.2%`（累计 CPU 时间已达 `2619:02.65`，即 43 小时以上）
- **常驻内存**：Physical footprint `59.5M`
- **子进程**：`mediaremote-adapter.pl` 累计 `1:33.21`，当前 `0.0%`（不是主因）
- **主线程采样（2s，1ms 间隔，共 1161 个样本）**：
  - `657 / 1161 (56.6%)` 在 `__CFRunLoopDoTimers`
    - `481` 在 `-[NSStatusItem _updateReplicantsUnlessMenuIsTracking:]`（其中 `283` 直接卡在 `_redrawReplicantSnapshot` 光栅化）
    - `164` 在 `__NSFireTimer`：
      - `68` 在 `startVisualizerTimer()` -> `renderStatusBar()`（`60fps`）
      - `48` 在 `blinkTick()` -> `renderStatusBar()`（`30fps`）
      - `26` 在 `update()` -> `PowerMonitor.isLowPowerMode()` -> 同步执行 `/usr/bin/pmset -g`
      - `14` 在 `update()` -> `NetworkMonitor.snapshot()`
      - `7` 在 `update()` -> `PowerMonitor.snapshot()`（`telemetryWatts`）
  - `494 / 1161 (42.5%)` 在 `__CFRunLoopDoObservers` -> `CA::Transaction::flush()` -> `CA::Layer::display_if_needed()`（重绘状态栏窗口）
  - **仅 `2 / 1161 (0.17%)`** 在 `mach_msg2_trap` 空闲等待 —— 主线程几乎 100% 处于饱和状态。
- **Audio IO 线程**：`1160 / 1161` 在 `semaphore_wait_signal_trap` 等待，说明 AudioTap 回调本身 CPU 极低，**耗电根源在主线程的疯狂重绘**。

### 当前用户配置（关键触发项）

| 配置项 | 当前值 | 说明 |
|---|---|---|
| `separateComponents` | `false`（默认） | 合并模式：所有组件画进同一张 `NSImage` |
| `showAudioVisualizer` | `1` | 音频频谱已开启 |
| `audioVisualizerFPS` | `60` | 频谱定时器 60Hz |
| `blinkEnabled` / `symbolStyle` | `true`（默认）/ `1` | 闪烁定时器 30Hz |
| `showNowPlaying` / `nowPlayingOverflow` | `1` / `1` | 播放超长歌名时再叠加 30Hz 滚动定时器 |
| `showCPU` / `showPower` / `showWiFi` | `1` / `1` / `1` | 全部参与每帧合并重绘 |

---

## 2. 根因分析（按影响权重排序）

### P0（致命）：高频定时器无条件触发全量重绘 + 无静音/静止跳过

1. **音频频谱 60fps 全栏重绘**（`Sources/NetSpeedBar/StatusBarController.swift:1954-1993`）
   - 在合并模式（`separateComponents == false`）下，`tickAudioVisualizer()` 每秒 60 次直接调用 `renderStatusBar()`，导致网速、CPU、电池、Wi-Fi、正在播放跟着每秒全量重绘 60 次。
   - **静音/无音频播放时也没有降频或停止渲染**（`AudioFFTAnalyzer.process` 返回全 0 仍每帧继续画）。
   - 注意：项目中已有基于 `CALayer` 的 `SpectrumView.swift` 和 `CoreGridView.swift`，但主渲染路径并未使用，而是全走 `NSImage` CPU 光栅化。
2. **闪烁定时器 30fps 无条件重绘**（`Sources/NetSpeedBar/StatusBarController.swift:694-716`）
   - 即使无网络流量（`upPhase.isNaN && downPhase.isNaN`）或本帧上下行符号 `(upSym, downSym)` 与上一帧完全相同，`blinkTick()` 仍每秒 30 次调用 `renderStatusBar()`。
3. **三个独立高频定时器叠加**
   - `visualizerTimer`（60Hz）+ `blinkTimer`（30Hz）+ `scrollTimer`（30Hz，播放超长歌名时）互相独立，没有统一帧调度，也没有脏标记（dirty flag）。

### P0（致命）：惰性 `NSImage` 嵌套 + 双倍光栅化

- `ComponentRenderer` 的所有渲染函数以及 `renderCombined`（`Sources/NetSpeedBar/StatusBarController.swift:1114`）都返回 `NSImage(size:flipped:drawingHandler:)`。
- 这种 `NSImage` 是**惰性绘制**的，创建时不生成位图，等到绘制时才执行闭包。
- 实测调用栈显示，每次 `mainStatusItem?.button?.image = combined` 后：
  1. `CA::Layer::display_if_needed()` 执行一次完整绘制（递归触发所有子组件 `drawingHandler`）；
  2. AppKit 的 `NSStatusItem _updateReplicant` **又**执行一次 `_redrawReplicantSnapshot`，把同一套嵌套 `drawingHandler` 再光栅化一遍。
- 也就是说：**每帧实际被 CPU 光栅化了至少 2 次**，完全抵消了复用概念。

### P1（高）：子组件图像无缓存 & 每次渲染重复查询 `UserDefaults` / 字体 / 文本测量

1. **未变化组件每帧重算重画**（`Sources/NetSpeedBar/StatusBarController.swift:1038-1123`）
   - Power、CPU、Wi-Fi、Network 通常数秒才变化一次，但当前在每次 `renderStatusBar()` 中都重新渲染。
2. **渲染热路径穿透 `UserDefaults` 与 CoreText**
   - `sample` 明确捕获到：
     - `Settings.shared.*` 每次读取都走 `_CFPreferencesCopyAppValueWithContainerAndConfiguration`（`StatusBarController.swift` / `ComponentRenderer.swift`）
     - `Settings.shared.resolvedFont` 每次调用都走 `__NSGetSystemFontVariants` / CoreText 描述符查询（`Sources/NetSpeedBar/Settings.swift:1000-1087`）
     - `measureSpeedLine` / `drawSpeedLine` 每次调用 `NSString.size(withAttributes:)` 走完整 `NSCoreTypesetter` 排版与 Swift 字典桥接（`Sources/NetSpeedBar/ComponentRenderer.swift:81-116`）

### P1（高）：主线程同步执行子进程 `/usr/bin/pmset -g`

- `StatusBarController.swift:588-592` 每约 10 秒在主线程同步调用 `PowerMonitor.isLowPowerMode()`。
- `PowerMonitor.swift:130-137, 181-196` 通过 `Process` 同步 `fork/exec` `/usr/bin/pmset -g` 并阻塞 `readDataToEndOfFile()` + `waitUntilExit()`。
- 实测在 2s `sample` 中占 `26 / 1161 (2.2%)`，且导致主线程卡顿与嵌套 RunLoop observer 触发。
- **可零成本替代**：macOS 12+ 直接使用 `ProcessInfo.processInfo.isLowPowerModeEnabled` 属性 + `NSProcessInfoPowerStateDidChange` 通知，完全不需要起子进程。

### P2（中）：重复触发 `NSStatusItem` AutoLayout 与无谓的高频硬件采样

1. **重复设置 `button?.title = ""`**（`StatusBarController.swift:918, 925, ..., 1122`）
   - `sample` 显示 `setTitle:` 触发了 `-[NSStatusItem _adjustLength]` -> `layoutIfNeeded` -> AutoLayout 约束重建。应该只在初始化/变化时设一次（`if button.title != ""`）。
2. **`blinkActive` 导致全部指标以 `0.25s`（4Hz）过采样**（`StatusBarController.swift:466-468, 558-595`）
   - `powerUpdateInterval` 默认是 `5s`，但 `PowerMonitor.snapshot()` 在 `update()` 中每 `0.25s` 都执行一次（**20 倍过采样**），且 `telemetryWatts()` 每次都重新调用 `IOServiceGetMatchingService("AppleSmartBattery")` 和 `IORegistryEntryCreateCFProperties`。
   - `CPUMonitor.perCoreSnapshot()`（`host_processor_info`）同样在 `0.25s` 周期下每秒调用 4 次。
3. **Timer 未设置 `tolerance`**
   - 采样 `timer` 未设置 `tolerance`，不利于系统合并唤醒节能。
4. **AudioTap 常驻**
   - 即使没有音频输出，开启 `showAudioVisualizer` 时 CoreAudio Process Tap 仍处于启动状态，长期会阻碍音频子系统进入低功耗状态（`NowPlaying` 非播放或长时间静音时可考虑休眠或降频）。

### 其他顺带发现

- `ProxyMonitor.swift:172-215`：开启代理后每次 `pollOnce()` 会并发/串行发出 `/connections`、`/memory`、`/version`、`/configs` 4 个请求；若 `/connections` 列表很大，JSON 解析也有一定开销（目前未开启代理，不是本次耗电来源）。
- `StatusBarController.swift:72-78` 中 `PowerMonitor.isLowPowerMode()` 也在 `applySettings()` 主线程调用。

---

## 3. 优化建议（预期收益）

| 优先级 | 改动 | 预期收益 |
|---|---|---|
| **1 (P0)** | **位图化 + 分组件缓存 + 脏标记**：用 `NSBitmapImageRep`/离屏 `CGContext` 一次性光栅化替代惰性嵌套 `NSImage`，仅重画数据发生变化的组件，避免主窗口 + Replicant 双倍绘制 | 立即砍掉绝大部分 CPU 绘制开销 |
| **2 (P0)** | **按需渲染 / 静音与空闲停表**：<br>• `blinkTick()` 仅在上下行符号字符串实际变化时才渲染；无流量时停止 `blinkTimer`<br>• `tickAudioVisualizer()` 在静音且所有频段已归零后跳过渲染（并降低静音检测频率，如 5~10Hz）；仅在音频活跃时按配置帧率运行<br>• 合并多个高频定时器为单一受控调度 | 空闲时 CPU 预计从 `~47%` 降至 **`< 1%`** |
| **3 (P1)** | **移除 `/usr/bin/pmset -g` 轮询**：改用 `ProcessInfo.processInfo.isLowPowerModeEnabled` + `.NSProcessInfoPowerStateDidChange` | 彻底消除子进程创建与主线程阻塞 |
| **4 (P1)** | **缓存 Settings / NSFont / 属性字典**：仅在 `.settingsDidChange` 时重建字体和绘制属性；消除 `render*` 热路径的 `UserDefaults` 读取 | 显著降低每帧 CoreText / CFPreferences 开销 |
| **5 (P2)** | **修正过采样与 `setTitle:`**：<br>• `PowerMonitor.snapshot()` 仅在 `powerDisplayEveryN` 到期时采样（不再每 0.25s 读 IOKit）<br>• 只有 `button.title != ""` 才赋值 `""`<br>• 给主采样 `timer` 设置 `tolerance` | 减少内核/IOKit 唤醒与 AutoLayout 抖动 |
| **6 (进阶)** | **改用 `CALayer`（`SpectrumView` / `CoreGridView`）或降低默认 FPS**：频谱默认 30fps（而非 60fps），并考虑在状态栏中使用原生 `CALayer` 渲染频谱/核心网格（或只在分离模式下直接挂载 `SpectrumView`） | 即使播放音乐时也能维持极低 CPU |

---

## 4. 临时缓解办法（不改代码）

在修复合入前，用户可在设置中：
1. 关闭「音频频谱」（或将 FPS 从 `60` 调低至 `15`/`30`）；
2. 开启「分开显示组件」（`separateComponents`），避免频谱重绘拖累其他所有组件；
3. 关闭网速「闪烁」或「歌名滚动」。

---

## 5. 优化落地与实测对比

在不删减、不改变任何功能与设置的前提下，已完成以下改动并打包部署到 `/Applications/NetSpeedBar.app`：

1. **位图化 + 分组件缓存 + 脏标记**：`ComponentRenderer.makeBitmapImage` 立即光栅化为原生 RGBA premultiplied 位图（匹配主屏色彩空间）；`StatusBarController` 维护 `cachedSegments` 与 `dirtyComponents`，仅重绘变化组件；`button.title` 仅在非空时清空。
2. **静音/静止跳过与零开销系统 API**：`AudioFFTAnalyzer` 移除死计算并增加静音状态，`tickAudioVisualizer` 静音超过 1s 后降频至 10Hz 探测（有声音即刻恢复原 FPS）；`blinkTick` 仅符号变化时重绘；`scrollTick` 仅歌名确实超长时运行；`PowerMonitor.isLowPowerMode` 改为 `ProcessInfo.processInfo.isLowPowerModeEnabled` + 通知；`PowerMonitor.snapshot` 修正 20 倍过采样；`Settings` 缓存字体。
3. **接入 GPU `CALayer` 原生视图 & 恢复 CPU 过渡动画**：
   - 将项目里原有但闲置的 `SpectrumView`（GPU `CALayer`）重新挂载至状态栏（同时兼容分离/合并模式），60fps 更新彻底绕开 `button.image = ...` 触发的 `NSStatusItem _updateReplicants` 快照/XPC 风暴；
   - 将原本沦为死代码的 `CoreGridView` 重新接回，恢复 `0.25s easeOut` 平滑过渡动画（底部锚点固定、点击穿透、深浅色自适应）。
4. **退出清理**：在 `AppDelegate.applicationWillTerminate` 调用 `statusBarController.shutdown()`，退出时同步终止 `AudioTapManager` 与 `mediaremote-adapter.pl` 子进程。

### 实测数据（同一台机器，飞书音频通话活跃、`60fps` 频谱开启）

| 指标 | 优化前 | 第一轮优化（位图化+缓存） | 第二轮优化（`CALayer` 接回） |
|---|---|---|---|
| **稳态 CPU** | `47.2%` | `29% ~ 48%`（有声）/ `6.7% ~ 11.1%`（静音） | **`4.4% ~ 11.6%`（均值 ~`7.8%`）** |
| **主线程空闲率（`sample` 2s）** | `0.17%` (`2/1161`) | `82.7%`（静音） | **`85.9%` (`1211/1410`)** |
| **`NSStatusItem _updateReplicants`** | `41.4%` (`481/1161`) | `33.4%`（有声） | **`2.1%` (`29/1410`)** |
| **常驻内存（Footprint）** | `59.5M` | `28M ~ 46M` | **`17M`（降低 ~71%）** |
| **退出遗留 `mediaremote-adapter.pl`** | 有 | 有 | **无（已验证）** |

### 后续可选改进

- `coreaudiod` 仍因常驻 `AudioTap` 持有 `PreventUserIdleSystemSleep` 断言（即使无音频输出时），若需要进一步优化整机待机续航，可在长时间静音或锁屏/合盖时暂停 `AudioTap`。

