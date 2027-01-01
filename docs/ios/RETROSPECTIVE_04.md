# 0.4 复盘：从演示课程到 Mac 真实课程（服务器 + 局域网）

## 1. 目标

用户反馈 0.3 真机首屏是 6 个原创 Demo，而不是 Mac 里已有的课程；要求：

- 课程与数据来自 Mac，而非独立演示产品；
- 课程功能尽量与 Mac 一致（真实字幕、词级时间、连读/弱读标注）；
- 基于产品设计继续调整，保持 03 的设计语言与诚实边界；
- 有 App 图标；
- 同时支持**远程服务器**与**局域网**访问，并部署到真机。

## 2. 已落地

| 范围 | 实现 |
| --- | --- |
| 真实课程库 | `tools/mac_library_export.py` 只读 Mac `shadowing.sqlite` 的 `video_cache` + `local_engine/media/*.m4a`，经 `tools/cloud_upload.py` 上传 Cloud v1。当前 10 门真实 Mac 课程（含《疯狂动物城1》251 节 / 1473 句）已同步。 |
| 清单扩展（向后兼容 v1） | `server/cloud_library.py` 与 `tools/cloud_upload.py` 支持并校验可选 Mac 字段：小节 `startMs/endMs/startLabel/endLabel/wpm/level/levelBasis/difficulty/changes`；句子 `durMs/words[{w,t,e}]/changes[{type,from,to,hint}]/chunks`。旧清单仍可解析；iOS `Models.swift` 全部为可选字段。 |
| iOS 课程来源 | 今天、课程的最近/列表/搜索筛选只显示云端与离线真实课程，不再混入 DemoLibrary；空状态引导连接资料库。Demo 仅保留为显式“原创文本预览”和复习示例。 |
| 课程功能对齐 | 详情显示真实“连读与单词标注”来源；练习句使用 Mac `words` 词级时间高亮当前词；保留 03 的衬线句、点词、选短语、收藏；词卡显示 Mac `changes` 的类型/原词/提示（不伪造音标词义）；连读 chip 可开关，无数据时如实提示；重点连读词加粗并着色下划线（连读绿、弱读琥珀、变音紫、失去爆破/脱落红粗线）。 |
| 图标与版本 | 新增 `ios/Resources/Assets.xcassets/AppIcon.appiconset`（源自 Mac 品牌图标 1024，去 alpha），target 设置 `ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon`；版本 0.4.0 (build 5)。 |
| 连接便捷 | App 连接页提供“填入服务器 / 填入局域网”快捷按钮；服务器地址 `https://152.136.109.23`，局域网 `http://192.168.1.9:8091`（需开启局域网 HTTP 开关）。令牌仍只写 Keychain，不写仓库/文档。 |
| 服务器部署 | 远端 `152.136.109.23`：`shadow-cloud.service`（127.0.0.1:8091，数据 `/var/lib/shadow_cloud`，5GB 配额），nginx `location ^~ /api/cloud/` 反代且 `client_max_body_size 600m`、关闭请求/响应缓冲；原有 exhand 站点保持 200。HTTPS `/api/cloud/v1/health` 返回 ok，10 门课程可列出。 |
| 局域网部署 | Mac LaunchAgent `com.kael.shadowcloud` 监听 `0.0.0.0:8091`，数据 `~/Library/Application Support/ShadowingTalkCloud/data`，与远端数据同源（rsync）。同一局域网可访问 `http://192.168.1.9:8091`。 |
| 真机部署 | 使用团队 `AS9G43Y439`、bundle `com.kael.shadowingtalk.ios` 签名构建并 `devicectl install` 到 `Luna_iphone`（0.4.0）。 |

## 3. 明确未实现 / 诚实差异

- **学习进度、FSRS 复习、收藏、精讲/AI、录音与 SOE 评分尚未跨端同步**：Mac `progress`/`ls100`/`srs_cards` 仍在 Mac SQLite，手机端按 03 阶段规划属于 P1/P2。界面继续显示“本机学习 · 尚未支持跨端同步”，不伪造“已同步/冲突”。
- **录音、发音评分、AI 精讲**仍需在 Mac 使用；iOS 0.4 没有麦克风权限或录音 API。
- 词义/音标/例句不在 Mac `video_cache` 导出字段中，词卡只显示真实连读/弱读提示与原文。
- Mac 封面图、真人视频画面未进入 Cloud v1；课程封面仍用标题首字 + 轨道色脊线。
- 单用户静态令牌，不是账号系统；配对二维码、撤销设备、Handoff/APNs/局域网快传仍待 P1–P3。
- 本批未运行模拟器（宿主机无 Simulator runtime）；真机安装成功但 UI/音频行为需用户实测确认。手机首次访问局域网地址会触发 iOS 本地网络授权提示。

