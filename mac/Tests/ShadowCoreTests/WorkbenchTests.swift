import XCTest
@testable import ShadowCore

final class WorkbenchTests: XCTestCase {

    private func sampleSentence() -> Sentence {
        Sentence(text: "How are you getting on with your new school?",
                 startMs: 28442, endMs: 32100, durMs: 3658,
                 words: [WordItem(w: "How", t: 0), WordItem(w: "are", t: 120), WordItem(w: "you", t: 240)],
                 changes: [ChangeItem(type: "连读", from: "getting on", to: "gettin'on", hint: "辅元连读")],
                 chunks: ["How are you", "getting on with", "your new school"])
    }

    private func pool() -> [Sentence] {
        let s0 = sampleSentence()
        let s1 = Sentence(text: "How do you like the new school library?", startMs: 33000, endMs: 35800, durMs: 2800,
                          words: [], changes: [], chunks: ["How do you like", "the new school library"])
        let s2 = Sentence(text: "School life teaches you how to learn.", startMs: 36200, endMs: 38900, durMs: 2700,
                          words: [], changes: [], chunks: ["School life", "teaches you"])
        return [s0, s1, s2]
    }

    func testPhraseBookReviewCycleAndPersistence() {
        let deck = Deck.loadBundled()
        XCTAssertFalse(LessonBuilder.phraseGloss(deck: deck, text: "in fact").isEmpty)
        XCTAssertEqual(LessonBuilder.phraseGloss(deck: deck, text: "zzzunknownword"), "")
        let b = PhraseBook()
        let today = Dates.daysFromCivil(2026, 12, 28)
        let (id1, new1) = b.add(english: "getting on with", chinese: "与……相处进展", vid: "v1", courseTitle: "课", sec: 1, si: 0,
                                startMs: 100, endMs: 2000, today: today)
        let (_, new2) = b.add(english: "getting on with", chinese: "与……相处进展", vid: "v1", courseTitle: "课", sec: 1, si: 0,
                              startMs: 100, endMs: 2000, today: today)
        XCTAssertTrue(new1); XCTAssertFalse(new2)
        XCTAssertEqual(b.size, 1)
        XCTAssertEqual(b.dueCount(today), 1) // 新收藏立即进入待复习
        b.markReview(id: id1, remembered: true, today: today)
        XCTAssertEqual(b.items[id1]?.nextReviewDay, today + 1)
        XCTAssertEqual(b.dueCount(today), 0)
        XCTAssertEqual(b.dueCount(today + 1), 1)

        b.markReview(id: id1, remembered: true, today: today + 1)
        XCTAssertEqual(b.items[id1]?.rating, 2)
        XCTAssertEqual(b.items[id1]?.nextReviewDay, today + 1 + 3)
        b.markReview(id: id1, remembered: false, today: today + 2)
        XCTAssertEqual(b.items[id1]?.rating, 1)
        XCTAssertEqual(b.items[id1]?.lapseCount, 1)
        XCTAssertTrue(b.items[id1]?.needsReview ?? false)

        for step in 0..<5 { b.markReview(id: id1, remembered: true, today: today + 10 + step) }
        XCTAssertTrue(b.items[id1]?.isMastered ?? false)
        XCTAssertFalse(b.items[id1]?.isDue(today + 999) ?? true)

        let b2 = PhraseBook()
        b2.restore(from: b.encoded()!)
        XCTAssertEqual(b2.size, 1)
        XCTAssertEqual(b2.items[id1]?.isMastered, true)
        b.remove(id: id1)
        XCTAssertEqual(b.size, 0)
    }

    func testAttemptLogPerSentenceBestAndCap() {
        let log = AttemptLog()
        for i in 0..<5 {
            log.add(AttemptRecord(vid: "v1", sec: 1, si: 0, sentence: "How are you?", startMs: 28442, endMs: 29678,
                                  ts: Double(i), timeLabel: "12:00:0\(i)", path: "/tmp/r\(i).wav",
                                  durMs: 1300 + i * 50, total: 70 + i * 5, valid: i != 0, grade: "良好"))
        }
        log.add(AttemptRecord(vid: "v1", sec: 1, si: 1, sentence: "Another", startMs: 31000, endMs: 32000,
                              ts: 99, timeLabel: "12:01", path: "/tmp/other.wav",
                              durMs: 900, total: 99, valid: true, grade: "极佳"))
        XCTAssertEqual(log.forSentence(vid: "v1", startMs: 28442).count, 5)
        XCTAssertEqual(log.bestForSentence(vid: "v1", startMs: 28442)?.total, 90)
        let l2 = AttemptLog()
        l2.restore(from: log.encoded()!)
        XCTAssertEqual(l2.count, 6)
    }

