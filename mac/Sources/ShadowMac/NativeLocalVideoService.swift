import Foundation
import ShadowCore

/// 纯 Swift 原生本地视频一站式生成与后台全量补齐引擎（完全替代 Python `server/local_video.py`）。
actor NativeLocalVideoService {
    static let shared = NativeLocalVideoService()

    struct EnrichCtrl {
        var paused: Bool = false
        var cancelled: Bool = false
        var prioritySection: Int = 0
        var rangeStartSection: Int = 0
        var rangeEndSection: Int = 0
        var running: Bool = false
        var currentSection: Int = 0
    }

    private var ctrls: [String: EnrichCtrl] = [:]

    /// 阶段 2 & 3：外挂字幕 / 原生 Parakeet ANE ASR → 装配课程 → 第 1 节中文与语法精讲解锁 → 启动阶段 4 后台全量补齐。
    func importStagedVideo(vid: String, title: String, staged: StagedLocalVideo,
                           inspection: LocalVideoInspection, subtitleText: String,
                           autoEnrich: Bool,
                           onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        let fm = FileManager.default
        let coversDir = await NativeCorpusStore.shared.coversDir
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        try fm.createDirectory(at: coversDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        // 1) 封面与主时钟音轨归档到 NativeCorpusStore
        if !staged.coverPath.isEmpty && fm.fileExists(atPath: staged.coverPath) {
            let dst = coversDir.appendingPathComponent("\(vid).jpg")
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try fm.copyItem(atPath: staged.coverPath, toPath: dst.path)
        }
        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")
        if fm.fileExists(atPath: destM4a.path) { try? fm.removeItem(at: destM4a) }
        try fm.copyItem(atPath: staged.audioPath, toPath: destM4a.path)

        // 2) 阶段 2：字幕与词级时间轴（优先采用无压缩 16 kHz PCM 分析轨，彻底避免 AAC 44ms priming 漂移）
        var builtVideo: Video?
        let trimmedSRT = subtitleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSRT.isEmpty {
            onProgress(0.35, "阶段 2/4 · 解析外挂字幕与时间轴", "正在对齐外挂 SRT/VTT 字幕与词级时间轴…")
            let cues = NativeSubtitlePipeline.parseSRT(trimmedSRT)
            guard !cues.isEmpty else {
                throw APIError.http(400, "外挂字幕未解析出有效时间轴，请检查 SRT/VTT 格式")
            }
            builtVideo = NativeSubtitlePipeline.assembleVideo(
                vid: vid, title: title, channel: "本地视频",
                timedSentences: cues, captionsKind: "本地视频 + 外挂字幕",
                audioSource: "local", durationSecOverride: inspection.durationSec
            )
        } else {
            onProgress(0.30, "阶段 2/4 · 原生离线语音识别（VAD + 16k PCM）", "未附带外挂字幕，正在使用无压缩 16 kHz 分析轨与 VAD 分块生成精准词级时间轴…")
            let asrInputURL: URL = {
                if !staged.analysisWavPath.isEmpty && fm.fileExists(atPath: staged.analysisWavPath) {
                    return URL(fileURLWithPath: staged.analysisWavPath)
                }
                if !staged.videoPath.isEmpty && fm.fileExists(atPath: staged.videoPath) {
                    return URL(fileURLWithPath: staged.videoPath)
                }
                return destM4a
            }()
            let trackOverride: Int32? = staged.audioTrackID > 0 ? staged.audioTrackID : nil
            let asrRes = try await NativeASRService.shared.transcribeWithAnalysis(audioURL: asrInputURL, audioTrackID: trackOverride) { p, msg in
                onProgress(p, "阶段 2/4 · 原生离线语音识别", msg)
            }
            // 可选 LLM 语义断句复核（仅返回词索引区间，100% 沿用 ASR 真实词时间戳，绝不伪造时间轴）
            var llmBreaks: [(startIdx: Int, endIdx: Int)]? = nil
            if autoEnrich, asrRes.tokens.count >= 12, asrRes.tokens.count <= 900 {
                if let reviewCfg = await NativeLLMService.shared.resolveAutoLLM(forZh: false) {
                    onProgress(0.61, "阶段 2/4 · 语义断句复核", "正在复核口语断句边界（保留 100% 真实声学词时间轴）…")
                    llmBreaks = await NativeLLMService.shared.reviewSentenceBreaks(tokens: asrRes.tokens, cfg: reviewCfg)
                }
            }
            onProgress(0.63, "阶段 2/4 · 间隙约束非对称精修与装配", "正在执行波谷/过零点吸附、连读防吞字精修与小节装配…")
            builtVideo = NativeSubtitlePipeline.assembleFromWordTokens(
                vid: vid, title: title, channel: "本地视频",
                tokens: asrRes.tokens, captionsKind: "本地视频 · \(asrRes.engineLabel)",
                audioSource: "local", durationSecOverride: inspection.durationSec,
                samples: asrRes.samples16k, sampleRate: asrRes.sampleRate,
                biasOffsetMs: 0, llmBreakRanges: llmBreaks
            )
        }
        // 清理临时 staging 目录里的 16k 分析 WAV（释放磁盘空间）
        if !staged.analysisWavPath.isEmpty {
            try? fm.removeItem(atPath: staged.analysisWavPath)
        }

        guard var v = builtVideo else {
            throw APIError.http(422, "未能从该视频生成有效英文句子，请确认包含清晰英文语音或附带 SRT 字幕")
        }

        // 绑定本地视频完整元数据（含完整文件 MD5 供云端同视频匹配）
        v.sourceType = "local_video"
        v.audioSource = "local"
        v.audioPlayable = true
        v.noOriginalVideo = false
        v.localVideoPath = staged.videoPath
        v.videoMime = LocalVideoPolicy.mimeType(forExtension: inspection.fileExtension)
        v.videoCodec = inspection.codec
        v.videoWidth = inspection.width
        v.videoHeight = inspection.height
        v.fileSizeBytes = staged.fileSizeBytes
        v.mediaHash = inspection.mediaHash
        v.videoMd5 = inspection.videoMd5
        v.audioTrackID = Int(staged.audioTrackID)
        v.captionVersion = 2
        if let cp = await NativeCorpusStore.shared.coverFilePath(for: vid) {
            v.thumbnail = URL(fileURLWithPath: cp).absoluteString
        }

        // 先落盘课程，防止后续 AI 阶段异常丢失字幕
        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path)

        // 3) 阶段 3：首波必达内容（第 1 小节中文 + 第 1 小节逐句语法精讲卡）
        let llmChat = autoEnrich ? await NativeLLMService.shared.resolveAutoLLM(forZh: false) : nil
        let llmZh = autoEnrich ? await NativeLLMService.shared.resolveAutoLLM(forZh: true) : nil
        var lessons: [AILessonCard] = []

        if autoEnrich, (llmChat != nil || llmZh != nil), !v.sections.isEmpty {
            let firstSents = v.sections[0].sentences
            onProgress(0.68, "阶段 3/4 · 生成第 1 节中文字幕", "正在翻译第 1 小节中文字幕（共 \(firstSents.count) 句）…")
            if let zhCfg = llmZh ?? llmChat {
                let (translated, _) = await NativeLLMService.shared.translateBatch(texts: firstSents.map(\.text), cfg: zhCfg)
                for (idx, zh) in translated.enumerated() where !zh.isEmpty && idx < v.sections[0].sentences.count {
                    v.sections[0].sentences[idx].zh = zh
                }
            }

            onProgress(0.78, "阶段 3/4 · 生成第 1 节语法与发音精讲", "正在生成第 1 小节逐句语法拆解与发音精讲卡（\(firstSents.count) 句）…")
            if let chatCfg = llmChat ?? llmZh {
                let res = await NativeLLMService.shared.generateLessonCards(
                    for: v.sections[0].sentences, cfg: chatCfg, existing: []
                ) { done, tot, mdl, cards in
                    let frac = Double(done) / Double(max(1, tot))
                    onProgress(0.78 + 0.18 * frac, "阶段 3/4 · 生成第 1 节语法精讲", "语法精讲生成中（\(mdl)）：\(done)/\(tot) 句")
                    await NativeCorpusStore.shared.setAILessons(cards, for: vid)
                }
                lessons = res.cards
                // 用精讲卡的译文回填任何缺失的中文
                let zhByStart = Dictionary(uniqueKeysWithValues: lessons.map { ($0.startMs, $0.zh) })
                for j in v.sections[0].sentences.indices where v.sections[0].sentences[j].zh.isEmpty {
                    if let hit = zhByStart[v.sections[0].sentences[j].startMs], !hit.isEmpty {
                        v.sections[0].sentences[j].zh = hit
                    }
                }
            }

            await NativeCorpusStore.shared.setAILessons(lessons, for: vid)
            let counts = computeCounts(v, lessons: lessons)
            let initRange = LocalVideoPolicy.defaultInitialEnrichmentRange(totalSections: v.sections.count)
            if counts.total > 0 && counts.zhDone >= counts.total && counts.lessonsDone >= counts.total {
                v.enrichmentStatus = makeStatus(counts: counts, state: "ready_full", currentSection: 0)
            } else {
                v.enrichmentStatus = makeStatus(
                    counts: counts, state: "enriching",
                    currentSection: v.sections.count > 1 ? 2 : 1,
                    rangeStartSection: initRange.start, rangeEndSection: initRange.end
                )
            }
        } else if !autoEnrich {
            let counts = computeCounts(v, lessons: [])
            v.enrichmentStatus = makeStatus(counts: counts, state: "paused", currentSection: 0)
        } else {
            let counts = computeCounts(v, lessons: [])
            v.enrichmentStatus = makeStatus(counts: counts, state: "needs_ai", currentSection: 0,
                                            lastError: "未检测到本机 Ollama 或云端大模型配置，已先解锁字幕与原视频跟读")
        }

        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path, aiLessons: lessons)
        let initRangeLabel: String = {
            if let st = v.enrichmentStatus, st.hasActiveRange {
                return "第 1 节已就绪可立即学习（共 \(v.totalSentences) 句），后台将先自动补齐第 \(st.rangeStartSection)-\(st.rangeEndSection) 节，后续可在「课程设置」按每 20 节分段补齐…"
            }
            return "第 1 节已就绪可立即学习（共 \(v.totalSentences) 句），其余小节正在后台自动补齐…"
        }()
        onProgress(1.0, "已就绪，开始学习", v.enrichmentStatus?.state == "ready_full"
                   ? "导入完成：共 \(v.totalSentences) 句，中文字幕与全课语法精讲已全部就绪！"
                   : initRangeLabel)

        if v.enrichmentStatus?.state == "enriching" {
            let rS = v.enrichmentStatus?.rangeStartSection ?? 0
            let rE = v.enrichmentStatus?.rangeEndSection ?? 0
            enqueueEnrichment(vid: vid, startSection: rS, endSection: rE)
        } else if v.enrichmentStatus?.state == "ready_full" {
            Task.detached(priority: .utility) {
                await VideoCloudSyncService.shared.autoPushIfEnabled(vid: vid)
            }
        }
        return v
    }

    /// 从服务器按 MD5 拉取已有课程讲解：直接复用服务器字幕/中文/逐句精讲卡/思维导图，绑定本机视频与音轨秒级就绪。
    func importPulledFromServer(vid: String, title: String, staged: StagedLocalVideo,
                                inspection: LocalVideoInspection, bundle: RemoteVideoSyncBundle,
                                onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        let fm = FileManager.default
        let coversDir = await NativeCorpusStore.shared.coversDir
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        try fm.createDirectory(at: coversDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        onProgress(0.65, "阶段 2/2 · 绑定本机音视频与云端精讲", "正在归档封面、音轨与服务器拉取的课程数据…")
        if !staged.coverPath.isEmpty && fm.fileExists(atPath: staged.coverPath) {
            let dst = coversDir.appendingPathComponent("\(vid).jpg")
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try fm.copyItem(atPath: staged.coverPath, toPath: dst.path)
        }
        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")
        if fm.fileExists(atPath: destM4a.path) { try? fm.removeItem(at: destM4a) }
        var usedRemoteAudio = false
        if bundle.hasAudio {
            onProgress(0.75, "阶段 2/2 · 拉取云端跟读音频", "正在从服务器拉取已提取的单音轨跟读音频（\(LocalVideoPolicy.formatByteSize(bundle.audioSizeBytes))）…")
            usedRemoteAudio = await VideoCloudSyncService.shared.downloadRemoteAudio(md5: bundle.md5, to: destM4a)
        }
        if !usedRemoteAudio {
            try fm.copyItem(atPath: staged.audioPath, toPath: destM4a.path)
        }

        var v = bundle.video
        v.id = vid
        v.videoId = vid
        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? v.title : title.trimmingCharacters(in: .whitespacesAndNewlines)
        v.title = finalTitle
        v.titleFull = finalTitle
        v.sourceType = "local_video"
        v.audioSource = "local"
        v.audioPlayable = true
        v.noOriginalVideo = false
        v.localVideoPath = staged.videoPath
        v.videoMime = LocalVideoPolicy.mimeType(forExtension: inspection.fileExtension)
        v.videoCodec = inspection.codec
        v.videoWidth = inspection.width
        v.videoHeight = inspection.height
        v.fileSizeBytes = staged.fileSizeBytes
        v.mediaHash = inspection.mediaHash
        v.videoMd5 = inspection.videoMd5
        if staged.audioTrackID > 0 {
            v.audioTrackID = Int(staged.audioTrackID)
        }
        if v.captionsKind.isEmpty || !v.captionsKind.contains("云端") {
            v.captionsKind = "本地视频 · 云端 MD5 同步"
        }
        if let cp = await NativeCorpusStore.shared.coverFilePath(for: vid) {
            v.thumbnail = URL(fileURLWithPath: cp).absoluteString
        }
        // 更新小节 ID 前缀为当前课程 vid
        v.sections = v.sections.enumerated().map { idx, sec in
            var s = sec
            s.id = String(format: "%@-%02d", vid, sec.n > 0 ? sec.n : (idx + 1))
            return s
        }

        let lessons = bundle.aiLessons
        let counts = computeCounts(v, lessons: lessons)
        let isComplete = counts.total > 0 && counts.zhDone >= counts.total && counts.lessonsDone >= counts.total
        v.enrichmentStatus = makeStatus(
            counts: counts,
            state: isComplete ? "ready_full" : "paused",
            currentSection: 0,
            running: false
        )
        v.cloudSyncStatus = CloudSyncStatus(
            state: "synced",
            stageMessage: "已从服务器按 MD5 拉取并同步（不上传原视频）",
            lastSyncedAt: bundle.updatedAt > 0 ? bundle.updatedAt : Int(Date().timeIntervalSince1970),
            syncedSentences: counts.total,
            syncedZhDone: counts.zhDone,
            syncedLessonsDone: counts.lessonsDone,
            hasAudio: bundle.hasAudio,
            audioSizeBytes: bundle.audioSizeBytes,
            hasMindMap: bundle.mindMap != nil,
            lastError: "",
            serverBase: VideoCloudSyncService.resolveSyncServerBase()
        )

        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path, aiLessons: lessons)
        if var mm = bundle.mindMap {
            mm.videoId = vid
            if let data = try? JSONEncoder().encode(mm) {
                let safe = vid.replacingOccurrences(of: "/", with: "_")
                AppDatabase.shared.saveMindMapData(vid: safe, data: data)
            }
        }
        onProgress(1.0, "已就绪，开始学习", "已从服务器拉取 \(v.totalSentences) 句字幕与 \(lessons.count) 张语法精讲卡，直接开练！")
        return v
    }

    // MARK: - 阶段 4：后台全量补齐队列

    private nonisolated func computeCounts(_ v: Video, lessons: [AILessonCard]) -> (total: Int, zhDone: Int, lessonsDone: Int) {
        let flat = v.sections.flatMap(\.sentences)
        let zhDone = flat.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let readyStarts = Set(lessons.filter {
            !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.startMs))
        let lessonsDone = flat.filter { readyStarts.contains($0.startMs) }.count
        return (flat.count, zhDone, lessonsDone)
    }

    private nonisolated func makeStatus(counts: (total: Int, zhDone: Int, lessonsDone: Int),
                                        state: String, currentSection: Int,
                                        rangeStartSection: Int = 0, rangeEndSection: Int = 0,
                                        running: Bool = false, lastError: String = "") -> EnrichmentStatus {
        EnrichmentStatus(
            state: state,
            zhDone: counts.zhDone,
            zhTotal: counts.total,
            lessonsDone: counts.lessonsDone,
            lessonsTotal: counts.total,
            mindMapReady: true,
            currentSection: currentSection,
            rangeStartSection: rangeStartSection,
            rangeEndSection: rangeEndSection,
            lastError: lastError,
            running: running,
            updatedAt: Int(Date().timeIntervalSince1970)
        )
    }

    func statuses(videoId: String? = nil) async -> [String: EnrichmentStatus] {
        let targets: [String]
        if let vid = videoId, !vid.isEmpty {
            targets = [vid]
        } else {
            targets = await NativeCorpusStore.shared.customVideoIds()
        }
        var out: [String: EnrichmentStatus] = [:]
        for vid in targets {
            guard let v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false),
                  (v.isLocalVideo || v.enrichmentStatus != nil) else { continue }
            let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
            let counts = computeCounts(v, lessons: lessons)
            let ctrl = ctrls[vid]
            let stName = v.enrichmentStatus?.state ?? (counts.total > 0 && counts.zhDone >= counts.total && counts.lessonsDone >= counts.total ? "ready_full" : "paused")
            let rS = (ctrl?.running == true && (ctrl?.rangeStartSection ?? 0) > 0) ? (ctrl?.rangeStartSection ?? 0) : (v.enrichmentStatus?.rangeStartSection ?? 0)
            let rE = (ctrl?.running == true && (ctrl?.rangeEndSection ?? 0) > 0) ? (ctrl?.rangeEndSection ?? 0) : (v.enrichmentStatus?.rangeEndSection ?? 0)
            out[vid] = makeStatus(
                counts: counts,
                state: stName,
                currentSection: (ctrl?.currentSection ?? 0) > 0 ? (ctrl?.currentSection ?? 0) : (v.enrichmentStatus?.currentSection ?? 0),
                rangeStartSection: rS,
                rangeEndSection: rE,
                running: ctrl?.running ?? false,
                lastError: v.enrichmentStatus?.lastError ?? ""
            )
        }
        return out
    }

    func enqueueEnrichment(vid: String, prioritySection: Int = 0, startSection: Int = 0, endSection: Int = 0) {
        var ctrl = ctrls[vid] ?? EnrichCtrl()
        ctrl.paused = false
        ctrl.cancelled = false
        if prioritySection > 0 { ctrl.prioritySection = prioritySection }
        ctrl.rangeStartSection = max(0, startSection)
        ctrl.rangeEndSection = max(0, endSection)
        if ctrl.running {
            ctrls[vid] = ctrl
            return
        }
        ctrl.running = true
        ctrls[vid] = ctrl
        Task.detached(priority: .utility) { [weak self] in
            await self?.runBackgroundEnrichment(vid: vid)
        }
    }

    func cancelForDeletion(vid: String) {
        var ctrl = ctrls[vid] ?? EnrichCtrl()
        ctrl.paused = true
        ctrl.cancelled = true
        ctrls[vid] = ctrl
    }

    func control(vid: String, action: String, sectionN: Int = 0, startSection: Int = 0, endSection: Int = 0) async throws -> EnrichmentStatus {
        guard var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else {
            throw APIError.http(404, "课程不存在：\(vid)")
        }
        let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
        let counts = computeCounts(v, lessons: lessons)
        switch action.lowercased() {
        case "pause":
            var ctrl = ctrls[vid] ?? EnrichCtrl()
            ctrl.paused = true
            ctrls[vid] = ctrl
            let rS = ctrl.rangeStartSection > 0 ? ctrl.rangeStartSection : (v.enrichmentStatus?.rangeStartSection ?? 0)
            let rE = ctrl.rangeEndSection > 0 ? ctrl.rangeEndSection : (v.enrichmentStatus?.rangeEndSection ?? 0)
            let st = makeStatus(counts: counts, state: "paused", currentSection: 0, rangeStartSection: rS, rangeEndSection: rE, running: false)
            v.enrichmentStatus = st
            await NativeCorpusStore.shared.updateVideo(v)
            return st
        case "enrich_range":
            let maxSec = max(1, v.sections.map(\.n).max() ?? v.sections.count)
            let rS = max(1, min(maxSec, startSection > 0 ? startSection : 1))
            let rE = max(rS, min(maxSec, endSection >= rS ? endSection : min(maxSec, rS + LocalVideoPolicy.defaultEnrichmentBatchSize - 1)))
            let st = makeStatus(counts: counts, state: "enriching", currentSection: rS, rangeStartSection: rS, rangeEndSection: rE, running: true)
            v.enrichmentStatus = st
            await NativeCorpusStore.shared.updateVideo(v)
            enqueueEnrichment(vid: vid, prioritySection: rS, startSection: rS, endSection: rE)
            return st
        case "enrich_all":
            let st = makeStatus(counts: counts, state: "enriching", currentSection: sectionN, rangeStartSection: 0, rangeEndSection: 0, running: true)
            v.enrichmentStatus = st
            await NativeCorpusStore.shared.updateVideo(v)
            enqueueEnrichment(vid: vid, prioritySection: sectionN, startSection: 0, endSection: 0)
            return st
        case "resume", "retry":
            let prevS = startSection > 0 ? startSection : (v.enrichmentStatus?.rangeStartSection ?? 0)
            let prevE = endSection > 0 ? endSection : (v.enrichmentStatus?.rangeEndSection ?? 0)
            // 若原有区间已全部补齐，则默认自动推进到全课或下一批未完成区间
            var targetS = prevS
            var targetE = prevE
            if targetS > 0 && targetE >= targetS {
                let readyStarts = Set(lessons.filter {
                    !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }.map(\.startMs))
                let bp = LocalVideoPolicy.batchProgress(for: v.sections, readyLessonStartMs: readyStarts, startSection: targetS, endSection: targetE)
                if bp.sectionsTotal > 0 && bp.sectionsDone >= bp.sectionsTotal {
                    let maxSec = v.sections.map(\.n).max() ?? v.sections.count
                    let nextS = targetE + 1
                    if nextS <= maxSec {
                        targetS = nextS
                        targetE = min(maxSec, nextS + LocalVideoPolicy.defaultEnrichmentBatchSize - 1)
                    } else {
                        targetS = 0
                        targetE = 0
                    }
                }
            }
            let st = makeStatus(counts: counts, state: "enriching", currentSection: sectionN > 0 ? sectionN : targetS, rangeStartSection: targetS, rangeEndSection: targetE, running: true)
            v.enrichmentStatus = st
            await NativeCorpusStore.shared.updateVideo(v)
            enqueueEnrichment(vid: vid, prioritySection: sectionN, startSection: targetS, endSection: targetE)
            return st
        case "prioritize_section":
            let curS = ctrls[vid]?.rangeStartSection ?? (v.enrichmentStatus?.rangeStartSection ?? 0)
            let curE = ctrls[vid]?.rangeEndSection ?? (v.enrichmentStatus?.rangeEndSection ?? 0)
            // 若优先小节不在当前分段内，则只扩展到该小节所在的 20 节批次（避免意外变成整部电影全量补齐）
            var nextS = curS
            var nextE = curE
            if sectionN > 0 && (curS == 0 || sectionN < curS || sectionN > curE) {
                let maxSec = max(1, v.sections.map(\.n).max() ?? v.sections.count)
                let batchIdx = max(0, (sectionN - 1) / LocalVideoPolicy.defaultEnrichmentBatchSize)
                nextS = batchIdx * LocalVideoPolicy.defaultEnrichmentBatchSize + 1
                nextE = min(maxSec, nextS + LocalVideoPolicy.defaultEnrichmentBatchSize - 1)
            }
            let st = makeStatus(counts: counts, state: "enriching", currentSection: sectionN, rangeStartSection: nextS, rangeEndSection: nextE, running: true)
            v.enrichmentStatus = st
            await NativeCorpusStore.shared.updateVideo(v)
            enqueueEnrichment(vid: vid, prioritySection: sectionN, startSection: nextS, endSection: nextE)
            return st
        default:
            throw APIError.http(400, "不支持的补齐控制指令：\(action)")
        }
    }

    func resumePendingOnStartup() async {
        let customIds = await NativeCorpusStore.shared.customVideoIds()
        for vid in customIds {
            if let v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false),
               v.isLocalVideo, v.enrichmentStatus?.state == "enriching" {
                let rS = v.enrichmentStatus?.rangeStartSection ?? 0
                let rE = v.enrichmentStatus?.rangeEndSection ?? 0
                enqueueEnrichment(vid: vid, startSection: rS, endSection: rE)
            }
        }
    }

    private func isStopped(_ vid: String) -> Bool {
        let c = ctrls[vid]
        return (c?.paused ?? false) || (c?.cancelled ?? false)
    }

    private func runBackgroundEnrichment(vid: String) async {
        // 防止长视频 100+ 小节后台生成期间被 macOS App Nap / 空闲休眠掐断网络与定时任务
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "ShadowingTalk background course enrichment (\(vid))"
        )
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            if var c = ctrls[vid] {
                c.running = false
                c.currentSection = 0
                ctrls[vid] = c
            }
        }
        var resolvedChat = await NativeLLMService.shared.resolveAutoLLM(forZh: false)
        if resolvedChat == nil { resolvedChat = await NativeLLMService.shared.resolveAutoLLM(forZh: true) }
        guard let llmChat = resolvedChat else {
            if var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) {
                let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
                v.enrichmentStatus = makeStatus(
                    counts: computeCounts(v, lessons: lessons), state: "needs_ai", currentSection: 0,
                    lastError: "未检测到可用 AI 模型，请配置本机 Ollama 或云端大模型后点击继续补齐"
                )
                await NativeCorpusStore.shared.updateVideo(v)
            }
            return
        }
        let llmZh = await NativeLLMService.shared.resolveAutoLLM(forZh: true) ?? llmChat
        var consecutiveConnFailures = 0

        while !isStopped(vid) {
            guard var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else { return }
            var lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
            let readyStarts = Set(lessons.filter {
                !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.map(\.startMs))

            let priSec = ctrls[vid]?.prioritySection ?? 0
            let rangeS = ctrls[vid]?.rangeStartSection ?? 0
            let rangeE = ctrls[vid]?.rangeEndSection ?? 0
            let hasRange = rangeS > 0 && rangeE >= rangeS
            let scopedIndices = v.sections.indices.filter { idx in
                let n = v.sections[idx].n
                if priSec > 0 && n == priSec { return true }
                return hasRange ? (n >= rangeS && n <= rangeE) : true
            }
            let orderedIndices = scopedIndices.sorted { a, b in
                let na = v.sections[a].n, nb = v.sections[b].n
                let pa = (priSec > 0 && na == priSec) ? 0 : 1
                let pb = (priSec > 0 && nb == priSec) ? 0 : 1
                return pa != pb ? pa < pb : na < nb
            }

            guard let targetIdx = orderedIndices.first(where: { idx in
                let sents = v.sections[idx].sentences
                let needZh = sents.contains { $0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let needLs = sents.contains { !readyStarts.contains($0.startMs) }
                return needZh || needLs
            }) else {
                break
            }

            let secN = v.sections[targetIdx].n
            if var c = ctrls[vid] {
                c.currentSection = secN
                if c.prioritySection == secN { c.prioritySection = 0 }
                ctrls[vid] = c
            }

            // 翻译该小节缺失中文
            let missingZhIndices = v.sections[targetIdx].sentences.indices.filter {
                v.sections[targetIdx].sentences[$0].zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if !missingZhIndices.isEmpty {
                let texts = missingZhIndices.map { v.sections[targetIdx].sentences[$0].text }
                let (translated, _) = await NativeLLMService.shared.translateBatch(texts: texts, cfg: llmZh)
                for (si, zh) in zip(missingZhIndices, translated) where !zh.isEmpty {
                    v.sections[targetIdx].sentences[si].zh = zh
                }
                v.enrichmentStatus = makeStatus(
                    counts: computeCounts(v, lessons: lessons), state: "enriching", currentSection: secN,
                    rangeStartSection: rangeS, rangeEndSection: rangeE, running: true
                )
                await NativeCorpusStore.shared.updateVideo(v)
            }
            if isStopped(vid) { break }

            // 生成该小节逐句语法精讲卡（内置批量抢救 + 单句兜底 + 杂音本地防卡死兜底）
            let res = await NativeLLMService.shared.generateLessonCards(
                for: v.sections[targetIdx].sentences, cfg: llmChat, existing: lessons,
                onBatch: { _, _, _, cards in
                    await NativeCorpusStore.shared.setAILessons(cards, for: vid)
                    if var latest = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) {
                        latest.enrichmentStatus = self.makeStatus(
                            counts: self.computeCounts(latest, lessons: cards),
                            state: "enriching", currentSection: secN,
                            rangeStartSection: rangeS, rangeEndSection: rangeE, running: true
                        )
                        await NativeCorpusStore.shared.updateVideo(latest)
                    }
                },
                shouldStop: { await self.isStopped(vid) }
            )
            lessons = res.cards
            await NativeCorpusStore.shared.setAILessons(lessons, for: vid)

            if isStopped(vid) { break }

            // 检查是否仍有未完成句；若为临时连接波动则指数退避自动重试（5s → 15s → 30s），绝不因单次抖动中断整部电影
            let afterStarts = Set(lessons.filter {
                !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.map(\.startMs))
            let stillMissing = v.sections[targetIdx].sentences.contains { !afterStarts.contains($0.startMs) }
            if res.produced == 0 && stillMissing {
                consecutiveConnFailures += 1
                let errReason = res.connectivityError ?? "模型服务暂未响应"
                if consecutiveConnFailures <= 3 {
                    let backoffSec = [5, 15, 30][min(consecutiveConnFailures - 1, 2)]
                    v.enrichmentStatus = makeStatus(
                        counts: computeCounts(v, lessons: lessons), state: "enriching", currentSection: secN,
                        rangeStartSection: rangeS, rangeEndSection: rangeE, running: true,
                        lastError: "第 \(secN) 节模型波动（\(errReason)），\(backoffSec) 秒后自动第 \(consecutiveConnFailures)/3 次重试…"
                    )
                    await NativeCorpusStore.shared.updateVideo(v)
                    try? await Task.sleep(nanoseconds: UInt64(backoffSec) * 1_000_000_000)
                    continue
                }
                v.enrichmentStatus = makeStatus(
                    counts: computeCounts(v, lessons: lessons), state: "failed", currentSection: secN,
                    rangeStartSection: rangeS, rangeEndSection: rangeE,
                    lastError: "第 \(secN) 节连续 3 次连接模型失败（\(errReason)），请检查网络或本机 Ollama 后点击重试"
                )
                await NativeCorpusStore.shared.updateVideo(v)
                return
            }
            consecutiveConnFailures = 0
        }

        let finalRangeS = ctrls[vid]?.rangeStartSection ?? 0
        let finalRangeE = ctrls[vid]?.rangeEndSection ?? 0

        if isStopped(vid) {
            if !(ctrls[vid]?.cancelled ?? false),
               var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) {
                let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
                v.enrichmentStatus = makeStatus(
                    counts: computeCounts(v, lessons: lessons), state: "paused", currentSection: 0,
                    rangeStartSection: finalRangeS, rangeEndSection: finalRangeE, running: false
                )
                await NativeCorpusStore.shared.updateVideo(v)
            }
            return
        }

        if var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) {
            let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
            let counts = computeCounts(v, lessons: lessons)
            let finalState = (counts.total > 0 && counts.zhDone >= counts.total && counts.lessonsDone >= counts.total) ? "ready_full" : "paused"
            v.enrichmentStatus = makeStatus(
                counts: counts, state: finalState, currentSection: 0,
                rangeStartSection: finalState == "ready_full" ? 0 : finalRangeS,
                rangeEndSection: finalState == "ready_full" ? 0 : finalRangeE,
                running: false
            )
            await NativeCorpusStore.shared.updateVideo(v)
            // 分段补齐或全课补齐完成后，按自动同步开关推送最新学习内容（MD5 + 字幕 + 音频 + 精讲 + 导图，不传原视频）
            if finalState == "ready_full" || (finalRangeS > 0 && finalRangeE >= finalRangeS) {
                await VideoCloudSyncService.shared.autoPushIfEnabled(vid: vid)
            }
        }
    }
}
