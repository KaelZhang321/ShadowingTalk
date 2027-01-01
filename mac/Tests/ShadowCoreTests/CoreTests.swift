import XCTest
@testable import ShadowCore

final class CoreTests: XCTestCase {

    func testDeckBundledLoadsAndResolvesInflections() {
        let deck = Deck.loadBundled()
        XCTAssertEqual(deck.entries, 721)
        XCTAssertGreaterThanOrEqual(deck.withRoots, 100)

        let r = WordResolver.resolve(deck, "schools")
        XCTAssertEqual(r.raw, "schools")
        XCTAssertEqual(r.key, "school")
        XCTAssertNotNil(r.e)
        XCTAssertTrue(r.note.contains("词形变化") || !(r.e?.fx ?? true))

        let direct = WordResolver.resolve(deck, "Education!")
        XCTAssertEqual(direct.key, "education")
        XCTAssertNotNil(direct.e?.r.isEmpty == false ? direct.e : nil)

        let fx = WordResolver.resolve(deck, "the")
        XCTAssertTrue(fx.e?.fx ?? false)
        XCTAssertEqual(WordResolver.posZh(direct.e), "名词")
    }

    func testLoopConfigPresetsAndClamp() {
        var cfg = LoopConfig()
        XCTAssertEqual(cfg.total, 7)
        XCTAssertEqual(cfg.slash, "1 / 2 / 1 / 3")
        XCTAssertTrue(cfg.applyPreset("2, 2, 2, 4"))
        XCTAssertEqual(cfg.total, 10)
        cfg.inc(0, 20)
        XCTAssertEqual(cfg.get(0), LoopConfig.MAX)
        cfg.inc(1, -20)
        XCTAssertEqual(cfg.get(1), LoopConfig.MIN)
        XCTAssertFalse(cfg.applyPreset("1,2,3"))
    }

