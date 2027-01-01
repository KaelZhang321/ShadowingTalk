# ShadowingTalk 本地视频上传与一站式学习产品设计文档（PRD）

- **文档状态**：待评审（v1.0）
- **适用平台**：macOS 原生客户端（基于本机独立引擎；数据模型保留字段兼容后续服务端 / Android TV 同步）
- **创建日期**：2026-12-31
- **关联现有模块**：`MaterialImportView.swift`、`VocabAndSettingsViews.swift`、`CustomImportModel.swift`、`VideoStageView.swift`、`CourseMapView.swift`、`server/text_material.py`、`server/local_import.py`、`server/material_studio.py`、`server/app.py`

---

## 1. Executive Summary（项目概述）

### 1.1 问题陈述（Problem Statement）
当前 ShadowingTalk 的「导入学习材料 → 本地音视频」仅作为附属能力存在，存在四个核心断点，无法支撑用户把自己的本地英语视频（美剧片段、课程录像、TED/YouTube 本地下载文件、播客视频等）作为主力学习语料：
1. **大文件不可用**：客户端将整个视频读入内存并 Base64 编码后通过 JSON 发送，硬性限制 **65 MB**，绝大多数真实视频无法导入。
2. **格式与存储不可控**：仅支持 H.264 `.mp4` 保留画面（`.mov` / `.m4v` / HEVC 会丢画面甚至被 `_is_avc_mp4` 清理）；视频隐藏存放在 `~/Library/Application Support/ParrotShadowing/local_engine/video/`，用户无法自主管理或更改视频存放位置。
3. **内容生成割裂**：当前导入只生成英文字幕与异步中文字幕，不会自动截取视频封面、不会自动生成逐句语法/发音精讲卡，也不会自动生成课程思维导图；用户导入后还需手动进入「学习素材工作室」二次触发，且受 20 句窗口限制。
4. **入口不够突出**：首页与书架主操作聚焦于「添加链接」，本地视频上传入口隐蔽在二级弹窗的第五个分段里。

### 1.2 解决方案（Proposed Solution）
新增一等公民级 **「本地视频上传与一站式学习」** 能力：
- 支持用户在 Mac 客户端通过拖拽或文件选择器上传本地原生视频（`.mp4` / `.mov` / `.m4v`，兼容 H.264 与 HEVC，取消 65 MB 限制），自动**复制**到用户可配置的本地视频目录（默认 `~/Pictures/ShadowingTalkVideo`，即用户「图片」文件夹下的 `ShadowingTalkVideo`）。
- 在「系统设置」提供完整的视频目录管理能力，支持更改目录、打开目录、恢复默认，并在目录变更时由用户选择「仅新视频生效」或「迁移已有视频」。
- 上传时自动串联完整学习内容生成管线（视频入库 → 封面截帧 → 音轨提取 → 字幕解析/ASR 转写与词级对齐 → 音变/语块标注 → 中文字幕翻译 → 逐句语法/发音/技巧精讲卡 → 课程思维导图），采用 **「优先可学 + 后台全量补齐」** 策略，让长视频也能快速进入跟读学习并在后台自动补齐全部学习内容。

### 1.3 成功指标（Success Criteria）
| 维度 | 可量化验收指标 |
|---|---|
| **大文件支持** | 500 MB ~ 2 GB 的本地 `.mp4` / `.mov` / `.m4v`（H.264 & HEVC）上传过程内存峰值增量 `< 150 MB`，无 OOM、无 Base64 超时。 |
| **开课等待时长** | 10 分钟本地英文视频（带外挂 SRT）：从点击上传到「可进入学习（第 1 小节含中文 + 语法精讲 + 导图）」耗时 `<= 30 秒`；无 SRT（本地 Whisper）：`<= 2.5 分钟`；其余小节在后台自动完成率 `100%`。 |
| **目录管理可靠性** | 默认目录自动创建于 `~/Pictures/ShadowingTalkVideo`；更改目录并选择「迁移已有视频」时，100% 课程路径原子更新、0 文件丢失、单文件失败可回滚。 |
| **学习链路完整度** | 本地视频课程在七步跟读、100LS、原视频画面同步（含 HEVC/MOV）、词卡查词、逐句语法精讲卡、思维导图跳句、FSRS 复习、腾讯云 SOE 评分 8 大核心场景 100% 可用。 |
| **异常韧性** | 未配置 LLM 时不阻塞开课（字幕/词级时间轴/音变/语块/本地导图 100% 生成，并给出清晰 AI 补齐引导）；后台补齐中断重启 App 后支持断点续跑。 |

