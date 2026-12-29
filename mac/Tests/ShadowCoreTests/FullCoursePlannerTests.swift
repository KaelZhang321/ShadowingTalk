import XCTest
@testable import ShadowCore

final class FullCoursePlannerTests: XCTestCase {

    private func sec(_ n: Int, wordCount: Int = 1) -> CourseSection {
        let sents = (0..<wordCount).map { i in
            Sentence(text: "Sentence \(i) of section \(n).", startMs: n * 10_000 + i * 1000,
                     endMs: n * 10_000 + i * 1000 + 900, durMs: 900, words: [], changes: [], chunks: [], zh: "")
        }
        return CourseSection(id: "s\(n)", n: n, startMs: n * 10_000, endMs: n * 10_000 + 5000,
                             startLabel: "", endLabel: "", durationSec: 5, sentenceCount: sents.count,
                             wpm: 120, level: "B1", levelBasis: "", difficulty: n % 2 == 0 ? "易" : "中",
                             changes: [], sentences: sents)
    }

    func testPlayableSectionsFiltersEmptyAndKeepsArrayOrder() {
        let sections = [sec(1), sec(2, wordCount: 0), sec(3), sec(4)]
        let playable = FullCoursePlanner.playableSections(in: sections)
        XCTAssertEqual(playable.map { $0.n }, [1, 3, 4])
    }

    func testNextSectionFollowsStrictOrderWithoutSkippingCompletedOrAlternatingDifficulty() {
        // 难度交替且第 2 节「已完成」，单节推荐会跳去别的节，但全课连练必须严格 1 → 2 → 3
        let sections = [sec(1), sec(2), sec(3), sec(4, wordCount: 0), sec(5)]
        XCTAssertEqual(FullCoursePlanner.nextSection(afterN: 1, in: sections)?.n, 2)
        XCTAssertEqual(FullCoursePlanner.nextSection(afterN: 2, in: sections)?.n, 3)
        XCTAssertEqual(FullCoursePlanner.nextSection(afterN: 3, in: sections)?.n, 5) // 跳过空小节 4
        XCTAssertNil(FullCoursePlanner.nextSection(afterN: 5, in: sections))
    }

    func testPreviousSectionAndBoundary() {
        let sections = [sec(1), sec(2, wordCount: 0), sec(3)]
        XCTAssertEqual(FullCoursePlanner.previousSection(beforeN: 3, in: sections)?.n, 1)
        XCTAssertNil(FullCoursePlanner.previousSection(beforeN: 1, in: sections))
    }

    func testPositionTextAndIsLast() {
        let sections = [sec(1), sec(2), sec(3)]
        XCTAssertEqual(FullCoursePlanner.position(currentN: 2, in: sections).index, 2)
        XCTAssertEqual(FullCoursePlanner.position(currentN: 2, in: sections).total, 3)
        XCTAssertEqual(FullCoursePlanner.positionText(currentN: 2, in: sections), "全课第 2/3 节")
        XCTAssertFalse(FullCoursePlanner.isLastSection(currentN: 2, in: sections))
        XCTAssertTrue(FullCoursePlanner.isLastSection(currentN: 3, in: sections))
        XCTAssertTrue(FullCoursePlanner.isLastSection(currentN: 99, in: sections))
    }

    func testSentenceBoundaryCrossRules() {
        XCTAssertFalse(FullCoursePlanner.nextSentenceShouldCrossSection(s: 0, sentenceCount: 6))
        XCTAssertFalse(FullCoursePlanner.nextSentenceShouldCrossSection(s: 4, sentenceCount: 6))
        XCTAssertTrue(FullCoursePlanner.nextSentenceShouldCrossSection(s: 5, sentenceCount: 6))
        XCTAssertTrue(FullCoursePlanner.nextSentenceShouldCrossSection(s: 0, sentenceCount: 0))

        XCTAssertTrue(FullCoursePlanner.prevSentenceShouldCrossSection(s: 0))
        XCTAssertFalse(FullCoursePlanner.prevSentenceShouldCrossSection(s: 1))
    }

    func testNonSequentialSectionNumbersStillUseDirectoryOrder() {
        let sections = [sec(10), sec(20), sec(30)]
        XCTAssertEqual(FullCoursePlanner.nextSection(afterN: 10, in: sections)?.n, 20)
        XCTAssertNil(FullCoursePlanner.previousSection(beforeN: 10, in: sections))
        XCTAssertEqual(FullCoursePlanner.positionText(currentN: 30, in: sections), "全课第 3/3 节")
    }
}
