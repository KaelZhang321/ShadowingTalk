# 鹦鹉跟读 iOS · 整体 UI / UX / 交互 / 布局 / 内容整合文档

> 适用版本：**0.11.2（build 26）**  
> 对应工程：`ios/ShadowingTalk.xcodeproj`  
> 主要实现文件：`ios/Sources/Theme.swift`、`ios/Sources/ShadowingTalkApp.swift`、`ios/Sources/TodayView.swift`、`ios/Sources/PracticeHomeView.swift`、`ios/Sources/CoursesView.swift`、`ios/Sources/ProfileView.swift`、`ios/Sources/MaterialDetailView.swift`、`ios/Sources/PracticeViews.swift`、`ios/Sources/AccountView.swift`、`ios/Sources/ReviewView.swift`、`ios/Sources/NeuralSpeechSupport.swift`、`ios/Sources/NaturalSpeechService.swift`  
> 本文只描述当前已落地的界面、交互、布局与内容，不把“预留/未启用”的能力描述为已完成。

---

## 1. 产品定位与能力边界

鹦鹉跟读 iOS 是 Mac 端“鹦鹉跟读 / 100LS”学习系统的移动学习端，面向端口语跟读、精听、逐句理解、片段循环和发音评分。

### 已落地的核心能力

- 真实 Mac 私人课程库：通过 Cloud v1 服务读取课程、字幕、连读/弱读/变音标注与 Media 元数据。
- 本机离线学习：下载并校验媒体（长度 + SHA-256）后可离线播放、离线保存学习进度。
- 七步跟读与 100LS 五阶段训练。
- 完整单元播放 / 单句循环 / 暂停 / 恢复 / 停止。
- 100LS 第 4 步片段听说循环：每句 10 / 20 / 30 / 40 遍（默认 10），自动跟读倒计时、自动确认复诵与重播。
- 100LS 第 5 步 97 遍盲跟：完整单元播放或单句循环自动累计，按句记录。
- 按住录音 → 松开自动上传腾讯云 SOE-N 评分；评分页可对比原声与本次录音。
- 点词页：有道词典 + 本机词库回退 + 系统词典详解 + 发音提示；打开自动朗读，音标与例句可单独播放。
- Live Activity（锁屏 + 灵动岛）显示当前课程、句子、播放/录音状态。
- 本机表达收藏、本机复习回顾。
- 账号登录/注册/退出与云端进度检查（**同步快照映射与跨端合并仍为预留**）。
- 本地神经语音模型代码移植与模型管理界面；在存在已知 CoreML 崩溃风险的 iOS 版本上主动禁用 Kokoro 并回退系统语音。
- 浅色 / 深色 / 跟随系统外观；大字号与减少动效开关。

### 明确的边界与未完成项

- 账号：`/api/auth/*` 登录/注册/退出/me 可用；`/api/sync/progress` 客户端 API 与账号页“检查云端进度”可用；**iOS 本地进度字段映射、上传合并与自动同步尚未启用**。
- 复习：本机收藏回顾，**不是 FSRS 排期系统**。
- AI 精讲：只在 Mac 使用，iOS 不提供。
- 视频：MP4 目前仅播放音轨，不显示画面。
- 下载：仅前台下载，离开 App / 锁屏 / 终止不保证继续；无后台任务、断点续传。
- 发音评分：依赖服务端腾讯云 SOE 配置，未配置密钥时不伪造分数。
- 本地神经语音：iOS 移植了 FluidAudio/Kokoro 代码与模型管理，但 iOS 26.4+ / iOS 27 存在厂商记录的 BNNS/MPSGraph 进程内崩溃风险；当前策略为**在风险系统上禁用 Kokoro 合成并回退系统 TTS**。
- 分发：仅本地签名安装到已配对真机，不提供公开签名 IPA。

---

## 2. 信息架构与导航

### 2.1 根结构

`ShadowingTalkApp` 根视图为 `RootView`，使用 `TabView`，共 4 个底部入口：

| Tab | 枚举值 | 根页面 | 图标 |
|---|---|---|---|
| 首页 | `.today` | `TodayView` | `house.fill` |
| 跟读 | `.practice` | `PracticeHomeView` | `waveform` |
| 学习库 | `.courses` | `CoursesView` | `square.grid.2x2.fill` |
| 我的 | `.profile` | `ProfileView` | `person.crop.circle` |

> 代码中仍保留旧枚举 `AppTab.review`，但 `TabView` 没有注册对应 tab；首页“表达收藏”统计卡当前执行 `tab = .review`，属于已知导航缺口（详见第 12 节）。

### 2.2 页面层级

```text
RootView (TabView)
├─ 首页 TodayView
│  ├─ 继续学习 → PracticeView (全课)
│  ├─ 查看并下载 / 文本预览 → MaterialDetail
│  ├─ 本机表达回顾 → ReviewView (push)
│  └─ 最近课程 → MaterialDetail
├─ 跟读 PracticeHomeView
│  ├─ 进入跟读工作台 → PracticeView (全课)
│  ├─ 查看课程并下载 → MaterialDetail
│  └─ 选择课程 → MaterialDetail
├─ 学习库 CoursesView
│  ├─ 课程卡片 → MaterialDetail
│  └─ 上传方法 → UploadGuide
└─ 我的 ProfileView
   ├─ 账号胶囊 / 同步卡 → AccountView
   ├─ 私人资料库 → ConnectionView
   ├─ 存储与离线资料 → StorageView
   ├─ 收藏与生词 → SavedExpressionsView
   ├─ 从 Mac 到 iPhone → UploadGuide
   ├─ 本地语音模型 → LocalSpeechModelSection
   ├─ 外观与无障碍 → 外观选择 / 大字号 / 减少动效
   └─ 能力说明 → MacLinkageView
```

### 2.3 导航外观约定

- 四个 Tab 根页面均使用 `PageScroll`，隐藏系统 `navigationBar`，通过页面内自绘标题与顶部操作区建立层级。
- 训练页 `PracticeView` 隐藏返回按钮、导航栏与底部 TabBar，使用自绘顶栏 + 底部 `controlDock`。
- 二级页面（`MaterialDetail`、`ReviewView`、`AccountView`、`UploadGuide` 等）使用系统导航栏内联标题。
- 首页与跟读页的继续学习卡片、最近课程、课程列表、学习库课程卡、课程详情小节行均为**整行可点击**（0.10.8 补齐 `frame(maxWidth: .infinity)` + `contentShape`）。
- 全局阻塞弹窗 `需要留意` 只监听 `LibraryStore.error`，用于本地资料读取/保存/清理异常；后台云库自动重连失败不再触发全局弹窗（只会更新内联连接状态）。

---

## 3. 视觉设计系统

### 3.1 主题模式

- 默认跟随系统（`settings.appearance == "system"`），支持显式 `light` / `dark`。
- 所有基础令牌为动态颜色（`Brand.dynamic(light, dark)`），切换外观时无需重建页面。
- **训练舞台卡片 `Brand.stage` 固定为深色渐变**，在浅色与深色模式下都保持深色舞台对比。
- 页面背景由 `PageBackdrop` 组成：`Brand.paper` 打底 + 绿色/紫色纵向渐变 + 顶部径向光晕。