---

## 2. User Experience & Functionality（用户体验与功能设计）

### 2.1 目标用户与场景（User Personas）
- **自备语料学习者**：本地存有美剧片段、公开课、YouTube/B 站离线视频或专业领域演讲录像，希望脱离网络波动，直接用于影子跟读与精听。
- **重度 Mac 用户 / 存储敏感用户**：电脑内置 SSD 空间紧张或有固定媒体归档习惯，希望把学习视频统一放在 `图片/ShadowingTalkVideo` 或外接硬盘/自定义目录中，方便管理与清理。

### 2.2 核心用户故事与验收标准（User Stories & Acceptance Criteria）

#### Story 1：上传本地视频（支持拖拽与多入口）
> **As a** Mac 学习者, **I want to** 在首页或书架直接选择/拖入本地视频文件并可选附带字幕, **so that** 我能快速把本地英语视频变成一门完整跟读课。

**Acceptance Criteria：**
- [ ] **入口提升**：
  - 首页「添加自定义学习」横幅升级为双入口：**「上传本地视频」** 与 **「添加在线链接」**。
  - 书架页顶部工具栏提供独立 **「上传视频」** 按钮（`film.stack` / `video.badge.plus`），与「导入材料」「添加链接」并列。
  - 菜单栏「学习工具」新增 **「上传本地视频…」**（快捷键 `⌘⇧U`）。
  - 保留原有 `MaterialImportView` 的「本地音视频」入口，引导或复用同一本地视频上传面板。
- [ ] **上传弹窗（`LocalVideoUploadView`）能力**：
  - 支持点击选文件与**拖拽视频文件到上传区**（支持 `.mp4`、`.mov`、`.m4v`）。
  - 选择视频后，实时展示元数据预览卡片：**首帧缩略图、文件名、时长、分辨率、视频编码（H.264 / HEVC）、文件大小、预计目标目录及磁盘剩余空间**。
  - 课程标题默认取文件名（去扩展名），支持用户编辑。
  - **外挂字幕自动发现**：自动扫描视频同目录下的同名 `.srt` / `.en.srt` / `.vtt` 文件并默认挂载；同时支持手动选择/更换或清除字幕文件；无外挂字幕时提示将使用「本机 Whisper 离线转写（兜底 macOS 语音识别）」。
  - **自动生成内容清单展示**（默认全开启、清晰透明）：
    - 英文字幕与词级时间轴（含连读/弱读/失爆音变与核心语块）
    - 封面截帧与原视频画面绑定
    - 中文字幕翻译
    - 逐句语法拆解、发音要点与跟读技巧精讲卡（首小节优先就绪，其余后台自动全量补齐）
    - 课程思维导图与时间轴大纲
  - **重复文件检测**：若目标目录或课程库已存在相同内容指纹（大小 + 首尾校验）的本地视频，弹出提示「该视频似乎已导入过（《课程名》）」，提供「直接去学习」或「仍作为新课程导入」。
  - **校验拦截**：无音轨视频、已损坏文件、不支持的封装格式（如 `.mkv` / `.webm` / `.avi`）在提交前立即给出明确提示（如「当前支持 MP4 / MOV / M4V 原生格式，暂不支持 MKV，请先转为 MP4/MOV 后上传」），不产生脏任务。

