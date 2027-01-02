# 0.10.8 复盘：整行可点击跳转

## 用户反馈

「选择小节的时候，不要点击标题才能跳转，需要点击整行的任意位置都可以跳转，首页也是」

## 根因

SwiftUI 的 `NavigationLink` / `Button` 命中区域只覆盖其 label 实际绘制内容；部分行 label 虽在视觉上有全宽背景/间距，但缺少 `frame(maxWidth: .infinity)` 与 `contentShape`，或只有文字/图标区域能接收点击。

## 落地内容

- `MaterialDetailView.sections`：小节 NavigationLink label 补 `.contentShape(Rectangle())`。
- `TodayView.reviewRow`：Button label 补 `.frame(maxWidth: .infinity, minHeight: 74)` 与圆角 `.contentShape(RoundedRectangle(cornerRadius: 20))`。
- `TodayView.recentCard`：卡片补 `.contentShape(RoundedRectangle(cornerRadius: 20))`。
- `PracticeHomeView.courseList`：课程行 label 补 `.frame(maxWidth: .infinity, alignment: .leading)` 与圆角 `.contentShape(RoundedRectangle(cornerRadius: AppMetrics.radiusCard))`。
- `CoursesView.libraryCard`：卡片补 `.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))`。
- 版本 0.10.8（build 22），app 与 Live Activity 扩展同步 bump。

## 验证

- `xcodegen generate --spec ios/project.yml` exit 0。
- `swiftc` 纯模型检查 PASS。
- 模拟器 generic build `** BUILD SUCCEEDED **`。
- 真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.8 / 22；PlugIns 包含 `ShadowingLiveActivity.appex`。
- `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app` 成功（Luna_iphone，bundleID `com.kael.shadowingtalk.ios`，installationURL `file:///private/var/containers/Bundle/Application/AEF0B9C6-A8E2-46A7-ABD3-E61A177A760B/ShadowingTalk.app/`）。

## 未验证 / 后续

- 未做代理运行时的真机点击区域回归（需人工在真机点每条小节行空白、首页回顾/最近课程卡片、跟读页课程行与学习库卡片）。
