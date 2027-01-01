import Foundation

public struct SentenceBounds: Equatable, Sendable {
    public let startMs: Int
    public let endMs: Int
    public let isRefined: Bool
    /// 句首与前句紧贴（gap < 40ms）时为 true，播放切片施加 12ms 防爆音淡入。
    public let tightStart: Bool
    /// 句尾与后句紧贴（gap < 40ms）时为 true，播放切片施加 12ms 防爆音淡出。
    public let tightEnd: Bool

    public init(startMs: Int, endMs: Int, isRefined: Bool,
                tightStart: Bool = false, tightEnd: Bool = false) {
        self.startMs = startMs
        self.endMs = endMs
        self.isRefined = isRefined
        self.tightStart = tightStart
        self.tightEnd = tightEnd
    }

    public var durationMs: Int { max(0, endMs - startMs) }
}

/// 基于真实音频能量包络的声学句界精修器（纯信号处理、零网络/权限/模型依赖）：
/// - 输入一段包含目标句及前后邻句余量的 16k 单声道 PCM，以及字幕近似 [approxStartMs, approxEndMs)；
/// - 用 25ms RMS + 30ms 功率平滑抑制音节内部振幅抖动，提取噪声底与语音峰值自适应尺度；
/// - 在平滑 dB 曲线上检测有显著度的局部极小点（波谷底），按「离期望终点的距离 + 谷深 + 词数最低时长保护」选点；
/// - 波谷底天然位于两个声音事件之间最干净的位置，既不吞本句尾音，也不会像固定 +380ms 尾巴那样带进下一句首词或笑声。
public enum SentenceBoundaryRefiner {
    public static func refine(samples: [Float], sampleRate: Int,
                              windowStartMs: Int, approxStartMs: Int, approxEndMs: Int,
                              nextApproxStartMs: Int?, wordCount: Int,
                              lastWordStartMs: Int? = nil, lastWordText: String = "",
                              lastWordEndMs: Int? = nil, prevApproxEndMs: Int? = nil) -> SentenceBounds {
        let sr = max(8000, sampleRate)
        let windowEndMs = windowStartMs + Int(Double(samples.count) * 1000.0 / Double(sr))
        let safeA = max(windowStartMs, approxStartMs)
        let safeB = max(safeA + 120, min(windowEndMs, approxEndMs))
        let tightStartFlag = prevApproxEndMs.map { max(0, safeA - $0) < 40 } ?? false
        let tightEndFlag = nextApproxStartMs.map { max(0, $0 - (lastWordEndMs ?? safeB)) < 40 } ?? false

        // 无有效信号或窗口过短时的保守回退（绝无固定大尾巴）
        guard samples.count > sr / 4, windowEndMs - windowStartMs >= 600 else {
            let fb = fallbackBounds(windowStartMs: windowStartMs, windowEndMs: windowEndMs,
                                    a: safeA, b: safeB, na: nextApproxStartMs,
                                    tightStart: tightStartFlag, tightEnd: tightEndFlag)
            return fb
        }

        let w0 = max(windowStartMs, min(safeA, safeB) - 1700)
        let w1 = min(windowEndMs, max(safeA, safeB) + 1600)
        let winLen = max(1, Int(Double(sr) * 0.025))
        let frameCount = max(0, Int((w1 - w0) / 10))
        guard frameCount >= 20 else {
            return fallbackBounds(windowStartMs: windowStartMs, windowEndMs: windowEndMs,
                                  a: safeA, b: safeB, na: nextApproxStartMs,
                                  tightStart: tightStartFlag, tightEnd: tightEndFlag)
        }

        // 1. 计算 10ms 跳距的帧功率并做 3 点滑动平均（30ms 平滑）
        var power = [Double](repeating: 0, count: frameCount)
        let invN = 1.0 / Double(winLen)
        for i in 0..<frameCount {
            let tMs = w0 + i * 10
            let off = max(0, min(max(0, samples.count - winLen), (tMs - windowStartMs) * sr / 1000))
            var acc = 0.0
            for k in 0..<winLen {
                let v = Double(samples[off + k])
                acc += v * v
            }
            power[i] = acc * invN
        }
        var db = [Double](repeating: -120, count: frameCount)
        for i in 0..<frameCount {
            let lo = max(0, i - 1), hi = min(frameCount - 1, i + 1)
            let avg = (power[lo] + power[i] + power[hi]) / Double(hi - lo + 1)
            db[i] = 10.0 * log10(max(1e-12, avg))
        }

        let noise = percentile(db, 12)
        var coreVals: [Double] = []
        for (idx, i) in stride(from: 0, to: frameCount, by: 1).enumerated() where (w0 + i * 10) >= safeA && (w0 + i * 10) <= safeB {
            coreVals.append(db[idx])
        }
        let top = coreVals.count > 10 ? percentile(coreVals, 85) : percentile(db, 85)
        // 若整段能量几乎无起伏（纯静音/纯直流/纯稳定嗡鸣），直接走保守回退
        guard top - noise >= 5.0 else {
            return fallbackBounds(windowStartMs: windowStartMs, windowEndMs: windowEndMs,
                                  a: safeA, b: safeB, na: nextApproxStartMs,
                                  tightStart: tightStartFlag, tightEnd: tightEndFlag)
        }

        // 2. 提取局部极小点（与 ±10ms 不增、比 ±20ms 更低），按显著度过滤并去重 30ms 内相邻点
        var minima: [(t: Int, v: Double)] = []
        if frameCount > 6 {
            for i in 3..<(frameCount - 3) {
                let v = db[i]
                guard v <= db[i - 1] && v <= db[i + 1] && (v < db[i - 2] || v < db[i + 2]) else { continue }
                var lmax = -160.0, rmax = -160.0
                for j in max(0, i - 5)..<i { lmax = max(lmax, db[j]) }
                for j in (i + 1)..<min(frameCount, i + 6) { rmax = max(rmax, db[j]) }
                guard min(lmax, rmax) - v >= 2.0 || v < noise + 4.0 else { continue }
                let t = w0 + i * 10
                if let last = minima.last, t - last.t < 30 {
                    if v < last.v { minima[minima.count - 1] = (t, v) }
                } else {
                    minima.append((t, v))
                }
            }
        }

        let wc = max(1, wordCount)
        let naValid: Bool = {
            guard let na = nextApproxStartMs else { return false }
            return na > safeA + 400
        }()
        let na = nextApproxStartMs ?? 0

        // 3. 端点选择：终点上限严格在下一句起点之前（绝不使用 na+250 这类把下一句首词包进来的容差）
        // 优先使用 ASR/对齐器提供的真实末词结束时间 `lastWordEndMs`；仅在缺失时才按字符数粗估末词自然发声时长。
        let cleanLast = lastWordText.lowercased().filter { $0.isLetter }
        let estLastDur = max(150, min(460, cleanLast.count * 62 + 70))
        let realLastEnd = lastWordEndMs.flatMap { $0 > safeA ? $0 : nil }
        let lastEndEst = realLastEnd ?? ((lastWordStartMs ?? 0) + estLastDur)
        let hasLastWordHint = (realLastEnd != nil) || (lastWordStartMs != nil && cleanLast.count > 0)
        let minEnd = max(safeA + 300, safeA + Int(Double(min(wc, 24)) * 115.0))
        let expEnd = min(safeB + 60, safeA + Int(Double(min(wc, 24)) * 165.0))
        // 若已知真实词尾与下句起点，硬上限额外收紧到 0.5 * gap（数学杜绝吞下句首词）
        let gapNextCap: Int = {
            guard naValid else { return safeB + 360 }
            if let rEnd = realLastEnd, na >= rEnd {
                let halfGap = (na - rEnd) / 2
                return min(na - 20, rEnd + min(120, max(20, halfGap)))
            }
            return max(safeA + 220, na - 60)
        }()
        let hardMaxT = naValid ? max(safeA + 220, gapNextCap) : safeB + 360
        var maxT = min(safeB + 360, hardMaxT)
        if hasLastWordHint {
            maxT = min(maxT, max(safeA + 240, lastEndEst + 120))
        }
        let effMinEnd = max(safeA + 200, min(minEnd, max(safeA + 200, maxT - 30)))
        let loCand = min(effMinEnd, maxT)
        let candEnd = minima.filter { $0.t >= loCand && $0.t <= maxT && $0.t + 10 <= w1 }

        var cutB: Int
        var refined = false
        if !candEnd.isEmpty {
            refined = true
            var best = candEnd[0]
            var bestScore = Double.infinity
            let refEnd = hasLastWordHint ? min(safeB, lastEndEst + 40) : safeB
            for c in candEnd {
                let t = c.t, v = c.v
                // 晚于目标终点下刀必须重罚：宁可切在紧挨末词的静音谷，也不跳去更晚的波谷带进下一个词
                let dist = Double(abs(t - refEnd)) * (t < refEnd ? 1.0 : (hasLastWordHint ? 1.5 : 1.12))
                let latePen = hasLastWordHint && t > lastEndEst + 40 ? Double(t - (lastEndEst + 40)) * 2.0 : 0.0
                let depthPen = max(0.0, v - noise) * 16.0
                let shortPen = t < expEnd ? Double(expEnd - t) * 0.45 : 0.0
                let sc = dist + latePen + depthPen + shortPen
                if sc < bestScore { bestScore = sc; best = c }
            }
            cutB = best.t + 10
        } else {
            cutB = min(safeB + 20, naValid ? min(na - 50, gapNextCap) : safeB + 20)
            cutB = max(cutB, min(safeA + 300, naValid ? na - 50 : safeA + 300))
            if hasLastWordHint {
                cutB = min(cutB, max(safeA + 240, lastEndEst + 120))
            }
        }
        if naValid { cutB = min(cutB, na - 35) }
        cutB = min(cutB, windowEndMs)

        // 4. 起点选择（在句首附近静音谷底起播，排除前一句尾音，同时保留句首辅音）
        let prevHardFloor: Int = {
            guard let pe = prevApproxEndMs, pe < safeA else { return windowStartMs }
            let halfGap = (safeA - pe) / 2
            return max(windowStartMs, pe + halfGap)
        }()
        let startLo = max(prevHardFloor, safeA - 600)
        let candStart = minima.filter { $0.t >= startLo && $0.t <= safeA + 200 && $0.t <= cutB - 300 && $0.t >= windowStartMs }
        var cutA: Int
        if !candStart.isEmpty {
            refined = true
            var best = candStart[0]
            var bestScore = Double.infinity
            for c in candStart {
                let t = c.t, v = c.v
                let dist = Double(abs(t - safeA)) * (t < safeA ? 0.9 : 1.15)
                let depthPen = max(0.0, v - noise) * 14.0
                let sc = dist + depthPen
                if sc < bestScore { bestScore = sc; best = c }
            }
            cutA = best.t
        } else {
            cutA = max(prevHardFloor, max(0, safeA - 15))
        }

        // 5. 选定波谷后在 ±5 ms 内微吸附至最近波形过零点（Zero-Crossing），避免高电平硬切爆音
        let zcMarginSamples = max(8, sr * 5 / 1000)
        let endCapMs = naValid ? min(windowEndMs, na - 35) : windowEndMs
        let rawIdxA = max(0, min(samples.count - 1, (cutA - windowStartMs) * sr / 1000))
        let zcIdxA = AlignmentRefinement.snapSampleToZeroCrossing(
            samples: samples,
            centerIdx: rawIdxA,
            minIdx: max(0, rawIdxA - zcMarginSamples),
            maxIdx: min(samples.count - 1, rawIdxA + zcMarginSamples)
        )
        let snappedA = windowStartMs + Int((Double(zcIdxA) * 1000.0 / Double(sr)).rounded())
        cutA = max(prevHardFloor, min(cutB - 200, max(windowStartMs, snappedA)))

        let rawIdxB = max(0, min(samples.count - 1, (cutB - windowStartMs) * sr / 1000))
        let zcIdxB = AlignmentRefinement.snapSampleToZeroCrossing(
            samples: samples,
            centerIdx: rawIdxB,
            minIdx: max(0, rawIdxB - zcMarginSamples),
            maxIdx: min(samples.count - 1, rawIdxB + zcMarginSamples)
        )
        let snappedB = windowStartMs + Int((Double(zcIdxB) * 1000.0 / Double(sr)).rounded())
        cutB = max(cutA + 120, min(endCapMs, snappedB))

        cutA = max(windowStartMs, min(cutA, cutB - 240))
        if cutB - cutA < 240 {
            let roomCap = naValid ? min(windowEndMs, na - 30) : windowEndMs
            cutB = min(roomCap, cutA + 240)
            cutA = min(cutA, max(windowStartMs, cutB - 200))
        }
        guard cutB > cutA else {
            return fallbackBounds(windowStartMs: windowStartMs, windowEndMs: windowEndMs,
                                  a: safeA, b: safeB, na: nextApproxStartMs,
                                  tightStart: tightStartFlag, tightEnd: tightEndFlag)
        }
        return SentenceBounds(startMs: cutA, endMs: cutB, isRefined: refined,
                              tightStart: tightStartFlag, tightEnd: tightEndFlag)
    }