#### Story 2：上传即自动生成全部学习内容（优先可学 + 后台全量补齐）
> **As a** 学习者, **I want to** 上传视频后系统自动完成字幕、翻译、语法精讲与导图生成，且长视频不必干等整部片子全部跑完就能先开始学, **so that** 我可以零手工配置、最短等待进入跟读训练。

**Acceptance Criteria：**
- [ ] **阶段化透明进度条**（弹窗内展示，支持「最小化到后台」不中断任务）：
  1. `阶段 1/4 · 视频入库与媒体解析`：流式复制到 `ShadowingTalkVideo`（显示拷贝进度 MB/总大小）→ 自动截取非黑屏封面帧 → 提取 `.m4a` 主时钟音轨。
  2. `阶段 2/4 · 字幕与时间轴装配`：解析外挂 SRT/VTT 或执行 Whisper / macOS ASR → 断句、词级时间对齐、音变（连读/弱读/省音）与核心语块标注、按自然段落分节。
  3. `阶段 3/4 · 首批学习内容生成（解锁开课）`：
     - 生成本地基础思维导图（瞬时）+ AI 结构化思维导图（若 LLM 可用）；
     - 翻译第 1 小节中文字幕；
     - 生成第 1 小节逐句 AI 语法与精讲卡（`zh` / `grammar` / `sound` / `tip`）。
  4. `阶段 4/4 · 后台全量补齐`：
     - 阶段 3 完成后立即解锁课程并提示 **「课程已就绪，点击开始学习」**（若弹窗未最小化且用户勾选「就绪后自动打开」，自动跳转课程详情/练习页）；
     - 若课程包含多个小节，后台队列继续逐节自动生成剩余全部小节的中文字幕与逐句 AI 语法精讲卡，**不再受旧版 20 句手动成本闸门截断**（同时提供后台任务进度浮标与「暂停/继续」控制）。
- [ ] **进行中状态可视化**：
  - 书架卡片、课程详情页顶部与练习页精讲 Tab 均显示后台补齐微状态（例如 `语法精讲补齐中 3/8 节 · 38%`），每完成 1 批（6 句）即实时落盘并刷新 UI，用户翻到已生成小节可立即查看。
  - 若用户在第 5 节打开精讲但后台正排到第 2 节，支持 **「优先生成本节」** 插队或即时单句 AI 深解，完成后自动写回该句精讲卡。
- [ ] **无 LLM 降级体验**：
  - 当用户既未启动本机 Ollama 也未配置云端大模型 API Key 时，阶段 1–2 + 本地思维导图 100% 正常完成并直接开课；阶段 3–4 的中文字幕与 AI 语法精讲标记为 `待配置 AI 后补齐`，在课程详情页展示一键入口「去配置 AI 并补齐翻译与语法」。
- [ ] **断点续跑与容错**：
  - 后台补齐任务状态持久化到 SQLite / `local_engine`；若 App 退出或网络波动中断，下次启动 App 时自动检测未完成的本地视频补齐任务并提示「继续后台补齐」或自动续跑，已生成批次不重复消耗 Token。

#### Story 3：系统设置中管理本地视频存储目录
> **As a** Mac 用户, **I want to** 在系统设置里查看并更改上传视频的存放目录，默认放在 `图片/ShadowingTalkVideo`, **so that** 我可以自由掌控视频文件存放位置而不担心空间占满或文件丢失。

**Acceptance Criteria：**
- [ ] **默认目录规则**：
  - 首次使用或未自定义时，默认路径为 `~/Pictures/ShadowingTalkVideo`（通过 `FileManager.urls(for: .picturesDirectory)` 获取，macOS 中文系统在 Finder 中对应「图片 / ShadowingTalkVideo」）。
  - 系统在首次上传或打开目录时自动创建该文件夹（`withIntermediateDirectories: true`）。
