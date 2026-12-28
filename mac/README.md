# 鹦鹉跟读 Mac（原生版）· Parrot Shadowing Mac

与「鹦鹉跟读 TV」同源的 **macOS 原生桌面客户端**：纯 **Swift + SwiftUI / AppKit + AVFoundation** 编写，不使用 Electron、WebView 网页套壳或 Python 打包。

- 版本：`1.0.0`（`CFBundleIdentifier = com.fubao.shadow.mac`）
- 系统要求：**macOS 13.0+**，**Apple Silicon（arm64）**
- 默认云端服务：`http://152.136.109.23:8765`（可在「设置与诊断」里改为自己的服务器地址并测试连通）

## 下载与安装

在 GitHub Release `v1.4.0` 资产中下载（二选一）：

- `ParrotShadowingMac-v1.0.0-macOS-arm64.dmg`（推荐）：打开后把 `ParrotShadowingMac.app` 拖入 `Applications`。
- `ParrotShadowingMac-v1.0.0-macOS-arm64.zip`：解压后把 App 拖入「应用程序」。

> **首次打开提示**：当前安装包使用本机 ad-hoc 签名（`codesign -s -`），未购买 Apple Developer 证书做公证。macOS Gatekeeper 首次可能提示「无法验证开发者」。处理方式：在 Finder 中**右键 App → 打开**，或执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/ParrotShadowingMac.app
> ```
>
> 应用不打包在沙盒内（保留本地文件读写与局域网/公网 HTTP 明文访问能力），学习数据保存在 `~/Library/Application Support/ParrotShadowing/`，音频缓存保存在 `~/Library/Caches/ParrotShadowing/`。麦克风权限首次录音时由系统弹窗申请（可在「设置与诊断」一键打开系统隐私面板）。

## 功能一览

- **首页**：云端在线状态、继续上次练习、今日推荐可播课程、今日专注/连续天数/已完成小节/待复习指标、精选可播课程网格。
- **在线语料册**：同步云端 764 门课程，支持标题搜索、仅看可播放音频（B 站音频源）、难度/主题/频道/排序筛选，自适应卡片网格。
- **课程详情**：展示 3 个带逐句字幕与词级时间轴的精编小节，以及其余 44 个时间段区间。
- **七步影子跟读**：盲听 → 小声跟读 → 同步朗读 → 弄懂原文 → 不看原文跟读 → 单练难点 → 录音对比，与 TV 端完全一致的 `PracticeState` 状态机与默认遍数 `1/2/1/3`；支持快练 3 步（`0/2/6`）、自定义 4 类遍数与 4 套配方、语速 `0.6x–1.5x`、字幕开关（按步骤自动默认 + 手动覆盖）。
- **点词即查与原生发音**：点击句中任意单词弹出词卡（6 段本地词根词库解析 + 一键 AI 深度解析 + Mac 原生 `NSSpeechSynthesizer` 朗读 + 播放所在原句 + 加入生词本）。词形还原支持 `schools→school` 等常见变形。
- **录音与节奏评分**：`AVAudioEngine` 原生麦克风采集、实时 50ms 音量波形，结束后在本机计算节奏 30 / 完整 20 / 流利 20 / 音量 15 / 起音 15 的五维包络评分（与 TV `ShadowScore` 同源），支持试听原声与试听自己录音；录音不上传服务器。
- **AI 讲整句 / 讲单词**：走云端 `/api/ai`；云端未配置 `LLM_*` 时自动回退本地词根与句型模板，并明确标注「本地词根模板」。
- **明日复习 / 生词本 / 学习记录 / 设置**：间隔 `1→3→7→15` 天的复习队列（档位 4 掌握移出）、生词熟记升档与内置 721 词条检索、近 7 天专注柱状图与最近评分记录、服务地址诊断与缓存/数据管理。
- **诚实字幕边界**：服务端仅提供每课前 3 个精编小节的逐句字幕；其余 44 个 `restSections` 区间只提供时间段，本客户端将其明确标注为「原声区间循环泛听（无逐句字幕）」，不伪造字幕文本。
- **音频本机缓存**：首次播放远端 B 站代理流时后台下载整课音频到本机（显示 MB 进度），完成后切换到本地 AVPlayer，单句 seek 达毫秒级精度（实测 seek 误差 0ms），支持离线循环练习；LRU 自动保留最近 12 门课音频。

## 键盘快捷键（仅在跟读页生效，输入文字时不拦截）

| 按键 | 作用 |
|---|---|
| `Space` 空格 | 主按钮（播放/暂停/确认步骤/开始或结束录音） |
| `←` / `→` | 上一句 / 下一句 |
| `R` | 重听当前句原声 |
| `S` | 跟读录音（第 7 步先播原声再自动录） |
| `C` | 显示 / 隐藏英文字幕 |
| `L` | 打开每步遍数设置弹窗 |

## 代码架构

```text
mac/
├── Package.swift                      # SwiftPM 多 target（Swift 5 语言模式，macOS 13+）
├── Sources/
│   ├── ShadowCore/                    # 纯 Foundation 逻辑库（无 UI 依赖，跨模块 public）
│   │   ├── Models.swift               # Video / CourseSection / Sentence / 日期与格式化
│   │   ├── Steps.swift                # LoopConfig / Steps / PracticeState 七步状态机
│   │   ├── Study.swift                # ReviewQueue / VocabBook / ProgressStore / Plan
│   │   ├── ShadowScore.swift          # 50ms 包络五维节奏评分算法
│   │   ├── Deck.swift                 # Anki 词库、词形还原、本地 AI 模板与 LLM 分段
│   │   └── Resources/anki_deck.json   # 内置 721 词条（与 TV assets 一致）
│   └── ShadowMac/                     # 原生 GUI 可执行程序
│       ├── ShadowMacApp.swift         # @main SwiftUI App + NSApplicationDelegate
│       ├── APIClient.swift            # actor 网络层（GET /api/stream、POST /api/ai 等）
│       ├── AudioCache.swift           # 课程音频磁盘缓存（并发合并 + LRU）
│       ├── AudioEngine.swift          # SegmentPlayer(AVPlayer) / MicRecorder / 回放
│       ├── AppState.swift             # 全局状态、持久化、目录与课程加载
│       ├── PracticeSession.swift      # 单节跟读会话编排（循环、录音、评分、缓存切换）
│       ├── Theme.swift / FlowLayout.swift # 品牌色、自适应徽标、流式布局
│       ├── Views/                     # RootView(原生侧栏) 与各页面、弹窗、词卡
│       ├── SelfCheck.swift            # --selfcheck 云端/播放器/词库全链路自检
│       └── UISnapshot.swift           # --ui-snapshot 真实窗口逐屏渲染冒烟截图
├── Tests/ShadowCoreTests/CoreTests.swift # 7 组 XCTest 单元测试
├── tools/Info.plist                   # 麦克风用途说明、ATS 允许 HTTP、图标与版本
└── tools/build_app.sh                 # 一键：单测 → Release → .app → 签名 → zip + dmg
```

## 从源码构建

需要 Xcode（含 Swift 5.9+ 工具链）。在本目录执行：

```bash
# 单测（外层沙箱环境中需加 --disable-sandbox；本机终端直接运行可省略）
swift test --disable-sandbox

