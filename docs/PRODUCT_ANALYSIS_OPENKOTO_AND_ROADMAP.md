# OpenKoto 深度拆解与 ShadowingTalk 产品方案（v1.0）

> 调研对象：`https://github.com/hikariming/openkoto`（原名 TextLingo，commit 拉取于 2026-12-29）
> 结合产品：ShadowingTalk Mac 版（当前 v1.8.2）+ Android TV 版（v1.4.0）+ 在线语料与素材工作室服务（`server/`）
> 调研方式：完整克隆源码，阅读桌面端（Tauri+React+Rust）、iOS 原生 Swift 包（`OpenKotoKit`）、共享核心包（`packages/core`）、设计文档与 App Store 实拍截图，并与本地 ShadowingTalk 代码逐一比对。

---

## 一、OpenKoto 是什么、做得怎么样

- **一句话定位**：开源版的「Language Reactor（视频字幕沉浸学习）+ Duolingo / LingQ（阅读与词卡复习）」，核心是**兴趣驱动**——把用户喜欢的文章、电子书、网页、歌词、音视频字幕统统变成可精学的内容。
- **项目数据**：约 483 Stars / 40 Forks，2024 年 10 月创建，最近仍在活跃更新。
- **技术形态**：
  - 桌面端：Tauri 2 + React + TypeScript + Tailwind + Rust（Mac / Windows / Linux）。
  - 移动端：`openkoto-ios` 为纯 SwiftUI 原生（已上架 App Store，含 Mac Catalyst），底层抽成 `OpenKotoKit` 多个本地 Swift Package（`OKSRS` 记忆算法、`OKSegmentation` 分词分句、`OKFeatures` 学习界面等）。
  - 周边生态：`koto` CLI、MCP Server、Claude Agent Skill（让 AI 直接操作生词库）；自建 Cloudflare 云同步（免费额度 + Plus ¥8/月 + Pro ¥28/月 含 AI 积分与整本书后台翻译）。
- **总体评价**：它的强项**不是发音评测或跟读训练深度**，而是**「内容统一抽象 → 上下文结构化精讲 → 词卡一键收藏 → FSRS 科学复习 → 出处回溯」的学习沉淀闭环**，以及在工程细节上对「用户操作成本、LLM 调用成本、失败可诊断性」的极致抠门与诚实。

### ⚠️ 必须先看的合规红线（License + 外观专利）

仓库根目录 `LICENSE` 虽然写 Apache 2.0，但**附带额外商业条款**（类 Dify 附加许可），并且明写：

1. **禁止未经授权用于多租户环境**（Tenant = workspace，多工作区隔离 SaaS 需单独商业授权）。
2. **使用其前端不得移除或修改 LOGO 与版权信息**。
3. 明确声明：**`The interactive design of this product is protected by appearance patent.`（本产品交互设计受外观专利保护）**。

**对我们意味着**：
- ❌ 不能整段拷贝它的 React 前端界面或照抄三栏布局外观（有外观专利与附加条款双重风险）；也不能把它源码直接塞进 ShadowingTalk 闭源分发包。
- ✅ **可以借鉴的是「交互理念、产品机制、数学算法公开规范与 Prompt 设计思路」**，然后在我们的 **SwiftUI + `ShadowCore` 纯逻辑 + 自有 `Theme` 视觉体系**中原生重写实现。
- 像 FSRS-6 这类记忆算法属于公开数学模型（Anki 官方同款算法），可按公开规范自行编写引擎与黄金数值单测，不搬带附加许可的源文件。下文所有「借鉴/复用」均指**理念与机制借鉴、原生重写**，并在对应条目注明。

---

## 二、OpenKoto 值得借鉴的功能、样式与工程机制（按价值排序）

以下每条都标注了出处与实测/代码证据，以及「是什么、好在哪」。

### 1. 【功能机制】一键跟读「组合姿势」：把三个没人点的开关合成一个
- **出处**：`openkoto-ios/.../OKFeatures/Media/Shadowing.swift`（仅 46 行纯逻辑，独立单测）。
- **原文洞察**：「盲听、单句循环、慢速三个开关各自存在很久了，但实际上没人用，因为**没人愿意为练一句手动点三次**。」
- **做法**：
  - 一个「跟读模式」按钮：点一下同时进入 **盲听遮罩字幕 + 本句循环 + 0.75x 慢速**（注释解释：再慢语调失真反而练不出重音）。
  - **状态诚实**：三个条件同时成立才算「跟读中」；用户在跟读中手动调回 1x 语速或关掉循环，按钮立即变回「进入跟读」，绝不残留名不副实的「退出跟读」状态。
  - 配套细节（`MediaPlayerView.swift`）：盲听遮罩下点击某句可**临时揭晓这一句**，播放推进到下一句自动重新遮上；`isBlind` 状态**不持久化**，防止下次打开看不见字幕误以为字幕丢了。

