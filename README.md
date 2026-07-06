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

# 打包为 .app 并安装到 /Applications
mkdir -p /Applications/NetSpeedBar.app/Contents/MacOS
mkdir -p /Applications/NetSpeedBar.app/Contents/Resources
cp .build/release/NetSpeedBar /Applications/NetSpeedBar.app/Contents/MacOS/NetSpeedBar
cat > /Applications/NetSpeedBar.app/Contents/Info.plist << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>NetSpeedBar</string>
    <key>CFBundleIdentifier</key>
    <string>com.yanxiangrong.NetSpeedBar</string>
    <key>CFBundleName</key>
    <string>NetSpeedBar</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# 启动
open /Applications/NetSpeedBar.app
```

## 更新

```bash
git pull origin main
swift build -c release
cp .build/release/NetSpeedBar /Applications/NetSpeedBar.app/Contents/MacOS/NetSpeedBar
pkill -x NetSpeedBar; open /Applications/NetSpeedBar.app
```
