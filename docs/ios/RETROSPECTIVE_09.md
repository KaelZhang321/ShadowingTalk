# 0.9.0 复盘：录音对比与灵动岛 Live Activity

## 目标
用户要求「增加录音对比、灵动岛功能」。

## 已落地
- **录音对比**：SOE 评分页新增「原声 vs 我的录音」对比卡，可分别播放当前句原声（使用已下载本机媒体）或本次录音；切换时停止另一方；关闭评分面板自动停止；原声对比不计入训练遍数，录音不混入原声。
- **Live Activity / 灵动岛**：新增共享 `ShadowingActivityAttributes`、主 App `PracticeLiveActivity` 控制器、WidgetKit 扩展 `ShadowingLiveActivity`。锁屏横幅与灵动岛（紧凑 / 最小 / 展开）显示课程、阶段、句子编号与进度、播放/录音状态。训练页进入时启动，阶段/句子/播放/录音状态变化时更新，离开训练页结束。
- **工程配置**：`ios/project.yml` 升级到 0.9.0 build 10；新增 `Shared` 源码目录与 app-extension target `ShadowingLiveActivity`（bundle id `com.kael.shadowingtalk.ios.ShadowingLiveActivity`）；主 Info.plist 开启 `NSSupportsLiveActivities`；扩展已嵌入主 App。
- **重要修复**：移除 4 个导致 SwiftUI 表达式类型检查超时的 onChange，改为在 play/stopAndClear/startLoop/录音开始结束/updateNowPlaying 中更新 Live Activity。

## 验证证据
- 纯模型检查（含 Models/DemoLibrary/CloudService/LinkageModel/LexiconModel/SOEModel/YoudaoDictionary/Checks）→ PASS，exit 0。
- `xcodegen generate --spec ios/project.yml` → exit 0。
- 模拟器 generic build → BUILD SUCCEEDED；`ShadowingLiveActivity.appex` 嵌入并 ValidateEmbeddedBinary 成功。
- 真机签名构建 0.9.0 build 10 → BUILD SUCCEEDED。
- `devicectl device install` → App installed 到 Luna_iphone（`com.kael.shadowingtalk.ios`）。产物 Info.plist 确认 0.9.0 / build 10 / NSSupportsLiveActivities=true，PlugIns 含 appex。

## 未验证 / 限制
- 未在真机上实际触发并肉眼验证 Live Activity / 灵动岛展示与录音对比播放；无自动化 UI 测试。
- Live Activity 仅支持系统允许的设备与设置；用户关闭 Live Activities 时静默降级。
- 原声对比仅使用已下载的本机媒体；录音仅在内存中用于本次 SOE 评分与对比回放，不长期保存。
- 尚未实现 Nexus 设计稿中的完整 AI 分析页、Original/Your Voice A/B 波形、波形拖动、四训练模式、Dynamic Island 之外的 Siri/AirPods 接口等。
