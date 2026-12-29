#!/bin/bash
# Gee 打包脚本：SwiftPM 编译 → 组装 .app → ad-hoc 签名
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP_NAME="Gee"
BUNDLE_ID="com.evan.gee"
VERSION="1.0"
BUILD_DIR=".build/${CONFIG}"
APP_DIR="dist/${APP_NAME}.app"

echo "▸ 编译（${CONFIG}）"
swift build -c "${CONFIG}"

echo "▸ 组装 ${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS"
mkdir -p "${APP_DIR}/Contents/Resources"

cp "${BUILD_DIR}/${APP_NAME}" "${APP_DIR}/Contents/MacOS/${APP_NAME}"

cat > "${APP_DIR}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleGetInfoString</key>
    <string>Gee ${VERSION} · 把桌面变成文件夹的收纳分区，拖入即移动，不留副本，不占 Dock。</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Gee 需要桌面访问权限，才能把拖进分区的文件真实移动到你指定的文件夹。</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Gee 需要文件访问权限，才能整理你拖入分区的文件。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Gee 需要下载文件夹访问权限，才能整理你拖入分区的文件。</string>
</dict>
</plist>
PLIST

if [ -f "Assets/AppIcon.icns" ]; then
    cp "Assets/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
fi

printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

echo "▸ ad-hoc 签名"
codesign --force --sign - --timestamp=none "${APP_DIR}" 2>&1 | tail -2

# 重建后让 LaunchServices 重新登记，避免 Finder 继续显示旧的通用图标
touch "${APP_DIR}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP_DIR}" >/dev/null 2>&1 || true

echo "▸ 完成：${APP_DIR}"
du -sh "${APP_DIR}"
