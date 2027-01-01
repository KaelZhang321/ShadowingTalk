# ShadowingTalk 视频按句精准截取与字幕对齐优化方案（v2.0 工程落地版）

- **文档状态**：已定稿并全量落地（v2.0）
- **适用架构**：ShadowingTalk Mac 纯 Swift 原生引擎（Apple Silicon / CoreML ANE / AVFoundation，零常驻 Python；仅 YouTube 抓取保留按需 Python 桥接）
- **参考依据**：
  1. 《视频按句精准截取：根因诊断、前沿论文、核心算法与开源方案选型》（2026）
  2. 《生产级视频按句精准截取算法规范与 2.000 s 同步校准夹具》
  3. ShadowingTalk 现有源码逐行诊断
- **落地核心模块**：
  - [AlignmentRefinement.swift](../mac/Sources/ShadowCore/AlignmentRefinement.swift)（新增：VAD Cut & Merge、论文级 Token 修复、游标回映、间隙约束非对称裁剪、波谷 + 过零点吸附、短碎片合并、自适应 PCM VAD）
  - [Models.swift](../mac/Sources/ShadowCore/Models.swift)（`WordItem` 向后兼容新增可选 `e: Int?` 词尾时间戳）
  - [NativeSubtitlePipeline.swift](../mac/Sources/ShadowCore/NativeSubtitlePipeline.swift)（移除固定 `-80/+140 ms` 外扩，接入全套修复/断句护栏/非对称裁剪/短碎片合并）
  - [SentenceBoundaryRefiner.swift](../mac/Sources/ShadowCore/SentenceBoundaryRefiner.swift)（吃入真实 `lastWordEndMs` 与前句约束、增加过零点微吸附、紧贴间隙自适应淡入淡出）
  - [SentenceClipBuilder.swift](../mac/Sources/ShadowMac/SentenceClipBuilder.swift)（传递真实词尾与前句边界、按间隙紧张度施加 4–12 ms 淡化）
  - [NativeASRService.swift](../mac/Sources/ShadowMac/NativeASRService.swift)（统一 16 kHz PCM 解码 + CoreML Silero / 自适应 RMS VAD 预切块 `<= 35 s` + 块内 `repairAlignedTokens` 修复）
  - [LocalVideoManager.swift](../mac/Sources/ShadowMac/LocalVideoManager.swift) & [NativeLocalVideoService.swift](../mac/Sources/ShadowMac/NativeLocalVideoService.swift)（直接提取无压缩 16 kHz PCM WAV 分析轨送 VAD/ASR/精修，彻底消除 AAC 44 ms priming 漂移；支持可选 LLM 词索引语义断句复核）
  - [NativeMaterialImporter.swift](../mac/Sources/ShadowMac/NativeMaterialImporter.swift) & [NativeDrillExporter.swift](../mac/Sources/ShadowMac/NativeDrillExporter.swift)（本地媒体统一 16 kHz PCM 分析轨；练习包导出逐句加微淡化且全程 PCM 拼接、最终单次 AAC 编码）
  - [NativeVideoClipExporter.swift](../mac/Sources/ShadowMac/NativeVideoClipExporter.swift)（新增：原生 AVFoundation 帧级重编码单句视频裁剪器，禁用 `-c copy`，支持连读紧贴处自动短淡化 + 2.000 s 同步校准夹具 + `ForcedAlignerProvider` 扩展协议）
  - [AlignmentRefinementTests.swift](../mac/Tests/ShadowCoreTests/AlignmentRefinementTests.swift)（新增：全算法单测 + 2.000 s 合成音画同步夹具自动化验收）

---

## 1. 现状根因诊断（论文结论 × ShadowingTalk 源码对照）

