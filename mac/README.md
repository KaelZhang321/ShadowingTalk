<p align="left">
  <img src="Assets/BrandLogo.png" width="88" align="left" alt="ShadowingTalk App Icon" />
</p>

# ShadowingTalk（鹦鹉跟读 Mac 原生版）

> **Shadow & Talk — 把每一句听透，再开口说出来。**
> 原生 SwiftUI / AVFoundation 实现的英语跟读与精听客户端（非 Electron / WebView），内置本机独立引擎，开箱即用，不依赖外部服务器。

| 项目 | 说明 |
|---|---|
| 当前版本 | **2.4.0**（`CFBundleVersion = 32`），最新 Release [`mac-v2.4.0`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.4.0) |
| 当前源码系统要求（非历史 v2.4.0 发布包） | **Apple Silicon（arm64）+ macOS 14.0 及以上**（不支持 Intel） |
| 应用包 / Bundle ID | `ShadowingTalk.app`（可执行文件 `ShadowingTalk`）/ `com.fubao.shadow.mac`（保持不变） |
| 默认数据来源 | **本机独立引擎**（仅监听 `127.0.0.1`，内嵌 Python 3.12 + yt-dlp + deno + 预置语料，无需另装 Python / ffmpeg / Node） |
| 远程服务端 | 可选模式，可在「设置 → 数据来源」切换（如 Android TV 使用的 `http://152.136.109.23:8765`） |
| 数据目录 | `~/Library/Application Support/ParrotShadowing`（与旧版 `ParrotShadowingMac.app` 共用，进度、收藏、SOE/LLM 配置自动继承） |

## Mac 本地自然语音（当前源码）

英文精讲、词卡、短语与复习发音统一使用 snapper 同款 Kokoro `af_heart` 自然女声；中文提示仍用系统声音。课程原声、录音及 server 文本导入 TTS 不变。当前源码最低 macOS 14；下面的历史发布包信息不代表本次已打包发布。

依赖随源码保存在 `Vendor/FluidAudio`（Swift 6 工具链、CoreML、静态 NemoTextProcessing macOS 库；许可证见该目录及 `THIRD_PARTY_NOTICES.md`）。模型不内嵌、不自动下载，不使用云服务。首次使用从 `~/Library/Application Support/Nexus/Assets/Kokoro-v1.0` 只读复制所需资源至 `~/Library/Caches/ParrotShadowing/Kokoro-v1.0`；可用环境变量 `SHADOW_KOKORO_MODELS` 指定相同目录结构的本地模型。需包含 `kokoro-82m-coreml/ANE` 的七阶段 CoreML、词表、默认声线与 `af_heart.bin`，以及 `kokoro` 下 G2P 编解码模型、词表和 `us_lexicon_cache.json`。完整兼容模型就绪后可离线合成；FluidAudio 强制 offlineMode，缺失/损坏资源不补下载而回退系统声音，Console 搜索 `[NaturalSpeech]` 查看具体路径与错误。缓存由系统清理后会重新从本地源复制，不改动 Nexus 原模型。

无声验证（不调用播放器；写 WAV 并检查 RIFF、单声道、24kHz 与时长）：`swift run --disable-sandbox ShadowMac --speech-probe /绝对路径/probe.wav`。失败返回非零且不系统播报。推理异步串行，快速切换作废旧请求，最多缓存 24 段 / 32MB 音频。打包脚本收集所有 SPM 资源 bundle 并签名内嵌 Mach-O；本次不执行打包或覆盖已安装 App，分发后运行仍需另行验收。

单个精讲段超过 2000 字符时回退系统声音，避免无界推理；模型内部长度限制或合成错误同样记录诊断后回退。当前自动测试仅覆盖路由和请求标识逻辑；实际扬声播放、快速切换与混合队列的人工听测尚未验收。

## 下载与安装

