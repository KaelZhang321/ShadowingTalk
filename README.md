# <img src="assets/brand-logo.png" width="44" align="absmiddle" alt="Parrot Shadowing TV logo"> Parrot Shadowing TV · 鹦鹉跟读 TV

[![Latest Release](https://img.shields.io/github/v/release/KaelZhang321/shadowing-tv?label=release)](https://github.com/KaelZhang321/shadowing-tv/releases/latest) [![Downloads](https://img.shields.io/github/downloads/KaelZhang321/shadowing-tv/total)](https://github.com/KaelZhang321/shadowing-tv/releases)

[English](#overview) | [简体中文](#简体中文) · [Project Site](https://KaelZhang321.github.io/shadowing-tv/) · [Latest Release](https://github.com/KaelZhang321/shadowing-tv/releases/latest) · **Mac 版 ShadowingTalk v1.8.2**：[说明文档](mac/README.md) · [DMG](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.2/ShadowingTalk-v1.8.2-macOS-arm64.dmg) · [ZIP](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.2/ShadowingTalk-v1.8.2-macOS-arm64.zip)

## Overview

A native **Android TV** shadowing (repeat-after-speech) English learning app with a companion
online corpus service, plus a standalone native macOS client (**ShadowingTalk**).
Designed for the 10-foot living-room experience: remote-control navigation, online subtitles
and audio streaming (Bilibili CDN / YouTube), whole-sentence clipping, a 7-step shadowing drill,
voice comparison, spaced-review vocabulary, and an optional server-proxied LLM tutor.

> **TV v1.4.0** (versionCode 5) — Full-catalog sync (764 playable courses), whole-sentence
> segmentation algorithm, 10-foot layout rebuild, and a brand-new logo & identity.

<p align="center">
  <img src="assets/screens/home-v14.png" width="900" alt="Parrot Shadowing TV home screen on Android TV">
</p>
<p align="center"><sub>Home screen · 764-course online library / 首页 · 764 门在线课程</sub></p>

### Highlights

- **764 playable courses** · 20,041 sentences · 274 channels · 28 topics, streamed on demand (no local media files on the TV).
- **Whole-sentence clipping** — Sentence Boundary Detection + cue merging + ASR word-level timing + DP optimal segmentation ([evaluation](tv/docs/README.md#03-整句切分算法保证整句截取)).
- **7-step shadowing flow** — listen → quiet shadow → sync shadow → read & understand → shadow without script → compare → summary, with A/B comparison and sentence looping.
- **10-foot TV UI** — 3-column 16:9 cards, sidebar filters, focus ring, remote key hints, and full five-way D-pad accessibility (no digit or voice keys required).
- **Adaptive placement & study plan** — 3-sentence CEFR self-test plus an 8-week study plan with WPM/pause metrics and review queues.
- **Voice & AI** — on-device speech recognition comparison and an OpenAI-compatible LLM tutor proxied by the server (API key never reaches the TV).

### Screenshots / 界面预览

Real 1920×1080 captures from Android TV (click to view full size; full gallery on the [project site](https://KaelZhang321.github.io/shadowing-tv/#gallery)).

| | |
|---|---|
| <a href="tv/docs/screenshots/04_shelf_cards.png"><img src="tv/docs/screenshots/04_shelf_cards.png" width="440" alt="Course shelf and filters"></a><br>**Course shelf & filters** · 语料册与筛选 | <a href="tv/docs/screenshots/08_practice_main.png"><img src="tv/docs/screenshots/08_practice_main.png" width="440" alt="Seven-step shadowing practice"></a><br>**7-step shadowing** · 七步跟读主屏 |
| <a href="tv/docs/screenshots/21_compare.png"><img src="tv/docs/screenshots/21_compare.png" width="440" alt="Recording A/B comparison"></a><br>**Voice A/B compare** · 录音与原声对比 | <a href="tv/docs/screenshots/23_summary.png"><img src="tv/docs/screenshots/23_summary.png" width="440" alt="Practice summary"></a><br>**Section summary** · 练习总结 |
| <a href="tv/docs/screenshots/38_level_test.png"><img src="tv/docs/screenshots/38_level_test.png" width="440" alt="CEFR placement test"></a><br>**CEFR self-test** · 听力自测定级 | <a href="tv/docs/screenshots/50_stats_plan.png"><img src="tv/docs/screenshots/50_stats_plan.png" width="440" alt="8-week study plan"></a><br>**8-week plan & progress** · 8 周计划与学习记录 |

### Architecture

```
Android TV (Java, custom Canvas UI, no WebView)      Online service (Python stdlib HTTP)
┌──────────────────────────────────────────┐        ┌──────────────────────────────────┐
│ MainActivity → Ui facade + 8 controllers │  HTTP  │ server/app.py                    │
│  ├─ Pages → 14 screens + 6 modals        │◄──────►│  ├─ /api/catalog  /api/video      │
│  ├─ OnlineApi (JSON) / StreamPlayer      │        │  ├─ /api/stream   /api/audio      │
│  ├─ Shelf / Model / Progress / Review    │        │  ├─ /api/ai       /api/health     │
│  └─ Voice (speech) + Microphone (record) │        │  └─ Bilibili CDN Range proxy / yt-dlp │
└──────────────────────────────────────────┘        └──────────────┬───────────────────┘
                                                                   ▼
                                        YouTube captions (json3) + Bilibili / YouTube audio
```

### Quick start (TV)

```bash
# 1) Prepare corpus data (loads bundled data/youtube_corpus.json instantly if present)
python3 tools/sync_parroto_corpus.py

# 2) Start the online service (UDP 8766 LAN discovery; Settings key 8 switches server on TV)
./tools/start_server.sh
# Optional: LLM_BASE_URL / LLM_API_KEY / LLM_MODEL enables the AI tutor proxy.

# 3) Install the APK on an Android TV / emulator
adb install -r tv/dist/shadowing-tv.apk

# 4) Run unit tests
(cd tv && ./tools/run_unit_tests.sh)
```

Requires JDK 17+, Android SDK 35 + build-tools 35, Python 3, `yt-dlp`, and (for full-catalog sync) Node 18+ and Chrome. Full guide: [tv/docs/README.md](tv/docs/README.md) · HTTP API: [tv/docs/API.md](tv/docs/API.md).

For servers without YouTube access, `data/bili_audio_map.json` (generated by `tools/match_bili_audio.py`) maps TED/TEDx courses to Bilibili DASH audio with Range proxying; set `BILI_DISABLED=1` to force YouTube-only.

## 简体中文

面向 Android TV 的英语影子跟读应用，配套在线语料服务：764 门在线课程、整句截取、七步跟读法、录音 A/B 对比、自测定级与复习词库；适配五向遥控器（↑↓←→ / OK / 返回 / 设置 / Home），LLM 辅导由服务端代理（Key 不落地电视）。构建、API 与测试细节见 [`tv/docs/`](tv/docs/README.md)。

### Mac 原生桌面版：ShadowingTalk（macOS 13+ / Apple Silicon）

纯 Swift / SwiftUI / AVFoundation 原生实现的 Mac 客户端（非网页套壳），**默认内置本机独立引擎**（内嵌 Python + yt-dlp + deno，不依赖外部服务器或本机 Python 环境），也可切换远端服务：

- **两种学习轨道**：七步跟读、100LS 原书五阶段，辅以自由精听、AB 区间循环与采样级物理精剪（句尾不带下一句首词）。
- **精讲与评测**：点词查词、词下中文与连读彩色标注、三块离线精讲与可选 LLM 深解（Ollama / DeepSeek 等）、本地节奏评分与腾讯云 SOE 口语评测、原视频舞台与可调马赛克。
- **链接导入与素材重生成**：App 内粘贴 YouTube / B 站链接即可导入（无字幕视频自动本机识别字幕）；支持用本地 Whisper 或本地 Ollama / 远端大模型重新生成字幕、中文翻译与 AI 精讲卡，并缓存到本地或服务器覆盖库（电视端同步受益）。
- **智能预取与书架**：开始学某课即后台预取本课与后续课程的音频和字幕；支持课程收藏、「正在学」标记与三档优先排序。

当前最新 **v1.8.2**（Release [`mac-v1.8.2`](https://github.com/KaelZhang321/shadowing-tv/releases/tag/mac-v1.8.2)）在 v1.8.0 智能预取、重新生成学习素材与 0.8 秒碎段修复基础上，提供课程详情页「完整开始（全课）」模式——把整门课合并成一个不分小节的完整学习单元（一条完整视频时间轴、一份完整字幕、一个进度）。历史 Release 全部原样保留。详见 [`mac/README.md`](mac/README.md)。

## Repository layout

| Path | Description |
|---|---|
| `tv/app/src/`, `tv/app/res/` | Native Android TV client (Java) and resources |
| `tv/tests/`, `tv/tools/` | JUnit tests, APK build script, e2e & mock LLM harnesses |
| `tv/docs/`, `tv/dist/` | TV docs, screenshots, API spec and signed v1.4.0 APK |
| `mac/` | Native macOS client **ShadowingTalk** with embedded local engine ([mac/README.md](mac/README.md)) |
| `server/` | Python online corpus / streaming / LLM proxy service and local engine backend |
| `tools/` | Corpus sync, whole-sentence segmentation, timing repair and brand asset scripts |
| `data/`, `assets/`, `index.html` | Corpus metadata, brand/site assets and GitHub Pages landing page |

> Generated datasets, third-party dictionaries, and the APK signing keystore are excluded from this public repository (see [data/README.md](data/README.md)).

## License

Source code is MIT licensed — see [LICENSE](LICENSE). Course titles, thumbnails, captions, and audio belong to their respective creators and platforms; this project does not redistribute them. 源码采用 MIT 协议；课程内容版权归原平台与创作者所有。
