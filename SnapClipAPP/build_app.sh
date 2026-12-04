#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="SnapClipApp"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
SRC_DIR="${SCRIPT_DIR}/Sources"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

SWIFT_FILES=(
    "${SRC_DIR}/WindowDetector.swift"
    "${SRC_DIR}/ScrollStitcher.swift"
    "${SRC_DIR}/AnnotationModels.swift"
    "${SRC_DIR}/AnnotationToolbar.swift"
    "${SRC_DIR}/CaptureOverlayController.swift"
    "${SRC_DIR}/ScrollCaptureController.swift"
    "${SRC_DIR}/FloatingDropController.swift"
    "${SRC_DIR}/GlobalHotkeyManager.swift"
    "${SRC_DIR}/OptionDragCaptureController.swift"
    "${SRC_DIR}/main.swift"
)

echo "==> 清理旧包并构建 ${APP_NAME}.app 目录结构..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

echo "==> 编译 Intel (x86_64) 版本..."
swiftc -O -target x86_64-apple-macos12.0 "${SWIFT_FILES[@]}" \
    -framework Cocoa \
    -framework Carbon \
    -framework UniformTypeIdentifiers \
    -o "${TMP_DIR}/${APP_NAME}_x86_64"

echo "==> 编译 Apple Silicon (arm64) 版本..."
swiftc -O -target arm64-apple-macos12.0 "${SWIFT_FILES[@]}" \
    -framework Cocoa \
    -framework Carbon \
    -framework UniformTypeIdentifiers \
    -o "${TMP_DIR}/${APP_NAME}_arm64"

echo "==> 使用 lipo 合并为双架构通用二进制 (Universal Binary)..."
lipo -create \
    "${TMP_DIR}/${APP_NAME}_x86_64" \
    "${TMP_DIR}/${APP_NAME}_arm64" \
    -output "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

echo "==> 拷贝 Info.plist、应用图标与菜单栏图标素材..."
cp "${SRC_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [ -f "${SCRIPT_DIR}/SnapClipApp.icns" ]; then
    cp "${SCRIPT_DIR}/SnapClipApp.icns" "${APP_BUNDLE}/Contents/Resources/SnapClipApp.icns"
elif [ -f "${SCRIPT_DIR}/SnapclipApp.icns" ]; then
    cp "${SCRIPT_DIR}/SnapclipApp.icns" "${APP_BUNDLE}/Contents/Resources/SnapClipApp.icns"
fi
cp "${SRC_DIR}/trayTemplate_framed.png" "${APP_BUNDLE}/Contents/Resources/trayTemplate.png"
cp "${SRC_DIR}/trayTemplate_framed@2x.png" "${APP_BUNDLE}/Contents/Resources/trayTemplate@2x.png"

echo "==> 执行本地 Ad-hoc 签名..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "✅ 双架构通用版打包完成：${APP_BUNDLE}"
lipo -info "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
