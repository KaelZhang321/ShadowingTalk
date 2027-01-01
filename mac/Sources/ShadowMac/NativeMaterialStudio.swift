import Foundation
import ShadowCore

/// 纯 Swift 原生学习素材工作室（替代 Python `server/material_studio.py`）。
/// 支持原生重切/重新识别（Parakeet CoreML ANE）、中文字幕生成、逐句 AI 精讲卡生成与本机音频预取。
actor NativeMaterialStudio {
    static let shared = NativeMaterialStudio()

    private var jobs: [String: MaterialJob] = [:]

    func modelsCatalog() async -> MaterialModelsInfo {
        let ollama = await NativeLLMService.shared.listOllamaModels()
        let llm = await NativeLLMService.shared.statusInfo()
        let asr = NativeASRService.statusInfo()
        return MaterialModelsInfo(
            ok: true,
            version: "2.3.0-native",
            localEngine: true,
            ollamaModels: ollama,
            whisper: asr,
            llm: llm,
            engines: [
                MaterialEngineOption(id: "segment", title: "原生规则重切（推荐）", subtitle: "基于现有逐词时间轴与原生断句算法重排整句与小节，零等待", localOnly: false),
                MaterialEngineOption(id: "whisper", title: "原生 CoreML 离线识别（Parakeet ANE）", subtitle: "Apple Neural Engine 离线重转英文字幕与词级时间戳（缺失时回退 macOS 语音识别）", localOnly: true),
                MaterialEngineOption(id: "llm", title: "大模型辅助翻译与精讲", subtitle: "用本机 Ollama 或云端大模型生成地道中文字幕与逐句语法/发音精讲卡", localOnly: false),
            ]
        )
    }

    func getJob(id: String) -> MaterialJob? {
        jobs[id]
    }

    private static func extractVideoId(from payload: [String: Any]) -> String {
        let a = (payload["videoId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { return a }
        return (payload["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func startRegenerate(payload: [String: Any]) -> String {
        let jid = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let vid = Self.extractVideoId(from: payload)
        jobs[jid] = MaterialJob(
            jobId: jid, kind: "regenerate", videoId: vid, status: "running",
            stage: "准备中", progress: 0.04, message: "任务已提交…",
            steps: [], stats: MaterialJobStats(),
            cachedLocal: true, cachedServer: false, pushedRemote: "", resultVideo: nil
        )
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runRegenerate(jobId: jid, payload: payload)
        }
        return jid
    }

    func startPrefetch(videoId: String, includeZh: Bool) -> String {
        let jid = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        jobs[jid] = MaterialJob(
            jobId: jid, kind: "prefetch", videoId: videoId, status: "running",
            stage: "准备音频", progress: 0.05, message: "正在检查本机音频缓存…",
            steps: [], stats: MaterialJobStats(),
            cachedLocal: true, cachedServer: false, pushedRemote: "", resultVideo: nil
        )
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runPrefetch(jobId: jid, videoId: videoId, includeZh: includeZh)
        }
        return jid
    }

    private func updateJob(_ jid: String, _ mutate: (inout MaterialJob) -> Void) {
        guard var j = jobs[jid] else { return }
        mutate(&j)
        jobs[jid] = j
    }

    private func setStep(_ jid: String, name: String, status: String, detail: String) {
        updateJob(jid) { j in
            j.steps.removeAll { $0.name == name }
            j.steps.append(MaterialStep(name: name, status: status, detail: String(detail.prefix(200))))
        }
    }

    private func resolveLLMFromPayload(_ payload: [String: Any], forZh: Bool) async -> NativeLLMService.LLMConfig? {
        let src = (payload["modelSource"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (payload["model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let zhModel = (payload["zhModel"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let baseOverride = (payload["llmBase"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let keyOverride = (payload["llmKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if src == "local_ollama" {
            let models = await NativeLLMService.shared.listOllamaModels()
            let pref = forZh ? (zhModel.isEmpty ? model : zhModel) : model
            let chosen = (!pref.isEmpty && (models.isEmpty || models.contains(pref)))
                ? pref
                : (models.first ?? (forZh ? "hy-mt2:latest" : "qwen2.5:14b"))
            return NativeLLMService.LLMConfig(base: "http://127.0.0.1:11434/v1", key: "ollama-local", model: chosen)
        }
        if !baseOverride.isEmpty {
            let saved = await NativeLLMService.shared.currentConfig()
            let key = keyOverride.isEmpty ? saved.key : keyOverride
            let mdl = model.isEmpty ? saved.model : model
            return NativeLLMService.LLMConfig(base: baseOverride, key: key, model: mdl)
        }
        return await NativeLLMService.shared.resolveAutoLLM(forZh: forZh)
    }

    private func runRegenerate(jobId: String, payload: [String: Any]) async {
        let vid = Self.extractVideoId(from: payload)
        guard !vid.isEmpty, var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else {
            updateJob(jobId) { $0.status = "error"; $0.stage = "失败"; $0.message = "课程不存在：\(vid)" }
            return
        }
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "ShadowingTalk material regenerate (\(vid))"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let tasks = Set((payload["tasks"] as? [String]) ?? ["subtitles", "zh"])
        let engine = (payload["engine"] as? String ?? "segment").lowercased()
        let secN = (payload["sectionN"] as? Int) ?? 0
        let lessonScope = (payload["lessonScope"] as? String) ?? "section"
        let confirmCost = (payload["confirmCost"] as? Bool) ?? false
        let requestedTrackID: Int32? = {
            if let n = payload["audioTrackID"] as? Int, n > 0 { return Int32(n) }
            if let n = payload["audioTrackID"] as? Int32, n > 0 { return n }
            return nil
        }()
        let restartEnrichment = (payload["restartEnrichment"] as? Bool) ?? false
        var subtitlesReplacedByASR = false

        do {
            // 1) 字幕重生成
            if tasks.contains("subtitles") {
                if engine == "whisper" {
                    setStep(jobId, name: "subtitles", status: "running", detail: "原生离线语音识别中")
                    let effectiveTrackID: Int32? = requestedTrackID ?? (v.audioTrackID > 0 ? Int32(v.audioTrackID) : nil)
                    var audioURL: URL
                    if v.isLocalVideo && !v.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: v.localVideoPath) {
                        let localVideoURL = URL(fileURLWithPath: v.localVideoPath)
                        let mediaDir = await NativeCorpusStore.shared.mediaDir
                        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
                        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")
                        // 显式指定了音轨、或音轨切换、或尚未生成播放 m4a 时，按单一目标音轨重导 .m4a，保证播放音轨与字幕完全一致
                        if requestedTrackID != nil || !FileManager.default.fileExists(atPath: destM4a.path) {
                            updateJob(jobId) {
                                $0.stage = "切换并提取单音轨"
                                $0.progress = 0.08
                                $0.message = "正在按选定单音轨重新提取播放音频（.m4a），确保播放与字幕语种一致…"
                            }
                            try await LocalVideoManager.extractAudioM4A(from: localVideoURL, to: destM4a, audioTrackID: effectiveTrackID)
                        }
                        audioURL = destM4a
                    } else {
                        updateJob(jobId) { $0.stage = "原生离线语音识别"; $0.progress = 0.15; $0.message = "正在准备本机音频并进行离线识别…" }
                        audioURL = try await ensureLocalAudioForCourse(vid: vid)
                    }
                    // 若是本地视频课程，优先直接从原始视频文件的单一目标音轨解码 16 kHz PCM 避免 AAC priming 偏移与多音轨混音
                    let asrSourceURL: URL = {
                        if v.isLocalVideo && !v.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: v.localVideoPath) {
                            return URL(fileURLWithPath: v.localVideoPath)
                        }
                        return audioURL
                    }()
                    updateJob(jobId) { $0.stage = "原生离线语音识别"; $0.progress = 0.16; $0.message = "正在使用单一目标音轨执行 Parakeet CoreML ANE 离线识别…" }
                    let asrRes = try await NativeASRService.shared.transcribeWithAnalysis(audioURL: asrSourceURL, audioTrackID: effectiveTrackID) { p, msg in
                        Task { await self.updateJob(jobId) { $0.progress = min(0.54, 0.16 + p * 0.55); $0.message = msg } }
                    }
                    if let rebuilt = NativeSubtitlePipeline.assembleFromWordTokens(
                        vid: vid, title: v.title, channel: v.channel, tokens: asrRes.tokens,
                        captionsKind: v.isLocalVideo ? "本地视频 · \(asrRes.engineLabel)" : asrRes.engineLabel,
                        audioSource: v.audioSource, durationSecOverride: v.durationSec,
                        samples: asrRes.samples16k, sampleRate: asrRes.sampleRate
                    ) {
                        var merged = rebuilt
                        merged.customUrl = v.customUrl
                        merged.sourceType = v.sourceType
                        merged.localVideoPath = v.localVideoPath
                        merged.videoMime = v.videoMime
                        merged.videoCodec = v.videoCodec
                        merged.videoWidth = v.videoWidth
                        merged.videoHeight = v.videoHeight
                        merged.fileSizeBytes = v.fileSizeBytes
                        merged.mediaHash = v.mediaHash
                        merged.videoMd5 = v.videoMd5
                        merged.audioTrackID = Int(effectiveTrackID ?? Int32(v.audioTrackID))
                        merged.thumbnail = v.thumbnail
                        merged.enrichmentStatus = v.enrichmentStatus
                        merged.noOriginalVideo = v.noOriginalVideo
                        v = merged
                        subtitlesReplacedByASR = true
                        setStep(jobId, name: "subtitles", status: "done", detail: "\(asrRes.engineLabel) \(v.totalSentences) 句")
                    }
                } else {
                    // segment / llm：基于现有句子词流重整分节与音变语块
                    let timed = v.sections.flatMap(\.sentences).map {
                        NativeTimedSentence(text: $0.text, startMs: $0.startMs, endMs: $0.endMs, zh: $0.zh, words: $0.words)
                    }
                    if let rebuilt = NativeSubtitlePipeline.assembleVideo(
                        vid: vid, title: v.title, channel: v.channel, timedSentences: timed,
                        captionsKind: "原生规则重切", audioSource: v.audioSource, durationSecOverride: v.durationSec
                    ) {
                        var merged = rebuilt
                        merged.customUrl = v.customUrl
                        merged.sourceType = v.sourceType
                        merged.localVideoPath = v.localVideoPath
                        merged.videoMime = v.videoMime
                        merged.videoCodec = v.videoCodec
                        merged.videoWidth = v.videoWidth
                        merged.videoHeight = v.videoHeight
                        merged.fileSizeBytes = v.fileSizeBytes
                        merged.mediaHash = v.mediaHash
                        merged.videoMd5 = v.videoMd5
                        merged.audioTrackID = v.audioTrackID
                        merged.thumbnail = v.thumbnail
                        merged.enrichmentStatus = v.enrichmentStatus
                        merged.noOriginalVideo = v.noOriginalVideo
                        v = merged
                        setStep(jobId, name: "subtitles", status: "done", detail: "原生重切 \(v.totalSentences) 句 / \(v.sections.count) 节")
                    }
                }
            }

            // 2) 中文字幕翻译
            if tasks.contains("zh") {
                setStep(jobId, name: "zh", status: "running", detail: "生成中文字幕中")
                updateJob(jobId) { $0.stage = "生成中文字幕"; $0.progress = 0.55; $0.message = "正在翻译中文字幕…" }
                let zhForce = (payload["zhForce"] as? Bool) ?? false
                _ = await NativeLLMService.shared.applyCachedZh(to: &v)
                if let zhCfg = await resolveLLMFromPayload(payload, forZh: true) {
                    var targetRefs: [(Int, Int)] = []
                    for si in v.sections.indices {
                        for j in v.sections[si].sentences.indices {
                            if zhForce || v.sections[si].sentences[j].zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                targetRefs.append((si, j))
                            }
                        }
                    }
                    let batchN = 12
                    var idx = 0
                    while idx < targetRefs.count {
                        let end = min(targetRefs.count, idx + batchN)
                        let batch = Array(targetRefs[idx..<end])
                        let texts = batch.map { v.sections[$0.0].sentences[$0.1].text }
                        let (trans, mdl) = await NativeLLMService.shared.translateBatch(texts: texts, cfg: zhCfg)
                        for (pair, zh) in zip(batch, trans) where !zh.isEmpty {
                            v.sections[pair.0].sentences[pair.1].zh = zh
                        }
                        idx = end
                        let frac = Double(idx) / Double(max(1, targetRefs.count))
                        updateJob(jobId) { $0.progress = 0.55 + 0.25 * frac; $0.message = "中文字幕生成中（\(mdl)）：\(idx)/\(targetRefs.count) 句" }
                    }
                    setStep(jobId, name: "zh", status: "done", detail: "中文已更新")
                } else {
                    setStep(jobId, name: "zh", status: "warn", detail: "未检测到可用翻译模型")
                }
            }

            // 3) AI 精讲学习卡（若刚通过 Whisper 全新识别了时间轴，先清空旧的错位精讲卡避免时间戳对不上）
            var finalLessons: [AILessonCard]
            if subtitlesReplacedByASR {
                finalLessons = []
                await NativeCorpusStore.shared.setAILessons([], for: vid)
            } else {
                finalLessons = await NativeCorpusStore.shared.aiLessons(for: vid)
            }
            if tasks.contains("lessons") {
                setStep(jobId, name: "lessons", status: "running", detail: "生成 AI 精讲学习卡中")
                updateJob(jobId) { $0.stage = "生成 AI 精讲学习卡"; $0.progress = 0.82; $0.message = "正在生成逐句语法/发音精讲卡…" }
                let allFlat = v.sections.flatMap(\.sentences)
                let targets: [Sentence]
                if lessonScope == "all" {
                    if confirmCost {
                        targets = Array(allFlat.prefix(160))
                    } else {
                        let secStart = v.sections.first(where: { $0.n == secN })?.startMs ?? 0
                        targets = Array(allFlat.filter { $0.startMs >= secStart }.prefix(20))
                    }
                } else if lessonScope == "window20" {
                    let secStart = v.sections.first(where: { $0.n == secN })?.startMs ?? 0
                    targets = Array(allFlat.filter { $0.startMs >= secStart }.prefix(20))
                } else {
                    let chosen = v.sections.first(where: { $0.n == secN }) ?? v.sections.first
                    targets = chosen?.sentences ?? []
                }
                if let chatCfg = await resolveLLMFromPayload(payload, forZh: false) {
                    let res = await NativeLLMService.shared.generateLessonCards(
                        for: targets, cfg: chatCfg, existing: finalLessons
                    ) { done, tot, mdl, cards in
                        await NativeCorpusStore.shared.setAILessons(cards, for: vid)
                        let frac = Double(done) / Double(max(1, tot))
                        await self.updateJob(jobId) {
                            $0.progress = 0.82 + 0.15 * frac
                            $0.message = "AI 精讲卡生成中（\(mdl)）：\(done)/\(tot) 句"
                        }
                    }
                    finalLessons = res.cards
                    await NativeCorpusStore.shared.setAILessons(finalLessons, for: vid)
                    setStep(jobId, name: "lessons", status: "done", detail: "新增 \(res.produced) 张（累计 \(finalLessons.count) 张）")
                } else {
                    setStep(jobId, name: "lessons", status: "warn", detail: "未检测到可用大模型，请在设置中配置")
                }
            }

            // 若是本地视频课程，同步刷新其 enrichmentStatus 计数
            let flat = v.sections.flatMap(\.sentences)
            let zhDone = flat.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            let readyLessonStarts = Set(finalLessons.filter {
                !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.map(\.startMs))
            let lessonsDone = flat.filter { readyLessonStarts.contains($0.startMs) }.count
            if v.isLocalVideo {
                let isAllDone = !flat.isEmpty && zhDone >= flat.count && lessonsDone >= flat.count
                let initRange: (start: Int, end: Int) = restartEnrichment
                    ? LocalVideoPolicy.defaultInitialEnrichmentRange(totalSections: v.sections.count)
                    : (start: 0, end: 0)
                let nextState: String = {
                    if isAllDone { return "ready_full" }
                    if restartEnrichment { return "enriching" }
                    return subtitlesReplacedByASR ? "paused" : (v.enrichmentStatus?.state ?? "paused")
                }()
                v.enrichmentStatus = EnrichmentStatus(
                    state: nextState, zhDone: zhDone, zhTotal: flat.count,
                    lessonsDone: lessonsDone, lessonsTotal: flat.count,
                    mindMapReady: true, currentSection: restartEnrichment ? 1 : 0,
                    rangeStartSection: initRange.start, rangeEndSection: initRange.end,
                    lastError: "", running: restartEnrichment && !isAllDone,
                    updatedAt: Int(Date().timeIntervalSince1970)
                )
            }
            await NativeCorpusStore.shared.updateVideo(v, persistOverride: !v.isCustomImport)
            if v.isLocalVideo {
                if v.enrichmentStatus?.state == "ready_full" {
                    Task.detached(priority: .utility) {
                        await VideoCloudSyncService.shared.autoPushIfEnabled(vid: vid)
                    }
                } else if restartEnrichment {
                    let initRange = LocalVideoPolicy.defaultInitialEnrichmentRange(totalSections: v.sections.count)
                    await NativeLocalVideoService.shared.enqueueEnrichment(
                        vid: vid, prioritySection: 1,
                        startSection: initRange.start, endSection: initRange.end
                    )
                }
            }
            let shortCount = flat.filter { $0.durMs < 1150 }.count
            var stats = MaterialJobStats()
            stats.sections = v.sections.count
            stats.sentences = flat.count
            stats.zhDone = zhDone
            stats.zhTotal = flat.count
            stats.shortBelow1_15s = shortCount
            stats.aiLessons = finalLessons.count

            updateJob(jobId) {
                $0.status = "done"
                $0.stage = "完成"
                $0.progress = 1.0
                $0.stats = stats
                $0.resultVideo = v
                $0.message = "完成：\(stats.sections) 节 / \(stats.sentences) 句 · 中文 \(stats.zhDone)/\(stats.zhTotal) · AI 精讲卡 \(stats.aiLessons) 张"
            }
        } catch {
            updateJob(jobId) {
                $0.status = "error"
                $0.stage = "失败"
                $0.message = error.localizedDescription
            }
        }
    }

    private func runPrefetch(jobId: String, videoId: String, includeZh: Bool) async {
        do {
            let audioURL = try await ensureLocalAudioForCourse(vid: videoId) { msg in
                Task { await self.updateJob(jobId) { $0.progress = 0.45; $0.message = msg } }
            }
            let szMB = ((((try? FileManager.default.attributesOfItem(atPath: audioURL.path)[.size]) as? NSNumber)?.doubleValue ?? 0) / 1_048_576.0 * 10).rounded() / 10
            setStep(jobId, name: "audio", status: "done", detail: "已缓存本机音频 \(szMB) MB")
            if includeZh {
                updateJob(jobId) { $0.stage = "补齐中文字幕"; $0.progress = 0.72; $0.message = "正在后台补齐中文字幕…" }
                _ = await NativeLLMService.shared.startTranslateCourse(vid: videoId)
            }
            var stats = MaterialJobStats()
            stats.serverAudioMB = szMB
            updateJob(jobId) {
                $0.status = "done"
                $0.stage = "完成"
                $0.progress = 1.0
                $0.stats = stats
                $0.message = "本机音频已就绪（\(szMB) MB）"
            }
        } catch {
            updateJob(jobId) {
                $0.status = "error"
                $0.stage = "失败"
                $0.message = error.localizedDescription
            }
        }
    }

    func ensureLocalAudioForCourse(vid: String, onStatus: (@Sendable (String) -> Void)? = nil) async throws -> URL {
        if let existing = await NativeCorpusStore.shared.localMediaFile(for: vid) {
            return existing
        }
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        let dest = mediaDir.appendingPathComponent("\(vid).m4a")
        if let bili = await NativeCorpusStore.shared.biliEntry(for: vid) {
            onStatus?("正在直连 B 站下载音频…")
            try await NativeBiliClient.shared.downloadAudioToLocal(bvid: bili.bvid, cid: bili.cid, destURL: dest)
            return dest
        }
        onStatus?("正在通过 YouTube 桥接工具下载音频…")
        try await YouTubeBridge.shared.downloadAudio(videoId: vid, customURL: nil, destURL: dest)
        return dest
    }
}
