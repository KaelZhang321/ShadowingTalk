import Foundation
import ShadowCore

/// 跟读对照数据（对齐参考 pronunciation_assessment_dialog 的原声/录音叠加波形 + 词级定位回放理念，
/// 但用本机原生解码与系统语音识别实现，无需腾讯/火山付费 Key，未识别出词时诚实降级）。
struct ShadowCompareData {
    let id: UUID
    let recPath: String
    let refWave: [Double]      // 去头静音后的原声 RMS 波形（0…1 振幅）
    let recWave: [Double]      // 去头静音后的录音 RMS 波形（0…1 振幅）
    let refAlignedDurMs: Int
    let recAlignedDurMs: Int
    let refActiveSpanMs: Int
    let recActiveSpanMs: Int
    let refWavPath: String     // 抽出的 16k 原声片段（可离线毫秒级回放）
    let alignment: WordAlignmentResult?
    let matchRate: Int?        // 词识别匹配率（nil 表示未做或不可用）
    let asrStatusText: String
    let tips: [String]
}

enum ShadowCompareEngine {
    static func build(s: Sentence, rec: MicRecorder.RecordingResult, score: ShadowScore.Result,
                      localAudio: URL?, delayMs: Int, cacheKey: String,
                      refRangeOverride: (startMs: Int, endMs: Int)? = nil) async -> ShadowCompareData {
        // 1) 录音 WAV 读取与去头静音
        var recWave: [Double] = []
        var recAlignedDurMs = rec.durMs
        var recSpanMs = max(0, rec.durMs - max(0, rec.onsetMs))
        if !rec.path.isEmpty, let data = try? Data(contentsOf: URL(fileURLWithPath: rec.path)),
           let parsed = AudioSignal.parseWavPCM16(data) {
            let trimmed = AudioSignal.trimLeadingSilence(samples: parsed.samples, sampleRate: parsed.sampleRate).samples
            if !trimmed.isEmpty {
                recWave = AudioSignal.waveform(samples: trimmed, buckets: 160)
                recAlignedDurMs = Int(Double(trimmed.count) * 1000.0 / Double(parsed.sampleRate))
                let both = AudioSignal.trimBothEnds(samples: parsed.samples, sampleRate: parsed.sampleRate)
                recSpanMs = Int(Double(both.count) * 1000.0 / Double(parsed.sampleRate))
            }
        }

        // 2) 并行提取本地原声区间（若已缓存本地 m4a）与执行本机语音识别
        async let refTask: ExtractedAudio? = {
            guard let localAudio else { return nil }
            let rs = refRangeOverride?.startMs ?? max(0, s.startMs + delayMs)
            let re = refRangeOverride?.endMs ?? max(1, s.endMs + delayMs)
            let ck = refRangeOverride != nil ? "\(cacheKey)_ac_\(rs)_\(re)" : cacheKey
            return try? await ClipExtractor.extract16kMono(source: localAudio,
                                                           startMs: rs, endMs: re, cacheKey: ck)
        }()
        async let asrTask: (tokens: [RecognizedToken], statusText: String) = {
            guard !rec.path.isEmpty, rec.durMs >= 300 else {
                return ([], "录音太短，未触发词级识别；展示波形节奏对照。")
            }
            return await SpeechTranscriber.transcribe(wavPath: rec.path)
        }()

        let (refExtracted, asr) = await (refTask, asrTask)

        var refWave: [Double] = []
        var refAlignedDurMs = s.durMs
        var refSpanMs = s.durMs
        var refWavPath = ""
        var asrText = asr.statusText

        if let ref = refExtracted {
            let trimmedRef = AudioSignal.trimLeadingSilence(samples: ref.samples, sampleRate: ref.sampleRate).samples
            let refSource = trimmedRef.isEmpty ? ref.samples : trimmedRef
            refWave = AudioSignal.waveform(samples: refSource, buckets: 160)
            refAlignedDurMs = Int(Double(refSource.count) * 1000.0 / Double(ref.sampleRate))
            let bothRef = AudioSignal.trimBothEnds(samples: ref.samples, sampleRate: ref.sampleRate)
            refSpanMs = bothRef.isEmpty ? ref.durationMs : Int(Double(bothRef.count) * 1000.0 / Double(ref.sampleRate))
            refWavPath = ref.wavPath
        } else if localAudio != nil {
            asrText += "（原声片段解码未完成，暂只显示录音波形）"
        } else {
            asrText += "（原声尚未缓存到本机，暂只显示录音波形）"
        }

        var alignment: WordAlignmentResult? = nil
        var matchRate: Int? = nil
        if !asr.tokens.isEmpty {
            let al = WordAligner.align(referenceWords: WordAligner.referenceWords(from: s), tokens: asr.tokens)
            alignment = al
            matchRate = al.matchRate
        }

        let tips = PronunciationTips.coachingTips(alignment: alignment, score: score, sentence: s, maxTips: 3)
        return ShadowCompareData(
            id: UUID(), recPath: rec.path,
            refWave: refWave, recWave: recWave,
            refAlignedDurMs: refAlignedDurMs, recAlignedDurMs: recAlignedDurMs,
            refActiveSpanMs: refSpanMs, recActiveSpanMs: recSpanMs,
            refWavPath: refWavPath,
            alignment: alignment, matchRate: matchRate,
            asrStatusText: asrText, tips: tips
        )
    }
}
