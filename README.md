# <img src="assets/brand-logo.png" width="44" align="absmiddle" alt="ShadowingTalk logo"> ShadowingTalk · 鹦鹉跟读

[![Latest Release](https://img.shields.io/github/v/release/KaelZhang321/ShadowingTalk?label=release)](https://github.com/KaelZhang321/ShadowingTalk/releases/latest) [![Downloads](https://img.shields.io/github/downloads/KaelZhang321/ShadowingTalk/total)](https://github.com/KaelZhang321/ShadowingTalk/releases)

[English](#overview) | [简体中文](#简体中文) · [Project Site](https://KaelZhang321.github.io/ShadowingTalk/) · [Latest Release](https://github.com/KaelZhang321/ShadowingTalk/releases/latest) · **Mac 版 ShadowingTalk v2.2.1**：[说明文档](mac/README.md) · [DMG](https://github.com/KaelZhang321/ShadowingTalk/releases/download/mac-v2.2.1/ShadowingTalk-v2.2.1-macOS-arm64.dmg) · [ZIP](https://github.com/KaelZhang321/ShadowingTalk/releases/download/mac-v2.2.1/ShadowingTalk-v2.2.1-macOS-arm64.zip) · **iOS 版 ShadowingTalk v2.3.0**：[iOS 说明](ios/README.md) · [iOS 页面](https://KaelZhang321.github.io/ShadowingTalk/ios.html) · [Release](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/ios-v2.3.0)

## Overview

**ShadowingTalk** is a native **Android TV** shadowing (repeat-after-speech) English learning app
with a companion online corpus service, plus standalone native **macOS** and **iOS** clients.
Designed for the 10-foot living-room experience: remote-control navigation, online subtitles
and audio streaming (Bilibili CDN / YouTube), whole-sentence clipping, a 7-step shadowing drill,
voice comparison, spaced-review vocabulary, and an optional server-proxied LLM tutor.

> **TV v1.4.0** (versionCode 5) — Full-catalog sync (764 playable courses), whole-sentence
> segmentation algorithm, 10-foot layout rebuild, and a brand-new logo & identity.

<p align="center">
  <img src="assets/screens/home-v14.png" width="900" alt="ShadowingTalk home screen on Android TV">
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

Real 1920×1080 captures from Android TV v1.4.0 (click to view full size; full gallery on the [project site](https://KaelZhang321.github.io/ShadowingTalk/#gallery)). Mac 版最新界面截图见下方 [ShadowingTalk Mac 章节](#mac-原生桌面版shadowingtalkmacos-13--apple-silicon)。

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

## iOS app · ShadowingTalk 2.0 for iPhone

A native SwiftUI iPhone app completely rebuilt around **Parrot Shadowing 2.0** — featuring full adaptive **Light Edition** (fog white `#F5F7FA` + teal `#0891A5`) and **Dark Mode** (`#080B12` + electric cyan `#55D6E8` + violet `#A78BFA`), spatial Audio Core, real waveform pronunciation comparison, offline Kokoro-82M neural TTS, and refined spring/bezier micro-interactions.

### iOS 2.0 Screenshots / 真机实拍截图

Real captures from **iOS v2.0.0 (build 39)** on iPhone (click any screenshot for full resolution; originals in [`ios/docs/screenshots-v2.0/`](ios/docs/screenshots-v2.0/)):

| | | |
|:---:|:---:|:---:|
| <a href="ios/docs/screenshots-v2.0/01_today_light.png"><img src="assets/screens/ios-v2.0-01_today_light.jpg" width="240" alt="iOS 2.0 Today Light Edition"></a><br>**Today · Light Edition**<br>浅色首页与每日进度环 | <a href="ios/docs/screenshots-v2.0/02_today_dark.png"><img src="assets/screens/ios-v2.0-02_today_dark.jpg" width="240" alt="iOS 2.0 Today Dark Mode"></a><br>**Today · Dark Mode**<br>深空暗色首页与 7 日趋势 | <a href="ios/docs/screenshots-v2.0/03_practice_studio.png"><img src="assets/screens/ios-v2.0-03_practice_studio.jpg" width="240" alt="iOS 2.0 Practice Studio"></a><br>**Practice Studio**<br>7 Steps & 100LS 动态声波入口 |
| <a href="ios/docs/screenshots-v2.0/04_library_grid.png"><img src="assets/screens/ios-v2.0-04_library_grid.jpg" width="240" alt="iOS 2.0 Library 3:4 Poster Grid"></a><br>**Library · 3:4 Posters**<br>流媒体海报学习库与收藏筛选 | <a href="ios/docs/screenshots-v2.0/05_workbench.png"><img src="assets/screens/ios-v2.0-05_workbench.jpg" width="240" alt="iOS 2.0 Immersive Training Workbench"></a><br>**Immersive Studio**<br>100LS 97 遍分段盲跟与液态进度条 | <a href="ios/docs/screenshots-v2.0/06_profile.png"><img src="assets/screens/ios-v2.0-06_profile.jpg" width="240" alt="iOS 2.0 Profile & Offline Kokoro Neural Speech"></a><br>**Profile & Kokoro TTS**<br>个人中心与离线神经语音模型 |

### Key Highlights (v2.0 – v2.3.0)

- **Cross-Device Bidirectional Sync & Conflict Choice (v2.1 · P0)** — Lossless `GET/POST /api/sync/progress` bidirectional sync for course progress, 100LS max-preserving round counts, daily stats, course favorites, and saved expressions with 30-day delete tombstones and multi-device conflict resolution banners.
- **FSRS-6 Scientific Spaced Review, AI Lessons & MP4 PiP (v2.2 · P1)** — Exact 21-parameter FSRS-6 engine matching Mac/Server with due-queue vs. free-review mode switch, live interval preview badges, cross-device SRS sync; pre-bundled + on-demand `/api/ai` sentence/word deep-dive lessons with offline disk cache; inline 16:9 MP4 video playback with native Picture-in-Picture (PiP).
- **Background Resumable Downloads, Smart Reminders, Security & Mac Send-to-Phone (v2.3 · P2)** — `URLSessionConfiguration.background` + `resumeData` downloads with SHA-256 verification; smart local daily study & FSRS review reminders (auto-skipping when goal is met); multi-device session listing, one-tap remote revoke & cloud-token rotation; native Mac **「发送到手机」** button in Course Detail pushing manifest + AI notes + media straight to iPhone.
- **Dual Adaptive Themes & Motion System (v2.0)** — Dedicated Light Edition & Dark Mode token system (`AppTheme.swift`), custom Bézier & spring physics (`AppMotion`), `RollingNumberText` slot-machine counters, `SlidingPillBar` spring indicators, Liquid Glass scrubbing time lens, and tactile card-stack drag review.
- **Immersive Workbench, SOE & Offline Kokoro-82M TTS** — 7-Step & 100LS 5-stage workflow (10/20/30/40 loop selector, 97-round section picker), Tencent Cloud SOE-N real 36-bar waveform + one-tap A/B compare, 12MB preloaded lexicon + Youdao dictionary, FluidAudio/Kokoro-82M offline TTS, Dynamic Island Live Activity & Siri AppIntents.

> **v2.3.0 (build 42)** is verified and installed on a personal test iPhone. A public signed IPA is not distributed because Apple Developer signing requires the owner's device UDIDs; build from source with Xcode / iOS 17+ and `xcodegen generate --spec ios/project.yml`. See [ios/README.md](ios/README.md), [docs/ios/IOS_ROADMAP_PRD.md](docs/ios/IOS_ROADMAP_PRD.md), and the [iOS page](https://KaelZhang321.github.io/ShadowingTalk/ios.html).



For servers without YouTube access, `data/bili_audio_map.json` (generated by `tools/match_bili_audio.py`) maps TED/TEDx courses to Bilibili DASH audio with Range proxying; set `BILI_DISABLED=1` to force YouTube-only.

## 简体中文

**ShadowingTalk（鹦鹉跟读）**是面向 Android TV 与 macOS 的英语影子跟读项目，配套在线语料服务：764 门在线课程、整句截取、七步跟读法、录音 A/B 对比、自测定级与复习词库；电视端适配五向遥控器（↑↓←→ / OK / 返回 / 设置 / Home），LLM 辅导由服务端代理（Key 不落地电视）。构建、API 与测试细节见 [`tv/docs/`](tv/docs/README.md)。

### Mac 原生桌面版：ShadowingTalk（macOS 13+ / Apple Silicon）

纯 Swift / SwiftUI / AVFoundation 原生实现的 Mac 客户端（非网页套壳），**默认内置本机独立引擎**（内嵌 Python + yt-dlp + deno，不依赖外部服务器或本机 Python 环境），也可切换远端服务：

- **两种学习轨道**：七步跟读、100LS 原书五阶段，辅以自由精听、AB 区间循环与采样级物理精剪（句尾不带下一句首词）。
- **精讲与评测**：点词查词、词下中文与连读彩色标注、三块离线精讲与可选 LLM 深解（Ollama / DeepSeek 等）、本地节奏评分与腾讯云 SOE 口语评测、原视频舞台与可调马赛克。
- **链接导入与素材重生成**：App 内粘贴 YouTube / B 站链接即可导入（无字幕视频自动本机识别字幕）；支持用本地 Whisper 或本地 Ollama / 远端大模型重新生成字幕、中文翻译与 AI 精讲卡，并缓存到本地或服务器覆盖库（电视端同步受益）。
- **智能预取与书架**：开始学某课即后台预取本课与后续课程的音频和字幕；支持课程收藏、「正在学」标记与三档优先排序、不分小节的「完整开始（全课）」模式。
- **v2.0.0 新增**：FSRS-6 统一复习中心（支持 Mac ↔ 电视同步打分、出处预览原声回放）、一键跟读姿势（盲听 + 单句循环 + 0.75x）、原生思维导图与时间轴大纲、任意材料转课（文本 / TXT / EPUB / SRT / 本地音视频）、全库例句搜索与字幕已收生词高亮、悬浮迷你播放器、Prompt 自定义卡片库、跟读战报 PNG 与留白练习音频包导出。

- **v2.2.0 新增**：字幕连续多词选择与精准收藏（单词只进生词本，多词才进短语库）、更准确的逐词中文与固定搭配整体释义、悬浮小窗与主大窗互斥切换、macOS 内置 SQLite 统一存储与旧数据自动备份迁移。

当前最新 **v2.2.1**（Release [`mac-v2.2.1`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.2.1)），修复首页「添加链接」点击后弹窗不显示的问题，并让导入进度与结果实时刷新；包含 v2.2.0 的多词学习、窗口互斥、清晰词下释义与 SQLite 存储升级。历史 Release 全部原样保留。详见 [`mac/README.md`](mac/README.md)。

以下配图均由 **v2.2.0 Mac 签名包**最新窗口实拍生成（完整 47 张图库见 [`mac/docs/screenshots-v2.2/`](mac/docs/screenshots-v2.2/)）：

| | |
|---|---|
| <a href="mac/docs/screenshots-v2.2/01_home.png"><img src="mac/docs/screenshots-v2.2/01_home.png" width="440" alt="Mac 首页与学习书架"></a><br/>**Mac 首页** · 学习书架与模式选择 | <a href="mac/docs/screenshots-v2.2/04_practice.png"><img src="mac/docs/screenshots-v2.2/04_practice.png" width="440" alt="Mac 七步跟读主屏"></a><br/>**Mac 七步跟读主屏** · 导图 / 悬浮小窗 / 跟读姿势 |
| <a href="mac/docs/screenshots-v2.2/40_course_mindmap.png"><img src="mac/docs/screenshots-v2.2/40_course_mindmap.png" width="440" alt="Mac 思维导图"></a><br/>**思维导图** · 贝塞尔结构导览（v2.0 新增） | <a href="mac/docs/screenshots-v2.2/45_review_fsrs_center.png"><img src="mac/docs/screenshots-v2.2/45_review_fsrs_center.png" width="440" alt="Mac FSRS 复习中心"></a><br/>**FSRS-6 统一复习中心** · 支持 TV 同步（v2.0 新增） |
| <a href="mac/docs/screenshots-v2.2/47_word_card_dictionary.png"><img src="mac/docs/screenshots-v2.2/47_word_card_dictionary.png" width="360" alt="Mac 多来源词典卡"></a><br/>**多来源词典卡** · 系统词典 / 词根词缀 / 关联词（v2.1 新增） | <a href="mac/docs/screenshots-v2.2/48_phrase_selection_gloss.png"><img src="mac/docs/screenshots-v2.2/48_phrase_selection_gloss.png" width="360" alt="Mac 多词选择与词下释义"></a><br/>**多词选择与清晰释义** · Good morning 整体对应「早上好」（v2.2 新增） |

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