- [ ] **设置页独立分组「本地视频存储」**（位于 `VocabAndSettingsViews.swift`，紧邻「麦克风与本地数据」上方或整合在存储区）：
  - 展示当前路径（支持点击「在 Finder 中显示」）、当前已存储本地视频数量与占用总空间（如 `12 个视频 · 3.42 GB`）。
  - 提供 **「更改目录…」** 按钮（调起 `NSOpenPanel`，仅允许选目录，校验可写权限）。
  - 提供 **「恢复默认目录」** 按钮（当当前路径不是默认路径时启用）。
- [ ] **更改目录双策略弹窗**：
  - 若目标路径与当前路径相同，无操作提示。
  - 若当前目录尚无已导入本地视频：直接切换目录并保存配置。
  - 若当前目录已有 `N` 个已导入本地视频（共 `X GB`），弹出明确选择框：
    1. **「仅对新上传视频生效」**：立即更新默认上传目录；旧视频保留在原位置，已有课程继续通过各自持久化的 `localVideoPath` 正常播放。
    2. **「迁移已有视频到新目录」**：
       - 前置校验目标磁盘可用空间 `>= 已迁移视频总大小 + 200 MB`；
       - 展示不可误关的迁移进度条（文件 `i/N`、已迁移大小）；
       - 单文件采用 **流式拷贝至 `.migrating` 临时文件 → 校验文件大小一致 → 原子重命名 → 更新课程元数据 `localVideoPath` → 删除旧副本**；
       - 若中途任一文件失败，保留旧文件与旧路径引用，汇总报告失败项，绝不造成原视频丢失。
    3. **「取消」**：不做任何变更。
- [ ] **文件外置改动兜底（防丢体验）**：
  - 若用户在 Finder 中手工移动或删除了某个视频文件，打开课程练习页时，视频区显示友好提示「未找到原视频文件（原路径：…）」，提供 **「重新定位视频文件」**（选择新路径后自动更新绑定）与 **「继续纯音频跟读」**（因 `.m4a` 主时钟音轨仍在本地引擎缓存中，不影响听读与复习）。

#### Story 4：本地视频课程管理与删除
> **As a** 学习者, **I want to** 在书架中方便地筛选、学习与删除本地视频课程, **so that** 我能保持学习书架整洁并按需释放磁盘空间。

**Acceptance Criteria：**
- [ ] 书架支持筛选 **「本地视频」**（或在现有「我导入的」中以清晰角标区分：`本地视频` / `在线链接` / `文本材料`）。
- [ ] 课程卡片展示自动截取的视频真实封面帧、时长、分辨率/来源角标以及后台内容生成进度（如尚未全部补齐）。
- [ ] 课程详情页显示视频存储位置（支持「在 Finder 中显示视频文件」）、当前内容就绪摘要（英文字幕句数、中文字幕句数、AI 语法精讲卡张数、思维导图状态），以及「重新生成 / 补全缺失精讲」入口。
- [ ] 删除本地视频课程时弹出二次确认：
  - 选项 A（默认）：**仅移除课程与学习记录**（保留 `ShadowingTalkVideo` 中的视频文件）
  - 选项 B：**同时删除 `ShadowingTalkVideo` 中的视频副本**（明确标出可释放空间大小，且不影响用户上传前原始路径的源文件）

### 2.3 非目标（Non-Goals）
为控制迭代节奏与架构清晰，本期 **不** 包含以下内容：
1. **不支持 MKV / WebM / AVI / RMVB 等非原生容器转码**（不引入 80MB+ 的 `ffmpeg` 二进制依赖，避免 App 体积与 GPL/LGPL 合规负担；后续 v1.2 可按需作为可选扩展）。
2. **不支持本地视频上传到远端云服务器或直接推送给 Android TV 播放**（但数据模型保留 `sourceType = "local_video"`、`localVideoPath`、`mediaHash` 等字段，为后续局域网流式共享给 TV 预留扩展点）。
3. **不支持视频内剪辑/拼接/调色等视频编辑功能**（超长视频可由用户自行分段，或在产品内按自动切分的小节逐节学习）。
4. **不支持自动监控文件夹（Folder Watch）静默导入**（本期聚焦显式上传与拖拽上传，避免用户误放非学习视频触发大量 ASR/LLM 消耗）。

