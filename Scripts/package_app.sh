#!/usr/bin/env bash
# ==============================================================================
# Scripts/package_app.sh
# 将编译出的 NetSpeedBar 二进制打包为标准的 macOS .app Bundle 并生成 zip 包
#
# 用法:
#   package_app.sh <binary-path> <version> [output-dir]
#
# 示例:
#   ./Scripts/package_app.sh .build/release/NetSpeedBar 1.2.0 dist
# ==============================================================================

set -euo pipefail

BINARY_PATH="${1:-}"
VERSION="${2:-1.0.0}"
OUTPUT_DIR="${3:-dist}"

if [ -z "$BINARY_PATH" ] || [ ! -f "$BINARY_PATH" ]; then
    echo "错误: 二进制文件不存在: '$BINARY_PATH'" >&2
    echo "用法: $0 <binary-path> <version> [output-dir]" >&2
    exit 1
fi

# 规范化版本号（去掉可能附带的 'v' 前缀）
CLEAN_VERSION="${VERSION#v}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="NetSpeedBar"
APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> 准备输出目录: ${OUTPUT_DIR}"
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> 复制二进制文件..."
cp "$BINARY_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

echo "==> 生成 Info.plist (版本: ${CLEAN_VERSION})..."
if [ -f "${REPO_ROOT}/Info.plist" ]; then
    cp "${REPO_ROOT}/Info.plist" "${CONTENTS_DIR}/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${CLEAN_VERSION}" "${CONTENTS_DIR}/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string ${CLEAN_VERSION}" "${CONTENTS_DIR}/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${CLEAN_VERSION}" "${CONTENTS_DIR}/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string ${CLEAN_VERSION}" "${CONTENTS_DIR}/Info.plist"
else
    cat > "${CONTENTS_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>com.yanxiangrong.${APP_NAME}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleVersion</key>
    <string>${CLEAN_VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${CLEAN_VERSION}</string>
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
fi

# 复制 Vendor 资源（如 mediaremote-adapter）
VENDOR_SRC="${REPO_ROOT}/Vendor/mediaremote-adapter"
if [ -d "$VENDOR_SRC" ]; then
    echo "==> 复制 Vendor 资源: mediaremote-adapter..."
    mkdir -p "${RESOURCES_DIR}/mediaremote-adapter"
    cp -R "${VENDOR_SRC}/"* "${RESOURCES_DIR}/mediaremote-adapter/"
fi

# 代码签名（如果有传入证书 IDENT 则使用，否则默认进行 ad-hoc 签名）
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
echo "==> 进行代码签名 (Identity: ${SIGN_IDENTITY})..."
# 对嵌套的框架先签名
if [ -d "${RESOURCES_DIR}/mediaremote-adapter/MediaRemoteAdapter.framework" ]; then
    codesign --force --timestamp=none --sign "$SIGN_IDENTITY" "${RESOURCES_DIR}/mediaremote-adapter/MediaRemoteAdapter.framework" 2>/dev/null || true
fi
codesign --force --deep --timestamp=none --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> 打包为 ZIP 压缩包..."
ZIP_NAME="${APP_NAME}-${CLEAN_VERSION}-macOS.zip"
ZIP_PATH="${OUTPUT_DIR}/${ZIP_NAME}"
rm -f "$ZIP_PATH"
# 使用 ditto 保留 macOS 扩展属性和软链接
(cd "$OUTPUT_DIR" && ditto -c -k --sequesterRsrc --keepParent "${APP_NAME}.app" "$ZIP_NAME")

echo "==> 打包完成: ${ZIP_PATH}"
