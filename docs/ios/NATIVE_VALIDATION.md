# 原生 iOS 验证记录

## 当前：0.10.4 跟读倒计时样式强化

- 针对用户反馈「播放按钮上边的跟读倒计时显示不够明显」：`PracticeViews.controlDock` 在 `followCountdown != nil` 时改为青蓝渐变（Brand.buttonFill → #2AA9E0）横幅，Brand.onPrimary 深色文字，34pt 计时器圆标，13pt「跟读倒计时」+ 28pt Rounded Bold 等宽秒数 + 13pt「秒」，副标题「完成后自动确认复诵并重播」，右侧「本句 n / 10 遍」与 10 段刻度进度；白色 1pt 描边、发光阴影、scale+opacity 过渡（0.18s，Reduce Motion 下关闭）、VoiceOver 合并标签。非倒计时提示保留原胶囊样式。
- focusStage 的 `FollowCountdownBadge` 同步改为青蓝渐变高对比样式：onPrimary 深色文字、24pt 倒计时数字、onPrimary 进度条。
- 版本 0.10.4（build 18），app 与 widget extension 同步。
- 验证：xcodegen exit 0；`swiftc` 纯模型检查（含 AccountModels）PASS；模拟器 `** BUILD SUCCEEDED **`；真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.4 / 18；Plugin 包含 ShadowingLiveActivity.appex；devicectl 安装到 Luna_iphone 成功（bundleID com.kael.shadowingtalk.ios）。
- 未验证：真机运行时浅色/深色与 Reduce Motion 的视觉与动画验收；iOS 本机进度快照映射/跨端同步仍为预留。

## 历史：0.10.3 片段听说循环自动跟读倒计时

- 100LS 第 4 步（片段听说循环）：句子播放完成后自动启动跟读倒计时（`followCountdownTotal` 根据句子时长取 3–10 秒，最短 3 秒、最长 10 秒）；倒计时逐秒更新并在 `focusStage` 展示 `FollowCountdownBadge`（timer 图标、剩余秒数、进度条、「完成后自动确认并重播」），dock 提示同步显示倒计时。倒计时结束后自动触发 `confirmDrill()`（确认复诵）；本句听说未满 10 遍时自动 `play()` 重播下一遍，满 10 遍后自动停止并不再重播，触感成功反馈。
- 取消与安全：`stopAndClear()` 调用 `cancelFollowCountdown()`；切句、上/下一步、退出、停止、录音、场景不活跃等路径都会取消倒计时，避免后台误计数。手动「确认复诵」按钮仍可用且遵循同一自动重播/停止规则。
- 版本 0.10.3（build 17）；project.yml app+extension 同步 bump；ProfileView 版本文案 0.10.3。
- 验证：xcodegen exit 0；纯模型检查（含 AccountModels）PASS；模拟器 BUILD SUCCEEDED；真机签名构建 BUILD SUCCEEDED；构建产物 Info.plist 0.10.3 / 17、PlugIns 包含 ShadowingLiveActivity.appex；`xcrun devicectl device install app ...` 成功（Luna_iphone，bundleID com.kael.shadowingtalk.ios，installationURL file:///private/var/containers/Bundle/Application/C31B5990-2091-4D6B-A36E-16801BC42EE6/ShadowingTalk.app/）。
- 未验证：真机运行时倒计时/自动重播/触感/后台中断回归未由代理自动执行；iOS 本机进度快照映射与跨端同步仍为预留。

## 历史：0.10.2 我的页面视觉与设置重设计

- 重设计「我的」页面：页边距 22；标题 30pt Rounded Bold + 右上角账号胶囊（点击进入 AccountView）；统计区合并为单张渐变卡片，三列等宽分隔；「同步」独立为带图标的卡片入口；「资料与连接」行改为 36pt 图标块 + 16pt Medium 标题 + 12pt 副标题 + 13pt Semibold 值，行高 ≥64，分隔线缩进对齐；「外观与无障碍」改为自绘三胶囊主题选择（跟随系统 / 深色 / 浅色）与图标设置开关（大字号、减少动效）；「关于」合并为单行能力说明与 0.10.2 版本入口，移除旧版冗余文案、旧 ConnectionStatus 与底部 Notice。AccountView / LibraryStore 后台自动重连 / Theme ConnectionStatus 无手动重试的 0.10.1 改动保持。
- 版本 0.10.2（build 16）。
- 验证：`xcodegen generate` exit 0；纯模型检查（含 AccountModels）PASS；模拟器 BUILD SUCCEEDED；真机签名构建 BUILD SUCCEEDED；Info.plist 0.10.2 / 16；PlugIns 包含 ShadowingLiveActivity.appex；`xcrun devicectl device install app ...` 安装成功（bundleID com.kael.shadowingtalk.ios）。
- 未验证：真机运行时手工交互/视觉回归、不同机型与浅色模式逐页截图；iOS 本机学习进度与 /api/sync/progress 的字段映射/跨端合并仍未启用。

## 历史：0.10.1 账号页去服务器设置、我的页面精简与后台自动重连

