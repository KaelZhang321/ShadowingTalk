# 鹦鹉跟读 iOS · Parrot Shadowing 2.3（v2.3.0）

iOS 17+，原生 SwiftUI / AVPlayer / AVKit (PiP) / AVFoundation / ActivityKit / AppIntents / UserNotifications / Keychain，集成裁剪版 FluidAudio（Kokoro-82M CoreML 离线神经语音）。

## 2.0+ 真机实拍截图

| 浅色首页（Light Edition） | 深色首页（Dark Mode） | 跟读工作台入口 |
|:---:|:---:|:---:|
| ![Today Light](docs/screenshots-v2.0/01_today_light.png) | ![Today Dark](docs/screenshots-v2.0/02_today_dark.png) | ![Practice Studio](docs/screenshots-v2.0/03_practice_studio.png) |
| **学习库（3:4 海报网格）** | **沉浸式训练台（97 遍分段）** | **个人中心与 Kokoro 模型** |
| ![Library](docs/screenshots-v2.0/04_library_grid.png) | ![Workbench](docs/screenshots-v2.0/05_workbench.png) | ![Profile](docs/screenshots-v2.0/06_profile.png) |

### v2.1 – v2.3.0 路线图全面落地（P0 + P1 + P2）
- **v2.3.0（P2 · build 42）**：
  - **后台断点续传下载**（`BackgroundDownloadManager`）：`URLSessionConfiguration.background` + `resumeData` 持久化断点恢复 + 字节长度/SHA-256 强制校验。
  - **每日本地智能提醒**（`ReminderManager`）：`UNUserNotificationCenter` 定时提醒，当日达标且 FSRS 到期为 0 时自动跳过不打扰。
  - **多设备会话与令牌轮换**：服务端新增 `GET /api/auth/sessions`、`POST /api/auth/sessions/revoke`、`POST /api/auth/rotate-cloud-token`，iOS 账号页支持查看已登录设备、单台/全部下线与云端访问令牌轮换。
  - **Mac 端一键「发送到手机」**（`SendToPhoneService`）：Mac 课程详情页新增「发送到手机」按钮，一键上传字幕、词级时间、连读标注、预置 AI 精讲与媒体文件至 Cloud v1。
- **v2.2.0（P1 · build 41）**：
  - **FSRS-6 科学复习与跨端同步**：完整移植 Mac/服务端 21 参数 FSRS-6 算法；复习页支持「今日到期 (FSRS)」与「全部自由回顾」切换、三档间隔预览与跨端队列同步。
  - **iOS AI 精讲**（`AIService`）：优先读取随课预置精讲，支持在线 `POST /api/ai` 生成句型与单词语境拆解并本机离线缓存（无客户端 API Key）。
  - **MP4 原视频画面与画中画（PiP）**（`VideoStageView`）：视频课程支持「音频核心 / 视频与画中画」无缝切换，支持 `UIBackgroundModes: audio` 与系统原生 PiP。
- **v2.1.0（P0 · build 40）**：
  - **跨端双向同步与冲突选择**（`CloudSyncEngine` + `CloudSyncManager`）：接入 `GET/POST /api/sync/progress`，无损保留 Mac 进度字段，100LS 累计遍数取最大值不回退，支持 30 天删除墓碑与首页/账号页多设备进度差异选择。

### v2.0.0 核心升级（build 27–39）
- **完整双主题设计系统**：`AppTheme.swift` 统一 Light Edition（雾白 `#F5F7FA` + 青绿 `#0891A5` + 柔和紫 `#8B7CF6`）与 Dark Mode（深空 `#080B12`），支持高对比度与减少动效。
- **沉浸式训练台与动效体系**：`PracticeViewModel` 架构解耦、高频 `PlaybackClock` / `RecorderMeter` 叶子化隔离；新增可拖动液态透镜进度条、36 柱真实音频波形 + 一键 A/B 连播对比、97 遍全文/分段切换、100LS 遍数达标提醒与单遍重听、SOE 取消评测、七步 7 套视觉特征。
- **物理动效与零卡顿**：升级 Bézier 缓动与弹簧曲线（`AppMotion`）、`RollingNumberText` 滚动数字、`SlidingPillBar` 弹簧滑动胶囊、表达回顾卡片堆叠拖拽与阈值触感、12MB 词库后台预加载 + O(1) 索引、`SystemSpeechPool` 单例复用。
- **账号自动绑定云库**：移除手动“私人资料库”配置，登录后自动获取每用户专属 `cloud_token`；注册 `shadowingtalk://practice` 灵动岛直达与 4 条 Siri AppIntents 快捷指令。
- **本地 Kokoro-82M 离线语音**：支持 HuggingFace 官方源与国内镜像 `hf-mirror.com` 自动探测、补齐 `KokoroVocoder_v2.mlmodelc` 校验；iOS 27 提供实验性开启开关 + 崩溃自动熔断保护。
- **后续产品规划**：详见 [IOS_ROADMAP_PRD.md](../docs/ios/IOS_ROADMAP_PRD.md)（v2.1 P0 跨端进度与收藏同步 → v2.2 P1 FSRS-6 / AI 精讲 / 视频画面 → v2.3 P2 后台续传 / 提醒 / 设备管理）。

---

## 历史演进记录（0.4 – 0.11.2）

## 1. 生成并打开工程

在仓库根目录运行：

```sh
xcodegen generate --spec ios/project.yml
版本为 `0.9.0`（build 10）。团队 `AS9G43Y439`，Bundle ID `com.kael.shadowingtalk.ios`，最低 iOS 17.0。
```

