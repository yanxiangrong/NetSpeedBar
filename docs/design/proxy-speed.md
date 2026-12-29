# 设计文档:代理网速组件(Proxy Traffic)

## 1. 背景与目标

现有 NetSpeedBar 通过读取系统网卡字节数(`NET_RT_IFLIST2`)显示**整机网速**。本组件新增一个维度:通过 Clash / mihomo 的 RESTful 控制器 API,显示**流经代理的实时流量**(上/下行速度),并在下拉菜单里展示活跃连接数、累计流量、内核内存占用等详情。

典型兼容环境示例:
- 前端:**Clash Verge Rev**(`clash-verge-rev`)、**Mihomo Party** 等,内核 **mihomo**(如 v1.19.x)
- 控制器暴露方式:**Unix Socket** `/tmp/verge/verge-mihomo.sock`(默认无鉴权)或 **TCP HTTP** `http://127.0.0.1:9090`(可选 Bearer `secret`)

作为 `network` / `cpu` / `power` 之外的**第四个独立组件** `proxy`,可排序、可单独显示为独立菜单栏项。

## 2. 数据来源:mihomo 控制器 API

### 2.1 已验证的接口

**`GET /traffic`** —— SSE(Server-Sent Events)长连接,每秒推送一行 JSON:
```json
{"up":0,"down":28,"upTotal":13663900,"downTotal":104292550}
```
- `up` / `down`:**当前秒**的上/下行字节数(即字节/秒,服务端已算好速率,无需自己做差分)
- `upTotal` / `downTotal`:内核启动至今累计字节

**`GET /connections`** —— 单次请求返回快照:
```json
{
  "downloadTotal": 104292550,
  "uploadTotal": 13663900,
  "connections": [ ... ],   // 数组,长度=活跃连接数
  "memory": <字节>
}
```
- `connections.count`:活跃连接数
- `memory`:内核内存占用(字节)
- `downloadTotal` / `uploadTotal`:累计流量(与 /traffic 的 Total 一致)

**`GET /version`** —— 探活与内核识别:
```json
{"meta":true,"version":"v1.19.25"}
```

### 2.2 连接方式(双通道)

按需求支持两种传输,统一封装在下面的 `ProxyEndpoint` 抽象后:

| 方式 | 地址 | 鉴权 | 适用 |
|------|------|------|------|
| Unix Socket | `/tmp/verge/verge-mihomo.sock` | 无 | 本机 Clash Verge(默认) |
| TCP HTTP | `http://127.0.0.1:9090` | `secret`(Bearer) | 原版 Clash / ClashX / 远程 |

- **默认**:先尝试 Unix Socket 路径(用户可在设置里改路径)
- **备选**:用户可在设置里填 `http://host:port` + secret,切到 TCP 模式
- 鉴权:TCP 模式下,若填了 secret,所有请求带 `Authorization: Bearer <secret>` 头

> URLSession 原生支持 Unix Socket 需要通过 `URLProtocol` 或底层 socket。Swift 里最干净的做法:对 socket 模式用一个轻量的 **BSD socket + HTTP/1.1 手写请求** 客户端(仅需 GET + 读 chunked/SSE);对 TCP 模式用标准 `URLSession`。两者都实现同一个 `ProxyClient` 协议。

## 3. 架构设计(对齐现有代码模式)

现有组件的标准三件套:`XxxMonitor`(纯数据 enum/class)+ 在 `StatusBarController` 里采样&渲染 + `XxxSettingsView`(设置页)+ `Settings` 存偏好。代理组件遵循同样结构,但因为数据源是**网络异步流**而非同步系统调用,`ProxyMonitor` 需要是一个**有状态的长连接管理类**,而不是无状态 enum。

### 3.1 新增文件

```
Sources/NetSpeedBar/
├── ProxyClient.swift        # 传输层:Unix Socket / TCP 两种实现 + 协议
├── ProxyMonitor.swift       # 状态层:管理 SSE 长连接、断线重连、最新流量快照
├── ProxyFormatter.swift     # 显示格式化(可复用 SpeedFormatter,薄封装)
└── ProxySettingsView.swift  # 设置页
```

