#!/usr/bin/env bash
# 构建原生 macOS 版「鹦鹉跟读」App Bundle（纯 Swift / SwiftUI / AVFoundation），生成 .app、zip 与 dmg。
set -euo pipefail
cd "$(dirname "$0")/.."

echo "[1/5] 运行纯逻辑单元测试"
swift test --disable-sandbox

echo "[2/5] 编译 Release 原生二进制"
swift build -c release --disable-sandbox
BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"

echo "[3/5] 组装 .app Bundle"
APP_DIR="dist/ParrotShadowingMac.app"
rm -rf dist/ParrotShadowingMac.app dist/ParrotShadowingMac.app.zip dist/*.dmg
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/ShadowMac" "$APP_DIR/Contents/MacOS/ParrotShadowingMac"
cp tools/Info.plist "$APP_DIR/Contents/Info.plist"
cp Assets/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"
cp Sources/ShadowCore/Resources/anki_deck.json "$APP_DIR/Contents/Resources/anki_deck.json"
# SwiftPM Bundle.module 资源包（同时放到 Contents/ 与 Contents/Resources/ 兼容两种查找路径）
for B in "$BIN_DIR"/*_ShadowCore.bundle; do
  [ -d "$B" ] || continue
  cp -R "$B" "$APP_DIR/Contents/Resources/"
done
# 拷贝运行时 Swift 动态库 rpath（macOS 自带或工具链同路径）
/usr/bin/codesign --force --sign - "$APP_DIR"
codesign --verify --verbose=2 "$APP_DIR"

echo "[4/5] 生成 zip 与 DMG"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "dist/ParrotShadowingMac-v1.0.0-macOS-arm64.zip"
STAGE="$(mktemp -d)/dmg"
mkdir -p "$STAGE"
cp -R "$APP_DIR" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "鹦鹉跟读Mac" -srcfolder "$STAGE" -ov -format UDZO "dist/ParrotShadowingMac-v1.0.0-macOS-arm64.dmg" >/dev/null
rm -rf "$(dirname "$STAGE")"

echo "[5/5] 产物信息"
ls -lh "$APP_DIR/Contents/MacOS/ParrotShadowingMac" dist/*.zip dist/*.dmg
shasum -a 256 dist/*.zip dist/*.dmg