版本为 `0.6.0`（build 7）。生成工程与构建输出由 `ios/.gitignore` 忽略。真机配置：Team `AS9G43Y439`，bundle id `com.kael.shadowingtalk.ios`；本机已安装到 Luna_iphone，不提供通用签名安装包。

## 2. 配置真实私人资料库

1. 按 `server/cloud/README.md` 部署独立 Cloud v1 服务（本机已有 LaunchAgent `0.0.0.0:8091` 与远端 `https://152.136.109.23`），配置 `SHADOW_CLOUD_TOKEN`。用 `python3 tools/mac_library_export.py --server <地址> [--allow-insecure-local]` 从 Mac SQLite `video_cache` + `local_engine/media` 导出真实课程与词级/连读标注。
2. App「我的 → 私人资料库」填写**根地址**（不带 `/api` 或子路径；可用“填入服务器 / 填入局域网”快捷按钮）和 Bearer 令牌，使用「保存并真实测试」触发真实连接检查。局域网地址需开启“允许局域网 HTTP 开发连接”，首次会触发 iOS 本地网络授权。令牌写 Keychain，不写 manifest、媒体 URL 或日志。未保存的输入不会改变正在生效的连接。私人单库不是多用户账号系统。
3. 在「课程」刷新、搜索或筛选（全部 / 在学 / 已下载 / 来自 Mac），进入详情下载媒体。下载状态来自真实任务：进行中可取消、校验中、失败后重试。仅前台 URLSession download task；保持 App 打开，离开 App、锁屏或终止不保证继续，没有后台任务、断点续传或系统下载承诺。
4. 文件通过实际字节长度与 SHA-256 校验后加入离线库。断网后从「今天」继续或从「课程 → 已下载」打开快照，AVPlayer 读取本机文件，无需 Mac 在线。旧快照不会混用云端新字幕或新时间轴；更新下载期间旧快照仍可学习。「我的 → 存储与离线资料」显示实时条数与容量，可逐项移除本机下载，不删除服务器内容或学习进度。

HTTP 默认拒绝。显式开发开关仅允许私网/回环 IP 字面量；拒绝公网 HTTP、localhost、.local，避免域名指向公网。Info.plist 仅 `NSAllowsLocalNetworking`，没有 `NSAllowsArbitraryLoads`。**具体 iOS ATS 对 IP 的运行行为尚未实机验证，HTTP 如被系统阻止请使用受信 HTTPS，不降低全局 ATS。** 手机的 127.0.0.1 不是 Mac。

## 3. 已落地范围（0.4）

- **视觉与布局**：03 色板（含深浅色）、练习舞台渐变 `#0E1F1D → #18332F`、New York 系统衬线英文句、Rounded 数字、Dynamic Type 上限与 `大字号` 设置、20/16 页边距、阅读最大宽 560、状态文字不依赖颜色、按钮/卡片/舞台/徽标圆角与 0.5pt 细线。
- **今天**：顶部联动状态行（当前只显示本机模式）与真实连接状态；继续卡按资源门控；「本机表达回顾」入口；最近课程与「已下载」筛选直达；无课程首次引导，不虚构进度。
- **课程**：今天与课程只展示真实云库课程与离线快照（0.4 不再混入 6 个 Demo；原创文本仅保留为显式预览与复习示例）；搜索、全部 / 在学 / 已下载 / 来自 Mac；加载、未配置、失败、空库状态；详情展示封面脊线、轨道选择、资源状态、真实连读/单词标注来源与下载阶段；有媒体未下载时禁用主按钮和小节，文本课仅允许阶段预览。
- **专注练习**：深林舞台渐变与 24 圆角、阶段进度、大号遍数与波形；七步字幕 `[false,false,true,true,false,true,true]`、目标 `[1,2,1,0,3,0,0]`；自动步骤仅完整单元播完计遍；100LS 第 1/2/5 阶段需完整单元，第 2 阶段缺中文默认等待并可显式提前听且不显示英文，第 4 阶段逐句独立 10 遍，第 5 阶段每遍完整播放后手动确认累计 97 遍。03 交互：左右滑动切句（遵守严格阶段禁止）、长按播放键单句循环、0.75× / 1.0× / 1.25× 速度、一键「跟读姿势」（盲听遮罩 + 单句循环 + 0.75×，手动改动即退出并保留改动）、按 Mac `words` 时间高亮当前词、连读绿/弱读琥珀/变音紫/失去爆破红提示、点词词卡显示真实连读提示、连读 chip 开关、词/连续短语/整句本机收藏、核对本句、训练规则、临时预览；遍数反馈改为行内「再听一遍」而非弹窗，满阶段显示 bottom sheet 摘要。无媒体/无字幕不伪造完成计数。
- **本机收藏与复习**：单词、连续短语、整句写入本机 `SavedExpressionStore`，不生成排期。复习页用 `ReviewSession` 运行本轮队列（也可明确选择 3 条原创示例）；揭晓后显示「不认识 / 模糊 / 认识」三档彩色按钮（危险/橙/品牌色）与左右上滑快捷评分；again/hard 回插本轮、good 移出；结束显示已评与回插次数，出处为 medium sheet。**这是本机会话复习，不是 FSRS。**
- **我的与联动边界**：顶部「与 Mac 联动」卡只显示诚实的“本机模式”，提供能力边界页（10 项能力逐项标注「待开发 / 上传与下载可用 · Mac 按钮待开发 / 在 Mac 使用」）与上传指南；真实连接设置与测试、存储管理、收藏管理、大字号/减少动效、版本 0.3 能力说明。
- **播放与系统集成**：速度、单句循环、Now Playing 基础元数据与控制中心/锁屏播放/暂停/切句；来电或耳机断开自动暂停并回到本句开头，不计本遍完成；练习页允许横屏，其他页面锁定竖屏（具体方向行为需真机验证）。
- **连接与下载基础**：Cloud v1 health / materials / detail / media；Bearer 鉴权，拒绝跨 origin 或 HTTPS 降级重定向携带令牌；同源重定向保留鉴权。Application Support 独立媒体/manifest/本机进度，UUID 文件名，不信任远端文件名；下载长度与流式 SHA-256 校验，原子写入并排除系统备份。服务根地址哈希隔离云库；令牌更换清目录内存并取消任务，保留同地址磁盘快照；媒体必须与 manifest 版本和 media 字段一致。

