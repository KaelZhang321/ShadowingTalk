# 0.9.2 UI 清理与学习页盲跟流程复盘

## 1. 本轮反馈

1. 首页左上角「今天」第一个板块没用，需要移除。
2. 学习库样式需要优化，顶部标题要与其他 Tab 一致。
3. 「我的」页面样式需要优化。
4. 学习页「确认这遍盲跟」没有用，需要移除，并检查不必要的内容说明。

## 2. 实现

| 反馈 | 实现 |
| --- | --- |
| 1 | `TodayView.swift` 移除 `todayLabel`、`hero` 调用及整个 Hero 区块；首页直接呈现继续学习/空态、数据概览、本机回顾、最近课程。 |
| 2 | `CoursesView.swift` 主导航标题改为中文「学习库」，副标题「找到下一段想跟读的声音。」；重做 44pt 圆形操作按钮、50pt 搜索框、筛选胶囊与 72×72 渐变封面卡片，保持原有真实筛选/刷新/上传指南逻辑。 |
| 3 | `ProfileView.swift` 重做头部（NEXUS PROFILE、我的、副标题、头像圆标）、连接状态胶囊、3 项统计卡、Mac 联动渐变卡片、分组卡片容器；保留连接/存储/收藏/外观主题/能力说明等全部入口与外观选择（跟随系统/深色/浅色）。 |
| 4 | `PracticeViews.swift` 移除 100LS 第 5 步底部「确认这遍盲跟」按钮与手动确认分支；完整单元播放结束（`acceptPlaybackCompletion`）与单句循环（`handleLoopCompletion`）都会自动累计 97 遍，达到 97 自动弹出完成页；精简步骤说明、提示、脚注与状态文案，保留必要规则说明。 |

同时保留既有功能：真实 Mac 课程云库/局域网、七步跟读/100LS、字幕独立开关与单句循环、按住说话 SOE 评分与录音对比、有道词典词卡、Live Activity/灵动岛、深浅色跟随系统。

## 3. 验证

- `xcodegen generate --spec ios/project.yml`：exit 0。
- 纯模型检查（含 SOEModel / YoudaoDictionary）：PASS，exit 0。
- 模拟器构建：`** BUILD SUCCEEDED **`（含 `ShadowingLiveActivity.appex`）。
- 真机构建：0.9.2 build 12，`** BUILD SUCCEEDED **`，Info.plist 版本 0.9.2 / 12，PlugIns 含 appex。
- 真机安装：`xcrun devicectl device install app --device 00008160-00141D2E04C14036 ...` 成功（bundleID com.kael.shadowingtalk.ios）。

## 4. 未验证与限制

- 尚未在真机上逐项点击验收首页、学习库、我的与 97 遍自动完成流程。
- 100LS 97 遍自动计数仍基于播放完成/单句循环完成，不代表真实发音评分；录音评分仍通过腾讯云 SOE 单句接口按需触发。
- 其他既有边界不变：AI 深度解析仅在 Mac；跨端进度/FSRS 同步/配对仍属后续阶段。