### 3.2 颜色令牌

| 令牌 | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `paper` | `#F2F6FB` | `#070C14` | 页面底色 |
| `surface` | `#FFFFFF` | `#101824` | 卡片/面板 |
| `surface2` | `#E9F0F8` | `#151E2A` | 次级按钮/卡片渐变 |
| `selection` | `#CDEBFA` | `#18364A` | 选中胶囊背景 |
| `line` | `#D7E0EC` | `#223044` | 分割线/描边 |
| `ink` | `#0C1826` | `#F2F5FA` | 主文字 |
| `muted` | `#5E7189` | `#8C9BB3` | 次文字 |
| `green` / `info` | `#0D8ED0` | `#55C8F5` | 品牌/链接/信息 |
| `brandDeep` | `#0A6FA8` | `#2AA9E0` | 按压态/渐变端点 |
| `amber` | `#9A6B10` | `#F2C14E` | 提醒/离线快照/收藏 |
| `orange` | `#B45309` | `#F59E0B` | 发音偏弱提示 |
| `violet` | `#6D4AE0` | `#A78BFA` | 100LS 轨道/本句听说进度 |
| `red` | `#D1495B` | `#FF7A7A` | 错误/录音/危险操作 |
| `liaison` | `#17703A` | `#5EE6A8` | 连读/正向状态 |
| `stageTop → stageBottom` | `#08131F → #0D2235` | 同左 | 训练舞台固定深色背景 |
| `stageText` | `#F2F5FA` | 同左 | 舞台主文字 |
| `stageSecondary` | `#9DB1C7` | 同左 | 舞台次文字 |
| `buttonFill / buttonFillPressed / onPrimary` | `#55C8F5 / #2AA9E0 / #04111C` | 同左 | 主操作按钮与倒计时横幅 |

轨道颜色：七步跟读 = `Brand.green`；100LS = `Brand.violet`。

### 3.3 尺寸与间距令牌

| 令牌 | 值 | 用途 |
|---|---|---|
| `margin` | 20 | 常规页面左右边距 |
| `compactMargin` | 16 | 375pt 及以下宽度/紧凑场景边距 |
| `readingMargin` | 24 | 阅读场景（预留） |
| `section` | 24 | 默认页面区块间距 |
| `group` | 12 | 组内间距 |
| `inline` | 8 | 行内间距 |
| `touch` | 44 | 最小触控热区 |
| `primary` | 54 | 主按钮高度 |
| `radiusButton` | 16 | 按钮圆角 |
| `radiusCard` | 16 | 卡片圆角 |
| `radiusStage` | 24 | 训练舞台圆角 |
| `radiusSheet` | 24 | Sheet 圆角 |
| `radiusBadge` | 6 | 徽标圆角 |
| `hairline` | 0.5 | 细描边/分割线 |

### 3.4 页面容器 `PageScroll`

- `GeometryReader` + `ScrollView` + `VStack(alignment: .leading, spacing:)`。
- 内容最大宽度 `560`，适配 iPad 居中阅读。
- 水平内边距：可用宽度 `<= 375` 时用 `compactMargin`，否则用 `margin`。
- 垂直内边距 8。
- 背景使用 `PageBackdrop`。

### 3.5 字体层级

- 页面大标题：`32–34pt Rounded Bold`（首页「我的」30pt、训练页词头 32pt）。
- 课程/阶段标题：`.title2` / 24pt Semibold。
- 正文：系统 `.body` / 15–16pt；句子英文使用 Serif 主题（16–30pt）强化阅读感。
- 辅助信息：`.footnote` / `.caption` / `.caption2`，次要色 `Brand.muted`。
- 数字指标：Rounded + `monospacedDigit()`，关键数字 24–48pt 加粗。
- 动态字体：`ScaledFontModifier` 支持按系统动态字号缩放并在关键句子处封顶。
- 全局「大字号」设置会将环境 `dynamicTypeSize` 至少提升至 `.xxxLarge`。

### 3.6 通用组件与样式

| 组件 | 说明 |
|---|---|
| `PressScaleButtonStyle` | 按压缩放（默认 0.95）+ 透明度 0.9 + 0.15s easeOut |
| `PrimaryButtonStyle` | 主按钮：`.headline`、`onPrimary` 文字、`buttonFill` 背景、54pt 高、16pt 圆角、按压色 `buttonFillPressed`、阴影 |
| `SecondaryButtonStyle` | 次按钮：`subheadline.medium`、绿色字、surface 背景、细线描边、44pt 高 |
| `GhostButtonStyle` | 轻量文字按钮：绿色字 + 浅绿背景 |
| `RatingButtonStyle` | 复习评分按钮：白字 + 语义色背景 |
| `PaperCard` | 卡片容器：16 padding、surface、16pt 圆角、描边、轻阴影 |
| `infoCard` | 训练页信息卡：14 padding、surface 0.92、16pt 圆角、描边、轻阴影 |
| `Notice` | `info.circle` + footnote 说明文字，全宽左对齐 |
| `Badge` | 小号胶囊/圆角标签 |
| `CoverThumb` | 58×76 课程封面缩略图：左侧色条 + 首字母 + 装饰椭圆 |
| `PageBackdrop` | 页面背景：底色 + 绿色/紫色渐变 + 顶部光晕 |
| `WaveformBars` | 12 根竖条波形；播放时按 TimelineView 动画，减少动效时静态 |
| `ProgressView` | 倒计时横幅与练习页线性/分段进度 |

---

## 4. 根 Tab 页面

### 4.1 首页 `TodayView`

布局顺序：

1. **继续学习卡 / 空状态**
2. **统计三卡**
3. **本机表达回顾入口**
4. **最近课程**

#### 继续学习卡 `continuationCard`

- 数据来源：`store.lastMaterial ?? store.visibleOffline.first?.material`。
- 若存在离线快照且云端更新，自动切换为快照课程内容（`studyMaterial`）。
- 视觉：渐变卡片（surface → 轨道色 0.13），26pt 圆角，右上角 210pt 模糊装饰圆。
- 顶部标签：
  - 轨道名称（七步跟读 / 100LS）
  - 离线快照版本（如存在）
  - 原创文本 / 来自 Mac
- 文案结构：
  - 小标题：`继续学习 · CONTINUE`
  - 课程标题：24pt Semibold
  - 状态行：轨道色圆点 + `{轨道} · 第 N 步 · {阶段名}`
  - 七步目标 > 0 时：`本步骤进度` + `value / target 遍` + 7pt 进度条
  - 其他情况：`下一步：{下一阶段}`
- 主要操作：
  - 可用媒体：`继续学习` → `PracticeView(material:study, section:nil, initialTrack:track)`
  - 不可用媒体：`查看并下载本课` / `阅读文本与阶段预览` → `MaterialDetail`
- 底部说明：`学习位置仅保存在本机 · 尚未跨端同步` 或下载提示。

#### 统计三卡