### 2. 【功能机制】FSRS-6 记忆算法 + 三档评分 + 当轮回队 + 出处预览（最强闭环）
- **出处**：`OKSRS/FSRS.swift`、`ReviewSessionView.swift`、`WordRecitePanel.tsx`。
- **核心设计**：
  - 用公开 **FSRS-6** 算法计算每张卡的「记忆稳定性 S、难度 D」，目标保留率默认 90%，替代固定阶梯间隔。
  - 评分只有 **3 个按钮**（「不认识 → 1」「模糊 → 2」「认识 → 3」，快捷键就是裸数字键 `1/2/3` 不加修饰键），未翻面时只有一个大按钮「显示答案」。
  - **当轮内回队机制**：点「不认识」把卡隔 **3 张**后插回本轮队列、「模糊」隔 **8 张**插回，直到用户点「认识」才算这一轮真正学完；中途退出再进来，未学会的仍在今日到期队列里。复习做完后提供「提前再来一组」但提示不会无限掏空未来队列。
  - **记忆保留率可视化**：卡片显示当前可提取度 `R(t,S)`（如「当前记忆强度 82%」）。
  - **出处回溯（极贴心）**：卡片底部显示「来源书名/课程名 + 收藏时所在的完整原句（目标词加粗高亮）」；点击**先弹出处详情预览**（原句+译文+讲解），而不是直接跳走打断复习——原话注释：「原文动辄几百段，一步跳过去只会让人不知道自己落在哪，而且复习也就此中断了」。

### 3. 【功能 + 样式】右侧「Explanation | Chat」双页签 + 六段式精讲词卡（可一键收词）
- **出处**：桌面截图 `img/openkoto_video.png`、Mac 阅读器截图、`packages/core/src/prompts.ts`（`explain-v1`）、`ExplanationPane.swift`。
- **样式特点**：
  - 右栏顶部是一个**深色/实心胶囊分段控件**：左边「精讲 Explanation」、右边「Chat 对话」，精讲与问答互不挤占。
  - 精讲内容按「模块卡片流」纵向排布，每块带小图标小标题：**翻译 → 讲解（语境语气）→ 词汇 → 语法 → 文化背景 → 学习建议**；词卡用**低饱和奶油暖黄圆角卡**（与主背景米白形成轻微色差而非粗边框），卡片内第一行「单词 + 小字 IPA/读音 + 发音小喇叭」，第二行「语境释义」，右上角一颗**星标按钮**一键收进生词本。
  - 字幕流当前行：左侧 3px 绿色竖条 + 浅底色高亮；当前句主卡片左上角有 `ORIGINAL 00:00 - 00:05` 等宽小字时间码，**点击当前句卡片本身就能播放/暂停**（鼠标不用来回跑到底部播放条）。
- **精讲 JSON Schema 亮点**：词汇不是一段散文，而是结构化数组：
  `vocabulary: [{ word, reading(IPA), meaning(语境义), usage(搭配用法), example(例句), 及中文例句翻译 }]`，外加 `grammar_points[{point, explanation, example}]`、`cultural_context`、`difficulty_level`、`learning_tips`。词汇的 `meaning` 明确要求「**在本句语境中的含义**」而非词典第一释义。

### 4. 【工程机制】LLM 成本闸门：批量范围选择 + 「待处理 N 句」 + 跨材料精讲复用
- **出处**：`OKFeatures/BatchScopeSheet.swift`、`ContentStore+Reuse.swift`、`AiCleanPanel.tsx`。
- **批量范围闸门**：作者原话注释——「整本上万句一次全精讲**不是功能是事故**」。因此批量翻译/精讲前必弹小窗：默认只选「从当前句起往后 20 句」（快捷档 10 / 20 / 50 / 100 或全部），并在点击前**实时显示「其中待处理 N 句」**（已生成过的自动排除，不重复花钱）；刻意不显示 token 预估（原话：估不准，显示错的数字比不显示更糟）。
- **跨材料精讲复用（省钱机制）**：用 `规范化原文的 Hash + 目标语言 + 兼容的 Prompt 版本集合` 作为查询键。同一句出现在另一门课、视频字幕与它的文稿重叠、课程重新切分（startMs 变了），都能直接复用旧精讲，**不为同一句话重复付费**。Prompt 改版时用「兼容版本白名单」而不是简单版本号等值判断，避免一改版全部缓存作废。
- **失败与原文保护**：AI 清洗结果提示「删了 X 行 / Y 字」并提供「**查看原版 / 对比原文**」按钮和 `partial`（部分完成）琥珀色提示——重切或 AI 改写后永远能一键看回原版，不搞不可逆覆盖。

### 5. 【工程机制】LLM JSON 容错流水线 & 一键脱敏 AI 诊断报告
- **出处**：`packages/core/src/llm-json.ts`、`OKFeatures/AIDiagnosticsReport.swift`。
- **JSON 解析流水线**：代码围栏（```json 优先、普通 ``` 兜底）→ 平衡括号切片（从第一个 `{`/`[` 扫描配对闭合，忽略前后废话）→ `repairJson` 修复常见 LLM 毛病（字符串内裸换行、中文弯引号 `“ ”` 转直引号、字符串内部未转义的双引号按「下一个非空白字符是否为 `, : } ]` 或 EOF」启发式判断、尾逗号清理）→ 再解析。
- **AI 诊断报告**（解决用户只说「网络不可用」但开发者看不到现场的痛点）：一键复制纯文本报告，包含 App 版本、设备与系统、复制瞬间重新探测的当前网络状态、Provider/模型/端点、**`请求是否携带 Key（是/否）`**（注释举例：`false + HTTP 401 = Key 没从 Keychain 读出来，而不是用户 Key 填错了`）、HTTP 状态码、耗时、requestID。**红线：报告任何字段绝不包含 API Key 原文**。

### 6. 【产品延伸】内容统一抽象：任何文本、电子书、歌词、自带字幕音视频都能学
- **出处**：`MediaPlayerView.swift` 头部注释（「字幕句就是 `ArticleSegment`，所以 `ExplanationSheet` 原样拿来即可」）、`NewArticleForm` / `BookImportForm` / `LocalSubtitleImportForm`。
- **机制**：底层只有一套内容模型：材料（`Article`）+ 句段列表（`Segment`，有可选 `startTime/endTime`）。阅读器、视频字幕播放器、歌词页只是不同壳，查词、精讲弹窗、生词收藏、搜索、标记全复用同一套代码。无字幕视频可在本地端上转写生成字幕。
- 配套统一视图模式：**原文 / 双语对照 / 只看译文** 三态切换（阅读器与视频分开记忆各自的默认偏好）。

