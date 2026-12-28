#!/bin/bash
# 鹦鹉跟读 TV · 一键启动在线数据服务
# - 默认直接加载 data/youtube_corpus.json（764 门已装配语料），秒级就绪，不依赖 /tmp 字幕缓存
# - 开启 UDP 8766 局域网广播应答，电视端 APK 会自动发现本机 IP，无需手写地址
# - 音频优先走 B 站直链代理（data/bili_audio_map.json + data/bili_catalog_seed.json 自动补录），
#   其余课程按需通过 yt-dlp 在线解析；不落地媒体文件
# 可选：传 PORT=8765 或附加参数；配置 LLM_BASE_URL / LLM_API_KEY / LLM_MODEL 可启用 AI 解析代理
set -e
cd "$(dirname "$0")/.."
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy
exec python3 -u server/app.py --host 0.0.0.0 --port "${PORT:-8765}" \
  --cache /tmp/shadowing_online_cache "$@"