| 卡片 | 图标/颜色 | 点击行为 |
|---|---|---|
| 离线课程 | `arrow.down.circle` info | 设置 `filter = .downloaded`，切到学习库 |
| 表达收藏 | `bookmark.fill` amber | 当前执行 `tab = .review`（已知无对应 Tab 项，见第 12 节） |
| 学习阶段 | `chart.bar.fill` green | 切到学习库 |

#### 本机表达回顾 `reviewRow`

- 整行 Button → push `ReviewView`。
- 内容：琥珀色 bookmark 圆形图标 + 标题 + `{count} 条收藏 · 非 FSRS 到期队列` + 大号数量 + 绿色箭头圆钮。
- 整行 `frame(maxWidth:.infinity, minHeight:74)` + 20pt 圆角 `contentShape`。

#### 最近课程 `recentSection`

- 数据：云端课程 + 离线课程按 id 去重，按 `updatedAt` 倒序取前 3 门。
- 头部：`最近课程` + `查看全部`（设置筛选为已下载并切到学习库）。
- 卡片：58×76 `CoverThumb` + 课程标题（最多 2 行）+ `轨道 · 小节数 · 句子数` + 状态点与颜色 + 右箭头。
- 整卡点击进入 `MaterialDetail`。

#### 空状态 `emptyState`

- 装饰性书卡插画（`Speak it, make it yours.`）。
- 文案：
  - 标题：`先找到想说的内容。`
  - 描述：`连接自己的资料库，或在 Mac 上传课程后刷新；课程、字幕与标注会保持一致。`
- 操作：
  - `浏览课程` → 切学习库
  - `原创文本预览` → `MaterialDetail(.demo)`
  - `连接资料库` → 切“我的”

### 4.2 跟读页 `PracticeHomeView`

布局顺序：

1. 页头
2. 继续训练卡 / 空卡
3. 模式双卡
4. 课程列表

- **页头**：`SHADOWING STUDIO` / `跟读`（30pt Rounded Bold）/ `先听清，再开口。让每句话都变成你的表达。`
- **继续训练卡**：显示最近课程、当前轨道、当前步骤、步骤分数、进度条、主按钮：
  - 可训练：`进入跟读工作台` → `PracticeView`
  - 不可训练：`查看课程并下载` → `MaterialDetail`
- **模式双卡**（纯展示入口说明）：
  - `七步跟读` / `精听 · 拆解 · 跟读`
  - `100LS 五阶段` / `盲听 · 字幕 · 片段 · 97 遍`
- **课程列表**：
  - 标题 `选择课程` + `学习库 →`
  - 每行：64×64 渐变封面首字母 + 标题 + 小节/句数 + 轨道名称 + 右箭头；整行点击进入 `MaterialDetail`。
- **空列表**：`连接资料库并刷新后，课程会出现在这里。`

### 4.3 学习库 `CoursesView`

布局顺序：

1. 页头
2. 搜索框
3. 筛选胶囊
4. 连接/加载/提示/空状态/课程列表
5. 页脚

- **页头**：
  - `SHADOWING LIBRARY` 小标题
  - `学习库` 28pt Rounded Bold
  - 副标题：`找到下一段想跟读的声音。`
  - 右侧：上传指南按钮、刷新按钮（加载中/未配置禁用并降透明度）。
- **搜索框**：
  - 占位文案：`搜索标题、句子或关键词`
  - 匹配范围：课程标题、小节标题、英文句子、中文译文（不区分大小写）。
  - 清除按钮 44pt。
- **筛选胶囊**：`全部` / `在学` / `已下载` / `来自 Mac`；选中态 `Brand.selection` + 绿色文字/边框/阴影。
- **连接与状态提示**：
  - `ConnectionStatus`：已连接 / 自动连接中 / 未连接本机可用；加载中或未连接时显示小菊花。
  - 加载中：`正在读取云库…`
  - 未配置：`先连接私人资料库` + `前往我的，配置服务`
  - 连接失败：`云库自动重连中`（后台自动重试，不再阻塞全局 UI）
  - 已连接但无课程：`云库还没有课程` + 刷新按钮
  - 筛选/搜索为空：对应空状态文案 + `清除搜索与筛选`
- **课程卡 `libraryCard`**：
  - 72×72 渐变封面（首字母 + 播放小图标）
  - 标题（最多 2 行）
  - 元信息：`轨道 · 来源 · 句数 · 时长`
  - 状态点与文案：下载中% / 校验中 / 下载失败可重试 / 仅文本可预览 / 已下载离线可用 / 离线 vN 可更新 / 未下载在线可听
  - 整卡 `contentShape` 可点击进入 `MaterialDetail`
- **页脚**：`N 门课程 · 来自 Mac 的资料库`、`上传方法`、`刷新真实云库`。

### 4.4 我的 `ProfileView`

布局顺序：

1. 页头（标题 + 账号胶囊）
2. 统计卡（表达收藏 / 离线课程 / 云库课程）
3. 同步卡（进入账号页）
4. 资料与连接
5. 本地语音模型
6. 外观与无障碍
7. 关于

- **页头**：30pt Rounded Bold `我的`；右上角账号胶囊显示头像首字母、用户名/邮箱或“登录”，点击进入 `AccountView`，44pt 触控高度。
- **统计卡**：三列等宽，含图标圆底、24pt 数字、单位标题。
- **同步卡**：`同步` + `账号进度同步预留 / 登录账号后启用同步`；右侧显示当前账号或“未登录”；点击进入 `AccountView`。
- **资料与连接**：
  - 私人资料库：连接状态、配置与测试、后台自动重连/独立访问令牌、进入 `ConnectionView`
  - 存储与离线资料：已用字节、离线快照数量、进入 `StorageView`
  - 收藏与生词：收藏条数、仅本机保存、进入 `SavedExpressionsView`
  - 从 Mac 到 iPhone：上传指南、进入 `UploadGuide`
- **本地语音模型**：嵌入 `LocalSpeechModelSection`，显示模型阶段、状态、安全提示、音色选择（Heart / Michael）、下载/取消/移除/重新检查。
- **外观与无障碍**：
  - 三胶囊外观选择：跟随系统 / 深色 / 浅色
  - 大字号开关
  - 减少动效开关
- **关于**：
  - `能力说明` 行（副标题显示当前版本 `0.11.2 · Nexus 预览`，右侧 `本机模式` 徽标），进入 `MacLinkageView`。

---

## 5. 课程详情 `MaterialDetail`

布局顺序：

1. 深色封面卡
2. 课程标题与元信息
3. 轨道选择器
4. 资源卡（音频与字幕 / 下载与校验 / 连读与单词标注）
5. 提示条（离线快照、纯文本、无字幕、视频仅音轨）
6. 小节列表「也可以，从一小节开始」
7. 底部固定 CTA

- **封面卡**：200pt 深色渐变舞台，首字母水印，`ORIGINAL TEXT` / `PRIVATE LIBRARY`，课程标题，`Shadowing Studio`。
- **轨道选择器**：七步跟读 / 100LS 两个等宽按钮，选中使用轨道色。
- **资源卡**：
  - `音频与字幕`：文件名、时长/大小、SHA-256 校验说明、下载状态徽标与操作
  - `连读与单词标注`：是否来自 Mac、标注句数、Mac 精讲边界
  - 媒体存在时提示前台下载限制