    private static func fallbackBounds(windowStartMs: Int, windowEndMs: Int,
                                       a: Int, b: Int, na: Int?,
                                       tightStart: Bool = false, tightEnd: Bool = false) -> SentenceBounds {
        let s0 = max(windowStartMs, a - 15)
        var e0 = b + 20
        if let n = na, n > a + 300 { e0 = min(e0, n - 40) }
        e0 = max(e0, min(s0 + 240, (na ?? windowEndMs) - 25))
        e0 = min(e0, windowEndMs)
        let s1 = min(s0, max(windowStartMs, e0 - 240))
        return SentenceBounds(startMs: s1, endMs: e0, isRefined: false,
                              tightStart: tightStart, tightEnd: tightEnd)
    }

    private static func percentile(_ arr: [Double], _ p: Double) -> Double {
        guard !arr.isEmpty else { return -80 }
        let s = arr.sorted()
        let pos = (Double(s.count) - 1.0) * min(100.0, max(0.0, p)) / 100.0
        let lo = Int(floor(pos)), hi = Int(ceil(pos))
        if lo == hi { return s[lo] }
        let f = pos - Double(lo)
        return s[lo] * (1 - f) + s[hi] * f
    }

    /// 在精剪片段首尾加极短线性淡化（默认 4ms），消除切点电平跳变产生的爆音/咔哒声，不改变有效发声内容
    public static func applyMicroFade(samples: [Float], sampleRate: Int, fadeMs: Double = 4) -> [Float] {
        applyAsymmetricMicroFade(samples: samples, sampleRate: sampleRate, fadeInMs: fadeMs, fadeOutMs: fadeMs)
    }

    /// 支持首尾非对称微淡化（连读紧贴边施加 10–12 ms 消除爆音，静音谷边施加 4 ms）。
    public static func applyAsymmetricMicroFade(samples: [Float], sampleRate: Int,
                                                fadeInMs: Double = 4, fadeOutMs: Double = 4) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let maxHalf = max(1, samples.count / 2)
        let nIn = fadeInMs > 0 ? max(1, min(maxHalf, Int(Double(sampleRate) * fadeInMs / 1000.0))) : 0
        let nOut = fadeOutMs > 0 ? max(1, min(maxHalf, Int(Double(sampleRate) * fadeOutMs / 1000.0))) : 0
        var out = samples
        if nIn > 0 {
            for i in 0..<nIn {
                out[i] *= Float(i) / Float(nIn)
            }
        }
        if nOut > 0 {
            for i in 0..<nOut {
                let tailIdx = samples.count - 1 - i
                out[tailIdx] *= Float(i) / Float(nOut)
            }
        }
        return out
    }
}
