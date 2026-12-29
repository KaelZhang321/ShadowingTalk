<p align="left">
  <img src="Assets/BrandLogo.png" width="96" align="left" alt="ShadowingTalk App Icon" />
</p>

# ShadowingTalk（原「鹦鹉跟读」Mac 原生版）

> **Shadow & Talk — 把每一句听透，再开口说出来。**
> 自 v1.7.0 起，Mac 桌面客户端正式启用新品牌 **ShadowingTalk**、全新「绿鹦鹉 + 语音声波气泡」应用图标与 `ShadowingTalk.app` 软件包命名（中文副标「鹦鹉跟读」保留）。与「鹦鹉跟读 TV」同源：界面、播放、录音与评分用 **Swift + SwiftUI / AppKit + AVFoundation** 原生编写，不使用 Electron 或 WebView 套壳；内置本机独立引擎运行时（仅监听 `127.0.0.1` 回环地址）。

- 当前版本：**`1.8.0`**（`CFBundleVersion = 17`）
- 应用包名：**`ShadowingTalk.app`**，可执行文件：**`Contents/MacOS/ShadowingTalk`**，`CFBundleDisplayName = ShadowingTalk`
- Bundle Identifier：**`com.fubao.shadow.mac`**（保持不变，确保系统偏好 `shadow.learningTrack`、代理设置等无缝继承）
- 系统要求：**macOS 13.0+**，**Apple Silicon（arm64）**
- 默认数据来源：**本机独立引擎**（内置 Python 3.12 + yt-dlp + deno + 语料/字幕/切句/导入服务端代码，**不依赖任何外部服务器**，也不要求用户另装 Python/Homebrew/ffmpeg/Node/Deno）
- 远程服务端：仅作可选模式（例如 Android 电视使用的 `http://152.136.109.23:8765`，或自建服务器）；可在「设置 → 数据来源与本机独立引擎」一键切换。
- 开源参考致谢：吸收开源项目 [`TideSparrow/shadowing-english`](https://github.com/TideSparrow/shadowing-english)（MIT License）的 UI、布局与功能理念，全部用原生 SwiftUI 重新设计实现。

## 品牌与软件包命名（v1.7.0 起）

| 项目 | v1.6.7 及更早 | **v1.7.0 起（ShadowingTalk）** |
|---|---|---|
| 产品名称 | 鹦鹉跟读 Mac / Parrot Shadowing Mac | **ShadowingTalk**（副标：鹦鹉跟读） |
| App 包名 | `ParrotShadowingMac.app` | **`ShadowingTalk.app`** |
| 可执行文件 | `ParrotShadowingMac` | **`ShadowingTalk`** |
| DMG / ZIP 包名 | `ParrotShadowingMac-vX.Y.Z-macOS-arm64.*` | **`ShadowingTalk-vX.Y.Z-macOS-arm64.*`** |
| DMG 卷名 | `鹦鹉跟读Mac` | **`ShadowingTalk`** |
| `CFBundleIdentifier` | `com.fubao.shadow.mac` | `com.fubao.shadow.mac`（不变，保留偏好） |
| 学习数据目录 | `~/Library/Application Support/ParrotShadowing` | **沿用同一目录不变**，学习进度、生词、短语、精讲、收藏标记、SOE 密钥配置与已下载音频全部自动继承 |
| 应用图标 | 旧几何小鸟图标 | **全新翡翠绿渐变「鹦鹉侧脸 + 语音气泡声波」图标**（`Assets/AppIcon.icns`） |

> **从旧版升级**：如果本机装有旧的 `/Applications/ParrotShadowingMac.app`，安装新版 `ShadowingTalk.app` 后建议把旧包移除或移入废纸篓（两者 Bundle Identifier 相同，避免 LaunchServices 关联混淆）。所有学习数据都保存在上述共享数据目录中，换包名不会丢进度。配置文件里提示的 macOS 麦克风/语音识别权限如按旧应用名授权过，新包名首次使用时系统可能再次弹窗确认，允许即可。

## 下载与安装

最新版 **v1.8.0（ShadowingTalk）** 发布在独立 GitHub Release **`mac-v1.8.0`**（与全部 16 个历史 Release 分开，永久保留不覆盖）：

- [`ShadowingTalk-v1.8.0-macOS-arm64.dmg`](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.0/ShadowingTalk-v1.8.0-macOS-arm64.dmg)（推荐，约 67.6 MB）：打开后把 `ShadowingTalk.app` 拖入 `Applications`（镜像内已带 `/Applications` 快捷方式）。
  - 大小：`70,927,402 B`
  - SHA-256：`0f4aa52f8ec08e6f4335a201e9fee3ef1e35979d4897556bd34d5992c547defc`
- [`ShadowingTalk-v1.8.0-macOS-arm64.zip`](https://github.com/KaelZhang321/shadowing-tv/releases/download/mac-v1.8.0/ShadowingTalk-v1.8.0-macOS-arm64.zip)（约 62.9 MB）：解压后把 `ShadowingTalk.app` 拖入「应用程序」。
  - 大小：`65,933,936 B`
  - SHA-256：`38da3cc4108c1146cc203e9c6b12eca028bbdc0f5998b2aaa3dcde8eec31a5c2`

> 历史版本保留位置：Mac 1.7.0 在 `mac-v1.7.0`（首个 `ShadowingTalk` 品牌包），Mac 1.6.7 在 `mac-v1.6.7`（旧包名 `ParrotShadowingMac-v1.6.7-*`），Mac 1.6.6 在 `mac-v1.6.6`，Mac 1.6.5 在 `mac-v1.6.5`，Mac 1.6.4 在 `mac-v1.6.4`，Mac 1.6.3 在 `mac-v1.6.3`，Mac 1.6.2 在 `mac-v1.6.2`，Mac 1.6.1 在 `mac-v1.6.1`，Mac 1.6.0 在 `mac-v1.6.0`，Mac 1.5.0 在 `mac-v1.5.0`，Mac 1.4.0 在 `mac-v1.4.0`，Mac 1.3.1 在 `mac-v1.3.1`，Mac 1.3.0 在 `mac-v1.3.0`，Mac 1.2.0 在 `mac-v1.2.0`，Mac 1.1.0 在 `mac-v1.1.0`，Mac 1.0.0 在原 Release `v1.4.0` 资产中。

> **给其他 Mac 安装**：拷过去 `.dmg`（或 `.zip`）即可，**对方不需要安装任何其它应用**。硬性前提：**Apple Silicon（arm64）+ macOS 13.0 及以上**（Intel Mac 不支持）。首次打开因未做 Apple 公证可能提示「无法验证开发者」：在 Finder 中**右键 App → 打开**，或执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/ShadowingTalk.app
> ```

> **权限说明**：本包为 ad-hoc 签名（`codesign -s -`），非沙盒运行（保留本机数据目录读写与内嵌本地服务子进程能力）。首次使用麦克风跟读或导入「无英文字幕」的链接需要本机语音识别时，系统会弹窗请求「麦克风」与「语音识别」权限，点击允许即可（在「系统设置 → 隐私与安全性」中也可手动开启）。所有数据保存在 `~/Library/Application Support/ParrotShadowing/`，本机引擎数据与自定义课程保存在其下 `local_engine/`。

## 界面预览（v1.8.0 实拍截图，共 38 屏）

以下截图由 v1.8.0 正式签名包通过 `--ui-snapshot` 真实窗口渲染抓取（含全新「重新生成学习素材」弹窗）：

<table>
<tr><td align="center"><a href="docs/screenshots-v1.8/01_home.png"><img src="docs/screenshots-v1.8/01_home.png" alt="首页 · ShadowingTalk 新品牌头 + 我的学习书架 + 三档优先排序" /></a><br /><sub>首页 · ShadowingTalk 新品牌头 + 我的学习书架 + 三档优先排序</sub></td><td align="center"><a href="docs/screenshots-v1.8/38_home_priority_shelf.png"><img src="docs/screenshots-v1.8/38_home_priority_shelf.png" alt="首页书架（正在学 / 收藏 / 最近学习页签）" /></a><br /><sub>首页书架（正在学 / 收藏 / 最近学习页签）</sub></td></tr>
<tr><td align="center"><a href="docs/screenshots-v1.8/02_shelf.png"><img src="docs/screenshots-v1.8/02_shelf.png" alt="语料册 · 全部/正在学/收藏/最近学习筛选" /></a><br /><sub>语料册 · 全部/正在学/收藏/最近学习筛选</sub></td><td align="center"><a href="docs/screenshots-v1.8/03_course_detail.png"><img src="docs/screenshots-v1.8/03_course_detail.png" alt="课程完整目录 · 统一小节卡片与中文预览" /></a><br /><sub>课程完整目录 · 统一小节卡片与中文预览</sub></td></tr>
<tr><td align="center"><a href="docs/screenshots-v1.8/37_course_detail_full.png"><img src="docs/screenshots-v1.8/37_course_detail_full.png" alt="长课全文 20 节字幕 + 第 4 节「正在学」标记" /></a><br /><sub>长课全文 20 节字幕 + 第 4 节「正在学」标记</sub></td><td align="center"><a href="docs/screenshots-v1.8/04_practice.png"><img src="docs/screenshots-v1.8/04_practice.png" alt="100LS 跟读主屏 · 字幕与词下释义" /></a><br /><sub>100LS 跟读主屏 · 字幕与词下释义</sub></td></tr>
<tr><td align="center"><a href="docs/screenshots-v1.8/23_ls100_zh_stage.png"><img src="docs/screenshots-v1.8/23_ls100_zh_stage.png" alt="100LS 第 2 遍 · 中文字幕就绪闸门" /></a><br /><sub>100LS 第 2 遍 · 中文字幕就绪闸门</sub></td><td align="center"><a href="docs/screenshots-v1.8/22_ls100_video_mosaic.png"><img src="docs/screenshots-v1.8/22_ls100_video_mosaic.png" alt="原视频画面与字幕马赛克" /></a><br /><sub>原视频画面与字幕马赛克</sub></td></tr>
<tr><td align="center"><a href="docs/screenshots-v1.8/25_soe_score_card.png"><img src="docs/screenshots-v1.8/25_soe_score_card.png" alt="腾讯云 SOE 发音评测成绩卡" /></a><br /><sub>腾讯云 SOE 发音评测成绩卡</sub></td><td align="center"><a href="docs/screenshots-v1.8/24_ai_deep_sheet.png"><img src="docs/screenshots-v1.8/24_ai_deep_sheet.png" alt="AI 深解精讲面板" /></a><br /><sub>AI 深解精讲面板</sub></td></tr>
<tr><td align="center"><a href="docs/screenshots-v1.8/35_lesson_liaison.png"><img src="docs/screenshots-v1.8/35_lesson_liaison.png" alt="连读精讲 · 绿浪线/紫线/红尾标字母" /></a><br /><sub>连读精讲 · 绿浪线/紫线/红尾标字母</sub></td><td align="center"><a href="docs/screenshots-v1.8/27_settings_llm_soe.png"><img src="docs/screenshots-v1.8/27_settings_llm_soe.png" alt="设置页 · LLM 与 SOE 配置" /></a><br /><sub>设置页 · LLM 与 SOE 配置</sub></td></tr>
</table>

全部 **38 张**高清截图见 [`docs/screenshots-v1.8/`](docs/screenshots-v1.8/)（含新增第 39 号文件 `39_regenerate_material_sheet.png` 弹窗实拍）。

## v1.8.0：学习后智能预取、「重新生成学习素材」与 0.8 秒假分段根治

1. **学习后后台智能预取（音频 / 字幕 / 后续课程）**
   - 打开课程详情或开始练习后，后台低优先级串行自动处理：本机课程全文缓存 → 当前课音频下载到 Mac 本地缓存（`~/Library/Caches/ParrotShadowing/audio/`，下次秒开）→ 本机引擎后台预下载音频落地到服务端磁盘并补齐中文（本机 Ollama 翻译模型，逐句落盘持久化）→ 按学习列表「在学 → 我收藏 → 其他」排序预取当前课之后的后续课程字幕与音频（自动回绕、去重）。
   - 课程目录页新增「学习素材与智能预取」卡片：实时显示本机音频缓存进度、服务端音频落地与中文就绪状态、后续课程预取进度，并提供「立即预取」按钮与三个开关（自动预取当前课 / 预取后续课程 / 预取数量 0～5 门）。
2. **课程学习列表页「重新生成学习素材」（本地模型 / 远端大模型 + 缓存到本地或服务器）**
   - 详情页右上角操作区与「逐句精听目录」工具栏均有「重新生成学习素材」入口，弹窗分四步：
     - **英文字幕引擎**：① 内置算法重切（重拉官方 CC + ASR 词级时间，新分句算法治理碎段）；② 本地 Whisper 模型（本机 faster-whisper 离线识别）；③ 大模型语义断句精修（LLM 只输出词序号区间，服务端映射回真实词级时间戳，语义断句准且不会编造时间轴）。
     - **处理内容**：英文字幕重切、中文字幕（可强制重翻）、AI 精讲学习卡（释义 / 语法 / 发音 / 技巧；支持指定小节优先或整课范围）。
     - **模型来源**：本地 Ollama（断句模型默认 `qwen2.5:14b` 等，中文翻译推荐 `hy-mt2:latest`）或远端大模型（默认服务端已配 DeepSeek / OpenAI 兼容接口，也可临时填 Base URL / 模型 / API Key；Key 仅作本次任务参数使用、不写日志、不改全局配置、不入课程数据）。
     - **缓存位置**：勾选缓存到本地（Mac 磁盘缓存 + 本机引擎立即生效）与缓存到服务器（持久化写入 `course_overrides.json` 覆盖库，重启自动恢复，电视端 `/api/video` 同步受益）；还可额外推送成果到另一台远端服务器，并同时预缓存音频到服务端。
   - 生成的 AI 精讲学习卡写入课程 `aiLessons` 字段，课程目录页出现「AI 精讲学习卡」横幅，可一键查看释义 / 语法 / 发音 / 技巧详情。
3. **根治「第一节末尾 0.8 秒分段」与词级时间雪崩**
   - **根因**：YouTube ASR json3 的多词片段（如 `' I just'`）被旧 `read_asr_words` 整体归一化成粘连词 `'ijust'`；贪心前向对齐一旦跳配到数秒后的同名短词，后续几十词时间整体雪崩；旧句窗又用字幕条显示时间 `cue0/cue1` 硬截断并把重叠句强行压短，却写死 `durMs=max(700,…)`，造成「14 个词挤在 0.84 秒、词时间全部堆在同一毫秒」的假分段。
   - **算法修复**（`tools/fetch_youtube_corpus.py` 与 `server/subtitle_pipeline.py`）：
     - 多词 ASR 片段拆成单词并按字符比例分配真实时间；
     - 用**时间带状单调 Needleman-Wunsch 全局对齐**（索引半带宽 `W=48`）替代贪心游标，未锚定词在锚点间自然插值，严格单调；
     - 句首句尾只取词级发声时间，脱离 `cue0/cue1` 硬截断；区分「完整短感叹句（如 `Hey, everybody.` 保留独立）」与「非完整悬空碎片（如省略号、连词收尾）」精细合并，杜绝凑时长假分段；首节过短（<3 句且 <12s）与末节过短（<15s 或 <3 句）自动并入相邻节；
     - `durMs` 恒等于 `endMs - startMs`。
   - **存量语料定点清洗**（`tools/repair_corpus_timing.py`）：对全库 764 门内置语料筛出 301 门受影响课程重跑，**296 门在线重切成功、5 门离线抛光兜底**；清洗后全库 **`durMs` 不一致 = 0、词挤压扎堆（间隔 <12ms 占比 ≥40%）= 0、句间重叠 = 0**。实测原问题课程 `XOZBrmODt6c` 首节末尾 0.84s / 14 词碎片恢复为 3～4 秒自然完整句，全课 `<1.2s` 且词数 ≥6 的异常句为 **0**。自定义导入课程与用户学习进度不受影响。

- **v1.8.0 构建与实测结论**：
  - `swift test --disable-sandbox` **81/81 PASS**（新增 `CoursePrefetchPlannerTests` 3 项）；服务端 Python 单测 `python3 -m unittest discover -s server -p 'test_*.py'` **19/19 OK**（含闭区间→全局半开区间无缝覆盖、相邻半开区间不串联合并、单词碎片合并、覆盖库重启恢复、LLM mock 端到端等）。
  - `./tools/build_app.sh` 构建并二次签名核验 `codesign --verify --deep --strict` 通过，`1.8.0 (17)`，`CFBundleExecutable=ShadowingTalk`，`SERVER_VERSION` 保持 `1.6.0`；DMG 挂载核验含 `ShadowingTalk.app` 与 `Applications -> /Applications` 软链接。
  - 最终包内二进制 `--selfcheck` **PASS**、`--mode-audit` **60/60 PASS**、`--ui-snapshot` **38 屏 38 个唯一哈希 PASS**（新增 `39_regenerate_material_sheet.png` 弹窗实拍，全部截图见 `docs/screenshots-v1.8/`）。测试日志见 `docs/test-artifacts/*v1.8.0*` 与 `live_llm_regen_v1.8.0.log`。
  - 实装 `/Applications/ShadowingTalk.app` 实测：内嵌引擎 4 秒就绪（766 门含用户 2 门自定义导入课完整继承，用户 `progress.json` SHA-256 前后完全一致）；服务端预取任务把 B 站课程音频 2.0 MB 落地磁盘并补齐中文 33/33；本地 Ollama `qwen3:8b` + `hy-mt2` 真实重生成跑通「LLM 语义断句 + 中文翻译 + AI 精讲卡」全链路（47 句、`shortBelow1_15s=0`、无单词碎片、`durMs` 不一致 0、精讲卡 8 张），覆盖库重启后自动恢复，测试后已清理恢复预置原版语料。
  - 产物：`ShadowingTalk-v1.8.0-macOS-arm64.zip` **65,933,936 B**（SHA-256 `38da3cc4108c1146cc203e9c6b12eca028bbdc0f5998b2aaa3dcde8eec31a5c2`）、`ShadowingTalk-v1.8.0-macOS-arm64.dmg` **70,927,402 B**（SHA-256 `0f4aa52f8ec08e6f4335a201e9fee3ef1e35979d4897556bd34d5992c547defc`）。

## v1.7.0：品牌焕新 ShadowingTalk、全新 App 图标、包名优化与 README/截图全量更新

1. **品牌名称与软件包命名统一升级**
   - 窗口标题、`CFBundleName` / `CFBundleDisplayName`、关于菜单与关于面板、设置页底部关于卡、导出文件默认名统一改为 **ShadowingTalk**（首页标题旁保留「鹦鹉跟读」中文胶囊副标）。
   - 软件包名由 `ParrotShadowingMac.app` 改为 **`ShadowingTalk.app`**，可执行文件改为 **`Contents/MacOS/ShadowingTalk`**；发布安装包改为 **`ShadowingTalk-v1.7.0-macOS-arm64.{zip,dmg}`**，DMG 卷名改为 `ShadowingTalk`（内含 `ShadowingTalk.app` 与 `/Applications` 快捷链接）。SwiftPM `Package.swift` 包名同步改为 `ShadowingTalk`。
2. **全新应用图标与 App 内 Logo 统一替换**
   - 新图标由 AI 生成原稿（翡翠绿到深青渐变背景、现代几何绿鹦鹉侧脸配暖橙鸟喙、右侧白色语音气泡与声波弧线，呼应 Shadowing + Talk）后按 macOS 标准绘制规范裁切：`1024×1024` 画布、居中 `824×824` 圆角矩形（22.4% 圆角）与柔和投影，通过 `iconutil` 生成全套 10 尺寸 `.iconset` 与 `AppIcon.icns`。
   - App 内新增 `BrandLogoView`（读取与安装包同源的 `BrandLogo.png`），替换左侧栏左上角品牌头、**首页顶部大图标品牌区**（62pt 新图标 + `ShadowingTalk` 大标题）、设置页底部关于卡；程序坞图标、Finder 图标、关于面板图标同步使用新 `AppIcon.icns`。
   - 顺带修复启动时窗口 resize 导致首页 `ScrollView` 初始向下偏移、把品牌头推入工具栏下方的视觉问题（加 `ScrollViewReader` 顶部锚点 `homeBrandTop` 在出现时静默归位）。
3. **数据与配置零丢失兼容**
   - `CFBundleIdentifier` 保持 `com.fubao.shadow.mac`，`UserDefaults` 偏好（如 `shadow.learningTrack = ls100`）原样继承；学习数据与本地引擎目录继续使用 `~/Library/Application Support/ParrotShadowing`，无需搬移缓存或重新配置 SOE 密钥。

- **v1.7.0 构建与实测结论**：
  - `swift test --disable-sandbox` **78/78 PASS**；`./tools/build_app.sh` 退出码 **0**，正式包 `codesign --verify --deep --strict` 通过，`1.7.0 (16)`，`CFBundleExecutable=ShadowingTalk`，`SERVER_VERSION` 保持 `1.6.0`。
  - 最终包内二进制 `--selfcheck` **PASS**、`--mode-audit` **60/60 PASS**、`--ui-snapshot` **37 屏 37 个唯一哈希 PASS**（`docs/screenshots-v1.8/` 37 张全新品牌截图，已目检首页品牌头、侧栏与设置页底部 Logo 卡）。测试日志见 `docs/test-artifacts/*_v1.7.0.log` 与 `sha256_v1.7.0.txt`。
  - 产物：`ShadowingTalk-v1.7.0-macOS-arm64.zip` **65,626,397 B**（SHA-256 `178b68dc7289196cd2e1bf868b342c41914d8f14365a6e7f0c985bc5465a37ae`）、`ShadowingTalk-v1.7.0-macOS-arm64.dmg` **70,577,573 B**（SHA-256 `896afed05fdff2dd9beef34a13d53a27a9ccf0663c839d4a2a8832a03ac39360`）。
  - 实装 `/Applications/ShadowingTalk.app` 启动验证：引擎 4 秒就绪、`videosReady=766`、偏好 `ls100` 不变，旧 `ParrotShadowingMac.app` 已备份至废纸篓，DMG 挂载内 `ShadowingTalk.app` 与 `/Applications` 软链接及签名均核验通过。

## v1.6.7：课程收藏、「我在学」章节标记、最近学习标识与首页三档优先排序

- **v1.6.7 构建与实测结论**：
  - `swift test --disable-sandbox` **78/78 PASS**（新增 `CourseLibraryTests` 4 项）；`python3 server/test_v16_pipeline.py` **10/10 OK**。
  - 最终包内二进制 `--selfcheck` PASS、`--mode-audit` **60/60** PASS、`--ui-snapshot` **37 屏 37 个唯一哈希 PASS**（新增第 38 屏首页书架与三档排序实拍、第 37 屏带收藏与第 4 节「正在学」标记实拍，均已目检；首页三档排序实测序列 `[0, 0, 1, 1, 1, 2, 2, 2]`）。
  - 产物：`ParrotShadowingMac-v1.6.7-macOS-arm64.zip` **64,298,997 B**（SHA-256 `56c4d6b8edccbdab629eea9247adb78263030c7532047e00469481868e92055e`）、`ParrotShadowingMac-v1.6.7-macOS-arm64.dmg` **69,188,897 B**（SHA-256 `f2fbd61bd70df7120537f65949f611158447e7127a231d1c71c7e01b0dec1304`）；`codesign --verify --deep --strict` 通过，`1.6.7 (15)`，`SERVER_VERSION` 保持 `1.6.0`。

1. **三层学习状态模型（`ShadowCore/CourseLibrary.swift`，独立持久化 `course_library.json`）**
   - **收藏 ★**：`favorite` + `favoriteAt`。点击课程卡右上角星标、详情页「收藏课程」、练习页顶栏星标或卡片右键菜单即可收藏/取消收藏。
   - **「正在学」章节标记**：`markedSection`（精确到某门课的第几节）+ `markedAt`。在课程详情小节卡片点「标记在学」、详情页右上「标记正在学」、练习页顶栏「标记在学」或右键菜单均可设置；重复点击同一节取消标记。手动标记不会被实际播放位置覆盖。
   - **「最近学习」自动记录**：`lastStudiedAt / lastStudiedSec / lastStudiedSentence`，挂在 `AppState.saveLastSession` 上（进入练习、切句、切节自动记录，15 秒节流写盘）；首次升级时从原 `progress.json` 的 `last` 与文件修改时间自动迁移。
2. **首页优先排序与「我的学习书架」**
   - 首页下方课程列表严格按 **我在学（手动标记了章节的课，按最近活跃倒序）→ 我收藏（按最近收藏/学习倒序）→ 其他（保持原目录顺序）** 三档排序，展示前 12 门可播课程。
   - 三张主卡下方新增 **「我的学习书架」**：`在学 & 收藏`（聚合去重）/ `正在学` / `我的收藏` / `最近学习` 四个页签，方便直接浏览最近学习过的课程并一键点 ☆ 收藏。
3. **课程卡、详情页、语料册、练习页标识与操作**
   - 课程卡：显示绿色实底 `正在学 P X` + `最近时间 · 学到 P X`（绿边框），或橙色 `最近学习` + 时间与学到的小节；仅收藏的课带金色描边与黄色实心星；右键菜单支持一键收藏、标记/取消正在学、直接练「正在学」小节（断点续句）。
   - 课程详情页：右上显示收藏按钮、`正在学 P X` 状态与「最近学习：时间 · 学到第 X 节」；主按钮优先跳到被标记的小节；被标记小节卡片带绿框与「正在学这节」标识，最近学到的小节带橙色「最近学到这节」标识；被标记小节若返回目录页，`继续` 主按钮与 `开始` 逻辑均对齐该节。
   - 语料册（学习页）：新增 `全部课程 / 正在学 / 我的收藏 / 最近学习` 分段筛选，排序下拉默认改为 `在学 → 收藏优先`，另加 `最近学习优先` 排序选项。
   - 练习页：顶栏课程名旁直接放星标收藏与本节「标记在学 / 正在学这节」切换；「全部小节」弹窗标出「正在学标记」。
4. **测试**：新增 `CourseLibraryTests` 4 项单测（收藏与标记独立、三档排序与 Tier 2 稳定性、手动标记不被覆盖、Codable 持久化与时间标签），全量 Swift **78/78** 通过；`--ui-snapshot` 第 37 屏验证详情页收藏+第 4 节标记，新增第 38 屏验证首页书架与三档排序序列。

## v1.6.6：长课全文逐句字幕补全 + 逐句精听完整目录页重做 + 中文缓存回填

1. **为什么之前只有上面 3 段有字幕？—— 它们其实都有字幕，是被「预览截断」剥掉了正文**
   - 根因：历史预置语料 `data/youtube_corpus.json` 用 `F.build_video(..., max_preview_sections=3)` 生成，31 门超过约 3 分钟的长课只把前 3 节的句子正文放进 `sections`，第 4 节起明明每节有 5–6 句带词级时间轴的字幕，却被剥掉 `sentences` 塞进 `restSections`，客户端因此误标为「无逐句字幕区间 / 纯音乐区间」。全库共 464 个这样的「伪无字幕区间」。
   - 修复：新增 `tools/expand_full_sections.py`，对全部 31 门长课重新拉取 YouTube 官方人工 CC + ASR 词级时间轴，用同一套 `F.build_video` 切句算法生成自然整句小节（每节约 5–6 句），`restSections` 全部清零；同时把 `fetch_youtube_corpus.py` / `app.py` / `sync_parroto_corpus.py` 默认 `max_preview_sections` 改为全量，避免以后再被截断。
   - 以截图课程 `8KkKuTCFvzI`（TED《What Makes a Good Life?》）为例：由「3 节带字幕 + 19 节无字幕」变为 **20 个自然小节、121 句全文带词级时间轴字幕**，从开场 `0:13` 覆盖到最后一句总结 `12:38`。
2. **全课中文字幕预翻译 + 磁盘缓存回填（重启引擎不丢中文）**
   - 用本机 Ollama `hy-mt2:latest` 预翻译这 31 门补全长课的中文字幕并随语料分发；同时新增 `zh_translate.apply_cached_zh`，在 `/api/video/<id>`、`/api/local/zh_status`、`/api/local/translate_zh` 返回前自动把磁盘 `zh_cache.json` 已有译文回填到 `s['zh']`（只填空不覆盖），100LS 第2遍「中文字幕就绪闸门」与详情页中文进度即时可见，不再重启后归零。
3. **逐句精听完整目录页（CourseDetailView）全面重做**
   - 前 3 节与其余小节改为**完全统一的卡片**：`P序号` 徽章、时间段、句数/语速/时长、难度或 100LS 阶段进度、首句英文（2 行）+ 中文预览（1 行）、连读提示计数与「练本节 / 七步跟读」主按钮；另提供「区间循环」副按钮（以自由精听打开本节并保留全部句子字幕）。
   - 新增**全文进度卡**（自绘进度轨道、`已练 X/N 节`、总句数、中文已就绪句数）、`继续第 K 节` / `从第 1 节开始` 快捷入口、**搜索框**（支持节号 `12`/`P12`/`第 12 节`、时间点 `2:06`、英文原句或中文译文）与**全部 / 未练 / 已练筛选胶囊**；逻辑抽入 `ShadowCore/CourseDirectory` 并有单元测试覆盖。
   - 详情页刷新不再闪整页 loading；`openCourse` 改为强制拉取最新全文（旧逻辑命中 `courseCache` 内存缓存会导致翻译/重校完成后页面仍显示旧字幕），「区间循环」与 `startSegmentOnly` 不再把有字幕小节的句子清空。
   - 仅当数据源真的存在无句子正文的区间时才在底部单独显示「区间泛听工具」。


- **v1.6.6 构建与实测结论**：
  - `swift test --disable-sandbox` **74/74 PASS**（新增 `CourseDirectoryTests` 2 项：节号/时间点/中英文搜索、完成度筛选与词级字幕完整性判定）；`python3 server/test_v16_pipeline.py` **10/10 OK**（新增 `apply_cached_zh` 幂等回填测试与全量语料 `restSections=0` / 31 门全文词级字幕完整性测试）。
  - 最终包内二进制 `--selfcheck` PASS、`--mode-audit` **60/60** PASS、`--ui-snapshot` **36 屏 36 个唯一哈希 PASS**（新增第 37 屏 TED 长课 100LS 模式全文目录实拍，已目检）。截图见 `docs/screenshots-v1.6/`，测试日志见 `docs/test-artifacts/*_v1.6.6.log`。
  - 产物：`ParrotShadowingMac-v1.6.6-macOS-arm64.zip` **64,197,420 B**（SHA-256 `7f5aa47983c338850ae4a4b52f888cad2bdc053261570531925077a88bdde517`）、`ParrotShadowingMac-v1.6.6-macOS-arm64.dmg` **69,072,464 B**（SHA-256 `bbbac36ee603c7619642ad070a73cd7a648359c76e72e31f554636934f3eed8b`）；`codesign --verify --deep --strict` 通过，`1.6.6 (14)`，`SERVER_VERSION` 保持 `1.6.0`。

## v1.6.5：原视频画面就绪再播（不抢跑）+ 底部中央按钮改回播放/暂停图标

1. **正在准备原视频画面时不再先放声音**
   - 根因：`startPractice` 在视频视图挂载前就调用了 `session.onEnter()`，音频流一就绪就自动起播；同时 `VideoSyncController` 在 `replaceCurrentItem` 后未等 `AVPlayerItem` 进入 `readyToPlay` 和首帧上屏就提前标 `.ready`。
   - 真就绪标准：`VideoSyncController` 现在必须等到 `AVPlayerItem.status == .readyToPlay`、精确 `seek` 完成且 `AVPlayerLayer.isReadyForDisplay` 首帧可渲染后才标 `.ready`（设 20s 流超时与 3s 首帧保护兜底）。
   - 会话级画面就绪闸门：新增 `ModePolicy.shouldHoldForOriginalVideo` 与 `PracticeSession` 的 `originalVideoExpected/originalVideoReady/waitingForOriginalVideo` 状态机。覆盖进页自动起播（`ensureStreamAndStart` 延迟动作闭包）、七步 `playRange`/`resumePausedLap`、自由精听 `playFreeCurrent`/`toggleFreePlay`、区间 `startSegmentLap`、100LS `playLS100Range`/`playLS100ListenPass`、AB 循环与右侧 `tapQueuePlay`。若音频在画面组件挂载前抢先响起，闸门激活时立即收住并登记自动续播动作；画面出来后自动恢复播放（仅一次）。
   - 用户控制与异常回退：画面加载态占位页与底部控制区常驻提示条均显示「画面出来后自动播放，不会先响声音」，并提供「不等画面，先听声音」（本次会话放行，画面稍后出来会自动 seek 对齐音频时钟）和「取消等待」按钮；用户主动暂停/切步/切阶段/退页会取消挂起，绝不后台偷播。原视频下载失败时自动回退为纯音频跟读（与失败提示承诺一致），不会无限卡死。画面加载占位转圈图标补上了真实旋转动画。
2. **底部控制条中央白圆钮改为播放/暂停**
   - 「上一句」和「下一句」中间的圆钮原为重听图标 `arrow.counterclockwise`，现改为 `ModePolicy.transportCenterIcon(isPlaying:)`（播放/缓冲起播中显示 `pause.fill`、其余显示 `play.fill`），点击切换暂停/播放（与空格键一致）；重听功能保留 `R` 快捷键与右侧「重播本句」按钮。

## v1.6.4：字幕就绪再播 + 短句尾界二次根治 + 逐词词下中文与连读彩色标注 + 三块精讲

本轮针对用户提出的 7 项体验问题逐一落地：

1. **100LS 第2遍中文字幕未准备好时视频/声音不再抢跑**：
   - 根因：进入第2遍立即调异步翻译并 `playLS100Range()` 起播；后端整课按 20 句一批翻译且首批不落盘，字幕未齐就先放原片。
   - 前端闸门 `ModePolicy.shouldHoldForZhSubtitles` 与 `PracticeSession` 等待态（`beginZhWaitForCurrentSection` / `cancelZhWait` / `tryAutoStartAfterZhMerge`）：本节中文未齐时主动 `player.pause()`、视频同步器保持暂停、字幕卡切换为「中文字幕准备中 x/y 句」状态卡（含进度、错误提示、「重试翻译」「不等字幕直接播放」显式放行按钮）；本节中文全部合并落库后自动结束等待并开始第2遍播放；主动暂停/切阶段/停止播放均取消挂起待播，绝不后台偷播。
   - 后端 `server/zh_translate.py`：支持 `priorityTexts`（当前小节句子），优先小节专属成批（10 句/批、首批即落盘并写入 `s['zh']`）、任务运行中收到新优先小节动态插队到下一批最前；未检测到 Ollama 或翻译后仍缺句时如实写入 `error`（不再吞异常显示假「0/N 已就绪」）。
2. **短句尾部仍多一个单词二次根治**：
   - 波谷精修 `SentenceBoundaryRefiner.refine` 新增末词提示 `lastWordStartMs` / `lastWordText`，按末词字母数估算时长（`clamp(字母数×62+70, 150, 460)ms`）夹紧搜索上限 `lastEndEst + 120ms`，评分基准收紧到 `min(safeB, lastEndEst+40)` 并加大晚切惩罚（1.5 倍 + 超界罚分），不再把下一句首词整个吞进本句。
   - `IntervalModel.tightSentenceRange` 在带词级时间戳时也按末词估算收紧；`loopSentenceAB` 与 `toggleABLoop` 单句分支统一改走 `tightRange`（原先单句 AB 直接用裸 `s.endMs` 循环导致多词）；`SentenceClipBuilder` 磁盘缓存键升级 **`sbv5`**（含末词起点与文本），旧的错误 `sbv4` 缓存自动失效。
   - 后台整课音频缓存下载完成时不再 `releaseAll(); startStep()` 粗暴打断当前播放/阶段状态。
   - 修复 `startABLoop` 被前一段「单句精剪短 WAV」的 `player.durationSec` 错误夹紧多句循环终点的问题（`durBound` 改用时间线长度下界）。
3. **右侧「词义参考」样式升级**：由一串浅灰 `·` 分隔小字改为带左侧翡翠绿竖条的浅色小卡片，标题「词义参考 · 意群/核心词」，内部用「英文短语/单词 + 中文短释义」上下配对的小白块流式排列，一目了然。
4. **第4步片段循环：英文单词正下方直接跟中文短释义**：新建 `LiaisonSubtitleView`（`FlowLayout` 排布词块 `VStack`：英文在上、青绿中文短释义直接在正下方），替换旧 `.gloss` 横排右侧中文与 `prefix(18)` 截断；第4步 `.english` 默认开启词下中文（`shadow.segmentDrillGlossOn`），底部字幕胶囊与卡片底部小开关均可一键切换「词下中文对照 / 纯英文 / 词下释义」，保持第4步 `subMode == .english` 理论约定不变。右栏 `.gloss` 与 `.english` 也统一接入该组件。
5. **「下一阶段」按钮醒目化**：顶部改为大号实心翡翠绿 3D 立体按钮并标明下一站名称（如 `下一阶段：英文字幕 ›`）；当本阶段一轮完成（`lsPhase == .done`）或第4步当前句循环遍数达标时，额外弹出亮绿色完成横幅 CTA「本阶段已完成一轮！→ 进入下一阶段：XXX」。
6. **参考配图加入连读颜色与说明（字幕 + 精讲双覆盖）**：`SubtitleCoach.analyze` 综合语料自带 `changes` 音变标签与离线规则（哑 e 辅音尾判定、`t/d/s/z + you` 同化变音、词内闪音 t、词尾 p/b/t/d/k/g 后接辅音的不完全爆破、非虚词且长度 ≥4 的核心词、意群）：
   - **绿色加浪线** = 辅音+元音连读；**紫色线** = 连读变音/同化/闪音；**红色尾字母** = 不完全爆破（如 `and prey` 的 `d` 只做口型不发音，保留标点原色）；**绿色词字** = 核心重读词；**青绿小字** = 词下中文短释义；**浅灰细线** = 意群。
   - 字幕卡底部与连读精讲内均内置可视化图例与开关（`shadow.liaisonMarksOn`），鼠标悬停每个标注词可查看具体连读提示。
7. **右侧精讲拆分为三块（保留 AI 三卡入口）**：`InlineLessonPanel` 重组为 `重点单词` / `整句语法` / `连读精讲` 三个本地即时离线页签（无需等 AI）+ 第 4 个 `AI 三卡` 页签（继续沿用原场景/表达/用法三卡生成、`lessonStore` 缓存、快捷键 P）：
   - `重点单词`：词库音标、词性、考试标签（CET/IELTS 等）、核心释义、弱读、词根/拼读分块/词形变化 chips、同课真实例句与朗读按钮、点「词卡 ›」打开完整词卡；极短虚词句也有兜底词不空窗。
   - `整句语法`：优先展示整句中文译文（无中文时明确标注「词义参考（非整句译文）」）、意群切分配对块、语法结构与句式要点逐条卡片。
   - `连读精讲`：大字逐词中文 + 连读颜色标注原句（一键听原声模仿）、颜色与符号说明卡、本句逐处连读点拆解（怎么读提示 + 发音要领 + 弱读补充）。

## v1.6.3：左侧课程播放自动驱动右侧「逐句精听」跨句切换与高亮

用户反馈「左边的课程在播放，但是右侧逐句精听没有跟着进行对应的切换，需要根据内容播放自动切换当前对应的右侧单句」。代码排查定位到 4 个根因并全部修复：

1. **右栏只盯学习游标 `P.s`，与区间/连续播放时钟脱节**：100LS 第 1/2/5 遍整节播放时只更新 `rangeDisplayIdx` 给中间字幕小卡用，右栏 `sentenceQueueCard` 的 `isCur` 仍写死 `session.P.s == idx`，所以声音往后走了几十句，右侧绿框永远停在第 1 句。
   - 修复：右栏当前句统一改用 `session.displaySentenceIndex`（跟播时取 `rangeDisplayIdx`，单句练习时即 `P.s`），高亮绿框/绿底序号、按钮状态、实时进度条与词级高亮全部跟随声音所在句；右侧「完整」全文页签 `FullTranscriptPanel` 与左上视频徽章同步跟随。
2. **滚动回调里写死「播放中不滚动」**：原 `.onChange(of: session.P.s)` 只在 `mode == .freeListen || !player.isPlaying` 时滚动，100LS/七步播放中即使 `P.s` 变了也不滚。
   - 修复：改为监听 `session.displaySentenceIndex`，变化时平滑居中滚动（`anchor: .center`）；「定位当前」「重听本句」与卡片词卡上下文 `sentIdx` 也统一使用 `displaySentenceIndex`。
3. **多句区间/进度条连续播放没开跟播时钟**：多句 AB 循环、拖动进度条后从定位点连续播放（`scrubTimeline` 原实现一路播到小节末尾却不更新任何句下标）、`,`/`.` 跨句快进快退后，右栏和中字幕卡都卡在旧句。
   - 修复：`startABLoop`、`scrubTimeline`、`fineSeek` 在播放态统一开启主时钟跟随（0.12s 采样，二分查找 `ModePolicy.sentenceIndex` 补偿 `subtitleDelayMs`、句间停顿保持上一句、距下一句 80ms 内提前切换）；`stopABLoop`/`clearABRange`/`exitLoopAtStart` 同步清理跟播避免残留。
4. **跟播中暂停/点卡片反馈不一致与暂停拖动偷播竞态**：
   - 自由精听跟播中暂停或自然播完时把 `P.s` 落定到当前跟播句（`stopRangeFollow(commitPosition: true)`），不再弹回起点句；100LS 整节跟播保持原书学习位置 `P.s` 与隐藏字幕不被篡改（卡片只按当前字幕阶段显隐，绝不因高亮泄露英文）。
   - 跟播行按钮文案明确为实心绿 **「暂停跟播」**，卡内横幅显示 **「跟播中 · 当前第 X 句」**；点击正在跟播的这张卡片直接暂停跟播（原先判断 `P.s == idx` 会误重播单句）。
   - 顺带根治底层竞态：`SegmentPlayer.prepareAndPlay` 新增 `autoplay` 参数。原先暂停态拖动进度条/快退快进先异步 `prepareAndPlay` 再立即 `player.pause()`，但 `seek` 完成回调里仍会强行 `play()` 导致偷播；现在 `autoplay: false` 在 seek 完成后显式保持暂停。

## v1.6.2：学习模式切换全链路审计与 16 项跨模式交互缺陷根治

本轮对用户未点名的「学习模式切换与模式内子功能」做专项代码审计 + 双层自动化复现（先跑出红灯再修复）：纯逻辑 XCTest 先暴露 **15 处断言失败**，App 会话级集成审计先暴露 **14/17 项失败**，修复后全部转绿，并扩充到 **38 项模式集成断言**。

### 1. 全局轨道切换（七步跟读 ↔ 100LS）
- **切换不再把练习页变空白**：原 `AppState.setLearningTrack` 直接 `stopAll()` 并把 `activePractice` 置 `nil`，用户在首页/怎么学切完模式后点「跟读工作台」只能看到「还没有进行中的跟读练习」。现改为**在当前课程、同一小节、同一句位置重建新轨道会话**（`autoplayOnEnter = false` 静音待命不自动外放，字幕/步骤就位后提示按空格开始）；偏好同值但会话残留 `freeListen` 等不一致模式时也会自愈重建；无字幕区间泛听会话仍保持区间工具属性。
- **「继续上次学习」完整恢复现场**：`PracticeSession` 新增 `resumeStep` 参数并恢复对应步骤的字幕开关 `cc`/`subMode`；`LastSession.isRest` 不再被硬编码为 `false`，`ModePolicy.findLastSection` 支持区间小节查找与回退，区间恢复不再跳错到正课第 1 节；`resumeLast` 传回 `last.step` 不再永远退回第 1 步盲听。
- **退出练习到列表不留僵尸会话**：顶栏返回与小结弹窗「回小节列表」统一走 `AppState.exitPracticeToShelf()`，清空 `activePractice`，避免侧栏重新点进 `focusTimer` 已销毁的残留会话。

### 2. 区间自由精听与七步/100LS 模式互斥根治
- **区间泛听切回普通小节不再卡在 `freeListen`**：原 `switchToSection` 传 `mode: mode`，从区间精听/区间泛听切到普通字幕小节后顶栏徽章写「100LS」，会话实际却是自由精听。现由 `ModePolicy.targetSectionMode` 统一计算：无字幕小节固定 `freeListen`，从 `freeListen` 进入带字幕小节回到 `app.learningTrack.practiceMode`。
- **顶栏徽章与区间文案如实反映会话**：顶栏空间标题与胶囊徽章按 `session.mode` 显示（区间自由精听显示「区间自由精听」不再顶着「100LS」字样）；无字幕区间主按钮改为「播放本区间 / 暂停区间 / 继续区间」不再写「本句」；七步下右侧卡片点单句试听的状态前缀改为「七步 · 单句试听」而不是「自由精听」。
- **键盘 `,` / `.` 口径一致**：快捷键路由与 `fineSeek` 统一用 `ModePolicy.fineSeekAllowed`（自由精听或 AB 循环可用，七步不吞键）；暂停态下执行 `,`/`.` 快进快退保持暂停不擅自起播；循环区间内的 seek 与 `fineSeek` 回调加 `epoch` 守卫。

### 3. 录音与跟读状态机不再污染步骤或后台偷录
- **录音不再强制跳到第 7 步**：原 `PracticeState.beginRecording()` 无条件 `step = 6; cc = true; repeatCount = 0`，七步在盲听/小声跟读时点卡片录音出分后被永久留在第 7 步（前 6 步显示 ✓，空格反复触发录音），且 `P.cc` 与 `subMode` 脱节。现录音只置录音状态，完整保留当前步骤、遍数与字幕；出分后按七步 `Steps.CC[step]` 或 100LS 阶段策略恢复字幕。
- **100LS 切阶段 / 七步 `startStep` 兜底结算录音**：录音中切换 100LS 阶段原先只写 `P.recording = false` 而**不停止麦克风**，导致后台继续录满 30 秒且不出分；现先 `finishRecordingAndScore()` 结算原阶段成绩再切阶段。
- **S 键/麦克风按钮异步权限竞态与连按叠播修复**：麦克风权限异步返回前若已切模式、切小节、切句、暂停或离开页面，`micRequestToken` + `epoch` + 位置联合守卫直接作废回调，绝不后台发声或偷开麦克风；`shadowPending` 待录期间再按 `S` 直接跳过原声开录；进入跟读自动停掉 AB 循环避免不结束；`pausePlayback` 取消待录标记 `shadowPending`。
- **离开练习页完整挂起后台活动**：`suspendAudioOnBackground()` 重写——取消 `scheduleTask`（防 420ms/850ms 遍间间隙定时器在别的页面自动响起）、停 `lsSpeakTimer` 并退出 `.speak` 倒计时（防后台偷计遍并自动播原声）、停辅助试听、暂停或准备中的主播放器，录音中切走页面立即结算出分（配合 30s 自停兜底不再卡 `P.recording`）。

### 4. 播放/试听与 100LS 原书五阶段纯粹性
- **辅助试听纳入暂停与切阶段生命周期**：新增 `stopAuxiliaryPlayback()`（停 `urlPreview` 标准原声试听与 `preview` 录音回放，并递增 `previewToken` 作废未完成的异步精剪回调）。修复试听原声期间按空格/暂停/切阶段试听见不到停、或异步 WAV 刚剪完突然自动播出来的问题。
- **100LS 整节区间播放字幕跟随声音**：新增 `rangeDisplayIdx` 与 `startRangeFollow()`（0.15s 时钟采样按绝对毫秒匹配当前句），第 1/2/5 遍播整节时中文字幕卡与顶部句位标签跟随正在播的句子（第 2 遍不再整节声音在往后走、字幕卡停在原句不动），暂停/切句/切阶段/单句播放自动退出区间跟随。
- **100LS 字幕纯净策略统一收口**：`ModePolicy.ls100Subtitle` 统一 `onLS100SentenceChanged`、`selectQueueSentence`、录音结算的字幕规则——第 1 遍盲听和第 5 步盲跟切句一律收回隐藏（修复第 1 遍按 `C` 临时亮英文后切下一句英文不收的问题）；开 AB 标记时 `←/→` 切句也走 LS100 分支，同步更新 `ls100Progress.sentenceIndex`。
- **100LS 整节听读阶段禁自由循环抢占**：第 1 遍、第 2 遍中文、第 5 步盲跟（`ModePolicy.ls100AllowsLoopTools == false`）禁止单句循环、AB 循环、`[` `]` 打点和区间选句循环（菜单/快捷键/确认弹层全部收口并弹 toast 说明请到第 3/4 步使用）；第 3、4 步正常使用。切换 100LS 阶段时清理 `isSelectingLoopRange`（修复选区间中途切阶段后点「播放本句」变成选点）与难点勾选按步骤初始化（`hardCheckedForStep` 只在跨难点步骤时重算，同一步骤手动勾选不被覆盖）。
- **键盘监听防误触**：系统模态框（如导出 `NSSavePanel`）或任意 AppKit sheet（如课程目录弹窗）可见时不再触发底层播放/切句快捷键。

## v1.6.1：100LS 右侧单句按钮即时反馈与播放/录音逻辑根治

### 1. 根治「点播放没效果」「录音只变颜色、状态混乱」
- **点播放不播的根因**：原单句 ▶ 调 `jumpToSentence`，100LS 下暂停态只改 `lapLabel` 提示按空格（盲听/百遍阶段甚至不播），且 `playLS100Range` 播的是整节起点而非该句；首次切句需异步精剪 WAV，准备期 `isPlaying=false` 导致按钮零反馈；`player.loadError` 从未在 UI 展示。
- **新播放闭环**：新增 `PracticeSession.tapQueuePlay(_:)`——直接对该句触发播放/精剪；准备期按钮立即变为转圈 + 「正在准备音频…」，起播后变为实心绿「暂停本句」（再点立即暂停/取消准备，进度条实时前进）；跟读窗口显示「重听本句」、暂停显示「重播本句」。音频加载失败在卡片内直接显示红条与「重新取流」按钮。
- **新录音闭环**：新增 `tapQueueRecord(_:)`——不走 `jumpToSentence`（避免触发自动播放与权限异步竞争），干净停播放后直接开录并绑定 `recordingSentenceIdx`。录音中该行按钮变为实心红「结束并评分 X.Xs」，卡片内嵌实时电平柱横幅（30s 自动停录也会自动走评分结算，不再卡死录音态）；点另一行「换录这句」会先结算当前录音再在目标句开录；结果锁定在被录的那张卡片内，不因中途切句记错句子。

### 2. 每个按钮都有「图标 + 明确文字 + 原位状态回执」
- **主按钮大胶囊**：`播放本句 / 正在准备音频… / 暂停本句 / 重听本句 / 重播本句` 与 `录音评分 / 开启麦克风中… / 换录这句 / 结束并评分 X.Xs`，按下统一带 `FeedbackButtonStyle` 缩放按压回弹。
- **次级功能全部改文字胶囊**：词下释义、收藏（`已收藏 / 已收藏 ✓`）、循环本句（`循环本句 / 循环中 · 点击停`）、AI 深解、复习（顶部可点徽章 `复习中 · 点取消`）、更多菜单 `···`；点击后立刻弹出**卡片内部**彩色回执条（`CardActionNotice`，带图标/色调/序号，4–10 秒自动消失），不再只改一个小图标颜色。
- **本句成绩内联在卡片底部**：本地五维最佳分与 SOE 分数直接嵌在对应句子卡片里，附 `听标准原声 / 停止原声`（URL 预览试听原声）、`听我的录音 / 停止回放`（回听刚录的 WAV，实时监听 `playingPath` 刷新）、`波形与逐词` 按钮。
- **字幕纯净保护补强**：修复 `译` 按钮与 `beginLoopSelection()` 在盲听/中文阶段误把字幕切回英文而泄露原文的问题；卡片支持单击选中高亮、双击直接播放本句。

## v1.6.0：字幕源与切句根治 + 首页唯一学习模式 + 100LS 原书五阶段 + AI 深解 + 腾讯云 SOE 评分 + 独立视觉色板

### 1. 修复：句尾多词、自定义字幕错位与字幕来源单一
- **YouTube 字幕优先且防机翻污染**：新增 `server/yt_subtitles.py`（`youtube-transcript-api==1.2.6` 人工 CC 轨道优先，json3 词级 `tOffsetMs` 时间戳；严格区分原语言轨道与 `tlang` 机翻轨道，绕开机翻限流），与 yt-dlp 字幕轨互补；本机回环请求绕过代理，抓取 YouTube 走设置页/系统代理。
- **词级对齐 + 局部 NW 校准 + SBD/DP 整句细分**：`server/subtitle_pipeline.py` 清洗说话人前缀（`>>` / `JEFF POSNICK:` / `Transcriber:`），用局部窗口 Needleman–Wunsch 把字幕句与口播词流对齐，再按 SBD + 动态规划细分整句且不丢短感叹句。
- **句尾硬夹根治 100LS 多词**：客户端 `SentenceBoundaryRefiner` 声学波谷切点强制 `cutB <= nextStart - 35ms`，`PracticeSession.nextSentenceStartMs` 跨小节查全部句子，`SentenceClipBuilder` 缓存升级至 **`sbv4`**，杜绝把下一句开头单词切进本句。实测生产环境自定义课相邻句重叠对数为 **0**。
- **无字幕 / 字幕错位走本机模型**：新增 `server/whisper_local.py` + `whisper_worker.py`，在隔离运行目录安装 `faster-whisper==1.2.1` + `av==15.1.0`（避开 PyAV 19/14 ABI 与 Python 3.12 轮子兼容坑），优先复用 HuggingFace 缓存的 `faster-whisper-medium`（无缓存首次自动拉取模型权重），词级时间戳重建字幕。
- **老课自动升级 + 手动重校**：引擎启动后台线程 `_post_start_local_enhance` 自动把 `captionVersion != 2` 的历史自定义课按新管线重校（不重下音频）；课程详情页新增「重新获取并重校字幕」与「生成/补全中文字幕」按钮，全部自定义课升级后写入 `captionVersion = 2`。

### 2. 学习模式只在首页右上角选择，全站唯一互斥
- `LearningTrack`（`.sevenStep` / `.ls100`，`ShadowCore/Workbench.swift`）持久化于 `shadow.learningTrack`；唯一选择器在 **首页右上角分段控件**。
- `AppState.setLearningTrack` 切换时停止并清空 `activePractice`，保证不会带着另一种模式的会话进入练习页。
- 课程详情页主按钮与每小节行只渲染当前模式的一种按钮；短语来源回听、精讲来源回听、`startPractice` 默认全部走 `learningTrack.practiceMode`。
- 练习页右上角只显示当前模式只读徽章（提示「如需更换请回首页右上角切换」），不再有七步 / 自由精听 / 100LS 三选一切换器。
- **AB 循环/选句区间/单句循环解耦为「播放工具」**：开启 AB 循环不再篡改学习模式，`[` `]` 设 A/B 在七步和 100LS 下也可用，`exitLoopAtStart` 退出循环不改变当前方法。

### 3. 字幕与学习理论严格对应 + 100LS 原书五阶段
- **七步字幕**：只给「英文原文 / 词下释义 / 隐藏字幕」（不给整句中文字幕，避免依赖母语），完整保留七步流程胶囊、1/2/1/3 遍数配方、快练 3 步、录音五维与波形对照。
- **100LS 原书五阶段**（依据张同完《我在100天内自学英文翻转人生》原书理论重构，`LS100Stage`）：
  1. **第1遍 · 无字幕盲听**（`.blindPass`，字幕 `.hidden`）：一口气完整看/听，不暂停不查词；
  2. **第2遍 · 中文字幕核对**（`.zhSubtitle`，字幕 `.chinese`）：**只显示中文、隐藏英文**（主字幕卡、右侧逐句列表、「完整」全文页同步只显中文，英文意群胶囊和「词下释义」入口同时隐藏）；中文由 `server/zh_translate.py` 调本机 Ollama 翻译模型（`hy-mt2`，`[i]` 标签批量格式 + 缺漏单句补翻）离线生成，进入该阶段自动触发并每 2.8s 轮询合并；
  3. **第3遍 · 英文字幕精学**（`.enSubtitle`，字幕 `.english`）：查词、词下释义、AI 深解；
  4. **第4步 · 片段听说循环**（`.segmentDrill`，字幕 `.english`）：单句/片段反复听说，每句目标 **1/3/5/10/30** 遍（`segmentTarget`），自动留白朗读窗、听说分计遍数，支持 0.6–1.5× 语速；
  5. **第5步 · 关字幕 97 遍盲跟**（`.blindHundred`，字幕 `.hidden`）：复诵剩余 **97** 遍凑满约 100LS（`overallHundredCount = min(100, 3 + blindPassCount)`），目标可切 50/97/100/200，支持「自动连播刷遍」与「核对一句」临时亮英文。
- 旧 `ls100.json` 存档自定义解码兼容（旧默认 `targetPasses == 100` 自动映射为 97，目标遍数限幅 10–300）。

### 4. AI 深解（语法 · 连读 · 吞音）与 DeepSeek / Ollama
- `ShadowCore/DeepAnalysis.swift` 固定输出三大板块：`① 语法结构`、`② 连读、弱读与失去爆破`、`③ 吞音与未发音词（字幕有，嘴里轻）`。未配置 LLM 时本地规则离线秒出（连读/弱读/失去爆破/缩略省音/不发音字母/-ed 尾音），要点序号自动统一重排 `①②③…` 不跳号。
- 配置 LLM 后通过 `/api/ai kind='deep'`（服务端超时 120s，客户端超时 170s）升级解析，`parseLLMDeep` 按三大标题分桶，缺项自动回退本地对应板块；网络/超时失败保留本地解析并提示。
- **设置页 LLM 预设**：`Ollama 本机`（`http://127.0.0.1:11434/v1` 免 Key，自动从 `/api/local/capabilities` 拉取本机已装模型下拉框并排除纯翻译模型）、`DeepSeek`（`https://api.deepseek.com/v1` 模型 `deepseek-chat`）、`自定义` OpenAI 兼容接口；进入设置页自动回填引擎真实生效配置与 Key 掩码，支持「测试连接」（`/api/local/llm_test`）。引擎启动时若未存配置会自动探测本机 Ollama 并选用已安装的对话模型（优先 `qwen2.5:14b`）。

### 5. 腾讯云口语评测（SOE-N）跟读评分
- `server/soe_client.py`：腾讯云 HMAC-SHA1 签名、`websocket-client` 流式 WebSocket（6400 字节分块，`rec_mode=0`，禁代理直连），音频用 `afconvert` 统一转 16kHz/16bit/单声道裸 PCM。
- 开启后练习页每次跟读录音结束自动请求 `/api/local/soe_evaluate`，在评分区展示腾讯云 SOE 总分圆环、**准确度 / 流利度 / 完整度**三条进度条、逐词色块（绿=匹配、橙=发音偏弱、红=漏读/错读、灰=多读杂音，点击单词听英文 TTS 示范）以及针对性练习建议；接口失败时保留本地五维评分并给出提示。
- 密钥安全：只存引擎私有目录 `soe_config.json`（权限 `0600`），`GET /api/local/soe_config` 只返回 `secretIdMask` / AppID 与状态掩码；`Info.plist` 麦克风用途说明已如实注明「开启腾讯云口语评测后，跟读录音会加密传输至腾讯云用于发音评测」。

### 6. 「怎么学」双模式大字介绍与视觉去参考化
- `GuideView` 重写为两个独立大字号章节（七步影子跟读法 26pt 标题 + 20pt 步骤题 + 16pt 正文；100LS 张同完原书五阶段同规格）并列完整介绍，高亮当前全站模式并提供直达选课按钮，另有字幕切句机制、AI 深解与 Ollama/DeepSeek 说明；去掉强调参考项目布局的文案（MIT 许可证文本仍完整保留在 `THIRD_PARTY_NOTICES`）。
- 独立视觉色板：主色由荧光草绿改为深翡翠青 `#167D6B`（深 `#0F5E50`、浅底 `#E6F4F1`），交互蓝改靛蓝 `#2B6CB0`，背景改雾灰米白 `#F3F5F4`，琥珀强调 `#D97706`；去掉玩具按钮底部 4pt 实色 3D 偏移边、侧栏 34pt 浮空大圆角与背景彩色圆泡，改为 14–20pt 连续圆角细边框轻投影。

## v1.5.0：自定义链接封面修复 + 原视频与可调马赛克 + 100LS 学习模式

### 1. 修复「自定义链接缺少封面」（含 B站防盗链与历史课程自动回填）
- **根因**：v1.4.0 导入自定义链接时把内部 ID `imp_xxx` 直接传给语料构造函数，封面被拼成 `https://i.ytimg.com/vi/imp_xxx/mqdefault.jpg`（必 404）；B站封面域名 `hdslb.com` 还有 Referer 防盗链，直接外链在客户端也常加载失败。
- **本机封面落盘与统一接口**：封面在导入收尾阶段（`_finalize`）由引擎下载到 `local_engine/covers/<vid>.jpg|.png|.webp`（按 JPEG/PNG/WebP 魔数识别，hdslb 自动携带 `Referer: https://www.bilibili.com`），对外 `thumbnail` 统一改为本机相对路径 `/api/cover/<vid>`（仅 `--local-mac` 开放，远程模式返回 403），支持正确图片 MIME；原始远程封面另存 `coverRemoteUrl` 仅作来源备份。
- **历史课程零操作自动补齐**：v1.5.0 引擎启动读取 `custom_courses.json` 时自动把旧 `thumbnail` 纠正为 `/api/cover/<vid>`，并后台线程 `_backfill_local_covers` 下载封面文件；B站封面优先走公开接口 `api.bilibili.com/x/web-interface/view?bvid=` 取高清原图，YouTube 用去 `imp_` 的真实 ID 取缩略图。若首次请求时回填尚未完成，`GET /api/cover/<vid>` 会同步触发一次封面补齐再返回，不会把空图缓存住。
- **客户端加载**：`AsyncThumb` 支持 `/api/cover/...` 相对路径（结合 `baseURL` 拼全），内置 `NSCache` 图片缓存，本机回环请求使用独立 `URLSession`（`connectionProxyDictionary = [:]`）绕过系统代理，任务 ID 用完整解析 URL（端口切换也能正确刷新）。

### 2. 练习页改为「原视频 + 字幕小方块 + 底部全量操作」三层布局，视频带可调高度马赛克
- **三层左栏**（右侧原「逐句精听 / 完整 / 精讲」面板完整保留）：
  1. **上方原视频舞台 `VideoStageView`**（弹性高度，圆角舞台）：左上角当前模式/句序/时间胶囊，右上角马赛克控制浮层；暂停时中央半透明播放键（点击即空格主控）、录音红点计时胶囊。
  2. **中间字幕展示小方块 `compactSubtitleCard`**（固定高 106pt）：现有字幕展示（随模式显示英文/词下释义或盲听隐藏提示）、眼睛切换字幕、麦克风跟读按钮、`lapLabel` 进度与评分徽章。
  3. **最下方全量操作区 `bottomControlArea` + `episodeStrip`**：七步条或 100LS 控制面板、主控按钮与进度条（播放/重听/切句、字幕、字号、倍速、循环、录音、切换模式）、课程目录小节卡片带。
- **本机原视频来源与 H.264 硬约束**：本机模式下由内置 yt-dlp 从课程源（`customUrl` → B站 BV 映射 → YouTube `watch?v=`）下载**单文件 H.264（`vcodec^=avc`）MP4** 到 `local_engine/video/<vid>.mp4`，接口 `POST /api/local/prepare_video`（LOCAL_MAC 限定，带每课锁防并发重下）+ `GET /api/video_file/<vid>`（支持 `Range` 206 `video/mp4`）。
  - 实测踩坑并修复：B站/YouTube 部分 `best[ext=mp4]` 实际是 **AV1（`av01`）编码**——`AVPlayer` 能读出时长与视频轨元数据，但解不出任何图像帧导致画面全黑。现在 yt-dlp 选择器强制 `vcodec^=avc`，服务端 `_is_avc_mp4` 对已有缓存校验文件内是否含 `avc1`（非 AVC 缓存自动删除重下），`--selfcheck` 也新增了「真实 `AVPlayerItemVideoOutput` 解码出像素帧」断言拦截此类回归。
- **静音视频跟随音频主时钟**：`VideoSyncController` 保持视频 `isMuted = true`，以 `SegmentPlayer.currentAbsMs`（精剪 WAV / 区间音频）为主时钟，0.05s 周期同步：音频播放时视频以当前倍速播放，漂移 `>0.30s`（刚开播 `>0.06s`）自动 seek 对齐；暂停或切句间隙 `>0.15s` 定格到对应句位置。因此物理精剪单句、AB/单句循环与倍速下画面与声音保持一致；遇到网络原视频下载失败只影响上方画面区，下方字幕与音频跟读照常可用。
- **可调高度马赛克遮罩（盖原视频硬字幕）**：
  - 从 `AVPlayerItemVideoOutput` 取当前解码 `CVPixelBuffer`（缓存最后一帧），裁出画面**底部 `fraction`（5%–45%）**区域（按 `MosaicMath.mosaicStripRect` 排除上下黑边精确对齐画面底边），用 `CIPixellate`（横向约 46 个大像素块，`interpolation(.none)` 放大）生成马赛克条覆盖底部字幕区；首帧未到时显示兜底像素格避免字幕短暂漏出。
  - **操作入口**：视频右上角直接开关「马赛克」，拖动「遮罩高度」滑杆（5%–45%，步进 1%），或点 `百分比 ▾` 选 10/14/18/22/28/34% 预设。设置通过 `@AppStorage`（`shadow.mosaicOn` / `shadow.mosaicHeightPct`）持久化，切课、切模式、重启 App 都保持。
  - 注：马赛克是本地客户端实时视觉遮挡，不会修改或损坏下载到本机的原视频文件。

### 3. 新增 100LS 学习模式（复用现有功能，只调整学习推进逻辑）
- **右上角快捷切换**：练习页右上角常驻 `学习模式` 分段入口 `自由精听 | 七步跟读 | 100LS`（带麦克风波形图标），一键切换不丢当前小节与句子位置；课程详情页顶部与各小节行也提供「100LS / 100LS 听说」直达按钮。
- **100LS 四阶段闭环**（`ShadowCore/LS100.swift`，纯 Swift 逻辑可单测）：
  1. **① 盲听通览**（默认无字幕）：整节无字幕连续听一遍建立整体语感，按空格/主控键开始；
  2. **② 字幕精解**：亮出字幕逐句精听，自由查词、看词下释义、用右侧精讲或 AI 讲句吃透内容；
  3. **③ 单句 100LS 循环**（核心）：每句自动「盲听一遍原声 → 留白开口跟读」循环。留白时长按句长与倍速自动计算（`句长×1.35/倍速`，夹在 1.5–30s，可用「自动留白」开关关闭自动推进）；每次播放计 `listenCount`、留白结束计 `speakCount`，`completedPasses = min(listenCount, speakCount)` —— **听和说都完成才算有效 1 遍 LS**，杜绝只看不练。达到目标遍数（默认 100，底部菜单快捷选 20/50/100/200）自动停在该句完成态并亮起字幕，可点「下一步阶段 ›」或重练；录音评分完成后也会计入开口次数（先展示评分卡，按空格继续下一遍）。
  4. **④ 整节盲跟验收**：隐藏字幕整节影子跟读验收，完成并标记本节 100LS 进度，可一键进入下一小节。
- **进度持久化**：每句 `listenCount/speakCount`、阶段与目标遍数存于 `~/Library/Application Support/ParrotShadowing/local_engine/ls100.json`（测试模式隔离到 `/tmp`），键为 `<vid>#<sec>`；支持「跟读亮字幕」开关与「重练本句」。100LS 内完整复用现有播放引擎、精剪切句、点词查词、词卡、语速、字幕偏移、录音五维评分与原声对照。

## v1.4.0：自定义链接导入 + 本机独立引擎（Mac 不再依赖外部服务端）

### 1. 服务端代码整体搬进 Mac App，仅给本机服务
- 原版 Android 电视使用的 Python 服务端 `server/app.py` 与切句/字幕工具 `tools/fetch_youtube_corpus.py` 新增 `--local-mac` 模式，连同可重定位 **CPython 3.12.12**、纯 Python **yt-dlp 2026.12.12**、**yt-dlp-ejs 0.9.0** 与单文件 **deno 2.9.10** 一起打进 `Contents/Resources/local-engine/`。
- Mac App 启动时在本机 `127.0.0.1`（绝不绑 `0.0.0.0`，避免 macOS 防火墙弹窗与局域网暴露）探测 `18765–18804` 空闲端口并拉起本机 HTTP 引擎；`APIClient` / `PracticeSession` / 音频缓存层协议不变，只是把 `baseURL` 指向本机回环地址，访问本机地址强制绕过代理。
- 本机模式不发 UDP 局域网发现广播；内置 `764` 门预装配语料与词级字幕秒级加载，`/api/catalog` 立即可用。
- 生命周期双保险：退出 App 时 Swift `stopSync()` 主动结束子进程；同时子进程带 `--parent-pid`，用 macOS `kqueue(EVFILT_PROC, NOTE_EXIT)` 监听父进程，App 崩溃或被强杀时自动 `os._exit(0)`，不留孤儿 Python 进程（已实测）。
- Android 电视继续用远端 `152.136.109.23:8765` 服务端；**所有 `/api/custom/*` 与 `/api/local/llm_config` 路由只在 `--local-mac` 下开放，远端默认模式下返回 HTTP 403**，不会在公网服务器暴露任意 URL 下载接口。

### 2. 如何添加自定义链接学习（方案 A）
1. 在「首页 → 添加自定义链接学习」点 **+ 添加链接**，或进入「学习」（语料册）页右上角点绿色 **添加链接** 按钮（也可直接启动时带 `--open-import-sheet` 参数预填）。
2. 弹窗里粘贴链接（支持 `youtube.com/watch?v=...`、`youtu.be/...`、`bilibili.com/video/BV...`、`b23.tv` 短链，或直接粘贴 11 位 YouTube ID / BV 号），点 **开始导入**（也可先点「粘贴剪贴板」）。
3. 导入由全局共享的 `CustomImportModel` 状态机执行：实时显示阶段、百分比进度与日志；**关闭弹窗不会中断导入**（首页/书架按钮会变成「导入中…」），完成后自动关闭弹窗、刷新书架、切到「我导入的」可见新课程并直接打开跟读。
4. 自定义课程 ID 统一用 `imp_<原始视频ID>`（如 `imp_M7lc1UVf-VE`），**不会覆盖预置 764 门课程及其缓存音频**；重复导入同一链接会更新同名自定义课程。自定义列表持久化在 `~/Library/Application Support/ParrotShadowing/local_engine/custom_courses.json`，排在目录最前面。

### 3. 字幕双路径与本地落盘
- **YouTube 链接（有 CC 人工/自动字幕）**：本机引擎用内置 yt-dlp 拉取元数据与 `en` 系 `json3` 字幕，下载 MP4 家族 `.m4a` 音轨到 `local_engine/media/`，再走与预置课一致的「词级时间校准 + DP 整句切分」装配；实测 `M7lc1UVf-VE` 得到 **240 句 / 40 小节（40 节全部带逐句字幕）**。
- **哔哩哔哩 / 无英文字幕链接（本机语音识别兜底）**：B站视频通常只有弹幕没有英文字幕。引擎下载音频后把任务置为 `need_asr`；Mac 客户端收到后把本地音频按 **24 秒步长 + 1.5 秒重叠**切成 ≤27.5s 窗口（`AVAssetReader` 解码 16kHz 单声道，不依赖 ffmpeg），调用 macOS **`SFSpeechRecognizer`（en-US，优先端侧离线）**（`SFSpeechURLRecognitionRequest` 累积各回调 segment 去重 + 结果静默去抖收尾），把词元时间轴回传本机引擎，由 Python 做停顿/从句边界分句、标点与大小写整理、超过 12s 长句线性精切、每 6 句分节，最后标为 `captionsKind = 本机语音识别` 入库。
  - 实测 B站无字幕短视频 `BV1YS4y1o7aq`（1:17）：产出 **18 句 / 3 小节**（全节带字幕），覆盖 1.3s–75.9s 全文演讲。
- 导入完成的音频已永久保存在本机磁盘，因此**断网也能离线学习整门课**、所有小节都有逐句字幕，并完整享受 v1.3.1 的采样级物理精剪 WAV（句尾零多余）。

### 4. 设置页：网络代理与可选 LLM
- 「设置 → 数据来源与本机独立引擎」可切换 **本机独立引擎 / 远程服务端**，显示引擎运行状态与 `YouTube 可达` 徽章，提供「打开数据目录 / 查看日志」入口。
- **YouTube 网络代理**：留空表示自动读取 macOS 系统代理（如 Clash 默认 HTTP 端口 `http://127.0.0.1:7890`）；也可手动填写，或填 `none` 强制直连。点「应用并重启引擎」生效。代理只注入给本机引擎访问 YouTube 的请求，App 访问 `127.0.0.1` 本身永远直连。
- **可选 OpenAI 兼容 LLM**：填入 `Base URL`、`API Key`、`Model` 可热更新本机引擎的 AI 讲句/讲词能力；不填或点「清空恢复本地模板」时，三卡精讲继续使用内置词库本地模板（零费用、离线可用）。

### 5. 干净 Mac 可用性设计（实测依据）
- 内嵌 Python 的 `libpython3.12.dylib` 原始 `LC_ID_DYLIB` 指向构建机绝对路径，构建时已用 `install_name_tool -id @rpath/libpython3.12.dylib` 修正，并对全部 Mach-O 做 `otool -L` 审计，确保只依赖 `/usr/lib` 与 `/System/Library` 系统库。
- 内嵌所有 Mach-O 逐一 ad-hoc 签名后再签外层 App，`codesign --verify --deep --strict` 通过；启动时自动清理包内 `com.apple.quarantine` 扩展属性防止子进程被 Gatekeeper 拦截。
- 干净环境（`env -i PATH=/usr/bin:/bin`，模拟无 Homebrew/Python/Node/Deno/ffmpeg 的机器）下实测：内嵌 Python OpenSSL 3.5.5 正常、yt-dlp `--version` 正常、deno `--version` 正常；YouTube 取流借助内嵌 `deno` + `yt-dlp-ejs` 本地求解 JS 挑战，**不需要在电脑安装 ffmpeg 即可拿到 AVPlayer 原生可播的 m4a**。
- 第三方开源许可证已随包附带在 `local-engine/THIRD_PARTY_NOTICES.txt` 与 `local-engine/licenses/`（Python PSF、yt-dlp Unlicense、yt-dlp-ejs、Deno MIT）。

## v1.3.1：句尾零多余——声学波谷切句与采样级物理精剪

针对用户反馈「每句话截取结尾总多出一点音频（下一句首词、观众笑声或拖尾）」，本版对真实本地音频与原始字幕 json3 逐帧核查后定位三大根因并根治：

### 1. 根因（有源码与实测数据支撑）
1. **客户端固定强加 `+380ms` 尾垫与 `-220ms` 头垫**：`PracticeSession` 旧 `leadMs=220 / tailMs=380` 叠加在所有单句播放路径上（七步、重听、自由精听、断点续播）。
2. **语料 `endMs` 被服务端强制与下一句 `startMs` 首尾相接**：`fetch_youtube_corpus.py` 把相邻句 `out[-1].endMs` 压成 `min(endMs, next.startMs)`，导致大量相邻句 `endMs == next.startMs`（`gapNext = 0ms`）。实测 `5MgBikgcWnY` 前 14 句的 `+380ms` 尾垫区间里，**发声活跃帧占比达 29%–76%**，峰值 -11.5 ~ -22 dB——播出来的就是下一句话的开头。
3. **非语音事件被 `clean_text` 从字幕里剔除**：如 Ken Robinson 演讲 `iG9CE55wbtY` 中 `(Audience) Good.`、`(Laughter)` 被清洗掉，字幕时间轴上看不见它们。`"In fact, I'm leaving."` 在 **37.23s** 就接观众笑声，旧版放到 `endMs+380 = 37.625s` 必然播进笑声。
4. **仅靠主线程 40ms 周期定时器检查 `now >= end` 再 `pause()`**：主线程繁忙时 overshoot 50–150ms，再叠加硬件输出缓冲延迟，进一步漏出下一句起音。

### 2. 解决方案（双保险 + 播放器精确停）
- **局部波谷极小点声学切句（`SentenceBoundaryRefiner`，纯 Swift 信号处理）**：10ms 跳距 / 25ms RMS 窗 + 3 点功率平滑；自适应噪声底（全窗 dB 12 分位）与说话能量（句内 85 分位）；检测能量曲线的显著局部极小点（波谷底，谷深 ≥2dB 或近噪声底），结合词数预期时长与距离代价打分选 `cutB`（波谷后 10ms）与 `cutA`（句首前波谷）；首尾各做 **4ms 线性微淡化** 防切点咔哒声。不依赖固定阈值切死缝宽，因此「末词后仅 40ms 窄缝紧跟响亮笑声」也能准确切在缝底，既不吞末词也不进笑声。
- **物理精剪成独立 WAV 片段再播放（`SentenceClipBuilder` + `prepareAndPlayClip`）**：本机已缓存 `.m4a` 时，用 `AVAssetReader` 解码句界附近窗口（`[a-1700, b+1600]`ms）到 16kHz 单声道 PCM，按 `[cutA, cutB)` **只保留该段采样写出独立 WAV 文件**（带内存 + 磁盘双层缓存、并发任务合并、LRU 保留 500 条，预取下一句实现零等待切换）。播放这个 WAV 时**文件末尾就是最后一个采样**，从物理层 100% 杜绝了切点之后的任何下一句词或笑声，不受主线程卡顿影响。
- **接入所有单句场景**：七步全部自动遍与重听、单练难点链、先听原声后跟读、自由精听点句即播、单句循环（直接循环精剪片段本身）、连续通读自动接下一句（预取下一句）、暂停断点续播（直接对精剪 WAV `fromOffsetMs` 续播）、右侧逐句「试听原声」、跟读对照台参考原声抽取与「导出本句 `.m4a`」全部使用精修后的区间。
- **未缓存到本机的首遍流式兜底**：移除全部固定 `leadMs/tailMs` 大垫，改用 `IntervalModel.tightSentenceRange`（仅 `-15ms` 预卷 / `+15ms` 余量，且受 `nextStartMs - 25ms` 硬上限保护）；`SegmentPlayer` 升级为 `AVPlayerItem.forwardPlaybackEndTime`（渲染线程精确停）+ `addBoundaryTimeObserver` + `AVPlayerItemDidPlayToEndTime` 三重精确停播，周期观察者缩至 20ms 只刷新 UI 进度并做 3ms 阈值兜底。`fineSeek` 在精剪 WAV 装载时自动切回完整原声 URL 避免跨句跳转失灵。
- **顺带补齐**：`SpeechTranscriber` 补上 v1.3.0 注释承诺但漏设的 `requiresOnDeviceRecognition`（端侧优先、无结果自动回退非强制端侧重试一次）。

### 3. 诚实边界
- 物理采样级零越界以**课程音频已缓存到本机**为前提；首次播放尚未下载完的极短窗口内走「零尾垫紧凑区间 + `forwardPlaybackEndTime`」流式回退，一旦本机音频就绪立即全部切到物理精剪 WAV。
- 切句边界基于声学能量波谷与字幕近似时间，`words[].t` 词首时间戳漂移不影响端点；导出为 `.m4a` 时 AAC 容器帧对齐可能带约几十毫秒编码 priming 余量，正常 App 内播放用的是 WAV 精剪片段（采样级精确）。
- 区间泛听（无逐句字幕的 `restSections`）与多句 AB 区间循环是用户/小节明确指定的连续区间，不属于「单句切句」，保持原区间定义不变。

## v1.3.0：区间定义、片段截取、学习模式与跟读闭环整合优化


本版基于参考项目 `TideSparrow/shadowing-english` 的**源码逐行核查**（MIT License），针对「学习的视频如何定义区间、如何截取、学习模式怎么组织、跟读怎么练与反馈」四个维度做机制整合，而不只是改 UI。

### 1. 四维度源码级对照评估

| 维度 | 参考项目真实机制（源码证据） | Mac v1.2.0 短板 | Mac v1.3.0 整合方案 |
|---|---|---|---|
| **如何定义区间** | 以本地整集视频为单位；区间为连续毫秒半开区间 `[loopStartMs, loopEndMs)`（B 排他），与句子覆盖双向推导：`videoEndMsForLine(i) > start && videoStartMsForLine(i) < end`（`player_ab_timeline.dart` / `player_subtitle_list.dart`）；支持 `setLoopLines` 点选首末句、拖动 A/B 手柄时预览（动 A 看 `start`、动 B 看 `end-1`）、`subtitleDelayMs` 字幕偏移（`videoTime = subtitleTime + delay`）、`leaveLoopIfOutside`（点循环外才退出）、`exitLoopAtStart`（清循环回 A 点）；卡片四态标签（`A—B · 循环区间` / `A · 循环起点` / `B · 循环终点` / `循环区间`） | 区间绑定服务端预切小节；`scrubTimeline` 在 AB 开启时直接把拖动位置当成新 A 点篡改边界；点循环内句子也退出 AB；标签只有 2 种；无字幕偏移 | 新增纯逻辑 `IntervalModel`：统一半开毫秒区间与句子重叠推导、显式句选锚点优先、两步乱序点选归一、四态标签；`ABTimelineView` 重做三行（本轮进度 / 全片独立蓝 A 蓝 B 手柄拖动预览并松手循环 / 精确边界）；进度条在区间内只定位不改 A、区间外才退出循环；点句保留重叠区间；`exitLoopAtStart`；字幕偏移 ±3s（0.1s 步进，持久化到 `prefs.json` 与设置页），同步平移 AB、音频截取、词高亮 |
| **如何截取** | `desktop_ffmpeg.dart` 查找 Bundle ffmpeg → PATH → Homebrew；命令 `ffmpeg -ss <start> -i <src> -t <dur> -vn -ac 1 -ar 16000 -c:a pcm_s16le out.wav`，30s 超时；限制单段 ≤60 秒、≤120 词；**不支持远程视频 URL 提取原声**，无通用用户片段导出 | 只有 AVPlayer 流式区间播放，没有物理片段导出；参考原声与录音对照依赖整流播放 | 音频本已落盘本地 `.m4a`，条件比参考更好：不依赖外部 ffmpeg，直接用系统 `AVAssetReader` + `AVAssetReaderAudioMixOutput` 精确解码/混音/重采样为 **16kHz 单声道 PCM16 WAV**（≤60s 限制，确定性参数键缓存到 `Application Support/ParrotShadowing/clips/ref_wav/`，重复取用零解码开销）；`AVAssetExportSession` 把**本句 / 当前 AB 区间**导出为独立 `.m4a` 音频文件（句子 `···` 菜单、循环菜单、评分卡导出按钮；未缓存到本机时如实提示先播放缓存） |
| **学习模式** | `how_to_learn_content.dart`「三遍法」：①看懂剧情（双语字幕、完整看、不暂停不查词）→ ②听清表达（英文字幕、逐句精听、重播收藏）→ ③开口模仿（英文或无字幕、每次 3–5 句朗读）；字幕模式双语/单英/单中/隐藏；主播放器为连续流式播放，单句循环退化为当前行；源码核查 **`isShadowing` 开关基本只是 UI 状态 + 埋点 + toast**（`player_video_panel.dart` 仅声明与传参），真正跟读闭环在独立的 `PronunciationAssessmentDialog` | 自由精听每句播完必停，无连续通读与三遍法；切字幕模式靠手点 | 不推翻七步状态机，在自由精听右栏顶部加**三遍法胶囊**一键预设：第 1 遍（词下释义 + 连续通读自动接下一句）、第 2 遍（英文 + 逐句停）、第 3 遍（隐藏字幕 + 逐句停，供开口模仿）；字幕菜单另提供独立的「连续通读 / 逐句停」开关（默认逐句停，保留原有精听习惯） |
| **如何跟读** | 弹窗打开先暂停视频与 TTS；抽 16k WAV 后 `trimLeadingSilence`（10ms 帧能量均值平方 > 90000、连续 3 帧有效，保留 **40ms pre-roll** 护弱辅音，只去头静音、保留真实语速与句中停顿）→ 192 桶原声/录音叠加波形与分别回放；云端**腾讯 SOE（付费 Key）**给出总分/准确度/流利度/完整度、词 `MatchTag`（多读/漏读/错读）、音素时间戳，词级 `audio.excerpt(paddingMs:)` 只回放该词录音片段，~40 条音素要领，阈值 60 分需复习；另有可选付费豆包音频点评 | 节奏评分把录音包络拉伸对齐，无叠加波形；无漏词/错词定位与点词片段回放；`beginRecordingNow` 强制 `ccOn=true` 破坏盲跟读 | 在右栏原位升级**跟读对照台**（不另起弹窗，保留 `单句/完整/精讲` 三键）：<br>① `AudioSignal` 原生实现 10ms 帧 + 连续 3 帧 + 40ms pre-roll 去头静音与统一比例尺双波形叠加（蓝=原声、绿=录音，显示各自有效发声秒数，保留句中停顿）；<br>② 用免费、优先端侧离线的 `SFSpeechRecognizer`（en-US）做本机词识别，`WordAligner`（Needleman-Wunsch + 部分前缀替换代价 0.6）输出匹配率、绿（匹配）/红（漏读）/黄（近似）词 chips 与「可能多读」列表；<br>③ 点匹配/近似词从录音 WAV 切 `±60ms` 片段精确回放；**漏读词不借用邻近录音冒充**，直接英文 TTS 示范；<br>④ `PronunciationTips` 结合识别结果、语料 `changes` 连读音变与拼写规则给建议，支持中文 TTS「朗读建议」；<br>⑤ 原声片段优先播放已抽取的本地 WAV（零 seek 延迟）；盲跟读不再强制亮字幕；五维节奏分与同句录音历史保留（折叠展开） |

### 2. 诚实边界与取舍
- **词识别匹配 ≠ 音素评分**：本版词 chips 反映系统语音识别把你说的话识别成了哪些词，适合发现漏词、多读、明显错词与节奏偏差，不能等同于腾讯 SOE 的声素级发音分数；五维分仍为本地节奏/包络模型，界面已分别标注。
- **不伪造降级结果**：未授权语音识别、设备无可用识别模型、录音过短或 22s 识别超时，会自动退回「叠加波形 + 有效发声时长」对照并写明原因；原声未缓存到本机时只画录音波形并说明，不拿合成波形冒充。
- **导出的是音频片段而非视频画面**：参考项目 `ffmpeg` 原声抽取同样带 `-vn` 只取音轨；本版 `.m4a` 导出面向听力复盘与跟读练习，不生成带画面的 MP4。

## v1.2.0：按参考项目桌面端样式、布局与排版全面重构 UI

v1.1.0 重点是把参考项目的功能整合进 Mac 原生版；v1.2.0 则对照参考项目的 Pad/桌面端设计令牌（`app_design_tokens.dart`、`pad_sidebar.dart`、`pad_landscape_player_screen.dart`）与官方界面，**从配色、背景、侧栏、立体按钮到各页面版式全部按它的视觉语言重做**，同时 100% 保留 v1.1.0 的双模式、AB 循环、词下释义、三卡精讲、短语复习、录音历史与成长/导出能力。

### 1. 全局设计令牌与玩具质感组件（`Theme.swift`）
- 色板完全对齐参考：`brandGreen #58CC02` / `brandGreenDark #46A302`、`primaryBlue #1CB0F6` / `primaryBlueDark #0B8FD3`、`yellow #FFC800`、`orange #FF9600`、文字 `#4B4B4B / #777777`、边框 `#E5E5E5`、softGray `#F2F0F4`；旧橙色别名收敛到品牌绿体系。
- `ToyBackdrop`：对角奶油渐变（`#F9FBFF → #FFFCF5 → #FAFAFA`）+ 左上浅蓝、右上浅粉、右下浅紫三个半透明圆泡装饰，全局强制浅色模式（`.preferredColorScheme(.light)`），白卡徽标自带白底衬底不透彩泡。
- 自绘 `ToyButtonStyle` / `ToyOutlineButtonStyle`：前景圆角色块 + 底部 3–5pt 实色深色厚边的多邻国式立体按钮（替代系统默认按钮样式）；自绘几何绿鹦鹉吉祥物 `MascotParrot`（原生绘制，不盗用参考插画素材）。

### 2. 浮动圆角侧栏（`RootView.swift`）
- 216pt 宽、圆角 34 的半透明白浮动卡：顶部吉祥物方块 + 「鹦鹉跟读 / 英语学习空间」。
- 菜单顺序对齐参考桌面版：**首页、学习、成长、复习、短语、单词、精讲、怎么学**（共 8 项；跟读工作台在学习/课程详情内进入）。选中项为品牌绿圆角胶囊 + 底部 4px 深绿立体边 + 白底图标块 + 白粗体字，右侧数量徽标。
- 底部吉祥物等级卡（`Lv.X 称号`、`连续 N 天 · cur/next XP`）点击进入成长页；**设置改为右下角固定齿轮**；非学习页右下角有绿色立体「继续学习」浮动钮。

### 3. 沉浸跟读工作台（`PracticeView.swift` / `ABTimelineView.swift`）
# v1.6.4：英文在上词下中文逐词对照 + 绿浪线/紫线/红尾标字母组件
- **进入工作台自动隐藏左侧栏**：左上白底圆角返回钮 + 灰色小字「英语学习空间」+ 23pt heavy 课程名 + 薄荷绿胶囊 `第 XX 集` + 自绘「自由精听 / 七步跟读」分段 + 全文阅读 / 怎么学 / 计时图标。
- 左 2/3 **深色圆角 28 媒体舞台**：左上「学习小剧场 · 第 X/N 句」白胶囊、右上「学习模式」与「精讲这句」白胶囊；中央品牌绿大圆播放键（底部深绿厚边）+ **逐行居中排版的白色大字幕**（当前朗读词绿框/绿底高亮，词下释义模式上下对齐）+ 轮次提示与黄色分数胶囊。
- 底部**白毛玻璃圆角控制条**：细绿进度轨道 + 绿圆点可拖动 scrub、`本轮 m:ss.d` 与 `全片 A … — B … ✕` 行、白圆上一句/重听/下一句钮，右侧字幕、`Aa`、语速、绿色循环胶囊全部改为**纯自定义 Button + popover**（无系统 Menu 下拉框/箭头污染）；七步步骤胶囊浮条在七步模式单独显示。
- 舞台下方「课程目录 + 查看全部」横向卡片（当前节浅绿 `#F0FBE8` 底 + 绿框、大号 01 编号与完成度）。
- 右 1/3 白圆角 24「逐句精听」面板（边框 `#E2E8F0`）：副标题「点句子定位播放，点单词查看释义」+ 灰白三选一分段 **`单句 / 完整 / 精讲`**。
  - 单句：蓝色文字操作链接行；AB 相交句显示浅蓝 `#EFF8FF` 底 + 蓝框 + 蓝标签 **`A · 循环起点 / 循环区间`**；顶部 ▶ 时间戳 / 麦克风 / 译（绿方块）/ ★（黄方块）/ `···` 菜单；下方粗体英文、真实「词义参考」行与意群收藏胶囊（**字幕隐藏时不显示意群胶囊，盲听不泄露原文**）。
  - 完整：全文阅读器（`TranscriptPanel.swift`）对齐参考阅读页：绿 Switch「释义」、当前句浅绿 `#E6F7EC` + 左 4px 绿竖条、宽间距铺词，**当前朗读词用白底 + 2pt 绿框圆角包住英文与中文短释义**。

### 4. 精讲、词卡、短语、单词、成长与设置（`LessonViews` / `WordCardView` / `PhrasesView` / `VocabAndSettingsViews`）
- **这句，讲明白（精讲）**：三胶囊切换单卡（选中浅蓝底 `✓ 场景理解 / 表达拆解 / 用法对照`）+ **暖米大卡 `#FCF9EE`**（原句气泡内重点词红棕 `#A8452C`、吉祥物、`focus` 红棕大字 + 黄下划线、红 `!` 词义参考、黄色提示条、绿勾「把这个表达放进对话里」+ 白气泡示范例句）+ 底部语速、「播放讲解」绿立体钮与「原声」蓝钮。侧栏精讲库改为暖米卡片网格 + 自绘「卡片 / 列表」分段，点击弹大窗。
- **词卡弹窗**：对齐参考词卡——大单词 + 词性灰胶囊 + 音标 + 关闭 X、浅绿中文义项框（蓝喇叭朗读）、词根记忆（前 3 段展开、其余折叠）、原句上下文框（可播原声片段）、底部书签收藏生词 + 绿立体「加入/移出短语库」+ 白底「播放发音」。
- **短语库与复习**：顶部浅绿渐变复习横幅（绿圆耳机图标 + 绿立体「开始复习」钮）、搜索框 + 课程下拉 + 灰底「待复习/全部/已掌握」分段（默认待复习）。专注复习改为参考式**蓝框闪卡**（`skyLight` 浅蓝底 + 2px 蓝边圆角 24 大卡，先出中文大字「看中文想英文」，翻面显示英文后再出「模糊·重练 / 认识·升档」评分，队列快照不跳动，完成页结算）。
- **单词本**：绿色实心三格统计横幅 + 搜索与模式胶囊 + 首字母绿色分组白圆角面板词条行（点行弹新词卡）。
- **成长页**：蓝色渐变 Hero（`#1D4F91 → #2E80BE`、黄进度条、大号吉祥物与黄「今日打卡」胶囊）+ 左右白卡（怎么学 / 等级路线）+ 6 枚成长徽章 + 7 天专注绿柱图。
- **设置页**：绿色分组小标题 + 白圆角面板行（左粗体标题 + 灰色说明副标题，右侧胶囊下拉或绿色 Switch），包含字幕、语速、字号、查词暂停、精讲语速、AI 与云端地址、CSV/TSV 导出、缓存与快捷键说明。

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
| `Space` 空格 | 主按钮（七步：播放/暂停/下一步/开始或结束录音；100LS：按当前阶段执行听读/跟读/录音结算；自由精听：播放或暂停） |
| `←` / `→` | 上一句 / 下一句 |
| `R` | 重听当前句原声 |
| `S` | 跟读录音（播当前句原声后自动录，再按一次跳过原声立即开录；录音保留当前步骤不跳步；权限等待中切页/切句自动作废） |
| `C` | 开关字幕（自由精听下在隐藏与英文间切换） |
| `G` | 循环字幕模式：英文原文 → 词下释义 → 隐藏字幕 |
| `A` | 开启 / 退出当前句 AB 循环（自由精听、七步及 100LS 第3/4步可用；100LS 第1/2/5遍整节阶段保护性禁用并提示） |
| `[` / `]` | 把当前播放头设为 A 点 / B 点（范围同 `A`） |
| `,` / `.` | 当前播放位置向前 / 向后微调 3 秒（自由精听或 AB 循环开启时生效，保持原暂停/播放状态） |
| `L` | 自由精听：开关单句循环；七步：打开遍数设置弹窗 |
| `P` | 精讲当前句（生成或从缓存打开三卡精讲，并切到右侧「精讲」页签） |

## 代码架构

```text
mac/
├── Package.swift                        # SwiftPM 多 target（Swift 5 语言模式，macOS 13+）
├── Sources/
│   ├── ShadowCore/                      # 纯 Foundation 逻辑库（含 CryptoKit 哈希）
│   │   ├── Models.swift                 # Video / CourseSection / Sentence / 日期格式化
│   │   ├── Steps.swift                  # LoopConfig / Steps / PracticeState 七步状态机（beginRecording 不改步骤号/字幕/遍数）
│   │   ├── ModePolicy.swift             # v1.6.2：跨模式切换、区间小节模式回退、100LS 字幕与循环边界、恢复步骤等纯策略
│   │   ├── Study.swift                  # ReviewQueue / VocabBook / ProgressStore / Plan
│   │   ├── ShadowScore.swift            # 50ms 包络五维节奏评分算法
│   │   ├── Deck.swift                   # Anki 词库、词形还原、本地 AI 模板与 LLM 分段
│   │   ├── Workbench.swift              # v1.1/v1.3：偏好(含字幕偏移/连续通读)、短语本、录音历史、三卡精讲与导出编码
│   │   ├── IntervalModel.swift          # v1.3/v1.3.1：半开毫秒区间、重叠推导、选句状态机、tightSentenceRange 零尾垫回退
│   │   ├── LS100.swift                   # v1.5/v1.6：100LS 五阶段状态、听说分计遍数（min 取值）、留白窗计算与持久化模型
│   │   ├── SubtitleCoach.swift           # v1.6.4：连读彩色标注模型 + 词下短释义 + 重点词/语法/连读三块离线精讲
│   │   ├── MosaicMath.swift              # v1.5：马赛克条几何计算（aspect-fit 容器内贴合视频画面底边）
│   │   ├── SentenceBoundaryRefiner.swift # v1.3.1：局部波谷极小点声学切句 + 4ms 微淡化（纯逻辑可单测）
│   │   ├── PronunciationSupport.swift   # v1.3：去头静音、192 桶波形、WAV 编解码、词对齐 DP 与发音要领库
│   │   ├── Growth.swift                 # v1.1：每日封顶 XP、十级称号与成就徽章
│   │   └── Resources/anki_deck.json     # 内置 721 词条（与 TV assets 一致）
│   └── ShadowMac/                       # 原生 GUI 可执行程序
│       ├── AudioEngine.swift            # SegmentPlayer(AVPlayer 区间连续循环) / MicRecorder / 指定片段播放器
│       ├── ClipExtractor.swift          # v1.3：AVAssetReader 抽 16k 单声道 WAV + AVAssetExportSession 导出 m4a
│       ├── SentenceClipBuilder.swift    # v1.3.1：把精修 [cutA, cutB) 物理写成独立 WAV（缓存+预取+并发合并）
│       ├── SpeechTranscriber.swift      # v1.3/v1.4：SFSpeechRecognizer 本机词识别 + 导入短切片 URL 聚合识别（transcribeShortClip）
│       ├── ShadowCompareEngine.swift    # v1.3：原声与录音去头静音波形 + 词匹配并行构建
│       ├── PracticeSession.swift        # 三模式（自由精听/七步/100LS）会话编排、AB 循环、短语、精讲生成与缓存
│       ├── VideoStageView.swift         # v1.5：原视频 AVPlayerLayer 舞台、VideoSyncController 静音跟随时钟与 CIPixellate 马赛克
│       ├── LessonNarrator.swift         # 中英分段 TTS 朗读、导出保存面板、原声片段试听
│       ├── AppState.swift               # 全局状态、本机/远程数据来源切换、全部 JSON 持久化与导出组装
│       ├── LocalEngine.swift            # v1.4：拉起内嵌 Python 本机引擎（仅 127.0.0.1、代理注入、父进程看门狗参数、测试目录隔离）
│       ├── CustomImportModel.swift      # v1.4：自定义链接导入状态机（轮询 + 无字幕时 24s 分片本机 ASR + 回传 + 完成后刷新打开）
│       ├── Views/ImportLinkView.swift   # v1.4：「添加自定义链接学习」弹窗（输入/剪贴板/进度/日志，纯视图绑定共享模型）
│       ├── Views/                       # RootView、ShelfView、HomeView、PracticeView、ABTimelineView、TranscriptPanel、
│       │                                # LessonViews（三块精讲）、LiaisonSubtitleView（词下中文+连读颜色标注）、
│       │                                # PhrasesView、WordCardView、VocabAndSettingsViews（含本机引擎设置）等原生视图
│       ├── ModeAudit.swift              # --mode-audit 60 项真实 AppState/PracticeSession 跨模式、跟播、中文字幕与原视频画面就绪闸门集成断言（合成课程离线秒级跑完）
│       ├── SelfCheck.swift              # --selfcheck 本机引擎/播放器/循环/精讲/导入接口校验全链路自检
│       └── UISnapshot.swift             # --ui-snapshot 35 屏真实窗口渲染与功能冒烟断言
├── Tests/ShadowCoreTests/               # CoreTests(7) + Workbench(5) + IntervalAndPronunciation(12) + SentenceBoundary(7) + LS100(7) + MosaicMath(2) + V16CoreTests(5) + V161QueueFeedbackTests(4) + ModeSwitchingAuditTests(7) + PlaybackFollowTests(5) + SubtitleCoachAndTailTests(9) + OriginalVideoGateTests(2) = 72 项 XCTest
├── THIRD_PARTY_NOTICES.md               # TideSparrow/shadowing-english MIT 许可证声明
├── tools/
│   ├── build_app.sh                     # Release 构建 → 内嵌引擎准备 → .app → 全部 Mach-O 签名 → zip + DMG
│   ├── prepare_local_engine.sh          # uv 安装独立 Python 3.12 / yt-dlp / yt-dlp-ejs / deno（仅构建机需要 uv 与网络）
│   ├── stage_local_engine.py            # 组装可重定位引擎目录、清理 tkinter/测试目录、@rpath 修正、otool 审计与许可证汇总
│   └── package_artifacts.py             # Python zipfile（保留权限与软链接）与 DMG 打包
└── ../server/local_import.py            # 本机导入后端：URL 规范化、yt-dlp 字幕/音频下载、need_asr 状态与词元装配整句
```

持久化文件（均在 `~/Library/Application Support/ParrotShadowing/`）：`progress.json`、`course_library.json`（课程收藏、「正在学」章节标记与最近学习记录）、`review.json`、`vocab.json`、`phrases.json`、`lessons.json`、`attempts.json`、`prefs.json`、`growth.json`；本机引擎目录 `local_engine/` 下存 `custom_courses.json`、`media/`（已下载的自定义课与预置课本地音频）、`covers/`（本机封面文件）、`video/`（本机 H.264 原视频缓存）、`ls100.json`（100LS 进度）、`subs/`、`cache/` 与 `engine.log`。录音文件存于 `recordings/`。测试模式（`--selfcheck` / `--ui-snapshot` / `--mode-audit`）会把学习数据、录音与每个 `LocalEngine` 实例的数据目录都隔离到 `/tmp/parrot_shadow_test_support`（每个实例独立 UUID 子目录，避免并发实例互杀子进程），不触碰真实用户数据。

## 从源码构建

需要 Xcode（含 Swift 5.9+ 工具链）；**仅构建机**额外需要 `uv`（`brew install uv` 或官网脚本）与联网下载一次 Python 运行时 / yt-dlp / deno（缓存在 `mac/.cache/local-engine/`，不入 git）。最终用户安装成品包**不需要**这些工具。在本目录执行：

```bash
# 单测（外层沙箱环境中需加 --disable-sandbox；本机终端直接运行可省略）
swift test --disable-sandbox

# 完整构建 + 打包 dist/ShadowingTalk.app、v1.7.0 zip、dmg（保留历史本地旧版安装包）
./tools/build_app.sh
```

## 自检与真实界面冒烟测试

在打包后的 `.app` 上直接运行二进制（保证 `Contents/Resources` 资源包与 Info.plist 生效）。各测试模式请串行运行，不要同时启动；全部使用 `/tmp/parrot_shadow_test_support` 隔离数据目录，不触碰正式用户数据，也不抢正式引擎端口：

```bash
APP=dist/ShadowingTalk.app/Contents/MacOS/ShadowingTalk

# 1) 本机独立引擎启动/导入参数校验/LLM 热更接口/语料/音频缓存/AVPlayer/原视频 Range 206 与真实像素帧解码/精剪切句自检
"$APP" --selfcheck

# 2) 学习模式切换、模式内子功能、跟播、中文字幕与原视频画面就绪闸门 60 项集成审计（秒级离线跑完，输出 MODE_AUDIT_RESULT=PASS）
"$APP" --mode-audit

# 3) 37 屏真实 GUI 截图 + 功能冒烟（输出 /tmp/parrot_ui_shots，含三块精讲、画面准备闸门、全文目录与首页优先排序书架，校验 37 个 SHA-256 唯一与全部断言）
"$APP" --ui-snapshot
```

## 实测验证结论（v1.6.5）

- **构建与签名**：`./tools/build_app.sh` 退出码 **0**，Release 编译通过，ad-hoc 签名 `codesign --verify --deep --strict` 通过（`arm64`、`1.6.5 (13)`、`LSMinimumSystemVersion=13.0`），`SERVER_VERSION` 保持 `1.6.0`。
- **测试与包内二进制验收**：
  - `swift test --disable-sandbox`：**72/72 PASS**（新增 `OriginalVideoGateTests` 2 项覆盖画面闸门真值表与中央图标切换；[`docs/test-artifacts/swift_test_v1.6.5.log`](docs/test-artifacts/swift_test_v1.6.5.log)）。
  - `python3 server/test_v16_pipeline.py`：**8/8 OK**（`python_test_v1.6.5.log`）。
  - 最终包内二进制 `--selfcheck`：退出码 **0**，`SELF_CHECK_RESULT=PASS`（`selfcheck_v1.6.5.log`）。
  - 最终包内二进制 `--mode-audit`：退出码 **0**，**60/60 项 PASS**、`MODE_AUDIT_RESULT=PASS`（`mode_audit_v1.6.5.log`；新增第 18 组原视频画面闸门 10 项集成断言：默认不拦截、加载态开启闸门、播放挂起不偷跑且主按钮显「画面准备中…」、取消挂起、首帧就绪一次性续播、重复回调不重复起播、取消后不就绪偷播、「先听声音」显式放行、失败自动回退纯音频、非本地来源关闭期望）。
  - 最终包内二进制 `--ui-snapshot`：退出码 **0**，`UI_SNAPSHOT_CAPTURED=35 UNIQUE_HASHES=35 PAUSE_OK=true FUNC_FAILED=`（`UI_SNAPSHOT_RESULT=PASS`，`ui_snapshot_v1.6.5.log`）。35 张截图归档至 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/)，已目检第 36 屏（原视频准备态占位、底部「画面准备中」提示条 + 「不等画面，先听声音 / 取消等待」、主按钮「画面准备中…」、中央圆钮 `play.fill`）与第 22 屏（正常暂停态中央圆钮 `play.fill`）。
  - 构建与哈希日志：`build_v1.6.5.log`、`sha256_v1.6.5.txt`（均位于 `docs/test-artifacts/`）。
- **本机 `/Applications` 实装验证**：已替换为 `1.6.5 (13)`（旧版 1.6.4 移入 `~/.Trash/ParrotShadowingMac-v1.6.4-backup-*` 备份），`codesign --verify --deep --strict` 通过；启动后（App PID `41949`、内嵌引擎子进程 PID `42009`）`http://127.0.0.1:18765/api/health` 返回 `ok:true, version:"1.6.0", videosReady:766`，偏好 `shadow.learningTrack=ls100` 保持不变。
- **安装包校验（回下载逐字节核对一致）**：
  - `ParrotShadowingMac-v1.6.5-macOS-arm64.zip`：63,632,997 B，SHA-256 `1b5deb1c6e83a19b54d7f02efa34a0fd6a85d2901be90637ca9fc0f397f683a3`
  - `ParrotShadowingMac-v1.6.5-macOS-arm64.dmg`：68,401,034 B，SHA-256 `011a1234caca159529db54b6d6fd75450fcec74b74c6b1dbc22ddd6be79302fc`
- **版本与发布铁律**：`SERVER_VERSION` 保持 `'1.6.0'`；独立发布在 Release **`mac-v1.6.5`**，`mac-v1.6.4` 及更早共 12 个历史 Release 全部永久保留不覆盖。

## 历史实测记录（v1.6.4）

- **单元测试**：`swift test --disable-sandbox` **70/70 通过**（原 61 项 + `SubtitleCoachAndTailTests` 9 项：末词提示波谷精修不把下一首词整词吞入、末词估算上限夹紧、`tightSentenceRange` 末词收紧、Zootopia 例句 `predator and` 绿浪线与 `and` 红 `d` 及关键词/词下释义、`changes` 同化紫线映射、常用功能词短释义兜底、精讲三块离线构建、极短虚词句重点词兜底不空窗、`ModePolicy.shouldHoldForZhSubtitles` 六种边界）。Python `python3 server/test_v16_pipeline.py` **8/8 通过**（新增 Ollama 离线如实报错不显示假就绪、`priority_texts` 新任务首批只切优先小节 10 句内且首批落盘 + 运行中插队下一批）。
- **本机 Ollama 真实翻译实测**：本机 Ollama 在线（模型 `hy-mt2:latest` / `qwen2.5:14b` 等），调用 `zh_translate.translate_batch` 翻译 3 句耗时 **4.2s**，返回 `['你好吗？', '现在，捕食者和猎物和谐共处。', '今天真是美好的一天！']`。
- **构建与签名**：`./tools/build_app.sh` 退出码 **0**，Release 编译通过，ad-hoc 签名 `codesign --verify --deep --strict` 通过（`arm64`、`1.6.4 (12)`、`LSMinimumSystemVersion=13.0`），内嵌 `zh_translate.py` / `app.py` 已核对包含 `priority_texts` 逻辑，`SERVER_VERSION` 保持 `1.6.0`。
- **最终分发包串行验收全 PASS**（均直接运行 `dist/ParrotShadowingMac.app` 包内二进制）：
  - `--selfcheck`：退出码 **0**，`SELF_CHECK_RESULT=PASS`（[`docs/test-artifacts/selfcheck_v1.6.4.log`](docs/test-artifacts/selfcheck_v1.6.4.log)）。
  - `--mode-audit`：退出码 **0**，**50/50 项 PASS**、`MODE_AUDIT_RESULT=PASS`（[`docs/test-artifacts/mode_audit_v1.6.4.log`](docs/test-artifacts/mode_audit_v1.6.4.log)，新增第 2 遍中文字幕就绪闸门 8 项会话级集成断言：未齐拦截、挂起不播、未齐不自动起播、显式放行、恢复拦截、补齐自动放行、重新等待、主动暂停取消等待）。
  - `--ui-snapshot`：退出码 **0**，`UI_SNAPSHOT_CAPTURED=34 UNIQUE_HASHES=34 PAUSE_OK=true FUNC_FAILED=`（`UI_SNAPSHOT_RESULT=PASS`，[`docs/test-artifacts/ui_snapshot_v1.6.4.log`](docs/test-artifacts/ui_snapshot_v1.6.4.log)）。期间真实发现并修复了「刚播完单句短精剪 WAV 后，`startABLoop` 被 `player.durationSec` 小值夹紧多句循环终点」的隐患（并给断言补充了详细边界参数输出）。
  - 构建与测试日志归档 [`docs/test-artifacts/build_v1.6.4.log`](docs/test-artifacts/build_v1.6.4.log)、`swift_test_v1.6.4.log`、`python_test_v1.6.4.log`，SHA-256 清单 [`docs/test-artifacts/sha256_v1.6.4.txt`](docs/test-artifacts/sha256_v1.6.4.txt)；34 张截图更新至 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/)，已逐张目检确认：第 22 屏第4步片段循环中间卡为「英文在上 + 词下青绿中文」+ 底部连读图例与开关 + 大号绿色 3D「下一阶段：97遍盲跟」按钮；右侧卡片「词义参考」为竖条配对块卡；第 33/34/35 屏完整展示重点单词（音标/考试标签/词根/例句/词卡按钮）、整句语法（译文或明确标注的词义参考/意群块/语法条目）与连读精讲（大字连读色标句/颜色说明卡/逐处连读拆解）。
- **本机 `/Applications` 实装验证**：已替换为 `1.6.4 (12)`（旧版 1.6.3 移入 `~/.Trash/ParrotShadowingMac-v1.6.3-backup-*` 备份，未删除），`/Applications/ParrotShadowingMac.app` 的 `codesign --verify --deep --strict` 通过；启动后（App PID 与内嵌引擎子进程均正常常驻）内嵌本机引擎 `http://127.0.0.1:18765/api/health` 返回 `ok:true, version:"1.6.0", videosReady:766`，用户偏好 `shadow.learningTrack` 保持为原值 `ls100`。
- **分发包 SHA-256（与 Release 资产一致）**：
  - `ParrotShadowingMac-v1.6.4-macOS-arm64.zip`：63,617,836 B，SHA-256 `788c4972c7f9a73d6708cca8de53ac78e1133a82cb5891a399e465afe293428b`
  - `ParrotShadowingMac-v1.6.4-macOS-arm64.dmg`：68,372,889 B，SHA-256 `bda5912e23bb321b06049d1009822ada16a76f5237f8264cc8285ed29cfd96c6`
- **版本与发布铁律**：本轮内嵌后端 `SERVER_VERSION` 保持 `'1.6.0'`；独立发布在 Release **`mac-v1.6.4`**，`mac-v1.6.3` 及更早共 11 个历史 Release 全部永久保留不覆盖。

## 历史实测记录（v1.6.3）

- **单元测试**：`swift test --disable-sandbox` **61/61 通过**（新增 `PlaybackFollowTests` 5 项：片头/片尾夹紧与空列表、句内/句间停顿/80ms 提前切句、字幕偏移 `delayMs` 补偿、真实 `Sentence` 映射、`SentenceQueueFeedback` 「暂停跟播」与普通「暂停本句」文案区分）。
- **构建与签名**：`./tools/build_app.sh` 退出码 **0**，Release 编译 0 error，ad-hoc 签名 `codesign --verify --deep --strict` 通过（版本 `1.6.3 (11)`）。
- **最终分发包串行验收全 PASS**：
  - `--selfcheck`：退出码 **0**，`SELF_CHECK_RESULT=PASS`（[`docs/test-artifacts/selfcheck_v1.6.3.log`](docs/test-artifacts/selfcheck_v1.6.3.log)）。
  - `--mode-audit`：退出码 **0**，**42/42 项 PASS**、`MODE_AUDIT_RESULT=PASS`（[`docs/test-artifacts/mode_audit_v1.6.3.log`](docs/test-artifacts/mode_audit_v1.6.3.log)，新增自由精听跟播暂停落定当前句、100LS 盲听跟播暂停不污染 `P.s` 与隐藏字幕等 4 项断言）。
  - `--ui-snapshot`：退出码 **0**，`UI_SNAPSHOT_CAPTURED=31 UNIQUE_HASHES=31 PAUSE_OK=true FUNC_FAILED=`（`UI_SNAPSHOT_RESULT=PASS`，[`docs/test-artifacts/ui_snapshot_v1.6.3.log`](docs/test-artifacts/ui_snapshot_v1.6.3.log)）。真实课程流实测断言全部 PASS：多句 AB 开启自动激活跟播、退出循环同步退出跟播、**整节跟播跨句后右栏 `displaySentenceIndex` 跟到第 4 句而学习位置 `P.s` 保持第 1 句（`rangeIdx=3 P.s=0 playing=true`）**、暂停态拖动进度条后异步 seek 完成保持暂停不偷播。
  - 构建日志归档 [`docs/test-artifacts/build_v1.6.3.log`](docs/test-artifacts/build_v1.6.3.log)，SHA-256 清单 [`docs/test-artifacts/sha256_v1.6.3.txt`](docs/test-artifacts/sha256_v1.6.3.txt)；31 张截图更新至 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/)，已目检第 23 屏：左侧播到第 4 句（跟播第 4/6 句），右侧列表自动居中滚到第 4 句并显示绿框、「暂停跟播」按钮与「跟播中 · 当前第 4 句」进度条。
- **本机 `/Applications` 实装验证**：已替换为 `1.6.3 (11)`（旧版 1.6.2 移入 `~/.Trash/ParrotShadowingMac-v1.6.2-backup-*`），签名验证通过；启动后内嵌本机引擎 `127.0.0.1:18765/api/health` 返回 `ok:true, videosReady:766`，用户偏好 `shadow.learningTrack` 保持为原值 `ls100`。
- **分发包 SHA-256（与 Release 资产一致）**：
  - `ParrotShadowingMac-v1.6.3-macOS-arm64.zip`：63,374,226 B，SHA-256 `86969bd15d848629d855b6101d6bfb4d18858a41cdb70130f7069d4376039e8e`
  - `ParrotShadowingMac-v1.6.3-macOS-arm64.dmg`：68,103,910 B，SHA-256 `004d8cc78190c1c71a77f9107c172e8a9f435c0651f7e9eea2ef283701fe60db`
- **版本与发布铁律**：本轮纯 Mac 客户端改动，内嵌后端 `SERVER_VERSION` 保持 `1.6.0`；独立发布在 Release **`mac-v1.6.3`**，`mac-v1.6.2` 及更早共 10 个历史 Release 全部永久保留不覆盖。

## 历史实测记录（v1.6.2）

- **修复前复现（红灯证据）**：新增 `ModeSwitchingAuditTests` 在旧 `PracticeState.beginRecording()` 上跑出 **15 处断言失败**（步骤 0/1/2/4 录音后全被改成 `step=6`、字幕 `cc` 被改、遍数清零）；新增 `ModeAudit`（初版 17 项只用既有公开 API）在旧会话层跑出 **14/17 项 FAIL**（切轨道置 nil 变空白、`freeListen` 切普通小节残留 `freeListen`、`isRest` 存成 false、盲听亮英文跨句残留、选区间跨阶段残留、后台 speak 倒计时不停等）。
- **修复后单元测试**：`swift test --disable-sandbox` **56/56 通过**（原 49 项 + `ModeSwitchingAuditTests` 7 项，覆盖录音不改步骤/遍数/cc、跨模式小节目标模式、恢复步骤夹紧与快练对齐、`LastSession.isRest` 小节查找、100LS 各阶段字幕策略与循环边界、快捷键与区间按钮文案）。`./tools/build_app.sh` 退出码 0，Release **0 error / 0 warning**（仅 `hdiutil` 弃用提示），`codesign --verify --deep --strict` 通过。
- **最终分发包串行验收全 PASS**：
  - `--selfcheck`：退出码 **0**，`SELF_CHECK_RESULT=PASS`（[`docs/test-artifacts/selfcheck_v1.6.2.log`](docs/test-artifacts/selfcheck_v1.6.2.log)）。
  - `--mode-audit`：退出码 **0**，**38/38 项 PASS**、`MODE_AUDIT_RESULT=PASS`（[`docs/test-artifacts/mode_audit_v1.6.2.log`](docs/test-artifacts/mode_audit_v1.6.2.log)）。
  - `--ui-snapshot`：退出码 **0**，`UI_SNAPSHOT_CAPTURED=31 UNIQUE_HASHES=31 PAUSE_OK=true FUNC_FAILED=`（`UI_SNAPSHOT_RESULT=PASS`，[`docs/test-artifacts/ui_snapshot_v1.6.2.log`](docs/test-artifacts/ui_snapshot_v1.6.2.log)），新增真实课程流断言：切轨道后无缝重建为 100LS 同小节会话、整节字幕跟随下标更新并在暂停后退出跟随、第 1 遍禁止自由循环抢占；31 张截图更新至 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/)，已目检第 23 屏（100LS 第 2 遍中文纯净字幕 + 顶栏 100LS 徽章）与第 4 屏（七步徽章与空间标题一致）。
  - 构建日志归档 [`docs/test-artifacts/build_v1.6.2.log`](docs/test-artifacts/build_v1.6.2.log)，SHA-256 清单 [`docs/test-artifacts/sha256_v1.6.2.txt`](docs/test-artifacts/sha256_v1.6.2.txt)。
- **本机 `/Applications` 实装验证**：已替换为 `1.6.2 (10)`（旧版 1.6.1 移入 `~/.Trash` 备份），签名验证通过；`open` 启动后本机引擎 `/api/health` 返回 `ok:true`、`videosReady=766`，用户偏好 `shadow.learningTrack` 保持为原值 `ls100`。
- **分发包 SHA-256（与 Release 资产一致）**：
  - `ParrotShadowingMac-v1.6.2-macOS-arm64.zip`：63,366,570 B，SHA-256 `16a248468bbdb0b1f2c6723820bf1efda982411655aada65d9534b251f64b830`
  - `ParrotShadowingMac-v1.6.2-macOS-arm64.dmg`：68,101,061 B，SHA-256 `2deb2f963b70f7bed5ba3f2cc8d8edbe343431ffb657327dc696719a6183d50f`
- **版本与发布铁律**：本轮纯 Mac 客户端修复，内嵌后端 `SERVER_VERSION` 保持 `1.6.0`（后端协议无变更）；独立发布在 Release **`mac-v1.6.2`**，`mac-v1.6.1` 及更早共 9 个历史 Release 全部永久保留不覆盖。

## 历史实测记录（v1.6.1）

- **单元测试与编译**：Swift `swift test --disable-sandbox` **49/49 通过**（新增 `QueueFeedback.swift` 纯逻辑规格与 `V161QueueFeedbackTests` 4 项，覆盖播放 5 态、录音 4 态、`3.5s` 计时标签、进度夹紧与电平条拉伸）；Python `server/test_v16_pipeline.py` **6/6 通过**。`./tools/build_app.sh` 全流程退出码 0，Release **0 error / 0 warning**（仅 `hdiutil` 自身弃用提示）。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.6.1.log`）；**包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.6.1.log`）：**31 张**真实窗口截图 SHA-256 **31 个全唯一**（`UNIQUE_HASHES=31`），`PAUSE_OK=true`，`FUNC_FAILED` 为空。新增第 29–31 屏实测：真实调 `tapQueuePlay(1)` 立即进入准备态并起播（`player.isPlaying == true`）、收藏按钮产生卡片内文字回执、再次点击播放立即暂停并显示「重播本句」；内联本句成绩卡（本地分 + SOE 分 + 听标准原声/听我的录音按钮）完整居中展示；独立小窗展示录音中电平柱横幅与实心红「结束并评分 4.3s」按钮。截图归档于 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/) 并已逐张 `ViewImage` 目检确认。
- **测试与生产偏好隔离修复**：`AppState.setLearningTrack` 增加 `sessionMismatch` 判断（同轨道偏好但会话模式不一致时仍正确重置会话），`UISnapshot` 起止保存并恢复用户 `learningTrack` / 马赛克偏好；修复临时预览窗口 `isReleasedWhenClosed` 默认 true 导致的关闭二次释放崩溃。
- **本机 `/Applications` 实测**：已替换为 `v1.6.1 (9)`（旧版完整移入 `~/.Trash` 备份），`codesign --verify --deep --strict` 通过，`open` 启动后 `127.0.0.1:18765/api/health` 返回 `ok:true`、`videosReady=766`，`shadow.learningTrack` 保持 `ls100`。
- **分发包**：`ParrotShadowingMac-v1.6.1-macOS-arm64.zip`（63,334,617 B）SHA-256 `1a46ea4a6f52c383c96cb99bcd01c458ed86bafe79780723c507a0023318ee7a`；`ParrotShadowingMac-v1.6.1-macOS-arm64.dmg`（68,062,307 B）SHA-256 `f6123e2ab44987e0bca2a9d71deecaf65fdca1cb93b46c38f9dcf35309ce4007`（另存 `docs/test-artifacts/sha256_v1.6.1.txt`）。独立发布在 Release `mac-v1.6.1`（`mac-v1.6.0` 等全部历史 Release 保留不覆盖）。
- **说明**：本轮为纯 Mac 客户端 UI/交互与会话逻辑修复，内嵌后端 `SERVER_VERSION` 保持 `1.6.0`（后端协议无变更）。

## 历史实测记录（v1.6.0）

- **单元测试与编译**：Swift `swift test --disable-sandbox` **45/45 通过**（LS100Tests 重写为原书五阶段 7 项，新增 `V16CoreTests` 5 项覆盖 AI 深解三板块/LLM 解析回退、SOE MatchTag 配色与建议、`zh` 字段 Codable 往返、句尾硬夹下一句起音前）；Python `server/test_v16_pipeline.py` **6/6 通过**（不读真实密钥、不联网）。`./tools/build_app.sh` 全流程退出码 0，Release **0 error / 0 warning**（仅 `hdiutil` 自身弃用提示）。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.6.0.log`）；**包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.6.0.log`）：**28 张**真实窗口截图 SHA-256 **28 个全唯一**（`UNIQUE_HASHES=28`），`PAUSE_OK=true`，全部 `UI_FUNC_CHECK` PASS（新增首页切全局模式清空旧会话互斥断言、100LS 第2遍字幕切中文、第4步单句目标遍数、第5步目标 97 遍、AI 深解本地三板块即时生成、SOE 结果按句读取）。截图归档于 [`docs/screenshots-v1.6/`](docs/screenshots-v1.6/) 并已逐张 `ViewImage` 目检确认第2遍中文纯显、AI 深解序号连续、SOE 卡配色与新翡翠主题一致。
- **本机 `/Applications` 实测**（`v1.6.0 (8)`，ad-hoc 签名 `codesign --verify --deep --strict` 通过，引擎 `127.0.0.1:18765` 版本 `1.6.0`、课程 766 门）：
  - 后台自动把两门历史自定义课升级到新管线：`imp_M7lc1UVf-VE`（YouTube 人工 CC，`captionVersion=2`，首句 `Hey, everybody.` 位于 `[10109,11160]`，240 组相邻句边界**重叠 0 对**），`imp_BV1YS4y1o7aq`（B站走本机 faster-whisper 重建，`captionVersion=2`，15 组相邻句边界**重叠 0 对**）；
  - Ollama 自动识别 `qwen2.5:14b`（`configured=true`），`POST /api/ai kind='deep'` 实测 **34.9s** 返回三大标题完整深解（含语法/连读/吞音全部关键词）；`hy-mt2:latest` 中文字幕离线批量翻译在后台持续推进；
  - 腾讯云 SOE 实测用首句真实原声切片（1.05s）POST `/api/local/soe_evaluate` 约 **0.77s** 返回 **`overall=89.7`、`accuracy=89.7`、`fluency=97.2`、`completion=100.0`、等级「优秀」**（逐词 `hey 64.0`、`everybody 96.1`）。
- **分发包**：`ParrotShadowingMac-v1.6.0-macOS-arm64.zip` SHA-256 `de552a8fb9407b1d6dbf6f1b90dbd6f8d343fd1a06fd58311c905eb04f92531c`；`ParrotShadowingMac-v1.6.0-macOS-arm64.dmg` SHA-256 `cc9db73ada0104cd25ea4acdaa914df331e278d449dd64739227b5078a141005`（另存 `docs/test-artifacts/sha256_v1.6.0.txt`）。独立发布在 Release `mac-v1.6.0`，历史 Release 资产尺寸逐一核验未变。
- **已知边界**：faster-whisper 首次在无 HF 模型缓存的 Mac 上需联网下载一次 `medium` 权重（约 1.5GB）并通过 `uv` 安装一次隔离 ASR 运行时；中文字幕依赖本机 Ollama 已拉取翻译模型（默认 `hy-mt2`）；SOE 为云端评测（录音需联网加密发送至腾讯云），本地五维评分始终离线可用。

## 历史实测记录（v1.5.0）

- **单元测试与编译**：`swift test --disable-sandbox` **38/38 通过**（新增 `LS100Tests` 5 项：听说分计遍数、目标遍数夹紧、留白窗计算、阶段推进/默认字幕态与 JSON 持久化；`MosaicMathTests` 2 项：遮罩高度比例夹紧与 16:9/竖屏容器底边对齐），`./tools/build_app.sh` 全流程退出码 0，Release 编译 **0 error / 0 warning**（仅打包工具 hdiutil 自身 CLI 弃用提示）。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.5.0.log`）：新增「本机原视频落地并支持 Range 206（`video/mp4`）」「原视频含可解码视频轨」「**`AVPlayerItemVideoOutput` 真实解码出图像像素帧**（0.20s 拿到帧，非黑屏空轨）」全部 PASS；原有音频缓存、AVPlayer 推进、区间循环、物理精剪 WAV 切点等全部 PASS。
- **包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.5.0.log`）：**22 张**真实窗口截图 SHA-256 **22 个全唯一**（`UNIQUE_HASHES=22`），`PAUSE_OK=true`，`UI_FUNC_CHECK` 全 PASS（新增 100LS 切换字幕盲听隐藏、听说进度累计 `0->1`、目标遍数 `100->50->100` 调整断言）。截图归档在 [`docs/screenshots-v1.5/`](docs/screenshots-v1.5/)，已用 `ViewImage` 目检 `04_practice.png` 与 `22_ls100_video_mosaic.png`：真实人物视频画面正常渲染（非黑屏）、底部马赛克像素块精确贴合画面底部字幕区、三层版式与右上角模式切换排版正常。
- **本机安装与历史封面回填实测**：`v1.5.0 (7)` 已替换安装到 `/Applications/ParrotShadowingMac.app`，`codesign --verify --deep --strict` 通过后启动，引擎 `1.5.0` 在 `127.0.0.1:18765` 运行正常（预置 764 + 2 门历史自定义共 766 门）。重启后**未做任何手动导入**，引擎自动回填了两门历史自定义课封面：`/api/cover/imp_BV1YS4y1o7aq` 返回 200 `image/jpeg`（210,888 B，B站高清封面），`/api/cover/imp_M7lc1UVf-VE` 返回 200 `image/jpeg`（11,314 B，YouTube 缩略图），`/api/catalog` 中两门课 `thumbnail` 均为本机 `/api/cover/...` 路径，图片内容经 `ViewImage` 核验为对应视频真实封面。自测与快照退出后无残留孤儿引擎进程（`pgrep -fl local_engine_` 为空）。
- **已知边界**：
  - 原视频画面仅在「本机独立引擎」模式下提供；切到远程服务端时上方视频区显示提示占位，字幕与音频跟读不受影响。
  - 首次加载某课原视频需用内置 yt-dlp 下载一次 H.264 MP4（耗时取决于源站与网络，本机模式同样支持在引擎代理设置中配置代理），完成后落盘 `local_engine/video/` 永久离线可看；若原视频只有非 H.264 编码流则显示失败占位与重试按钮，音频学习照常。
  - 100LS 留白默认是自动开口跟读窗（倒计时结束自动推进），想逐句打分可随时点字幕卡或控制条的麦克风按钮走现有录音五维评分链路，评分完成同样计开口次数。

## 历史实测记录（v1.4.0）

（以下为 v1.4.0 版本原始记录，仅作历史留档）

- **单元测试与编译**：`swift test` **31/31 通过**，Release 编译 **0 error / 0 warning**；完整 `./tools/build_app.sh` 退出码 0。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.4.0.log`）：本机引擎在 `127.0.0.1` 启动并通过 `isLocalhostURL` 校验、非法平台链接返回 HTTP 400（证明本机导入接口已挂载）、`/api/local/llm_config` 热更新返回 200，原有语料、取流/缓存、AVPlayer、物理精剪 WAV 切点毫秒对齐等全部 PASS。
- **包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.4.0.log`）：**21 张**真实窗口截图 SHA-256 **21 个全唯一**（`UNIQUE_HASHES=21`），`PAUSE_OK=true`，`UI_FUNC_CHECK` 全 PASS（新增「添加链接弹窗以真实 720×500 窗口在学习页呈现」与「关闭弹窗不触发后台导入」）。截图已归档到 [`docs/screenshots-v1.4/`](docs/screenshots-v1.4/) 并经 `ViewImage` 目检首页横幅、书架按钮、导入弹窗与设置页本机引擎分组排版正常。
- **进程清理验证**：`--selfcheck` 与 `--ui-snapshot` 结束后均实测 `NO_ORPHAN_ENGINE`（`--parent-pid` kqueue 看门狗 + `stopSync` 生效）。期间发现并修复了一个多实例冲突隐患：同一进程内若存在两个 `LocalEngine` 共用测试 `dataDir` 会误杀对方子进程，现已按实例 UUID 隔离测试目录且 `cleanupStalePidFile` 只清理 `--parent-pid` 与 `--local-data-dir` 均匹配的子进程。
- **真实 Swift 生产导入链路端到端实测**（非沙箱、经 LaunchServices 启动，避免 TCC 把权限归属到外层 Electron 宿主导致崩溃）：
  - YouTube CC 链接 `https://www.youtube.com/watch?v=M7lc1UVf-VE` → `ok=true`，`imp_M7lc1UVf-VE` **240 句 / 40 小节全部带字幕**（`英文字幕对齐`），音频本地落盘；
  - B站无字幕链接 `https://www.bilibili.com/video/BV1YS4y1o7aq` → 自动走 `need_asr` → 4 段本机英文识别 162 词 → `ok=true`，`imp_BV1YS4y1o7aq` **18 句 / 3 小节全部带字幕**（`本机语音识别`）。这两门示例课保留在 `/Applications` 版本的书架中可直接体验（重新导入同一链接会覆盖更新，不会堆积重复条目）。
- **分发包独立核验**：zip 回解压与 DMG 挂载拷贝出的 App 均通过 `codesign --verify --deep --strict`；DMG 内含 `/Applications` 软链接；`env -i PATH=/usr/bin:/bin` 干净环境下内嵌 Python SSL、yt-dlp、deno 全部运行正常；包内 8 个 Mach-O 审计无任何非系统绝对动态库路径；`THIRD_PARTY_NOTICES.txt` 与 `licenses/` 齐全。最终 zip SHA-256 `b04c0fb7d67350a60e4308ee8a49504f8a6d0d230acb01b7c611b7154a782046`，dmg SHA-256 `7c6f4a1e39022c3085b3ac258ee2d8f283a21ac7e504ff2e9817720e35b65133`（另存 `docs/test-artifacts/sha256_v1.4.0.txt`）。
- **本机安装**：`v1.4.0 (6)` 已替换安装到 `/Applications/ParrotShadowingMac.app`，`codesign` 验证通过后已启动运行，本机引擎 `127.0.0.1:18765` 健康检查返回正常（目录含预置 764 门 + 2 门示例自定义课）。

## 历史实测记录（v1.3.1）

- **单元测试**：**31/31 通过**（原 24 项 + 新增 `SentenceBoundaryTests` 7 项：下一句紧贴时端点落在波谷、末词后 40ms 窄缝紧跟响亮笑声不吞尾也不越界、宽静音谷不误延、起点排除前句尾音、静音/超短输入安全回退、4ms 微淡化只改首尾、`tightSentenceRange` 无固定 padding）。Release 编译 **0 error / 0 warning**。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.3.1.log`）。新增两项针对切句与精剪片段播放器的实测断言全过：
  - 真实演讲首句 `"How are you?"` 物理精剪 WAV：切点 `[28427, 29532)`ms（`refined=true`，精确收在观众喊 "Good!" 之前的 29.532s 波谷），16kHz 采样数 17,680 与预期完全相等，末 20ms 能量 -24.4dB（低于峰值 -13.9dB 超 10dB）；
  - `prepareAndPlayClip` 播该 1105ms 片段，`endAbs=29532ms` 与 `cutEnd=29532ms` 毫秒级对齐，`onEnd` 正常触发一次且停播。原有 repeatRange 循环 2 轮、16k 抽取与 `.m4a` 导出断言亦全部 PASS。
- **包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.3.1.log`）。**19 张**截图 SHA-256 全唯一（`UNIQUE_HASHES=19`），`PAUSE_OK=true`（验证异步精剪期间点暂停不会延迟响起），13 项 `UI_FUNC_CHECK` 全 PASS（真实 AB 循环 `iterations=2`）。截图已归档到 [`docs/screenshots-v1.3/`](docs/screenshots-v1.3/) 并抽样目检确认排版正常；测试目录全部隔离在 `/tmp`。
- **本机安装**：`v1.3.1 (5)` 已替换安装到 `/Applications/ParrotShadowingMac.app`，通过 `codesign --verify --deep --strict` 并启动运行。

## 历史实测记录（v1.3.0）

- **单元测试**：**24/24 通过**（CoreTests 7 + WorkbenchTests 5 + 新增 IntervalAndPronunciationTests 12，覆盖半开区间重叠/B 排他、乱序句选与四态标签、循环外退出与区间内保留、手柄最小间距与预览点、字幕偏移钳制、去头静音 40ms pre-roll 不裁弱起音、内部停顿保留、WAV 编解码往返与重采样、词对齐漏读/近似/多读/大小写撇号归一、发音建议与语料音变联动、旧 `prefs.json` 向后兼容解码）。Release 编译 **0 error / 0 warning**。
- **包内 `--selfcheck`：PASS**（退出码 0，`docs/test-artifacts/selfcheck_v1.3.0.log`）。除原有云端 764 门课程、缓存、AVPlayer seek/解码与 repeatRange 循环外，新增两项真实物理截取检查通过：
  - `AVAssetReader` 抽取本地 `.m4a` 区间 1236ms → 实际 1235ms、19,770 个 16kHz 单声道采样、WAV 可完整读回（误差 1ms，不依赖 ffmpeg）；
  - `AVAssetExportSession` 导出 `.m4a` 片段时长 1.300s（预期 1.236s，容器帧对齐误差内，<0.6s 阈值）且文件校验有效。
- **包内 `--ui-snapshot`：PASS**（退出码 0，`docs/test-artifacts/ui_snapshot_v1.3.0.log`）。**19 张**真实窗口截图 SHA-256 全部唯一（`UNIQUE_HASHES=19`），`PAUSE_OK=true`，**13 项 `UI_FUNC_CHECK` 全部 PASS**（含真实 AB 循环 `iterations>=2`、三遍法第 1/3 遍字幕与通读预设、词对齐漏读+多读识别、乱序选句两步归一 `[2,4]`、确认后开启含句间停顿的多句 AB 循环、区间内拖动进度不改 A、`exitLoopAtStart` 清循环）。截图已逐张目检（修正窄区间 A/B 手柄重叠、三遍法高亮一致性）并归档到 [`docs/screenshots-v1.3/`](docs/screenshots-v1.3/)；测试数据与缓存目录全部隔离在 `/tmp`，未触碰真实 `Application Support/ParrotShadowing`。
- **本机安装**：`v1.3.0 (4)` 已替换安装到 `/Applications/ParrotShadowingMac.app` 并通过 `codesign --verify --deep --strict` 后启动运行。

## 未覆盖与已知边界

- 未做 Apple 公证（Notarization）与 Developer ID 签名；不支持 Intel Mac（如需 Intel 可自行源码构建 universal binary）。
- 跟读评分是**本地节奏/能量包络模型**，不是音素级发音准确度评测；v1.3.0 新增的词级 chips 来自系统 `SFSpeechRecognizer` 的词识别匹配（优先端侧，取决于 macOS 语言模型与口音清晰度），**同样不等于声素级发音评测**。自动化环境未代替真人做麦克风朗读（09 截图中的波形与词 chips 为明确标注「UI 冒烟演示数据」的合成演示数据），真人使用需授权麦克风与语音识别权限。
- 本机独立引擎默认未配置 LLM（`llm.configured=false`），三卡精讲默认走本地词库模板，因此「整句自然译文」只有填入真实 OpenAI 兼容 LLM 后才会由模型生成；本地模板展示逐词词义参考并明示非通顺译文。
- **预置 764 门课的音频可达性**：预置课字幕已全部内置本机，其中 64 门有 B站映射音源（国内直连可播），其余纯 YouTube 音源的预置课若本机网络访问不了 YouTube 且无代理，仍需要先在设置里配置「YouTube 网络代理」才能在线取流；而**自己导入的自定义课在导入完成后音频已存本机磁盘，永远离线可播**。
- **自定义链接导入边界**：不支持泛链接（非 YouTube/B站 网址会明确报错「暂只支持 YouTube…或哔哩哔哩…」）；B站 ASR 字幕质量依赖 macOS 系统英文语音识别模型（安静清晰的英文演讲效果最好，重背景音乐、多人重叠说话或非英文语音可能词序不准或识别失败，失败时会如实提示并可在系统设置开启「语音识别」权限后重试）；ASR 词内多词片段的时间按字符长度比例分配，整句区间来自真实识别 segment 起止。
- **签名与语音识别权限**：App 为 ad-hoc 签名，若用户从旧版本升级并修改过签名，macOS TCC 对「语音识别」的授权可能按 cdhash 绑定需重新允许一次；通过 Finder 正常双击打开（LaunchServices）时 App 是自身权限责任主体，不要从其它宿主 shell 里 `exec` 二进制调语音识别。
- 短语默认中文释义为本地词库逐词短释义拼接（如 `在 · 事实`），属于词义参考而非地道短语翻译，用户可在短语库「编辑」中自行修改补充。
- 桌面快捷键基于标准 Mac 键盘；当前安装包为 arm64。

## 开源致谢

内嵌本机独立引擎包含 **Python 3.12**（Python Software Foundation License）、**yt-dlp**（Unlicense）、**yt-dlp-ejs** 与 **Deno**（MIT License）。完整文本已随包放在 `Contents/Resources/local-engine/THIRD_PARTY_NOTICES.txt` 与 `licenses/` 目录。

本版本的自由精听工作台布局、右侧三页签、词下释义全文阅读器、AB 时间轴交互、三卡精讲字段结构与闪卡/成长体系灵感来自开源项目 [`TideSparrow/shadowing-english`](https://github.com/TideSparrow/shadowing-english)（MIT License）。原项目代码为 Flutter/Dart，本客户端全部界面与逻辑为 Swift/SwiftUI 独立原生重写，并按 Mac 桌面与现有后端能力做了适配。许可证原文见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
