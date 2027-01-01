# 设计 03 移动端落地与一致性复盘

版本：原生开发预览 **0.3.0**。范围：把 [PRODUCT_DESIGN.md](PRODUCT_DESIGN.md) 与 [design-system.html](design-system.html) 的移动端部分落地到 `ios/`，并在开发后逐项对照规格复盘。**验证边界：只完成无签名 generic Simulator 构建与 macOS 纯模型检查；本机没有 Simulator runtime，未运行 App、未上真机，未做截图、Dynamic Type 实机排版或 VoiceOver 检查。**

## 1. 结论

- 03 的视觉系统（色板、固定练习舞台渐变、系统衬线英文句、Rounded 数字、间距/圆角/细线、Dynamic Type 上限）已替换 02 的旧值。
- 四 Tab 信息架构保留并微调：课程增加「来自 Mac」；我的顶部固定「与 Mac 联动」与独立能力边界页；练习全屏隐藏 Tab。
- 03 新增的主要触屏/系统交互已落地：滑动切句、长按单句循环、0.75×/1.0×/1.25× 速度、一键「跟读姿势」、点词词卡、三档彩色复习评分与滑动、无弹窗遍数反馈、阶段摘要 sheet、系统中断回到本句开头、基础 Now Playing 与远程控制。
- 所有未实现的 Mac 联动、同步、FSRS、录音评分、AI 精讲、连读/词义/音标标注均保持诚实提示，**界面不会显示“已同步”**。联动能力边界页逐项列出 10 项能力与阶段。
- 已同步更新 02 文档中与 03 冲突的旧令牌/字号/组件描述，并在 02、03、README、验证记录之间互链，避免文档互相矛盾。

## 2. 规格 → 实现矩阵