- 账号页：注册/登录不再展示服务器 URL、服务器设置折叠入口与登录后账号服务器行；`AccountView` 保留登录/注册、退出与「检查云端进度」，账号服务地址由 `AccountSession` 默认值内部使用。
- 我的：右上角账号胶囊显示当前账号/登录入口并进入 `AccountView`；移除「账号与同步」行、顶部连接状态条、联动说明卡、底部长提示与长能力说明，仅保留「同步」行、统计、资料入口、外观与无障碍、能力说明/能力边界。
- 后台自动连接：`LibraryStore` 新增 `retryTask`，初始化若已配置自动 `refresh()`，失败后每 12 秒后台重试；`Theme.ConnectionStatus` 移除手动「重试」按钮，仅显示自动连接状态与 spinner；`CoursesView` 的云库异常提示不再提供重试按钮。
- 版本：`project.yml` app + widget extension 0.10.1 build 15；Profile 版本文案 0.10.1。
- 验证：`xcodegen generate --spec ios/project.yml` exit 0；模拟器构建 `** BUILD SUCCEEDED **`；真机构建 0.10.1 build 15 `** BUILD SUCCEEDED **`；`swiftc` 模型检查 PASS（含 AccountModels 断言）；构建产物 `Info.plist` 0.10.1 / 15、`PlugIns/ShadowingLiveActivity.appex`；`xcrun devicectl device install app` 安装成功（Luna_iphone，`com.kael.shadowingtalk.ios`）。
- 未验证 / 限制：真机交互自动测试未执行，需手动在「我的」右上角账号入口与断网/恢复场景验证；iOS 本机学习进度与云端快照的字段映射/合并仍未启用；账号接口依赖网络。
- 复盘见 `RETROSPECTIVE_14.md`。


## 历史：0.10.0 账号体系与跨端同步预留

- **账号能力（iOS）**：`AccountModels.swift`（账号与同步响应模型、`JSONValue`、`LearningProgressSnapshot` v1）；`AccountClient.swift`（注册/登录/登出/me、GET/POST `/api/sync/progress`，默认 `https://152.136.109.23`）；`AccountSession.swift`（Keychain 令牌服务 `com.kael.shadowingtalk.ios.account`、账号缓存、云端进度检查）；`AccountView.swift`（Nexus 风格登录/注册、账号信息、同步预留说明与「检查云端进度」）。`ShadowingTalkApp` 注入 `AccountSession`；`ProfileView` 增加「账号与同步」入口（版本文案 0.10.0）。
- **服务端**：复制 `docs/ACCOUNT_SYNC_API.md`、`server/account_store.py`、`server/account_routes.py`、`server/test_account_store.py`；接入 `server/app.py` 的 `/api/auth/*` 与 `/api/sync/*` 路由。远端 nginx 新增 `/api/auth/`、`/api/sync/` 代理到 `127.0.0.1:8765`（备份 `exhand.conf.bak.20270101143918`）。
- **验证命令与结果**：
  1. `PYTHONPATH=server python3 -m unittest server.test_account_store server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration`：23 项通过（退出 0）。
  2. `curl https://152.136.109.23/api/auth/me` / `/api/sync/progress`：HTTP 401 未授权 JSON（代理生效）；带令牌访问 `/api/cloud/v1/health`：`{"version":"1","status":"ok"}`。
  3. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Sources/AccountModels.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：PASS，退出 0。
  4. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：退出 0；`Info.plist` 为 0.10.0 / 14。
  5. 通用 Simulator 构建：`** BUILD SUCCEEDED **`；真机签名构建：`** BUILD SUCCEEDED **`（日志 `ios/.build-device.log`），`ShadowingLiveActivity.appex` 已嵌入。
  6. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 .../ShadowingTalk.app`：App installed，bundleID `com.kael.shadowingtalk.ios`。
- **未验证 / 限制**：无真机登录/注册 UI 自动化测试；账号接口依赖网络；iOS 本地进度与 Mac 快照的映射合并尚未启用（目前仅预留客户端、模型与「检查云端进度」）；无真实跨端进度同步与 FSRS/配对能力。

## 历史：0.9.3 切句自动播放

- 用户反馈：点击下一句需要自动播放。
- 改动：`PracticeViews.changeSentence(_:)` 切换句子后调用 `play()`；点击上一句/下一句、左右滑动字幕、耳机或锁屏远程切句均生效。完整单元阶段仍只播放当前句试听；预览、纯文本、录音/评分中以及等待中文字幕（holdChinese）时不自动播放。
- 版本：0.9.3 build 13（app + ShadowingLiveActivity 扩展）。服务端与真机课程数据未改动。
- 验证命令与结果：
  1. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：exit 0，PASS。
  2. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：exit 0。
  3. 模拟器 xcodebuild：`** BUILD SUCCEEDED **`。
  4. 真机 `xcodebuild -sdk iphoneos ... -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build`：`** BUILD SUCCEEDED **`；Info.plist 为 0.9.3 / 13，内含 `ShadowingLiveActivity.appex`。
  5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app`：App installed。