### 7. 【进阶亮点】思维导图节点回跳时间点、悬浮迷你窗、Prompt 功能库、KTV 视频导出
- **思维导图**（`ArticleMindMapPanel.tsx`）：LLM 生成的文章/视频结构导图，每个节点保存 `sourceSegmentIds` 和 `timeRange`（对应时间段）——点击导图分支直接跳回视频那个时间点播放，适合长演讲和系统课。
- **迷你悬浮播放器**（`VideoSubtitlePlayer.tsx`）：视频右上角小按钮收起成大窗口外的 **右下角 320px 悬浮小窗**，边看原文/查资料边持续听当前句。
- **Prompt 功能库**（`chat-prompt-features-design.md`）：选中文字弹出的快捷功能不再写死「翻译/解释/语法」三个，而是存在配置里的「Prompt 功能卡」——名称、描述、提示词、排序都可改，还能新增自己的卡片（如「用小学生能懂的话解释」「给我 3 个替换句型」）。
- **KTV 卡拉OK字幕视频导出**（`KtvExportPage.tsx`）：本地 ffmpeg 把原视频烧录上可定制样式的双语字幕（原文/译文/注音独立字体字号颜色，译文亮黄、黑描边投影、位置预设），导出成新 MP4——便于脱网投屏或发打卡视频。

---

## 三、对照 ShadowingTalk 现状：我们强在哪、差在哪

对照本地真实代码（`mac/Sources/ShadowCore`、`ShadowMac` 与 `server/`）核实后的结论：

### 我们的护城河（OpenKoto 比不了、必须坚持）
1. **真正的开口训练引擎**：OpenKoto 的「发音指导」只是精讲文字，而我们已有完整 **七步影子跟读状态机**、**100LS 百遍听说五阶段**、**腾讯 SOE 录音语音评分**（词级漏读/发音错误定位）、AB 区间循环、变速不变调。
2. **大屏 TV 场景**：Android TV 遥控器端 + 语音指令 + 服务端素材覆盖库同步，OpenKoto 完全没有客厅场景。
3. **本地离线管线与工程底盘**：内嵌 Python 3.12 / faster-whisper / yt-dlp 零外部依赖，本机 Ollama 模型断句/翻译、智能预取、素材重生成工作室、刚上线的 0.8s 碎段根治与整课完整模式。

### 五个明显短板（正好对应 OpenKoto 的长板）
1. **复习记忆体系落后且内部「双轨制」**：
   - 代码里同时存在两套复习结构：`ReviewQueue`（`Study.swift`，固定 `stepDays = [1,3,7,15]`，连续记住 4 轮**直接从库里删除 `remove(text)`** 永不再复习！忘了只退一档）和 `PhraseBook`（`Workbench.swift`，另有一套 `rating / nextReviewDay / lapseCount`）。用户不知道去哪复习，且固定间隔不符合记忆曲线。
2. **精讲与生词本断裂，知识没有沉淀**：
   - 练习页的 AI 深解卡片（`LessonCard`：`scene / expression / usage`）和课程级 `aiLessons`（`zh / grammar / sound / tip`）都是纯阅读文本块，**没有结构化词卡一键收词按钮**；学完句子里的生词想复习只能手动选词，精讲看完即散。
3. **精讲缓存脆弱、跨课不复用且只留 300 条**：
   - `LessonStore.maxKept = 300` 超量直接淘汰最旧记录；`LessonBuilder.sourceID` 的哈希键绑死了 `vid + startMs + endMs + english + context.joined`——重切字幕（startMs 变了）或上下文变动，精讲 ID 就变；同一句在不同课里出现也会重复调 LLM 花钱。我们也没有它的「平衡括号+修复」JSON 容错器（`material_studio.py` 靠正则抓 JSON，遇到嵌套数组易截断——v1.8.0 开发期实测踩过解析坑）。
4. **模式与开关较重，快速跟读路径长**：
   - 七步、100LS、自由精听加上控制区里的单句循环、AB 循环、字幕模式、语速、遮罩等开关，新手想「把眼前这句裸听慢速跟几遍」需要同时操作 3 个控件。这正是 OpenKoto 吐槽并解决的「没人愿意为练一句手动点三次」。
5. **内容入口偏视频课、LLM 成本控制与诊断偏弱**：
   - 内容主要来自内置 764 门视频 + URL 导入，缺少「粘贴一段文字 / 导入 SRT、EPUB、TXT / 自带本地音视频文件」直接变成听说课的轻入口。
   - 重生成弹窗可直接整课跑 LLM 精讲/翻译，没有「跳过已缓存后实际待处理 N 句」的防误触提示；LLM 报错只有一行文字，没有可一键复制的脱敏诊断报告（排查本机 Ollama 没启动、远端 401、代理拦截局域网时很费劲）。

---

## 四、产品定位建议与总体闭环

**一句话定位（不跟 OpenKoto 拼泛阅读，守住听说本位）**：
> **「听得懂 → 开得了口 → 记得住」的真实语境听说系统。**
> 用 OpenKoto 的「结构化精讲词卡 + FSRS 记忆科学 + 一键姿势 + 成本闸门」补齐**记忆与沉淀**，用我们已有的 **SOE 语音评分 + 七步/100LS + 电视大屏**拉开与纯阅读工具的代差。