| 03 规格 | 实现位置 | 状态 / 说明 |
| --- | --- | --- |
| 四个 Tab：今天 / 课程 / 复习 / 我的 | `ShadowingTalkApp.swift`、四个根视图 | 已落地；练习全屏隐藏 Tab；我的标题改为「我的」并保留 `YOUR OWN PACE` 眉题 |
| 色板：浅/深色全部令牌 | `Theme.swift` `Brand` | 已落地：paper/surface/line/ink/muted/green/brandDeep/info/amber/orange/violet/red/liaison；练习舞台固定 `#0E1F1D → #18332F`，覆盖 02 的 `#173E31` |
| 七步 = 品牌绿、100LS = 紫 | `LearningTrack.color`、列表脊线、轨道块、进度点、练习舞台强调 | 已落地 |
| 按钮对白字对比度 | `Brand.buttonFill`/`buttonFillPressed` + `PrimaryButtonStyle`/`RatingButtonStyle` | 已落地：实色按钮固定用 `#167D6B` / `#0F5E50`（白字 5.02 / 7.67），深色模式也保持可用对比；复习评分用固定危险/橙/品牌填充 |
| 字阶：28/22/20、练习句 26、复习句 24、正文 17、副文 15、脚注 13、徽标 11 | `Theme.swift` 字体辅助、各视图 | 已落地。界面与中文系统字体；英文句子 New York `.serif`（替代 Georgia）；数字 Rounded + `monospacedDigit`；练习句 Dynamic Type 上限 40 |
| Dynamic Type 与 AX 规则 | `AppMetrics`、`scaledFont`、`.dynamicTypeSize` 上限、换行布局 | 部分可静态确认：使用系统文字样式/相对缩放；「大字号」设置把上限提高到 `.xxxLarge`。≥XXXL 的换行/弹窗行为尚未实机验收 |
| 间距/触控/圆角/线宽：20（≤375 为 16）、24/12/8、44/52、14/16/24/28/6、0.5pt | `AppMetrics`、`PageScroll`、`PaperCard`、各按钮样式 | 已落地；阅读最大宽 560 |
| 详情：封面脊线、轨道选择、资源卡、下载状态、精讲/标注行 | `MaterialDetailView.swift` | 已落地；精讲/连读标注因 Cloud v1 无字段，只显示「在 Mac 使用」占位 |
| 今天：状态行 → 标题 → 继续卡 → 复习入口 → 最近课程 | `TodayView.swift` | 已落地；状态行显示真实连接状态与本机模式联动状态，不显示虚构同步 |
| 课程：搜索 + 全部/在学/已下载/来自 Mac | `CoursesView.swift` | 已落地；来自 Mac = 非内置原创文本 |
| 练习：深色舞台、进度点、大号遍数、波形、句子区、底部主控 | `PracticeViews.swift` | 已落地；深林渐变 24 圆角；64pt 主播放按钮；左右滑切句、长按循环、速度与跟读姿势、点词/短语/整句收藏 |
| 复习：剩余、揭晓、不认识/模糊/认识、滑动、出处 medium sheet | `ReviewView.swift` | 已落地；三档彩色按钮 + 左右上滑快捷评分；出处 sheet 为 medium；未实现听原句 |
| 我的：与 Mac 联动置顶、存储、收藏、外观/无障碍、能力说明 | `ProfileView.swift`、`MacLinkageView` | 已落地；联动状态仅 `.localOnly`，能力边界 10 项 |
| 联动状态文案 §7.4 | `LinkageModel.swift` | 文案全部实现并由纯模型检查断言；当前 UI 只消费 `.localOnly`，其它状态待 P1/P2 接入，**不伪造** |
| 文案规则：遍/句/课，固定术语，错误给下一步 | 各视图、`TrainingPolicy` | 主要路径已对齐；状态文案与不实现能力文案保持诚实 |
| 触觉与减弱动效 | `Haptics`、`appReduceMotion` | 触觉在系统 Reduce Motion 或 App「减少动效」开启时关闭；界面过渡在减弱动效下禁用/缩短 |
| 系统中断/耳机断开暂停回本句开头 | `PlayerModel.swift`、`PracticeViews.swift` | 已接入 `AVAudioSession` 中断与路由丢失；暂停并回到本句开头、本遍不计完成；触发文案提示。仅编译，未在真机验证 |
| 锁屏 Now Playing / 控制中心 | `PlayerModel.swift` | 基础实现：课程/阶段/当前句元数据、播放/暂停/上一句/下一句远程命令；无封面、无进度阶段、无循环控制。未实机验证 |
| 速度、单句循环、跟读姿势 | `PlayerModel.swift`、`PracticeViews.swift` | 已落地：速度 0.75/1.0/1.25；长按播放键循环当前句；跟读姿势 = 盲听遮罩 + 单句循环 + 0.75×，手动改动即退出并保留改动。速度仅本次会话，不持久化 |
| 遍数反馈无弹窗、阶段摘要 bottom sheet | `PracticeViews.swift` | 已按 03 改为行内「再听一遍」与阶段完成 medium/large sheet；满 97 遍/七步完成仍有独立完成页 |
| 练习仅横屏允许、其它页面竖屏 | `AppDelegate` / `OrientationLock` | 代码已设置：App 默认竖屏，练习页进入允许横竖屏、退出恢复竖屏。需真机验证实际旋转与多任务行为 |
| 服务器 §9 优化（配对、设备令牌、sync、ETag、转码、去重、可恢复上传等） | 未改 `server/` | 全部未实现（除既有 Cloud v1 上传/下载路径），保持设计待开发 |

## 3. 故意偏差与原因

1. **不显示“已同步”状态**：设计稿用已同步状态展示版式，但配对/进度同步不存在。代码只呈现 `.localOnly`（「本机学习 · 尚未支持跨端同步」），并用 `LinkageModel` 纯检查锁定全部 §7.4 文案，P1 接入时直接复用。
2. **标注/词义/IPA/精讲**：Cloud v1 manifest 只接受 `id/title/sections/sentences(text/translation/startMs/endMs)` 等字段，没有连读、变体、失去爆破、重点词、词义或音标。因此未绘制连读波浪线/连接符/爆破点；练习「连读」按钮说明标注暂不可用；点词打开词卡 sheet（而非 iPad 式锚定 popover），只保存原词并说明词义/音标/例句在 Mac 使用；详情精讲行显示「在 Mac 使用」。未伪造任何标注数据。
3. **复习出处不播放原句**：出处 sheet 只展示来源、原文与中文并说明本机模式，没有接入原句播放器；规格中的「听原句 / 跟读此句」待 P2 或后续音频回放实现。
4. **循环与跟读姿势受训练规则约束**：完整单元阶段与 100LS 严格阶段（1/2/5 等）不允许单句循环，长按会提示先完成完整单元；跟读姿势在单句阶段启用遮罩+循环+0.75×，在完整单元阶段只设置遮罩与 0.75× 并提示完整单元播放。这样保留 100LS/七步计遍门槛，不用手势绕过规则。
5. **遍数反馈从 02 的原型弹窗改为 03 的行内反馈**：原生 0.3 满遍数不再自动弹 sheet；阶段完成后才显示阶段摘要，七步完成/97 遍完成仍显示独立总结。`docs/ios/index.html` 仍是 02 原型与其旧弹窗，只作为历史设计演示，未改。
6. **颜色实现**：03 的深色品牌色 `#74CCB4` 在白字按钮上对比不足，因此实色按钮在两个模式都用 `#167D6B`（按下 `#0F5E50`）；复习评分同理使用固定的危险/橙/品牌填充，保证白字可读。品牌动态色仍用于文字/进度/选中强调。
7. **状态/文案细节**：复习页主标题改为「复习」以匹配 03 关键屏；「不认识」替代旧「忘记」；课程空库文案保留诚实引导（在 Mac 上传并用工具同步），没有虚构 Mac「发送到手机」按钮。
8. **Now Playing**：只实现基础元数据和播放/暂停/切句，不含阶段/遍数控制中心按钮、封面、循环命令；蓝牙延迟补偿未实现。
9. **速度与偏好**：速度是会话内状态，不写入 UserDefaults；03 将偏好同步列为可选项，当前不持久化。