---

## 3. AI System Requirements（AI 内容生成与质量保障）

### 3.1 涉及的本地与 AI 引擎链路
上传一个本地视频时，系统自动编排以下 5 项生成能力，全部复用现有项目能力并消除割裂：

| 生成内容 | 引擎与回退链路 | 触发阶段 | 产出数据结构 |
|---|---|---|---|
| **1. 英文字幕与词级时间轴** | 外挂 SRT/VTT → 本机 `faster-whisper`（优先）→ macOS `SpeechTranscriber` 兜底 | 阶段 2（必选，阻塞开课） | `sections[].sentences[]`（`text`, `startMs`, `endMs`, `words[]`, `changes[]`, `chunks[]`） |
| **2. 中文字幕翻译** | 本机 Ollama 翻译模型 / 用户配置的云端 LLM（`zh_translate`） | 阶段 3（第 1 节优先）→ 阶段 4（全课补齐） | `sentences[].zh` |
| **3. 逐句语法与发音精讲卡** | 用户配置的 LLM（优先云端配置或本机 Ollama，`material_studio._run_lessons_task` 升级版） | 阶段 3（第 1 节优先）→ 阶段 4（全课逐节全量补齐） | `aiLessons[]`（`startMs`, `endMs`, `english`, `zh`, `grammar`, `sound`, `tip`, `keyPhrases[]`, `model`） |
| **4. 课程思维导图与大纲** | 本地规则秒出（`MindMapBuilder.localDocument`）+ LLM 精编结构导图（可用时自动升级） | 阶段 3（开课即有） | SQLite `mindmaps` 表（`MindMapDocument`） |
| **5. 封面帧与音轨** | macOS 原生 `AVAssetImageGenerator` + `AVAssetExportSession` / `afconvert` | 阶段 1（本地零成本） | `<local_data>/covers/<vid>.jpg` + `<local_data>/media/<vid>.m4a` |

### 3.2 语法精讲卡内容增强规范
基于用户「字幕、语法等所有涉及到的内容生成」的诉求，沿用并小幅增强现有 `aiLessons` JSON Schema（完全向后兼容 `AILessonCard`）：
- `zh`：地道简体中文意译（结合上下文语境，而非生硬机翻）
- `grammar`：句式主干拆解（主谓宾 / 从句 / 非谓语 / 时态语态）+ 核心句型公式（`<= 80 字`）
- `sound`：具体到词组的连读、弱读、失爆、重音与语调提示（`<= 70 字`）
- `tip`：地道口语用法、常见坑或高频替换表达（`<= 60 字`）
- `keyPhrases`（可选新增数组，旧版客户端安全忽略）：本句最值得跟读记忆的 1–2 个核心短语及中文释义，方便用户在练习页一键收藏进短语库。

### 3.3 AI 生成稳定性与质量评估策略（Evaluation Strategy）
1. **结构化输出校验**：
   - 每批 6 句，要求严格 JSON 数组输出；解析器自动清洗 Markdown 代码块与尾逗号；缺失或字段为空的句子记录为 `incomplete` 并在批次结束后自动重试 1 次。
2. **字幕切句质量回归**：
   - 沿用 `subtitle_pipeline` 指标：`< 1.15s` 过短碎片句占比 `< 10%`，词级时间戳单调递增率 `100%`，句子首尾时间严格落在音频真实时长内。