### 目标学习闭环（一张图看懂）
```
兴趣内容（内置课 / 自带视频+SRT / 粘贴文本+TTS）
   ↓
一键跟读姿势（盲听 + 单句循环 + 0.75x，临时揭晓本句）+ SOE 开口评分
   ↓
右侧双页签「精讲 | 对话」：六段式精讲（含结构化 IPA 词卡），跨课 Hash 复用不重复花钱
   ↓ 词卡右上角 ★ 一键收词（自动带出处原句与音频区间）
统一 SRS 复习中心（FSRS-6 三档评分 + 当轮回队 + 保留率显示）
   ↓ 卡片出处点击 → 先弹「出处预览」（原句高亮 + 播原句音频 + 一键跟读这一句）再决定是否回整课
回到课程语境巩固（字幕流自动高亮已收藏生词，全库搜词直达所有例句）
```

### 借鉴映射与三期路线图（先看图，细节见第五节）
（路线概览见对话内嵌图，落地文件与验收指标见下文表格与章节。）

---

## 五、三期产品落地路线（含代码落点与验收标准）

### P0（建议版本 Mac v1.9.0 / 周期 2～3 周）：记忆闭环 + 一键跟读 + 成本与诊断护栏
> 目标：不做大而全改版，集中把「学完记不住、开关点三次、LLM 烧钱和报错黑盒」四件事打穿。全部在 Mac 原生实现，TV 端同步受益缓存后的精讲与字幕。

| 编号 | 功能方案 | 借鉴来源与合规做法 | ShadowingTalk 代码落点与数据迁移 | 验收标准 |
|---|---|---|---|---|
| **P0-1** | **一键跟读姿势**：练习页主按钮区加醒目「一键跟读」胶囊。开启即同时生效：盲听遮罩字幕 + 本句循环 + 0.75x 语速；三条件任一被手动改掉自动退回非激活态；退出时恢复用户之前的语速与字幕开关。盲听遮罩下支持「点句临时揭晓，切句自动重遮」，遮罩状态不持久化。 | 借鉴 `Shadowing.swift` 的「三态合一 + 状态诚实」规则，自行用 Swift 原生编写，UI 沿用 `Theme` | 新增纯逻辑 `ShadowCore/ShadowPose.swift`（`isActive / toggled / revealedSentenceIndex`），接入 `PracticeSession.swift`（复用现有 `abLoopOn`/`loopCurrentSentence`/`speed`/`subMode`）与 `PracticeView.swift` 控制区 | 纯逻辑单测 ≥8 项全过；UI 快照断言「一键进入→手动改语速 1x 自动退出姿势→退出恢复原语速」通过 |
| **P0-2** | **统一 FSRS-6 复习中心**：合并 `ReviewQueue` 与 `PhraseBook` 两套双轨复习为统一卡片模型 `SrsCard`（类型 `word / phrase / sentence`）。三档评分「不认识(1)/模糊(2)/认识(3)」+ 键盘 `1/2/3` +「显示答案」；点不认识隔 3 张、模糊隔 8 张插回当轮队列，直到认识才过；显示每张卡点击后的预计间隔天数与当前保留率 R；**取消「满 4 轮删词」规则**，改为进入稳定长期记忆继续按 R=0.9 排期。 | 借鉴 `FSRS.swift` 的交互流程；FSRS-6 数学公式按公开规范自写 `FSRS6Engine`（21 个默认权重参数公开），配 golden 数值测试，不复制源文件 | 新增 `ShadowCore/FSRS6.swift` 与 `SrsDeck.swift`（`SrsCard` 含 `stability/difficulty/dueDay/reps/lapses/lastReviewDay` + 出处字段 `vid/sec/si/startMs/endMs/sentenceText`）；`Codable` 自定义解码兼容旧 `ReviewItem`/`PhraseEntry`，首次启动按原 stage/rating **seed 初始 S/D** 一次性导入，旧文件保留备份 | 旧数据迁移单测（不丢词条、不重置到期日）、评分单调性（again < hard < good 间隔）单测；当轮回队测试（答错卡 3 张后重现）全过 |
| **P0-3** | **出处预览 + 原句发音回听**：复习卡底部显示来源课程与完整原句（目标词加粗高亮）；点击先弹出**出处预览浮层**（原句 + 中文译文 + 上下文前后各 1 句 + 「播放原句原声」「跟读这一句」按钮），预览层里再点「回到这节课」才离开复习。 | 借鉴 `ReviewSessionView.swift` 的出处预览理念，并发挥我们更强的优势：**直接嵌入原视频音频片段播放与一句跟读**（OpenKoto 只能看文字或跳走） | 复习视图新增 `SrsSourcePreviewView`；调用现有 `player` 播放 `startMs..endMs` 精确片段（复用 `playRange` 逻辑） | UI 断言「点出处不退出复习队列、播完片段不丢当前复习位置」 |
| **P0-4** | **AI 精讲 2.0 与右侧双页签**：练习页右侧顶部改「精讲 \| 对话」双 Tab（沿用我们 Theme 配色原创绘制）。精讲 Schema 增加 `vocabulary: [{word, ipa, meaning, usage, example, exampleZh}]` 与 `difficulty_level`；词汇区用暖色圆角词卡（单词+IPA+喇叭第一行、语境义第二行、星标右上），点星直接加入 SRS 并关联当前句出处。对话 Tab 支持针对当前句/整课自由问答（默认带上下文）。 | 借鉴 `prompts.ts` 六段式结构与双 Tab 组织理念，字段映射到我们原有卡片并向后兼容 | 服务端 `material_studio.py` 的 lessons prompt 与 `Workbench.swift` 的 `LessonCard` 扩展 `vocab: [LessonVocab]`（默认空数组兼容旧 JSON）；`PracticeView` 右侧面板重构为双 Tab | Python 单测覆盖新 prompt JSON 解析与旧字段回退；UI 断言点星后 `SrsDeck` 新增 1 张含出处卡 |
| **P0-5** | **精讲跨课复用与 JSON 容错**：精讲全局缓存键改为 `sha256(规范化原文) + targetLang + compatPromptGroup`（兼容版本白名单），重切字幕、跨课同句直接命中；**解除 300 条硬淘汰**（改为持久化 SQLite/JSON 文件缓存，上限提到 10,000 并只按时间清理非收藏项）。LLM 返回 JSON 改走「围栏提取→平衡括号扫描→字符串内引号/换行修复」流水线。 | 借鉴 `ContentStore+Reuse.swift` 与 `llm-json.ts` 思路，独立原生实现 | `LessonStore` 增加 `byTextHash: [String: [String]]` 二级索引并落盘持久化（不再只留内存 300 条）；服务端 `material_studio.py` 新增 `_extract_and_repair_json()` 替换脆弱正则 | 单测：不同 `vid/startMs` 相同原句命中复用 0 次 LLM 调用；带 markdown 废话+内嵌弯引号+尾逗号的脏 JSON 100% 解析成功 |
| **P0-6** | **成本闸门与一键 AI 诊断报告**：重生成/批量精讲默认范围改为「当前位置起 20 句」（可选 10/20/50/全部），弹窗里实时显示「总需处理 N 句 · 已缓存跳过 M 句 · 本次实际调用 K 次 AI」；字幕改写后提供「查看原版字幕」开关。所有 LLM 报错浮窗加「复制诊断报告」按钮。 | 借鉴 `BatchScopeSheet` 与 `AIDiagnosticsReport` 理念，原生实现 | `RegenerateMaterialView.swift` 增加预估待处理计数接口（服务端 `course_cache_status` 扩展返回未缓存句数）；新增 `AIDiagnosticsReport.swift` 纯函数拼装报告 | **单测断言诊断报告字符串绝不包含测试用 API Key**；覆盖网络不通、401 未带 Key、Ollama 未启动三种场景输出准确字段 |

