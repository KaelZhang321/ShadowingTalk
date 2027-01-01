# 复盘 08 · Nexus 深空暗色 iOS UI（0.8.0 build 9）

## 1. 目标

回应用户对 iOS「Nexus · Native iOS + Dark Futuristic + AI Audio Studio」的视觉与交互重构要求：默认深空暗色、四个底部入口、训练工作台优先、首页/素材库/详情/练习的现代视觉，同时不破坏已有真实 Mac 课程库、训练规则、录音 SOE 与词典功能。

## 2. 落地对照

| 设计点 | 实现 |
| --- | --- |
| 默认深空暗色，支持浅色 | `Theme.swift` 全新 Nexus 深色优先令牌 + 浅色映射；`RootView.preferredColorScheme(lightMode ? .light : .dark)`；我的页「浅色外观」开关 |
| 底部 4 Tab 首页/跟读/学习库/我的 | `ShadowingTalkApp.swift` `AppTab` 新增 `.practice`；首页/跟读/学习库/我的；深色 `UITabBarAppearance`；复习改为首页推入 |
| 首页 | 0.7 现代首页延续 + 深色主题 + 收藏/复习统一推入 ReviewView |
| 跟读 | 新增 `PracticeHomeView`：继续学习、七步跟读/100LS 模式卡、课程选择、跳转学习库 |
| 素材库 Shadowing Library | `CoursesView` 重写：标题/副标题、46pt 自定义搜索、Capsule 筛选（选中 #18364A/#55C8F5，未选中 #151E2A/#A3AEC0）、72×72 渐变封面卡片、刷新/上传指南 |
| 素材详情 | 深色 Hero 封面（渐变 + 光晕 + 大首字母）、课程信息、模式选择、底部固定 54pt「开始全课」 |
| 训练工作台 | 保留 0.6/0.7 工作台与全部训练状态；英文改 SF Pro 30pt、中文 16pt，沿用共享字幕卡与共享切句、按住说话录音 68pt、SOE 评分、词卡 |
| 组件规范 | 主按钮 54pt、卡片 16pt 圆角、面板 24pt、深色卡片阴影/描边、PressScale 缩放反馈 |
| 动效/触觉 | 已有 reduceMotion 门控动画、点击缩放、进度/录音/波形状态；触觉沿用 Haptics |

## 3. 明确未做 / 边界

- 未实现设计稿中的 AI 发音分析报告页、四种模式切换页、波形容器手势 seek、动态岛 Live Activities、Siri/Shortcuts、AirPods 切换专项优化；Playback/Recording 仍基于现有 `PlayerModel`/`SOERecorder`。
- 有道词典与腾讯云 SOE 依赖网络/服务端配置；AI 精讲仅在 Mac。
- 没有跨端配对、进度同步或 FSRS 跨端。
- 真机 UI 目测与自动化验收未执行（无可用模拟器运行时；本机只完成编译、纯模型检查与安装）。

## 4. 验证证据

- `swiftc ... Models.swift DemoLibrary.swift CloudService.swift LinkageModel.swift LexiconModel.swift SOEModel.swift YoudaoDictionary.swift Checks/main.swift`：exit 0，PASS。
- `xcodegen generate --spec ios/project.yml`：exit 0。
- 模拟器通用构建：BUILD SUCCEEDED。
- 真机签名构建：0.8.0（build 9），BUILD SUCCEEDED。
- `devicectl device install app` 安装到 Luna_iphone 成功。

## 5. 后续

优先在真机验证深色对比度、英文居中排版、底部固定按钮与录音交互；随后再评估分析报告与系统能力（Sprint 3/4）。