| # | 症状 | 优化前代码病灶 | 对应文献根因 | 本次落地根治手段 |
|---|---|---|---|---|
| **1** | **快语速/无停顿处句尾吞入下句开头 1–2 字，下句首字被吃** | `NativeSubtitlePipeline.swift:637-638` 硬编码 `startMs - 80`、`endMs + 140`，随后 `assembleVideo:470` 用 `max(prevEnd, item.startMs)` 强推下句起点 | 固定 padding 溢出 | **完全移除固定外扩**；改为严格受 `0.5 * gap` 约束的非对称裁剪 + 10 ms/2 ms RMS 波谷 + 过零点微吸附 |
| **2** | **全片稳定存在 44–90 ms 偏移（导出拼接累积更大）** | `LocalVideoManager.swift` 先转 AAC `.m4a`（~2,112 priming samples ≈ 44 ms）再送 ASR，与原视频时间轴错位 | AAC priming / 编解码延迟 | 从源视频直接解码 **16 kHz 单声道 `pcm_s16le` WAV 分析轨**，VAD/ASR/精修共用同一无损采样域；练习包全程 PCM 拼接单次编码 |
| **3** | **长视频静音/背景音处偶发 0.5–1 s 长尾偏移或幻觉短词** | `NativeASRService.swift` 直接整段送 Parakeet 或 24 s 机械硬切送 macOS Speech，无 VAD 预切、无 `< 50 ms` 静音幻觉过滤、无零时长碰撞修复 | 缺少 VAD Cut & Merge + 静音幻觉短词 + Issue #197 碰撞 | 落地 **VAD Cut & Merge（<= 35 s，超长连续语音按末尾 5 s 最低 RMS 谷安全拆分）** + **`repairAlignedTokens` 五步修复** |
| **4** | **播放精剪器末词边界靠字符数估算、硬切偶有咔哒声** | `SentenceBoundaryRefiner.swift:109-111` 用 `count * 62 + 70` 粗估末词结束、未做过零点吸附、紧贴连读未延长淡化 | 缺少真实词尾约束与过零点切点 | `WordItem` 新增兼容字段 `e: Int?` 保留真实词尾；精修器优先读真实 `lastWordEndMs`，谷底 ±5 ms 过零点微吸附，连读紧贴处自动 12 ms 淡化 |
| **5** | **口语连读/换气导致标点把下句起句词粘到上句，或产生碎片短句** | 仅靠 ASR 原始标点切句，缺少起句词护栏、短碎片合并与语义断句复核 | 标点断句误差 + 碎片短句 | 增加 **>= 550 ms 停顿 + 高频起句词护栏**、**`mergeShortSentenceClips`（< 0.6 s 且 gap <= 0.35 s 智能并入更近邻句）**、以及**可选 LLM 词索引语义断句复核（零时间轴伪造）** |

---

## 2. 总体架构（五段解耦 · 100% 纯原生免常驻 Python）

```mermaid
flowchart LR
    V["源视频 / 音频\n(.mp4 / .mov / .m4v / .m4a)"] --> W["1. 统一 16kHz PCM WAV 分析轨\n(无压缩单声道 pcm_s16le\n彻底消除 AAC 44ms priming)"]
    W --> VAD["2. VAD Cut & Merge (<=35s)\n优先 FluidAudio CoreML Silero VAD\n无本地模型时自动回退原生自适应 RMS VAD\n超长连续语音按末尾 5s 能量谷安全拆分"]
    VAD --> ASR["3. 逐块转写与五步 Token 修复\nParakeet CoreML ANE / macOS Speech\n偏差扣除 -> 越界钳制 -> <50ms静音幻觉过滤\n-> 单调性修复 -> 零时长碰撞修复"]
    ASR --> SEG["4. 句界切分与短碎片合并\n中英文标点 + 550ms起句词护栏\n+ 可选 LLM 词索引复核 + 游标回映\n+ <0.6s 碎片按近邻间隙合并"]
    SEG --> CUT["5. 间隙约束非对称裁剪 + 波形精修\n合法窗口严格 <= 0.5*gap\n10ms/2ms RMS 波谷 + 过零点吸附\n紧贴连读(<40ms)自动 12ms 淡化"]
    CUT --> OUT["6. 播放与帧级导出\n单句物理精剪 WAV 播放\nAVFoundation 帧级重编码裁剪(禁用 -c copy)\n练习包全程 PCM 拼接单次 AAC 编码"]
```

---

## 3. 核心算法详细规范（全部已在 `ShadowCore` / `ShadowMac` 落地）