### P1（建议版本 v2.0 / 周期 1～2 个月）：兴趣内容扩展与阅读式减负
| 编号 | 功能方案 | 落点与说明 |
|---|---|---|
| **P1-1** | **任意材料一键变听说课**：支持三种新入口——① 本地视频/音频文件 + 可选 SRT/VTT（不填字幕则用内嵌 faster-whisper 离线转写并走我们新版对齐分句算法）；② 导入 TXT / Markdown / EPUB 章节；③ 直接粘贴一段英文文本。纯文本材料用 macOS 原生 `AVSpeechSynthesizer`（多音色离线 TTS）逐句合成音频并精确计时，自动组装成「每句有真实音频与词时间」的 `Video/CourseSection` 自定义课，**直接跑通七步、100LS、SOE 评分和整课完整模式**。 | 复用现有「自定义导入课」`importModel` 与 `local_custom_courses` 持久化通道（电视端也能同步学！）；词级时间由 TTS 时长按字符比例或 ASR 对齐得到。 |
| **P1-2** | **三视图字幕流 + 生词原位高亮 + 全库例句搜索**：字幕列表支持「原文 / 双语对照 / 只看译文」切换（键位如 `B`）；已收藏进 SRS 的单词在字幕中自动加暖色下划线/底色，悬停或选中弹出释义小卡；「单词/搜索」页支持全库跨课程搜索包含某词或短语的例句（搜 "look forward to" 一次列出全语料库所有原句+出处+点句即播即练）。 | 全库搜索在服务端 `/api/search?q=` 用预建倒排索引或分词匹配实现（764 门 2 万句内存检索毫秒级），Mac 客户端直接展示。 |
| **P1-3** | **迷你悬浮精练窗 + 自定义 Prompt 功能库**：右下角可拖动悬浮小窗（320×240pt），只保留当前句双语、播放/暂停、录音评分、上一句/下一句；右栏「对话」支持用户保存自定义快捷提问卡（存在 `UserDefaults`/配置文件，可增删改排序，内置「口语替换句」「拆解连读吞音」「改成日常口语」三张卡）。 | 原生 `NSPanel`（`level = .floating`）实现悬浮窗；Prompt 卡配置纯 JSON Codable 存本地。 |

### P2（建议版本 v2.1+ / 季度级）：打卡传播与多端协同
1. **跟读打卡短片 / 卡拉OK双语视频导出（谨慎轻量先行）**：第一阶段先做**「今日跟读战报图 + 最优一句录音分享卡」**（原生绘制图片，零 ffmpeg 体积成本）；第二阶段再做本地 AVFoundation / ffmpeg 把「原视频片段 + 卡拉OK逐词高亮字幕（借鉴 KTV 导出的原文/译文双色分层样式，视觉自研）」合成 MP4 打卡视频。
2. **长课/演讲「结构导览图」**：整课生成章节要点树（每个要点绑定 `startMs` 与原句 ID），点击要点直接跳转该时间点的整课完整模式对应句（思路来自 OpenKoto 带 `timeRange` 的思维导图，但我们落地为更可读的「章节大纲时间轴」而非需要第三方库的思维导图画布）。
3. **Mac ↔ 电视复习联动**：电视端新增「今日 SRS 复习」频道（读取 Mac 服务端同步上来的到期卡片，大屏看原句、开口跟读评分、按遥控器数字键打分回写 SRS）。