## 4. 明确边界

1. **音频优先**：支持 AVPlayer 能解码的已下载文件；`video/mp4` 首批只播音轨，尚无画面。未开放系统拖动控件。无字幕媒体可完整播放，但不伪造逐句训练。
2. **恢复粒度**：保存句子、轨道、步骤、遍数及最后位置；恢复句/阶段，不做秒级断点续播。每次整遍从学习单元开头开始，不能靠恢复位置跳过完整计数。
3. **已实现与未实现**：0.5 起支持单句录音（16kHz WAV、最长 20 秒）并调用服务端代理的腾讯云 SOE 发音评分（100LS 第 2/3/4 阶段与七步第 6 阶段，播放键旁录音按钮；需服务端已配置 `soe_config.json` 与可用配额；结果不保存历史、不跨端同步、不写入复习）。仍未实现：AI 精讲与在线翻译、真正 FSRS、跨设备学习进度或 SRS 同步、Mac 配对/撤销、发送到手机按钮、Handoff、APNs、局域网快传、后台下载/断点续传。词卡使用随 App 打包的 3687 词 Mac 本机词典离线数据显示词性、音标、中文义项、词根词缀、系统词典义项/例句、原句上下文与收藏/朗读，但未包含 Mac 的 AI「词根拆解与记忆」动态段落；连读/弱读/变音标注随 Mac 课程数据提供。难句标记仅作用于本次练习会话。复习是本地文本队列而非 FSRS。
4. **规格偏差**：设计稿展示“已与 Mac 同步”等状态，但当前构建绝不会产生这些状态（仅本机模式），待 P1/P2 实现；蓝牙延迟补偿、锁屏/远程控制的真机行为、横屏仅练习页、VoiceOver 实际顺序与 Dynamic Type 布局尚未运行验收。详见 [RETROSPECTIVE_03.md](../docs/ios/RETROSPECTIVE_03.md)。
5. **持久化与安全**：本批单库令牌权限等于资料库访问权；不含登录/租户隔离。下载重试从头开始，未实现磁盘配额或离线文件每次播放前重算 hash；没有正式数据库迁移。
6. **待实机**：Keychain、HTTPS 真实连接/下载/离线播放、ATS、来电/耳机中断、后台切换、Now Playing/远程控制、大字号实际布局/VoiceOver、低磁盘与中断恢复。切到非 active 时暂停播放，不承诺后台播放。

## 5. 可复现验证

```sh
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build
mkdir -p ios/.build/checks
swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift \
  ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift \
  ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift \
  ios/Checks/main.swift -o ios/.build/checks/model-checks
ios/.build/checks/model-checks
```

当前结果、退出码与限制见 `docs/ios/NATIVE_VALIDATION.md`。纯模型检查在 macOS 执行，不代表 iOS 网络、播放器、UI 或可访问性运行验收。


## 7. 0.5.0 更新（build 6）

- **字幕独立开关**：练习页「英」「中」chips 可分别开关，任意阶段都能组合显示中英 / 仅中文 / 仅英文 / 全部关闭。100LS 第 4 阶段（片段循环）默认中英；单句循环默认开启中英，可随时关闭任意一种或全部；第 5 阶段（97 遍）默认隐藏但可手动开启字幕。
- **句导航重做**：英文与中文块下方各有一个紧凑圆角步进器（圆形 chevron 按钮 + 居中 `n / N`，44pt 点击区）；所有阶段都可切句与左右滑动，中文同样可切换上一句/下一句。
- **97 遍单句跟读**：练习页新增「单句循环」chip，长按播放也可启动；第 5 阶段单句循环每次完成自动累计当前句与总 97 遍进度并保存，也可按完整盲跟确认流程完成。上下文同时显示总进度与当前句单句跟读进度。
- **腾讯云 SOE 评分**：播放键旁新增录音按钮（100LS 第 2/3/4 阶段与七步第 6 阶段），首次需授权麦克风；停止后上传 WAV 到 `POST /api/cloud/v1/soe/evaluate`（Bearer 鉴权，经 `server/soe_client.py` 代理腾讯云 SOE-N，密钥仅在服务端），评分 sheet 展示总分/等级、准确度/流利度/完整度、逐词着色与建议、录音回放与再录一次；未配置/失败会明确提示。服务端配置：数据目录 `soe_config.json`（或 `SHADOW_SOE_DIR`），依赖 `websocket-client`（本地 `pydeps` + `SHADOW_PYDEPS`，远端 `/opt/shadow_cloud/pydeps`）。
- **词卡与关闭按钮**：点词卡标题保留点击词形；移除在线翻译/有道措辞，脚注为「释义、例句与词根词缀来自 Mac 本机词库；AI 深度解析请在 Mac 使用」。所有 sheet 右上角统一圆形 X 关闭按钮。
- **边界**：SOE 结果仅本次展示，不保存历史/不同步/不计入 FSRS；AI 深度解析与在线翻译仍在 Mac；Mac 配对/进度同步仍待开发。


