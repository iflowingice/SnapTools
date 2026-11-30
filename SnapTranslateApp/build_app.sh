#!/bin/bash
# 用法：
#   ./build_app.sh            只编译出 SnapTranslate.app（Intel + Apple 芯片通用版）
#   ./build_app.sh --install  编译 + 安装到 /Applications + 开机自启 + 生成分享 zip
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="SnapTranslate"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
SRC_DIR="${SCRIPT_DIR}/Sources"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

SWIFT_FILES=("${SRC_DIR}"/*.swift)
FRAMEWORKS=(-framework Cocoa -framework SwiftUI -framework Translation -framework Vision
            -framework NaturalLanguage -framework Carbon -framework ApplicationServices)
SDK="$(xcrun --sdk macosx --show-sdk-path)"

echo "==> 清理旧包..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

for ARCH in x86_64 arm64; do
  echo "==> 编译 ${ARCH} 版本..."
  xcrun --sdk macosx swiftc -O -swift-version 5 -sdk "${SDK}" \
      -target "${ARCH}-apple-macos15.0" \
      "${SWIFT_FILES[@]}" "${FRAMEWORKS[@]}" \
      -o "${TMP_DIR}/${APP_NAME}_${ARCH}"
done

echo "==> 合并为通用二进制..."
lipo -create "${TMP_DIR}/${APP_NAME}_x86_64" "${TMP_DIR}/${APP_NAME}_arm64" \
     -output "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${SRC_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
[ -f "${SRC_DIR}/AppIcon.icns" ] && cp "${SRC_DIR}/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" \
  && /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "${APP_BUNDLE}/Contents/Info.plist" || true

echo "==> 本地签名..."
codesign --force --deep --sign - --identifier com.flowingice.snaptranslate "${APP_BUNDLE}"
lipo -info "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
echo "✅ 编译完成：${APP_BUNDLE}"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> 安装到 /Applications ..."
  pkill -x "${APP_NAME}" 2>/dev/null || true
  sleep 0.5
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  # 本地免费签名每次编译指纹会变，顺手清掉旧版辅助功能权限缓存
  tccutil reset Accessibility com.flowingice.snaptranslate 2>/dev/null || true

  echo "==> 配置开机自启..."
  PLIST="${HOME}/Library/LaunchAgents/com.flowingice.SnapTranslate.plist"
  cat > "${PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.flowingice.SnapTranslate</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>/Applications/${APP_NAME}.app</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
EOF
  launchctl unload "${PLIST}" 2>/dev/null || true
  launchctl load "${PLIST}" 2>/dev/null || true

  echo "==> 生成分享包..."
  rm -f "${SCRIPT_DIR}/${APP_NAME}-Universal.zip"
  (cd "${SCRIPT_DIR}" && ditto -c -k --keepParent "${APP_NAME}.app" "${APP_NAME}-Universal.zip")

  open "/Applications/${APP_NAME}.app"
  echo "✅ 已安装并启动；分享包：${SCRIPT_DIR}/${APP_NAME}-Universal.zip"
fi
