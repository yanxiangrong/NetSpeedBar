# NetSpeedBar

[English](README.md) | **简体中文**

[![CI](https://github.com/yanxiangrong/NetSpeedBar/actions/workflows/ci.yml/badge.svg)](https://github.com/yanxiangrong/NetSpeedBar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/yanxiangrong/NetSpeedBar)](https://github.com/yanxiangrong/NetSpeedBar/releases)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

轻量级 macOS 原生菜单栏监控与效率工具，基于 Swift 与 AppKit 开发，零第三方 Swift 依赖，低开销，支持模块化组合与实时预览。

![NetSpeedBar 菜单栏预览](docs/images/menubar-preview.png)

## 界面预览

### 组件总览

![组件总览](docs/images/components-showcase.png)

### 设置窗口

| 通用设置（深色模式） | 音频可视化（深色模式） |
| :---: | :---: |
| ![通用设置](docs/images/settings-general.png) | ![音频可视化设置](docs/images/settings-audio-visualizer.png) |

| 电池与功率（深色模式） | 网速监控（浅色模式） |
| :---: | :---: |
| ![电池与功率设置](docs/images/settings-power.png) | ![网速设置浅色模式](docs/images/settings-network-light.png) |

## 功能特性

NetSpeedBar 内置 **10 个可独立开关、自由拖拽排序的菜单栏组件**，支持 **合并为单个状态栏项** 或 **拆分为独立状态栏项**：

| 组件 | 说明 |
| --- | --- |
| **网速 (Network Speed)** | 实时上下行速率显示，支持单行/双行布局、收发闪烁指示（箭头、空心/实心圆点、自定义符号）、字体、精度与刷新间隔配置。 |
| **CPU 使用率 (CPU Usage)** | 支持逐核心网格或百分比显示，提供单色填充与渐变色模式。 |
| **电池与功率 (Battery / Power)** | 通过 IOKit 读取电量及电池充放电/适配器/整机功率，支持低电量与低功耗提示、多种充电图标样式/融合位置及轻量动画。 |
| **时钟 (Clock)** | 支持 12/24 小时制、AM/PM、星期、日期、秒、冒号闪烁，以及自定义 `DateFormatter` 格式。 |
| **Wi-Fi** | 菜单栏显示信号格数、百分比或 dBm，提供多种图标风格（同心弧、实心扇形、左下圆点扇形）。下拉菜单可查看链路详情并扫描/连接附近网络。 |
| **音量 (Volume)** | 显示百分比或音量条，根据输出设备自动匹配 SF Symbol 图标与静音状态，支持下拉菜单快速切换输出设备。 |
| **代理网速 (Proxy Speed)** | 通过 **mihomo（Clash）** RESTful 控制器 API（如 Clash Verge Rev、Mihomo Party）实时显示代理流量，支持 **Unix Socket** 与 **HTTP/TCP** 模式，下拉菜单展示连接数、内核内存与版本信息。 |
| **输入法 (Input Source / IME)** | 使用系统图标或自定义缩写显示当前输入法状态，支持快捷切换。 |
| **音频可视化 (Audio Visualizer)** | *（需要 macOS 14.2+）* 基于 **Core Audio Process Tap** 实时捕获系统音频，**无需虚拟声卡**。支持柱状频谱、镜像频谱、波形、极简四种样式，16/24/32 频段、自动增益、配色模式及 30/60 FPS。 |
| **正在播放 (Now Playing)** | 基于 `mediaremote-adapter` 展示当前播放曲目、专辑封面（支持无封面占位或自动收起）、进度条与超长歌名滚动。可选启用本机 **桌面歌词协议 v2** WebSocket 服务（`ws://127.0.0.1:<port>/lyrics`），支持逐字卡拉 OK 高亮。 |

其他特性：
- **实时预览设置窗口：** 每个标签页均提供实时效果预览，窗口支持自由缩放与纵向滚动。
- **全局布局控制：** 支持拖拽调整组件顺序、精细调节符号/单位/组件间距以及系统菜单栏项间距。
- **双语界面：** 支持跟随系统、English、简体中文。
- **开机自启：** 基于原生 `SMAppService` 实现。
- **自动更新：** 自动检查 GitHub Releases，支持应用内一键下载、替换并重启。

## 系统要求

- **macOS 13.0 (Ventura)** 及以上版本
- **音频可视化** 功能需要 **macOS 14.2 (Sonoma)** 及以上版本（Core Audio Process Tap）
- 从源码编译需要 **Swift 5.9+**（Xcode 15+ 或 Command Line Tools）

## 安装

### 方式一：下载预编译版本（推荐）

1. 前往 [Releases](https://github.com/yanxiangrong/NetSpeedBar/releases) 下载最新 `NetSpeedBar-<version>-macOS.zip`（Universal 通用二进制，支持 Apple Silicon 与 Intel）。
2. 解压并将 `NetSpeedBar.app` 拖入 `/Applications/`。
3. 若版本采用 ad-hoc 签名，首次打开可能被 macOS Gatekeeper 拦截，可执行以下命令移除隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/NetSpeedBar.app
   ```
4. 打开 `/Applications/NetSpeedBar.app`。

### 方式二：从源码编译打包

```bash
git clone https://github.com/yanxiangrong/NetSpeedBar.git
cd NetSpeedBar

# 编译 Release 二进制
swift build -c release

# 打包为标准 .app（自动拷贝 Vendor 资源并执行 ad-hoc 签名）
./Scripts/package_app.sh .build/release/NetSpeedBar 1.2.1 dist

# 安装到 /Applications 并启动
rm -rf /Applications/NetSpeedBar.app
cp -R dist/NetSpeedBar.app /Applications/
open /Applications/NetSpeedBar.app
```

> 提示：可将示例中的 `1.2.1` 替换为你希望写入 `Info.plist` 的版本号。

## 更新

- **应用内更新：** 启动后会延迟静默检查 GitHub Releases，发现新版本时可一键下载替换并重启（也可通过菜单手动检查）。
- **源码更新：**
  ```bash
  git pull origin main
  swift build -c release
  ./Scripts/package_app.sh .build/release/NetSpeedBar dev dist
  pkill -x NetSpeedBar || true
  rm -rf /Applications/NetSpeedBar.app
  cp -R dist/NetSpeedBar.app /Applications/
  open /Applications/NetSpeedBar.app
  ```

## 权限与隐私

NetSpeedBar **不包含任何遥测或统计上报**，仅在你使用对应功能时申请系统权限：

| 权限 | 触发场景 | 用途 |
| --- | --- | --- |
| **定位服务** | 打开 Wi-Fi 下拉菜单或扫描附近网络 | macOS 13+ 读取当前 SSID 与扫描 Wi-Fi 网络的强制要求；仅在菜单栏显示信号图标/强度时不需要。 |
| **音频捕获** | 开启音频可视化（macOS 14.2+） | 通过 Core Audio Process Tap 在内存中实时计算 FFT 频谱，不会录制、保存或上传任何音频数据。 |

对外网络请求仅限于：
- 检查更新：`https://api.github.com/repos/yanxiangrong/NetSpeedBar/releases/latest`
- 连接你手动配置的代理控制器地址（仅在开启「代理网速」组件时）

## 进阶配置

### 代理网速（mihomo / Clash）

支持连接本地或远程的 mihomo（Clash）RESTful API 控制器：
- **Unix Socket 模式（默认）：** 如 `/tmp/verge/verge-mihomo.sock`（无需密钥，兼容 Clash Verge Rev 等客户端）。
- **HTTP（TCP）模式：** 如 `http://127.0.0.1:9090`，支持可选 Bearer Secret。

> 注意：HTTP 模式下填写的 Secret 当前保存在 macOS `UserDefaults` 中，本机使用时推荐优先采用 Unix Socket 模式。

详见 [docs/design/proxy-speed.md](docs/design/proxy-speed.md)。

### 桌面歌词协议 v2（WebSocket）

「正在播放」组件内置可选的本机回环 WebSocket 服务（**默认关闭**）：
- 监听地址：`ws://127.0.0.1:<port>/lyrics`（默认端口 `27699`，可配置 `1024–65535`，仅监听本机回环地址）。
- 支持结构化 v2 时间轴 JSON（`type: "lyrics"`、`version: 2`、可选逐字 `words` 时间片），以及 `clear`、`ping`、`getState` 指令。
- 在连接建立、切歌、播停切换与进度跳转（`> 2s`）时主动推送 `state` 状态帧。

完整协议规范见 [docs/design/lyrics-websocket.md](docs/design/lyrics-websocket.md)。

## 项目结构

```text
NetSpeedBar/
├── Package.swift                 # SwiftPM 清单（零外部 Swift 依赖）
├── Info.plist                    # 应用元数据与权限描述
├── Scripts/package_app.sh        # .app 打包、Vendor 拷贝、签名与 ZIP 脚本
├── Vendor/mediaremote-adapter/   # 内置 MediaRemote 适配器（BSD 3-Clause）
├── Sources/NetSpeedBar/
│   ├── *Monitor.swift            # 系统数据采集与监听
│   ├── *Formatter.swift          # 数值与文本格式化
│   ├── *SettingsView.swift       # 各组件设置面板
│   ├── ComponentRenderer.swift   # 菜单栏与预览共享渲染器
│   ├── ComponentPreview.swift    # 设置页示例预览数据
│   ├── StatusBarController.swift # 状态栏编排、调度器与下拉菜单
│   ├── LyricsService.swift       # 桌面歌词协议 v2 WebSocket 服务
│   ├── AudioTapManager.swift     # Core Audio Process Tap 音频采集
│   ├── AudioFFTAnalyzer.swift    # Accelerate vDSP FFT 频谱分析
│   ├── Updater.swift             # GitHub Releases 自动更新器
│   ├── Settings.swift            # UserDefaults 配置管理
│   └── L10n.swift                # 中英文双语本地化
└── docs/                         # 组件设计文档与架构说明
```

## 文档

更多组件设计文档、协议说明与性能优化笔记请查阅 [docs/README.md](docs/README.md)。

## 参与贡献

欢迎提交 Issue 或 PR！提交前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 安全反馈

如发现安全问题，请按 [SECURITY.md](SECURITY.md) 中的说明通过 GitHub Security Advisories 私密反馈。

## 致谢

- [`mediaremote-adapter`](https://github.com/ungive/mediaremote-adapter)（Jonas van den Berg，BSD 3-Clause）—— 提供新版 macOS 下的「正在播放」元数据与播控能力。完整声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
