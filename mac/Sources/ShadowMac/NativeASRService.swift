import Foundation
import AVFoundation
import FluidAudio
import ShadowCore

/// 原生离线语音识别完整结果（含修复后的词级时间戳、统一 16 kHz PCM 分析波形与 VAD 语音段表）。
struct NativeASRResult: Sendable {
    var tokens: [NativeWordToken]
    var engineLabel: String
    var samples16k: [Float]
    var sampleRate: Int
    var vadSegments: [SpeechSegmentMs]
}

/// 纯 Swift 原生离线语音识别服务（替代 Python `faster-whisper`）：
/// 1. 统一解码 16 kHz 单声道无压缩 `pcm_s16le` 分析轨（彻底消除 AAC 44ms priming 偏移）；
/// 2. 识别前执行 VAD Cut & Merge（优先本机 CoreML Silero VAD，无本地模型时自动使用纯 Swift 自适应 RMS VAD，
///    按静音谷打包至 <= 35s，超长连续语音按末尾 5s 能量谷安全拆分）；
/// 3. 优先使用 Apple Neural Engine CoreML `parakeet-tdt-0.6b-v3` 逐块推理，失败自动回退 macOS `SpeechTranscriber`；
/// 4. 每块内先执行论文级五步时间戳修复（偏差补偿、越界钳制、`<50ms` 静音确认幻觉过滤、单调性修复、零时长碰撞修复），再叠加精确块偏移。
actor NativeASRService {
    static let shared = NativeASRService()

    static let analysisSampleRate = 16_000
    static let biasOffsetSettingsKey = "shadow.asrBiasOffsetMs"

    private var asrManager: AsrManager?
    private var loadedDir: URL?
    private var vadManager: VadManager?
    private var vadChecked = false

    nonisolated static func parakeetModelDirectory() -> URL {
        if let env = ProcessInfo.processInfo.environment["SHADOW_PARAKEET_MODELS"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let candidates = [
            appSupport.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3", isDirectory: true),
            appSupport.appendingPathComponent("ParrotShadowing/Models/parakeet-tdt-0.6b-v3", isDirectory: true),
        ]
        for c in candidates where isCompleteParakeetDir(c) {
            return c
        }
        return candidates[0]
    }

    nonisolated static func sileroVadModelDirectory() -> URL? {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let candidates = [
            appSupport.appendingPathComponent("FluidAudio/Models/silero-vad-coreml", isDirectory: true),
            appSupport.appendingPathComponent("FluidAudio/Models/vad", isDirectory: true),
            appSupport.appendingPathComponent("ParrotShadowing/Models/silero-vad-coreml", isDirectory: true),
        ]
        for dir in candidates {
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
               items.contains(where: { $0.pathExtension == "mlmodelc" }) {
                return dir
            }
        }
        return nil
    }

    nonisolated static func isCompleteParakeetDir(_ dir: URL) -> Bool {
        let fm = FileManager.default
        let required = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc"]
        return required.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    nonisolated static func statusInfo() -> WhisperModelInfo {
        let ready = isCompleteParakeetDir(parakeetModelDirectory())
        return WhisperModelInfo(
            runtimeReady: true,
            modelReady: ready,
            modelName: ready ? "Parakeet TDT 0.6B v3 (CoreML ANE + VAD)" : "macOS 端侧语音识别（内置兜底 + VAD）"
        )
    }

    nonisolated static func configuredBiasOffsetMs() -> Int {
        AppSettings.int(biasOffsetSettingsKey, default: 0)
    }

    /// 兼容旧调用签名：仅返回修复后的词序列与引擎标签。
    func transcribeToWordTokens(audioURL: URL,
                                onProgress: (@Sendable (Double, String) -> Void)? = nil) async throws -> (tokens: [NativeWordToken], engineLabel: String) {
        let res = try await transcribeWithAnalysis(audioURL: audioURL, onProgress: onProgress)
        return (res.tokens, res.engineLabel)
    }

    /// 全链路统一 16 kHz PCM 分析轨 + VAD Cut & Merge + 逐块 ASR + 论文级五步时间戳修复。
    func transcribeWithAnalysis(audioURL: URL,
                                audioTrackID: Int32? = nil,
                                onProgress: (@Sendable (Double, String) -> Void)? = nil) async throws -> NativeASRResult {
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw APIError.http(404, "待识别音频文件不存在：\(audioURL.path)")
        }

        let sr = Self.analysisSampleRate
        let biasMs = Self.configuredBiasOffsetMs()

        onProgress?(0.28, "正在解码统一 16 kHz 无压缩单音轨 PCM 分析轨（消除 AAC priming 与多音轨混音）…")
        let samples = try await decodeUnified16kMono(from: audioURL, audioTrackID: audioTrackID)
        let audioDurMs = Int((Double(samples.count) * 1000.0 / Double(sr)).rounded())
        guard audioDurMs >= 200 else {
            throw APIError.http(422, "音频过短或不含有效音轨，无法执行语音识别")
        }

        // 1) VAD 语音活动检测 + WhisperX 风格 Cut & Merge（<= 35s，能量谷安全拆分）
        onProgress?(0.31, "正在执行 VAD 静音切块与能量谷打包…")
        let rawVadSegments = await detectSpeechSegments(samples: samples, sampleRate: sr)
        let chunks = AlignmentRefinement.packVadSegments(
            segments: rawVadSegments,
            audioDurMs: audioDurMs,
            samples: samples,
            sampleRate: sr,
            maxChunkMs: 35_000,
            maxMergeGapMs: 2_000,
            chunkPadMs: 80
        )

        let workDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_vad_asr_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        // 2) 优先原生 CoreML Parakeet TDT v3（按 VAD 块推理）
        let modelDir = Self.parakeetModelDirectory()
        if Self.isCompleteParakeetDir(modelDir) {
            do {
                onProgress?(0.34, "正在加载本机 CoreML Parakeet ANE 离线识别模型…")
                let manager = try await ensureParakeetLoaded(from: modelDir)
                var allTokens: [NativeWordToken] = []

                for (idx, chunk) in chunks.enumerated() {
                    try Task.checkCancellation()
                    let i0 = max(0, min(samples.count, chunk.startMs * sr / 1000))
                    let i1 = max(i0, min(samples.count, chunk.endMs * sr / 1000))
                    guard i1 - i0 > sr / 10 else { continue }
                    let chunkSamples = Array(samples[i0..<i1])
                    let chunkDurMs = Int((Double(chunkSamples.count) * 1000.0 / Double(sr)).rounded())
                    let chunkURL = workDir.appendingPathComponent(String(format: "chunk_%04d.wav", idx))
                    try AudioSignal.makeWavData(samples: chunkSamples, sampleRate: sr).write(to: chunkURL, options: .atomic)

                    var state = TdtDecoderState.make()
                    let result = try await manager.transcribe(chunkURL, decoderState: &state, language: .english)
                    let rawLocal = extractWordTokens(from: result)
                    // 块内立即执行五步论文级时间戳修复（含 <50ms 静音幻觉过滤与零时长碰撞修复）
                    let repairedLocal = AlignmentRefinement.repairAlignedTokens(
                        tokens: rawLocal,
                        audioDurMs: chunkDurMs,
                        biasOffsetMs: biasMs,
                        minWordDurMs: 40,
                        dropShortArtifactMs: 50,
                        samples: chunkSamples,
                        sampleRate: sr
                    )
                    for sp in repairedLocal {
                        allTokens.append(NativeWordToken(
                            text: sp.text,
                            startMs: chunk.startMs + sp.startMs,
                            endMs: chunk.startMs + sp.endMs
                        ))
                    }
                    try? FileManager.default.removeItem(at: chunkURL)
                    let frac = Double(idx + 1) / Double(max(1, chunks.count))
                    onProgress?(0.36 + 0.24 * frac, "Parakeet ANE 分块识别中：第 \(idx + 1)/\(chunks.count) 块（已对齐 \(allTokens.count) 词）")
                }

                // 全局跨块单调性保护（bias 已在块内扣除，此处 biasOffsetMs = 0）
                let finalTokens = AlignmentRefinement.repairAlignedTokens(
                    tokens: allTokens,
                    audioDurMs: audioDurMs,
                    biasOffsetMs: 0,
                    minWordDurMs: 40,
                    dropShortArtifactMs: 0,
                    samples: nil,
                    sampleRate: sr
                )
                if finalTokens.count >= 2 {
                    onProgress?(0.60, "Parakeet ANE + VAD 离线识别完成（共 \(finalTokens.count) 个词元）")
                    return NativeASRResult(
                        tokens: finalTokens,
                        engineLabel: "Parakeet CoreML ANE + VAD",
                        samples16k: samples,
                        sampleRate: sr,
                        vadSegments: rawVadSegments
                    )
                }
            } catch {
                NSLog("[NativeASR] Parakeet CoreML 分块识别异常，回退 macOS 端侧语音识别: %@", error.localizedDescription)
            }
        }

        // 3) 兜底：macOS 原生 SpeechTranscriber 按 VAD 安全静音块识别（彻底告别 24s 机械硬切）
        onProgress?(0.36, "正在使用 macOS 原生端侧语音识别（VAD 静音分块）…")
        let fallbackChunks = AlignmentRefinement.packVadSegments(
            segments: rawVadSegments,
            audioDurMs: audioDurMs,
            samples: samples,
            sampleRate: sr,
            maxChunkMs: 24_000,
            maxMergeGapMs: 1_500,
            chunkPadMs: 80
        )
        let fallbackTokens = await transcribeWithMacOSSpeech(
            samples: samples,
            sampleRate: sr,
            chunks: fallbackChunks,
            audioDurMs: audioDurMs,
            biasMs: biasMs,
            workDir: workDir,
            onProgress: onProgress
        )
        guard !fallbackTokens.isEmpty else {
            throw APIError.http(422, "未识别出有效英文语音词序列（请确认视频为英文发音，或在系统设置中开启语音识别权限）")
        }
        return NativeASRResult(
            tokens: fallbackTokens,
            engineLabel: "macOS 端侧语音识别 + VAD",
            samples16k: samples,
            sampleRate: sr,
            vadSegments: rawVadSegments
        )
    }

    // MARK: - 统一 16 kHz 单声道无压缩 PCM 解码

    /// 一次性解码任意音频/视频源的**单一目标音轨**到 16 kHz 单声道 Float PCM（若已是 16k WAV 则零转码直读；绝不混音多语种轨道）。
    func decodeUnified16kMono(from sourceURL: URL, audioTrackID: Int32? = nil) async throws -> [Float] {
        // 快速路径：若已是 16 kHz mono PCM16 WAV（例如 LocalVideoManager 直接从源视频抽出的单音轨分析轨），直接读取
        if sourceURL.pathExtension.lowercased() == "wav",
           let data = try? Data(contentsOf: sourceURL),
           let parsed = AudioSignal.parseWavPCM16(data),
           parsed.sampleRate == Self.analysisSampleRate,
           !parsed.samples.isEmpty {
            return parsed.samples
        }

        let asset = AVURLAsset(url: sourceURL)
        let track: AVAssetTrack
        do {
            track = try await LocalVideoManager.resolveSingleAudioTrack(from: asset, preferredTrackID: audioTrackID)
        } catch {
            throw APIError.http(422, "媒体文件不包含可用音轨")
        }

        let targetRate = Self.analysisSampleRate
        return try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: targetRate,
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw APIError.http(500, "无法创建 16 kHz 单音轨 PCM 音频解码输出")
            }
            reader.add(output)
            guard reader.startReading() else {
                throw APIError.http(500, "音频解码启动失败：\(reader.error?.localizedDescription ?? "unknown")")
            }

            var pcmData = Data()
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    if len > 0 {
                        var bytes = [UInt8](repeating: 0, count: len)
                        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: &bytes)
                        pcmData.append(contentsOf: bytes)
                    }
                }
            }
            guard reader.status != .failed, pcmData.count >= 2 else {
                throw APIError.http(500, "音频解码失败：\(reader.error?.localizedDescription ?? "无有效采样")")
            }
            return pcmData.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).map { Float($0) / 32768.0 }
            }
        }.value
    }

    // MARK: - 离线 VAD（优先本机 CoreML Silero，无模型则自适应 RMS VAD）

    private func detectSpeechSegments(samples: [Float], sampleRate: Int) async -> [SpeechSegmentMs] {
        if let coreMLVad = await ensureOfflineSileroVadIfInstalled() {
            do {
                let segs = try await coreMLVad.segmentSpeech(samples, config: .default)
                let mapped = segs.map {
                    SpeechSegmentMs(
                        startMs: max(0, Int(($0.startTime * 1000.0).rounded())),
                        endMs: max(0, Int(($0.endTime * 1000.0).rounded()))
                    )
                }.filter { $0.endMs > $0.startMs }
                if !mapped.isEmpty {
                    return mapped
                }
            } catch {
                NSLog("[NativeASR] CoreML Silero VAD 推理异常，自动切换纯 Swift 自适应 RMS VAD: %@", error.localizedDescription)
            }
        }
        return AlignmentRefinement.detectAdaptiveSpeechSegments(
            samples: samples,
            sampleRate: sampleRate,
            minSpeechMs: 250,
            minSilenceMs: 200,
            speechPadMs: 30
        )
    }

    private func ensureOfflineSileroVadIfInstalled() async -> VadManager? {
        if vadChecked { return vadManager }
        vadChecked = true
        guard let dir = Self.sileroVadModelDirectory() else { return nil }
        ModelHub.offlineMode = true
        if let mgr = try? await VadManager(config: .default, modelDirectory: dir) {
            vadManager = mgr
            return mgr
        }
        return nil
    }

    private func ensureParakeetLoaded(from dir: URL) async throws -> AsrManager {
        if let m = asrManager, loadedDir == dir { return m }
        ModelHub.offlineMode = true
        let models = try await AsrModels.load(from: dir, version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        asrManager = manager
        loadedDir = dir
        return manager
    }

    private func extractWordTokens(from result: ASRResult) -> [NativeWordToken] {
        if let timings = result.tokenTimings, !timings.isEmpty {
            let words = buildWordTimings(from: timings)
            let out: [NativeWordToken] = words.compactMap { w in
                let text = w.word.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let st = max(0, Int((w.startTime * 1000.0).rounded()))
                let en = max(st, Int((w.endTime * 1000.0).rounded()))
                return NativeWordToken(text: text, startMs: st, endMs: en)
            }
            if !out.isEmpty { return out }
        }
        let rawWords = result.text.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !rawWords.isEmpty else { return [] }
        let durMs = max(1000, Int((result.duration * 1000.0).rounded()))
        let per = max(80, durMs / rawWords.count)
        return rawWords.enumerated().map { idx, w in
            let st = idx * per
            return NativeWordToken(text: w, startMs: st, endMs: min(durMs, st + per))
        }
    }

    private func transcribeWithMacOSSpeech(samples: [Float],
                                           sampleRate: Int,
                                           chunks: [SpeechSegmentMs],
                                           audioDurMs: Int,
                                           biasMs: Int,
                                           workDir: URL,
                                           onProgress: (@Sendable (Double, String) -> Void)?) async -> [NativeWordToken] {
        guard !chunks.isEmpty else { return [] }
        var all: [NativeWordToken] = []

        for (idx, chunk) in chunks.enumerated() {
            if Task.isCancelled { return [] }
            let i0 = max(0, min(samples.count, chunk.startMs * sampleRate / 1000))
            let i1 = max(i0, min(samples.count, chunk.endMs * sampleRate / 1000))
            guard i1 - i0 > sampleRate / 8 else { continue }
            let chunkSamples = Array(samples[i0..<i1])
            let chunkDurMs = Int((Double(chunkSamples.count) * 1000.0 / Double(sampleRate)).rounded())
            let chunkURL = workDir.appendingPathComponent(String(format: "speech_%04d.wav", idx))
            do {
                try AudioSignal.makeWavData(samples: chunkSamples, sampleRate: sampleRate).write(to: chunkURL, options: .atomic)
                let res = await SpeechTranscriber.transcribeShortClip(wavPath: chunkURL.path, timeoutSeconds: 35)
                let rawLocal = res.tokens.map {
                    NativeWordToken(text: $0.text, startMs: $0.startMs, endMs: $0.endMs)
                }
                let repairedLocal = AlignmentRefinement.repairAlignedTokens(
                    tokens: rawLocal,
                    audioDurMs: chunkDurMs,
                    biasOffsetMs: biasMs,
                    minWordDurMs: 40,
                    dropShortArtifactMs: 50,
                    samples: chunkSamples,
                    sampleRate: sampleRate
                )
                for sp in repairedLocal {
                    all.append(NativeWordToken(
                        text: sp.text,
                        startMs: chunk.startMs + sp.startMs,
                        endMs: chunk.startMs + sp.endMs
                    ))
                }
                try? FileManager.default.removeItem(at: chunkURL)
                onProgress?(0.36 + 0.24 * Double(idx + 1) / Double(chunks.count),
                            "macOS 端侧识别中（VAD 分块）：第 \(idx + 1)/\(chunks.count) 块（已识别 \(all.count) 词）")
            } catch {
                NSLog("[NativeASR] macOS Speech 第 %d 块跳过: %@", idx + 1, error.localizedDescription)
            }
        }
        return AlignmentRefinement.repairAlignedTokens(
            tokens: all,
            audioDurMs: audioDurMs,
            biasOffsetMs: 0,
            minWordDurMs: 40,
            dropShortArtifactMs: 0,
            samples: nil,
            sampleRate: sampleRate
        )
    }
}