- 未验证：真机上的切句自动播放交互、音频路由与锁屏控制需手动验收。

## 历史：0.9.2 UI 清理（首页 Hero、学习库、我的、盲跟确认）

- 首页：移除顶部「今天」Hero 板块，直接呈现继续学习卡片、学习数据、回顾入口与最近课程；TodayView 删除 todayLabel 与 hero。
- 学习库：主导航标题统一为中文「学习库」，重做页头、搜索框、筛选胶囊与课程卡片样式，保留全部真实过滤/刷新/上传指南逻辑。
- 我的：重做头部（NEXUS PROFILE / 我的 / 副标题 / 头像圆标）、连接状态胶囊、3 项统计卡、Mac 联动渐变卡片与分组卡片容器；保留连接、存储、收藏、外观（跟随系统/深色/浅色）、能力说明等全部入口。
- 学习页：移除「确认这遍盲跟」按钮与手动确认流程；97 遍阶段完整单元播放或单句循环都自动累计，达到 97 遍自动弹出完成页；精简学习页冗余说明文案（步骤说明、提示、脚注）。
- 验证：
  1. `xcodegen generate --spec ios/project.yml`：exit 0。
  2. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：exit 0，PASS。
  3. 模拟器 generic build：`** BUILD SUCCEEDED **`（含 ShadowingLiveActivity.appex 嵌入与校验）。
  4. 真机签名构建：`xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build`：exit 0，`** BUILD SUCCEEDED **`；Info.plist 0.9.2 / build 12，PlugIns 含 ShadowingLiveActivity.appex。
  5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app`：安装成功（com.kael.shadowingtalk.ios）。
- 未验证：真机逐项交互（切换筛选、切页、97 遍自动完成、浅色/深色外观）；本次改动不涉及服务端/云库。

## 历史：0.9.1 崩溃修复与深浅色跟随系统

- 真机崩溃定位：3 份崩溃日志（135716/135719/135721）完全一致，主线程栈溢出，栈顶为 `PracticeView.sentenceContent.getter` 的 Swift 运行时类型元数据解析。
- 修复：PracticeViews 字幕区 AnyView 边界重构，拆分 sentenceActions / englishSection / chineseSection / subtitleCard / hiddenSubtitleCard；未发现其他类型崩溃日志。
- 外观：`settings.appearance`（system/light/dark，默认 system）；RootView 可选 preferredColorScheme；AppDelegate Tab Bar 动态颜色；Profile 分段选择 跟随系统/深色/浅色。
- 验证命令与结果：xcodegen exit 0；`swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks` PASS；模拟器 BUILD SUCCEEDED；真机 0.9.1 build 11 BUILD SUCCEEDED；Info.plist 0.9.1/11 且 PlugIns 含 ShadowingLiveActivity.appex；`xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app` 安装成功。
- 未验证：未做自动化真机点击回归与外观截图验证；崩溃修复以真机用户复测为准。

本文件记录原生 iOS 的验证证据。当前版本为 **原生开发预览 0.9.3**（切句自动播放）。0.9.3 已安装到真机 Luna_iphone（同包名升级），尚无自动化 UI/音频真机验收记录；下方先列 0.9.3 证据与限制，再保留 0.9.2、0.9.1、0.9、0.8、0.7、0.6、0.5、0.4、0.3、0.2、0.1 历史记录。


## 当前：0.9 录音对比与灵动岛 Live Activity

- **录音对比**：SOE 评分页新增原声/我的录音对比卡（独立播放、切换停止、关闭面板停止、原声不计遍数）；`PracticeViews.swift` 保存录音句子起止时间。
- **Live Activity / 灵动岛**：新增 `Shared/ShadowingActivityAttributes.swift`、`Sources/PracticeLiveActivity.swift`、WidgetKit 扩展开关 `LiveActivity/ShadowingLiveActivity.swift`；工程增加 `ShadowingLiveActivity` app-extension（`com.kael.shadowingtalk.ios.ShadowingLiveActivity`）并嵌入主 App；主 Info.plist 开启 `NSSupportsLiveActivities`。锁屏横幅与灵动岛紧凑/最小/展开展示课程、阶段、句子进度与播放/录音状态。
- **验证**：
  1. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks` → exit 0，PASS。
  2. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml` → exit 0。
  3. 模拟器 generic build（`-derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO`）→ **BUILD SUCCEEDED**；`ShadowingLiveActivity.appex` 已嵌入 `ShadowingTalk.app/PlugIns` 并通过 ValidateEmbeddedBinary。
  4. 真机签名构建 `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build` → exit 0 **BUILD SUCCEEDED**（0.9.0 build 10）。
  5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app` → App installed；产物 Info.plist 0.9.0 / 10 / NSSupportsLiveActivities=true，PlugIns 含 `ShadowingLiveActivity.appex`。
- **未验证 / 限制**：无自动化真机 UI/音频/灵动岛验收；Live Activity 需系统支持（iOS 16.1+、灵动岛设备）；原声对比需要本机已下载课程媒体；无波形拖动/后台长时间录音等。

