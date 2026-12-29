import XCTest
@testable import ShadowCore

final class FullCoursePlannerTests: XCTestCase {
    private func sentence(_ startMs: Int, _ endMs: Int, _ text: String) -> Sentence {
        Sentence(text: text, startMs: startMs, endMs: endMs, durMs: endMs - startMs, words: [], changes: [], chunks: [], zh: "")
    }

    private func section(_ n: Int, startMs: Int, endMs: Int, _ sents: [Sentence]) -> CourseSection {
        CourseSection(id: "sec_\(n)", n: n, startMs: startMs, endMs: endMs,
                      startLabel: FullCoursePlanner.formatClock(startMs), endLabel: FullCoursePlanner.formatClock(endMs),
                      durationSec: Double(endMs - startMs) / 1000.0, sentenceCount: sents.count,
                      wpm: 120, level: "B1", levelBasis: "", difficulty: "中等",
                      changes: ["连读"], sentences: sents)
    }

    func testMergedSectionCombinesAllSentencesIntoOneTimelineFromZeroToFullDuration() {
        let s1 = section(1, startMs: 0, endMs: 30000, [sentence(200, 2000, "One."), sentence(3000, 5000, "Two.")])
        let s2 = section(2, startMs: 30000, endMs: 60000, [sentence(30500, 33000, "Three."), sentence(35000, 38000, "Four.")])
        let rest = CourseSection(id: "rest", n: 99, startMs: 60000, endMs: 70000, startLabel: "01:00", endLabel: "01:10",
                                 durationSec: 10, sentenceCount: 0, wpm: 0, level: "", levelBasis: "",
                                 difficulty: "", changes: [], sentences: [])
        guard let merged = FullCoursePlanner.mergedSection(in: [s1, s2, rest], courseDurationSec: 95) else {
            return XCTFail("mergedSection returned nil")
        }
        XCTAssertEqual(merged.n, FullCoursePlanner.fullCourseSectionN)
        XCTAssertEqual(merged.n, -1)
        XCTAssertEqual(merged.startMs, 0)
        XCTAssertEqual(merged.endMs, 95000, "endMs 必须覆盖完整视频总时长而非最后字幕句末尾")
        XCTAssertEqual(merged.durationSec, 95.0)
        XCTAssertEqual(merged.sentences.map(\.text), ["One.", "Two.", "Three.", "Four."])
        XCTAssertEqual(merged.sentenceCount, 4)
        XCTAssertEqual(merged.startLabel, "00:00")
        XCTAssertEqual(merged.endLabel, "01:35")
    }

    func testMergedSectionSortsByStartMsAndReturnsNilWhenNoSentences() {
        let s1 = section(1, startMs: 0, endMs: 10000, [sentence(500, 900, "B"), sentence(100, 300, "A")])
        let merged = FullCoursePlanner.mergedSection(in: [s1], courseDurationSec: 12)
        XCTAssertEqual(merged?.sentences.map(\.text), ["A", "B"])
        XCTAssertEqual(merged?.endMs, 12000)

        let empty = section(2, startMs: 0, endMs: 5000, [])
        XCTAssertNil(FullCoursePlanner.mergedSection(in: [empty], courseDurationSec: 10))
        XCTAssertNil(FullCoursePlanner.mergedSection(in: [], courseDurationSec: 10))
    }

    func testResumeIndexForFirstUnfinishedPointsToFirstSentenceOfUnfinishedSection() {
        let s1 = section(1, startMs: 0, endMs: 10000, [sentence(200, 1000, "One"), sentence(1200, 2000, "Two")])
        let s2 = section(2, startMs: 10000, endMs: 20000, [sentence(10200, 11000, "Three"), sentence(11500, 12000, "Four")])
        let merged = FullCoursePlanner.mergedSection(in: [s1, s2], courseDurationSec: 20)!
        let idxAllUndone = FullCoursePlanner.resumeIndexForFirstUnfinished(in: [s1, s2], mergedSentences: merged.sentences) { _ in false }
        XCTAssertEqual(idxAllUndone, 0)
        let idxSec1Done = FullCoursePlanner.resumeIndexForFirstUnfinished(in: [s1, s2], mergedSentences: merged.sentences) { $0 == 1 }
        XCTAssertEqual(idxSec1Done, 2, "第 1 节已完成时应定位到第 2 节首句在整课大列表中的第 3 个下标(2)")
        let idxAllDone = FullCoursePlanner.resumeIndexForFirstUnfinished(in: [s1, s2], mergedSentences: merged.sentences) { _ in true }
        XCTAssertEqual(idxAllDone, 0)
    }

    func testContainingSectionFindsRealSectionForSentence() {
        let s1 = section(1, startMs: 0, endMs: 10000, [sentence(200, 1000, "One")])
        let s2 = section(2, startMs: 10000, endMs: 20000, [sentence(10200, 11000, "Two")])
        XCTAssertEqual(FullCoursePlanner.containingSection(forStartMs: 10200, in: [s1, s2])?.n, 2)
        XCTAssertEqual(FullCoursePlanner.containingSection(forStartMs: 200, in: [s1, s2])?.n, 1)
    }

    func testProgressCountsIgnoreVirtualNegativeSectionNumber() {
        var store = ProgressStore()
        store.markDone("vid", 1)
        store.markDone("vid", FullCoursePlanner.fullCourseSectionN)
        XCTAssertTrue(store.isDone("vid", FullCoursePlanner.fullCourseSectionN))
        XCTAssertFalse(store.isDone("vid", 2))
        XCTAssertEqual(store.doneCount("vid"), 1, "doneCount 不能把虚拟整课编号 -1 算作一个小节")
        XCTAssertEqual(store.totalDoneSections, 1)
    }
}