- **小节列表**：
  - 每行：两位序号（Serif）+ 小节标题 + `N 句 · 本机独立进度` / `需先下载并校验媒体` + 右箭头/锁
  - 整行 `contentShape` 可点击（0.10.8）
  - 可用时进入 `PracticeView(material:study, section:section, initialTrack:track)`；不可用时禁用
- **底部 CTA**：
  - `阅读文本与阶段预览` / `开始全课` / `学习离线快照 vN` / `下载完成后开始全课`
  - 说明：`全课合并为一个学习单元，与小节进度分开保存。`
  - 全课与各小节使用不同 scope 保存进度。

---

## 6. 训练工作台 `PracticeView`

### 6.1 页面纵向结构

训练页使用 `PageScroll(spacing: 18)`：

```text
topBlock
  ├─ topBar
  ├─ progressDots
  ├─ previewBanner（仅阶段预览）
  └─ stageHeader（100LS 英文字幕精学非预览时隐藏）
focusStage（深色舞台卡片）
chipsRow
sentenceArea
interruptionNotice（可选）
contextControls
footerGroup
```

底部通过 `.safeAreaInset(edge: .bottom)` 固定 `controlDock`。

### 6.2 顶栏 `topBar`

- 左侧：44pt 圆形关闭按钮（`xmark`），直接保存本机位置并退出（不再弹二次确认）。
- 中间：轨道名（caption2 bold + 轨道色）+ `第 N 步 · 阶段名`。
- 右侧：44pt 圆形 `ellipsis` 菜单：
  - 训练规则
  - 切换阶段
  - 重置当前阶段（破坏性，带确认对话框；预览/纯文本不可用）
- 顶栏下方进度点：每个阶段一条 4pt 胶囊；已完成/当前使用轨道色，其余 `Brand.line`。

### 6.3 阶段标题 `stageHeader`

- 通常显示：
  - 小标题：`FOCUS ON THIS MOMENT` / `阶段预览 · 不计完成` / `文本与阶段预览`
  - 阶段名：`.title2`
  - 阶段提示：`track.hints[step]`
- **100LS 第 3 步「英文字幕精学」**（`hundred && step == 2 && preview == nil`）：
  - 隐藏整块 `stageHeader`，移除重复的阶段名与「仅显示英文，逐句理解与学习」区域。
  - 顶栏仍显示 `第 3 步 · 英文字幕精学`。

### 6.4 深色舞台 `focusStage`

固定深色卡片（`Brand.stage` + 轨道色径向光晕），24pt 圆角、白色 8% 描边、轨道色阴影。0.11.1 起收紧：

- 内容 `VStack(spacing: 10)`，内边距水平 16 / 垂直 12。
- 顶部行：
  - 左侧胶囊：`完整学习单元`（`fullUnit && !loopSentence`）或 `当前句`；无字幕媒体显示 `无字幕媒体`。
  - 右侧：`第 N / M 句`，数字使用 `.contentTransition(.numericText())`。
- 指标行：
  - 大号指标数字：最大 48pt Rounded Bold 等宽，`contentTransition(.numericText())`
  - 阶段单位：如 `/ 40 遍`、`/ 97 遍`、`/ 5 步`、`/ N 遍`
  - 右侧 `WaveformBars(active: audio.playing)`：播放时动态波形
- 倒计时徽标：`followCountdown != nil` 时显示 `FollowCountdownBadge(remaining:)`（青蓝渐变、timer 图标、剩余秒数、`自动确认并重播`；**不再包含上方进度条**，只保留底部 dock 倒计时横幅里的进度条）。
- 底部音频区（0.11.1 拉长）：
  - 状态圆点（播放中轨道色 / 否则 stageSecondary）
  - 状态文案：
    - 无媒体：`无可用音频`
    - 播放中单句循环：`单句循环播放中`
    - 播放中完整/当前：`正在播放本机媒体`
    - 未播放：`已下载 · 离线可播`
  - 右侧时间：`clock(audio.position)`
  - 下一行：全宽 4pt 胶囊播放进度条（`playbackFraction`，白色 12% 轨道 + 轨道色渐变填充），线性动画 0.14s，遵循减少动效。
- 动效：
  - 阶段指标切换：spring（response 0.36 / damping 0.86）
  - 播放状态切换：easeOut 0.18
  - 音频进度：linear 0.14
  - `contentTransition(.numericText())` 用于指标与句序号。

### 6.5 快捷胶囊行 `chipsRow`

横向滚动，顺序与可用条件：

1. **完整单元**（仅 `fullUnit && canTrain && preview == nil`）
   - 当前手动试听某句时：米白色未选中，点击切回完整单元并开始播放。
   - 正在完整单元播放/暂停：高亮选中，点击取消播放并持久化位置。
   - 无障碍提示会区分“正在播放，点按取消”。
2. **英**：英文显示/隐藏（仅动作有效，不区分轨道）
3. **中**：中文显示/隐藏
4. **连读**：显示/隐藏连读弱读变音标注（无标注时弹提示）
5. **单句循环**（仅当前句存在且可训练）：点击开启循环；再次点击停止。
6. **速度**：0.75× / 1.0× / 1.25× 循环切换，按钮显示当前倍速。
7. **跟读姿势**：遮挡字幕 + 单句循环 + 0.75×；手动修改后退出该模式。

胶囊：`caption.semibold`、最小高度 44、选中态轨道色渐变 + 白字、未选中 surface + 描边。

### 6.6 句子区 `sentenceArea`

- 支持左右滑动切句：水平位移 > 60 且明显大于垂直位移，且非录音/有多个可选句子。
- 句子卡片：
  - 英文区：逐词可点击（词级高亮：播放中当前词高亮；连读/弱读/变音标注；点击单词打开点词页）
  - 中文区：左侧 3pt 轨道色竖条 + 译文；缺译文显示 `本句中文尚未提供`
  - 底部步进器：`上一句` / `第 N / M 句` / `下一句`；最小高度 44；单句/录音时禁用
  - 隐藏字幕卡：`ear` 图标 + `把注意力，留给声音。` + 提示开启英/中
- 没有字幕时：`没有逐句字幕。可以完整播放已下载媒体，但不记录逐句完成、不伪造译文。`
- 占位词“点击查义”并调用有道/本机词库。

### 6.7 语境控制卡 `contextControls`

按阶段展示不同卡片：

