import XCTest
@testable import ShadowCore

final class IntervalAndPronunciationTests: XCTestCase {

    private func s(_ text: String, _ start: Int, _ end: Int, chunks: [String] = []) -> Sentence {
        let ws = text.split(separator: " ").enumerated().map { i, w in
            WordItem(w: String(w), t: Int(i) * 220)
        }
        return Sentence(text: text, startMs: start, endMs: end, durMs: end - start,
                        words: ws, changes: [], chunks: chunks.isEmpty ? [text] : chunks)
    }

    // MARK: 1. 区间模型（连续时间 ↔ 句子索引双向统一）

    func testIntervalOverlapIncludesSentenceGapsAndBExclusive() {
        // 句间有 300ms 停顿间隙 [2000, 2300)
        let lines = [s("Hello there.", 1000, 1800), s("How are you?", 2100, 3200), s("Nice day.", 3400, 4200)]
        // A=1500（在第1句中间）, B=2300（在第2句开始后）：覆盖 0 和 1，B 排他
        let r1 = IntervalModel.loopLineRange(sentences: lines, startMs: 1500, endMs: 2300)
        XCTAssertEqual(r1?.first, 0); XCTAssertEqual(r1?.last, 1)
        // A 恰好落在第 1 句结束 1800，间隙本身不独占行，B=2100 恰好等于第 2 句 start（B 排他 -> 第 2 句不算覆盖）
        let r2 = IntervalModel.loopLineRange(sentences: lines, startMs: 1800, endMs: 2100)
        XCTAssertNil(r2)
        // 句选第 1 句到第 2 句（顺序颠倒也归一），区间包含中间 300ms 停顿
        let mapped = IntervalModel.rangeForLines(sentences: lines, first: 2, last: 1)
        XCTAssertEqual(mapped?.startMs, 2100); XCTAssertEqual(mapped?.endMs, 4200)
    }

    func testRangeForLinesNormalizesOrderAndIncludesTrailingEnd() {
        let lines = [s("A one.", 100, 800), s("B two.", 900, 1700), s("C three.", 1800, 2600)]
        let r = IntervalModel.rangeForLines(sentences: lines, first: 2, last: 1)
        XCTAssertEqual(r?.startMs, 900)
        XCTAssertEqual(r?.endMs, 2600)
        let single = IntervalModel.rangeForLines(sentences: lines, first: 1, last: 1)
        XCTAssertEqual(single?.startMs, 900); XCTAssertEqual(single?.endMs, 1700)
    }

    func testFourLoopLabelsMatchReference() {
        let lines = [s("A", 0, 900), s("B", 1000, 1900), s("C", 2000, 2900), s("D", 3000, 3900)]
        // 三句区间 0…2：标签依次为 A · 循环起点 / 循环区间 / B · 循环终点；第 4 句 nil
        XCTAssertEqual(IntervalModel.loopLabel(forIndex: 0, sentences: lines, startMs: 0, endMs: 2900), "A · 循环起点")
        XCTAssertEqual(IntervalModel.loopLabel(forIndex: 1, sentences: lines, startMs: 0, endMs: 2900), "循环区间")
        XCTAssertEqual(IntervalModel.loopLabel(forIndex: 2, sentences: lines, startMs: 0, endMs: 2900), "B · 循环终点")
        XCTAssertNil(IntervalModel.loopLabel(forIndex: 3, sentences: lines, startMs: 0, endMs: 2900))
        // 单句循环
        XCTAssertEqual(IntervalModel.loopLabel(forIndex: 1, sentences: lines, startMs: 1000, endMs: 1900), "A—B · 循环区间")
        // 显式句选锚定优先于拖动后时间重叠（句选 0…2 时微调 A 后标签起点仍是第 0 句）
        XCTAssertEqual(IntervalModel.loopLabel(forIndex: 0, sentences: lines, startMs: 800, endMs: 2900, explicitFirst: 0, explicitLast: 2), "A · 循环起点")
    }

    func testSelectionStateMachineAndLeaveLoopIfOutside() {
        var st = IntervalModel.selectionStep(anchor: nil, first: nil, last: nil, tap: 5)
        XCTAssertEqual(st.anchor, 5); XCTAssertEqual(st.first, 5); XCTAssertEqual(st.last, 5)
        st = IntervalModel.selectionStep(anchor: st.anchor, first: st.first, last: st.last, tap: 2)
        XCTAssertNil(st.anchor); XCTAssertEqual(st.first, 2); XCTAssertEqual(st.last, 5)
        let restarted = IntervalModel.selectionStep(anchor: st.anchor, first: st.first, last: st.last, tap: 7)
        XCTAssertEqual(restarted.anchor, 7); XCTAssertEqual(restarted.first, 7)

        XCTAssertFalse(IntervalModel.shouldExitLoopOnSeek(targetMs: 1000, startMs: 1000, endMs: 2000))
        XCTAssertTrue(IntervalModel.shouldExitLoopOnSeek(targetMs: 2000, startMs: 1000, endMs: 2000))
        XCTAssertTrue(IntervalModel.shouldExitLoopOnSeek(targetMs: 999, startMs: 1000, endMs: 2000))
        XCTAssertFalse(IntervalModel.shouldExitLoopOnSeek(targetMs: 0, startMs: nil, endMs: nil))
    }

