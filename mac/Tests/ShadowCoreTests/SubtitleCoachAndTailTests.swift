import XCTest
@testable import ShadowCore

final class SubtitleCoachAndTailTests: XCTestCase {
    private let sr = 16_000

    private func makePCM(durationMs: Int, bursts: [(Int, Int, Double)]) -> [Float] {
        let n = durationMs * sr / 1000
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = 0.0008 }
        for (a, b, amp) in bursts {
            let i0 = max(0, a * sr / 1000), i1 = min(n, b * sr / 1000)
            for i in i0..<i1 {
                let t = Double(i - i0) / Double(sr)
                out[i] = Float(amp * (0.8 + 0.2 * sin(2 * .pi * 4.2 * t)) * (sin(2 * .pi * 220 * t) + 0.4 * sin(2 * .pi * 440 * t)))
            }
        }
        return out
    }

    // 1. 短句尾界：短句发声结束后紧接下一短句，且 approxEnd 偏大时绝不把下一短句首词包进来
    func testShortSentenceNeverSwallowsNextFirstWordWithLateApproxEnd() {
        // 短句 "I know." 发声 1000–1320ms；下一句首词 "You" 1380–1650ms、次词 "too" 1680ms；
        // 字幕 approxEnd 与 nextStart 均被高估到 1660/1720ms，导致旧算法在 1660ms 波谷下刀把 "You" 整词包进来。
        let pcm = makePCM(durationMs: 3200, bursts: [(1000, 1320, 0.35), (1380, 1650, 0.35), (1680, 2100, 0.35)])
        let b = SentenceBoundaryRefiner.refine(
            samples: pcm, sampleRate: sr, windowStartMs: 0,
            approxStartMs: 990, approxEndMs: 1660, nextApproxStartMs: 1720,
            wordCount: 2, lastWordStartMs: 1110, lastWordText: "know."
        )
        XCTAssertGreaterThan(b.endMs, 1300, "不能吞掉本句末词尾部")
        XCTAssertLessThan(b.endMs, 1380, "短句末尾绝不能多吃下一短句首词")
    }

    // 2. 下一首词时间戳本身偏晚时（nextStart 偏晚），末词结束时间仍受词长估算上限约束
    func testShortSentenceTailCapEvenWhenNextStartIsLate() {
        let pcm = makePCM(durationMs: 3000, bursts: [(1000, 1340, 0.35), (1640, 2400, 0.35)])
        let b = SentenceBoundaryRefiner.refine(
            samples: pcm, sampleRate: sr, windowStartMs: 0,
            approxStartMs: 990, approxEndMs: 1580, nextApproxStartMs: 1620,
            wordCount: 2, lastWordStartMs: 1180, lastWordText: "you."
        )
        // "you." 估算发声结束约 1180+210=1390，最多允许 +120ms 尾音 = 1510，绝不能拖到 1640ms 下一词
        XCTAssertGreaterThan(b.endMs, 1300)
        XCTAssertLessThan(b.endMs, 1580)
    }

    // 3. 在线流回退区间 tightSentenceRange 有词级时间时按末词估算收紧
    func testTightSentenceRangeUsesLastWordTimingWhenAvailable() {
        var ws: [WordItem] = []
        ws.append(WordItem(w: "Yes.", t: 0))
        let s = Sentence(text: "Yes.", startMs: 5000, endMs: 5680, durMs: 680, words: ws, changes: [], chunks: [])
        let tight = IntervalModel.tightSentenceRange(for: s, delayMs: 0, nextStartMs: nil)
        // Yes 估算时长约 190ms，尾垫 100ms → 终点约 5310ms，而不是 5695ms
        XCTAssertLessThan(tight.endMs, 5400)
        XCTAssertGreaterThanOrEqual(tight.endMs, 5220)
    }

    // 4. 图例与配图规则：predator and → 绿浪线连读；and prey → and 尾字母 d 标红
    func testZootopiaExampleLinkingAndUnreleasedRedLetter() {
        let deck = Deck.loadBundled()
        let tokens = ["Now,", "predator", "and", "prey", "live", "in", "harmony."]
        let words = tokens.enumerated().map { WordItem(w: $0.element, t: $0.offset * 400) }
        let s = Sentence(text: "Now, predator and prey live in harmony.",
                         startMs: 0, endMs: 2800, durMs: 2800, words: words, changes: [], chunks: [], zh: "")
        let a = SubtitleCoach.analyze(s: s, deck: deck)
        // predator + and 辅音 r 接元音 a → 绿色连读浪线
        XCTAssertTrue(a.words[1].linkUnderline, "predator 应带绿浪线")
        XCTAssertTrue(a.words[2].linkUnderline, "and 应带绿浪线")
        // and + prey：d 后紧跟辅音 p → 失去爆破，d 标红
        XCTAssertEqual(a.words[2].unreleasedSuffixLen, 1, "and 末尾 d 应标红")
        // 不连贯的纯元音词间不乱标连读
        XCTAssertFalse(a.words[5].linkUnderline && a.words[4].linkUnderline && a.words[6].linkUnderline)
        // 实词关键词标绿（live 在列）
        XCTAssertTrue(a.words[4].isKeyWord)
        // 词下释义有内容（predator 词库有释义，and 走常用词兜底）
        XCTAssertFalse(a.words[1].gloss.isEmpty)
        XCTAssertFalse(a.words[2].gloss.isEmpty)
        // 图例齐全
        XCTAssertGreaterThanOrEqual(a.legend.count, 4)
    }

    // 5. changes 字段映射：同化 → 紫色线，连读 → 绿浪线，失去爆破 → 红字
    func testChangesMappingToUnderlineColors() {
        let words = ["Success", "is", "sweet.", "Did", "you", "eat", "it?"].enumerated().map { WordItem(w: $0.element, t: $0.offset * 400) }
        let changes = [
            ChangeItem(type: "连读", from: "Success is", to: "", hint: "辅音+元音连读"),
            ChangeItem(type: "同化", from: "Did you", to: "", hint: "did you → didja"),
        ]
        let s = Sentence(text: "Success is sweet. Did you eat it?", startMs: 0, endMs: 3000, durMs: 3000,
                         words: words, changes: changes, chunks: [])
        let a = SubtitleCoach.analyze(s: s, deck: Deck())
        XCTAssertTrue(a.words[0].linkUnderline && a.words[1].linkUnderline)
        XCTAssertTrue(a.words[3].purpleUnderline && a.words[4].purpleUnderline, "同化 Did you 应为紫线")
        XCTAssertTrue(a.spans.contains { $0.kind == .assimilation && $0.startWord == 3 && $0.endWord == 4 })
    }

    // 6. 词下中文不超短、不空成大片占位：普通词库词与常用功能词都能给短释义
    func testShortGlossForCommonAndDeckWords() {
        let deck = Deck.loadBundled()
        let g1 = SubtitleCoach.shortGloss(deck: deck, token: "predator")
        XCTAssertFalse(g1.isEmpty)
        XCTAssertLessThanOrEqual(g1.count, 8)
        XCTAssertEqual(SubtitleCoach.shortGloss(deck: deck, token: "and"), "和")
        XCTAssertFalse(SubtitleCoach.shortGloss(deck: deck, token: "in").isEmpty)
    }

    // 7. 精讲三块数据：重点单词（带音标/释义/词根）、整句语法（译文/意群/语法点）、连读（图例+逐项说明）
    func testThreeLessonBlocksBuiltOffline() {
        let deck = Deck.loadBundled()
        let s = Sentence(text: "If an animal sees a predator coming, it learns to survive.",
                         startMs: 0, endMs: 4000, durMs: 4000,
                         words: "If an animal sees a predator coming, it learns to survive.".split(separator: " ").enumerated().map { WordItem(w: String($0.element), t: $0.offset * 300) },
                         changes: [ChangeItem(type: "连读", from: "an animal", to: "", hint: "辅音+元音连读")],
                         chunks: ["If an animal"], zh: "如果动物看到天敌靠近，它就会学会生存。")
        let key = SubtitleCoach.keyWordLessons(deck: deck, s: s, courseSentences: [s])
        XCTAssertFalse(key.isEmpty)
        XCTAssertTrue(key.contains { $0.word.lowercased().contains("predator") })
        if let pk = key.first(where: { $0.word.lowercased().contains("predator") }) {
            XCTAssertFalse(pk.meaning.isEmpty)
        }

        let grammar = SubtitleCoach.grammarLesson(deck: deck, s: s)
        XCTAssertFalse(grammar.lines.isEmpty)
        XCTAssertTrue(grammar.isFullTranslation)
        XCTAssertFalse(grammar.chunks.isEmpty)

        let liaison = SubtitleCoach.liaisonLesson(deck: deck, s: s)
        XCTAssertGreaterThanOrEqual(liaison.legend.count, 4)
        XCTAssertTrue(liaison.spans.contains { $0.kind == .linking })
    }

    // 9. 极短虚词句（如 How are you?）重点单词兜底不返回空板块，且词下短释义仍可用
    func testKeyWordFallbackForShortFunctionSentence() {
        let deck = Deck.loadBundled()
        let s = Sentence(text: "How are you?", startMs: 0, endMs: 1000, durMs: 1000,
                         words: [WordItem(w: "How", t: 0), WordItem(w: "are", t: 200), WordItem(w: "you", t: 400)],
                         changes: [], chunks: ["How are you"], zh: "")
        let items = SubtitleCoach.keyWordLessons(deck: deck, s: s, courseSentences: [s])
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.contains { $0.glossShort == "你" })
    }

    // 8. 第2遍中文字幕就绪闸门策略：非100LS/非第2遍/已就绪/用户显式放行均不拦截
    func testZhSubtitleGatePolicy() {
        XCTAssertTrue(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .ls100, lsStage: .zhSubtitle, zhReadyCount: 2, zhTotalCount: 6, allowEarly: false))
        XCTAssertFalse(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .ls100, lsStage: .zhSubtitle, zhReadyCount: 6, zhTotalCount: 6, allowEarly: false))
        XCTAssertFalse(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .ls100, lsStage: .zhSubtitle, zhReadyCount: 0, zhTotalCount: 6, allowEarly: true))
        XCTAssertFalse(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .ls100, lsStage: .enSubtitle, zhReadyCount: 0, zhTotalCount: 6, allowEarly: false))
        XCTAssertFalse(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .sevenStep, lsStage: .zhSubtitle, zhReadyCount: 0, zhTotalCount: 6, allowEarly: false))
        XCTAssertFalse(ModePolicy.shouldHoldForZhSubtitles(sessionMode: .ls100, lsStage: .zhSubtitle, zhReadyCount: 0, zhTotalCount: 0, allowEarly: false))
    }

    func testSpeechTimingTightGapConfirmsAndPauseSuppressesLiaison() {
        // 紧连：climb up / an hour 词间间隔 10ms → 连读确认；停顿：an ‖ hour 间隔 160ms → 抑制连读并标停顿
        let tightTokens = ["climb", "up"]
        let tightWords = [
            WordItem(w: "climb", t: 0, e: 250),
            WordItem(w: "up", t: 260, e: 420)
        ]
        let tightS = Sentence(text: "climb up", startMs: 0, endMs: 500, durMs: 500, words: tightWords, changes: [], chunks: [])
        let tight = SubtitleCoach.analyze(s: tightS, deck: Deck())
        XCTAssertTrue(tight.words[0].linkUnderline && tight.words[1].linkUnderline, "紧连应保留连读浪线")
        XCTAssertTrue(tight.audioCalibrated)
        XCTAssertEqual(tight.tightLinkCount, 1)
        XCTAssertEqual(tight.pauseCount, 0)
        let linkSpan = tight.spans.first { $0.kind == .linking }
        XCTAssertNotNil(linkSpan)
        XCTAssertGreaterThanOrEqual(linkSpan?.confidence ?? 0, 0.9, "紧连应提升置信度")
        XCTAssertTrue(linkSpan?.evidence.contains("10ms") ?? false, "证据应含真实间隔")
        XCTAssertFalse(tight.words[0].pauseAfter)
        XCTAssertEqual(tight.words[0].gapAfterMs, 10)
        XCTAssertEqual(tight.words[0].speechDurMs, 250)

        // 明显停顿（160ms）：an 与 hour 之间不连读，并标出停顿标记
        let pauseWords = [
            WordItem(w: "an", t: 0, e: 180),
            WordItem(w: "hour", t: 340, e: 600)
        ]
        let pauseS = Sentence(text: "an hour", startMs: 0, endMs: 700, durMs: 700, words: pauseWords, changes: [], chunks: [])
        let paused = SubtitleCoach.analyze(s: pauseS, deck: Deck())
        XCTAssertFalse(paused.words[0].linkUnderline, "跨停顿不应标连读")
        XCTAssertFalse(paused.words[1].linkUnderline, "跨停顿不应标连读")
        XCTAssertTrue(paused.words[0].pauseAfter, "应标出停顿断点")
        XCTAssertEqual(paused.words[0].gapAfterMs, 160)
        XCTAssertEqual(paused.pauseCount, 1)
        XCTAssertTrue(paused.spans.allSatisfy { $0.kind != .linking }, "跨停顿不应生成连读 span")
        XCTAssertTrue(paused.words[0].audioEvidence.contains("停顿"), "应记录语音停顿证据")

        // 无 e 的旧语料：不采信时间、不得误抑制原有连读
        let oldS = Sentence(text: "an hour", startMs: 0, endMs: 600, durMs: 600,
                            words: [WordItem(w: "an", t: 0), WordItem(w: "hour", t: 300)], changes: [], chunks: [])
        let legacy = SubtitleCoach.analyze(s: oldS, deck: Deck())
        XCTAssertFalse(legacy.audioCalibrated, "无词尾时间不应声称语音校准")
        XCTAssertTrue(legacy.words[0].linkUnderline && legacy.words[1].linkUnderline, "旧语料回退规则仍应标连读")
        XCTAssertFalse(legacy.words[0].pauseAfter)
    }

    func testSpeechTimingDetectsShortWeakFunctionWord() {
        // I / can / do / it：can 仅 45ms，明显短于本句语速预期 → 自动标语音弱读
        let words = [
            WordItem(w: "I", t: 0, e: 120),
            WordItem(w: "can", t: 120, e: 165),
            WordItem(w: "do", t: 165, e: 285),
            WordItem(w: "it", t: 285, e: 405)
        ]
        let s = Sentence(text: "I can do it", startMs: 0, endMs: 500, durMs: 500, words: words, changes: [], chunks: [])
        let a = SubtitleCoach.analyze(s: s, deck: Deck())
        XCTAssertTrue(a.audioCalibrated)
        XCTAssertTrue(a.words[1].weakUnderline, "超短虚词 can 应标语音弱读")
        XCTAssertTrue(a.words[1].audioEvidence.contains("语音弱读：实际仅 45ms"), "应写明实际时长：\(a.words[1].audioEvidence)")
        XCTAssertTrue(a.spans.contains { $0.kind == .weakForm && $0.startWord == 1 && $0.confidence >= 0.85 })
        XCTAssertFalse(a.words[2].weakUnderline, "正常时长的 do 不应误标弱读")
    }

    func testCmuPhonemeRulesFixSilentEComingAndYGlide() {
        let tokens = ["Going", "to", "like", "the", "apple", "and", "an", "hour", "this", "use", "did", "use", "this", "year", "large", "building", "climb", "up"]
        let words = tokens.enumerated().map { WordItem(w: $0.element, t: $0.offset * 300) }
        let s = Sentence(text: tokens.joined(separator: " "), startMs: 0, endMs: 6000, durMs: 6000, words: words, changes: [], chunks: [])
        let a = SubtitleCoach.analyze(s: s, deck: Deck())
        // going 结尾是 /ŋ/ 不是 /g/：going to 不应标 g 失去爆破
        XCTAssertEqual(a.words[0].unreleasedLetterIndices, [], "going 结尾 /ŋ/ 不应标红 g")
        // like 结尾是 /k/：like to 标红 k（不是哑音 e）
        XCTAssertEqual(a.words[2].unreleasedLetterIndices, [2], "like 应只标红 k")
        // the 以元音结尾，the apple 不应误标辅元连读
        XCTAssertFalse(a.words[3].linkUnderline, "the 结尾是元音，不应误标辅元连读")
        // an hour：hour 首音是元音 /aʊ/，an~hour 连读
        XCTAssertTrue(a.words[6].linkUnderline && a.words[7].linkUnderline, "an hour 应标连读")
        // use 首音是 /j/ 辅音：this use 不连读；did use 发生 d+j 同化
        XCTAssertFalse(a.words[8].linkUnderline, "use 首音为 /j/，this use 不应标辅元连读")
        XCTAssertTrue(a.words[10].purpleUnderline && a.words[11].purpleUnderline, "did use 应标 d+j 同化")
        XCTAssertTrue(a.words[12].purpleUnderline && a.words[13].purpleUnderline, "this year 应标 s+j 同化")
        // large 结尾 /dʒ/，climb 结尾 /m/：都不应误标失去爆破
        XCTAssertEqual(a.words[14].unreleasedLetterIndices, [], "large 结尾 /dʒ/ 不应标红 g")
        XCTAssertEqual(a.words[16].unreleasedLetterIndices, [], "climb 结尾 /m/ 不应标红 b")
        // climb up 辅音 /m/ + 元音连读
        XCTAssertTrue(a.words[16].linkUnderline && a.words[17].linkUnderline, "climb up 应标连读")
    }
}