- **七步目标阶段**：本步骤遍数进度（`progressBar` 5pt）与提示。
- **100LS 第 4 步片段听说循环**（0.11.2 新样式）：
  - 头部 HStack：38pt 紫色圆角图标块（`waveform.and.person.filled`）+ 左侧标题与计数区 + 右侧状态胶囊。
    - 小标题：`本句听说`
    - 当前遍数：24pt Rounded Bold 紫色等宽数字 + `/ 目标 遍`
    - 右侧胶囊：未准备时显示 `已完成 N%`（紫色 12% 底）；`sentencePassReady` 时显示 `准备跟读`（品牌青底）。
  - 进度条：8pt 高全宽胶囊，轨道 `Brand.line 0.55` + 紫色渐变填充 + 紫色柔光阴影；0.28s easeOut 动画；遵循减少动效。
  - 遍数选择：`每句遍数` + `10 / 20 / 30 / 40` 胶囊按钮，选中品牌青底深色字，44×38 触控区；录音/评分时禁用。
  - 说明文案：`播放结束后自动进入跟读倒计时，完成自动确认并重播。`
- **100LS 第 5 步 97 遍**：`完整盲跟 N / 97 遍` + 当前句计数 + 提示（完整盲跟完成自动弹完成页）。
- **七步第 5 步单练难点**：本次标记难句数量；未标记提示；上下句只在已标记难句间切换。
- **其他**：本机保存/尚未跨端同步说明；录音页提示；重置本阶段按钮（带确认）。

### 6.8 阶段底部操作 `footerGroup`

- 当 `preview == nil && canTrain && !textOnly` 且不是 100LS 97 遍阶段时显示阶段完成按钮：
  - 100LS 片段听说循环：`确认复诵`；`sentencePassReady` 时手动确认；否则尝试推进（需所有句子达到目标）。
  - 其他：`完成本阶段`。
- 纯文本 / 无媒体 / 视频提示。
- `本机保存 · 尚未跨端同步` 小字。

### 6.9 底部控制栏 `controlDock`

固定于安全区底部，`.ultraThinMaterial` 材质，横向 10pt 边距。

1. **跟读倒计时横幅**（`followCountdown != nil`）
   - 青蓝渐变（`Brand.buttonFill → #2AA9E0`），18pt 圆角、白描边、发光阴影。
   - 左侧 34pt timer 圆标；中间 `跟读倒计时` + 28pt 重体等宽秒数 + `秒`；副标题 `完成后自动确认复诵并重播`。
   - 右侧 `本句 min(count+1, target) / target 遍` + 线性 `ProgressView`（宽 70）——**此处是唯一保留的跟读倒计时进度条**。
   - scale + opacity 过渡（0.18s）。
2. **普通提示胶囊**（无倒计时时）
   - `dockHint` 文案，caption medium，居中，最多 2 行，surface 0.92 胶囊 + 描边。
   - 包含：录音中、评分中、倒计时、预览、纯文本、暂停（`已暂停 · 点播放继续，或点停止结束`）、等待中文字幕、无媒体、当前句试听、单句循环、正在播放、本阶段剩余遍数、准备跟读、本句听说进度、97 遍计数、完整单元/当前句位置等。
3. **主控制条**
   - 结构：`上一步` | `重听` | `播放/暂停` | `停止` | `录音`（仅可录音阶段） | `下一步`
   - 横向间距 4，内边距水平 8 / 垂直 8，圆角 28。
   - `上一步/下一步`：图标 + 标签，`maxWidth: .infinity`，最小高度 52，禁用态透明度 0.35。
   - `重听`：42pt 圆形箭头按钮，外框 44pt；禁用 `playDisabled` 或录音评分中。
   - **播放/暂停**（0.10.6 起）：
     - 60pt 圆形主按钮，播放时显示 `pause.fill`，否则 `play.fill`（暂停时高亮轨道色渐变）。
     - 点击行为：播放中 → 暂停（保留当前进度/循环/观察者）；暂停中 → 从暂停位置恢复；否则开始播放当前模式。
     - 长按 0.45s：开启当前句单句循环。
     - 无障碍标签：`暂停播放` / `继续播放` / `播放完整学习单元` / `播放本句`。
   - **停止**（0.10.6 起保留）：
     - 40pt 圆形 `stop.fill` 按钮，外框 44pt。
     - 仅在可停止状态启用（有播放/暂停/已进入播放/倒计时）；点击停止并清空当前段播放状态、取消倒计时并持久化。
   - **录音**（仅七步第 7 步、100LS 第 3/4/5 步且可训练）：
     - 68pt 区域，中心 58pt 圆形；录音中红色渐变 + 外圈脉冲 + 时长；评分中显示菊花。
     - 手势为按住说话（DragGesture minDistance 0）；按下 <0.35s 丢弃并提示；松开结束并上传评分；最长 20 秒自动停止。
   - 禁用态：录音/评分时禁用播放与切阶段；主播放按钮在 `playDisabled` 或录音评分时降透明度 0.35。

### 6.10 训练页 Sheet 与弹窗

- **学习阶段**：轨道选择（七步/100LS）+ 阶段列表；只改变预览，确认「从此阶段开始」后写入进度并重置该阶段，取消保留当前训练。
- **单词与短语**：本机收藏表达列表；支持选择、收藏反馈。
- **点词页**：详见第 8 节。
- **阶段完成**：完成摘要与「进入下一阶段」。
- **本轮完成**：97 遍 / 七步完成后展示，`保存位置并返回` / `留在本页`。
- **训练规则**：当前轨道规则摘要，包含遍数、倒计时、评分、字幕与姿势说明。
- **发音评分**：腾讯云 SOE 结果页，原声 vs 我的录音对比。
- **退出确认**：仅当通过系统返回等路径触发退出确认时提示保存本机位置；顶栏 X 直接保存退出。
- **重置当前阶段确认**：只清当前阶段计数、句子位置、倒计时与播放状态，不影响其他阶段与已下载课程。

---

## 7. 关键交互与状态机

### 7.1 播放状态机

| 状态 | 条件 | 主播放按钮 | 停止按钮 | 备注 |
|---|---|---|---|---|
| 空闲 | 无 `playbackArmed` | `play.fill` | 禁用 | 点击开始当前模式 |
| 播放中 | `audio.playing` | `pause.fill` / 暂停播放 | 启用 | 长按主按钮开启单句循环 |
| 暂停中 | `audio.paused && playbackArmed` | `play.fill` / 继续播放 | 启用 | 保留播放位置、范围、循环与时间观察者 |
| 恢复中/定位中 | `playbackArmed && !paused && !playing` | `pause.fill` | 启用 | 等待 seek 完成 |
| 停止 | `stopAndClear()` 后 | `play.fill` | 禁用 | 清空当前段完成状态与倒计时 |

暂停/恢复关键规则：

- `PlayerModel.pause()`：暂停 AVPlayer、保留 `generation` / 时间观察者 / 结束观察者 / `rangeStart` / `rangeEnd` / `loop`，刷新锁屏 Now Playing 为暂停态。
- `PlayerModel.resume()`：重新激活 `AVAudioSession(.playback, .spokenAudio)`、从当前 `AVPlayer` 位置 `playImmediately(atRate:)`，不回到起点。
- 停止 `stop()`：递增 generation、取消 seek、移除观察者、清除 loop 与 paused。
- 锁屏/耳机远程控制：暂停 → 原地暂停；播放 → 原地继续；上/下一首 → 切句（自动播放新句）。
- 音频中断/耳机断开：播放中暂停在当前进度并显示提示；若处于 seek 中则回到起点；不再强制回到起点。
- 场景不活跃（切后台/锁屏）：录音停止；播放中原地暂停并持久化；已暂停保持；其他状态清理并保存位置。
- Live Activity：`isPlaying` 仅取 `audio.playing`，暂停时不显示播放中。