# 完整构建 + 打包 dist/ParrotShadowingMac.app、zip、dmg
./tools/build_app.sh
```

## 自检与真实界面冒烟测试

在打包后的 `.app` 上直接运行二进制（保证 `Contents/Resources` 资源包与 Info.plist 生效）：

```bash
APP=dist/ParrotShadowingMac.app/Contents/MacOS/ParrotShadowingMac

# 1) 云端 + 音频缓存 + AVPlayer 精确 seek/解码推进 + 词库自检（无界面静默退出，exit 0 即 PASS）
"$APP" --selfcheck

# 2) 真实 GUI 窗口逐屏渲染截图（输出到 /tmp/parrot_ui_shots，10 张，验证哈希互不相同与暂停不自动恢复）
"$APP" --ui-snapshot
```

两种模式均把持久化写入隔离到 `/tmp/parrot_shadow_test_support`（结束后清理），不会污染真实学习记录。UI 冒烟运行时会把练习原声静音，不会突然外放声音。

## 实测验证结论（v1.0.0）

- 单元测试：**7/7 通过**（词库与词形还原、遍数 clamp 与配方、七步与快练流转、复习间隔与掌握移出、评分静音无效与对齐高分、AI 模板与 LLM 分段、`Plan` 难易交替与模型解码），编译 **0 warning**。
- 包内 `--selfcheck`：**PASS**（云端 764 门课程、64 门 B 站可播、取流返回代理 URL、缓存落盘、AVPlayer 时长 1168.61s、seek 目标 28.442s 实际 28.442s、1.48s 内真实解码推进约 1.14s）。
- 包内 `--ui-snapshot`：**PASS**（首页、语料册、课程详情、七步跟读、词卡 sheet、评分卡、复习、生词本、学习记录、设置共 10 屏全部真实切换渲染、哈希互不相同，暂停后 900ms 内未自动恢复播放）。截图位于 [`docs/screenshots/`](docs/screenshots/)。

## 未覆盖与已知边界

- 未做 Apple 公证（Notarization）；不支持 Intel Mac（当前 release 产物为 arm64，如需 Intel 可源码构建 universal binary）。
- 跟读评分是**本地节奏/能量包络模型**（比较节奏起伏、时长完整度、停顿、音量与起音），**不是音素级发音准确度评测**。
- 自动化环境未代替真人做麦克风朗读测试（静音输入如实判 `valid=false / 未检测到人声` 的逻辑由单测覆盖）；首次在真机跟读时请在 macOS 授权麦克风。
- 服务端 `llm.configured=false` 时 AI 解析使用本地词根模板；如需大模型深度讲解，在服务端配置 `LLM_BASE_URL / LLM_API_KEY / LLM_MODEL` 后重启服务即可。