## 历史：0.8 Nexus 深空暗色 UI 重构

- 版本：0.8.0（build 9），bundle `com.kael.shadowingtalk.ios`，团队 AS9G43Y439。
- 主题：默认深空暗色，支持浅色切换；Nexus 蓝黑背景、青蓝 accent、16pt 卡片圆角、54pt 主按钮、深色 Tab Bar 外观。
- 导航：底部 4 个一级入口「首页 / 跟读 / 学习库 / 我的」；复习通过首页 `navigationDestination` 推入。
- 页面：Today 首页（继续学习/目标/复习/最近）、PracticeHomeView 跟读工作室、Shadowing Library 素材库（搜索、Capsule 筛选、72×72 封面卡）、素材详情（深色 Hero + 底部固定「开始全课」）、练习工作台（沿用共享字幕切句/字幕开关/单句循环 97 遍/按住录音 SOE/有道词卡）。
- 验证：
  1. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：exit 0，PASS。
  2. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：exit 0。
  3. `xcodebuild ... -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：BUILD SUCCEEDED。
  4. `xcodebuild ... -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build`：BUILD SUCCEEDED。
  5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app`：成功安装，Info.plist 为 0.8.0（9）。
- 未验证 / 限制：未在真机或模拟器运行自动化 UI 测试；颜色/布局/Dynamic Type 需真机目测；服务端与已上传课程未改动；有道词典与腾讯云 SOE 需要网络与已配置服务；AI 精讲仍仅在 Mac。


## 历史：0.7 有道词典词卡、直接保存退出与首页重构