    func testJumpInsideKeepsLoopOutsideClearsAndHandleDrag() {
        let inside = s("in", 1200, 1800)
        let outside = s("out", 5000, 6000)
        XCTAssertTrue(IntervalModel.shouldKeepLoopOnJump(sentence: inside, startMs: 1000, endMs: 2000))
        XCTAssertFalse(IntervalModel.shouldKeepLoopOnJump(sentence: outside, startMs: 1000, endMs: 2000))

        let movedA = IntervalModel.adjustedRange(movingA: true, newValue: 1800, currentA: 1000, currentB: 2000, minMs: 0, maxMs: 10000)
        XCTAssertEqual(movedA.startMs, 1800); XCTAssertEqual(movedA.endMs, 2000) // 保持最小 200ms 间距不翻转
        let movedB = IntervalModel.adjustedRange(movingA: false, newValue: 500, currentA: 1000, currentB: 2000, minMs: 0, maxMs: 10000)
        XCTAssertEqual(movedB.startMs, 1000); XCTAssertEqual(movedB.endMs, 1200)
        XCTAssertEqual(IntervalModel.previewTargetMs(startMs: 1000, endMs: 2000, movedStart: false), 1999)
        XCTAssertEqual(IntervalModel.previewTargetMs(startMs: 1000, endMs: 2000, movedStart: true), 1000)
    }

    func testSubtitleDelayShiftsAudioRangeAndClamps() {
        let sent = s("Hello world.", 10_000, 12_000)
        let pos = IntervalModel.audioRange(for: sent, delayMs: 250)
        XCTAssertEqual(pos.startMs, 10_250); XCTAssertEqual(pos.endMs, 12_250)
        let padded = IntervalModel.paddedRange(for: sent, leadMs: 150, tailMs: 200, delayMs: -300)
        XCTAssertEqual(padded.startMs, 9_550); XCTAssertEqual(padded.endMs, 11_900)
        XCTAssertEqual(IntervalModel.clampSubtitleDelay(1234), 1200)
        XCTAssertEqual(IntervalModel.clampSubtitleDelay(-99999), -3000)
    }

    // MARK: 2. 音频信号（去头静音、波形、excerpt、WAV 往返）

    func testTrimLeadingSilencePreservesConsonantsAndInternalPauses() {
        let sr = 16_000
        // 300ms 静音 + 弱起音(幅度0.012 RMS) + 200ms 发声 + 200ms 句中停顿 + 200ms 发声
        var samples = [Float](repeating: 0.001, count: Int(Double(sr) * 0.3))
        samples += [Float](repeating: 0.02, count: Int(Double(sr) * 0.2))
        samples += [Float](repeating: 0.001, count: Int(Double(sr) * 0.2))
        samples += [Float](repeating: 0.05, count: Int(Double(sr) * 0.2))
        let (trimmed, offset) = AudioSignal.trimLeadingSilence(samples: samples, sampleRate: sr)
        // 应在 300ms 前 40ms pre-roll 处切入，而不是裁掉第一个 0.02 的弱音
        XCTAssertGreaterThanOrEqual(offset, sr * 250 / 1000)
        XCTAssertLessThanOrEqual(offset, sr * 300 / 1000)
        let trimmedDurMs = Int(Double(trimmed.count) * 1000.0 / Double(sr))
        XCTAssertEqual(trimmedDurMs, Int(Double(samples.count) * 1000.0 / Double(sr)) - offset * 1000 / sr, accuracy: 2)
        XCTAssertEqual(trimmed.count, samples.count - offset)
        // 纯静音返回空
        let (emptyTrim, _) = AudioSignal.trimLeadingSilence(samples: [Float](repeating: 0.0005, count: sr), sampleRate: sr)
        XCTAssertTrue(emptyTrim.isEmpty)
    }

    func testWaveformBucketsAndExcerptBoundaries() {
        let sr = 16_000
        let loud = [Float](repeating: 0.5, count: sr)
        let wave = AudioSignal.waveform(samples: loud, buckets: 96)
        XCTAssertEqual(wave.count, 96)
        XCTAssertEqual(wave.first ?? 0, 0.5, accuracy: 0.001)

        let seq = (0..<sr).map { Float($0) } // 值即样本下标，方便验证精确切片
        let part = AudioSignal.excerpt(samples: seq, sampleRate: sr, startMs: 100, endMs: 200, paddingMs: 20)
        XCTAssertEqual(part.first ?? -1, Float(80 * 16))
        XCTAssertEqual(part.last ?? -1, Float(220 * 16 - 1))
        XCTAssertEqual(part.count, 140 * 16)
        // 越界裁剪安全
        let edge = AudioSignal.excerpt(samples: seq, sampleRate: sr, startMs: -50, endMs: 50_000, paddingMs: 10)
        XCTAssertEqual(edge.count, seq.count)
        XCTAssertTrue(AudioSignal.excerpt(samples: seq, sampleRate: sr, startMs: 200, endMs: 100).isEmpty)
    }