3. **长视频成本与速率保护**：
   - 后台全量补齐采用串行小批次（每批 6 句，批次间隔动态退避，遇 HTTP 429 自动指数退避重试 3 次），避免并发打爆用户云端 API 配额或拉满本机 Ollama 内存。
   - 当视频总句数超过 **300 句**（约 30 分钟以上）且用户使用的是**云端付费 LLM** 时，上传弹窗内以温和提示条显示预估句数与后台自动补齐说明，同时在后台任务栏支持随时「暂停/继续」AI 补齐。
4. **验证基准集**：
   - 准备 3 类标准测试视频样本进行端到端验收：
     - 样本 A：3 分钟 H.264 `.mp4`（带外挂 `.srt`）
     - 样本 B：15 分钟 HEVC `.mov`（无字幕，触发本机 Whisper）
     - 样本 C：500 MB+ 35 分钟 `.m4v`（验证流式复制、内存占用、首节优先开课 + 后台全量续跑与中断恢复）

---

## 4. Technical Specifications（技术方案与架构设计）

### 4.1 端到端数据流（Architecture Overview）

```mermaid
flowchart TD
    U["用户选择/拖拽本地视频\n(.mp4 / .mov / .m4v)"] --> V["Swift 预检 (AVURLAsset)\n校验音视频轨/编码/磁盘空间/重复哈希"]
    V --> C["Swift 流式复制到目标目录\n默认 ~/Pictures/ShadowingTalkVideo\n(先写 .part 再原子重命名)"]
    C --> M["Swift 原生媒体准备\n1. AVAssetImageGenerator 截封面\n2. AVAssetExportSession 提取 .m4a 音轨"]
    M --> API["POST /api/local/import_video\n(仅传本地路径与元数据，彻底告别 Base64)"]
    API --> SUB["阶段2: 字幕管线\n外挂 SRT/VTT 或 Whisper / macOS ASR\n→ 断句/词时间/音变/语块/分节"]
    SUB --> S1["阶段3: 首波内容就绪\n本地+AI导图 + 第1节中文 + 第1节语法精讲"]
    S1 --> READY["课程解锁可学 (ready_partial / ready_full)\n入库书架 · 自动打开学习页"]
    S1 --> BG["阶段4: 后台全量补齐队列\n逐节生成剩余中文字幕 + 全课逐句语法精讲\n每批落盘 + 支持重启断点续跑"]
    READY --> PLAY["练习页播放\nVideoStageView 读取 localVideoPath\n支持 H.264 & HEVC 原视频同步播放"]
```

> **关键 macOS 架构决策**：为什么由 **Swift 客户端** 负责「文件流式复制 + 音轨导出 + 封面截帧」，再把目标路径交给本机 Python 引擎？
> 1. **绕过 macOS TCC 权限坑**：用户通过 `NSOpenPanel` 或拖拽选中 `~/Desktop`、`~/Documents`、`~/Downloads` 或外接盘的视频时，macOS 只将权限授予主 App 进程，子进程 Python 直接读取可能被系统拦截；由 Swift 直接流式复制到 `ShadowingTalkVideo` 后再交由引擎处理，彻底杜绝权限异常。
> 2. **零 65 MB 限制、低内存**：告别 `Data(contentsOf:)` + Base64 JSON 传输，2 GB 视频也能平滑流式拷贝。
> 3. **原生全编码兼容**：Swift 的 `AVAssetExportSession` 与 `AVAssetImageGenerator` 原生支持 `.mp4` / `.mov` / `.m4v` 以及 H.264 / HEVC / PCM / AAC / AC-3 音轨，比仅调用 `afconvert` 稳定得多。

### 4.2 数据模型与持久化变更（Data Model & Storage）

#### 1. 应用配置（`AppSettings` + 本机引擎 `local_video_config.json`）
- Mac `AppSettings` 新增键：
  - `shadow.localVideoDir`: `String`（空值表示默认 `~/Pictures/ShadowingTalkVideo`）
  - `shadow.localVideoAutoOpen`: `Bool`（默认 `true`，首批内容就绪后自动进入课程）