### 3.1 VAD Cut & Merge（`AlignmentRefinement.packVadSegments`）
1. **双引擎无缝离线 VAD**：
   - 若本机存在 `FluidAudio` Silero VAD CoreML 模型，自动加载 `VadManager`（MIT，完全可商用）提取语音区间；
   - 若本机未预置 Silero 模型，**绝不触发后台下载阻塞**，自动运行纯 Swift **自适应底噪 RMS + 滞回双阈值 VAD**（10 ms 帧移，最小语音 250 ms，最小静音 200 ms），零外部依赖、毫秒级完成。
2. **WhisperX 风格打包与能量谷安全拆分**：
   - 相邻语音段间距 `<= 2.0 s` 且合并后总长 `<= 35 s` 时合并为同一推理块；
   - 若单段连续语音自身超过 `35 s`，在 `[pos + maxChunk - 5s, pos + maxChunk]` 窗口内按 **20 ms 窗 / 5 ms 步长**寻找最低 RMS 能量谷拆分，避免把单词拦腰截断；
   - 在**绝不越过邻块中点**的前提下为每块外扩 `<= 80 ms` 余量，记录精确 `chunkOffsetMs`（0 采样点误差）。

### 3.2 论文级五步时间戳修复（`AlignmentRefinement.repairAlignedTokens`）
按顺序对每个识别块执行：
1. **系统性偏差全局扣除**：`bias = 预测时间 - 真实时间`（偏晚为正，可通过 `AppSettings` `shadow.asrBiasOffsetMs` 校准）；
2. **越界钳制**：严格钳制到 `[0, chunkDurMs]`（修复强制对齐器常见越界 Bug）；
3. **CrisperWhisper `< 50 ms` 静音确认幻觉过滤**：仅当 `0 < durMs < 50` **且**该区间实测波形 RMS 低于静音阈值（默认 `0.005`）时才剔除；真实短促发声词（`a / I / to / in`）及自然填充词（`uh / um / oh / well`）一律保留，防止邻词时间轴拉偏；
4. **单调性与重叠修复**：若 `tokens[i].startMs < tokens[i-1].endMs`，取中点 `mid` 切分，确保全局严格单调不交叠；
5. **零时长碰撞修复（`endMs <= startMs`）**：优先向两侧空闲间隙扩展至 `minWordDurMs = 40 ms`；若两侧无空隙，则从相邻时长 `> 40 ms` 的词最多借用 `35%` 时长，最后二次执行全局钳制与单调性守卫。

### 3.3 归一化字符游标回映与断句护栏
- **`mapSentencesToTokens`**：保留 Unicode 字母（含 CJK）、数字与撇号，将带标点句子精确回映至去标点词元序列；块尾若因格式化差异残留未消费 token，自动挂载到末句防丢声。
- **`splitSentencesZhEn`**：同时支持中英文句末标点、连续标点、小数点保护（`3.14`）及常见缩写保护（`Dr. / Mr. / U.S.`）。
- **起句词 + 长停顿护栏**：当词间停顿 `>= 550 ms` 且后词为高频口语起句词（`so / but / now / well / actually / because / however / basically / honestly / anyway / mean / think / know`）时，在停顿处安全断句。
- **可选 LLM 词索引语义复核**：若配置了本机 Ollama 或云端 LLM 且导入无外挂 SRT 的视频，仅要求 LLM 返回断句词索引区间 `[[startIdx, endIdx]]`，100% 沿用 ASR 真实词时间戳，**绝不让 LLM 编造毫秒数**。

### 3.4 间隙约束非对称裁剪 + 过零点微吸附 + 短碎片合并
1. **数学杜绝吞字（`buildAsymmetricClips` & `snapToEnergyValleyAndZeroCrossing`）**：
   - 计算真实词间间隙：`gapPrev = max(0, rawStart - prevRawEnd)`，`gapNext = max(0, nextRawStart - rawEnd)`；
   - 合法静音搜索窗口严格限定在邻句间隙中点以内：
     - 句首搜索窗口：`[rawStart - 0.5 * gapPrev, rawStart]`，目标缓冲 `allowBefore = min(80 ms, 0.5 * gapPrev)`；
     - 句尾搜索窗口：`[rawEnd, rawEnd + 0.5 * gapNext]`，目标缓冲 `allowAfter = min(100 ms, 0.5 * gapNext)`；
   - 在合法搜索窗口内以 **10 ms 窗 / 2 ms 步长**计算滑动 RMS，筛出能量 `<= max(minE * 1.5, minE + 1e-4)` 的谷底候选集合，挑选最接近目标缓冲的帧，再在该帧 `±5 ms` 范围内吸附至**最近波形过零点（Zero-Crossing）**。
