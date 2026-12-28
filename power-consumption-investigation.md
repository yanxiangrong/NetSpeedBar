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

---

## 6. v1.2.0 歌词滚动回归排查与 `NowPlayingMarqueeView` 根治

加入 `nowPlayingLyricsEnabled`（歌词滚动/卡拉 OK）后，`v1.2.0`（PID `4930`）CPU 曾回到 **`28.5% ~ 39.4%`**（主线程空闲率仅 `0.18%`）：
- `scrollTick()`（30fps）重绘 `combined` 位图并替换 `button.image`，再次触发 `NSStatusItem _updateReplicants`（`37.3%`）和 `CA::Layer::display_if_needed`（`35.0%`）；
- `scrollTick()` 自身占 `13.7%`，而 `SpectrumView`（60fps）仅占 `0.86%`、`blinkTick()` 仅占 `0.86%`。

### 已落地优化

1. **新增 `Sources/NetSpeedBar/NowPlayingMarqueeView.swift`**：GPU `CALayer` 覆盖视图，仅在文本/字体/对齐/外观变化时一次性光栅化文字位图；滚动与卡拉 OK 擦除每帧只更新 layer `position` 与 `mask` 宽度，彻底不再重绘 `button.image`；支持点击穿透、深浅色自适应。
2. **`ComponentRenderer.swift`**：新增 `omitTitle` 和共享 `NowPlayingTitleMetrics`，合并/分离模式均复用同一套度量与 `lockDX` 对齐。
3. **`StatusBarController.swift`**：将 `scrollTickInterval` 从 `1/30s` 调整为 `1/20s`（20fps，与卡拉 OK 统一）并设置 `tolerance`；`scrollTick()` 仅更新 `NowPlayingMarqueeView`。

### 实测对比（`v1.2.0`，同一台机器，歌词/卡拉 OK 滚动 + 60fps 彩色频谱同时开启）

| 指标 | 优化前（PID `4930`） | 优化后（PID `6247`） | 改善 |
|---|---|---|---|
| **稳态 CPU** | `28.5% ~ 39.4%`（均值 ~`35.5%`） | **`11.3% ~ 16.3%`（均值 ~`14.3%`）** | **↓ ~60%** |
| **常驻内存（Footprint）** | `52.5M`（peak `67.5M`） | **`22M`** | **↓ ~58%** |
| **主线程空闲率（3s `sample`）** | `0.18%` (`3/1630`) | **`67.8%` (`1294/1909`)** | **↑ 377×** |
| **`scrollTick()` 自身占比** | `13.7%` (`224/1630`) | **`0.37%` (`7/1909`)** | **↓ 37×** |
| **`NSStatusItem _updateReplicants`** | `37.3%` (`608/1630`) | **`13.4%` (`255/1909`)** | **↓ ~64%** |
| **`tickAudioVisualizer()`（60fps）** | `0.86%` | **`0.68%` (`13/1909`)** | 极低 |
| **`blinkTick()`** | `0.86%` | **`0.99%` (`19/1909`)** | 极低 |

> 剩余 `~13.4%` 的 `_updateReplicants` 主要来自 `blinkTick()` 和 `nowPlaying` 每 `0.5s~1s` 更新时间/进度条触发的 `button.image` 替换；如需进一步压至 `< 5%`，可将闪烁圆点与进度条也迁至 `CALayer`。

---

## 7. 网速闪烁符号 + 播放时间/进度条 `CALayer` 化与 `AudioTap` 休眠暂停

### 已落地优化

1. **新增 `Sources/NetSpeedBar/NetworkBlinkOverlayView.swift`**：预光栅化网速上下行「静止/高亮」符号位图，`blinkTick()` 直接切换 `CALayer.contents`/`isHidden`，不再重绘整张 `button.image`；兼容横排/竖排及所有符号样式（空心圆/实心圆/箭头/自定义），支持点击穿透与深浅色自适应。
2. **新增 `Sources/NetSpeedBar/NowPlayingProgressView.swift`**：独立 GPU `CALayer` 渲染进度条与左右时间文字；`0.5s~1s` 更新时仅调整进度条宽度或替换单侧秒数小图，不再重绘 `button.image`，且无封面时 `NowPlaying` 底座可保持模板图。
3. **`ComponentRenderer.swift`**：新增 `omitSymbols`、`omitProgress` 及共享度量 `NetworkSymbolSlotMetrics` / `NowPlayingProgressMetrics`，将 `formatNowPlayingTime` 开放为模块内共享。
4. **`AudioTapManager.swift` & `StatusBarController.swift`**：
   - 监听 `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` 与 `NSWorkspace.willSleepNotification` / `didWakeNotification`，锁屏或休眠立即暂停 `AudioTap` 与频谱定时器；
   - 连续静音超过 `15s` 时暂停 `AudioTap` 并释放 `PreventUserIdleSystemSleep` 断言；卸载后 `0.5s` 检查 `kAudioDevicePropertyDeviceIsRunningSomewhere`，若输出设备空闲则监听该属性零耗电待机，有声音立即唤醒；若仍有应用占用输出设备（如静音通话）则自动恢复并退避 `60s`（且须重新检测到声音后再尝试暂停），避免蓝牙抖动或频繁重建。
   - 为 `blinkTimer` 增加 `tolerance`。