- 同步写入 `~/Library/Application Support/ParrotShadowing/local_engine/local_video_config.json`，供本机 Python 引擎读取允许访问的本地视频根目录白名单（安全边界：`/api/local/video_file/<vid>` 只允许服务白名单目录或课程登记的有效视频路径，防止任意路径遍历）。

#### 2. 课程元数据扩展（`local_custom_courses.json` & `Video` 模型，完全向后兼容）
在现有 `Video` / 课程字典中新增可选字段（缺省时与旧课程行为一致）：
```json
{
  "id": "imp_v8a9b1c2d",
  "customLocal": true,
  "sourceType": "local_video",
  "audioSource": "local",
  "noOriginalVideo": false,
  "localVideoPath": "/Users/<user>/Pictures/ShadowingTalkVideo/TED_Talk_imp_v8a9b1c2d.mp4",
  "videoMime": "video/mp4",
  "videoCodec": "hevc",
  "videoWidth": 1920,
  "videoHeight": 1080,
  "fileSizeBytes": 248391040,
  "mediaHash": "sha256_head_tail_...",
  "enrichmentStatus": {
    "state": "enriching",          // "ready_full" | "enriching" | "paused" | "needs_ai" | "failed"
    "zhDone": 18,
    "zhTotal": 142,
    "lessonsDone": 18,
    "lessonsTotal": 142,
    "mindMapReady": true,
    "lastError": "",
    "updatedAt": 1767100000
  }
}
```
> **重要修复点**：改造 `server/app.py` 中的 `local_video_file(vid)`：
> 1. 优先读取课程记录的 `localVideoPath`（若存在且可读直接返回，并按扩展名返回 `video/mp4` 或 `video/quicktime`）；
> 2. **移除对本地导入视频的 `_is_avc_mp4` 强制删除逻辑**（该逻辑原本只为解决 yt-dlp 下到 AV1 MP4 的问题，不能误删用户上传的 HEVC / MOV 本地视频！改为仅对非 `local_video` 课程或明确检测到 `av01` 编码时才清理）。

### 4.3 服务端与客户端新增/调整接口（Integration Points）

| 接口 | 方法 | 职责与参数说明 |
|---|---|---|
| `/api/local/import_video` | `POST` | 启动本地视频导入任务。参数：`videoId`, `title`, `videoPath`（已存入目标目录的路径）, `audioPath`（Swift 提取的 `.m4a`）, `coverPath`（封面 `.jpg`）, `videoMeta`（时长/宽高/编码/大小/哈希）, `srt`（可选字幕文本）, `autoEnrich: true`。返回 `{ ok, jobId }`。 |
| `/api/local/enrichment/status` | `GET` | 查询所有或指定 `videoId` 的后台全量补齐任务进度（`zhDone/Total`, `lessonsDone/Total`, `state`, `currentSection`）。 |
| `/api/local/enrichment/control` | `POST` | 控制后台补齐：`action` 支持 `pause` / `resume` / `prioritize_section`（用户浏览到某节时插队生成）/ `retry`。 |
| `/api/local/video_path` | `POST` | 更新课程绑定的 `localVideoPath`（用于目录迁移批量更新或用户「重新定位缺失视频」）。 |
| `/api/local/course/delete` | `POST` | 删除本地视频课程元数据与内部缓存（可选参数 `deleteVideoFile: bool`，安全校验仅删除位于托管目录内的目标文件，绝不越界删除）。 |
| `/api/local/video_file/<vid>` | `GET` | 复用现有 Range 流式响应 `_serve_local_file`，按 `localVideoPath` 实际扩展名返回正确 MIME（`.mp4`/`.m4v` → `video/mp4`，`.mov` → `video/quicktime`）。 |

