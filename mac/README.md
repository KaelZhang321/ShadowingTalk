# 鹦鹉跟读 Mac（原生版）· Parrot Shadowing Mac

与「鹦鹉跟读 TV」同源的 **macOS 原生桌面客户端**：纯 **Swift + SwiftUI / AppKit + AVFoundation** 编写，不使用 Electron、WebView 网页套壳或 Python 打包。

- 当前版本：**`1.1.0`**（`CFBundleVersion = 2`，`CFBundleIdentifier = com.fubao.shadow.mac`）
- 系统要求：**macOS 13.0+**，**Apple Silicon（arm64）**
- 默认云端服务：`http://152.136.109.23:8765`（可在「设置与诊断」里改为自己的服务器地址并测试连通）
- v1.1.0 在保留 v1.0 云端语料与七步跟读核心之上，吸收开源参考项目 [`TideSparrow/shadowing-english`](https://github.com/TideSparrow/shadowing-english)（MIT License）的 UI、布局、操作与功能理念，用原生 SwiftUI 重新设计实现，**不是搬运 Flutter 代码**。

## 下载与安装

最新版 v1.1.0 发布在独立 GitHub Release **`mac-v1.1.0`**（与历史 TV 包和 Mac 1.0.0 分开，互不覆盖）：

- `ParrotShadowingMac-v1.1.0-macOS-arm64.dmg`（推荐）：打开后把 `ParrotShadowingMac.app` 拖入 `Applications`。
- `ParrotShadowingMac-v1.1.0-macOS-arm64.zip`：解压后把 App 拖入「应用程序」。

> 上一版 Mac 1.0.0（`ParrotShadowingMac-v1.0.0-macOS-arm64.zip/.dmg`）仍保留在原 Release `v1.4.0` 资产中。

> **首次打开提示**：当前安装包使用本机 ad-hoc 签名（`codesign -s -`），未购买 Apple Developer 证书做公证。macOS Gatekeeper 首次可能提示「无法验证开发者」。处理方式：在 Finder 中**右键 App → 打开**，或执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/ParrotShadowingMac.app
> ```
>
> 应用不打包在沙盒内（保留本地文件读写与局域网/公网 HTTP 明文访问能力）。学习数据保存在 `~/Library/Application Support/ParrotShadowing/`，录音保存在其下 `recordings/`，课程音频缓存保存在 `~/Library/Caches/ParrotShadowing/`。麦克风权限首次录音时由系统弹窗申请。

## v1.1.0 相对 v1.0.0 整合了什么

### 1. 双模式工作台：自由精听 + 七步跟读并存
参考项目以播放器为中心的逐句精听工作台体验很好，但 Mac 1.0 的七步流程也是核心资产，因此顶栏提供一键切换：

| | 自由精听（默认新入口） | 七步跟读（Mac 1.0 核心保留） |
|---|---|---|
| 定位 | 以播放器为中心的自由逐句精听、通读与精讲 | 盲听→小声跟读→同步朗读→弄懂原文→不看原文→单练难点→录音对比 |
| 控制 | 点句即播、播放/暂停当前句、单句循环（`L`）、AB 区间循环（`A`） | 完整 7 步状态机、默认遍数 `1/2/1/3`、快练 3 步、每步字幕默认值 |
| 字幕 | 三种模式：**英文原文 / 词下释义 / 隐藏字幕**（`G` 循环） | 英文字幕开关（`C`）与按步骤自动显隐；句子卡也可临时切词下释义 |
| 课程详情入口 | 头部与小节行均有「自由精听」按钮 | 原「七步跟读」主按钮 |

无逐句字幕的 `restSections` 区间进入时自动使用自由精听（区间原声循环泛听），不强行跑七步。

### 2. AB 区间循环时间轴（`ABTimelineView`）
- 上排显示「本轮循环进度 + 本轮 `m:ss.d` / 区间长度 + 第 N 轮」；开启 AB 前显示小节播放进度。
- 中部自绘轨道：当前句底色、橙色 AB 激活区间、播放头竖线、可拖动的 **A / B 圆点手柄**；点击轨道其他位置直接 seek。
- 下排显示 `全片 A … — B …`，支持设 A（快捷键 `[`）、设 B（快捷键 `]`）、开启/退出 AB 循环（快捷键 `A`）、单句循环开关、`,` / `.` ±3 秒微调。

### 3. 全文阅读器与「词下释义」（`FullTranscriptPanel`）
- 右侧改为三页签：**逐句 / 全文 / 精讲**。
- 逐句页保留原句列表搜索与七步难点勾选，并新增每行 `AB` 循环、`精讲`、`☆` 收藏短语快捷操作。
- 全文页一次性展示当前小节全部句子：点击时间戳直接播该句，可单独设 AB、看精讲、收藏星标，底部一键「回到当前句」。
- **词下释义模式**：英文单词在上、中文短释义在下逐词对齐，当前朗读词橙色高亮；支持 `A-` / `A+` 字号调节。
- 诚实边界：中文短释义只来自内置 **721 词条** Anki 词库（含词形还原），**未收录的词下方显示 `·`**，不猜测、不编造。

### 4. 三卡精讲与本地缓存免 Token（`LessonViews.swift` / `LessonNarrator`）
- 参考项目的「场景理解 / 表达拆解 / 用法对照」三卡结构原生实现：
  - **场景理解**：重点意群、上下文衔接、句式语气线索、可复用框架；
  - **表达拆解**：重点词/短语的中文短释义、词根拆解、相邻词与弱读音变提示；
  - **用法对照**：句首框架复用、易错提醒、同课真实例句对照。
- 每张卡支持**单独朗读**或**连续朗读三张卡**，`NSSpeechSynthesizer` 按中英 segment 自动切换 `zh-CN` / `en-US` 声线，语速 130–205 可调。
- **缓存策略**：以 `课程 + 起止毫秒 + 原文 + 上下文` 的 SHA-256 为 id 存入 `lessons.json`（上限 300 组）。再次打开同一内容**直接读本地缓存，0 Token**；侧栏「精讲库」可集中检索、按 LLM/本地筛选、试听原声、跳回原句、导出或删除。
- **LLM 与诚实降级**：
  - 云端 `llm.configured=true` 时：先秒出本地模板，后台请求 `/api/ai`（`kind:"sent"`），同时兼容返回 JSON（含 ` ```json ` 围栏）与服务端常用的 `①②③` 分点文本协议，解析成功自动覆盖缓存并标「LLM 精讲」。
  - 当前线上云端 `llm.configured=false`：使用**本地模板**（基于真实内置词库、词根、音变与同课真实例句），卡片标注「本地模板」，原句下方展示的是「词义参考（逐词拼接，非通顺译文）」，**绝不伪造整句中文译文**。

### 5. 短语库与闪卡间隔复习（`PhrasesView`）
- 收藏来源：点击句子卡「☆ 收藏短语」收藏整句，点击任意「意群切分」胶囊收藏意群（再次点击取消）。
- 复习规则与参考项目一致：掌握度 `0–5` 星，`1→3→7→15` 天间隔递增；新收藏当天即可复习；「认识」升一档并把到期日推到明天（或 3/7/15 天后），**到期判定统一按 `nextReviewDay <= 今天`**，升档后不会错误地继续留在今日待复习；「模糊」降一档、记入 `lapseCount` 并今天重练；满 5 档毕业掌握。
- 支持全部 / 待复习 / 未掌握 / 已掌握筛选、闪卡翻面后再评分（未翻面不显示评分按钮，防盲猜）、中文意思与笔记编辑、单词 TTS 朗读、来源原声片段试听、跳回来源课程自由精听。

### 6. 同句多次录音历史（`AttemptLog`）
- 每次跟读录音独立保存为 `rec_<毫秒时间戳>.wav`（不覆盖上一次），元数据写入 `attempts.json`（最多保留 400 条）。
- 评分卡下方列出当前句最近 8 次练习（次数编号、时间、分数与等级徽标、最佳皇冠、录音时长、试听该次录音），并显示「最好成绩」，方便纵向对比自己的进步。录音只存在本机，不上传。

### 7. 学习成长体系（`Growth.swift`）
- 左侧栏底部常驻等级卡（称号、本级进度条、今日获得 XP），点击进入「学习成长」页：渐变 Hero 卡、十级称号路线（英语启程者 → 日常沟通者）、6 枚成就徽章（初次开口、三日不断、专注两小时、语块收藏家、十节精练、吃透句子），下方保留原 KPI 与近 7 天专注柱状图。
- 每日封顶 XP 规则透明（防刷）：
  - 专注时长：1 分钟 = 1 XP（每天最多 30 XP）+ 当天有学习即打卡 5 XP；
  - 练过的去重句子：每句 2 XP（每天最多 20 句，跨评分记录与练习账本去重）；
  - 新收藏短语：每条 2 XP（每天最多 5 条）；
  - 精讲缓存组数计入「吃透句子」徽章进度，不额外重复刷分。
- **与原参考项目的差异说明**：原项目升级曲线 `1847+(lv-1)*400` 对桌面用户过陡，本版适配为 **`120+(lv-1)*60`**（Lv.1→Lv.2 需 120 XP）；等级称号文案沿用参考项目并在界面与文档中公开曲线参数。

### 8. 学习偏好与 CSV/TSV 导出
- 设置页新增「学习偏好」：默认字幕模式、默认语速、默认正文字号、点词查词是否自动暂停原声，自动保存到新练习。
- 数据导出：生词本、短语库、精讲库均支持导出 **CSV 或 TSV**（也可通过菜单栏保存面板选择路径）：
  - UTF-8 BOM（`EF BB BF`），Excel 直接双击打开中文不乱码；
  - 8 列中文表头：`英文、音标、释义、原句语境、补充说明、来源、时间点、类型`；
  - 全字段双引号包裹，内部 `"` 转义为 `""`，CRLF 换行，兼容 Excel 与 Anki 导入。

## Mac 1.0 既有能力（全部保留）

- **在线语料册与音频本机缓存**：同步云端 764 门课程（当前 64 门 B 站可播源），首次播放后台下载音频到 `~/Library/Caches/ParrotShadowing/`（LRU 保留最近 12 门），之后本地 `AVPlayer` 毫秒级精确 seek 与离线循环。
- **点词即查词卡**：6 段本地词根词库解析 + 一键 AI 深度解析 + Mac 原生发音 + 播放所在原句 + 加入生词本。
- **五维节奏评分**：`AVAudioEngine` 采集 + 50ms 音量包络，计算节奏 30 / 完整 20 / 流利 20 / 音量 15 / 起音 15；是节奏与能量模型，不是音素级评测。静音输入如实判 `valid=false / 未检测到人声`。
- **明日复习 / 生词本 / 练习指南**：保留明日复习队列与生词检索升档，新增「练习指南」页汇总双模式用法、快捷键、XP 公式与诚实边界说明。

## 键盘快捷键（跟读工作台生效，输入框聚焦或弹窗打开时不拦截）

| 按键 | 作用 |
|---|---|
| `Space` 空格 | 主按钮（七步：播放/暂停/下一步/开始或结束录音；自由精听：播放或暂停当前句） |
| `←` / `→` | 上一句 / 下一句 |
| `R` | 重听当前句原声 |
| `S` | 跟读录音（第 7 步先播原声再自动录） |
| `C` | 开关字幕（自由精听下在隐藏与英文间切换） |
| `G` | 循环字幕模式：英文原文 → 词下释义 → 隐藏字幕 |
| `A` | 开启 / 退出当前句 AB 循环（自由精听） |
| `[` / `]` | 把当前播放头设为 A 点 / B 点（自由精听） |
| `,` / `.` | 当前播放位置向前 / 向后微调 3 秒（自由精听） |
| `L` | 自由精听：开关单句循环；七步：打开遍数设置弹窗 |
| `P` | 精讲当前句（生成或从缓存打开三卡精讲，并切到右侧「精讲」页签） |

## 代码架构

```text
mac/
├── Package.swift                        # SwiftPM 多 target（Swift 5 语言模式，macOS 13+）
├── Sources/
│   ├── ShadowCore/                      # 纯 Foundation 逻辑库（含 CryptoKit 哈希）
│   │   ├── Models.swift                 # Video / CourseSection / Sentence / 日期格式化
│   │   ├── Steps.swift                  # LoopConfig / Steps / PracticeState 七步状态机
│   │   ├── Study.swift                  # ReviewQueue / VocabBook / ProgressStore / Plan
│   │   ├── ShadowScore.swift            # 50ms 包络五维节奏评分算法
│   │   ├── Deck.swift                   # Anki 词库、词形还原、本地 AI 模板与 LLM 分段
│   │   ├── Workbench.swift              # v1.1：偏好、短语本、录音历史、三卡精讲与导出编码
│   │   ├── Growth.swift                 # v1.1：每日封顶 XP、十级称号与成就徽章
│   │   └── Resources/anki_deck.json     # 内置 721 词条（与 TV assets 一致）
│   └── ShadowMac/                       # 原生 GUI 可执行程序
│       ├── AudioEngine.swift            # SegmentPlayer(AVPlayer 区间连续循环) / MicRecorder
│       ├── PracticeSession.swift        # 双模式会话编排、AB 循环、短语、精讲生成与缓存
│       ├── LessonNarrator.swift         # 中英分段 TTS 朗读、导出保存面板、原声片段试听
│       ├── AppState.swift               # 全局状态、全部 JSON 持久化与导出数据组装
│       ├── Views/                       # RootView、PracticeView、ABTimelineView、TranscriptPanel、
│       │                                # LessonViews、PhrasesView、GuideView 等原生视图
│       ├── SelfCheck.swift              # --selfcheck 云端/播放器/循环/精讲/短语/导出全链路自检
│       └── UISnapshot.swift             # --ui-snapshot 16 屏真实窗口渲染与功能冒烟断言
├── Tests/ShadowCoreTests/               # CoreTests(7) + WorkbenchTests(5) = 12 组 XCTest
├── THIRD_PARTY_NOTICES.md               # TideSparrow/shadowing-english MIT 许可证声明
└── tools/build_app.sh                   # 单测 → Release → .app → 签名 → v1.1.0 zip + dmg
```

持久化文件（均在 `~/Library/Application Support/ParrotShadowing/`）：`progress.json`、`review.json`、`vocab.json`、`phrases.json`、`lessons.json`、`attempts.json`、`prefs.json`、`growth.json`。录音文件存于同目录 `recordings/`。测试模式（`--selfcheck` / `--ui-snapshot`）会把数据目录和录音目录都重定向到 `/tmp/parrot_shadow_test_support` 并在退出时清理，不触碰真实用户数据。

## 从源码构建

需要 Xcode（含 Swift 5.9+ 工具链）。在本目录执行：

```bash
# 单测（外层沙箱环境中需加 --disable-sandbox；本机终端直接运行可省略）
swift test --disable-sandbox

# 完整构建 + 打包 dist/ParrotShadowingMac.app、v1.1.0 zip、dmg（不会删除本地旧版 v1.0.0 包）
./tools/build_app.sh
```

## 自检与真实界面冒烟测试

在打包后的 `.app` 上直接运行二进制（保证 `Contents/Resources` 资源包与 Info.plist 生效）。两个模式请串行运行，不要同时启动：

```bash
APP=dist/ParrotShadowingMac.app/Contents/MacOS/ParrotShadowingMac

# 1) 云端健康/语料/音频缓存/AVPlayer seek 与解码/区间连续循环/词库/三卡缓存与协议解析/短语排期/导出 BOM 自检
"$APP" --selfcheck

# 2) 16 屏真实 GUI 截图 + 功能冒烟（输出 /tmp/parrot_ui_shots，校验 16 个 SHA-256 唯一与全部断言）
"$APP" --ui-snapshot
```

## 实测验证结论（v1.1.0）

- **单元测试**：12/12 通过（原 7 项 + 短语间隔复习排期与持久化、同句录音历史上限与最佳分、本地三卡与 LLM JSON/`①②③` 双协议解析、导出 BOM 与引号转义、成长 XP 封顶与升级曲线），Release 编译 **0 warning**。
- **包内 `--selfcheck`：PASS**（退出码 0）。实测云端 764 门课程、64 门 B 站可播，课程音频缓存命中；`AVPlayer` 读取时长 1168.61s，精确 seek 目标 28.442s 实际 28.442s，1.36s 内解码推进约 1.06s；`SegmentPlayer` 区间连续循环 2.38s 内完成 2 轮循环且保持播放状态；三卡缓存幂等、LLM `①②③` 解析出 3 卡、短语次日到期、CSV 前三字节 `[239, 187, 191]` 全部通过。
- **包内 `--ui-snapshot`：PASS**（退出码 0）。16 张真实窗口截图哈希全部唯一（`UNIQUE_HASHES=16`），`PAUSE_OK=true`；额外断言全部 PASS：AB 循环真实播放并产生重复轮次（`iterations=2`）、三卡生成与重复打开缓存幂等、XP 计算有效、短语到期与 CSV BOM 正确、精讲库已缓存多句精讲。归档截图见 [`docs/screenshots-v1.1/`](docs/screenshots-v1.1/)（16 张，逐张人工目检），原始日志见 [`docs/test-artifacts/`](docs/test-artifacts/)。

## 未覆盖与已知边界

- 未做 Apple 公证（Notarization）与 Developer ID 签名；不支持 Intel Mac（如需 Intel 可自行源码构建 universal binary）。
- 跟读评分是**本地节奏/能量包络模型**，不是音素级发音准确度评测；自动化环境未代替真人做麦克风朗读测试（真人使用需授权麦克风）。
- 服务端当前 `llm.configured=false`，三卡精讲默认走本地词库模板，因此「整句自然译文」只有接入真实 LLM 后才会由模型生成；本地模板展示逐词词义参考并明示非通顺译文。服务端逐句数据本身不含整句中文翻译与全量词义字段，客户端不伪造。
- 短语默认中文释义为本地词库逐词短释义拼接（如 `在 · 事实`），属于词义参考而非地道短语翻译，用户可在短语库「编辑」中自行修改补充。
- 桌面快捷键基于标准 Mac 键盘；当前安装包为 arm64。

## 开源致谢

本版本的自由精听工作台布局、右侧三页签、词下释义全文阅读器、AB 时间轴交互、三卡精讲字段结构与闪卡/成长体系灵感来自开源项目 [`TideSparrow/shadowing-english`](https://github.com/TideSparrow/shadowing-english)（MIT License）。原项目代码为 Flutter/Dart，本客户端全部界面与逻辑为 Swift/SwiftUI 独立原生重写，并按 Mac 桌面与现有后端能力做了适配。许可证原文见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
