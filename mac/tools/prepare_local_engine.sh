#!/usr/bin/env bash
# 准备打包进 Mac App 的「本机独立引擎」运行时：
#   可重定位 Python 3.12（arm64）+ 纯 Python yt-dlp/yt-dlp-ejs + 单文件 deno（解 YouTube JS 挑战）+ 服务端装配代码与语料。
# 产出目录：mac/.cache/local-engine/engine_out（随后由 build_app.sh 拷入 Contents/Resources/local-engine 并统一签名）。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MAC_ROOT="$(cd "$HERE/.." && pwd)"
CACHE="$MAC_ROOT/.cache/local-engine"
OUT="$CACHE/engine_out"
DENO_VERSION="2.9.10"
UV_BIN="$(command -v uv || true)"
[ -z "$UV_BIN" ] && [ -x "$HOME/.local/bin/uv" ] && UV_BIN="$HOME/.local/bin/uv"
if [ -z "$UV_BIN" ]; then
  echo "ERROR: 打包本机引擎需要 uv（未找到 uv）" >&2
  exit 1
fi

mkdir -p "$CACHE"

# 1) 可重定位 CPython 3.12
if ! ls -d "$CACHE/pyrt"/cpython-3.12.*-macos-aarch64-none >/dev/null 2>&1; then
  echo "[engine] 安装 CPython 3.12 独立运行时…"
  "$UV_BIN" python install 3.12 --install-dir "$CACHE/pyrt"
fi
PY_SRC="$(ls -d "$CACHE/pyrt"/cpython-3.12.*-macos-aarch64-none | head -n 1)"

# 2) 纯 Python yt-dlp + yt-dlp-ejs（--link-mode copy 避免硬链接到 ~/.cache/uv）
mkdir -p "$CACHE/pydeps"
"$UV_BIN" pip install --link-mode copy --no-deps --target "$CACHE/pydeps" --upgrade yt-dlp yt-dlp-ejs >/dev/null 2>&1
# 2b) YouTube 字幕接口库 youtube-transcript-api + SOE WebSocket 依赖 websocket-client（含 requests/defusedxml 等依赖）
"$UV_BIN" pip install --link-mode copy --target "$CACHE/pydeps" --upgrade \
  "youtube-transcript-api==1.2.6" "websocket-client==1.9.2" >/dev/null 2>&1

# 3) 单文件 deno
if [ ! -x "$CACHE/deno_bin/deno" ]; then
  echo "[engine] 下载 deno v${DENO_VERSION} (macOS arm64)…"
  mkdir -p "$CACHE/deno_dl" "$CACHE/deno_bin"
  curl -fL --retry 3 -o "$CACHE/deno_dl/deno.zip" \
    "https://github.com/denoland/deno/releases/download/v${DENO_VERSION}/deno-aarch64-apple-darwin.zip"
  unzip -o -q "$CACHE/deno_dl/deno.zip" -d "$CACHE/deno_bin"
  chmod 755 "$CACHE/deno_bin/deno"
fi

# 4) 用纯字节复制组装 staging 并精简（规避硬链接与 rm -rf 误删风险）
OUT="$OUT" PY_SRC="$PY_SRC" CACHE="$CACHE" python3 "$HERE/stage_local_engine.py"
chmod 755 "$OUT/bin/deno" "$OUT/bin/yt-dlp"

# 5) 干净环境自检（PATH 不含 brew/node/deno，确认重定位与 wrapper 可用）
ENV_TEST=$(mktemp -d)
env -i PATH="/usr/bin:/bin" HOME="$ENV_TEST" PYTHONDONTWRITEBYTECODE=1 \
  "$OUT/python/bin/python3" -c "import http.server, ssl, json, urllib.request; print('python OK')"
env -i PATH="$OUT/bin:/usr/bin:/bin" HOME="$ENV_TEST" PYTHONDONTWRITEBYTECODE=1 \
  "$OUT/bin/yt-dlp" --version
python3 -c "import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)" "$ENV_TEST"
echo "[engine] 本机引擎运行时准备完成：$(du -sh "$OUT" | cut -f1)"