2. **短碎片智能合并（`mergeShortSentenceClips`）**：
   - 对 `rawDur < 600 ms` 的孤立短碎片（如 `"Yeah."`、`"Right."`），仅当距离更近邻句的 `gap <= 350 ms` 且合并后总长 `<= 12.0 s` 时合并，并保持真实 `gapPrev / gapNext`；真实长停顿后的独立感叹句保持独立。
3. **紧贴连读防爆音淡化**：
   - 当 `gapPrev < 40 ms` 或 `gapNext < 40 ms` 时，自动在紧贴边施加 **12 ms** 微淡入/淡出（普通静音谷边施加 **4 ms** 淡化），杜绝硬切咔哒声。

### 3.5 帧级精准视频裁剪与扩展接口（`NativeVideoClipExporter` & `ForcedAlignerProvider`）
- **帧级重编码裁剪（禁用 `-c copy`）**：采用原生 `AVAssetReader` + `AVAssetWriter` 对视频轨（H.264）与音频轨（16-bit PCM 解码 → 紧贴边自动微淡化 → 单次 AAC 192 kbps 编码）逐帧重编码，彻底规避 GOP 关键帧 2–10 s 漂移与多段拼接累积 priming 漂移。
- **可选强对齐器插件协议（`ForcedAlignerProvider`）**：预留 `Qwen3-ForcedAligner-0.6B`（Apache 2.0，支持中/英/日/韩等 11 语种）标准接入点，供后续外挂偏移 SRT 毫秒级重校准与强中英混说精校使用。
- **商用合规红线**：严禁引入 `CrisperWhisper 2.0` 权重、`Whisper-Scicom`（CC BY-NC 4.0）、`TEN VAD`（受限附加条款）及 `MMS-300M`（CC-BY-NC 4.0）；全栈严格保持 MIT / Apache 2.0 / Apple 原生框架。

---

## 4. 验收标准与自动化校准夹具

1. **2.000 s 合成音画同步校准夹具（自动化 `XCTest` + `NativeVideoClipExporter.runSyncCalibration`）**：
   - 程序合成 4.0 s 基准测试轨：`[0.000, 2.000) s` 静音 + `[2.000, 2.050) s` 1 kHz 嘟声（含白帧时间点）+ `[2.050, 4.000) s` 静音；
   - 分别校验：
     - PCM WAV → `snapToEnergyValleyAndZeroCrossing` / `SentenceBoundaryRefiner` 端到端起止误差 $|\Delta t| \le 15\text{ ms}$；
     - `NativeVideoClipExporter` 帧级重编码在 `2.000 s` 处切入后反测嘟声落点残余偏移 $|\Delta t| \le 15\text{ ms}$。
2. **全链路算法回归单测（`AlignmentRefinementTests` + `NativeSubtitlePipelineTests` + `SentenceBoundaryTests`）**：
   - 覆盖偏差补偿、越界钳制、`< 50 ms` 静音幻觉过滤 vs 真实短词保留、重叠中点切分、零时长碰撞（空隙扩展 + 35% 邻词借用）、超长连续语音能量谷拆分、中英游标回映、短碎片条件合并、紧贴句 `gap = 0 / 20 ms` 绝对不吞字。
3. **上线验收硬指标**：

| 指标 | 优化前现状 | 落地目标 |
|---|---|---|
| 端到端系统性固定偏移 $\|\Delta t\|$ | ~44–90 ms（AAC priming） | **$\le 15\text{ ms}$**（合成夹具实测校验） |
| 句尾吞入下句开头词占比 | 快语速处频发 | **数学保证 0 越界（$\le 0.5 \times \text{gap}$）** |
| `< 50 ms` 静音区幻觉短词 | 偶发残留 | **静音 RMS 确认后 100% 剔除** |
| 偶发 $\ge 1\text{ s}$ 长视频滑窗错位 | 24 s 机械硬切偶发 | **VAD Cut & Merge 彻底消除** |