### 3.2 修改文件

| 文件 | 改动 |
|------|------|
| `Settings.swift` | 新增 proxy 相关默认值/accessor;`componentOrder` 默认追加 `"proxy"`;`migrateOldKeys` 补齐;`restoreProxyDefaults()` |
| `StatusBarController.swift` | 新增 `proxyStatusItem`;`rebuildStatusItems` 加 `"proxy"` 分支;`renderProxyImage`;接入 `renderCombined` 的 segment 组合;下拉菜单展示连接数/累计/内存;生命周期管理 ProxyMonitor 启停 |
| `SettingsWindowController.swift` | 新增 "Proxy" 工具栏标签页(SF Symbol `network.badge.shield.half.filled` 或 `shield.lefthalf.filled`) |
| `GeneralSettingsView.swift` | `componentNames` 加 `"proxy": "Proxy Traffic"` |

### 3.3 数据流

```
ProxyClient (socket/TCP)
   │  GET /traffic (SSE 长连接)
   ▼
ProxyMonitor  ──每秒回调──▶  StatusBarController
   │  持有 latestTraffic: {up,down,upTotal,downTotal}          │
   │  定时(比如每 2s)拉 /connections 更新 count/memory        ├─ displayProxyUp/Down (平滑/直取)
   │  断线时自动重连(指数退避)                                 └─ renderStatusBar() 里合成 proxy 段
   ▼
连接状态: .connected / .connecting / .disconnected / .noController
```

## 4. 关键设计点

### 4.1 SSE 长连接 vs 轮询
- `/traffic` 是 SSE 流,**服务端每秒主动推**。相比现有 0.25s 定时轮询网卡,这里更省事也更准——直接用推送的 `up`/`down` 即可,无需 `StatusBarController` 的 tick 累加逻辑。
- `ProxyMonitor` 内部维护后台线程/RunLoop 读取流,解析每行 JSON,回调主线程更新 `StatusBarController` 的 `displayProxyUp/Down`。
- **渲染节流**:SSE 每秒一次,直接触发一次 proxy 段重绘即可(比网卡的高频采样简单)。

### 4.2 断线与容错(核心健壮性)
代理软件可能未启动、被关闭、socket 路径变化、切换内核。状态机:

- **探活**:组件启用时先 `GET /version`。成功 → 建立 `/traffic` SSE;失败 → 进入 `.disconnected`。
- **重连**:SSE 断开后按 **指数退避**(1s→2s→4s→…→最长 30s)重试。
- **UI 表现**:
  - `.noController`(连不上):菜单栏该组件显示 `⚡ --`(或直接隐藏,见 4.3),下拉菜单提示"未连接到 Clash 控制器"。
  - `.connected`:正常显示速度。
- **不阻塞主线程**:所有网络 IO 在后台队列,主线程只收快照。

### 4.3 无代理时的隐藏策略
参考 power 组件"无电池自动隐藏"的模式:
- 若 `showProxy = true` 但控制器**始终连不上**(比如连续重连失败超过阈值),菜单栏组件**降级显示占位**而非直接消失(避免布局跳动),下拉菜单给出诊断信息。
- 提供设置项:「代理离线时隐藏组件」开关,让用户自选是"占位"还是"隐藏"。

### 4.4 菜单栏显示(速度 + 详情)
- **菜单栏**:双行,沿用网速风格
  ```
  ↑  1.2 KB/s      ← 代理上行(可加前缀符号区分,比如盾牌/闪电)
  ↓  3.4 MB/s      ← 代理下行
  ```
  复用现有 `SpeedFormatter.paddedSpeedComponents` 和 `SpeedLine` 绘制逻辑,与 network 组件视觉一致。为区分"这是代理不是网卡",第一行可加一个小前缀图标(如 `⇅` 或盾牌符号),或用不同符号。
