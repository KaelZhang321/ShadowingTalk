# 0.7 复盘：有道词典词卡、直接保存退出与首页重构

## 1. 用户反馈与落地对照

| 用户反馈 | 落地 |
| --- | --- |
| 1. 点词页还是没有有道释义、例句、近反义词等 | 复制 Mac 已有的 `YoudaoDictionary` 客户端到 iOS；点词页改为有道优先：美/英音标可点读、释义（含英文释义展开）、双语例句、短语搭配、近义词、同根词、词形变化、词源；带加载状态、失败提示与“重试查询有道”；无网络或失败时回退 Mac 本机词库（中文义项、词根词缀、系统词典）。 |
| 2. 左上角 X 直接返回，默认保存 | 练习页 `topBar` 的 X 改为 `stopAndClear(); persist(); dismiss()`：立即保存当前阶段与句子位置并返回，不再弹确认对话框。 |
| 3. 首页样式不好看、没有设计感 | `TodayView` 全面重构：日期 Hero + 品牌渐变/装饰、继续学习主卡（轨道色光晕、进度条、状态徽章）、三张快捷数据卡（离线课程 / 表达收藏 / 当前阶段）、表达回顾卡、最近课程卡片列表；支持按压与内容动效，遵循“减少动效”。 |

## 2. 实现说明

- 字典请求由客户端直接访问 `https://dict.youdao.com/jsonapi`，内存缓存 200 条；服务端不保存查询内容。
- 本地词典继续作为离线兜底和补充（词根词缀、系统词典义项与例句），避免无网络时词卡空白。
- 首页保留原有数据来源与导航逻辑：真实 Mac 云库/离线快照/续学位置/表达收藏/最近课程；不新增伪造数据。
- 版本升级到 `0.7.0`（build 8），`project.yml` 与 `Info.plist` 同步。

## 3. 验证证据

- 纯模型检查（含 `YoudaoDictionary.swift`）：`swiftc ... && ios/.build/checks/model-checks` → PASS，exit 0。
- `xcodegen generate --spec ios/project.yml` → exit 0。
- 通用 Simulator 构建（`CODE_SIGNING_ALLOWED=NO`）→ ** BUILD SUCCEEDED **。
- 真机签名构建（Team `AS9G43Y439`）→ ** BUILD SUCCEEDED **（0.7.0 build 8）。
- `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ...` → App installed（Luna_iphone，bundle `com.kael.shadowingtalk.ios`）。

## 4. 未验证与边界

- 尚有真机 UI 运行的人工验收未由自动化完成；本次只验证编译与安装。
- 有道查询需要网络；失败时回退本机词典，不生成伪造释义或近反义词。
- 本机词库未导出 Mac 的 AI 深度解析段落；AI 深度解析仍只在 Mac 使用。
- FSRS 排期、设备配对、跨端进度/收藏同步仍未实现。