- 点词页接入有道公开词典（客户端 HTTPS `dict.youdao.com/jsonapi`）：音标（美/英）、释义、双语例句、短语搭配、近义词、同根词、词形变化、词源；包含加载、失败提示与重试；失败/无网络回退 Mac 本机词库（中文义项、词根词缀、系统词典）。
- 练习页左上角 X 改为直接保存当前位置并退出（不再弹确认对话框）。
- `TodayView` 首页整体重构：日期 Hero、继续学习主卡、快捷数据卡、表达回顾卡、最近课程卡片列表；保留原有真实课程、离线与学习入口逻辑。
- 版本 0.7.0（build 8）；`ios/project.yml` 同步版本号并重新生成 `Info.plist`。
- 验证：
1. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Sources/YoudaoDictionary.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：exit 0，PASS（包含 Mac 标注、本机词典、SOE 解码与有道词典编译）。
  2. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：exit 0。
  3. 通用 Simulator 无签名构建：** BUILD SUCCEEDED **。
  4. 真机签名构建：** BUILD SUCCEEDED **（0.7.0 build 8，Team `AS9G43Y439`）。
  5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ...`：App installed。
- 未验证：真机 UI 运行效果；有道查询依赖网络；本机词库未导出 AI 深度解析段落；FSRS/配对/跨端同步仍待开发。

## 历史：0.6 UI 升级与按住说话录音

- **字幕布局**：英文与中文合并在同一张字幕卡片中；卡片底部共用一个「上一句 / 下一句」切换控件（片段循环、97 遍及其他阶段均适用），不再出现两个重复步进器。
- **按住说话录音**：录音控件改为按住开始说话、松手结束并评分；录音按钮 68pt，重听按钮缩小到 42pt 圆形图标；按住不足 0.35 秒会丢弃并提示，录音 20 秒自动结束评分。麦克风权限、腾讯云 SOE 接口与 503/错误提示保持上一版。
- **视觉与动效**：`Theme.swift` 增加渐变页面背景、卡片阴影、按压缩放样式；练习页重做顶栏、深色渐变阶段卡片、字幕卡片、进度信息卡、悬浮底部 Dock、波形动画与数字过渡；尊重「减少动效」。
- **未改动**：服务端接口、已上传课程、训练计数规则、Mac 真实课程来源与离线播放。

### 验证命令与结果（2026-01-01，0.6.0 build 7）

1. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：exit 0，PASS。
2. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：exit 0；`ios/Info.plist` 版本 0.6.0 / build 7。
3. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：exit 0，`** BUILD SUCCEEDED **`。
4. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build`：exit 0，`** BUILD SUCCEEDED **`。
5. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app`：成功（App installed，com.kael.shadowingtalk.ios）。

**不包含 / 未验证**

- 本机没有 Simulator runtime，未在真机上自动执行 UI/音频验证；视觉与按住录音交互需人工真机确认。
- 本轮未改动服务端或课程数据，未重新跑服务端单测（上一轮 0.5 已通过 20 项）。

## 历史：0.5 字幕控制、单句循环 97 遍与腾讯云 SOE 发音评分

**执行环境**：macOS；Xcode 27.3、iOS 27.3 SDK、XcodeGen、ffmpeg；真机 iPhone `Luna_iphone`（UDID `00008160-00141D2E04C14036`）已配对；无 Simulator runtime。版本 `0.5.0` build `6`，Team `AS9G43Y439`，bundleID `com.kael.shadowingtalk.ios`。

**实现范围**：

- 字幕：英 / 中 chips 改为独立开关，可在任意阶段组合显示中英、仅中文、仅英文或全部关闭；片段循环（100LS 第 4 阶段）默认中英，单句循环（长按播放或「单句循环」chip）默认开启中英字幕，可随时关闭任意一种或全部；第 5 阶段（97 遍）默认隐藏但可手动开启字幕，且允许切句与单句循环。
- 句导航：英文与中文字幕块下方各有一个紧凑圆角上一句/下一句步进器（44pt 点击区 + 居中 `n / N`）；允许所有阶段切句与左右滑动；移除旧宽条导航。
- 97 遍单句跟读：单句循环每次完成自动累计当前句 `drillLaps["blind:<sentenceID>"]` 与总 `blindRounds`（上限均 97）；第 5 阶段可在任一句上循环累计 97 遍后点「完成 97 遍」，也可按旧流程完整盲跟后确认。上下文显示总进度与当前句进度。
- 腾讯云 SOE 发音评分：`ios/Sources/SOEModel.swift` 复用 Mac 结果模型；`SOERecorder.swift` 申请麦克风权限并录制 16kHz 单声道 16-bit WAV（最长 20 秒，自动停止），调用 `CloudAPI.evaluateSOE`；记录按钮位于播放键旁，适用于 100LS 第 2（英文）、3（片段）、4（97）阶段与七步第 6 阶段；结果 sheet 显示总分/等级、准确度/流利度/完整度、逐词着色与低分词、改进建议、回放录音与再录一次；失败显示诚实错误，不伪造分数。
- 词卡与关闭按钮：点词词卡标题保留用户点击词形；移除「在线翻译 / 有道」措辞，脚注改为释义、例句与词根词缀来自 Mac 本机词库，AI 深度解析请在 Mac 使用；保留中文义项、词根词缀·关联单词、macOS 系统词典·义项与例句、原句上下文、收藏与系统朗读。所有 sheet 右上角改为圆形 X 关闭按钮（32pt 视觉、44pt 点击区）。
- 服务端：`server/cloud_library.py` 新增 `POST /api/cloud/v1/soe/evaluate`（Bearer 鉴权、JSON `{refText, audioBase64}`、12MB 上限、不占库锁），通过 `server/soe_client.py` 代理调用腾讯云 SOE-N；配置从数据目录 `soe_config.json`（或 `SHADOW_SOE_DIR`）读取，密钥不下发手机；缺配置/关闭返回 503，参数/音频/上游错误分别 400/502。修复 `pcm_from_wav_bytes` 的 WAV `fmt` 解析（`<HHIIHH`）；`websocket-client` 装在本地 `~/Library/Application Support/ShadowingTalkCloud/pydeps` 与远端 `/opt/shadow_cloud/pydeps`。

**可复现命令与结果**：

1. 服务端测试：`python3 -m unittest server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration` → 退出 **0**，20 项通过。
2. SOE 实际调用（3 秒 16k 单声道 WAV，`refText = What are you becoming?`）：本地 `http://127.0.0.1:8091/api/cloud/v1/soe/evaluate` 与远端 `https://152.136.109.23/api/cloud/v1/soe/evaluate` 均返回 HTTP **200**（overall 56.9、grade 需加强、11 个词、durationSec 3.0）；缺少 Bearer 返回 401。远端 nginx 仍保留原站点与 `/api/cloud/` 反代。
3. 纯模型检查：`swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks` → 退出 **0**，PASS（含 SOE 结果解码断言）。
4. `xcodegen generate --spec ios/project.yml` → 退出 **0**；Info.plist 确认 `CFBundleShortVersionString = 0.5.0`、`CFBundleVersion = 6`、含 `NSMicrophoneUsageDescription`。
5. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build` → 退出 **0**，`** BUILD SUCCEEDED **`（日志 `ios/.build-device.log`）。
6. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app` → `App installed`。

**不包含 / 未验证**：

- 真机 UI、录音权限弹窗、麦克风录音、SOE 评分 sheet、字幕切换、单句循环累计与词卡显示仍需人工实测；构建/安装成功不等于运行验收。
- SOE 依赖服务端已配置腾讯云密钥与可用配额；评分结果不跨设备同步、不写入历史或 FSRS；词卡不含 Mac 的 AI 生成「词根拆解与记忆」段与在线翻译。
- 进度/FSRS/收藏/精讲仍不跨端同步；无账号系统、无配对/撤销/Handoff/APNs。0.4 历史记录见下节；0.5 复盘见 [RETROSPECTIVE_05.md](RETROSPECTIVE_05.md)。

## 历史：0.4 Mac 真实课程、服务器/局域网与图标

**执行环境**：macOS；Xcode 27.3、iOS 27.3 SDK、XcodeGen、ffmpeg；真机 iPhone `Luna_iphone`（UDID `00008160-00141D2E04C14036`）已配对；无 Simulator runtime。

**实现范围**：