## 6. 0.4.x 练习页与 Mac 词典更新（build 5，历史）

- 上一步 / 下一步直接切换阶段（不再用训练门槛限制切换）；阶段完成、97 遍确认、复诵确认保留在页面正文的「完成本阶段 / 确认复诵 / 确认这遍盲跟 / 完成本轮」按钮。
- 上一句 / 下一句改成带居中句号计数的分段导航条；字幕芯片行新增「完整单元」切回整段播放，以及「核对」按钮。
- 点击单词弹出的词卡数据来自 `ios/Resources/lexicon.json`（3687 词，由 `mac/Sources/WordLexiconExport` 使用 ShadowCore 的 Anki 词库、macOS 系统词典与词根引擎离线生成）：显示词性、音标、来源、中文义项、词根词缀、关联单词、系统词典义项/例句、原句上下文、连读提示、收藏与系统朗读；离线可用。在线翻译与 AI 深解析仍在 Mac。
- 全课/整段阶段里，手动点上一句/下一句后按播放只播当前句（试听不计遍数）；点「完整单元」芯片可恢复整段播放。

## 8. 0.6.0 更新（build 7）

- **字幕合并与共享切句**：英文与中文放进同一张字幕卡片，底部共用一个「上一句 / 下一句」切换控件；片段循环、97 遍、以及其他阶段都使用同一个控件，不再重复显示两个步进器。
- **按住说话录音**：播放旁的录音按钮改为按住开始录音、松手结束并自动上传腾讯云 SOE 评分；录音按钮放大到 68pt，重听缩小为 42pt 圆形按钮。按住不足 0.35 秒会丢弃并提示重新按住说话；20 秒自动结束并评分。
- **整体视觉升级**：`Theme.swift` 增加柔和渐变页面背景、卡片阴影、缩略按钮按压缩放样式；练习页重做顶栏、阶段卡片（深色渐变 + 品牌色光晕）、进度条、字幕卡片、信息卡片与底部浮动 Dock。新增卡片层次、进度动画、阶段数字过渡、波形动画与录音红环提示，全部尊重「减少动效」设置。
- **保持不变**：训练计数规则、SOE 服务端配置、Mac 真实课程、离线播放、本机收藏与复习边界；版本 0.6.0（build 7）。


## 9. 0.7.0 更新（build 8）

- **点词页接入有道词典**：查询有道公开 JSON 词典，展示音标（美/英）、释义、双语例句、短语搭配、近义词、同根词、词形变化、词源；带加载/失败重试状态，查询失败或无网络时回退 Mac 本机词库（释义、词根词缀、系统词典）。
- **顶部 X 直接保存并退出**：点左上角 X 立即保存当前阶段/句子位置并返回，不再弹二次确认。
- **首页重构**：日期与问候 Hero、继续学习主卡（渐变、轨道色光晕、进度条）、数据快捷卡（离线课程、表达收藏、学习阶段）、表达回顾卡与最近课程卡片列表；动效遵循“减少动效”设置。
- 字典查询为客户端的 HTTPS 有道公开接口（`YoudaoDictionaryClient`），不在服务端存储用户查词；无网络时不影响离线学习。
- 版本：`0.7.0`（build 8），已重新生成工程并安装到真机 Luna_iphone。

## 10. 0.8.0 更新（build 9，Nexus UI）

- 默认深空暗色主题（可切浅色），重做颜色、字阶、按钮、卡片、圆角与阴影令牌。
- 底部导航改为：首页 / 跟读 / 学习库 / 我的；复习从首页入口推入，不再占底部 Tab。
- 新增「跟读」首页（Nexus 跟读工作室）：继续学习、七步跟读 / 100LS 阶段说明与课程选择。
- 「学习库」重做为 Shadowing Library：46pt 搜索框、Capsule 筛选、72×72 封面素材卡片，保留真实云库/离线/刷新/上传指南。
- 素材详情改为深色 Hero 封面 + 底部固定「开始全课」按钮（54pt）。
- 练习工作台沿用 0.6/0.7 功能：共享字幕切句、独立中英字幕开关、单句循环与 97 遍计数、按住说话录音 + 腾讯云 SOE 评分、有道词典词卡。
- 说明：本轮只做原生 UI/主题重构，未在真机运行自动化 UI 验收；线上课程/服务端未改动。


## 11. 0.9.0 更新（build 10）

- **录音对比**：腾讯云 SOE 评分页新增「原声 vs 我的录音」对比卡，可独立播放课程原声片段或本次录音；原声播放不会计入训练遍数，录音不会混入原声。切换或关闭面板时自动停止对比回放。
- **灵动岛 / Live Activity**：训练页启动 `ShadowingLiveActivity` Live Activity（锁屏横幅 + 灵动岛紧凑/最小/展开形态），显示课程、当前阶段、句子进度、状态（播放/暂停/录音）。离开训练页自动结束。
- 新增 `Shared/ShadowingActivityAttributes.swift`、`Sources/PracticeLiveActivity.swift`、`LiveActivity/ShadowingLiveActivity.swift`，工程增加 WidgetKit 扩展目标 `ShadowingLiveActivity` 并在 Info.plist 开启 `NSSupportsLiveActivities`。
- 构建验证：`swiftc` 纯模型检查 PASS；模拟器 generic build SUCCEEDED（Extension 已嵌入并验证）；真机签名构建 0.9.0 build 10 SUCCEEDED；已安装到 Luna_iphone（`com.kael.shadowingtalk.ios`）。
- 限制：真机 UI/灵动岛效果尚未做自动化真机验收；原声对比依赖已下载到本机的课程媒体；录音仅用于本次 SOE 评分，不在本机长期保存。


