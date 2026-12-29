import XCTest
@testable import ShadowCore

final class GlossAndSelectionTests: XCTestCase {
    func testPhraseSelectionStateMachine() {
        let deckWords = [WordItem(w: "Good", t: 0), WordItem(w: "morning,", t: 400), WordItem(w: "my", t: 800), WordItem(w: "friend", t: 1100)]
        var st = PhraseSelectionState()

        // 普通点击不拦截 → 走单词词卡
        XCTAssertFalse(st.handleTap(sentenceIdx: 0, wordIdx: 1, shift: false))
        XCTAssertEqual(st.count, 0)

        // Shift 连点从上次点击位置框选
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 0, shift: true))
        XCTAssertEqual(st.sorted, [0])
        XCTAssertFalse(st.canSavePhrase)
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 3, shift: true))
        XCTAssertEqual(st.sorted, [0, 1, 2, 3])
        XCTAssertTrue(st.canSavePhrase)
        XCTAssertEqual(st.phraseText(words: deckWords), "Good morning, my friend")

        // 清空再测选短语模式：两次点击框范围，第三次重开锚点，再点同锚点取消
        st.clearSelection()
        st.toggleMode()
        XCTAssertTrue(st.modeEnabled)
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 1, shift: false))
        XCTAssertEqual(st.sorted, [1])
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 3, shift: false))
        XCTAssertEqual(st.sorted, [1, 2, 3])
        // 第三次点击新词重开范围
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 0, shift: false))
        XCTAssertEqual(st.sorted, [0])
        // 点同一锚点取消
        XCTAssertTrue(st.handleTap(sentenceIdx: 0, wordIdx: 0, shift: false))
        XCTAssertEqual(st.count, 0)

        // 切换句子清空旧句选择
        _ = st.handleTap(sentenceIdx: 0, wordIdx: 0, shift: false)
        _ = st.handleTap(sentenceIdx: 1, wordIdx: 2, shift: false)
        XCTAssertEqual(st.sentenceIndex, 1)
        XCTAssertEqual(st.sorted, [2])

        // 时间范围映射
        let r = st.timeRangeMs(words: deckWords, sentenceStartMs: 10_000)
        XCTAssertNotNil(r)
        XCTAssertGreaterThan(r!.endMs, r!.startMs)
    }

    func testWordGlossEngineCoversGoodMorningAndInflections() {
        let deck = Deck.loadBundled()
        let analysis = SubtitleCoach.analyze(s: Sentence(text: "Good morning! How are you today?", startMs: 0, endMs: 2000, durMs: 2000,
                                                         words: [WordItem(w: "Good", t: 0), WordItem(w: "morning!", t: 300), WordItem(w: "How", t: 700), WordItem(w: "are", t: 1000), WordItem(w: "you", t: 1200), WordItem(w: "today?", t: 1500)], changes: [], chunks: ["Good morning"]), deck: deck)
        XCTAssertEqual(analysis.words.count, 6)
        for w in analysis.words {
            XCTAssertFalse(w.gloss.isEmpty, "词「\(w.cleanWord)」词下释义不应为空")
        }
        let mg = WordGlossEngine.shortGloss(deck: deck, token: "morning!")
        XCTAssertFalse(mg.isEmpty)
        XCTAssertEqual(WordGlossEngine.phraseGloss(deck: deck, text: "good morning"), "早上好")
        XCTAssertEqual(SubtitleCoach.shortGloss(deck: deck, token: "and"), "和")
        XCTAssertEqual(SubtitleCoach.shortGloss(deck: deck, token: "don't"), "不")
        XCTAssertEqual(SubtitleCoach.shortGloss(deck: deck, token: "went"), "去")
        XCTAssertFalse(SubtitleCoach.shortGloss(deck: deck, token: "studies").isEmpty)
        XCTAssertFalse(SubtitleCoach.shortGloss(deck: deck, token: "umbrella").isEmpty)

        // 语境微调：look like → 像，I like → 喜欢
        let lookLike = ["I", "look", "like", "a", "fool"]
        XCTAssertEqual(WordGlossEngine.contextualGloss(deck: deck, tokens: lookLike, index: 2), "像")
        XCTAssertEqual(WordGlossEngine.contextualGloss(deck: deck, tokens: ["I", "like", "it"], index: 1), "喜欢")

        // 未收录乱造词仍返回空（与既有测试契约一致）
        XCTAssertEqual(LessonBuilder.phraseGloss(deck: deck, text: "zzzunknownword"), "")
        XCTAssertGreaterThan(WordGlossEngine.curatedPhraseCount, 90)
    }
}