- **DMG（推荐）**：[ShadowingTalk-v2.4.0-macOS-arm64.dmg](https://github.com/KaelZhang321/ShadowingTalk/releases/download/mac-v2.4.0/ShadowingTalk-v2.4.0-macOS-arm64.dmg)（88,374,074 B）
  - SHA-256：`1482b7cebc6ae247300325969131c3f447f4f2ce357c4136d3400e05b95a0851`
- **ZIP**：[ShadowingTalk-v2.4.0-macOS-arm64.zip](https://github.com/KaelZhang321/ShadowingTalk/releases/download/mac-v2.4.0/ShadowingTalk-v2.4.0-macOS-arm64.zip)（82,065,673 B）
  - SHA-256：`e20f51dfe20aad44d4366f59a79727c5ac09f3356e9592bbbb63d9cda056b3c2`

打开 DMG 后把 `ShadowingTalk.app` 拖入 `Applications`（镜像内已带快捷方式）。所有历史版本永久保留在 [GitHub Releases](https://github.com/KaelZhang321/ShadowingTalk/releases)（`mac-v1.0.0`～`mac-v2.0.0` 等，不覆盖不删除）。

**首次打开**：本包为 ad-hoc 签名、未做 Apple 公证，如提示「无法验证开发者」，请右键 App →「打开」，或执行：
```bash
xattr -dr com.apple.quarantine /Applications/ShadowingTalk.app
```

**权限**：首次跟读录音、本机语音识别或无字幕链接导入时，系统会请求「麦克风」与「语音识别」权限，允许即可。从旧包名 `ParrotShadowingMac.app` 升级时建议移除旧包（Bundle ID 相同），避免 LaunchServices 关联混淆；数据与密钥均不会丢失。

## 核心功能

- **两种学习轨道 + 自由精听**：首页右上角唯一选择「七步跟读」或「100LS 原书五阶段」（盲听 → 中文字幕核对 → 英文字幕精学 → 片段听说循环 → 关字幕盲跟）；区间或点句工具可进入自由精听，AB 循环、单句循环、字幕偏移 ±3s 互不污染学习模式。
- **跟读与发音评测**：本地物理精剪 WAV（声学波谷切句，句尾不带下一句首词）；本地五维节奏评分 + 原声/录音双波形叠加 + 词级匹配回放；可选**腾讯云 SOE** 评测准确度/流利度/完整度与逐词色块（密钥仅存服务端私有目录，权限 `0600`）。
- **字幕与精讲**：英文 / 词下释义 / 中文 / 隐藏字幕；连读彩色标注（绿浪线连读、紫线变音、红尾标失去爆破）与词下中文短释义；右侧「重点单词 / 整句语法 / 连读精讲」离线即时精讲 + 可选 LLM「AI 深解 / 三卡精讲」（本机 Ollama、DeepSeek 或 OpenAI 兼容接口）。
- **课程管理**：收藏 ★、手动标记「正在学」小节、自动记录最近学习；首页与语料册按「在学 → 收藏 → 其他」优先排序，支持小节搜索、筛选与「我的学习书架」。
- **原视频舞台**：上方原视频（H.264 MP4 本机缓存、静音跟随音频主时钟、画面就绪才起播）+ 可调高度马赛克遮罩（遮挡硬字幕）+ 字幕小卡与底部全量控制区。
- **自定义链接导入**：在 App 内粘贴 YouTube / 哔哩哔哩链接即可导入学习；YouTube 自动对齐 CC/ASR 字幕，B 站等无字幕视频走本机 faster-whisper / macOS 语音识别生成字幕；封面与音频落盘，导入后永久离线可学。
- **完整开始 · 全课完整模式（v1.8.2）**：课程详情页紫色「完整开始（全课）」把整门课**合并成一个完整学习单元**（不再分小节）：一条覆盖完整视频的时间轴（00:00 到片尾）、一份合并全课所有字幕句的完整列表、一个独立学习进度。中途走完当前句自动接下一句，学到全课最后一句才弹整课总结；退出整课模式时按当前句自动回到对应小节。
- **学习后智能预取（v1.8.0）**：开始学某门课后，后台自动缓存本课音频到 Mac、服务端预下载音频并补齐中文，并按学习列表顺序预取后续课程的音频与字幕。课程详情页「学习素材与智能预取」卡片可查看进度与开关。
- **重新生成学习素材（v1.8.0）**：课程目录页可将英文字幕按**内置算法 / 本地 Whisper 模型 / 大模型语义断句**（本地 Ollama 或远端大模型）重新处理，并生成中文字幕与 **AI 精讲学习卡**。成果可**缓存到本地**（Mac 缓存立即生效）或**缓存到服务器**（持久化覆盖库，重启保留、电视端同步受益），也可推送到另一台远端服务器。临时填写的 Key 仅用于当次任务，不写日志、不改全局配置。
- **词汇与复习闭环**：点词查词卡（词根/例句/TTS）、生词本、短语闪卡间隔复习、十级 XP 成长徽章与同句录音历史，支持生词/短语/精讲导出 CSV/TSV。
- **FSRS-6 统一复习中心（v2.0.0）**：单词 / 短语 / 句子统一为 FSRS-6 记忆模型卡片，三档「不认识 / 模糊 / 认识」（快捷键 `1/2/3`），答错按间隔插回当轮队列；支持**出处预览**（不退出复习即可看上下文、听原句、跟读这一句）、生词一键加入与「同步 TV/Mac」（公网服务端 LWW + 墓碑合并，电视端复习页可直接拉取打分回写）。
- **一键跟读姿势（v2.0.0）**：一键进入「盲听遮罩 + 单句循环 + 0.75x」组合状态；手动改任一项自动退出并保留你的改动，支持临时揭晓当前句、切句自动重遮。
- **思维导图与时间轴大纲（v2.0.0）**：课程详情与练习页可打开横向结构导图（原生自绘节点卡片 + 贝塞尔连线，点击节点直接跳原句播放），支持切换时间轴大纲、AI 精编导图与导出大纲。
- **任意材料一键转课 + 全库搜句（v2.0.0）**：支持粘贴英文文本、TXT / Markdown / EPUB / SRT / VTT 与本地音视频转课（纯文本走 macOS 原生 TTS 合成音频并按句计时）；支持跨全库例句搜索、字幕中已收生词奶油黄原位高亮，以及导出「跟读留白练习包」（m4a + SRT）。
- **悬浮迷你播放器与 Prompt 自定义（v2.0.0）**：跨桌面置顶悬浮小窗（`NSPanel`，含跟读姿势 / 循环 / 语速控制）；「Prompt 功能卡片库」支持新建、编辑、试跑与 `{{sentence}}` 占位符，内置卡片可修改可恢复默认。右侧「精讲 / 对话」双页签支持针对当前句自由问答。
- **精讲工程护栏与战报分享（v2.0.0）**：精讲按原文 Hash 跨课复用（上限 1 万条），脏 JSON 自动修复；重生成默认窗口 20 句与调用成本预估、覆盖前保留最近 6 版快照，LLM 报错可一键复制脱敏诊断报告；跟读战报分享卡可导出 PNG。
- **多来源词典与词根词缀（v2.1.0）**：点词查词卡升级为统一词典卡——**Anki 内置词库（721 词）→ 扩展内置词条 → macOS 系统词典（本机牛津英汉双解：音标、词性、义项、双语例句）→ Google / DeepL 在线翻译 → AI 深度解析**；新增**词根词缀三色拆解、词根家族与可点击的相似/关联单词**，AI 分析会携带真实词典资料避免编造。DeepL Key 只存 macOS 钥匙串。
- **多词选择与精准收藏（v2.2.0）**：字幕卡与全文阅读均可点「选短语」连续框选多个单词，也可按住 Shift 连点首尾词；选中区间可试听、看整体释义、打开词卡 / AI 解析并加入短语库。**单词只进生词本与 SRS 单词卡，多词表达才进短语库与 SRS 短语卡**。
- **清晰词下释义（v2.2.0）**：常用口语精编释义 + 缩略词 / 不规则词形还原 + Anki / 扩展词库 + macOS 系统词典分层兜底；补充语境微调，固定搭配与意群显示整体英汉对应胶囊，例如 `good` 与 `morning` 都有独立中文，`good morning` 另显示「早上好」。
- **主窗与悬浮小窗互斥（v2.2.0）**：打开悬浮小窗即隐藏主大窗，关闭小窗自动恢复原主窗；任何时刻只展示一个学习窗口，点击 Dock 图标也不会意外同时弹出两窗。
- **macOS 内置 SQLite 统一存储（v2.2.0）**：学习进度、偏好、课程书架、生词、短语、FSRS 卡片、精讲、练习记录、Prompt、思维导图与课程缓存统一写入 `shadowing.sqlite`（WAL、参数绑定、事务）。首次启动先把旧 JSON 与 `shadow.*` 偏好备份到 `backups/pre-sqlite-*`，校验后才归档旧文件，原有 FSRS 进度原样保留。
- **首页添加链接即时响应（v2.2.1）**：修复嵌套导入状态未向根窗口发送变更通知的问题。现在停留首页点击「添加链接」会立即弹出输入窗口，粘贴链接、导入进度、错误和完成状态也会实时刷新，不再依赖切换页面触发更新。

## 界面预览

以下截图全部由 **v2.2.0 签名包**真实窗口渲染抓取（非旧版复用图），完整 **47 张**见 [`docs/screenshots-v2.2/`](docs/screenshots-v2.2/)。

<table>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/01_home.png"><img src="docs/screenshots-v2.2/01_home.png" width="420" alt="首页" /></a><br/><sub>首页 · 我的学习书架</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/03_course_detail.png"><img src="docs/screenshots-v2.2/03_course_detail.png" width="420" alt="课程目录" /></a><br/><sub>课程目录（完整开始 + 思维导图 / 大纲入口）</sub></td>
</tr>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/04_practice.png"><img src="docs/screenshots-v2.2/04_practice.png" width="420" alt="七步跟读主屏" /></a><br/><sub>七步跟读主屏（导图 / 悬浮小窗 / 跟读姿势入口）</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/22_ls100_video_mosaic.png"><img src="docs/screenshots-v2.2/22_ls100_video_mosaic.png" width="420" alt="100LS 与马赛克" /></a><br/><sub>100LS 原视频舞台、马赛克遮罩与逐句精讲</sub></td>
</tr>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/40_course_mindmap.png"><img src="docs/screenshots-v2.2/40_course_mindmap.png" width="420" alt="思维导图" /></a><br/><sub>思维导图 · 贝塞尔连线结构导览（v2.0）</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/45_review_fsrs_center.png"><img src="docs/screenshots-v2.2/45_review_fsrs_center.png" width="420" alt="统一复习中心" /></a><br/><sub>FSRS-6 统一复习中心 · 支持 TV/Mac 同步（v2.0）</sub></td>
</tr>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/41_prompt_library.png"><img src="docs/screenshots-v2.2/41_prompt_library.png" width="420" alt="Prompt 自定义" /></a><br/><sub>Prompt 自定义功能卡片库（v2.0）</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/42_material_import.png"><img src="docs/screenshots-v2.2/42_material_import.png" width="420" alt="材料转课" /></a><br/><sub>文本 / EPUB / SRT / 本地音视频一键转课（v2.0）</sub></td>
</tr>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/46_floating_mini_player.png"><img src="docs/screenshots-v2.2/46_floating_mini_player.png" width="360" alt="悬浮迷你播放器" /></a><br/><sub>悬浮迷你播放器 · 置顶小窗（v2.0）</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/44_report_card.png"><img src="docs/screenshots-v2.2/44_report_card.png" width="360" alt="跟读战报卡" /></a><br/><sub>跟读战报分享卡 · 可导出 PNG（v2.0）</sub></td>
</tr>
<tr>
<td align="center"><a href="docs/screenshots-v2.2/47_word_card_dictionary.png"><img src="docs/screenshots-v2.2/47_word_card_dictionary.png" width="360" alt="多来源词典卡" /></a><br/><sub>多来源词典卡 · 系统词典 / 词根词缀 / 关联词（v2.1）</sub></td>
<td align="center"><a href="docs/screenshots-v2.2/43_example_search.png"><img src="docs/screenshots-v2.2/43_example_search.png" width="360" alt="全库例句搜索" /></a><br/><sub>全库例句搜索 · 点句即播即练（v2.0）</sub></td>
</tr>
<tr>
<td align="center" colspan="2"><a href="docs/screenshots-v2.2/48_phrase_selection_gloss.png"><img src="docs/screenshots-v2.2/48_phrase_selection_gloss.png" width="720" alt="多词选择与词下释义" /></a><br/><sub>多词选中高亮 · 逐词中文 + Good morning 整体对应「早上好」（v2.2）</sub></td>
</tr>
</table>

## v2.4.0 更新摘要（账号云同步 / 词卡语音 / 界面精简 / 中文字幕修复）

- **账号体系与学习进度云同步**：左侧栏新增「登录 / 注册账号」入口，设置页新增「账号与云同步」分组，支持邮箱注册/登录、立即同步、从云端恢复与退出登录；登录后本地学习数据变化会自动上传（12 秒防抖），同步范围包含学习进度、完成小节、专注时长、评分记录、课程收藏/在学章节、成长账本、100LS 档案、生词、短语库、旧复习队列、FSRS 卡片、录音成绩历史与精讲库。
- **服务端账号接口**：云端新增 `/api/auth/register`、`/api/auth/login`、`/api/auth/logout`、`/api/auth/me`、`GET/POST /api/sync/progress`；密码使用 PBKDF2-HMAC-SHA256 加盐哈希，令牌服务端仅存 SHA-256 摘要，账号库 `accounts.sqlite` 权限 `0600`；Mac 端登录令牌保存在 macOS 钥匙串。接口与快照 schema 已写入 `docs/ACCOUNT_SYNC_API.md`，供后续 iOS 同步复用。
- **词卡发音升级**：美音/英音音标与每个例句都补齐喇叭按钮；底部按钮默认「播放发音（美音）」。系统语音回退改为优先现代声线（美音 Samantha/Ava 等、英音 Daniel 等），排除 Albert / Bad News / Bubbles 等老式趣味声线；Kokoro 仅用于美音，英音直接走系统英式声线；划词浮窗与查词弹窗打开时默认自动朗读一次英文。
- **学习页界面精简**：评分统一只保留右侧顶部评分卡（全屏模式仅字幕栏保留精简徽章），移除字幕栏黄徽章、句卡头部分数、句卡内「本句成绩」重复分数、状态栏与提示条中的重复分数文案；移除字幕栏和全文阅读器里冗余的「划词」「选短语」按钮，拖拽划词与 Shift+连点选多词仍然可用。
- **中文字幕修复**：英文字幕下方中文字幕默认开启；对有 `zh` 缺失的语料会先合并服务端已有译文，仍缺失时自动触发本机中文字幕生成并回填；加载前显示补齐提示，不再显示一行空白占位。
- **验证**：`swift test` **170/170 PASS**；服务端 `unittest` **32/32 PASS**；公网账号接口注册/登录/上传/拉取/旧版本拒绝/登出联调通过；Release arm64 构建并与 `/Applications/ShadowingTalk.app` 同步。

## v2.3.5 更新摘要（英文字幕下可选中文翻译）

- 英文字幕 / 词下释义模式下方可附带中文字幕翻译：默认关闭，可在舞台字幕底栏「中文翻译：开/关」、字幕弹窗或全屏字幕菜单中开启，开关状态持久化。
- 开启后舞台英文字幕区自动增加中文行高并支持滚动；右侧逐句句卡英文下方同步显示中文译文。

## v2.3.4 更新摘要（句卡工具折叠 + 左右栏自适应）

- 右侧逐句句卡工具分组折叠：默认只显示「更多工具」、一键收藏星标、已激活状态（循环中/复习中）与「···」菜单；点击「更多工具」展开词下释义 / 循环本句 / AI 深解，句卡更紧凑。
- 左右栏按窗口宽度自适应：≥1400pt 左栏 66% / 右栏 34%，1100–1399pt 左栏 60%，<1100pt 左栏 55% 并同步收窄页边距与栏间距；右栏始终保留最小可读宽度。

## v2.3.3 更新摘要（字幕区手动拖拽调宽高 + 学习页 UX）

- 舞台字幕功能区支持手动拖拽调整宽高：顶部手柄上下拖动调高度，左右边缘手柄左右拖动调宽度；全屏与普通模式同步，持久化记忆，隐藏字幕后自动收起。
- 双击手柄或点击底栏「复位」图标可恢复默认宽高；悬停手柄显示对应拖拽光标与提示。
- 右侧逐句精听新增句子搜索（实时过滤）与「只看音变句」快捷开关，长小节可快速定位目标句；无匹配时提供一键清除筛选。
- 手动拉高字幕后，英文字幕区扩展为可滚动多行；中文幕解除 3 行限制。

## v2.3.2 更新摘要（语音时长证据校准连读标注）

- **语音时长证据**：利用 ASR/强制对齐的逐词起止时间（`WordItem.t` / `e`）计算词间静音间隔与实际词长，与 CMU 音素规则融合。
- **停顿断连**：词间明显停顿（约 ≥120ms）时抑制跨停顿的辅元连读、同化与不完全爆破误标，并在字幕词间显示灰色停顿竖线、图例新增「语音停顿断连」。
- **紧连确认**：词间间隙 ≤50ms 的连读/同化/失爆提升置信度并写入语音证据（tooltip 与精讲拆解显示「语音紧连：Xms」）。
- **语音弱读**：虚词实际发音时长显著短于本句语速预期时自动标弱读并显示实际时长；否定/强调词不自动弱读。
- **安全回退**：旧语料无词尾时间 `e` 时完全回退纯音系规则，不因缺时间戳抑制标注。
- **验证**：`swift test` **168/168 PASS**（新增紧连/停顿/旧语料回退/时长弱读测试）。

## v2.3.1 更新摘要（100LS 97 遍暂停/切句）

- 97 遍整节播放中按空格：暂停并保持当前句与音频位置，不再跳回第一句；再次按空格从暂停处继续。
- 97 遍（及第 1/2/3/4 阶段）按 ←/→ 切句后自动开始播放当前句，无需再按空格才会出声；单句暂停/结束后按空格重听当前句，不再掉回整节第一句。
- 切句时清理旧整节播放与暂停状态，避免旧音频恢复导致位置错乱；单句播放不增加整节 97 遍计数。

## v2.3.0 更新摘要（翻译详情 / 划词 / 本地语音 / SOE / 连读）

- **查词详解升级**：单词弹窗接入有道词典（释义、音标、搭配、双语例句、同根词、词形、词源、英文释义），释义按词性/义项换行；本机词典仅在无网络/有道不可用时兜底。
- **划词翻译**：字幕、右侧逐句卡、全文阅读器支持鼠标拖选（蓝色选区）→ 翻译浮窗；目录页与静态文本走系统原生选择；支持 `⌥D` 划词、`⌥G` 语法纠错、`⌥V` 剪贴板翻译、`⌥S` 截图取词；基于 Harper 离线语法检查 + 可选 LanguageTool。
- **本地语音模型管理**：设置支持 Kokoro 本地神经语音检测/下载/取消/移除、Heart / Michael 声线切换与试听；旧 Nexus 模型目录可直接复用或迁移。
- **腾讯云 SOE 服务端化**：SOE 评测由 `152.136.109.23:8765` 服务端代理，密钥只保存在服务器端；Mac 启动后无需配置即可在录音后自动出分。
- **口语评分修复**：自适应人声门限、发声帧平均音量、有效发声跨度完整度、节奏底分校准，解决低音量/首尾静音导致不出分或分数异常偏低；评分卡显示分项明细。
- **连读标注升级**：内置 CMU Pronouncing Dictionary（`cmudict.dict`），按真实音素判定辅元连读、t/d/s/z + /j/ 同化、失去爆破、词内闪音；修正哑音 e、/ŋ/、/dʒ/、silent b、the apple、an hour、this use 等误标。
- **本地视频与后端**：新增本地视频上传/字幕重建/同步、100LS 97 遍逐次计数与暂停位置保持、修复重复「下一阶段」按钮；服务端补齐视频同步、本地导入与 `/api/soe/*` 接口。
- **验证**：`swift test` **166/166 PASS**；已同步 `/Applications/ShadowingTalk.app`（2.3.0 / build 25）。

## v2.2.1 更新与验证（首页添加链接修复）

- **根因与修复**：`CustomImportModel` 是嵌套的独立 `ObservableObject`，其 `isPresented` 变化此前不会通知观察 `AppState` 的根窗口，导致首页点击后状态已打开但 UI 不刷新。现通过 Combine 转发变更，首页弹窗与导入全过程状态均实时响应。
- **针对性回归**：`20_import_link` 不再先切换学习页，而是始终停留首页，仅触发共享导入模型；断言真实 sheet 窗口出现，并验证关闭弹窗不会启动后台导入。
- **完整验证**：`swift test` **118/118 PASS**；`--ui-snapshot` **47 屏 47 唯一哈希 PASS**；`--mode-audit` **60/60 PASS**；`--selfcheck` **26/26 PASS**；arm64 / macOS 13+ / ad-hoc 深度签名通过。日志见 `docs/test-artifacts/*v2.2.1*`。
- **真实实装**：已安装并运行 `/Applications/ShadowingTalk.app`（2.2.1 / build 24），包内 1.6.0 引擎正常；真实 SQLite `integrity_check=ok`，`blow / grit / perseverance` 3 个生词与 3 张 SRS 单词卡保留，短语库仍为空。旧应用完整备份在 `~/.Trash/ShadowingTalk-v2.2.0-backup-20261229-171404.app`，详见 `docs/test-artifacts/install_v2.2.1.txt`。

## v2.2.0 更新与验证（多词学习 + SQLite）

- **四项需求完整落地**：字幕多词框选 / Shift 范围选择与单词短语精准分流；悬浮小窗和主大窗双向互斥；逐词短义 + 固定搭配整体对应；客户端业务数据统一迁移到 macOS 系统 SQLite3。包含 v2.1.1 的单词误入短语库修复。
- **迁移安全**：首次启动先把旧 JSON、`shadow.*` 偏好与课程缓存备份到 `backups/pre-sqlite-*`，校验备份字节一致后才归档原件；已有 SRS 卡片不重建，FSRS 进度原样保留。内嵌 Python 引擎的服务端进程文件格式不改。
- **自动化验证**：`swift test` **118/118 PASS**；`--ui-snapshot` **47 屏 47 唯一哈希 PASS**（新增 `48_phrase_selection_gloss`、互斥窗口与 SQLite 断言）；`--mode-audit` **60/60 PASS**；`--selfcheck` **26/26 PASS**。`codesign --verify --deep --strict` 通过，arm64 / macOS 13+。
- **真实实装验证**：已安装 `/Applications/ShadowingTalk.app`（2.2.0 / build 23）。真实生词 `blow / grit / perseverance` 3 行、SRS 单词卡 3 张全部保留，`id / kind / front / dueDay / stability / difficulty / reps / lapses / updatedAt` 逐项一致，`done / last / scores` 进度一致；SQLite `integrity_check=ok`，包内 1.6.0 引擎正常。详见 `docs/test-artifacts/install_migration_v2.2.0.txt`。
- **备份位置**：旧应用 `~/.Trash/ShadowingTalk-v2.1.1-backup-20261229-164401.app`；手工旧数据 `backups/manual-pre-v2.2.0-20261229-164401`；自动迁移备份 `backups/pre-sqlite-1798534093`。

## v2.1.0 更新与验证（词典体系迁移整合）

- **来源**：按你的要求，先把本机 `snapper`（KaelTalk，`~/WorkSpaces/OrcaProjects/Kael-Hal3000/snapper`）已开发完成的词典实现读透，再迁移进 ShadowingTalk，而不是重造一套。迁移了 `DictionaryDefinitionFormatter`（系统词典原始文本 → 音标/词性/义项/双语例句）、`WordMorphologyEngine`（50+ 希腊拉丁词根族、前后缀规则、同根关联词）、DCS/NLTagger 查询与词形逻辑、`IPALexicon`（37 条）与 `miniGlossary`（22 条）、Keychain 密钥存储。
- **新增编排与联网能力**：`ShadowCore/WordInsight.swift` 统一聚合 Anki / 扩展词条 / 系统词典并标注来源；**DeepL**（按 `:fx` 自动选 api-free 端点）与 **Google 免费翻译**（本机实测可用）按需补充，绝不覆盖本机权威释义；**AI 深度解析**提示词附带真实词典与词根上下文，禁止编造。
- **界面**：词卡新增来源徽标、「词根词缀 · 关联单词」（可点击连续查词）、「macOS 系统词典 · 义项与例句」（多义项去重、领域标签、超 3 条展开），「AI 深度解析 / 在线翻译」固定在底部操作区；设置新增「词典与翻译」分组管理提供方与 DeepL Key。Theme 完全沿用现有设计。
- **验证结论**：新增 14 项词典单测，全量 `swift test` **111/111 PASS**；`--selfcheck` PASS、`--mode-audit` **60/60 PASS**、`--ui-snapshot` **46 屏 46 唯一哈希 PASS**（新增 `47_word_card_dictionary` 与 3 项 v2.1 断言）；已实装 `/Applications`（2.1.0 / build 21），`progress.json` / `phrases.json` / `vocab.json` 安装前后哈希完全一致。日志见 `docs/test-artifacts/*v2.1.0*`。DeepL 需你自备 API Key 才能实际调用（无 Key 时给出明确引导），Google 免费翻译已实测返回正确中文。

## v2.0.0 更新与验证

- **功能范围**：一次交付产品方案中的 P0（FSRS-6 统一复习与出处预览、一键跟读姿势、精讲词卡星标与右侧「精讲 / 对话」双 Tab、跨课 Hash 复用与 JSON 容错、成本闸门与快照备份、脱敏 AI 诊断报告）、P1（多格式材料转课、全库例句搜索与已收生词高亮、Prompt 自定义库）与 P2 核心项（原生自绘思维导图与 AI 精编导图、跟读战报卡 PNG 导出、悬浮迷你播放器、TV「Mac 同步」复习页）。
- **两处方案替代说明**：① 思维导图采用原生 SwiftUI/Canvas 自绘横向贝塞尔导图（不引入第三方导图库），并保留时间轴大纲切换；② KTV 视频导出以零 ffmpeg 依赖的「跟读留白练习音频包（m4a + SRT）」替代落地。
- **验证结论**：`swift test` **97/97 PASS**（含 FSRS-6 与 Python 参考向量一致性测试，修正了 Mac 端漏乘 easy bonus 的问题）；服务端 Python 单测 **21/21 OK**、隔离本机引擎端到端 **9/9 PASS**（真实 TTS 转课、m4a/SRT 导出、原声 Range 播放）；TV 单测 **66/66 PASS** 且 APK 编译签名通过；签名包 `--selfcheck` PASS、`--mode-audit` **60/60 PASS**、`--ui-snapshot` **45 屏 45 唯一哈希 PASS**。
- **部署与实装**：已实装 `/Applications/ShadowingTalk.app`（2.0.0），拉起包内 Python 3.12.12 引擎并验证 `/api/srs` 可用，`progress.json` / `phrases.json` / `vocab.json` 哈希前后不变；云服 `152.136.109.23:8765` 增量上线 `/api/srs`（LWW + 墓碑）与 `/api/search` 并实测通过。TV 端因测试电视当前不在同一局域网（`192.168.31.149` 不可达）未能实机安装，APK 已构建于 `tv/dist/shadowing-tv.apk`。日志见 `docs/test-artifacts/*v2.0.0*`。

## 版本简史

历史版本的详细测试日志与包哈希可在对应 Release 页面及 `docs/test-artifacts/` 中查阅。

| 版本 | Release | 核心变化 |
|---|---|---|
| 2.2.1 | [`mac-v2.2.1`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.2.1) | 修复首页「添加链接」点击无弹窗；嵌套导入状态实时驱动界面，新增停留首页的真实 sheet 回归断言 |
| 2.2.0 | [`mac-v2.2.0`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.2.0) | 字幕多词框选与单词/短语精准分流、悬浮小窗与主窗互斥、词下释义与整体英汉对应升级、macOS 内置 SQLite 统一存储与旧数据安全迁移 |
| 2.1.0 | [`mac-v2.1.0`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.1.0) | 迁移整合 snapper 词典：macOS 系统词典结构化义项、Google/DeepL 在线翻译、AI 结合真实词典分析、词根词缀与同根关联词、DeepL Key 钥匙串 |
| 2.0.0 | [`mac-v2.0.0`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v2.0.0) | FSRS-6 跨端统一复习、一键跟读姿势、思维导图与大纲、多格式材料转课、全库搜句与生词高亮、悬浮迷你播放器、Prompt 自定义、战报卡与留白练习导出 |
| 1.8.2 | [`mac-v1.8.2`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v1.8.2) | 「完整开始」改为真正不分小节的整课完整模式：合并为一条完整时间轴、一份完整字幕、一个学习单元（取代 1.8.1 的分节切换方案） |
| 1.8.1 | [`mac-v1.8.1`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v1.8.1) | 课程详情页「完整开始（全课）」模式：全部小节按顺序完整连练、自动衔接下一节 |
| 1.8.0 | [`mac-v1.8.0`](https://github.com/KaelZhang321/ShadowingTalk/releases/tag/mac-v1.8.0) | 学习后智能预取、重新生成学习素材（本地/远端模型、本地/服务器缓存）、0.8s 假分段根治 |
| 1.7.0 | `mac-v1.7.0` | 更名 ShadowingTalk、新绿鹦鹉图标与包名，数据目录与偏好无缝继承 |
| 1.6.7 | `mac-v1.6.7` | 课程收藏、「正在学」章节标记、最近学习标识与首页三档优先排序 |
| 1.6.6 | `mac-v1.6.6` | 31 门长课补全全文逐句字幕（消除前 3 节预览截断）、详情目录重做与中文缓存回填 |
| 1.6.5 / 1.6.4 | `mac-v1.6.5` · `mac-v1.6.4` | 原视频画面就绪再播不抢跑；中文字幕就绪闸门、短句尾界收紧、词下中文与连读标注、三块离线精讲 |
| 1.6.3 / 1.6.2 | `mac-v1.6.3` · `mac-v1.6.2` | 左侧播放自动驱动右侧逐句跟播高亮；跨模式切换、录音状态机与 100LS 阶段纯净性全面修复 |
| 1.6.1 / 1.6.0 | `mac-v1.6.1` · `mac-v1.6.0` | 右侧单句按钮即时反馈与录音闭环；字幕管线升级、100LS 原书五阶段、AI 深解与腾讯云 SOE |
| 1.5.0 | `mac-v1.5.0` | 自定义课封面本机化、原视频舞台 + 可调马赛克、初版 100LS 模式 |
| 1.4.0 | `mac-v1.4.0` | 内置本机独立引擎（零外部依赖），支持 YouTube / B 站链接导入与 B 站本机 ASR 字幕 |
| 1.3.1 / 1.3.0 | `mac-v1.3.1` · `mac-v1.3.0` | 声学波谷切句 + 采样级物理精剪 WAV 根治句尾多音；AB 半开区间模型、三遍法与波形词对齐对照台 |
| 1.2.0 / 1.1.0 / 1.0.0 | `mac-v1.2.0` · `mac-v1.1.0` · `v1.4.0` | 桌面端 UI 重构；自由精听工作台、AB 时间轴、词下释义、三卡精讲、短语闪卡与成长体系；首个 Mac 原生版 |

## 键盘快捷键

输入框聚焦或弹窗打开时不拦截全局快捷键。

| 按键 | 作用 | 按键 | 作用 |
|---|---|---|---|
| `Space` | 主控（播放/暂停/下一步/录音结算） | `A` | 开关当前句 AB 循环 |
| `←` / `→` | 上一句 / 下一句 | `[` / `]` | 设 A 点 / 设 B 点 |
| `R` | 重听本句原声 | `,` / `.` | 位置 ±3 秒微调（自由精听/AB） |
| `S` | 跟读录音（保持当前步骤） | `L` | 自由精听单句循环 / 七步遍数设置 |
| `C` / `G` | 开关字幕 / 循环字幕模式 | `P` | 打开当前句精讲 |
| `⌘⇧B` | 一键跟读姿势（盲听+循环+0.75x） | `⌘⇧M` | 开关悬浮迷你播放器 |
| `⌘⇧G` | 打开思维导图 / 时间轴大纲 | `⌘⇧F` | 全库例句搜索 |
| 复习卡片流中 `1` / `2` / `3` / `Space` | 不认识 / 模糊 / 认识 / 显示答案 | 菜单栏「学习工具」 | Prompt 库、材料导入、战报卡 |

## 代码架构与数据存储

```text
mac/
├── Sources/ShadowCore/       # 纯逻辑库（可单测）：Models / Steps / ModePolicy / LS100 / IntervalModel /
│                             #   SentenceBoundaryRefiner / PronunciationSupport / SubtitleCoach / CourseLibrary
│                             #   CoursePrefetchPlanner / Growth / AppDatabase（系统 SQLite3）/
│                             #   WordGlossEngine / PhraseSelection / Resources/anki_deck.json（721 词条）
├── Sources/ShadowMac/        # 原生 GUI：AppState / PracticeSession / LocalEngine / CustomImportModel /
│                             #   CoursePrefetchManager / AudioEngine / SentenceClipBuilder / VideoStageView /
│                             #   MaterialAPIModels / Views/（含 CourseDetailView、CoursePrefetchCardView、
│                             #   RegenerateMaterialView 等）/ SelfCheck / ModeAudit / UISnapshot
├── Tests/ShadowCoreTests/    # 118 项 XCTest 单元测试
├── tools/                    # build_app.sh / prepare_local_engine.sh / stage_local_engine.py / package_artifacts.py
└── Package.swift
```

- 学习数据：`~/Library/Application Support/ParrotShadowing/shadowing.sqlite`（macOS 系统 SQLite3，WAL；`settings` / `state_blobs` / `vocab` / `phrases` / `srs_cards` / `lessons` / `attempts` 等表，录音仍在 `recordings/`）。首次升级的旧 JSON 与偏好先完整备份到 `backups/pre-sqlite-*`，再事务迁移并归档；内嵌 Python 引擎自身的服务端进程文件格式不在本次客户端存储改造范围内。
- 本机引擎数据：`ParrotShadowing/local_engine/`（`custom_courses.json`、`media/` 本地音频、`video/` 原视频、`covers/` 封面、`course_overrides.json` 重生成覆盖库、`soe_config.json` 私有密钥 `0600`）。
- 本机缓存：`~/Library/Caches/ParrotShadowing/`（课程 JSON 与音频缓存）。
- 测试隔离：`--selfcheck` / `--mode-audit` / `--ui-snapshot` 使用 `/tmp` 独立目录，不触碰真实用户数据。

## 从源码构建与测试

需要 Xcode（Swift 5.9+）；**仅构建机**额外需要 `uv` 与一次联网下载 Python 运行时/yt-dlp/deno（缓存在 `mac/.cache/local-engine/`，不入 git）。最终用户安装成品包无需这些工具。

```bash
cd mac
swift test --disable-sandbox     # 外层沙箱需加 --disable-sandbox
./tools/build_app.sh             # Release 构建 → 内嵌引擎 → ad-hoc 签名 → dist/ 下 zip + dmg

# 包内二进制串行自检（不触碰用户数据）
APP=dist/ShadowingTalk.app/Contents/MacOS/ShadowingTalk
"$APP" --selfcheck               # 引擎/导入/音频缓存/AVPlayer/原视频像素帧解码自检
"$APP" --mode-audit              # 60 项模式切换、跟播、字幕与画面就绪闸门集成断言
"$APP" --ui-snapshot             # 47 屏真实 GUI 截图 + 功能冒烟（输出 /tmp/parrot_ui_shots）
```

## 已知边界

- 未做 Apple 公证与 Developer ID 签名；仅支持 arm64。
- 本地五维评分与 `SFSpeechRecognizer` 词匹配反映节奏和识别词差异，**不等同于声素级发音评测**（精确发音评测请开启腾讯云 SOE）。
- 中文字幕与 AI 精讲依赖本机 Ollama（推荐 `hy-mt2:latest` 翻译、`qwen2.5:14b` 对话）或已配置的远端 LLM；未配置 LLM 时三卡精讲回退为本地模板（逐词词义参考，不伪造整句译文）。
- 预置课程中无 B 站映射音源的纯 YouTube 课程需要本机网络可访问 YouTube（可在设置中配置引擎代理）；自己导入的自定义课程音频已落盘，永久离线可播。
- 自定义链接导入仅支持 YouTube 与哔哩哔哩；B 站无字幕识别质量取决于音频清晰度与 macOS 语音识别模型。

## 开源致谢与许可

- 界面与功能理念参考 [`TideSparrow/shadowing-english`](https://github.com/TideSparrow/shadowing-english)（MIT License），全部界面与逻辑以 Swift/SwiftUI 原生重写。许可证原文见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
- 内嵌本机引擎包含 **Python 3.12**（PSF License）、**yt-dlp**（Unlicense）、**yt-dlp-ejs** 与 **Deno**（MIT License），许可证随包附于 `Contents/Resources/local-engine/`。
- 源码采用 MIT 协议；课程标题、封面、字幕与音频归原作者及平台所有，本项目不重新分发其内容。
