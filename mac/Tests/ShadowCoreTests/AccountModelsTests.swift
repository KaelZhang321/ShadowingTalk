import XCTest
@testable import ShadowCore

final class AccountModelsTests: XCTestCase {
    func testAccountUserDecode() throws {
        let json = #"{"id":"usr_1","email":"a@b.com","username":"Kael","createdAt":123.5}"#
        let u = try JSONDecoder().decode(AccountUser.self, from: Data(json.utf8))
        XCTAssertEqual(u.id, "usr_1")
        XCTAssertEqual(u.email, "a@b.com")
        XCTAssertEqual(u.username, "Kael")
        XCTAssertEqual(u.createdAt ?? 0, 123.5)
    }

    func testLearningProgressSnapshotRoundTrip() throws {
        var p = ProgressStore()
        p.markDone("vidA", 2)
        p.addFocus(seconds: 600, todayDays: 20000)
        p.last = LastSession(vid: "vidA", sec: 2, s: 3, step: 4, quick: false)
        var lib = CourseLibraryData()
        lib.toggleFavorite(vid: "vidA", now: 1000)
        lib.markStudying(vid: "vidA", section: 2, now: 1001)
        var growth = GrowthLedger()
        growth.recordPracticedSentence("vidA:2000", today: 20000)
        let snap = LearningProgressSnapshot(
            updatedAt: 123456.5,
            progress: p, courseLibrary: lib, growth: growth,
            ls100: LS100Archive(), vocab: [:],
            phrases: PhraseSyncBundle(order: [], items: [:]),
            review: [], srs: [], attempts: [], lessons: [])
        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(LearningProgressSnapshot.self, from: data)
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.device, "mac")
        XCTAssertEqual(decoded.platform, "macOS")
        XCTAssertEqual(decoded.updatedAt, 123456.5, accuracy: 0.001)
        XCTAssertTrue(decoded.progress.isDone("vidA", 2))
        XCTAssertEqual(decoded.progress.totalFocusSec, 600)
        XCTAssertEqual(decoded.progress.last.vid, "vidA")
        XCTAssertTrue(decoded.courseLibrary.isFavorite("vidA"))
        XCTAssertEqual(decoded.courseLibrary.markedSection(for: "vidA"), 2)
        XCTAssertTrue(decoded.growth.extraSentenceDays.values.contains { $0 == ["vidA:2000"] })
    }
}
