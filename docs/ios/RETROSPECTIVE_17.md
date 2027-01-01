# 0.10.4 复盘：跟读倒计时样式强化

## 用户反馈

「那个跟读倒计时的播放按钮上边的那个显示需要更明显一些，调整一下样式和配色。」

## 落地内容

- 播放按钮上方的 dock 提示在倒计时期间切换为醒目的青蓝渐变横幅（`Brand.buttonFill` → `#2AA9E0`），使用 `Brand.onPrimary` 深色文字保证浅色/深色模式下对比度，添加 1pt 白色描边与青色发光阴影。
- 横幅内容：34pt 计时器圆标；「跟读倒计时」13pt Bold + 倒计时秒数 28pt Rounded Bold 等宽数字 + 「秒」；副标题「完成后自动确认复诵并重播」；右侧「本句 n / 10 遍」与 10 段胶囊进度刻度（已完成实心 onPrimary，未完成 25% 透明）。
- 过渡动画 0.18s easeOut `scale+opacity`，Reduce Motion 时关闭；VoiceOver 合并朗读完整状态（倒计时秒数、当前遍数、自动确认并重播）。
- focusStage 内的 `FollowCountdownBadge` 同步改用青蓝渐变高对比样式：onPrimary 深色文字、24pt 倒计时数字、onPrimary 进度条、44pt 主色对比。
- 非倒计时状态的 dockHint 保持原胶囊样式；版本 0.10.4（build 18），app 与 widget extension 同步；ProfileView 版本号同步 0.10.4。

## 验证

- `xcodegen generate --spec ios/project.yml` exit 0。
- `swiftc` 纯模型检查（含 AccountModels 账号/快照 schema 断言）PASS。
- 模拟器 generic build `** BUILD SUCCEEDED **`；真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.4 / 18；PlugIns/ShadowingLiveActivity.appex 保留。
- devicectl 安装到 Luna_iphone（UDID 00008160-00141D2E04C14036）成功。

## 未验证 / 后续

- 未做真机运行时手工视觉与动画回归（本环境无模拟器 runtime 且不自动点击真机），需在设备确认浅色/深色、不同字号和 Reduce Motion 下的对比度、布局和动画。
- iOS 本机学习进度快照映射与跨账号云同步仍是后续预留能力。
