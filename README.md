# NetSpeedBar

macOS 菜单栏网速 & CPU 监控工具，支持实时显示上下行速率和 CPU 使用率。

## 系统要求

- macOS 13.0+
- Swift 5.9+（Xcode 15+）

## 安装

```bash
# 克隆仓库
git clone git@github.com:yanxiangrong/NetSpeedBar.git
cd NetSpeedBar

# 编译
swift build -c release

# 安装到 /Applications
cp .build/release/NetSpeedBar /Applications/NetSpeedBar

# 启动
open /Applications/NetSpeedBar
```

## 更新

```bash
git pull origin main
swift build -c release
cp .build/release/NetSpeedBar /Applications/NetSpeedBar
pkill -x NetSpeedBar; open /Applications/NetSpeedBar
```