    func testLocalThreeCardLessonAndLLMParsers() {
        let deck = Deck.loadBundled()
        let sentences = pool()
        let local = LessonBuilder.localLesson(deck: deck, vid: "v1", courseTitle: "TED 示例", sectionN: 1, si: 0,
                                              s: sentences[0], context: [sentences[0].text, sentences[1].text],
                                              courseSentences: sentences)
        XCTAssertEqual(local.cards.count, 3)
        XCTAssertEqual(local.cards.map(\.kind), ["scene", "expression", "usage"])
        XCTAssertFalse(local.isLLM)
        XCTAssertTrue(local.sourceTag.contains("本地"))
        for c in local.cards {
            XCTAssertFalse(c.focus.isEmpty)
            XCTAssertFalse(c.speech.isEmpty)
            XCTAssertFalse(c.examples.isEmpty)
        }
        XCTAssertEqual(LessonBuilder.sourceID(vid: "v1", startMs: 28442, endMs: 32100, english: local.english, context: local.context), local.id)

        let store = LessonStore()
        store.upsert(local)
        store.upsert(local)
        XCTAssertEqual(store.count, 1)

        // JSON 形式 LLM 输出
        let jsonText = """
        ```json
        {"meaning":"你最近在新学校过得怎么样？","scene":"寒暄近况",
         "cards":[
           {"kind":"scene","focus":"getting on with","pattern":"get on with sth","meaning":"进展如何","explanation":"此处询问学校生活的进展","tip":"不是字面起床","examples":[{"situation":"问功课","english":"How are you getting on with maths?","chinese":"数学学得怎么样？"}]},
           {"kind":"expression","focus":"getting on","pattern":"get on with","meaning":"相处/进展","explanation":"get on with 表示在某事上进展","tip":"不要翻译成上车","examples":[]},
           {"kind":"usage","focus":"get on with","pattern":"How are you getting on with + noun","meaning":"某事进展如何","explanation":"可迁移到工作项目等场景","tip":"with 后接名词","examples":[]}
         ]}
        ```
        """
        let parsedJSON = LessonBuilder.parseLLM(text: jsonText, model: "test-model", vid: "v1", courseTitle: "TED 示例",
                                                sectionN: 1, si: 0, startMs: 28442, endMs: 32100, english: sentences[0].text, context: local.context)
        XCTAssertNotNil(parsedJSON)
        XCTAssertEqual(parsedJSON?.cards.count, 3)
        XCTAssertTrue(parsedJSON?.isLLM == true)
        XCTAssertEqual(parsedJSON?.overallMeaning, "你最近在新学校过得怎么样？")

        // 服务端 ①②③ 编号文本形式
        let numbered = """
        ① 场景理解
        整句译文：你在新学校适应得怎么样？
        语境线索：开学后与同学寒暄近况
        重点表达：getting on with
        可复用句型：get on with + noun
        短语含义：在某事上的进展
        具体讲解：get on with 在疑问句里询问事情推进状况。
        易错提醒：不要直译成“在上面走”。
        例句1：问工作｜How are you getting on with the project?｜项目进展得怎么样？
        例句2：问课程｜How are you getting on with English?｜英语学得怎么样？
        ② 表达拆解
        重点表达：get on with
        可复用句型：get on with something
        短语含义：继续做某事；进展
        具体讲解：短语动词整体表意，on 在此引出着力点。
        易错提醒：与 get on 上车区分。
        ③ 用法对照
        重点表达：getting on with
        可复用句型：How are you getting on with ...?
        短语含义：……进展如何
        具体讲解：可用于工作、兴趣、关系等话题询问进展。
        易错提醒：关系陌生时慎用过于私人话题。
        """
        let parsedNum = LessonBuilder.parseLLM(text: numbered, model: "mock", vid: "v1", courseTitle: "TED 示例",
                                               sectionN: 1, si: 0, startMs: 28442, endMs: 32100, english: sentences[0].text, context: local.context)
        XCTAssertNotNil(parsedNum)
        XCTAssertEqual(parsedNum?.cards.count, 3)
        XCTAssertEqual(parsedNum?.overallMeaning, "你在新学校适应得怎么样？")
        XCTAssertEqual(parsedNum?.cards[0].examples.count, 2)
        XCTAssertEqual(LessonBuilder.parseLLM(text: "没有分点的自由文本", model: nil, vid: "v1", courseTitle: "t", sectionN: 1, si: 0,
                                              startMs: 1, endMs: 2, english: "hi", context: []), nil)
    }

