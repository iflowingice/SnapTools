#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="SnapFinderApp"
DIST_DIR="${PROJECT_DIR}/dist"
STAGE_DIR="${DIST_DIR}/stage"
APP_BUNDLE="${STAGE_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
DMG_PATH="${DIST_DIR}/${APP_NAME}-Universal.dmg"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-Universal.zip"

cd "${PROJECT_DIR}"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "▶ [1/4] 正在编译 Intel (x86_64) 版本..."
swift build -c release --arch x86_64
X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/${APP_NAME}"

echo "▶ [2/4] 正在编译 Apple Silicon (arm64) 版本..."
swift build -c release --arch arm64
ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/${APP_NAME}"

echo "▶ [3/4] 正在合并为 Universal 通用双架构并封装 .app..."
rm -rf "${DIST_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

lipo -create "${X86_BIN}" "${ARM_BIN}" -output "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
lipo -info "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>SnapFinder</string>
    <key>CFBundleExecutable</key>
    <string>SnapFinderApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.flowingice.SnapFinderApp</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SnapFinderApp</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>SnapFinderApp 需要控制 Finder，以支持调起系统「显示简介」等功能。</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

cat > "${STAGE_DIR}/安装与首次打开说明.txt" << 'EOF'
SnapFinder（macOS 通用双架构版 · 支持 Intel 与 M1/M2/M3/M4 芯片）
系统要求：macOS 13 (Ventura) 及以上

【1. 安装方法】
将 SnapFinderApp.app 拖入「应用程序（Applications）」文件夹即可。

【2. 首次打开被系统拦截怎么办？（只需操作一次）】
因为本工具采用免费本地签名，未购买苹果付费公证，通过聊天软件或网盘传输后首次打开可能会被 macOS 拦截：
- 情况 A：提示「无法验证开发者」
  → 打开「系统设置 → 隐私与安全性」，拉到最下方点击「仍要打开」即可。
- 情况 B：提示「已损坏，无法打开」
  → 打开「终端（Terminal）」，复制粘贴下面这一行并回车，再双击打开即可：
    xattr -cr /Applications/SnapFinderApp.app

【3. 日常使用】
- 启动后底部 Dock 栏不会出现图标，只在屏幕右上角系统菜单栏显示 📁 图标。
- 左键点 📁 图标：秒切显示 / 隐藏窗口；右键点图标可退出。
- 如需开机自动启动：打开「系统设置 → 通用 → 登录项」，点击「+」添加 SnapFinderApp 即可。
EOF

ln -s /Applications "${STAGE_DIR}/Applications"

echo "▶ [4/4] 正在生成 DMG 与 ZIP 分发包..."
hdiutil create -volname "SnapFinder" -srcfolder "${STAGE_DIR}" -ov -format UDZO "${DMG_PATH}" >/dev/null

# 打包 ZIP（不含 Applications 软链，只包含 App 和说明）
rm -f "${STAGE_DIR}/Applications"
ditto -c -k --sequesterRsrc --keepParent "${STAGE_DIR}" "${ZIP_PATH}"

rm -rf "${STAGE_DIR}"
ls -lh "${DMG_PATH}" "${ZIP_PATH}"
echo "✅ 通用分发包制作完成！"
