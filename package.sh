#!/bin/bash
# Gee 发行包：把 build.sh 产出的 .app 打成可直接分发的 .dmg
set -euo pipefail

cd "$(dirname "$0")"

APP="dist/Gee.app"
if [ ! -d "${APP}" ]; then
    echo "缺少 ${APP}，请先执行 ./build.sh release"
    exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP}/Contents/Info.plist")
DMG="dist/Gee-${VERSION}.dmg"
STAGE="temp/dmg-stage"

# 每次重建暂存目录，旧的改名为带时间戳的副本（不删除任何文件）
if [ -e "${STAGE}" ]; then
    mv "${STAGE}" "${STAGE}-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p "${STAGE}"

echo "▸ 组装安装包内容（v${VERSION}）"
ditto "${APP}" "${STAGE}/Gee.app"
ln -sfn /Applications "${STAGE}/Applications"

cat > "${STAGE}/安装说明.txt" <<TXT
Gee ${VERSION}

1. 把左边的 Gee.app 拖到右侧的 Applications（应用程序）文件夹。
2. 首次打开如果提示“无法验证开发者”：在应用上点右键 → 打开 → 再点“打开”。
   也可以在终端执行一次：
   xattr -dr com.apple.quarantine /Applications/Gee.app
3. 启动后 Gee 只出现在菜单栏，不占 Dock。首次运行会自动建一个“今日”分区。
4. 拖文件进分区就是真实移动，可在菜单栏「撤销上次收纳」回退。

Gee 是 ad-hoc 签名的开源应用，没有经过 Apple 公证，所以首次打开需要上面这一步。

项目主页：https://github.com/EvanTop/gee
TXT

echo "▸ 生成 ${DMG}"
hdiutil create \
    -volname "Gee ${VERSION}" \
    -srcfolder "${STAGE}" \
    -fs HFS+ \
    -format UDZO \
    -ov \
    "${DMG}" >/dev/null

echo "▸ 校验"
hdiutil verify "${DMG}" >/dev/null
du -sh "${DMG}"
shasum -a 256 "${DMG}"
echo "▸ 完成：${DMG}"
