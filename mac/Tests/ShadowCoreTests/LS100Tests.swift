import XCTest
@testable import ShadowCore

final class LS100Tests: XCTestCase {
    func testPracticeModeIncludesLS100WithTitle() {
        XCTAssertEqual(PracticeMode.allCases.count, 3)
        XCTAssertEqual(PracticeMode.ls100.title, "100LS 听说")
        let data = try? JSONEncoder().encode(PracticeMode.ls100)
        XCTAssertEqual(try? JSONDecoder().decode(PracticeMode.self, from: data ?? Data()), .ls100)
    }

    func testOnePassRequiresBothListenAndSpeak() {
        var p = LS100SentenceProgress()
        for _ in 0..<5 { p.creditListen() }
        XCTAssertEqual(p.completedPasses, 0) // 只听不说不算完成 LS 遍
        p.creditSpeak()
        XCTAssertEqual(p.completedPasses, 1)
        p.creditSpeak(by: 4) // speak=5, listen=5
        XCTAssertEqual(p.completedPasses, 5)
        p.creditSpeak(by: 2) // speak=7 超过 listen=5 时仍由听数封顶，需再补听
        XCTAssertEqual(p.completedPasses, 5)
    }

    func testSpeakCycleTargetAndContinueLogic() {
        var sec = LS100SectionProgress(stage: LS100Stage.sentenceLoop.rawValue, sentenceIndex: 2, targetPasses: 20)
        // 先完成第 1 遍的听
        sec.recordListen(si: 2)
        for _ in 1..<20 {
            let outcome = sec.creditSpeakAndAdvance(si: 2, sentenceDurMs: 3000, speed: 1.0)
            if case .continueLoop = outcome {
                sec.recordListen(si: 2)
            } else {
                XCTFail("未到 20 遍不应达标")
            }
        }
        // 第 20 次说
        let last = sec.creditSpeakAndAdvance(si: 2, sentenceDurMs: 3000, speed: 1.0)
        XCTAssertEqual(last, .reachedTarget)
        XCTAssertEqual(sec.progress(forSentence: 2).completedPasses, 20)
        // 其它句进度互不影响
        XCTAssertEqual(sec.progress(forSentence: 3).completedPasses, 0)
        sec.resetSentence(2)
        XCTAssertEqual(sec.progress(forSentence: 2).completedPasses, 0)
    }

    func testTargetClampAndSpeakWindowBounds() {
        XCTAssertEqual(LS100SectionProgress.clampTarget(1), 10)
        XCTAssertEqual(LS100SectionProgress.clampTarget(1000), 500)
        XCTAssertEqual(LS100SectionProgress.clampTarget(100), 100)
        let w1 = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 4000, speed: 1.0)
        XCTAssertEqual(w1, 5.4, accuracy: 0.01)
        let wSlow = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 4000, speed: 0.6)
        XCTAssertGreaterThan(wSlow, w1)
        XCTAssertEqual(LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 100, speed: 1.0), 1.5)
        XCTAssertEqual(LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 90_000, speed: 1.0), 30.0)
    }

    func testStageMetadataAndArchiveRoundTrip() throws {
        XCTAssertTrue(LS100Stage.blindOverview.defaultSubtitleHidden)
        XCTAssertFalse(LS100Stage.transcriptStudy.defaultSubtitleHidden)
        var archive = LS100Archive()
        let k = LS100Archive.key(vid: "imp_BV1", sec: 1)
        var sec = LS100SectionProgress()
        sec.stage = LS100Stage.sentenceLoop.rawValue
        sec.sentenceIndex = 4
        sec.recordListen(si: 4)
        sec.recordSpeak(si: 4, by: 3)
        archive.sections[k] = sec
        let decoded = LS100Archive.decodeOrEmpty(archive.encodedData())
        XCTAssertEqual(decoded, archive)
        XCTAssertEqual(LS100Archive.decodeOrEmpty(nil), LS100Archive())
    }
}