### 实测对比（`v1.2.0`，同一台机器，60fps 彩色频谱 + 30fps 歌词/卡拉 OK 滚动 + 网速闪烁 + 进度条/时间全开）

| 指标 | 上一轮（PID `6247`） | 本轮优化后（PID `9009`） | 改善 |
|---|---|---|---|
| **稳态 CPU** | `11.3% ~ 16.3%`（均值 ~`14.3%`） | **`5.8% ~ 12.0%`（均值 ~`8.4%`）** | **↓ ~41%**（较初始 `35.5%` **↓ ~76%**） |
| **常驻内存（Footprint）** | `22M` | **`20.9M`**（peak `25.3M`） | **↓ ~5%**（较初始 `52.5M` **↓ ~60%**） |
| **主线程空闲率（3s `sample`）** | `67.8%` (`1294/1909`) | **`80.3%` (`1477/1839`)** | **+12.5 pct** |
| **`NSStatusItem _updateReplicants`** | `13.4%` (`255/1909`) | **`6.1%` (`112/1839`)** | **↓ ~54%**（较初始 `37.3%` **↓ ~84%**） |
| **`blinkTick()`（30fps）** | `0.99%` (`19/1909`) | **`0.11%` (`2/1839`)** | **↓ 9×** |
| **`scrollTick()`（30fps）** | `0.37%` (`7/1909`) | **`0.43%` (`8/1839`)** | 极低 |
| **`tickAudioVisualizer()`（60fps）** | `0.68%` (`13/1909`) | **`1.03%` (`19/1839`)** | 极低 |
| **休眠断言（`PreventUserIdleSystemSleep`）** | 常驻 | 有声时活跃，静音 `>15s` 且无其他应用占用输出设备，或锁屏/休眠时释放 | 已落地 |

---

## 8. Wi-Fi `security()` 懒加载与 `NowPlaying` 底座去重

### 已落地优化

1. **`Sources/NetSpeedBar/WiFiMonitor.swift` & `StatusBarController.swift`**：
   - 将 `CWInterface.security()`（同步 `CoreWiFi currentScanResult` XPC 调用）移出 `WiFiMonitor.snapshot()`；
   - 新增 `WiFiMonitor.currentSecurity()`，仅在用户点开 Wi-Fi 下拉菜单时按需查询。
2. **`Sources/NetSpeedBar/StatusBarController.swift` (`applyNowPlayingSample`)**：
   - 当播放状态、封面对象（指针比对 `===`）、时长（取整秒）未变化且 `NowPlayingMarqueeView` / `NowPlayingProgressView` 已挂载时，直接更新图层（仅在标题或卡拉 OK 状态变化时重配文字图层），跳过 `markDirty("nowPlaying")` 与整栏位图重拍。

### 实测对比（`v1.2.0`，同一台机器）

| 指标 | 上一轮（PID `9009`） | 本轮优化后（PID `10319`） | 改善 |
|---|---|---|---|
| **稳态 CPU** | `5.8% ~ 12.0%`（~`8.4%`） | **`4.6% ~ 6.4%`（~`5.9%`）** | **↓ ~30%**（较初始 `35.5%` **↓ ~83%**） |
| **常驻内存（Footprint）** | `20.9M`（peak `25.3M`） | **`20.4M`**（peak `22.7M`） | **↓ ~61%**（较初始 `52.5M`） |
| **主线程空闲率（3s `sample`）** | `80.3%` (`1477/1839`) | **`91.0%` (`1783/1959`)** | **+10.7 pct** |
| **`NSStatusItem _updateReplicants`** | `6.1%` (`112/1839`) | **`3.1%` (`61/1959`)** | **↓ ~49%**（较初始 `37.3%` **↓ ~92%**） |
| **`CWInterface.security()`** | `1.1%` (`21/1839`) | **`0%`** | 彻底消除 |
| **`renderNowPlayingImage`** | `5` 样本 | **`0` 样本** | 底座冗余重绘消除 |
| **`blinkTick()`（30fps）** | `0.11%` (`2/1839`) | **`0.10%` (`2/1959`)** | 极低 |




