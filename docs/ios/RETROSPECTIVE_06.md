# 0.6 复盘：练习页视觉与交互升级

## 1. 本轮用户反馈（4 项）

1. 中英文字幕共用一个「上一句 / 下一句」，片段循环、97 遍等所有阶段一致。
2. 中英文用字幕放在一起，不再分成两个独立区域。
3. 录音改为默认**按住说话、松手结束**；录音按钮放大，重听按钮缩小。
4. 整体 UI、交互、颜色、布局大升级：更现代、更好看，并适当增加动效。

## 2. 落地内容

- **一张字幕卡片**：英文句子（逐词点查）与中文译文放进同一张 `sentenceSurface` 卡片，中间用细分隔线与品牌色竖条分区；卡片底部只保留**一个**共享 `sentenceStepper`（上一句 / 下一句 + 居中序号），片段循环、97 遍、七步与 100LS 所有阶段都复用同一个控件，重复的两个步进器已删除。
- **按住说话录音**：录音控件使用 `DragGesture(minimumDistance: 0)`——按下开始录音，松手立即结束并上传腾讯云 SOE 评分；按住不足 0.35 秒丢弃并提示重新按住；20 秒自动结束并评分；麦克风权限异步等待，松手早于授权则不会误录；VoiceOver 仍可通过自定义操作开始/结束。
- **控件尺寸调整**：播放按钮 68pt（渐变 + 光晕 + 播放态轻微放大），录音按钮 68pt（录音中红色外环、麦克风图标），重听缩小为 42pt 圆形图标按钮并保留 44pt 命中区。
- **整体视觉升级**：`Theme.swift` 增加柔和渐变页面背景 `PageBackdrop`、卡片描边/阴影、按压缩放样式并应用到主/次/幽灵/评分按钮；练习页重做圆形顶栏按钮、加粗渐变进度条、深色渐变阶段卡片（品牌色径向光晕、状态胶囊、数字 `numericText` 过渡）、渐变选中 chips、现代字幕卡片、阶段进度信息卡、圆角悬浮底部 Dock。新增波形动画（`TimelineView` 驱动，减少动效时静态）、阶段/字幕/录音状态切换的克制动效，全部由 `appReduceMotion` 控制。
- **保持不变**：训练计数规则、SOE 服务端与本地/远程接口、Mac 真实课程/离线播放、本机收藏与复习边界；没有新增同步或 AI 能力。

## 3. 修改文件

- `ios/Sources/Theme.swift`：`PageBackdrop`、`PressScaleButtonStyle`、按钮/卡片视觉升级。
- `ios/Sources/PracticeViews.swift`：字幕合并与共享步进器、按住说话录音与尺寸调整、练习页整体视觉/动效、信息卡、波形动画。
- `ios/project.yml`：版本提升到 `0.6.0`（build 7），其余签名/权限配置不变。
- 文档：`ios/README.md`、`docs/ios/NATIVE_VALIDATION.md`、`DESIGN.md`、`PRODUCT_DESIGN.md`、本复盘。

## 4. 验证与部署

- `swiftc` 纯模型检查（含 SOEModel）：PASS，exit 0。
- `xcodegen generate --spec ios/project.yml`：exit 0；Info.plist 0.6.0 / 7。
- 通用模拟器构建（`CODE_SIGNING_ALLOWED=NO`）：`** BUILD SUCCEEDED **`。
- 真机签名构建（Team `AS9G43Y439`）：`** BUILD SUCCEEDED **`。
- `xcrun devicectl device install app --device 00008160-00141D2E04C14036 .../ShadowingTalk.app`：安装成功（`com.kael.shadowingtalk.ios`，覆盖 0.5）。

## 5. 未验证 / 已知边界

- 宿主机没有 Simulator runtime，没有自动化真机 UI/音频测试；动画手感、按住录音的触感、真实麦克风评分与不同屏幕尺寸布局需在 Luna_iphone 上人工验收。
- 本轮未修改服务端和课程数据；SOE 依赖服务端已配置的腾讯云密钥与配额。
- 词卡仍使用内置 Mac 本地词典（3687 词）；AI 精讲、在线翻译、真正 FSRS、设备配对与跨端同步仍未实现。
