#!/usr/bin/env bash
# 构建ShadowingTalk（鹦鹉跟读）App Bundle（纯 Swift / SwiftUI / AVFoundation + 内置本机独立引擎），生成 .app、zip 与 dmg。
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.1.0"

echo "[1/6] 运行纯逻辑单元测试"
swift test --disable-sandbox

echo "[2/6] 编译 Release 原生二进制"
swift build -c release --disable-sandbox
BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"

echo "[3/6] 准备内嵌本机独立引擎运行时（Python 3.12 + yt-dlp + deno + 语料）"
./tools/prepare_local_engine.sh

echo "[4/6] 组装 .app Bundle 并对所有内嵌 Mach-O 签名"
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
    if (b.endswith("_ShadowCore.bundle") or b.endswith("_ShadowMac.bundle")) and os.path.isdir(os.path.join(bin_dir, b)):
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
for root, dirs, files in os.walk(eng_dst):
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

echo "[5/6] 生成 zip 与 DMG"
python3 tools/package_artifacts.py "$APP_DIR" "$VERSION"

echo "[6/6] 产物信息"
ls -lh "$APP_DIR/Contents/MacOS/ShadowingTalk" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.zip" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.dmg"
shasum -a 256 "dist/ShadowingTalk-v${VERSION}-macOS-arm64.zip" "dist/ShadowingTalk-v${VERSION}-macOS-arm64.dmg"
