import XCTest
@testable import ShadowCore

final class CoursePrefetchPlannerTests: XCTestCase {
    private func video(_ id: String, playable: Bool = true) -> Video {
        Video(id: id, videoId: id, title: id, titleFull: id, speaker: "", channel: "ch",
              duration: "5:00", durationSec: 300, viewsLabel: "", uploadDate: "", category: "",
              level: "B1", wpm: 140, topic: "", topics: [], thumbnail: "", captionsKind: "",
              levelBasis: "", totalSentences: 30, totalSections: 5, audioSource: "youtube",
              audioPlayable: playable, sections: [], restSections: [])
    }

    func testUpNextPrefersAfterCurrentThenWrapsAndSkipsUnplayable() {
        let ordered = [video("A"), video("B", playable: false), video("C"), video("D"), video("E")]
        let res = CoursePrefetchPlanner.upNextPlayable(currentID: "A", ordered: ordered, limit: 2)
        XCTAssertEqual(res.map(\.id), ["C", "D"])
        let wrap = CoursePrefetchPlanner.upNextPlayable(currentID: "D", ordered: ordered, limit: 2)
        XCTAssertEqual(wrap.map(\.id), ["E", "A"])
    }

    func testLimitNormalizationAndZeroLimit() {
        let ordered = [video("A"), video("B"), video("C")]
        XCTAssertTrue(CoursePrefetchPlanner.upNextPlayable(currentID: "A", ordered: ordered, limit: 0).isEmpty)
        XCTAssertEqual(CoursePrefetchPlanner.normalizedCount(-3), 0)
        XCTAssertEqual(CoursePrefetchPlanner.normalizedCount(99), 5)
        XCTAssertEqual(CoursePrefetchPlanner.upNextPlayable(currentID: "X", ordered: ordered, limit: 2).map(\.id), ["A", "B"])
    }

    func testZhStatusLabel() {
        XCTAssertEqual(CoursePrefetchPlanner.zhStatusLabel(done: 5, total: 5, running: false), "中文字幕已就绪（5/5）")
        XCTAssertTrue(CoursePrefetchPlanner.zhStatusLabel(done: 2, total: 10, running: true).contains("后台补齐中"))
    }
}