- **下拉菜单**(`menuWillOpen` 里插入):
  ```
  Proxy:  ↑ 13.0 MB  ↓ 99.5 MB     (累计,来自 downloadTotal/uploadTotal)
  Active Connections: 11
  Core Memory: 45.3 MB
  Kernel: mihomo v1.19.25
  ```

### 4.5 与网卡网速的区别说明
- network 组件 = 整机所有 `en*`/`ppp*` 网卡流量(含本地、非代理)
- proxy 组件 = 只有走代理隧道的流量
- 两者并存有意义:能一眼看出"总流量里多少走了代理"。文档在设置页 desc 里向用户说明这点。

## 5. Settings 数据模型

```swift
// 默认值(registerDefaults)
"showProxy": false,
"proxyControllerMode": 0,          // 0=unixSocket, 1=tcp
"proxySocketPath": "/tmp/verge/verge-mihomo.sock",
"proxyControllerURL": "http://127.0.0.1:9090",
"proxySecret": "",
"proxyConnectionsInterval": 2.0,   // /connections 拉取间隔
"proxyFontSize": 9.0,
"proxyHideWhenOffline": false,
// componentOrder 默认: ["network","cpu","power","proxy"]
```

accessor 与 `restoreProxyDefaults()` 仿照现有 power 部分;`migrateOldKeys()` 里对已有用户的 `componentOrder` 补齐 `"proxy"`(现有代码已有同类补齐逻辑,追加一行即可)。

## 6. ProxySettingsView 设置项

- ☑ Show Proxy Traffic in Menu Bar
- 连接方式:分段控件 [Unix Socket] [HTTP]
  - Socket 模式:路径输入框(默认 `/tmp/verge/verge-mihomo.sock`)
  - HTTP 模式:URL 输入框 + Secret 输入框(SecureTextField)
- 「Test Connection」按钮:点了调 `/version`,旁边显示 ✅ mihomo v1.19.25 / ❌ 连接失败
- Connections 刷新间隔:下拉(1s/2s/5s/10s)
- ☑ 代理离线时隐藏组件
- 字体大小(复用现有 font/size 模式;是否共用 network 字体待定,倾向共用以减少配置项)
- Restore Defaults
- 说明文字:解释"代理流量"与"网卡流量"的区别

## 7. 安全与权限

- 仅本地回环 / Unix Socket 通信,不发起外部网络请求,沙盒安全。
- Secret 存 UserDefaults(明文)。这是本机菜单栏工具,风险等级与 Clash 自身 GUI 一致;如需更严可后续放 Keychain(本期不做)。
- 只读接口(GET),不调用任何修改代理配置的写接口。

## 8. 实现步骤(供后续开发排期)

1. `ProxyClient.swift`:定义 `ProxyClient` 协议 + `UnixSocketProxyClient` + `TCPProxyClient`;实现 `version()` / `trafficStream(onLine:)` / `connections()`。
2. `ProxyMonitor.swift`:连接状态机 + 断线重连 + 主线程回调。
3. `Settings.swift`:加字段。
4. `StatusBarController.swift`:接入采样、渲染、菜单、生命周期。
5. `ProxyFormatter.swift` + `ProxySettingsView.swift` + 设置窗口标签页。
6. 联调:分别验证 Unix Socket 模式与启用 `external-controller` 后的 TCP 模式。
7. 打包 `.app` 安装验证(同 power 组件流程)。

## 9. 待确认/风险

- **Unix Socket 的 Swift 实现**:URLSession 不原生支持 unix socket,需手写 BSD socket + 极简 HTTP/1.1 客户端读 SSE。这是本组件唯一的技术难点,需在步骤 1 做一个最小验证(能读到 /traffic 的行即可)。
- **SSE chunked 解析**:mihomo 的 /traffic 是按行推送的 JSON,不是标准 `data:` 前缀的 SSE,直接按 `\n` 切行解析即可。
- 若未来 mihomo 改协议字段名,需容错(用可选解析,缺字段不崩)。