    func testWavRoundTripAndLinearResample() {
        let original = (0..<1600).map { Float(sin(Double($0) * 0.05)) * 0.4 }
        let data = AudioSignal.makeWavData(samples: original, sampleRate: 16_000)
        let parsed = AudioSignal.parseWavPCM16(data)
        XCTAssertEqual(parsed?.sampleRate, 16_000)
        XCTAssertEqual(parsed?.samples.count, original.count)
        let maxDiff = zip(original, parsed?.samples ?? []).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(maxDiff, 0.0002)
        let up = AudioSignal.resampleLinear(samples: [0, 1, 0, 1], fromRate: 16_000, toRate: 48_000)
        XCTAssertEqual(up.count, 12)
    }

    // MARK: 3. 词对齐与发音要领

    func testWordAlignmentDetectsMissingUncertainAndExtras() {
        let ref = ["How", "are", "you", "doing", "today"]
        // 漏读 are；doing 被识别成 doing 但 how 对齐正常；"today" 多重复一次 extra
        let tokens = [
            RecognizedToken(text: "how", startMs: 100, endMs: 320),
            RecognizedToken(text: "you", startMs: 500, endMs: 760),
            RecognizedToken(text: "do", startMs: 800, endMs: 980),
            RecognizedToken(text: "today", startMs: 1000, endMs: 1250),
            RecognizedToken(text: "today", startMs: 1280, endMs: 1520)
        ]
        let r = WordAligner.align(referenceWords: ref, tokens: tokens)
        XCTAssertEqual(r.words.count, 5)
        XCTAssertEqual(r.words[0].status, .matched)
        XCTAssertEqual(r.words[0].audioRange?.startMs, 100)
        XCTAssertEqual(r.words[1].status, .missing)
        XCTAssertNil(r.words[1].audioRange) // 漏读不绑邻近词区间防串词
        XCTAssertEqual(r.words[3].status, .uncertain)
        XCTAssertEqual(r.words[3].recognizedText, "do")
        XCTAssertEqual(r.extras.count, 1)
        XCTAssertTrue(r.extras.allSatisfy { $0.text == "today" })
        XCTAssertGreaterThan(r.matchRate, 0)
        XCTAssertLessThan(r.matchRate, 100)
        // 缩略与大小写标点归一
        XCTAssertEqual(WordAligner.normalize("It's"), WordAligner.normalize("it’s"))
    }

    func testCoachingTipsLinkSpellingAndSentenceChanges() {
        var sent = s("Thank you for coming", 0, 1200)
        sent.changes = [ChangeItem(type: "弱读", from: "for", to: "fer", hint: "for 弱读成 /fər/，一带而过")]
        let al = WordAligner.align(referenceWords: ["Thank", "you", "for", "coming"],
                                   tokens: [RecognizedToken(text: "thank", startMs: 10, endMs: 300),
                                            RecognizedToken(text: "you", startMs: 320, endMs: 560),
                                            RecognizedToken(text: "coming", startMs: 700, endMs: 1100)])
        let tips = PronunciationTips.coachingTips(alignment: al, score: nil, sentence: sent, maxTips: 3)
        XCTAssertFalse(tips.isEmpty)
        XCTAssertTrue(tips.contains { $0.contains("for") })
        XCTAssertNotNil(PronunciationTips.wordSpellingHint(for: "think"))
        XCTAssertNotNil(PronunciationTips.wordSpellingHint(for: "wanted"))
        XCTAssertNotNil(PronunciationTips.articulationHint(for: "θ"))
        // 全匹配且无 score 时给鼓励性波形建议
        let perfect = WordAligner.align(referenceWords: ["Hi", "there"],
                                        tokens: [RecognizedToken(text: "hi", startMs: 0, endMs: 200),
                                                 RecognizedToken(text: "there", startMs: 220, endMs: 450)])
        XCTAssertEqual(perfect.matchRate, 100)
        XCTAssertFalse(PronunciationTips.coachingTips(alignment: perfect, score: nil, sentence: sent).isEmpty)
    }

    func testStudyPrefsDecodeLegacyJSONWithNewDefaults() throws {
        let legacy = Data(#"{"defaultSubtitleMode":"english","fontSize":30,"defaultSpeed":0.9,"pauseOnWordLookup":true,"readerShowGloss":true,"lessonSpeechRate":170}"#.utf8)
        let p = try JSONDecoder().decode(StudyPrefs.self, from: legacy)
        XCTAssertEqual(p.subtitleDelayMs, 0)
        XCTAssertFalse(p.autoAdvanceSentence)
        XCTAssertEqual(p.fontSize, 30)
        let encoded = try JSONEncoder().encode(StudyPrefs(subtitleDelayMs: 200, autoAdvanceSentence: true))
        let round = try JSONDecoder().decode(StudyPrefs.self, from: encoded)
        XCTAssertEqual(round.subtitleDelayMs, 200)
    }
}