### 7.2 播放范围规则

- **完整学习单元**：`fullUnit && !manualSentencePlayback` 或没有逐句字幕时，播放 `totalStart...totalEnd`，`full: true`，不循环。
- **当前句**：否则播放当前句 `startMs...endMs`；跟读姿势且非完整单元时自动单句循环。
- **单句循环**：`loop: true`，每完成一遍触发 `loopCompletions`；100LS 第 5 步按句记录 97 遍，并累计总盲跟轮次。
- **当前句试听**：在完整单元阶段手动切句后 `manualSentencePlayback = true`，播放当前句；点「完整单元」恢复整段播放。
- **100LS 第 4 步不自动跳句**：`followPosition` 显式排除 `hundred && step == 3`，且仅在 `audio.playing && !audio.paused && !loopSentence && fullUnit` 时根据播放位置更新当前句。片段听说循环结束只重播当前句或等待确认，不自动切到下一句。
- **自动跟随切句**：仅在完整单元播放（非循环）时依据播放位置推进 `progress.sentence`，并同步播放高亮/文本。

### 7.3 播完与计数

`acceptPlaybackCompletion()`：

- 仅在 `playbackArmed` 时处理一次；先清 `playbackArmed` / `loopSentence`。
- 记录 `fullPassReady = audio.completedFullPass`，`sentencePassReady = !audio.completedFullPass`。
- 七步自动阶段（第 1/2/3/5 步，index 0/1/2/4）：完整播放一遍计 `sevenLaps + 1`，上限 `sevenTarget`。
- 100LS 第 5 步（index 4）：完整单元播放结束计 `blindRounds + 1`，上限 97；达到 97 弹完成页。
- 100LS 第 4 步（index 3）：
  - 当前句播放结束且未达当前目标遍数 → 启动跟读倒计时（3–10 秒，按句长计算，限制 3...10）。
  - 倒计时结束自动 `confirmDrill()`：本句 `drillLaps[current.id] + 1`；未达目标自动重播当前句；达到目标停止。
  - 手动「确认复诵」尊重同一规则。
  - 单句循环播放不进入倒计时（按循环完成逻辑处理）。
- 录制录音不依赖播放完成；SOE 评分由按钮流程单独触发。
- 阶段推进 `advance()`：
  - 七步：需完整播放达到目标遍数；第 7 步录音对比后完成本轮。
  - 100LS：需完整播放、第 4 步所有句子达到所选目标遍数；第 5 步达到 97 遍自动完成页。

### 7.4 切句 / 阶段 / 预览 / 重置

- 切句：更新 `progress.sentence`，清空播放/录音提示/选中词，持久化；自动播放新句（若媒体可用且未等待中文字幕）；完整单元阶段会切到当前句试听模式。
- 切阶段：顶部菜单/底部上一步下一步打开阶段预览；预览期间不计完成、不播放；确认后写入 stage 并重置当前阶段状态；100LS 片段听说进入时清 `drillLaps`，97 遍进入时清 `blindRounds`。
- 重置当前阶段：清当前阶段计数（七步清 `sevenLaps`；100LS 片段清 `drillLaps` 保留 `blind:*`；97 遍清 `blindRounds` 与 `blind:*`）、句子归零、停止播放/倒计时，持久化。
- 退出：保存本机位置，不恢复秒级断点，未完成整遍不计数。

### 7.5 倒计时交互

- 倒计时仅出现在 100LS 第 4 步片段听说循环、当前句播放完成后、尚未达到目标遍数时。
- 计时期间切句、退出、停止、录音、重置阶段、场景不活跃都会取消倒计时。
- 倒计时结束自动确认复诵，然后自动重播当前句；达到目标后停止，不再重播。
- 界面只保留底部倒计时横幅内一条线性进度条；深色舞台内 `FollowCountdownBadge` 不含进度条。

### 7.6 100LS 第 5 步完整单元取消

- 顶部「完整单元」胶囊在完整单元播放/暂停中显示选中；再次点击立即取消播放并持久化。
- 底部独立停止按钮同样可以停止完整单元播放并取消当前进度武装状态。
- 主播放按钮在播放中为暂停，暂停后再次点击继续，不从头开始。

---

## 8. 点词页与语音播放

### 8.1 进入与自动播放

- 点击句子中的英文词（`tappableSentence`）调用 `openGlossary`：清理标点/空白、重置有道加载状态、设置当前词与提示、`youdaoLookupToken += 1`、打开 `.glossary` sheet。
- 打开后立即调用 `wordSpeaker.speak(cleaned)` 自动朗读单词。
- 关闭点词页或切词时停止上一条朗读。

### 8.2 页面布局

1. 词头：32pt 重体单词 + 词性徽标。
2. 音标行：
   - 有道美式/英式音标：胶囊尾部带扬声器图标，分别用 `en-US` / `en-GB` 朗读。
   - 无美英音标时使用本机词库 IPA：IPA 文本 + 独立 44pt 扬声器按钮。
3. 词库来源胶囊：有道词典 / 有道查询中 / 有道暂不可用 / 本机词库来源 / 系统词典详解。
4. 加载与错误：有道加载中卡片；失败显示错误与 `重试查询有道`。
5. 有道内容卡片：释义、双语例句（每句右侧 44pt 扬声器按钮）、短语搭配、近义词与同根词。
6. 本机词库回退：中文释义卡（带发音圆钮）、词根词缀/关联词、系统词典详解。
7. 发音提示卡（连读/弱读/变音提示）。
8. 原句上下文卡：显示原句 + `朗读原句`。
9. 操作：`收藏单词到本机`（主按钮）、底部 `播放发音`（次按钮）。
10. 说明：`释义、例句、搭配与近义词来自有道公开词典；词根词缀与系统词典来自 Mac 本机词库。AI 深度解析请在 Mac 使用。`
11. 收藏反馈文案。

### 8.3 语音播放实现

- `WordSpeaker` → `NaturalSpeechService.shared`。
- 统一请求由 `NaturalSpeechService` 管理单 owner、请求令牌、取消与完成回调；新请求自动停止旧请求。
- 英文且当前系统安全、模型完整时：`NaturalSpeechRenderer` 通过 `KokoroAneManager` 离线合成 WAV，数据缓存 24 条 / 32MB，`AVAudioPlayer` 播放。
- 回退路径：`AVSpeechSynthesizer`，优先 `.premium`、其次 `.enhanced` 英语语音，再回退 `AVSpeechSynthesisVoice(language:)`；速率按 0.45 基准结合请求速率缩放并限制 0.3...0.65。
- 非英文/中文/日文/韩文或英文以外语言由 `SpeechPolicy.systemLanguage` 路由到系统语音。
- iOS 26.4+ / iOS 27：`NeuralSpeechSafety.isCrashProne()` 为真时直接跳过 Kokoro 初始化与合成，回退系统语音并显示安全提示。