- 课程来源改为真实 Mac 库：`tools/mac_library_export.py` 读取 `~/Library/Application Support/ParrotShadowing/shadowing.sqlite` 的 `video_cache`（只读）与 `local_engine/media/*.m4a`，通过 `tools/cloud_upload.py` 上传。10 门 Mac 课程（含 251 节/1473 句《疯狂动物城1》209MB）已上传。
- Cloud v1 清单向后兼容扩展：小节可选 `startMs/endMs/startLabel/endLabel/wpm/level/levelBasis/difficulty/changes`，句子可选 `durMs/words[{w,t,e}]/changes[{type,from,to,hint}]/chunks`；`server/cloud_library.py` 校验并保留，`tools/cloud_upload.py` 透传，iOS `Models.swift` 可选解码。
- iOS 今天/课程只展示真实云库与离线课程，不再混入 6 个 Demo；详情展示真实标注来源；练习按 Mac `words` 时间高亮当前词、连读/弱读/变音下划线、词卡显示真实 `changes` 提示；保留 03 设计令牌、训练规则、诚实边界。
- App 图标：`ios/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`（1024×1024，无 alpha，源自 Mac 品牌图标），`ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon`。
- 版本 `0.4.0` build `2`；连接页新增“填入服务器 / 填入局域网”快捷地址。
- 服务端：`152.136.109.23` 上新增 `/opt/shadow_cloud/cloud_library.py`、`shadow-cloud.service`（127.0.0.1:8091，`/var/lib/shadow_cloud`，5GB 配额）、nginx `location ^~ /api/cloud/`（600m 上限、关闭缓冲）反代；保留原 exhand 站点。
- 局域网：Mac LaunchAgent `com.kael.shadowcloud` 监听 `0.0.0.0:8091`（`~/Library/Application Support/ShadowingTalkCloud/data`），与远端同数据。

**可复现命令与结果**：

1. `python3 -m unittest server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration`：退出 **0**，全部测试通过（见终端记录）。
2. `SHADOW_CLOUD_TOKEN=... python3 tools/mac_library_export.py --server http://127.0.0.1:8091 --allow-insecure-local`：退出 **0**，10 门课程全部 `success`；随后 rsync 数据目录到远端并 `systemctl start shadow-cloud`，`systemctl is-active shadow-cloud` → `active`；`curl -H "Authorization: Bearer ..." https://152.136.109.23/api/cloud/v1/health` → `{"version": "1", "status": "ok"}`；`/materials` 返回 10 项且含 words/changes；`https://152.136.109.23/` 既有站点仍返回 200。`nginx -t` 通过。
3. `xcodegen generate --spec ios/project.yml`：退出 **0**；`plutil` 确认 `CFBundleShortVersionString = 0.4.0`、`CFBundleVersion = 5`。
4. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：退出 **0**，新增 `Mac annotation manifest decoding` 断言。
5. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build`：退出 **0**，`** BUILD SUCCEEDED **`；产物包含 `AppIcon60x60@2x.png` 与 `Assets.car`，版本 0.4.0。
6. `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app`：`App installed`，bundleID `com.kael.shadowingtalk.ios`。

**不包含 / 未验证**：

- 真机 UI 启动、首次连接、局域网权限弹窗、下载、音频播放与词级高亮仍需人工实测；本记录不把构建/安装成功当作运行验收。
- 进度/FSRS/收藏/精讲/录音评分未跨端同步；iOS 仍无录音 API、无账号系统、无配对/撤销/Handoff/APNs；词义/音标/例句未随库提供；封面图与视频画面未随库提供。
- 历史 0.3 记录见下节；0.4 复盘见 [RETROSPECTIVE_04.md](RETROSPECTIVE_04.md)。

## 历史：0.3 设计 03 移动端落地

**执行环境**：macOS；Xcode / Swift 6.4.4、iOS 27.3 SDK、XcodeGen 可用；**没有可用 Simulator runtime**。未安装到真实 iPhone，未配置签名，未下载运行时。

**实现范围**（仅原生客户端；未改 `mac/`、服务端或云库协议）：

- 03 视觉令牌：浅深色完整色板（纸/表面/线/文字/品牌/信息/橙/紫/危险/连读）、固定练习舞台渐变 `#0E1F1D → #18332F`（替代 0.2 的 `#173E31`）、系统衬线英文句（New York，替代 Georgia）、Rounded 数字、20/16 页边距、560 最大阅读宽、按钮/卡片/舞台/徽标圆角与 0.5pt 细线、Dynamic Type 与 `大字号` 上限。
- 今天 / 课程 / 复习 / 我的按 03 版式重排；课程增加「来自 Mac」筛选；详情增加封面脊线、轨道色块、精讲/连读标注的「在 Mac 使用」占位；我的增加「与 Mac 联动」卡、能力边界页（10 项能力与 `待开发 / 在 Mac 使用` 状态）；当前构建只显示诚实的 `.localOnly`，不伪造已同步/冲突/配对。
- 专注练习：深林舞台渐变 + 大号遍数 + 波形；左右滑切句；长按播放键单句循环；0.75×/1.0×/1.25× 速度；一键跟读姿势（盲听遮罩 + 单句循环 + 0.75×，手动改动退出）；点词词卡与收藏；遍数反馈由弹窗改为行内「再听一遍」，满阶段使用 bottom sheet 摘要；保留全部七步/100LS 训练门槛与旧快照/无媒体/无字幕规则。
- 复习：三档彩色评分按钮（不认识/模糊/认识）与左右上滑手势、medium 出处 sheet、复习剩余与结束文案；仍为本机会话队列，非 FSRS。
- 播放器：Now Playing 元数据与播放/暂停/切句远程命令；系统中断/耳机断开暂停并回到当前句开头（不计本遍）；保留 seek generation 与一次性 finish；新增 `LinkageModel.swift` 纯模型与检查。
- 版本统一为 `0.3.0`（`ios/project.yml`、重新生成的 `ios/Info.plist` 与 README）。