## 12. 0.9.1 更新（build 11）

- **修复点击「继续学习」崩溃**：3 份真机崩溃日志一致，主线程在 Swift Debug 运行时解析 `PracticeView.sentenceContent` 过深的泛型类型元数据时栈溢出。将字幕区域重构为 `AnyView` 边界的小型子视图（sentenceActions / englishSection / chineseSection / subtitleCard / hiddenSubtitleCard），降低元数据嵌套深度，保留原视觉与交互。
- **深浅色支持**：`settings.appearance` 支持「跟随系统 / 深色 / 浅色」，默认跟随系统；RootView 使用可选 `preferredColorScheme`，Tab Bar 使用动态 UIColor，主题色板全部随系统深浅色切换。我的 → 外观与无障碍提供分段选择。
- 版本 `0.9.1`（build 11）；纯模型检查 PASS；模拟器构建成功；真机签名构建成功并安装至 Luna_iphone。未做自动化真机点击回归，需用户在设备上确认。

## 13. 0.9.2 更新（build 12）

- 首页移除顶部「今天」Hero 区，直接展示继续学习、学习概览、回顾与最近课程。
- 学习库统一中文主标题「学习库」，重做搜索框、筛选胶囊与课程卡片视觉。
- 我的页面重做头部、统计卡、Mac 联动卡与分组卡片样式，保留原有连接、存储、收藏、外观与能力说明入口。
- 100LS 第 5 步移除「确认这遍盲跟」按钮：完整播放或单句循环自动累计 97 遍，达到后自动弹出完成页；精简学习页多余说明文案。
- 验证：xcodegen exit 0；纯模型检查 PASS；模拟器 BUILD SUCCEEDED；真机 0.9.2 build 12 BUILD SUCCEEDED 且包含 ShadowingLiveActivity.appex；已安装到 Luna_iphone。
- 限制：尚未在真机上做交互式逐项验收；腾讯云 SOE、有道词典需要网络。


## 14. 0.9.3 更新（build 13）

- 切句自动播放：点击「下一句 / 上一句」、左右滑动字幕或通过耳机/锁屏切换句子后，会自动播放新当前句；完整单元阶段仍按当前句试听，避免误触整段。
- 预览、纯文本、录音/评分中及等待中文字幕时不自动播放。
- 训练规则、计数与 0.9.2 一致，无服务端改动。
- 验证：xcodegen exit 0；`swiftc ... Checks/main.swift` model checks PASS；模拟器 BUILD SUCCEEDED；真机 0.9.3 build 13 BUILD SUCCEEDED；devicectl 安装成功。真机交互仍需手动验证。
- 复盘：`docs/ios/RETROSPECTIVE_12.md / [RETROSPECTIVE_13.md](RETROSPECTIVE_13.md)`。

## 15. 0.10.0 更新（build 14，账号体系预留）

- **账号体系（iOS 预留）**：新的「我的 → 账号」入口与 `AccountView`，支持使用邮箱注册 / 登录 / 登出 / 获取当前账号；账号令牌保存在独立 Keychain 服务 `com.kael.shadowingtalk.ios.account`，默认账号服务器为 `https://152.136.109.23`（可通过账号页服务器设置修改）。
- **跨端同步接口预留**：`AccountModels.swift` 定义账号响应与 `LearningProgressSnapshot` v1（与服务端 `docs/ACCOUNT_SYNC_API.md` 一致的顶层字段，使用 `JSONValue` 保留未知字段）；`AccountClient.swift` 已封装 `POST /api/auth/register`、`/api/auth/login`、`/api/auth/logout`、`GET /api/auth/me`、`GET /api/sync/progress`、`POST /api/sync/progress`；`AccountView` 可检查云端进度（显示 hasData / revision / platform / 时间），**iOS 本地进度与快照字段的映射合并尚未启用**，不伪造跨端同步。
- **服务端**：本仓库补齐 `docs/ACCOUNT_SYNC_API.md`、`server/account_store.py`、`server/account_routes.py`、`server/test_account_store.py` 并接入 `server/app.py`；服务端测试 23 项通过（`PYTHONPATH=server python3 -m unittest server.test_account_store server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration`）。远端 nginx 已增加 `/api/auth/` 与 `/api/sync/` → `127.0.0.1:8765` 的 HTTPS 代理并验证未授权返回 401；`/api/cloud/v1/health` 正常。
- **版本**：0.10.0（build 14），App 与 `ShadowingLiveActivity` 扩展同步升级；Live Activity / 灵动岛与既有功能保持。
- **验证**：`swiftc` 纯模型检查 PASS（包含账号模型/快照断言）；`xcodegen` 退出 0；通用 Simulator 构建 `BUILD SUCCEEDED`；真机签名构建 `BUILD SUCCEEDED`；`devicectl install` 安装成功到 Luna_iphone。尚无真机 UI 登录交互自动化测试；账号登录依赖网络；实际跨端进度合并为后续阶段。

