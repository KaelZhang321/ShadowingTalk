import XCTest
@testable import ShadowCore

final class CourseLibraryTests: XCTestCase {
    private func video(_ id: String) -> Video {
        Video(id: id, videoId: id, title: id, titleFull: id, speaker: "", channel: "ch",
              duration: "5:00", durationSec: 300, viewsLabel: "", uploadDate: "", category: "",
              level: "B1", wpm: 140, topic: "", topics: [], thumbnail: "", captionsKind: "",
              levelBasis: "", totalSentences: 30, totalSections: 5, audioSource: "youtube",
              audioPlayable: true, sections: [], restSections: [])
    }

    func testFavoriteAndMarkAreIndependent() {
        var lib = CourseLibraryData()
        XCTAssertTrue(lib.toggleFavorite(vid: "A", now: 100))
        XCTAssertTrue(lib.isFavorite("A"))
        XCTAssertEqual(lib.priorityTier(for: "A"), 1)

        lib.markStudying(vid: "A", section: 4, now: 200)
        XCTAssertEqual(lib.markedSection(for: "A"), 4)
        XCTAssertEqual(lib.priorityTier(for: "A"), 0)

        // 取消「正在学」标记后仍保留收藏
        lib.clearMark(vid: "A")
        XCTAssertNil(lib.markedSection(for: "A"))
        XCTAssertTrue(lib.isFavorite("A"))
        XCTAssertEqual(lib.priorityTier(for: "A"), 1)

        // 取消收藏不影响「正在学」标记
        lib.markStudying(vid: "A", section: 2, now: 300)
        XCTAssertFalse(lib.toggleFavorite(vid: "A", now: 310))
        XCTAssertEqual(lib.priorityTier(for: "A"), 0)
    }

    func testThreeTierHomePrioritySorting() {
        // 目录原顺序：N1, F1, M1, N2, F2, M2, N3
        let vids = ["N1", "F1", "M1", "N2", "F2", "M2", "N3"].map { video($0) }
        var lib = CourseLibraryData()
        lib.setFavorite(true, vid: "F1", now: 100)
        lib.setFavorite(true, vid: "F2", now: 150)
        lib.markStudying(vid: "M1", section: 3, now: 120)
        lib.markStudying(vid: "M2", section: 5, now: 130)
        lib.setFavorite(true, vid: "M2", now: 140) // 同时收藏+在学，只算在学档

        let sorted = CourseLibraryData.sortedVideos(vids, using: lib).map { $0.id }
        XCTAssertEqual(sorted, ["M2", "M1", "F2", "F1", "N1", "N2", "N3"])

        // Tier 2 无收藏无标记时严格保持原目录顺序
        XCTAssertEqual(CourseLibraryData.sortedVideos([video("X"), video("Y")], using: CourseLibraryData()).map { $0.id }, ["X", "Y"])
        // 非法节号（0）不进入「正在学」档
        lib.markStudying(vid: "N1", section: 0, now: 999)
        XCTAssertEqual(lib.priorityTier(for: "N1"), 2)
    }

    func testRecordStudyDoesNotOverrideManualMarkAndTracksRecent() {
        var lib = CourseLibraryData()
        lib.markStudying(vid: "TED", section: 7, now: 1000)
        lib.recordStudy(vid: "TED", sec: 4, sentence: 12, now: 1100)
        lib.recordStudy(vid: "TED", sec: 5, sentence: 2, now: 1200)

        let e = lib.entry(for: "TED")!
        XCTAssertEqual(e.markedSection, 7, "手动标记的第 7 节不应被实际播放的第 5 节覆盖")
        XCTAssertEqual(e.lastStudiedSec, 5)
        XCTAssertEqual(e.lastStudiedSentence, 2)
        XCTAssertEqual(e.lastStudiedAt, 1200)

        lib.recordStudy(vid: "OTHER", sec: 1, sentence: 0, now: 1250)
        XCTAssertEqual(lib.recentStudiedIDs(), ["OTHER", "TED"])
        XCTAssertEqual(lib.focusShelfIDs().first, "TED")
    }

    func testPersistenceCodableAndRelativeTime() throws {
        var lib = CourseLibraryData()
        lib.setFavorite(true, vid: "A", now: 500)
        lib.markStudying(vid: "A", section: 3, now: 600)
        lib.recordStudy(vid: "B", sec: 2, sentence: 4, now: 650)
        let data = try JSONEncoder().encode(lib)
        let decoded = try JSONDecoder().decode(CourseLibraryData.self, from: data)
        XCTAssertEqual(decoded, lib)

        let now: Double = 1_800_000_000
        XCTAssertEqual(CourseLibraryData.relativeTimeLabel(now - 20, now: now), "刚刚")
        XCTAssertEqual(CourseLibraryData.relativeTimeLabel(now - 600, now: now), "10 分钟前")
        XCTAssertTrue(CourseLibraryData.relativeTimeLabel(now - 86400 * 6, now: now).contains("月"))
    }
}
