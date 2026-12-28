import XCTest
@testable import ShadowCore

final class V16CoreTests: XCTestCase {
    private func sentence(_ text: String, zh: String = "") -> Sentence {
        let words = text.split(whereSeparator: { $0.isWhitespace }).enumerated().map { i, w in
            WordItem(w: String(w), t: i * 350)
        }
        return Sentence(text: text, startMs: 0, endMs: words.count * 350, durMs: words.count * 350,
                        words: words, changes: [], chunks: [], zh: zh)
    }

    func testDeepAnalysisAlwaysProducesThreeRequiredSections() {
        let s = sentence("I don't know what kind of place it is, and you can listen to it.")
        let sections = DeepAnalysis.localSections(s: s)
        XCTAssertEqual(sections.count, 3)
        XCTAssertEqual(sections.map(\.h), DeepAnalysis.headers)
        XCTAssertTrue(sections.allSatisfy { $0.t.count > 10 })
        // 吞音/弱读板块应指出 of 或 and 等虚词在实际口语里的弱读
        XCTAssertTrue(sections[2].t.contains("of") || sections[2].t.contains("and"))
        let prompt = DeepAnalysis.deepPrompt(s: s)
        XCTAssertTrue(prompt.contains("连读与弱读") && prompt.contains("吞音与未发音词"))
    }

    func testDeepAnalysisParsesLLMThreeBoardsAndFallsBackMissingBoard() {
        let s = sentence("Pick it up and put it down.")
        let llm = """
        **【语法结构】**
        ① 并列祈使句，两个动词短语并列。
        【连读与弱读】
        ① pick it up 连读成 pi-ki-tup。
        ③ 吞音与未发音词
        ① and 常弱读成 /n/。
        """
        let out = DeepAnalysis.parseLLMDeep(llm, fallback: s)
        XCTAssertEqual(out.count, 3)
        XCTAssertTrue(out[0].t.contains("并列祈使句"))
        XCTAssertTrue(out[1].t.contains("pi-ki-tup"))
        XCTAssertTrue(out[2].t.contains("/n/"))
        let bad = DeepAnalysis.parseLLMDeep("只有一句话没有标题格式", fallback: s)
        XCTAssertEqual(bad.count, 3)
        for b in bad { XCTAssertTrue(b.t.count >= 12) }
    }

    func testSOEEvaluationDecodingWordTagsAndAdvice() throws {
        let json = Data("""
        {"ok":true,"provider":"tencent-soe","refText":"hey everybody","overall":82.5,"accuracy":82.5,
         "fluency":97.6,"completion":100.0,"grade":"良好","durationSec":1.2,"evalMode":1,
         "words":[
           {"word":"hey","refWord":"hey","accuracy":36.1,"fluency":90.0,"matchTag":0,"tagName":"match","beginMs":0,"endMs":300,"phones":[]},
           {"word":"extra","refWord":"extra","accuracy":0,"fluency":0,"matchTag":1,"tagName":"extra","beginMs":310,"endMs":400,"phones":[]},
           {"word":"world","refWord":"world","accuracy":0,"fluency":0,"matchTag":2,"tagName":"missing","beginMs":410,"endMs":500,"phones":[]}
         ],"lowWords":["hey","world"],"extraWords":["extra"]}
        """.utf8)
        let ev = try JSONDecoder().decode(SOEEvaluation.self, from: json)
        XCTAssertEqual(ev.overallInt, 83)
        XCTAssertEqual(ev.words[0].colorKey, "orange")
        XCTAssertFalse(ev.words[0].needsPractice == false)
        XCTAssertEqual(ev.words[1].colorKey, "gray")
        XCTAssertFalse(ev.words[1].needsPractice) // 多读杂音不计入核心低分词
        XCTAssertEqual(ev.words[2].colorKey, "red")
        XCTAssertTrue(ev.words[2].needsPractice)
        XCTAssertFalse(ev.practiceAdvice().isEmpty)
    }

    func testChineseSubtitleFieldDecodesAndRoundTrips() throws {
        let json = Data("{\"text\":\"Hello.\",\"startMs\":100,\"endMs\":600,\"durMs\":500,\"zh\":\"你好。\"}".utf8)
        let s = try JSONDecoder().decode(Sentence.self, from: json)
        XCTAssertEqual(s.zh, "你好。")
        let back = try JSONDecoder().decode(Sentence.self, from: try JSONEncoder().encode(s))
        XCTAssertEqual(back.zh, "你好。")
    }

    func testSentenceBoundaryNeverCrossesNextSentenceStartHardCap() {
        let sr = 16_000
        // 本句发声 1000–2300ms，下一句紧贴在 2360ms 起音，approxEnd 被高估到 2550ms
        let n = sr * 3
        var pcm = [Float](repeating: 0.001, count: n)
        for i in 1000 * sr / 1000..<2300 * sr / 1000 {
            pcm[i] = Float(0.3 * sin(2 * Double.pi * 200 * Double(i) / Double(sr)))
        }
        for i in 2360 * sr / 1000..<2900 * sr / 1000 {
            pcm[i] = Float(0.4 * sin(2 * Double.pi * 220 * Double(i) / Double(sr)))
        }
        let b = SentenceBoundaryRefiner.refine(samples: pcm, sampleRate: sr, windowStartMs: 0,
                                               approxStartMs: 1000, approxEndMs: 2550,
                                               nextApproxStartMs: 2360, wordCount: 8)
        XCTAssertLessThanOrEqual(b.endMs, 2360 - 30)
        XCTAssertGreaterThan(b.endMs, 2200)
    }
}
