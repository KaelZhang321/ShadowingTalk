import XCTest
@testable import ShadowCore

final class SentenceBoundaryTests: XCTestCase {
    private let sr = 16_000

    /// 构造背景低噪 + 多个带轻微幅度起伏的合成语音段（每段内部有 5Hz 调制模拟音节包络）
    private func makePCM(durationMs: Int, bursts: [(Int, Int, Double)]) -> [Float] {
        let n = durationMs * sr / 1000
        var out = [Float](repeating: 0, count: n)
        // -50dBFS 底噪（确定性伪随机）
        var seed: UInt64 = 12345
        for i in 0..<n {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let u = Double(Int64(bitPattern: seed >> 32) % 2000) / 2000.0
            out[i] = Float(u * 0.003)
        }
        for (a, b, amp) in bursts {
            let i0 = max(0, a * sr / 1000), i1 = min(n, b * sr / 1000)
            for i in i0..<i1 {
                let t = Double(i - i0) / Double(sr)
                // 音节调幅（约 4.5Hz）+ 基频谐波，模拟真实人声能量起伏
                let mod = 0.75 + 0.25 * sin(2 * .pi * 4.5 * t)
                let s = sin(2 * .pi * 210 * t) + 0.5 * sin(2 * .pi * 420 * t)
                out[i] = Float(amp * mod * s * 0.65)
            }
        }
        return out
    }

    func testEndCutFallsInValleyBeforeNextSentence() {
        let pcm = makePCM(durationMs: 4000, bursts: [(1000, 2200, 0.35), (2500, 3200, 0.35)])
        let b = SentenceBoundaryRefiner.refine(samples: pcm, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 1020, approxEndMs: 2240,
                                               nextApproxStartMs: 2480, wordCount: 5)
        XCTAssertLessThan(b.startMs, 1020)
        XCTAssertGreaterThanOrEqual(b.startMs, 920)
        XCTAssertGreaterThanOrEqual(b.endMs, 2205) // 不吞掉本句末段发声
        XCTAssertLessThan(b.endMs, 2490)            // 严格在下一句发声（2500ms）之前结束，绝无 +380ms 尾巴
    }

    func testNarrowValleyBeforeLoudNextBurstProtectsLastWord() {
        // 末词在 1100ms 结束，之后只有约 40ms 窄静音缝，紧接响亮的笑声/下一句（1140–2000ms）
        let pcm = makePCM(durationMs: 2600, bursts: [(400, 900, 0.30), (930, 1100, 0.36), (1140, 2000, 0.36)])
        let b = SentenceBoundaryRefiner.refine(samples: pcm, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 420, approxEndMs: 1150,
                                               nextApproxStartMs: nil, wordCount: 4)
        XCTAssertLessThan(b.endMs, 1142) // 绝不能跑进 1140ms 开始的下一发声块
        XCTAssertGreaterThan(b.endMs, 1090) // 也不能切在末词之前
        // 起点在 400ms 首段或 930ms 前的静音谷中，且区间完整覆盖到末词附近
        XCTAssertLessThan(b.startMs, 600)
    }

    func testApproxBInsideWidePauseNeverReachesNextSpeech() {
        let pcm = makePCM(durationMs: 4000, bursts: [(500, 1700, 0.35), (2600, 3400, 0.35)])
        let b = SentenceBoundaryRefiner.refine(samples: pcm, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 520, approxEndMs: 2300,
                                               nextApproxStartMs: 2500, wordCount: 6)
        XCTAssertGreaterThanOrEqual(b.endMs, 1690)
        XCTAssertLessThan(b.endMs, 2590) // 宽谷内任意点都在下一句之前，绝不能延伸到 2600ms 下一句
        XCTAssertLessThan(b.startMs, 510)
        XCTAssertGreaterThanOrEqual(b.startMs, 400)
    }

    func testPreviousSentenceTailExcludedAtStart() {
        let pcm = makePCM(durationMs: 3200, bursts: [(300, 950, 0.36), (1200, 2300, 0.35)])
        let b = SentenceBoundaryRefiner.refine(samples: pcm, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 1100, approxEndMs: 2250,
                                               nextApproxStartMs: 2800, wordCount: 5)
        XCTAssertGreaterThanOrEqual(b.startMs, 945)  // 不包含 950ms 之前的前一句人声
        XCTAssertLessThanOrEqual(b.startMs, 1205)     // 也不迟于本句起音
        XCTAssertLessThan(b.endMs, 2750)
    }

    func testPureSilenceAndTinyInputFallback() {
        let silent = [Float](repeating: 0, count: sr * 3)
        let b = SentenceBoundaryRefiner.refine(samples: silent, sampleRate: sr, windowStartMs: 1000,
                                               approxStartMs: 1200, approxEndMs: 1800,
                                               nextApproxStartMs: 1900, wordCount: 3)
        XCTAssertGreaterThanOrEqual(b.startMs, 1000)
        XCTAssertLessThanOrEqual(b.endMs, 4000)
        XCTAssertGreaterThanOrEqual(b.durationMs, 200)

        let tiny = [Float](repeating: 0.1, count: 100)
        let t = SentenceBoundaryRefiner.refine(samples: tiny, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 10, approxEndMs: 30,
                                               nextApproxStartMs: nil, wordCount: 1)
        XCTAssertGreaterThan(t.durationMs, 0)
        XCTAssertGreaterThanOrEqual(t.startMs, 0)
    }

    func testMicroFadeOnlyTouchesEdges() {
        let pcm = [Float](repeating: 0.8, count: 1600) // 100ms @16k
        let out = SentenceBoundaryRefiner.applyMicroFade(samples: pcm, sampleRate: sr, fadeMs: 4)
        XCTAssertEqual(out.count, pcm.count)
        XCTAssertEqual(out[0], 0, accuracy: 1e-6)
        XCTAssertEqual(out[out.count - 1], 0, accuracy: 1e-5)
        // 4ms = 64 采样，100..1500 远离淡化区保持原值
        for i in stride(from: 100, to: 1500, by: 25) {
            XCTAssertEqual(out[i], 0.8, accuracy: 1e-6)
        }
    }

    func testTightSentenceRangeRemovesFixedPadding() {
        let s = Sentence(text: "I'm an author.", startMs: 76992, endMs: 78333, durMs: 1341, words: [], changes: [], chunks: [])
        // 下一句紧贴（endMs == next.startMs）：绝不能把下一句开头包进来
        let tight = IntervalModel.tightSentenceRange(for: s, delayMs: 0, nextStartMs: 78333)
        XCTAssertLessThan(tight.endMs, 78333)
        XCTAssertGreaterThanOrEqual(tight.startMs, 76970) // 不再有 220ms 句头 padding
        // 句间有大间隔：终点只允许最多 15ms 缓冲，严禁 380ms 大尾巴
        let isolated = IntervalModel.tightSentenceRange(for: s, delayMs: 0, nextStartMs: 85000)
        XCTAssertEqual(isolated.endMs, 78333 + 15)
    }
}