## 16. 0.10.1 更新（build 15）

- 注册/登录页不再展示服务器地址、服务器设置与账号服务器行；默认账号服务地址由客户端内部固定使用。
- 我的页面精简：右上角账号胶囊显示当前登录账号（未登录显示「登录」），点击可进入账号页；移除「账号与同步」入口、顶部状态条、联动说明卡、冗长能力说明和底部提示，仅保留「同步」入口与核心设置/资料入口。
- 连接失败自动恢复：私人资料库在后台自动重试连接（12 秒间隔），不再显示手动「重试」按钮；`ConnectionStatus` 仅显示自动连接中/已连接状态。
- 验证：`xcodegen` 通过；模拟器与真机构建 `BUILD SUCCEEDED`；`swiftc` 模型检查 PASS；已安装 0.10.1 build 15 到 Luna_iphone（`com.kael.shadowingtalk.ios`）；`ShadowingLiveActivity.appex` 已嵌入；无真机交互自动化测试记录。
- 复盘见 `docs/ios/RETROSPECTIVE_14.md`。 / [RETROSPECTIVE_15.md](RETROSPECTIVE_15.md) / [RETROSPECTIVE_16.md](RETROSPECTIVE_16.md) / [RETROSPECTIVE_17.md](RETROSPECTIVE_17.md) / [RETROSPECTIVE_18.md](RETROSPECTIVE_18.md) / [RETROSPECTIVE_19.md](RETROSPECTIVE_19.md) / [RETROSPECTIVE_20.md](RETROSPECTIVE_20.md) / [RETROSPECTIVE_21.md](RETROSPECTIVE_21.md) / [RETROSPECTIVE_22.md](RETROSPECTIVE_22.md) / [RETROSPECTIVE_23.md](RETROSPECTIVE_23.md) / [RETROSPECTIVE_24.md](RETROSPECTIVE_24.md) / [RETROSPECTIVE_25.md](RETROSPECTIVE_25.md)

## 17. 0.10.2 更新（build 16，我的页面重设计）

- 重排「我的」页面边距与字阶：页面区块间距 22，标题 30pt Rounded Bold，右上角账号胶囊（头像/登录态、44pt 点击高度），统计区合并为单张渐变卡片，三个数据列等宽分隔。
- 「同步」独立为卡片入口；「资料与连接」改为带 36pt 图标块的列表行（标题 16pt Medium、副标题 12pt、值 13pt Semibold、行高 ≥64），分隔线缩进对齐图标。
- 「外观与无障碍」改为自绘三胶囊主题选择（跟随系统 / 深色 / 浅色，点击带轻触反馈与过渡动效），大字号与减少动效改为图标 + 标题 + 短副标题 + 开关的标准设置行。
- 「关于」合并为单行入口：能力说明、当前版本 0.10.2 · Nexus 预览、本机模式徽标与能力边界入口；移除旧版冗余说明文字与底部长 Notice。
- 版本 0.10.2（build 16）；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；已通过 devicectl 安装到 Luna_iphone；ShadowingLiveActivity.appex 保持嵌入。
- 限制：未做代理运行时的真机交互回归；iOS 本机进度快照字段映射与跨端同步仍处于预留阶段。

## 18. 0.10.3 更新（build 17，片段听说循环自动倒计时）

- 100LS 第 4 步「片段听说循环」：句子播放完成后自动进入跟读倒计时（按句长取 3–10 秒），倒计时结束自动执行一次确认复诵；若本句未满 10 遍则自动重播下一遍，满 10 遍即停止。
- 倒计时显示在深色训练舞台卡片内（timer 图标、剩余秒数、进度条、「完成后自动确认并重播」提示），底部 dock 提示同步显示剩余秒数；倒计时期间可手动点击停止/切句/退出/录音，都会取消倒计时，不会误计数。
- 手动「确认复诵」仍保留；手动确认后同样遵循「未满 10 遍自动重播、满 10 遍停止」。字幕/连读/速度/录音/97 遍自动计数等既有功能不变。
- 版本 0.10.3（build 17）；纯模型检查 PASS；模拟器与真机签名构建 BUILD SUCCEEDED；`devicectl` 已安装到 Luna_iphone；ShadowingLiveActivity.appex 保持嵌入。
- 限制：未做真机运行时的自动对话/倒计时视觉与触感回归；iOS 本机学习进度跨端映射/同步仍处于预留阶段。

## 19. 0.10.4 更新（build 18，跟读倒计时样式强化）

- 100LS 片段听说循环的跟读倒计时改为高对比强调样式：播放按钮上方的提示在倒计时期间切换为青蓝渐变横幅（Brand.buttonFill → #2AA9E0），使用 Brand.onPrimary 深色文字与 1pt 白色描边、发光阴影。
- 横幅左侧 34pt 计时器圆形图标，中间「跟读倒计时」+ 28pt Rounded Bold 等宽数字 + 「秒」，副标题「完成后自动确认复诵并重播」；右侧显示「本句 n / 10 遍」与 10 段进度刻度，已完成/待完成用主色与 25% 透明度区分。
- 横幅带 scale+opacity 过渡（0.18s easeOut，尊重 Reduce Motion）与完整 VoiceOver 标签；focusStage 内原 FollowCountdownBadge 同步改用青蓝渐变 + onPrimary 深色文字、24pt 倒计时数字与 onPrimary 进度条。
- 非倒计时状态 dockHint 胶囊样式保持不变；版本 0.10.4（build 18）；纯模型检查 PASS；模拟器与真机签名构建 BUILD SUCCEEDED；devicectl 安装成功（ShadowingLiveActivity.appex 保持嵌入）。
- 限制：未做真机运行时视觉/动画回归，需在设备确认浅色/深色与 Reduce Motion 下的显示；iOS 本机进度同步映射仍为预留。