---

## 六、不建议照搬的部分（避坑清单）

1. **不做多租户 SaaS 云同步**：OpenKoto 的商业模式押在 Cloudflare 云同步订阅与 MCP 上，且有 License 多租户限制。我们是单机/家庭局域网（Mac + 自家电视）使用，自建重云账号体系投入大、收益小，继续沿用本地文件 + 局域网服务端覆盖库即可。
2. **不做泛 PDF 精读与整本书翻译**：会偏离 ShadowingTalk「开口跟读」的核心定位，且 PDF 解析 Sidecar 引入大体积依赖。P1 做 TXT/EPUB/SRT 轻文本即可。
3. **不用思维导图库硬塞复杂画布**：长课结构用「可点击的时间轴大纲」比自由缩放的导图节点在 Mac 和 TV 上都更清晰，实现成本也低。
4. **Prompt 功能库第一期不开放复杂模板变量**：先允许纯文本自定义提问（自动拼接当前句+译文上下文），避免普通用户被变量语法劝退。

---

## 七、优先级一页速览

| 优先级 | 最该先做的 3 件事 | 为什么 |
|---|---|---|
| 第 1 梯队（立刻做） | **统一 FSRS 复习 + 出处原句回放**、**精讲词卡一键 ★ 收词**、**一键跟读姿势（盲听+循环+0.75x）** | 直接补齐「学完记不住、精讲看完就散、跟读要点三下」三大核心体验断点，且全部纯本地可测、不依赖外部付费服务 |
| 第 2 梯队（同版本顺带） | **精讲跨课 Hash 复用 + JSON 容错修复**、**成本闸门 + 脱敏 AI 诊断报告** | 工程护栏，直接降低 LLM 费用与线上「不知道为什么失败」的沟通成本 |
| 第 3 梯队（下个大版本） | **文本/SRT/本地音视频 + 本机 TTS 生成听说课**、**全库例句搜索 + 生词原位高亮** | 打破内置 764 门课的内容边界，把任意兴趣材料纳入我们的听说引擎 |

---

## 八、v2.0.0 落地状态核对（已发布 `mac-v2.0.0`）

本节为 v2.0.0 实际交付后的对照结论，与上文规划中的少量偏差均已在代码与 README 中说明。

### P0（全部落地）
- **P0-1 一键跟读姿势**：`ShadowCore/ShadowPose.swift` + `PracticeSession` / 菜单栏「学习工具 → 跟读姿势」（`⌘⇧B`）。实现盲听 + 单句循环 + 0.75x 三态合一，手动改任一条件自动退出并保留用户改动，支持临时揭晓本句、切句重遮。与方案的一点差异：循环复用现有单句循环状态（与 `abLoopOn` 联动），退出姿势时恢复进入前的语速与字幕模式。
- **P0-2 统一 FSRS-6 复习中心**：`FSRS6.swift` + `SrsDeck.swift` + `ReviewView` 重构；旧 `ReviewItem` / `PhraseEntry` 一次性迁移并保留备份；三档 `1/2/3` 评分、隔 3/隔 8 当轮插回、满 4 轮不删词；词卡星标与 IPA 字段随精讲 `vocab` 卡片落地。跨端一致性经 Swift ↔ Python 参考向量校验（修正了初版 Swift 漏乘 `easy_bonus` 的偏差）。
- **P0-3 出处预览与原句回放**：复习中心每张卡带「出处预览」，浮层展示原句、译文、前后各 1 句上下文并提供「播放原句原声」「跟读这一句」，不退出复习队列。
- **P0-4 右侧「精讲 | 对话」双 Tab 与词卡星标**：练习页右栏拆为「精讲 / 对话」，词卡含 IPA 与星标一键入 SRS；对话 Tab 走服务端 `/api/ai` `custom` kind（自定义 Prompt 或自由提问，Key 不落客户端日志）。
- **P0-5 跨课 Hash 复用与 JSON 容错**：`LessonStore` 以 `sha256(规范化原文+目标语言)` 为键跨课复用，上限 10,000（淘汰非收藏旧项）；`JSONRepair.swift` 与服务端解析实现围栏剥离、平衡括号与尾逗号修复，并回退兼容 ①②③ 三卡协议。
- **P0-6 成本闸门与脱敏诊断报告**：重生成默认窗口 `window20`（10/20/50/全部可选）并实时显示预计调用句数，覆盖前自动备份最近 6 版快照；`AIDiagnosticsReport.swift` 生成脱敏诊断报告（单测断言绝不包含 API Key）。

### P1（全部落地，细节按原生技术栈微调）
- **P1-1 任意材料转课**：`MaterialImportView` + 服务端 `text_material.py` 支持粘贴文本、TXT/MD/EPUB/SRT/VTT 与本地音视频导入。纯文本 TTS 使用 macOS `say` 命令逐句合成 + 精确帧数拼接（等效于 AVSpeechSynthesizer 的离线原生 TTS，且便于精确取帧对齐词级时间），导入课直接支持七步、100LS 与整课完整模式；纯音频课请求原视频时返回明确 502「纯音频」提示而不卡死。
- **P1-2 生词原位高亮与全库例句搜索**：服务端 `/api/search` 支持全库毫秒级检索（含自定义课 `scope=custom`），客户端 `ExampleSearchView` 支持点句即播即练；已收生词在字幕中以奶油黄底色原位高亮（取代下划线方案，与米白主题更协调），「三视图字幕切换（B）」未作为本轮独立按键落地（现有字幕循环 `G` 与字幕开关 `C` 保持不变）。
- **P1-3 悬浮小窗与 Prompt 库**：`FloatingMiniPlayer`（`NSPanel` 置顶悬浮，含播放/上下句、跟读姿势、循环与倍速）+ `PromptLibraryView`（支持增删改、试跑、`{{sentence}}` 占位符、内置 5 卡防删与恢复默认，存本地 JSON）。

