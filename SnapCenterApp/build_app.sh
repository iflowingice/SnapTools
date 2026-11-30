#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXECUTABLE_NAME="SnapCenterApp"
APP_DISPLAY_NAME="SnapCenter"
APP_BUNDLE="${PROJECT_DIR}/${EXECUTABLE_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
INSTALL_PATH="/Applications/${EXECUTABLE_NAME}.app"
PLIST_LABEL="com.flowingice.SnapCenterApp"
PLIST_PATH="${HOME}/Library/LaunchAgents/${PLIST_LABEL}.plist"
SHARE_ZIP="${PROJECT_DIR}/${EXECUTABLE_NAME}-Universal.zip"

cd "${PROJECT_DIR}"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "▶ 正在编译 ${EXECUTABLE_NAME} (Release Universal: arm64 + x86_64)..."
swift build -c release --arch arm64 --arch x86_64

BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/${EXECUTABLE_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "❌ 未找到编译产物：${BIN_PATH}"
  exit 1
fi

echo "▶ 校验二进制架构："
lipo -info "${BIN_PATH}"

echo "▶ 正在封装 ${EXECUTABLE_NAME}.app ..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>SnapCenter</string>
    <key>CFBundleExecutable</key>
    <string>SnapCenterApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.flowingice.SnapCenterApp</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SnapCenter</string>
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
</dict>
</plist>
EOF

echo "▶ 正在进行本地签名..."
codesign --force --deep --sign - "${APP_BUNDLE}"
echo "✅ 通用版打包完成：${APP_BUNDLE}"

if [[ "${1:-}" == "--share" ]]; then
  echo "▶ 正在生成跨机分享压缩包：${SHARE_ZIP} ..."
  STAGE_DIR="$(mktemp -d)"
  trap 'rm -rf "${STAGE_DIR}"' EXIT

  cp -R "${APP_BUNDLE}" "${STAGE_DIR}/"
  cat > "${STAGE_DIR}/打开与使用说明.txt" << 'EOF'
SnapCenter（macOS 窗口一键居中轻应用 - Apple 芯片 + Intel 双原生通用版）
适用系统：macOS 13 (Ventura) 及以上

【一、安装步骤】
1. 把本文件夹里的「SnapCenterApp」拖到「应用程序（Applications）」文件夹中。
2. 双击打开后，它不会出现在底部 Dock 栏，而是出现在屏幕最顶部的菜单栏里（一个居中方框小图标）。

【二、如果首次打开提示“无法验证开发者”或“已损坏”】
这是因为本软件使用免费本地签名，未购买苹果官方付费公证，完全安全。解决方法：
- 情况 1（提示“无法验证开发者”）：打开「系统设置 → 隐私与安全性」，拉到最底部点「仍要打开」。
- 情况 2（提示“已损坏，无法打开”）：打开「终端」，粘贴下面一行回车即可清除网络下载标记，再双击打开：
  xattr -cr /Applications/SnapCenterApp.app

【三、首次使用开启「辅助功能」权限（只需一次）】
打开「系统设置 → 隐私与安全性 → 辅助功能」，打开 SnapCenter 的开关即可。
（如果列表里没看到，点左下角 + 号从「应用程序」中选中 SnapCenterApp 添加并开启。）

【四、日常怎么用】
- 左键点顶部菜单栏图标：立刻把当前软件窗口移到屏幕正中间并按设定缩放。
- 全局快捷键：默认 Control + Option + C（⌃⌥C），可在面板中自由修改。
- 右键点顶部菜单栏图标：切换常用尺寸预设、打开控制面板（可给不同软件单独设尺寸）、或退出应用。
- 如需开机自启：打开「系统设置 → 通用 → 登录项」，点 + 号添加 SnapCenterApp 即可。
EOF

  rm -f "${SHARE_ZIP}"
  NAMED_STAGE="${STAGE_DIR}/SnapCenterApp-Universal"
  mkdir -p "${NAMED_STAGE}"
  mv "${STAGE_DIR}/${EXECUTABLE_NAME}.app" "${NAMED_STAGE}/"
  mv "${STAGE_DIR}/打开与使用说明.txt" "${NAMED_STAGE}/"
  ditto -c -k --sequesterRsrc --keepParent "${NAMED_STAGE}" "${SHARE_ZIP}"
  echo "✅ 分享包已生成：${SHARE_ZIP}"
fi

if [[ "${1:-}" == "--install" ]]; then
  echo "▶ 正在关闭旧进程并安装到 ${INSTALL_PATH} ..."
  pkill -x "${EXECUTABLE_NAME}" 2>/dev/null || true
  sleep 0.4
  rm -rf "${INSTALL_PATH}"
  cp -R "${APP_BUNDLE}" "${INSTALL_PATH}"

  echo "▶ 正在配置开机自启（LaunchAgent）..."
  mkdir -p "${HOME}/Library/LaunchAgents"
  cat > "${PLIST_PATH}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>${INSTALL_PATH}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
EOF

  launchctl bootout "gui/$(id -u)" "${PLIST_PATH}" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "${PLIST_PATH}" 2>/dev/null || true

  echo "▶ 正在启动 ${APP_DISPLAY_NAME} ..."
  open -a "${INSTALL_PATH}"
  echo "✅ 安装与开机自启配置完成！"
fi