**最终可复现命令与结果**：

1. `xcodegen generate --spec ios/project.yml`：退出 **0**，重新生成工程与 `ios/Info.plist`；`plutil` 确认 `CFBundleShortVersionString = 0.3.0`、`CFBundleVersion = 1`。
2. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：退出 **0**，日志出现 `** BUILD SUCCEEDED **`；仅有 AppIntents metadata extraction skipped 警告，无 Swift 编译错误（最终日志 `ios/.build-output.log` 为被忽略文件）。
3. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：退出 **0**，输出 `PASS: URL/root/HTTP credential rules; request contract; draft decoding; six original themes; length and SHA-256 integrity; full-unit training credit policy; subtitle rules; offline states; saved-expression migration; review reinsertion; linkage status copy and capability boundaries`。
4. 源码扫描：`rg` 未发现 `AVAudioRecorder`、`AVAudioEngine`、`requestRecordPermission`、`NSMicrophoneUsageDescription`、`SFSpeech` 或 `speechRecognizer`（输出 `NO_RECORDING_APIS`）；`URLSession` 仅在 `CloudService.swift`（真实云连接/下载层）。

**不包含 / 未验证**：

- 没有可用 Simulator runtime，**未运行 iOS App、未安装真机、未执行 UI 快照或 VoiceOver**。播放器循环/速度/Now Playing/远程控制/系统中断、横竖屏锁定、滑动手势、动态字体实际布局、Keychain、HTTPS/ATS 与下载仍需真机验收；编译和纯模型检查不能替代这些验收。
- 03 中的 Mac 联动（配对、发送到手机按钮、进度续学与冲突、精讲/连读标注随课、FSRS/收藏同步、Handoff/APNs/局域网/录音评估）、锁屏 Now Playing 完整阶段信息、蓝牙延迟补偿、3-column iPad 均未实现。云库 Cloud v1 仍为单用户单静态令牌，没有账号隔离或同步接口。
- 设计稿 `design-system.html` 与 02 原型中的“已同步”等状态只是设计示意；原生 0.3 未伪造这些状态。规格映射、故意偏差与遗留项见 [RETROSPECTIVE_03.md](RETROSPECTIVE_03.md)。

## 历史：0.2 重设计 02 原生落地

**执行环境**：macOS；Xcode / Swift 6.4.4、iOS 27.3 SDK、XcodeGen 可用；**没有可用 Simulator runtime**。未安装到真实 iPhone，未配置签名，未下载运行时。

**实现范围**（仅原生客户端；未改旧 `server/app.py`、`mac/` 或云库协议）：

- 四 Tab「今天 / 课程 / 复习 / 我的」，移除一级下载 Tab；统一暖纸 / 深林 / 翡翠主题、浅深色动态颜色、系统衬线英文字体、≥44pt 可点目标与 ≥52pt 主按钮。
- 今天资源门控与继续卡；课程统一搜索与全部 / 在学 / 已下载筛选；详情资源状态、旧快照与云端新时间轴隔离、真实下载阶段/取消/重试；我的真实连接测试、本机存储条数与容量、文本收藏、大字号/减少动效开关。
- 全屏专注练习：七步目标与字幕规则、完整单元计遍、未满遍数仅「再听一遍」、100LS 中文等待/提前听与不显示英文、逐句独立 10 遍、第 5 阶段 97 遍累积、阶段先预览后显式开始、无媒体/无字幕不计数、单词/短语/整句写入本机收藏、本次难句筛选、退出确认保存句/阶段/遍数。
- 本机复习页使用 `SavedExpressionStore` 与 `ReviewSession`：揭晓后三档评分，again/hard 回插本轮、good 移出；明确标注非 FSRS，并可选择 3 条原创示例。七步第 7 步明确未实现录音/评分，可手动完成本轮。
- 版本统一为 `0.2.0`（`ios/project.yml` 与重新生成的 `ios/Info.plist`）。

**最终可复现命令与结果**：