### P2 与本轮新增项
- **思维导图生成**：落地为 `MindMap.swift` + `CourseMapView` **原生 SwiftUI 自绘横向贝塞尔导图**（根节点 → 章节 → 句子要点卡，点击跳原句播放），同时保留「时间轴大纲」切换、AI 精编导图与 Markdown 大纲导出。未采用第三方导图库（符合「不引重依赖」原则，但比纯大纲提供了更直观的导图视图）。
- **KTV 卡拉OK 视频导出**：第一阶段「今日跟读战报分享卡 PNG + 最佳原句试听」已完整落地；第二阶段视频导出本轮以**「跟读留白练习音频包」（m4a + SRT 练习字幕）**替代落地，未引入 ffmpeg 重依赖合成卡拉OK MP4。
- **Mac ↔ 电视复习联动**：公网服务端 `152.136.109.23:8765` 增量补丁上线 `/api/srs`（GET 含墓碑全集 / POST LWW 合并与 removeIds）与 `/api/srs/rate`，保留云端 `v1.4.0` 原有取流与 B 站代理逻辑不动；TV 端复习页新增「Mac 同步」入口（拉取远端牌组、遥控器三档打分回写 `/api/srs/rate`、支持非 TV 内置语料原句播放）。Mac 客户端与云端 `/api/srs` 已联调通过；TV 端 66/66 单测与 APK 签名构建通过，因测试电视当前不在局域网（`192.168.31.149` 不可达）未做实机安装。

### 验证记录（v2.0.0 签名包）
- Mac `swift test`：97/97 PASS；Python 单测：21/21 OK；隔离本机引擎 e2e：9/9 PASS；TV JUnit：66/66 PASS。
- `--selfcheck` PASS；`--mode-audit` 60/60 PASS；`--ui-snapshot` 45 屏 45 唯一哈希 PASS（思维导图已在 `init` 同步初始化首帧文档，截图确认节点与贝塞尔连线完整渲染）。
- 已实装 `/Applications/ShadowingTalk.app`（v2.0.0，CFBundleVersion 20），内嵌 Python 3.12.12 引擎正常拉起，`progress.json` / `phrases.json` / `vocab.json` 安装前后哈希完全一致。

---

## 九、v2.1.0 词典体系迁移整合（来自本机 snapper / KaelTalk）

需求：升级内置词库，并接入 **macOS 系统词典、Google / DeepL、AI 分析、Anki 词库**，补充**词根词缀说明与相似/关联单词**。实现方式是把本机已开发完成的 `snapper`（KaelTalk）词典模块迁移进 ShadowingTalk，而不是另写一套。

### 迁移清单（源文件 → ShadowingTalk 落点）
| snapper 源实现 | 迁移后位置 | 说明 |
|---|---|---|
| `Agent/DictionaryDefinitionFormatter.swift` | `ShadowCore/DictionaryFormatter.swift` | 原样迁移：把 `DCSCopyTextDefinition` 原始文本解析为音标、词性分段、①②③ 义项、领域标签与双语例句（本机实测为牛津英汉双解，含 BrE/AmE 音标） |
| `Agent/WordMorphologyEngine.swift`（1318 行） | `ShadowCore/WordMorphology.swift` | 50+ 希腊拉丁词根族、前后缀规则、保守词干校验与同根关联词；仅把 `VocabularyItem` 解耦为 `SavedGloss`，DCS 调用收口到 `SystemDictionary` |
| `Agent/VocabularyLookup.swift` 的 DCS/NLTagger 逻辑 | `ShadowCore/SystemDictionary.swift` | 系统词典查询缓存、词形还原、词性识别；snapper 的 `IPALexicon`（37 条）与 `miniGlossary`（22 条）合并为 `SupplementalLexicon`，未收录的词不伪造音标释义 |
| `Persistence/KeychainStore.swift` | `ShadowMac/OnlineTranslateService.swift` 内 `DeepLKeyStore` | DeepL Key 仅存 macOS 钥匙串（service `com.fubao.shadow.mac.secrets`），不写日志、不进 AI 提示词 |
| `Features/Conversation/WordLookupCard.swift` 的展示理念 | `ShadowMac/Views/WordCardView.swift` | 沿用 ShadowingTalk 自身 Theme 重写，未搬 snapper 配色 |

