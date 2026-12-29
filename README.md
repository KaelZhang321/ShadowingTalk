# <img src="assets/brand-logo.png" width="44" align="absmiddle" alt="Parrot Shadowing TV logo"> Parrot Shadowing TV · 鹦鹉跟读 TV

[![Latest Release](https://img.shields.io/github/v/release/KaelZhang321/shadowing-tv?label=release)](https://github.com/KaelZhang321/shadowing-tv/releases/latest) [![Downloads](https://img.shields.io/github/downloads/KaelZhang321/shadowing-tv/total)](https://github.com/KaelZhang321/shadowing-tv/releases)

[English](README.md) | [简体中文](#简体中文) · [Project Site](https://KaelZhang321.github.io/shadowing-tv/) · [Latest Release / 下载 APK](https://github.com/KaelZhang321/shadowing-tv/releases/latest) · [APK (raw)](tv/dist/shadowing-tv.apk) · **Mac 原生版 ShadowingTalk v1.8.0**（原鹦鹉跟读 Mac）：[mac/README.md](mac/README.md)（[DMG 下载](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.0/ShadowingTalk-v1.8.0-macOS-arm64.dmg) · [zip 下载](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.0/ShadowingTalk-v1.8.0-macOS-arm64.zip)）

A native **Android TV** shadowing (repeat-after-speech) English learning app with a companion
online corpus service. Built for the 10-foot living-room experience: remote-control navigation,
online subtitles and audio streaming (Bilibili CDN / YouTube), whole-sentence clipping, a 7-step shadowing drill,
voice comparison, spaced-review vocabulary, and an optional LLM tutor behind a server-side proxy.

> **v1.4.0** (versionCode 5) — Full-catalog sync (764 playable courses), whole-sentence
> segmentation algorithm, 10-foot layout rebuild, and a brand-new logo & identity.

<p align="center">
  <img src="assets/screens/home-v14.png" width="900" alt="Parrot Shadowing TV home screen on Android TV">
</p>
<p align="center"><sub>Home screen · 764-course online library / 首页 · 764 门在线课程</sub></p>

## Highlights

- **764 playable courses** · 20,041 sentences · 274 channels · 28 topics, streamed on demand from
  the companion service (no local media files on the TV).
- **Whole-sentence clipping** — rule-based Sentence Boundary Detection + cue merging + ASR
  word-level timing calibration + dynamic-programming optimal segmentation. See
  [evaluation results](tv/docs/README.md#03-整句切分算法保证整句截取).
- **7-step shadowing flow** — listen → quiet shadow → sync shadow → read & understand →
  shadow without script → compare & self-assess → summary, with A/B audio comparison and
  sentence-level looping.
- **10-foot TV UI** — 3-column 16:9 course cards, sidebar filters (source / CEFR / duration /
  topic), off-screen virtualization, focus ring, and remote key hints.
- **Adaptive placement** — 3-sentence self-test sets a CEFR tier (Listen-wide / Refined / Slow)
  and hides overly hard courses unless "Show all levels" is enabled.
- **Voice & AI** — on-device speech recognition for shadowing comparison, plus an OpenAI-compatible
  LLM tutor proxied by the server (API key never reaches the TV).
- **8-week study plan** — baseline vs. current WPM / pause metrics, daily goal, review queue,
  and easy/hard alternation.

## Screenshots / 界面预览

Real 1920×1080 captures from the Android TV verification archive (click to view full size).
来自 Android TV 实机验证档案的 1920×1080 截图（点击可查看原图）。

| | |
|---|---|
| <a href="tv/docs/screenshots/04_shelf_cards.png"><img src="tv/docs/screenshots/04_shelf_cards.png" width="440" alt="Course shelf and filters"></a><br>**Course shelf & filters** · 语料册与筛选 | <a href="tv/docs/screenshots/08_practice_main.png"><img src="tv/docs/screenshots/08_practice_main.png" width="440" alt="Seven-step shadowing practice"></a><br>**7-step shadowing** · 七步跟读主屏 |
| <a href="tv/docs/screenshots/21_compare.png"><img src="tv/docs/screenshots/21_compare.png" width="440" alt="Recording A/B comparison"></a><br>**Voice A/B compare** · 录音与原声对比 | <a href="tv/docs/screenshots/23_summary.png"><img src="tv/docs/screenshots/23_summary.png" width="440" alt="Practice summary"></a><br>**Section summary** · 练习总结 |
| <a href="tv/docs/screenshots/38_level_test.png"><img src="tv/docs/screenshots/38_level_test.png" width="440" alt="CEFR placement test"></a><br>**CEFR self-test** · 听力自测定级 | <a href="tv/docs/screenshots/50_stats_plan.png"><img src="tv/docs/screenshots/50_stats_plan.png" width="440" alt="8-week study plan"></a><br>**8-week plan & progress** · 8 周计划与学习记录 |

More captures (59 screenshots in total) are in [`tv/docs/screenshots/`](tv/docs/screenshots/); see the [bilingual project site](https://KaelZhang321.github.io/shadowing-tv/#gallery) for the full gallery.

## Architecture

```
Android TV (Java, custom Canvas UI, no WebView)      Online service (Python stdlib HTTP)
┌──────────────────────────────────────────┐        ┌──────────────────────────────────┐
│ MainActivity → Ui facade + 8 controllers │  HTTP  │ server/app.py                    │
│  ├─ Pages → 14 screen + 6 modal classes │◄──────►│  ├─ /api/catalog  /api/video      │
│  ├─ OnlineApi (JSON) / StreamPlayer      │        │  ├─ /api/stream   /api/audio      │
│  ├─ Shelf / Model / Progress / Review    │        │  ├─ /api/ai       /api/health     │
│  └─ Voice (speech) + Microphone (record) │        │  ├─ bili_audio_map + CDN Range proxy│
│                                          │        │  └─ yt-dlp + fetch_youtube_corpus │
└──────────────────────────────────────────┘        └──────────────┬───────────────────┘
                                                                   ▼
                                        YouTube captions (json3) + Bilibili / YouTube audio
```

## Quick start

```bash
# 1) Prepare data (see data/README.md; VIDEO_IDS can be a short list for a quick test)
python3 tools/sync_parroto_corpus.py

# 2) Start the online service (loads bundled data/youtube_corpus.json instantly; works server + TV only)
./tools/start_server.sh
# TV connects in order: saved address -> UDP 8766 LAN discovery -> built-in cloud default.
# On the TV, press 8 in Settings to switch cloud / scan LAN / enter a custom IPv4 — no Mac or adb needed.
# Optional: LLM_BASE_URL / LLM_API_KEY / LLM_MODEL enables the AI tutor proxy; SIGHUP hot-reloads the audio map.

# 3) Install the signed APK on an Android TV / emulator
adb install -r tv/dist/shadowing-tv.apk

# 4) Run unit tests
(cd tv && ./tools/run_unit_tests.sh)
```

Requires JDK 17+, Android SDK 35 + build-tools 35, Python 3, `yt-dlp`, Node 18+ and Chrome
(for the optional full-catalog sync). See [tv/docs/README.md](tv/docs/README.md) for the full
build/test guide and [tv/docs/API.md](tv/docs/API.md) for the HTTP API.

### Bilibili audio fallback (for servers without YouTube access)

`data/bili_audio_map.json` maps selected TED / TEDx / TED-Ed courses to same-content Bilibili
`bvid` + `cid` (generated by `python3 tools/match_bili_audio.py`). When present, the server
prefers Bilibili DASH audio for those courses: it resolves a signed CDN URL via
`/x/player/playurl`, caches it in memory, and proxies `Range` requests directly — fast first
byte and no full-track RAM buffering. Unmapped courses still use the YouTube `yt-dlp` path.
Set `BILI_DISABLED=1` to force YouTube-only, or `BILI_MAP_JSON=/path/to/map.json` for a custom map.

## Repository layout

| Path | Description |
|---|---|
| `tv/app/src/` | Native Android TV client (Java) |
| `tv/app/res/` | Strings, launcher icon, Leanback banner |
| `tv/tests/` | JUnit unit tests (50 tests) |
| `tv/tools/` | APK build, unit-test runner, e2e & LLM fallback harness, mock LLM |
| `tv/docs/` | Product README, API spec, test report, 53 UI screenshots |
| `tv/dist/` | Signed v1.4.0 APK |
| `mac/` | Native macOS client (Swift / SwiftUI / AVFoundation) with embedded local engine & custom URL import — zero external server dependency ([mac/README.md](mac/README.md)) |
| `server/app.py` | Online corpus / streaming / LLM proxy service |
| `tools/` | Corpus sync, whole-sentence segmentation, A/B evaluator, brand asset generator |
| `index.html`, `assets/` | Bilingual GitHub Pages landing site |

> **Note:** generated datasets, third-party dictionaries, and the APK signing keystore are
> excluded from this public repository. See [data/README.md](data/README.md).

## License

MIT for source code — see [LICENSE](LICENSE). Course titles, thumbnails, captions, and audio
belong to their respective creators and platforms; this project does not redistribute them.

---

## 简体中文

# 鹦鹉跟读 TV · Parrot Shadowing TV

面向 Android TV 的英语影子跟读（Shadowing）应用，配套在线语料服务。按电视遥控器操作与
「10 英尺观看距离」设计：在线 YouTube 字幕/音频流、整句截取、七步跟读法、录音对比、
复习词库，以及由服务端代理的可选 LLM 辅导。

> **v1.4.0**（versionCode 5）—— 全站课程同步（764 门可播课程）、整句切分算法、
> 10-foot 布局重构，以及全新品牌名称与 Logo。

界面截图见上方 [Screenshots / 界面预览](#screenshots--界面预览)，完整图库见[项目介绍页](https://KaelZhang321.github.io/shadowing-tv/#gallery)。

**核心能力**

- **764 门可播课程 / 20,041 句 / 274 频道 / 28 主题**，目录、字幕、音频全部向在线服务请求，电视本地不存媒体文件。
- **整句截取**：规则式 SBD 句界 + cue 合并 + ASR 词级时间戳校准 + DP 最优分句；120 门课 A/B 评测显示碎片句 44→3、相邻重叠 25→0、末词距句尾 1299→599 ms。
- **七步跟读法**：盲听 → 小声跟读 → 同步跟读 → 弄懂原文 → 不看原文跟读 → 录音对比 → 总结，支持 A/B 对比与单句复读。
- **大屏布局**：左侧筛选栏（来源/分级/时长/主题）+ 右侧 3 列 16:9 封面网格，屏外卡片虚拟化，764 门课程不卡顿。
- **自测定级**：3 句听力测试设定 CEFR 档位，自动隐藏过难课程；可一键「显示全部难度」。
- **五向遥控器基线**：适配仅「↑↓←→ / OK / 返回 / 设置 / Home」的遥控器——所有功能均可由屏幕可见可聚焦控件完成（含服务地址全屏幕键盘 IP 输入与可点选语音指令示例），不依赖数字键跳页或语音键。代码结构上 `Ui` 拆为门面 + 8 个领域控制器，`Pages` 拆为 14 个页面 + 6 个浮层独立文件。
- **语音与 AI**：语音识别对比跟读；LLM 辅导走服务端代理，Key 不落地到电视端。

**快速启动**

```bash
./tools/start_server.sh                   # 一键启动在线服务（随包语料，UDP 8766 + 内置云端地址）
adb install -r tv/dist/shadowing-tv.apk   # 电视开机自动连云端；设置页选中「服务地址与连接」按钮（或按遥控器「设置」键）可切换云端 / 扫局域网 / 用屏幕键盘输入 IP
(cd tv && ./tools/run_unit_tests.sh)      # 66 项单元测试（含五向键空间寻焦与屏幕键盘 IP 输入）
```

详细构建、API 与测试说明见 [`tv/docs/`](tv/docs/README.md)。

### Mac 原生桌面版（macOS 13+ / Apple Silicon）

另附纯 Swift / SwiftUI / AVFoundation 原生实现的 Mac 客户端（非网页套壳）：默认使用内置本机独立引擎（也可切换远端服务）；支持语料册筛选、七步跟读与快练、点击查词与 Mac 原生朗读、麦克风录音节奏评分、词根词库、间隔复习与音频本机离线缓存。**v1.1.0** 进一步整合参考项目 [TideSparrow/shadowing-english](https://github.com/TideSparrow/shadowing-english)（MIT）的自由精听工作台（与七步并存）、AB 区间循环时间轴、词下释义全文阅读器、三卡精讲与本地缓存免 Token、短语闪卡间隔复习、同句多次录音历史、十级成长 XP/徽章与 CSV/TSV 导出。**v1.2.0** 进一步按参考项目的桌面端样式、布局与排版全面重构 UI（多邻国式品牌绿/蓝玩具设计令牌、奶油彩泡背景、圆角 34 浮动侧栏、隐藏侧栏的深色舞台 + 逐句精听白面板、暖米三卡精讲与蓝框看中文想英文复习闪卡等）。**v1.3.0** 进一步从参考源码机制层整合四件事：统一毫秒半开区间 `[A,B)` 与句子重叠推导（点选多句循环、独立 A/B 手柄预览、字幕偏移 ±3s、循环外才退出、进度条不再改 A）、基于 `AVAssetReader` 的原生 16kHz 原声截取与 `.m4a` 片段导出（不依赖 ffmpeg）、三遍学习法与连续通读切换、以及「去头静音双波形叠加 + 免费本机词识别匹配 + 点词片段回放 + 发音要领建议」的跟读对照台。**v1.3.1** 根治句尾多余音频：移除固定 +380ms 尾垫，新增局部波谷声学切句与采样级物理精剪 WAV 播放（文件末尾即切点，100% 不播出下一句首词或字幕未标注的观众笑声），未缓存首遍走零尾垫紧凑区间加 `forwardPlaybackEndTime` 精确停。（早期历史包分别保留在 `mac-v1.3.1`、`mac-v1.3.0`、`mac-v1.2.0`、`mac-v1.1.0` 与 `v1.4.0`），构建与使用说明见 [`mac/README.md`](mac/README.md)。 **v1.4.0** 进一步把整套服务端能力内置进 Mac App（仅监听 `127.0.0.1` 的本机独立引擎：内嵌 CPython + yt-dlp + deno + 全部 764 门字幕语料，彻底摆脱对外部服务器的依赖，也不需要用户安装 Python/Homebrew/ffmpeg/Node/Deno），并支持在 App 内直接粘贴 YouTube / 哔哩哔哩链接导入学习（YouTube 自动对齐 CC 字幕；B站等无字幕视频自动下载音频并调用 macOS 端侧英文语音识别分句，导入后音频与全节字幕永久离线可学）。安装包（DMG / zip）发布在独立 Release [`mac-v1.4.0`](https://github.com/KaelZhang321/shadowing-tv/releases/tag/mac-v1.4.0)（历史 Mac 1.3.1 / 1.3.0 / 1.2.0 / 1.1.0 / 1.0.0 与 TV `v1.4.0` 均原样保留）。 **v1.5.0** 修复自定义链接封面缺失（封面下载落盘到本机 `covers/` 并经 `/api/cover/<vid>` 提供，B站防盗链与历史课程启动自动回填均已处理）；练习页升级为「上方原视频 + 底部可调高度马赛克遮罩（遮盖原片内嵌硬字幕）→ 字幕展示小方块 → 全量操作区」三层布局（原视频强制 H.264 编码并静音跟随音频主时钟）；新增 **100LS** 学习模式（盲听通览 → 字幕精解 → 单句「盲听+留白跟读」按听说双达标计遍循环，默认目标 100 遍可调 → 整节盲跟验收），练习页右上角提供 `自由精听 / 七步跟读 / 100LS` 快捷切换。最新安装包发布在独立 Release [`mac-v1.5.0`](https://github.com/KaelZhang321/shadowing-tv/releases/tag/mac-v1.5.0)（`mac-v1.4.0` 等全部历史 Release 原样保留）。后续版本持续独立发布：最新 **v1.8.0**（Release [`mac-v1.8.0`](https://github.com/KaelZhang321/shadowing-tv/releases/tag/mac-v1.8.0)）新增「学习后后台自动预取后续音频/字幕/课程」、课程目录页「重新生成学习素材」（内置算法 / 本地 Whisper / 本地 Ollama 或远端大模型断句，支持生成中文字幕与 AI 精讲卡，缓存到本地或服务器覆盖库并同步电视端）以及 0.8 秒挤压碎段与词级时间雪崩根治（301 门受影响存量课程已完成定点清洗，词挤压与 `durMs` 不一致清零）。

源码采用 MIT 协议；课程名称、封面、字幕与音频归原作者及平台所有，本项目不分发这些内容。
