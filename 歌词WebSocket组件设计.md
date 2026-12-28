# 设计文档：本地 WebSocket 歌词功能

## 1. 目标

在「正在播放（Now Playing）」组件中新增可选的本地 WebSocket 歌词服务：
- 仅监听 `127.0.0.1:<port>`（默认端口 `27699`，可配置 `1024...65535`）；
- **默认关闭**：只有同时开启「在菜单栏显示正在播放」与「启用歌词 WebSocket 服务」时才会启动监听，关闭时立即停止服务并零后台开销；
- 使用系统原生 `Network.framework`（`NWListener` + `NWProtocolWebSocket.Options`），无第三方依赖；
- 将当前歌词渲染在歌名栏（替换歌名）；无歌词、刚开播尚未到首句时间、间奏空白或切歌未收到新歌词时自动回退显示歌名。

## 2. WebSocket 协议

连接地址：`ws://127.0.0.1:<port>`（任意路径均可，例如 `ws://127.0.0.1:27699/lyrics`）

### 客户端 → NetSpeedBar

1. **单行歌词（JSON）**
   ```json
   { "type": "lyric", "text": "夜空中最亮的星", "title": "夜空中最亮的星", "duration": 4.2 }
   ```
   - `type` 可省略；字段也兼容 `"lyric"`；
   - `title` 可选（用于与当前播放曲目绑定，避免切歌时 WS 先于 MediaRemote 到达而被误清空）；
   - 卡拉 OK 进度字段（可选，均支持秒与毫秒别名）：
     - `"progress": 0.42`：静态指定当前句进度 `0...1`（不启本地动画定时器）；
     - `"duration": 4.2`（或 `"durationMs": 4200`）+ 可选 `"elapsed": 0.5`（或 `"elapsedMs": 500`）：本地按 `rate` 平滑推进进度 `0 → 1`，暂停时自动冻结；
   - `text` 为空字符串或 `null` 时清空歌词，回退显示歌名。

2. **LRC 时间轴歌词（JSON，推荐）**
   ```json
   {
     "type": "lrc",
     "title": "夜空中最亮的星",
     "offset": 0,
     "lrc": "[00:12.50]夜空中最亮的星\n[00:17.20]能否听清"
   }
   ```
   - 支持 `[mm:ss.xx]`、`[mm:ss.xxx]`、`[mm:ss:xx]`、`[mm:ss]`、同行多时间戳、`[offset:±ms]`；
   - 自动忽略 `[ti:]`、`[ar:]`、`[al:]` 等元数据标签；
   - 空文本时间戳（如 `[01:20.00]`）作为间奏标记，期间回退显示歌名；
   - 本地根据 `NowPlayingSample.extrapolatedElapsed()` 与播放倍速 `rate` 用单次 `DispatchWorkItem` 精确调度下一句切换，无轮询开销。

3. **清空歌词**
   ```json
   { "type": "clear" }
   ```
   或发送空文本 `""`。

4. **纯文本直推**
   - 非 JSON 字符串：若包含 LRC 时间戳则自动按 LRC 解析，否则作为单行歌词直接显示。

5. **心跳与状态查询**
   - `{ "type": "ping" }` → 回复 `{ "type": "pong" }`
   - `{ "type": "getState" }` → 回复当前播控状态快照

### NetSpeedBar → 客户端

新连接建立、切歌、播放/暂停切换或进度大幅跳转（> 2s）时自动推送：
```json
{
  "type": "state",
  "isPlaying": true,
  "title": "Shape of You",
  "artist": "Ed Sheeran",
  "album": "÷ (Divide)",
  "duration": 234.0,
  "elapsed": 71.2,
  "rate": 1.0,
  "app": "Music",
  "lyric": "..."
}
```

### 安全与资源限制

- 严格绑定 IPv4 回环地址 `127.0.0.1`；
- 单条消息上限 `512 KB`；
- 最大并发连接数 `16`；
- 仅在开关开启时创建 `NWListener`，关闭后释放全部连接、取消定时器并清空状态。

## 3. 显示与回退规则

| 场景 | 歌名栏显示 |
|------|-----------|
| 歌词功能未开启 | 歌名（WS 服务不运行） |
| 无歌词 / 未收到推送 | 歌名 |
| LRC 刚开播，未到首句时间戳 | 歌名 |
| LRC 间奏空行 | 歌名 |
| 收到 `clear` 或空文本 | 歌名 |
| 切歌（新歌名与绑定歌名不匹配） | 清空旧歌词并显示新歌名 |
| 同曲目从 >10s 拖回 <3s（单行模式） | 清空单行歌词并显示歌名 |
| 开启卡拉 OK 擦除填充且有进度 | 底层 50% 透明度（`controlTextColor`，兼顾小字号可读性与对比度） + 顶层按进度从左到右裁剪 100% 实色（保持模板图以适配深浅色及非活动屏幕变暗）；仅动态外推进度时以 30fps 驱动（长歌词滚动匀速推进） |
| 歌词超过 `nowPlayingTextWidth` 且开启滚动（无卡拉 OK 进度） | 停顿 `0.6s` 后从头开始平滑滚动 |

## 4. 设置项（`Settings.swift`）

- `nowPlayingLyricsEnabled: Bool`（默认 `false`）
- `nowPlayingLyricsPort: Int`（默认 `27699`，范围 `1024...65535`）
- `nowPlayingLyricsKaraoke: Bool`（默认 `true`）

已纳入 `restoreNowPlayingDefaults()`。

## 5. 相关文件

- `Sources/NetSpeedBar/LyricsService.swift`：`LRCParser`、`LyricsStore`、`LyricsWebSocketServer`
- `Sources/NetSpeedBar/ComponentRenderer.swift`：`NowPlayingContext` 支持 `lyric` 与 `scrollStartTime`
- `Sources/NetSpeedBar/StatusBarController.swift`：服务启停、指令处理、LRC 精确调度与菜单状态展示
- `Sources/NetSpeedBar/Settings.swift`：开关与端口设置
- `Sources/NetSpeedBar/NowPlayingSettingsView.swift`：歌词设置区块与实时状态显示
- `Sources/NetSpeedBar/L10n.swift`：中英文文案