### 8.4 本地语音模型管理

- 路径：应用支持目录 `ParrotShadowing/Models/Kokoro-v1.0`；兼容旧目录/环境变量 `SHADOW_KOKORO_MODELS`。
- 必需资源：KokoroAne 模型 + vocoder + af_heart 音色包 + G2P 资源 + 英语词典缓存。
- 状态机：
  - `notInstalled`：未安装
  - `downloading(progress)`：下载中，显示进度
  - `verifying`：验证/加载模型
  - `ready(bytes, verified)`：就绪（仅在安全系统实际初始化成功时 `verified = true`）
  - `failed(message)`：失败
- 操作：下载语音模型、取消下载、移除模型、重新检查；Heart（自然女声）/ Michael（自然男声）选择；安全系统警告提示；默认回退系统语音。
- 下载使用 FluidAudio `KokoroAneResourceDownloader` 与 `ModelHub`；下载期间不阻塞其他学习功能，失败保留错误信息。

---

## 9. 课程库、离线与账号

### 9.1 云库与离线状态

- 云库连接：`LibraryStore` 保存地址、令牌（Keychain）、本地 HTTP 开关；HTTPS 默认，HTTP 仅显式开启的局域网地址。
- 自动连接：后台静默刷新；失败只更新 `connectionError` 与状态文案并 12 秒后重试，不弹全局阻塞框。
- 离线可用性枚举：
  - `textOnly`：可阅读/预览，不计数
  - `ready`：本机媒体可用
  - `stale(version)`：使用旧快照内容
  - `notDownloaded`：需在线下载/云库
- 下载状态：下载中百分比 / 校验中 / 失败可重试；成功后长度 + SHA-256 校验并原子移动到本机。
- 下载校验：重定向同源检查、Authorization 仅同源转发、缓存关闭、前台会话限制。

### 9.2 账户

- 账号页 `AccountView`：
  - 未登录：登录/注册分段、用户名（注册）、邮箱、密码（至少 6 位）、错误文案、主按钮。
  - 已登录：头像首字母、用户名/邮箱、已登录徽标、同步卡、检查云端进度按钮、退出登录。
  - 账号接口强制 HTTPS，拒绝 URL 中用户名/密码/查询/片段；请求使用同源重定向 delegate；令牌写入 Keychain，保存失败会在界面提示。
- 客户端接口：注册、登录、退出、me、pullProgress、pushProgress；`pushSnapshot` 仍为预留。
- 账号页文案明确：`云端进度接口已就绪，本机学习进度的字段映射将在后续版本接入。`

---

## 10. 内容与文案清单

### 10.1 轨道与阶段名称

**七步跟读**：

1. 盲听 — `完整听一遍，先抓住大意。`
2. 小声跟读 — `只抓节奏语调，不求每个词都清楚。`
3. 同步朗读 — `看着原文，与音频同时读。`
4. 弄懂原文 — `弄懂句意与难点，确认后手动继续。`
5. 不看原文跟读 — `比原声晚半秒到一秒，紧紧跟上。`
6. 单练难点 — `集中单练自己标记的难句，手动继续。`
7. 录音对比 — `本批尚未实现录音和评分，可先复诵并自行比较。`

**100LS**：

1. 无字幕盲听 — `不暂停、不查词，完整听完学习单元。`
2. 中文字幕核对 — `仅显示中文；译文缺失时默认等待。`
3. 英文字幕精学 — `仅显示英文，逐句理解与学习。`（0.11.1 起页面不显示重复的阶段头部）
4. 片段听说循环 — `每句听完后跟读，手动确认，默认10遍。`
5. 关字幕97遍 — `关闭字幕，听完整个单元并大声复诵，共97遍。`

### 10.2 规则计数

- 七步目标：`[1, 2, 1, 0, 3, 0, 0]`
- 七步自动完整单元：第 1/2/3/5 步（index 0/1/2/4）
- 100LS 需完整单元：第 1/2/3/5 步（index 0/1/2/4）
- 片段听说目标：10 / 20 / 30 / 40 遍（默认 10，`settings.drillTarget`）
- 97 遍盲跟目标：97
- 字幕可见：七步 `[false,false,true,true,false,true,true]`；100LS 第 2/3/4 步默认显示对应字幕，中文步骤不允许英文替代

### 10.3 关键提示文案

- 暂停：`已暂停 · 点播放继续，或点停止结束`
- 播放中：`正在播放本遍 · 暂停或停止不计遍数`
- 单句循环：`单句循环中 · 点暂停或停止（不计入完成遍数）`；100LS 97 步：`单句循环中 · 每完成一遍自动计入 97 遍`
- 当前句试听：`当前句试听中 · 点「完整单元」可恢复整段播放`
- 倒计时：`跟读倒计时` / `完成后自动确认复诵并重播` / `本句 n / target 遍`
- 片段听说：`每句 n / target 遍`、`准备跟读…`、`已完成 n%`、`播放结束后自动进入跟读倒计时，完成自动确认并重播。`
- 97 遍：`完整盲跟 n / 97 遍 · 当前句 m / 97`
- 录音：`按住麦克风说话，松开自动评分。` / `录音中 mm:ss · 松开结束并评分` / `正在请求腾讯云 SOE 评分…`
- 中断：`通话或耳机断开，已暂停在当前进度；点播放可继续。` / `通话或耳机断开，已停止；本遍不计完成。`
- 本机边界：`本机保存 · 尚未跨端同步`、`本机记录 · 尚未跨端同步 · 发音评分由腾讯云 SOE-N 按需单独返回。`

### 10.4 空状态与错误文案

- 首页无课程：`先找到想说的内容。` + `连接自己的资料库，或在 Mac 上传课程后刷新；课程、字幕与标注会保持一致。`
- 学习库未配置：`先连接私人资料库` + `配置服务根地址与访问令牌后，就能读到 Mac 上的真实课程、字幕与标注。`
- 云库重连：`云库自动重连中` + `暂时连接不上私人资料库，后台会自动重试；离线课程仍可使用。`
- 搜索空：`没有找到匹配的素材。试试课程名、小节、英文句子或中文关键词。`
- 筛选空：`还没有课程。在 Mac 上选一门课，点「发送到手机」。` / `还没有在学课程...` / `还没有已下载可离线...` / `还没有来自 Mac 的课程...`
- 下载提示：`前台下载，请保持 App 打开；离开或锁屏不保证继续。校验通过后才加入本机资料。`
- 媒体不可用：`媒体无法播放，请检查文件格式或重新下载。`
- 音频错误提示：`本机媒体不可用，请返回课程详情完成下载。`
- 点词无本地词条：`本机词库暂未收录该词释义。`
- 点词有道失败：`重试查询有道`。

---

## 11. 无障碍、动效与反馈

### 11.1 触控与布局