1. `xcodegen generate --spec ios/project.yml`：退出 **0**，重新生成工程与 plist；版本 `0.2.0`。
2. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：退出 **0**，日志出现 `** BUILD SUCCEEDED **`；仅有 AppIntents 未依赖的 metadata extraction skipped 警告，无 Swift 编译错误。最终日志保存在会话临时目录 `native-final-build-3.log`，并同步到被忽略的 `ios/.build-output.log`。
3. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：退出 **0**，输出 `PASS: URL/root/HTTP credential rules; request contract; draft decoding; six original themes; length and SHA-256 integrity; full-unit training credit policy; subtitle rules; offline states; saved-expression migration; review reinsertion`。
4. 源码扫描：`rg` 未发现 `AVAudioRecorder`、`AVAudioEngine`、`requestRecordPermission`、`NSMicrophoneUsageDescription`、`SFSpeech` 或 `speechRecognizer`；`URLSession` 仅在 `CloudService.swift`（真实云连接/下载层）。

**不包含 / 未验证**：

- 没有可用 Simulator runtime，**未运行 iOS App、未安装真机、未执行 UI 快照或 VoiceOver**。Keychain、HTTPS/ATS、真实连接与下载、AVPlayer 异步 seek/EOF/中断、大字号实际布局与系统权限仍需真机验收；本页编译和纯模型检查不能替代这些验收。
- 未实现录音/麦克风、发音评分、AI 精讲、真正 FSRS、跨设备学习进度或 SRS 同步、后台下载/断点续传；复习页是本机文本会话队列，不会计算记忆调度。云端仍是单用户单令牌私人库，没有公网部署、账号或租户隔离。
- 设计原型 `docs/ios/index.html` 的浏览器证据属于 [VALIDATION.md](VALIDATION.md) 的模拟验证，不是本页的原生运行证据。

## 历史：0.1 首批验证记录（旧构建证据）

以下内容记录 0.1 首批阶段；其中“当前”等表述仅指当时，现由上方 0.2 记录取代。

### 最终播放竞态修正复核

仅修正 `PlayerModel.swift` / `PracticeViews.swift`：每轮播放使用 generation；stop/load 使旧 seek 与观察回调失效；seek 成功并核对 generation / item 后才开始播放。时间观察与 EOF 都进入同一个 `finish`，要求当前 generation、playing 且非 seeking，只发布一次完成；读取当前 player 时间，不使用 seek 前排队的旧时间值。100LS 英文精学的额外完整播放入口清除两种 ready 标记，避免上次完整播放结果沿用。

最终重新执行：

```sh
swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Checks/main.swift -o ios/.build/checks/model-checks
ios/.build/checks/model-checks
xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build
```

上述命令以 `&&` 联合执行，最终退出 **0**；纯模型 PASS，`BUILD SUCCEEDED`。日志仍为被忽略的 `ios/.build-output.log`；仅 AppIntents metadata extraction skipped 提示，无 Swift 编译警告。现有纯模型检查覆盖完整单元计数策略，不运行 AVPlayer 异步回调；seek/EOF 竞态已代码复核并编译，仍未宣称播放器运行时测试通过。

### 已执行

1. `/opt/homebrew/bin/xcodegen generate --spec ios/project.yml`：退出 **0**，生成 `ios/ShadowingTalk.xcodeproj`。
2. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：最终退出 **0**，arm64 与 x86_64 `BUILD SUCCEEDED`；本地完整日志 `ios/.build-output.log`（被全局 `*.log` 忽略，不作为交付文件）。仅剩 AppIntents 未依赖的 metadata extraction skipped 警告，无 Swift 编译警告。
3. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：退出 **0**，实际执行 macOS 纯模型检查：服务根路径限制、HTTPS/私网 HTTP、凭证URL拒绝、Bearer请求构造、media=null草稿、6主题18原创句、媒体长度/SHA-256失败拒绝，以及七步完整单元才计遍策略。
4. `python3 docs/ios/validate.py`：最终退出 **0**，原型 HTML/内联JS、无外部资源/网络/麦克风 API、关键 action 检查通过；新增 `cloud.html` 静态HTML与JS语法检查通过。

最后三项联合命令于最终代码修正后执行，整条退出 **0**。编译产物及纯模型测试二进制在 `ios/.build/`，该目录已被 `ios/.gitignore` 忽略。`Info.plist` 由 XcodeGen 生成并保留，Xcode 工程可从 `project.yml` 重建，不提交生成工程。

纯模型检查不执行 URLSession / AVPlayer / Keychain 系统调用。完整七步播放、100LS 第3遍完整播放门槛、旧媒体/新时间轴拒绝均有代码防护，但播放器异步行为和设备中断仍需真机运行验收；没有把编译或纯函数验证称作端到端测试。

### 不包含

没有可用 Simulator runtime，未运行 iOS App、未安装真机、未配置签名、未下载运行时。网络端到端由主会话整合；构建通过不能替代真实 iPhone HTTPS/ATS/下载/Keychain/播放/字幕计数与可访问性验收。

HTML `cloud.html` 是模拟扩展示意，完全没有网络请求、真实密钥或真实音频；它不代表原生 UI 截图。