### 新增（snapper 没有、本次补齐）
- **统一聚合 `ShadowCore/WordInsight.swift`**：Anki 内置词库（721 词）→ 扩展内置词条（22 条）→ macOS 系统词典中文义项，音标按 Anki → 扩展 IPA → 系统词典顺序取；词根以词根族引擎为主、Anki 词条 `r` 兜底，关联词合并同根族与 Anki `s` 同根/形近词并去重。
- **DeepL / Google 在线翻译**：DeepL 按 Key 是否 `:fx` 结尾自动选择 `api-free` / 付费端点（POST 表单），Google 走免 Key `translate.googleapis.com/translate_a/single`（本机 curl 实测返回正确中文）。请求构建与响应解析为纯函数，单测不联网；在线结果不覆盖本机权威释义，只补充并标注来源。
- **AI 分析增强**：`kind="word"` 的提示词现在附带 `WordInsight.aiContext()`（系统词典义项、词根拆解、词根家族、关联词、在线翻译），要求模型与真实词典保持一致、禁止编造词根；Key 绝不进入上下文。
- **词卡交互**：新增来源徽标、「词根词缀 · 关联单词」区（前/词根/后缀三色 chip + 词根家族 + 可点击关联词，嵌套词卡连续查）、「macOS 系统词典 · 义项与例句」区（多义项去重、领域标签、双语例句、超 3 条展开）；「AI 深度解析 / 在线翻译」固定底部不滚动。
- **设置 → 词典与翻译**：提供方（关闭 / Google / DeepL）与 DeepL Key 保存、清除、状态提示。

### 验证
新增 `WordInsightTests` 14 项（系统词典格式化、词根族、聚合优先级、DeepL/Google 纯函数、在线不覆盖本机释义），全量 `swift test` **111/111 PASS**；`--ui-snapshot` **46 屏 46 唯一哈希 PASS**（新增 `47_word_card_dictionary` 与 3 项 v2.1 断言），`--mode-audit` 60/60、`--selfcheck` PASS。

---

## 十、v2.2.0 多词学习、窗口互斥与 SQLite 存储落地

本轮直接对应四项使用反馈，保持既有 Theme 与 Bundle ID 不变：

1. **连续多词选择 + 单词/短语精准分流**：`ShadowCore/PhraseSelection.swift` 管理锚点、Shift 范围选择、跨句清理与至少两词的收藏门槛；`PhraseSelectionBar` 提供选中区间试听、整体释义、词卡 / AI 解析和短语收藏。单词默认进入 `VocabBook` 与 SRS `.word` 卡，多词表达才进入 `PhraseBook` 与 SRS `.phrase` 卡，旧调用方误把单词传给短语入口也会自动纠正。
2. **主窗 / 悬浮小窗严格互斥**：`FloatingMiniPlayerController` 用 `orderOut` 隐藏主窗而不关闭 App，小窗关闭时恢复原窗口；`applicationShouldHandleReopen` 防止小窗显示期间点 Dock 又弹出大窗。签名包快照含打开与恢复两个方向的可见性断言。
3. **词下释义从「有词没义」升级为清晰对应**：`WordGlossEngine` 合并常用口语精编释义、缩略词、不规则变化与词形还原、Anki / 扩展词库、macOS 系统词典，并按上下文微调；`LiaisonSubtitleView` 在逐词短义之外展示固定搭配 / 意群的整体英汉对应胶囊。`Good morning` 中 `good`、`morning` 分别显示中文，同时整组显示「早上好」。
4. **客户端业务数据统一到 macOS 内置 SQLite3**：`AppDatabase.swift` 直接链接系统 `libsqlite3`，无第三方依赖；数据库为 `~/Library/Application Support/ParrotShadowing/shadowing.sqlite`，启用 WAL、事务与参数绑定，覆盖设置、学习进度、书架、生词、短语、复习队列、FSRS 卡片、精讲、练习记录、Prompt、思维导图和课程缓存。首次迁移先备份旧 JSON 与 `shadow.*` 偏好到 `backups/pre-sqlite-*`，验证写入后才归档旧文件；已有 `srs_deck.json` 的 FSRS 进度原样保留，不重新建卡。

**存储边界**：本次改造针对 Mac 客户端全部业务数据与设置，运行期不再写业务 JSON 或 UserDefaults `shadow.*`；内嵌 Python 引擎自身的服务端进程文件（例如云服增量同步存储）仍沿用原格式，避免破坏 TV/Mac 同步协议与服务端测试。媒体录音、音视频与封面仍按文件存储，数据库只保存其业务元数据 / 缓存数据。

### v2.2.0 验证结论
- 全量 `swift test` **118/118 PASS**；签名包 `--ui-snapshot` **47 屏 47 唯一哈希 PASS**、`--mode-audit` **60/60 PASS**、`--selfcheck` **26/26 PASS**；arm64 + ad-hoc 深度签名校验通过。
- 已实装 `/Applications/ShadowingTalk.app`（2.2.0 / build 23）。真实 `vocab` 3 行、`srs_cards` 3 张单词卡全部迁移，9 个 FSRS 关键字段与学习进度 `done / last / scores` 逐项一致；`PRAGMA integrity_check=ok`。
- 旧应用、手工旧数据与自动迁移备份均保留；详细路径和包哈希见 `mac/docs/test-artifacts/install_migration_v2.2.0.txt`。

---

## 十一、v2.2.1 首页添加链接响应修复

- **问题根因**：`CustomImportModel` 是嵌套在 `AppState` 中的独立 `ObservableObject`。首页按钮虽然已把 `isPresented` 改为 `true`，但根窗口只观察 `AppState`，没有收到嵌套对象的变更通知，因此不触发 `.sheet` 刷新。旧测试先切换学习页，额外刷新掩盖了问题。
- **修复**：在 `AppState` 中通过 Combine 转发 `importModel.objectWillChange`，让首页弹窗、链接输入、导入进度、错误与完成状态都立即驱动 UI 更新；不改变现有 Theme、导入状态机或数据格式。
- **回归护栏**：`20_import_link` 快照改为始终停留首页，仅操作共享导入模型，断言真实 `NSWindow.isSheet` 弹窗出现；同时断言关闭弹窗不会触发后台导入，杜绝依赖页面切换的假阳性。
