import XCTest
@testable import ShadowCore

final class CourseDirectoryTests: XCTestCase {
    private func makeSection(_ n: Int, start: String, en: String, zh: String = "", withWords: Bool = true) -> CourseSection {
        let words = withWords ? [WordItem(w: "word", t: 0)] : []
        let s = Sentence(text: en, startMs: n * 60000, endMs: n * 60000 + 8000, durMs: 8000,
                         words: words, changes: [], chunks: [], zh: zh)
        return CourseSection(id: "v-\(n)", n: n, startMs: n * 60000, endMs: n * 60000 + 8000,
                             startLabel: start, endLabel: "2:00", durationSec: 60,
                             sentenceCount: 1, wpm: 135, level: "B1", levelBasis: "", difficulty: "易",
                             changes: [], sentences: [s])
    }

    func testFilterBySectionNumberTimeAndText() {
        let secs = [
            makeSection(1, start: "0:13", en: "What keeps us healthy and happy?", zh: "什么让我们健康快乐"),
            makeSection(4, start: "2:06", en: "They were not the same people.", zh: "他们已经不是原来那些人"),
            makeSection(12, start: "8:10", en: "Good relationships protect our bodies.")
        ]
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "12", filterRaw: 0) { _ in false }.map { $0.n }, [12])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "P4", filterRaw: 0) { _ in false }.map { $0.n }, [4])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "第 1 节", filterRaw: 0) { _ in false }.map { $0.n }, [1])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "2:06", filterRaw: 0) { _ in false }.map { $0.n }, [4])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "RELATIONSHIPS", filterRaw: 0) { _ in false }.map { $0.n }, [12])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "健康快乐", filterRaw: 0) { _ in false }.map { $0.n }, [1])
    }

    func testFilterByCompletionAndProgressStats() {
        let secs = [
            makeSection(1, start: "0:13", en: "One two.", zh: "一二"),
            makeSection(2, start: "1:10", en: "Three four."),
            makeSection(3, start: "2:10", en: "Five six.", withWords: false)
        ]
        let doneSet: Set<Int> = [2]
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "", filterRaw: 1) { doneSet.contains($0) }.map { $0.n }, [1, 3])
        XCTAssertEqual(CourseDirectory.filterSections(secs, query: "", filterRaw: 2) { doneSet.contains($0) }.map { $0.n }, [2])
        XCTAssertEqual(CourseDirectory.sentenceCount(secs), 3)
        XCTAssertEqual(CourseDirectory.zhReadyCount(secs), 1)
        XCTAssertFalse(CourseDirectory.isFullTextSubtitled(secs), "缺少 words 的小节不能判定为完整词级字幕")
        XCTAssertTrue(CourseDirectory.isFullTextSubtitled(Array(secs.prefix(2))))
    }
}
