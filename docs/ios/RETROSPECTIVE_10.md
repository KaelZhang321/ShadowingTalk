# 0.9.1 复盘：继续学习崩溃、崩溃排查与深浅色

## 用户反馈
- 点击「继续学习」异常；
- 检查是否还有其他崩溃；
- 系统需要支持深浅颜色。

## 定位
- 从 Luna_iphone 导出 3 份崩溃日志（13:57 连续三次），异常完全一致：主线程栈溢出（`Could not determine thread index for stack guard region`）。
- 调用栈：`PracticeView.sentenceContent.getter` → `__swift_instantiateConcreteTypeFromMangledNameV2` → Swift 运行时递归解析嵌套泛型类型元数据 → 栈溢出。
- 三份日志均为此问题，没有发现其他崩溃类型。

## 修复
- 将字幕区改为 `AnyView` 边界并拆分小视图（sentenceActions / englishSection / chineseSection / subtitleCard / hiddenSubtitleCard / sentenceArea），显著降低泛型类型深度；保留原布局、字幕切换与共享切句条。
- 深浅色：`settings.appearance` 支持 跟随系统 / 深色 / 浅色，默认跟随系统；RootView 可选 `preferredColorScheme`；Tab Bar、主题色板使用动态颜色；我的 → 外观与无障碍提供分段选择。

## 验证
- xcodegen exit 0；纯模型检查 PASS；模拟器构建 BUILD SUCCEEDED；真机构建 0.9.1 build 11 BUILD SUCCEEDED，PlugIns 含 ShadowingLiveActivity.appex；devicectl 安装成功。
- 限制：未做自动化真机点击回归/外观截图验证，需用户在设备确认「继续学习」与浅色/深色切换。
