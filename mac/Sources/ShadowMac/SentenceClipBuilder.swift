import Foundation
import ShadowCore

struct ExactSentenceClip: Sendable {
    let wavURL: URL
    let cutStartMs: Int
    let cutEndMs: Int
    let isRefined: Bool
    var durationMs: Int { max(0, cutEndMs - cutStartMs) }
}

private struct ExactClipMeta: Codable {
    let cutStartMs: Int
    let cutEndMs: Int
    let isRefined: Bool
}

/// 把句子从本机缓存音频中「物理精剪」为独立 WAV 片段：
/// 先解码句界附近窗口 PCM 并用 SentenceBoundaryRefiner 定位真实声学波谷边界，
/// 再只保留 [cutStartMs, cutEndMs) 的精确采样写成本地 WAV 文件（带 4ms 防爆音淡化与磁盘缓存）。
/// 播放这个 WAV 文件时，文件末尾就是最后一个采样，物理上不可能多出下一句的词或笑声。
actor SentenceClipBuilder {
    static let shared = SentenceClipBuilder()

    private var mem: [String: ExactSentenceClip] = [:]
    private var inflight: [String: Task<ExactSentenceClip?, Never>] = [:]

    func build(source: URL, approxA: Int, approxB: Int, nextA: Int?, wordCount: Int,
               lastWordStartAbsMs: Int? = nil, lastWordText: String = "",
               lastWordEndAbsMs: Int? = nil, prevEndAbsMs: Int? = nil) async -> ExactSentenceClip? {
        let a = max(0, approxA)
        let b = max(a + 200, approxB)
        var h: UInt64 = 1469598103934665603
        let lwKey = lastWordStartAbsMs.map { "\($0)_\(lastWordEndAbsMs ?? -1)_\(lastWordText)" } ?? "nil"
        let raw = "\(source.path)|sbv6|\(a)|\(b)|\(prevEndAbsMs ?? -1)|\(nextA ?? -1)|\(min(max(1, wordCount), 200))|\(lwKey)"
        for byte in raw.utf8 { h = (h ^ UInt64(byte)) &* 1099511628211 }
        let key = String(format: "sc_%016llx", h)

        let dir = ClipExtractor.clipsDir("sent_clips")
        let wavURL = dir.appendingPathComponent("\(key).wav")

        if let hit = mem[key], FileManager.default.fileExists(atPath: hit.wavURL.path) {
            return hit
        }
        if let m = AppDatabase.shared.loadState("clipmeta_" + key, as: ExactClipMeta.self),
           m.cutEndMs > m.cutStartMs,
           let attrs = try? FileManager.default.attributesOfItem(atPath: wavURL.path),
           let sz = attrs[.size] as? Int, sz > 200 {
            let c = ExactSentenceClip(wavURL: wavURL, cutStartMs: m.cutStartMs, cutEndMs: m.cutEndMs, isRefined: m.isRefined)
            mem[key] = c
            return c
        }
        if let task = inflight[key] { return await task.value }

        let task = Task<ExactSentenceClip?, Never> {
            do {
                let w0 = max(0, a - 1700)
                let w1 = min(max(b + 1600, w0 + 2500), w0 + 54_000)
                let extracted = try await ClipExtractor.extract16kMono(
                    source: source, startMs: w0, endMs: w1, cacheKey: "sentwin_\(key)"
                )
                let sr = extracted.sampleRate
                let bounds = SentenceBoundaryRefiner.refine(
                    samples: extracted.samples, sampleRate: sr,
                    windowStartMs: w0, approxStartMs: a, approxEndMs: b,
                    nextApproxStartMs: nextA, wordCount: wordCount,
                    lastWordStartMs: lastWordStartAbsMs, lastWordText: lastWordText,
                    lastWordEndMs: lastWordEndAbsMs, prevApproxEndMs: prevEndAbsMs
                )
                let s0 = max(0, min(extracted.samples.count, (bounds.startMs - w0) * sr / 1000))
                let s1 = max(s0 + 1, min(extracted.samples.count, (bounds.endMs - w0) * sr / 1000))
                guard s1 > s0 else { return nil }
                let slice = Array(extracted.samples[s0..<s1])
                let fadeIn: Double = bounds.tightStart ? 12.0 : 4.0
                let fadeOut: Double = bounds.tightEnd ? 12.0 : 4.0
                let faded = SentenceBoundaryRefiner.applyAsymmetricMicroFade(
                    samples: slice, sampleRate: sr, fadeInMs: fadeIn, fadeOutMs: fadeOut
                )
                try AudioSignal.makeWavData(samples: faded, sampleRate: sr).write(to: wavURL, options: .atomic)
                let meta = ExactClipMeta(cutStartMs: bounds.startMs, cutEndMs: bounds.endMs, isRefined: bounds.isRefined)
                AppDatabase.shared.saveState("clipmeta_" + key, meta)
                Self.prune(directory: dir, keep: 500)
                return ExactSentenceClip(wavURL: wavURL, cutStartMs: bounds.startMs,
                                         cutEndMs: bounds.endMs, isRefined: bounds.isRefined)
            } catch {
                return nil
            }
        }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        if let r = result { mem[key] = r }
        return result
    }

    private nonisolated static func prune(directory: URL, keep: Int) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let wavs = files.filter { $0.pathExtension == "wav" }
        guard wavs.count > keep else { return }
        let sorted = wavs.map { u -> (URL, Date) in
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return (u, d)
        }.sorted { $0.1 > $1.1 }
        for (u, _) in sorted.dropFirst(keep) {
            try? FileManager.default.removeItem(at: u)
            try? FileManager.default.removeItem(at: u.deletingPathExtension().appendingPathExtension("json"))
        }
    }
}