## 4. 设计一致性调整

- 维持 03 的色板（连读绿/弱读琥珀/变音紫/危险红）、衬线句、20pt 页边距、圆角与卡片。
- 新增“来自 Mac 的标注”信息层级：详情说明标注来源，练习内用词级高亮 + 下划线提示 + 词卡提示，不使用 Mac 的黄色/橙色旧值。
- 课程列表去掉“含原创无媒体文本”文案，筛选“来自 Mac”现代表真实云库课程。
- 文档同步：`PRODUCT_DESIGN.md` 状态、`DESIGN.md` 状态、`NATIVE_VALIDATION.md` 0.4 证据、`README.md`、`server/cloud/README.md`。`design-system.html` 仍作为 03 设计源，不随实现细节改动。

## 5. 验证证据

1. `python3 -m unittest server.test_cloud_library tools.test_cloud_upload` → 19 tests OK（另运行 `tools.test_cloud_integration` 见 NATIVE_VALIDATION）。
2. `tools/mac_library_export.py --list` → 10 门课程；上传本地/远端后 `GET /api/cloud/v1/materials` 返回 10 项；`imp_BV1YS4y1o7aq` 含 15 条 changes 与 words；`imp_v314150416` 209MB 上传成功。
3. `swiftc ... Models DemoLibrary CloudService LinkageModel Checks/main.swift` → PASS，包含新增 Mac 标注清单解码断言。
4. `xcodebuild ... iphoneos ... BUILD SUCCEEDED`；App 包含 `AppIcon60x60@2x.png`、`Assets.car`，版本 0.4.0。
5. `xcrun devicectl device install app` → `App installed`，bundleID `com.kael.shadowingtalk.ios`。
6. Nginx `nginx -t` 通过并 reload；远端 `systemctl is-active shadow-cloud` → active；公网 health/materials 经 HTTPS 验证；原有站点 `/` 仍返回 200。

## 5.1 练习页底部布局优化（build 5）

- 底部 Dock 改为四列固定操作：**上一步 / 播放 / 重听 / 下一步**；播放键保留 64pt 圆形与长按单句循环，其余三个为带图标与文字的 58pt 圆角按钮。
- 「训练规则」与「切换阶段」收进右上角菜单（ellipsis），不再占用底部左侧；「核对本句」移到字幕芯片行。
- 上一步直接切换到前一阶段（停在 0 时不启用）；下一步沿用原训练门槛与阶段完成摘要（100LS 第 4 阶段逐句复诵确认走同一步骤），不绕过条数/整遍规则；预览模式与纯文本模式下上一步/下一步用于浏览阶段预览。
- 「重听」重新开始当前完整单元/当前句播放，播放中暂停后重播也从起点开始。
- 同时修复全课模式从 0 秒播片头的问题：现在从课程第一句 `startMs` 播到最后一句 `endMs`。
- build 5：上一步/下一步改为**直接切换阶段**（不检查训练门槛）；完成/复诵/盲跟确认移到正文「完成本阶段」按钮。上一句/下一句改为带居中计数的分段导航条；字幕芯片行新增「完整单元」切回整段与「核对」。在整段阶段手动切句后按播放只播当前句（试听不计遍数），点「完整单元」恢复整段。词卡接入 `ios/Resources/lexicon.json`（由 `mac/Sources/WordLexiconExport` 使用 ShadowCore 生成，3687 词）：显示与 Mac 词卡一致的词性、音标、来源、中文义项、词根词缀、关联词、系统词典义项/例句、原句上下文、发音与收藏；在线翻译与 AI 深解析仍只在 Mac。

## 6. 下一步

1. 用户在手机「我的 → 私人资料库」粘贴令牌 → 选择服务器或局域网 → 保存并真实测试 → 课程刷新。
2. 真机验证局域网权限弹窗、下载 209MB 课程、词级高亮/连读提示与离线播放。
3. P1：Mac 侧配对/发送、进度续学与冲突；P2：FSRS/收藏同步与账号隔离。