    func testPracticeStateFullSevenStepsAndQuick() {
        let cfg = LoopConfig() // 1, 2, 1, 3
        var p = PracticeState(s: 0, step: 0)
        XCTAssertEqual(p.cc, false)
        // 步骤 0：1 遍后进步骤 1
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 1)
        XCTAssertEqual(p.cc, false)
        // 步骤 1：2 遍，第 1 遍 RELoop，第 2 遍 NEXT_STEP
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_RELOOP)
        XCTAssertEqual(p.repeatCount, 1)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 2)
        // 步骤 2：1 遍后进用户步骤 3（弄懂原文，字幕开）
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 3)
        XCTAssertTrue(p.isUserStep)
        XCTAssertTrue(p.cc)
        p.hardDone()
        XCTAssertEqual(p.step, 4)
        // 步骤 4：3 遍
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_RELOOP)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_RELOOP)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 5)
        XCTAssertTrue(p.isUserStep)
        p.hardDone()
        XCTAssertEqual(p.step, 6)

        // 快练 3 步：0 → 2 → 6 → FINISH
        p.resetQuick(s: 4)
        XCTAssertEqual(p.stepNo, 1)
        XCTAssertEqual(p.stepTotal, 3)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 2)
        XCTAssertTrue(p.cc)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_NEXT_STEP)
        XCTAssertEqual(p.step, 6)
        XCTAssertEqual(p.onLapComplete(cfg), PracticeState.ACT_FINISH)
        p.nextSentence(10)
        XCTAssertEqual(p.s, 5)
        p.prevSentence(10)
        p.prevSentence(10)
        XCTAssertEqual(p.s, 3)
    }

    func testReviewQueueIntervalsAndMastering() {
        let q = ReviewQueue()
        let today = Dates.today()
        XCTAssertTrue(q.add("How are you?", vid: "v1", sec: 1, si: 0, today: today))
        XCTAssertFalse(q.add("how are you?", vid: "v1", sec: 1, si: 0, today: today))
        XCTAssertEqual(q.dueCount(today), 0)
        XCTAssertEqual(q.dueCount(today + 1), 1)

        // stage 0→1：间隔 3 天
        XCTAssertFalse(q.markDone("How are you?", today: today + 1))
        XCTAssertEqual(q.label("How are you?", today: today + 1), "3 天后复习")
        // 忘了：stage 1→0，dueDay 改回当天
        q.markAgain("How are you?", today: today + 1)
        XCTAssertEqual(q.dueCount(today + 1), 1)
        // 从 stage 0 连续记住 4 次达到掌握移出
        XCTAssertFalse(q.markDone("How are you?", today: today + 1)) // stage 1
        XCTAssertFalse(q.markDone("How are you?", today: today + 1)) // stage 2
        XCTAssertFalse(q.markDone("How are you?", today: today + 1)) // stage 3
        XCTAssertTrue(q.markDone("How are you?", today: today + 1))  // stage 4 → 掌握移出
        XCTAssertEqual(q.size, 0)
    }

    func testShadowScoreSilentAndAlignedSpeech() {
        let words = (0..<10).map { WordItem(w: "w\($0)", t: $0 * 300) }
        let s = Sentence(text: "w0 w1 w2 w3 w4 w5 w6 w7 w8 w9", startMs: 0, endMs: 3200, durMs: 3000,
                         words: words, changes: [], chunks: [""])

        let silent = ShadowScore.score(s: s, recDurMs: 3000, onsetMs: -1, avgDb: -64, peakDb: -50, pauseRatioIn: 0,
                                       env: Array(repeating: 3, count: 60))
        XCTAssertFalse(silent.valid)
        XCTAssertEqual(silent.total, 0)
        XCTAssertEqual(silent.grade, "未检测到人声")

        // 构造与参考节奏高度一致的 50ms 包络
        let frames = Int(round(Double(s.durMs) / 50.0))
        let ref = ShadowScore.referenceRhythm(s: s, frames: frames)
        // 前 10 帧（500ms）起音前安静期 + 完整原句节奏包络（模拟听完半秒后开始朗读）
        let env = Array(repeating: 4, count: 10) + ref.map { $0 > 0 ? 55 : 4 }
        let good = ShadowScore.score(s: s, recDurMs: 3500, onsetMs: 500, avgDb: -30, peakDb: -12, pauseRatioIn: 0.1, env: env)
        XCTAssertTrue(good.valid)
        XCTAssertGreaterThanOrEqual(good.rhythm, 18)
        XCTAssertGreaterThanOrEqual(good.total, 75, "aligned score = \(good.total), detail r=\(good.rhythm) c=\(good.complete) f=\(good.fluency) v=\(good.volume) o=\(good.onset)")
        XCTAssertFalse(good.tips.isEmpty)
    }


    func testShadowScoreQuietSpeechAndTrailingSilenceDoNotZeroOut() {
        let words = ["one", "two", "three", "four", "five", "six"].enumerated().map { WordItem(w: $0.element, t: $0.offset * 400) }
        let s = Sentence(text: "one two three four five six", startMs: 0, endMs: 2400, durMs: 2400, words: words, changes: [], chunks: [""])
        let frames = Int(round(Double(s.durMs) / 50.0))
        let ref = ShadowScore.referenceRhythm(s: s, frames: frames)
        // 低音量录音：有效帧仅到 18，静音帧 3；平均音量 -46dB，不应判为“未检测到人声”
        let quietEnv = ref.map { $0 > 0 ? 18 : 3 }
        let quiet = ShadowScore.score(s: s, recDurMs: 2600, onsetMs: 450, avgDb: -46, peakDb: -30, pauseRatioIn: 0.15, env: quietEnv)
        XCTAssertTrue(quiet.valid, "低音量但清晰发声应出分")
        XCTAssertGreaterThanOrEqual(quiet.rhythm, 18, "节奏不应被直接打成 0")
        XCTAssertGreaterThanOrEqual(quiet.total, 60, "quiet score = \(quiet.total) detail r=\(quiet.rhythm) c=\(quiet.complete) f=\(quiet.fluency) v=\(quiet.volume) o=\(quiet.onset)")

        // 首尾长时间静音（录音 3.9s 而原句 2.4s）：按有效发声跨度算完整度，不应被尾部静音扣成低分
        let trailingEnv = ref.map { $0 > 0 ? 50 : 4 } + Array(repeating: 4, count: 30)
        let trailing = ShadowScore.score(s: s, recDurMs: 3900, onsetMs: 300, avgDb: -30, peakDb: -12, pauseRatioIn: 0.1, env: trailingEnv)
        XCTAssertTrue(trailing.valid)
        XCTAssertGreaterThanOrEqual(trailing.complete, 14, "尾部静音不应压低完整度")
        XCTAssertGreaterThanOrEqual(trailing.total, 75, "trailing score = \(trailing.total)")
    }

    func testAiTemplatesWordAndSentenceAndSplitLlm() {
        let deck = Deck.loadBundled()
        let info = WordResolver.resolve(deck, "education")
        let sent = Sentence(text: "Education is important for our future.",
                            startMs: 1000, endMs: 3600, durMs: 2600,
                            words: [WordItem(w: "Education", t: 0), WordItem(w: "is", t: 400),
                                    WordItem(w: "important", t: 600), WordItem(w: "for", t: 1100),
                                    WordItem(w: "our", t: 1300), WordItem(w: "future.", t: 1550)],
                            changes: [ChangeItem(type: "弱读", from: "is", to: "iz", hint: "轻读 /ɪz/")],
                            chunks: ["Education is important", "for our future"])
        let wsec = AiTemplates.wordSections(deck: deck, info: info, ctxS: sent, ctxSi: 0, ctxWi: 0)
        XCTAssertEqual(wsec.count, 6)
        XCTAssertTrue(wsec[0].t.contains("教育"))
        XCTAssertTrue(wsec[4].t.contains("【Education】"))

        let ssec = AiTemplates.sentSections(deck: deck, s: sent, secWpm: 140)
        XCTAssertEqual(ssec.count, 5)
        XCTAssertTrue(ssec[1].t.contains("Education is important"))

        let llm = AiTemplates.splitLlm(word: false, text: "① 大意翻译\n第一句。\n② 意群 A / 意群 B\n③ 重点词 important\n④ is 弱读\n⑤ 先慢后快")
        XCTAssertEqual(llm.count, 5)
        XCTAssertEqual(llm[0].t, "大意翻译\n第一句。")
        XCTAssertEqual(llm[4].t, "先慢后快")

        let unnumbered = AiTemplates.splitLlm(word: true, text: "这是没有编号的讲解。\n第二行补充。")
        XCTAssertEqual(unnumbered.count, 1)
        XCTAssertTrue(unnumbered[0].t.contains("第二行补充"))
    }

    func testPlanAlternatingDifficultyAndModelDecoding() throws {
        let next = Plan.nextSection(["易", "难", "易", "难"], [true, false, true, false], 0)
        XCTAssertEqual(next, 1)
        let fallback = Plan.nextSection(["易", "易", "易"], [true, false, false], 0)
        XCTAssertEqual(fallback, 1)

        let json = """
        {"id":"abc123","videoId":"abc123","title":"Test","channel":"TED","duration":"10:00","durationSec":600,
         "level":"B1","wpm":160,"topic":"教育","topics":["教育"],"thumbnail":"https://example.com/t.jpg",
         "audioSource":"bilibili","audioPlayable":true,"totalSentences":100,"totalSections":4,
         "sections":[{"id":"s1","n":1,"startMs":1000,"endMs":5000,"sentenceCount":2,"sentences":[{"text":"Hi there.","startMs":1000,"endMs":2500,"durMs":1500,"words":[{"w":"Hi","t":0},{"w":"there.","t":300}],"changes":[],"chunks":["Hi there"]}]}],
         "restSections":[{"n":4,"startMs":60000,"endMs":90000,"startLabel":"1:00","endLabel":"1:30","sentenceCount":10,"wpm":150,"level":"B1","difficulty":"中"}]}
        """.data(using: .utf8)!
        let v = try JSONDecoder().decode(Video.self, from: json)
        XCTAssertTrue(v.audioPlayable)
        XCTAssertTrue(v.sections[0].hasSentences)
        XCTAssertEqual(v.sections[0].sentences[0].wordIndexAt(elapsedMs: 350), 1)
        XCTAssertEqual(v.sections[0].sentences[0].wordIndexAt(elapsedMs: 100), 0)
        XCTAssertFalse(v.restSections[0].hasSentences)
        XCTAssertEqual(v.restSections[0].endMs, 90000)
    }
}