    func testExportEncoderBOMAndQuoting() {
        let data = ExportEncoder.encode(rows: [["He said \"hi\"", "", "打招呼", "He said \"hi\"", "", "课A", "0:28", "短语"]], format: .csv)
        XCTAssertTrue(data.starts(with: [0xEF, 0xBB, 0xBF]))
        let str = String(decoding: data.dropFirst(3), as: UTF8.self)
        XCTAssertTrue(str.hasPrefix("\"英文\""))
        XCTAssertTrue(str.contains("\"He said \"\"hi\"\"\""))
        XCTAssertTrue(str.contains("\r\n"))
        let tsv = ExportEncoder.encode(rows: [["a\tb"]], format: .tsv)
        XCTAssertTrue(tsv.starts(with: [0xEF, 0xBB, 0xBF]))
        let ts = String(decoding: tsv.dropFirst(3), as: UTF8.self)
        XCTAssertTrue(ts.contains("\"a\tb\""))
    }

    func testGrowthXPLevelsAndAchievements() {
        var p = ProgressStore()
        p.addFocus(seconds: 60 * 35, todayDays: Dates.daysFromCivil(2026, 12, 27)) // 日封顶 30 分钟 + 5 打卡 = 35 XP
        p.addFocus(seconds: 60 * 10, todayDays: Dates.daysFromCivil(2026, 12, 28)) // 10 + 5 = 15 XP
        p.markDone("v1", 1); p.markDone("v1", 2); p.markDone("v1", 3)
        for i in 0..<25 {
            p.recordScore(ScoreRecord(date: "2026-12-28", vid: "v1", sentence: "Sentence number \(i)", total: 85, grade: "良好",
                                      rhythm: 1, complete: 1, fluency: 1, volume: 1, onset: 1))
        } // 25 句去重后按日封顶 20 → 40 XP
        let phrases = PhraseBook()
        for i in 0..<7 {
            _ = phrases.add(english: "phrase \(i)", chinese: "释义", vid: "v1", courseTitle: "c", sec: 1, si: i,
                            startMs: i * 1000, endMs: i * 1000 + 900, today: Dates.daysFromCivil(2026, 12, 28))
        } // 7 个短语按日封顶 5 → 10 XP
        let ledger = GrowthLedger()
        let g = GrowthSummary.compute(progress: p, ledger: ledger, phrases: phrases, lessons: LessonStore(),
                                      today: Dates.daysFromCivil(2026, 12, 28))
        XCTAssertEqual(g.totalXP, 35 + 15 + 40 + 10)
        XCTAssertEqual(g.level, 1)
        XCTAssertTrue(g.todayCheckedIn)
        XCTAssertEqual(g.todayXP, 15 + 40 + 10)
        XCTAssertFalse(g.achievements.first { $0.id == "streak_3" }!.unlocked)

        var p2 = p
        p2.addFocus(seconds: 60 * 20, todayDays: Dates.daysFromCivil(2026, 12, 29)) // 20 + 5 = 25 XP → total 125 XP 升 Lv2
        let g2 = GrowthSummary.compute(progress: p2, ledger: ledger, phrases: phrases, lessons: LessonStore(),
                                       today: Dates.daysFromCivil(2026, 12, 29))
        XCTAssertGreaterThanOrEqual(g2.totalXP, 125)
        XCTAssertEqual(g2.level, 2)
        XCTAssertEqual(g2.profile.title, "基础学习者")
    }
}