### 4.4 文件命名、并发与安全边界（Security & Privacy）
1. **文件命名防冲突**：存入目标目录的文件名采用 `<清洗后的安全标题>_<短ID>.<ext>`（如 `How_to_Speak_imp_v3f8a12.mp4`），既在 Finder 中可读，又保证同名不同视频不互相覆盖。
2. **路径安全**：本机引擎仅绑定 `127.0.0.1` 回环地址；更新路径与删除文件接口严格校验规范化路径（`os.path.realpath`），禁止 `..` 穿越，且删除视频文件前必须二次核对路径与课程记录精确匹配。
3. **隐私保护**：本地视频画面与音轨仅留存本机，不上传云端；仅在用户主动启用云端 LLM 时发送**文本字幕**用于翻译与语法精讲，若使用本机 Ollama + Whisper 则实现 **100% 离线隐私闭环**。

---

## 5. Risks & Roadmap（风险评估与分期规划）

### 5.1 关键风险与缓解措施
| 风险点 | 影响 | 缓解策略 |
|---|---|---|
| **HEVC / MOV 视频被现有 `_is_avc_mp4` 误删** | 严重：直接删除用户刚拷入的视频文件 | 严格限定仅对在线拉取缓存检测 AV1，绝不对 `localVideoPath` 执行自动删除；上传前用 Swift `AVURLAsset` 验证可播性。 |
| **目录迁移中途磁盘满、断电或拔掉外接盘** | 高：可能导致视频丢失或路径悬空 | 迁移前强制检查目标剩余空间；逐文件「复制到临时名 → 大小校验 → 原子改名 → 更新元数据 → 删旧文件」；任一步失败保留源文件并回滚该条目。 |
| **长视频全量生成 AI 语法精讲耗时长 / 触发限流** | 中：用户感知卡死或部分句子缺精讲 | 实施「第 1 节优先解锁 + 后台 6 句/批串行续跑 + 429 退避重试 + 重启断点续跑」；提供暂停/继续与当前节插队能力。 |
| **无音轨 / 仅纯外语非英文视频上传** | 中：ASR 输出空或乱码 | 预检无音轨直接拦截；ASR 结果词数过低时明确提示当前仅支持英文语音识别，建议附带 SRT 字幕或更换英文视频。 |
| **外接硬盘断开导致视频暂不可读** | 低~中：打开课程黑屏 | 视频区友好降级提示「目标磁盘/文件不可用」，提供「重新定位」与「纯音频继续学」选项。 |

### 5.2 分期落地路线（Phased Rollout）

- **Phase 1（MVP — 核心闭环落地）**
  1. **存储目录与系统设置**：默认 `~/Pictures/ShadowingTalkVideo`、设置页目录管理、更改目录双策略（仅新视频生效 / 安全迁移已有视频）。
  2. **原生本地视频上传**：独立上传入口与拖拽弹窗、取消 65 MB 限制、Swift 流式拷贝 + 封面截帧 + 音轨提取 + H.264/HEVC `.mp4/.mov/.m4v` 完整播放。
  3. **一站式自动生成管线**：字幕（外挂 SRT/VTT 优先 → Whisper → macOS ASR）+ 音变语块 + 思维导图 + 中文字幕 + **第 1 节优先语法精讲就绪即开学 + 后台自动全量补齐（含断点续跑与无 LLM 降级）**。
  4. **课程生命周期**：书架本地视频标识、缺失文件重定位、删除课程双选项（仅删课程 / 同删视频副本）。

- **Phase 2（v1.1 — 体验增强）**
  1. 支持**批量队列上传**（一次拖入多集美剧/系列课，自动建合集与依次排队生成）。
  2. 练习页精讲 Tab 支持 **「优先插队生成本节」** 与单句语法重生成。
  3. 后台补齐任务中心面板（统一查看所有进行中/暂停/失败的导入与补齐任务）。

- **Phase 3（v1.2 — 跨端与格式扩展）**
  1. 局域网服务端流式共享：Mac 本地视频课程一键同步到 Android TV 端观看与跟读。
  2. 可选支持本机已安装的 `ffmpeg` 自动转封装 `.mkv` / `.webm` 视频。