## 20. 0.10.5 更新（build 19，片段听说遍数选择与重置阶段）

- 片段听说循环（100LS 第 4 步）新增每句遍数选择：默认 10 遍，可选 10 / 20 / 30 / 40 遍；选择持久化在本机 `settings.drillTarget`，本句计数、自动跟读倒计时、确认复诵与进入下一句校验均使用所选遍数。
- 调低遍数时自动把已有本句计数收束到新上限，并停止当前播放 / 倒计时；自动跟读倒计时条右侧改为可扩展进度条，适配 40 遍目标。
- 新增「重置当前阶段」：右上角菜单与正文「重置本阶段」均可触发，带二次确认；仅清空当前阶段的本机计数、句子位置、倒计时与播放状态（片段仅清本句听说次数，97 步仅清盲跟与按句盲跟次数，七步仅清本步遍数），不影响其他阶段和已下载课程。
- 版本 0.10.5（build 19）；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；已通过 devicectl 安装到 Luna_iphone；ShadowingLiveActivity.appex 保持嵌入。
- 限制：未做代理运行时的真机交互回归；iOS 本机学习进度快照字段映射与跨端同步仍为预留。

## 21. 0.10.6 更新（build 20，播放暂停/停止分离与交互修复）

- 播放控制拆分为「播放/暂停」+「停止」：主按钮点击在播放中暂停、暂停后从当前进度继续，保留独立停止按钮与长按单句循环；`PlayerModel` 新增 `paused` 状态与 `pause()` / `resume()`，暂停不重置 generation、观察者与播放区间，锁屏/耳机暂停、来电/路由中断与 App 进入后台也改为原地暂停，完整单元 97 遍恢复后从暂停位置继续。
- 修复整页无法点击：`LibraryStore.refresh()` 后台自动重试失败不再写入全局 `store.error`，仅保留 `connectionError` 与状态文案；全局「需要留意」阻塞弹窗不再每 12 秒重复出现。已检查首页、课程列表、练习、我的与主题背景，无其他全屏阻塞层。
- 跟读倒计时只保留底部 dock 横幅的线性进度条，移除训练舞台内 `FollowCountdownBadge` 的重复进度条。
- 100LS 第 4 步「片段听说循环」句末不再自动跳到下一句：`followPosition` 仅在完整单元播放、非暂停、非循环且非片段听说阶段时推进句子；确认复诵/重播后保持在当前句。
- 第 5 步「完整单元」胶囊改为可取消开关：完整单元播放/暂停中再次点击即停止并清除播放状态，也可使用新增停止按钮取消。
- 版本 0.10.6（build 20）；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；已通过 devicectl 安装到 Luna_iphone；ShadowingLiveActivity.appex 保持嵌入。
- 限制：未做代理运行时的真机交互回归（暂停恢复、整页点击、第 4/5 步点击）；iOS 本机学习进度快照字段映射与跨端同步仍为预留。

## 22. 0.10.7 更新（build 21，工程审计与稳定性/安全优化）

- 清理冗余与无效代码：移除未使用的 `strict` 计算属性、`FollowCountdownBadge` 移除进度条后遗留的 `total`/`tint` 参数、`AccountClient.logout` 内未使用的本地 `OKReply` 结构。
- 账号安全加固：`AccountClient.makeURL` 强制 HTTPS、拒绝带用户名/密码/查询参数/片段的地址；账号请求复用 `SameOriginDelegate` 阻止跨域重定向；`AccountTokenVault.save` 返回写入结果，Keychain 失败时在登录态显示明确提示而不是静默丢令牌；清理 `response.platform!` 强制解包。
- 播放状态稳健性：`PlayerModel.resume()` 增加 `!seeking` 守卫，避免定位中恢复造成状态错乱；移除重复/无用参数与补丁层。
- 工程配置：补齐 `UIInterfaceOrientationPortraitUpsideDown` 声明，消除真机构建方向警告（运行时仍由 `AppDelegate` 锁定竖屏/练习页全方向锁定策略控制）。
- 版本 0.10.7（build 21）；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.10.7 / 21；ShadowingLiveActivity.appex 保持嵌入；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机交互回归；iOS 本机学习进度快照字段映射与跨端同步仍为预留。

## 23. 0.10.8 更新（build 22，整行可点击跳转）

- 课程详情「也可以，从一小节开始」的小节行：整行加入 `contentShape(Rectangle())`，标题外空白、句数、右侧箭头都能点击进入对应小节。
- 首页「本机表达回顾」与「最近课程」卡片：补齐全宽 frame 与圆角 `contentShape`，点击卡片内任意位置（空白、数字、缩略图、文字）都能跳转。
- 跟读页课程列表与学习库课程卡片：为整行/NavigationLink label 补全 `frame(maxWidth: .infinity)` 与 `contentShape`，避免只有标题文字区域可点击。
- 版本 0.10.8（build 22）；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.10.8 / 22；PlugIns 保留 ShadowingLiveActivity.appex；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机点击区域交互回归；仅静态代码与构建验证。

## 24. 0.10.9 更新（build 23，点词自动发音与例句/音标播放）

