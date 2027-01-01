#!/usr/bin/env bash
# 构建ShadowingTalk（鹦鹉跟读）App Bundle（纯 Swift / SwiftUI / AVFoundation + 内置本机独立引擎），生成 .app、zip 与 dmg，并默认同步到 /Applications。
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.3.5"

echo "[1/7] 运行纯逻辑单元测试"
swift test --disable-sandbox

echo "[2/7] 编译 Release 原生二进制"
swift build -c release --disable-sandbox
BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"

echo "[3/7] 准备内嵌本机独立引擎运行时（Python 3.12 + yt-dlp + deno + 语料）"
./tools/prepare_local_engine.sh

echo "[4/7] 组装 .app Bundle 并对所有内嵌 Mach-O 签名"
APP_DIR="dist/ShadowingTalk.app"
APP_DIR="$APP_DIR" BIN_DIR="$BIN_DIR" python3 - <<'EOF'
import os, shutil, subprocess, sys
app_dir = os.path.abspath(os.environ["APP_DIR"])
bin_dir = os.path.abspath(os.environ["BIN_DIR"])
assert app_dir.endswith("mac/dist/ShadowingTalk.app"), app_dir
if os.path.exists(app_dir):
    retired = os.path.join(os.path.dirname(os.path.dirname(app_dir)), ".cache", ".retired_dist")
    os.makedirs(retired, exist_ok=True)
    os.rename(app_dir, os.path.join(retired, "app_%d" % int(__import__("time").time() * 1000)))
os.makedirs(os.path.join(app_dir, "Contents/MacOS"), exist_ok=True)
os.makedirs(os.path.join(app_dir, "Contents/Resources"), exist_ok=True)
shutil.copy2(os.path.join(bin_dir, "ShadowMac"), os.path.join(app_dir, "Contents/MacOS/ShadowingTalk"))
shutil.copy2("tools/Info.plist", os.path.join(app_dir, "Contents/Info.plist"))
shutil.copy2("Assets/AppIcon.icns", os.path.join(app_dir, "Contents/Resources/AppIcon.icns"))
shutil.copy2("Sources/ShadowMac/Resources/BrandLogo.png", os.path.join(app_dir, "Contents/Resources/BrandLogo.png"))
shutil.copy2("Sources/ShadowCore/Resources/anki_deck.json", os.path.join(app_dir, "Contents/Resources/anki_deck.json"))
for b in sorted(os.listdir(bin_dir)):
    if b.endswith(".bundle") and os.path.isdir(os.path.join(bin_dir, b)):
        shutil.copytree(os.path.join(bin_dir, b), os.path.join(app_dir, "Contents/Resources", b))

eng_src = ".cache/local-engine/engine_out"
eng_dst = os.path.join(app_dir, "Contents/Resources/local-engine")
def _copy(src, dst):
    shutil.copyfile(src, dst)
    shutil.copymode(src, dst)
shutil.copytree(eng_src, eng_dst, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"), copy_function=_copy, symlinks=False)

# 确保 deno / python / yt-dlp wrapper 有可执行权限
for rel in ("bin/deno", "bin/yt-dlp", "python/bin/python3.12"):
    p = os.path.join(eng_dst, rel)
    os.chmod(p, 0o755)

# 对所有内嵌 Mach-O（可执行文件、dylib、.so）逐一 ad-hoc 签名（跳过软链接）
machos = []
for root, dirs, files in os.walk(os.path.join(app_dir, "Contents")):
    for f in files:
        fp = os.path.join(root, f)
        if os.path.islink(fp):
            continue
        out = subprocess.run(["file", "-b", fp], capture_output=True, text=True).stdout
        if "Mach-O" in out:
            machos.append(fp)
print(f"signing {len(machos)} bundled Mach-O binaries…")
for fp in machos:
    r = subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", fp], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(f"codesign failed for {fp}: {r.stderr}\n")
        sys.exit(1)
EOF

/usr/bin/codesign --force --sign - --timestamp=none "$APP_DIR"
codesign --verify --deep --strict --verbose=1 "$APP_DIR"

echo "[5/7] 生成 zip 与 DMG"
python3 tools/package_artifacts.py "$APP_DIR" "$VERSION"

echo "[6/7] 同步 .app 到应用程序目录（默认 /Applications）"
INSTALL_DIR="${SHADOW_APP_INSTALL_DIR:-/Applications}"
DEST_APP="$INSTALL_DIR/ShadowingTalk.app"
if [[ "${SHADOW_SKIP_APP_INSTALL:-0}" == "1" ]]; then
    echo "已设置 SHADOW_SKIP_APP_INSTALL=1，跳过同步到 $INSTALL_DIR"
else
    if [[ ! -d "$INSTALL_DIR" || ! -w "$INSTALL_DIR" ]]; then
        echo "错误：无法写入 $INSTALL_DIR；请确认目录存在且当前用户有写权限（可用 SHADOW_APP_INSTALL_DIR 指定其他目录）。" >&2
        exit 1
    fi
    # 如正在运行旧版，先请求正常退出，避免同步后仍在使用旧进程；不强制杀进程以免丢失进度。
    if pgrep -x ShadowingTalk >/dev/null 2>&1; then
        osascript -e 'tell application "ShadowingTalk" to quit' >/dev/null 2>&1 || true
        for _ in 1 2 3; do
            pgrep -x ShadowingTalk >/dev/null 2>&1 || break
            sleep 1
        done
    fi
    STAGING_APP="$INSTALL_DIR/.ShadowingTalk.app.staging.$$"
    rm -rf "$STAGING_APP"
    # 先完整复制到同目录临时位置，再替换，避免同步中途打断留下半成品。
    /usr/bin/ditto "$APP_DIR" "$STAGING_APP"
    rm -rf "$DEST_APP"
    mv "$STAGING_APP" "$DEST_APP"
    codesign --verify --deep --strict "$DEST_APP"
    echo "已同步：$DEST_APP"
fi

echo "[7/7] 产物信息"
ls -lh "$APP_DIR/Contents/MacOS/ShadowingTalk" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.zip" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.dmg"
if [[ -d "$DEST_APP" ]]; then
    ls -ld "$DEST_APP"
fi
shasum -a 256 "dist/ShadowingTalk-v${VERSION}-macOS-arm64.zip" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.dmg"