- 最小触控热区目标 44pt：顶栏按钮、步进器、筛选/搜索清除、播放/停止/重听、录音、例句播放、复制/关闭等均以 44pt 为基准。
- 全宽可点击行：首页/跟读/学习库卡片、课程详情小节行、设置行、点词例句行均补充 `contentShape`。
- 安全区：训练页底部 `controlDock` 通过 `.safeAreaInset` 固定，材质向下延展至底部安全区。
- 旋转：练习页进入时允许除倒置外方向，离开时恢复竖屏；Info.plist 声明全部方向以消除 iPad 方向警告。

### 11.2 VoiceOver

- 关键按钮均有中文 `accessibilityLabel`；播放主按钮支持 `单句循环` 与播放/暂停自定义操作。
- 统计卡、课程卡、最近课程、点词例句、进度条、训练舞台均合并子元素并提供完整语义标签/值。
- 倒计时横幅合并为由剩余秒数、当前遍数、完成行为组成的标签。
- 点词进度卡提供 `本句听说 n / target 遍` 标签与 `已完成 n%` / `准备跟读` 值。
- `WordSpeaker` 播放按钮均有 `播放发音` / `播放美式发音` / `播放英式发音` / `播放例句：...` 语义标签。

### 11.3 动态字号与减少动效

- 全局 `largeText` 将动态字体下限提升至 `.xxxLarge`。
- 句子、标题、统计数字等使用 `ScaledFontModifier`，部分场景有最大字号上限（如句子 40pt、阶段数字 48pt）。
- `reduceMotion` = 系统 Reduce Motion 或 App 内「减少动效」开关。
- 减少动效时：
  - 关闭波形动画
  - 关闭进度条/数字/卡片过渡
  - 页面 transaction 禁用动画
  - 保留必要的即时状态切换
- 所有自定义动画（spring 0.34–0.42 / easeOut 0.15–0.28 / linear 0.12–0.14）均通过 `reduceMotion ? nil : ...` 保护。

### 11.4 触感反馈

- `Haptics.selection()`：筛选、胶囊、播放/暂停/停止、切句、重置、点词按钮等轻选择反馈。
- `Haptics.lap()`：每完成一遍（未达目标）。
- `Haptics.success()`：阶段完成、97 遍完成、片段目标完成。
- `Haptics.warning()`：音频错误、录音过短、中断。
- 尊重系统 Reduce Motion 与 App 内「减少动效」开关。

---

## 12. 已知问题、边界与后续建议

1. **首页「表达收藏」统计卡导航缺口**：`AppTab` 保留 `.review`，统计卡点击设置 `tab = .review`，但 `RootView` 的 TabView 未注册 review tab；当前可能无法从该卡直接进入回顾页。建议改为 `NavigationLink` 推入 `ReviewView` 或在根视图注册专用入口。
2. **账号同步仍为预留**：登录/注册/退出/me/云端进度检查可用，但 iOS 本机进度到 `LearningProgressSnapshot` 的字段映射与双向合并未启用，UI 已明确提示。
3. **本地神经语音在 iOS 26.4+/27 被安全禁用**：FluidAudio 厂商确认 Kokoro CoreML 在该系统线存在 BNNS/MPSGraph 进程内崩溃；当前自动回退系统语音，模型管理可保留但不会真实合成。
4. **视频仅播音频**：MP4 课程暂不显示画面。
5. **下载为前台任务**：切后台/锁屏/终止不保证继续，无断点续传。
6. **文本型 Demo 课程**：仅阅读与阶段预览，不记录完成。
7. **运行时验证限制**：当前环境无 Simulator runtime，且代理未做真机运行时 UI 自动回归；所有版本仅完成构建、安装与静态验证，真机交互需人工验收。
8. **点词自动播放与静音开关**：使用 `AVSpeechSynthesizer` / `AVAudioPlayer` 播放发音，静音开关下的行为由系统音频会话决定，未单独提供静音提示。

---

## 13. 代码实现索引

| 模块 | 文件 |
|---|---|
| App 入口 / 根 Tab / 全局弹窗 | `ios/Sources/ShadowingTalkApp.swift` |
| 视觉令牌 / 页面容器 / 按钮 / 卡片 / 背景 | `ios/Sources/Theme.swift` |
| 首页 | `ios/Sources/TodayView.swift` |
| 跟读入口 | `ios/Sources/PracticeHomeView.swift` |
| 学习库 | `ios/Sources/CoursesView.swift` |
| 我的 / 设置 / 本地语音模型入口 | `ios/Sources/ProfileView.swift`、`ios/Sources/NeuralSpeechSupport.swift` |
| 课程详情 / 小节列表 / 下载 | `ios/Sources/MaterialDetailView.swift` |
| 训练工作台 / 点词 / 阶段 / 录音 / 倒计时 | `ios/Sources/PracticeViews.swift` |
| 播放器 / 暂停恢复 / 锁屏 / 中断 | `ios/Sources/PlayerModel.swift` |
| 本地语音渲染 / 系统语音回退 | `ios/Sources/NaturalSpeechService.swift`、`ios/Sources/NeuralSpeechSupport.swift` |
| 云库 / 令牌 / 下载 / SOE 请求 | `ios/Sources/LibraryStore.swift`、`ios/Sources/CloudService.swift` |
| 账号客户端 / 会话 | `ios/Sources/AccountClient.swift`、`ios/Sources/AccountSession.swift`、`ios/Sources/AccountModels.swift` |
| 复习 / 收藏 | `ios/Sources/ReviewView.swift`、`ios/Sources/ProfileView.swift` |
| 训练模型与规则 | `ios/Sources/Models.swift` |
| Live Activity | `ios/Sources/Shared/ShadowingActivityAttributes.swift`、`ios/Sources/PracticeLiveActivity.swift`、`ios/LiveActivity/` |
| FluidAudio 本地包 | `ios/Vendor/FluidAudio/` |

---

## 14. 版本演进摘要（与本文相关的 UI/UX 变更）

- **0.10.6**：增加播放/暂停并保留停止；暂停恢复保持位置；修复云库自动重试导致全局弹窗阻塞；移除倒计时上方重复进度条；修复片段听说自动跳句与 97 遍完整单元无法取消。
- **0.10.7**：工程清理（删除未用 `strict` / FollowCountdownBadge 多余参数 / 重复 `OKReply`）；账号 HTTPS 与同源重定向保护；Keychain 保存失败提示；播放器恢复增加 `!seeking` 守卫；方向声明警告清理。
- **0.10.8**：课程详情小节行、首页回顾/最近课程、跟读课程行、学习库卡片整行可点击。
- **0.10.9**：点词自动发音、音标末扬声器按钮、本地 IPA 播放按钮、双语例句逐句播放；优先 premium/enhanced 系统英语音色。
- **0.11.0**：移植 FluidAudio/Kokoro 本地神经语音代码与模型管理；系统语音回退；iOS 26.4+/27 安全禁用 Kokoro。
- **0.11.1**：100LS 英文字幕精学移除重复头部；深色舞台缩小；音频状态区拉长并加入全宽播放进度条；动效优化。
- **0.11.2**：优化「本句听说 0 / 40 遍」进度行样式（图标块、大号遍数、百分比/准备状态胶囊、8pt 紫色渐变进度条、spring 动画）。
