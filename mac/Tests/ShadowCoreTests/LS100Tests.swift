import XCTest
@testable import ShadowCore

final class LS100Tests: XCTestCase {
    func testFiveStagesMatchOriginalBookSubtitleTheory() {
        XCTAssertEqual(LS100Stage.allCases.count, 5)
        XCTAssertEqual(LS100Stage.blindPass.defaultSubtitleMode, .hidden)
        XCTAssertEqual(LS100Stage.zhSubtitle.defaultSubtitleMode, .chinese)
        XCTAssertEqual(LS100Stage.enSubtitle.defaultSubtitleMode, .english)
        XCTAssertEqual(LS100Stage.segmentDrill.defaultSubtitleMode, .english)
        XCTAssertEqual(LS100Stage.blindHundred.defaultSubtitleMode, .hidden)
        XCTAssertTrue(LS100Stage.blindPass.defaultSubtitleHidden)
        XCTAssertTrue(LS100Stage.blindHundred.defaultSubtitleHidden)
        XCTAssertFalse(LS100Stage.zhSubtitle.defaultSubtitleHidden)
        // 第2遍只给中文字幕，不允许默认露出英文
        XCTAssertEqual(LS100Stage.zhSubtitle.defaultSubtitleMode.title, "中文字幕")
    }

    func testLearningTrackMutuallyExclusivePracticeMode() {
        XCTAssertEqual(LearningTrack.sevenStep.practiceMode, .sevenStep)
        XCTAssertEqual(LearningTrack.ls100.practiceMode, .ls100)
        XCTAssertNotEqual(LearningTrack.ls100.practiceMode, .sevenStep)
        XCTAssertEqual(LearningTrack.from(storageRaw: "ls100"), .ls100)
        XCTAssertEqual(LearningTrack.from(storageRaw: "unknown"), .sevenStep)
    }

    func testOnePassRequiresBothListenAndSpeak() {
        var p = LS100SentenceProgress()
        for _ in 0..<5 { p.creditListen() }
        XCTAssertEqual(p.completedPasses, 0)
        p.creditSpeak()
        XCTAssertEqual(p.completedPasses, 1)
        p.creditSpeak(by: 4)
        XCTAssertEqual(p.completedPasses, 5)
        p.creditSpeak(by: 2)
        XCTAssertEqual(p.completedPasses, 5)
    }

    func testSegmentDrillCycleTargetAndAdvance() {
        var sec = LS100SectionProgress(stage: LS100Stage.segmentDrill.rawValue, sentenceIndex: 2, segmentTarget: 10)
        for i in 1...9 {
            let outcome = sec.creditDrillAndAdvance(si: 2)
            XCTAssertEqual(outcome, .continueLoop(nextPassNumber: i + 1))
            XCTAssertFalse(sec.isDrillTargetMet(si: 2))
        }
        XCTAssertEqual(sec.creditDrillAndAdvance(si: 2), .reachedTarget)
        XCTAssertTrue(sec.isDrillTargetMet(si: 2))
        XCTAssertEqual(sec.drillPasses(si: 3), 0) // 其它句互不影响
        sec.resetSentence(2)
        XCTAssertEqual(sec.drillPasses(si: 2), 0)
    }

    func testBlindHundred97RoundsCompletes100LS() {
        var sec = LS100SectionProgress(stage: LS100Stage.blindHundred.rawValue)
        XCTAssertEqual(sec.targetPasses, 97)
        for _ in 0..<96 { sec.creditBlindRound() }
        XCTAssertFalse(sec.isBlindTargetMet)
        XCTAssertEqual(sec.overallHundredCount, 99)
        sec.creditBlindRound()
        XCTAssertTrue(sec.isBlindTargetMet)
        XCTAssertEqual(sec.overallHundredCount, 100)
    }

    func testTargetClampAndSpeakWindowBounds() {
        XCTAssertEqual(LS100SectionProgress.clampTarget(1), 10)
        XCTAssertEqual(LS100SectionProgress.clampTarget(1000), 300)
        XCTAssertEqual(LS100SectionProgress.clampSegmentTarget(0), 1)
        XCTAssertEqual(LS100SectionProgress.clampSegmentTarget(500), 100)
        let w1 = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 4000, speed: 1.0)
        XCTAssertEqual(w1, 5.4, accuracy: 0.01)
        let wSlow = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 4000, speed: 0.6)
        XCTAssertGreaterThan(wSlow, w1)
        XCTAssertEqual(LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 100, speed: 1.0), 1.5)
        XCTAssertEqual(LS100SectionProgress.speakWindowSeconds(sentenceDurMs: 90_000, speed: 1.0), 30.0)
    }

    func testLegacyArchiveDecodesWith97DefaultAndStageClamped() throws {
        var archive = LS100Archive()
        let k = LS100Archive.key(vid: "imp_BV1", sec: 1)
        var sec = LS100SectionProgress()
        sec.stage = LS100Stage.segmentDrill.rawValue
        sec.sentenceIndex = 4
        sec.creditDrill(si: 4, by: 3)
        archive.sections[k] = sec
        let decoded = LS100Archive.decodeOrEmpty(archive.encodedData())
        XCTAssertEqual(decoded, archive)
        XCTAssertEqual(LS100Archive.decodeOrEmpty(nil), LS100Archive())

        // 旧 v1.5 存档默认 targetPasses=100 映射到第 5 步 97 遍
        let legacyJSON = Data("{\"sections\":{\"a#1\":{\"stage\":2,\"sentenceIndex\":0,\"bySentence\":{},\"targetPasses\":100,\"autoSpeakWindow\":true,\"showSubtitleOnSpeak\":true}}}".utf8)
        let legacy = LS100Archive.decodeOrEmpty(legacyJSON)
        XCTAssertEqual(legacy.sections["a#1"]?.targetPasses, 97)
        XCTAssertEqual(legacy.sections["a#1"]?.segmentTarget, 10)
    }
}
