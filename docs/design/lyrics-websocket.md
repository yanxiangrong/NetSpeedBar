# 设计文档：桌面歌词协议 v2（WebSocket）

## 1. 目标

在「正在播放（Now Playing）」组件中提供仅监听本机回环地址的 **桌面歌词协议 v2** WebSocket 服务端：
- 地址：`ws://127.0.0.1:<port>/lyrics`（默认端口 `27699`，可配置 `1024–65535`，任意路径均可）；
- 无 TLS、无鉴权；仅在同时开启「在菜单栏显示正在播放」与「启用歌词 WebSocket 服务」时运行，默认关闭；
- 使用系统原生 `Network.framework`（`NWListener` + `NWProtocolWebSocket.Options`），无第三方依赖；
- **不再兼容旧版 v1（`lrc` / `lyric` / 纯文本）**，协议简洁单一；
- **播放位置是唯一时钟**：暂停、倍速与跳转全部直接跟随系统「正在播放」的外推位置（`NowPlayingAdapter` 已启用 `--micros` 与时钟锚点防抖）。

## 2. 协议格式

- 上行帧：UTF-8 JSON 文本帧，单条消息上限 **512 KiB**，最大并发连接数 **16**。
- 下行回复：UTF-8 文本帧（接收成功回复 `{"type":"ok"}`，失败回复 `{"type":"error","message":"原因"}`）。

### 客户端 → 服务端

#### A. 替换整首歌时间轴（`lyrics`）

```json
{
  "type": "lyrics",
  "version": 2,
  "title": "示例曲目",
  "artist": "示例作者",
  "album": "",
  "lines": [
    {
      "startMs": 12000,
      "durationMs": 800,
      "text": "轻轻唱",
      "words": [
        {"text": "轻", "offsetMs": 0, "durationMs": 200},
        {"text": "轻", "offsetMs": 200, "durationMs": 200},
        {"text": "唱", "offsetMs": 500, "durationMs": 300}
      ]
    },
    {"startMs": 14500, "text": ""},
    {"startMs": 18000, "text": "这一句只有行时间"}
  ]
}
```

- `version`（可选，若提供必须为 `2`）
- `title` / `artist` / `album`：绑定系统当前曲目（忽略大小写与首尾空格）；空字段表示未知（通配）。若歌词先于系统切歌事件到达，先暂存，匹配后自动启用。
- `lines`：按 `startMs` 升序稳定排序。
  - `startMs`：必填，非负有限数字（毫秒）
  - `durationMs`：可选，非负有限数字（毫秒）
  - `text`：可选，为空串 `""` 时表示间奏，回退显示歌名
  - `words`：可选，逐字/逐段数组，每项含 `text`、`offsetMs`（相对行起点）、`durationMs`（`>= 0`）

#### B. 清空歌词（`clear`）

```json
{ "type": "clear" }
```

清空当前时间轴与暂存时间轴，恢复显示歌名。

#### C. 心跳 / 查询状态

- `{"type":"ping"}` → `{"type":"pong"}`
- `{"type":"getState"}` → 当前播控 `state` JSON

### 服务端 → 客户端（`state`）

连接建立、切歌、播停切换或进度大幅跳转（`> 2s`）时主动推送：

```json
{
  "type": "state",
  "isPlaying": true,
  "title": "示例曲目",
  "artist": "示例作者",
  "album": "",
  "duration": 234.0,
  "elapsed": 71.2,
  "rate": 1.0,
  "app": "Music",
  "lyric": "轻轻唱"
}
```

## 3. 显示与高亮规则

1. **行匹配**：取 `lines` 中最后一条 `startMs <= positionMs` 的行；首行前或空文本行回退显示歌名。
2. **有 `words`（逐字模式）**：每段独立计算：
   - `elapsedMs = positionMs - line.startMs - word.offsetMs`
   - `word.durationMs == 0`：`elapsedMs >= 0 ? 1 : 0`
   - `word.durationMs > 0`：`clamp(elapsedMs / word.durationMs, 0, 1)`
   - 渲染时按实际字体/字距测出每段精确像素区间 `[start, end]`，底层 `controlTextColor` **50%** 透明度，顶层按合并后的高亮区间裁剪为 **100%** 实色（连续单段走 `CALayer.frame` 快速路径，非连续多段走 `CAShapeLayer`）。
   - 该行所有分段均达到 `1.0` 后，自动停止 `30fps` 刷新定时器，等待下一行 `startMs` 到来。
3. **无 `words`（整行模式）**：行时长优先级：`line.durationMs` → `下一行 startMs - 当前行 startMs` → `歌曲 duration - 当前行 startMs` → `5000ms`；行持续显示到下一个时间戳。
4. **长歌词滚动**：按**显示区域**划分 **25% / 55% / 20%** —— 擦除前沿在左 25% 时不滚动，中间 55% 线性滚完 `[0, maxOffset]`，右 20% 保持滚到底。

## 4. 设置项（`Settings.swift`）

- `nowPlayingLyricsEnabled: Bool`（默认 `false`）
- `nowPlayingLyricsPort: Int`（默认 `27699`，范围 `1024–65535`）
- `nowPlayingLyricsKaraoke: Bool`（默认 `true`）

## 5. 相关文件

- `Sources/NetSpeedBar/LyricsService.swift`：v2 模型、校验解析、`LyricsStore`（含暂存匹配）、`LyricsWebSocketServer`
- `Sources/NetSpeedBar/ComponentRenderer.swift`：逐字像素区间测量、合并与兜底绘制、25%/55%/20% 滚动偏移
- `Sources/NetSpeedBar/NowPlayingMarqueeView.swift`：GPU `CALayer` / `CAShapeLayer` 逐字与整行遮罩渲染
- `Sources/NetSpeedBar/StatusBarController.swift`：服务启停、指令处理、精确切行调度与 `30fps` 刷新
- `Sources/NetSpeedBar/NowPlayingAdapter.swift`：`--micros` 时间戳与播放时钟稳态防抖
- `Sources/NetSpeedBar/Settings.swift` / `NowPlayingSettingsView.swift` / `L10n.swift`：设置与文案