- 点词页打开后自动播放当前单词发音，无需再点底部「播放发音」；关闭点词页仍会停止朗读。
- 音标旁新增明确语音播放按钮：有道美式/英式音标胶囊尾部带扬声器图标，点击分别用 en-US/en-GB 朗读；本机词库回退音标旁也提供独立播放按钮。
- 双语例句每句新增扬声器按钮，点击朗读该例句英文；与 Mac 词卡一样支持逐条例句播放。
- 语音播放统一走 iOS 原生 `AVSpeechSynthesizer`，优先选择系统已安装的 premium/enhanced 英语语音，否则回退系统标准英语语音；Mac 的 Kokoro/FluidAudio 本地神经语音模型未随 iOS 包分发。
- 版本 0.10.9（build 23）；xcodegen 通过；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.10.9 / 23；PlugIns 保留 ShadowingLiveActivity.appex；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机播放交互与语音音色回归；点词自动播放与例句/音标按钮需人工试听确认。

## 25. 0.11.0 更新（build 24，iOS 本地神经语音模型移植）

- 新增 iOS 本地神经语音模型链路：引入裁剪后的 FluidAudio 本地 Swift Package（`ios/Vendor/FluidAudio`，保留 KokoroANECoreML/TTS/G2P 与下载器，移除仅 macOS 可用的 60MB `NemoTextProcessing.xcframework` 与依赖）。
- 新增 `NeuralSpeechSupport.swift`：`SpeechModelStorage`（Application Support/ParrotShadowing/Models/Kokoro-v1.0，所需模型文件校验与体积统计）、`NeuralSpeechVoice`（Heart / Michael）、`NeuralVoicePreferences`、`LocalSpeechModelManager`（下载/取消/移除/重新校验/进度与错误状态）、`LocalSpeechModelSection` 设置 UI。
- 新增 `NaturalSpeechService.swift`：`NaturalSpeechRenderer` 复用 `KokoroAneManager` 离线合成、voice pack 回退、缓存（24 条/32MB）、英文文本 2000 字上限与速度裁剪；`NaturalSpeechService` 按 owner/请求 token 管理单通道播放；`SpeechPlayback` 使用 `AVAudioPlayer` 播放合成 WAV，失败或非英文回退 `AVSpeechSynthesizer`（优先 premium/enhanced 系统语音）。
- 点词页自动播放/音标/例句按钮全部改走新的 `WordSpeaker` → `NaturalSpeechService`；「我的」新增「本地语音模型」卡片，可查看状态、选择 Heart/Michael、下载/取消/移除模型。
- **iOS 安全保护**：FluidAudio 注明 iOS 26.4+ / iOS 27 的 Kokoro CoreML 存在进程内不可捕获的 BNNS/MPSGraph 崩溃；当前真机 iOS 27.3 上主动禁用 Kokoro 合成并回退系统 TTS，模型下载/管理仍可用；仅在未命中该风险的系统版本且模型完整时启用本地神经语音。
- 版本 0.11.0（build 24）；xcodegen 通过；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.11.0 / 24；PlugIns 保留 ShadowingLiveActivity.appex；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机模型下载/语音播放交互回归；iOS 27.3 真机不会实际启用 Kokoro 合成（按安全保护回退系统语音），需在兼容系统或后续 Apple 修复后验证神经语音音色。

## 26. 0.11.1 更新（build 25，英文字幕精学页面布局与动效优化）

- 100LS 第 3 步「英文字幕精学」正式训练时隐藏重复的阶段标题/提示区域（「FOCUS ON THIS MOMENT / 英文字幕精学 / 仅显示英文，逐句理解与学习。」），顶部栏仍保留轨道、步数与阶段名；预览态仍显示阶段说明。
- 下方深色训练舞台卡片整体收紧：纵向间距 16→10、外内边距 20→16×12、阶段数字上限 57→48、徽标内边距缩小、阴影半径 22→18。
- 深色舞台内的音频状态区拉长并升级：状态行占满卡片宽度，底部新增 4pt 全宽播放进度条（按总单元时间计算），右侧保留当前时间；文字与时间不再被挤压。
- 动效优化：阶段指标切换使用 spring，播放状态/圆点使用 easeOut，句子序号使用数字过渡，进度条使用 0.14s linear 动画，全部遵循减少动效设置。
- 版本 0.11.1（build 25）；xcodegen 通过；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.11.1 / 25；PlugIns 保留 ShadowingLiveActivity.appex；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机视觉与动效回归，需人工确认深色卡片高度、音频进度条与减少动效表现。

## 27. 0.11.2 更新（build 26，「本句听说」进度行样式优化）

- 片段听说循环（100LS 第 4 步）的「本句听说」卡片重新设计：左侧紫色圆角图标、主标题「本句听说」、24pt 圆角等宽当前遍数 + `/ 40 遍` 目标，以及右侧百分比/「准备跟读」状态胶囊。
- 进度条升级为 8pt 圆角渐变进度条，完成时带紫色柔和阴影，进度变化使用 easeOut 动画并尊重「减少动效」；遍数变化使用 spring 弹性动画与数字过渡。
- 10 / 20 / 30 / 40 遍选择按钮与说明文案保持不变。
- 版本 0.11.2（build 26）；xcodegen 通过；纯模型检查 PASS；模拟器与真机签名构建均 BUILD SUCCEEDED；Info.plist 0.11.2 / 26；PlugIns 保留 ShadowingLiveActivity.appex；已通过 devicectl 安装到 Luna_iphone。
- 限制：未做代理运行时的真机视觉与动效回归；需人工在真机确认浅色/深色与减少动效下的显示。