## 4. 文档一致性修正

- [DESIGN.md](DESIGN.md)：顶部落地状态更新为 0.3；第 2 节补充「来自 Mac」与 Mac 联动入口；练习遍数反馈说明 03 原生改为行内；第 5 节视觉令牌整表替换为 03 数值（舞台渐变、New York 衬线、字阶、20/16 页边距、14/16/24 圆角、0.5pt 线、最大宽 560）；第 7 节实现映射补充 0.3；第 9 节指向复盘文档。
- [PRODUCT_DESIGN.md](PRODUCT_DESIGN.md)：顶部状态注明 03 UI/UX 已落地、联动仍未实现；第 10 节加 0.3 落地记录；第 11 节舞台色取舍更新为已跟进。规格正文（色板/字号/联动/服务端/分期）未改动。
- [NATIVE_VALIDATION.md](NATIVE_VALIDATION.md)：新增 0.3 验证记录（命令、退出码、输出、限制），保留 0.2/0.1 历史。
- [../ios/README.md](../ios/README.md)：版本、已落地范围、边界与验证命令更新到 0.3。
- [design-system.html](design-system.html) 作为可视化规范源未修改；其中的“已同步”状态与 Mac 联动面板仍标注为待开发/示意，对应真实实现的诚实本机模式。
- [VALIDATION.md](VALIDATION.md) 仍是 02 原型的浏览器模拟验证记录，不冒称 03 原生运行验收。

## 5. 验证证据与剩余风险

在最终源码状态执行：

1. `xcodegen generate --spec ios/project.yml`：退出 **0**；`plutil` 确认版本 `0.3.0`。
2. `xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/.build CODE_SIGNING_ALLOWED=NO build`：退出 **0**，`** BUILD SUCCEEDED **`；仅 AppIntents metadata extraction skipped 警告。
3. `swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks`：退出 **0**，输出包含 `linkage status copy and capability boundaries` 的 PASS。
4. 源码扫描：无录音/语音识别 API 与 `NSMicrophoneUsageDescription`；`URLSession` 仅在 `CloudService.swift`。

**仍待验收 / 后续优先级**：

1. **真机运行验收（最高优先）**：未运行过 App。需要在 iPhone 验证：深浅色/动态字号下的实际排版、VoiceOver 顺序与可点目标、播放器速度/循环/结束事件、Now Playing 与远程/锁屏控制、来电/耳机中断、横竖屏锁定、Keychain、HTTPS/ATS、下载与离线播放。
2. **P1 联动**：扩展 manifest 的标注/精讲字段、配对二维码与设备令牌、进度同步与冲突选择、Mac 发送到手机入口；当前 `LinkageModel` 只提供文案与能力状态。
3. **P2 复习同步与账号隔离**：需要先确定账号体系（见 03 §11）；当前本机复习不是 FSRS。
4. **音频回放补齐**：复习出处听原句、阶段/进度写回 Now Playing、蓝牙延迟补偿；以及持久化速度等偏好。
5. **文档维护**：新增能力应同步更新本矩阵和 `PRODUCT_DESIGN.md` 的阶段状态，避免设计稿重新领先于实现。
