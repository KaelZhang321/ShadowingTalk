import XCTest
import SQLite3
@testable import ShadowCore

final class AppDatabaseTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shadow_sqlite_tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func dbURL() -> URL { tempDir.appendingPathComponent("shadowing.sqlite") }

    func testRelationalTablesRoundTripAndReopenPersistence() throws {
        let db = AppDatabase(url: dbURL())

        var v = VocabEntry(st: 2, at: "3 天后", word: "grit", addedTs: 1000)
        v.st = 1
        db.saveVocab(["grit": v])
        db.saveState("progress", ProgressStore())

        let card = SrsCard(id: "word:abc", kind: "word", front: "grit", back: "毅力", ipa: "ɡrɪt", note: "",
                           sourceSentence: "Grit matters.", sourceZh: "", contextBefore: "", contextAfter: "",
                           vid: "vid1", courseTitle: "课", sec: 1, si: 0, startMs: 100, endMs: 500,
                           dueDay: 20000, originDevice: "mac")
        db.saveSrs(cards: [card])
        XCTAssertEqual(db.loadSrs().count, 1)
        XCTAssertEqual(db.loadSrs().first?.stability, card.stability)

        // 中文、特殊引号与 emoji 注入安全（参数绑定不拼 SQL）
        let tricky = SrsCard(id: "phrase:x'; DROP TABLE vocab;--", kind: "phrase", front: "good morning", back: "早上好",
                             ipa: "", note: "引号\"测试", sourceSentence: "", sourceZh: "", contextBefore: "", contextAfter: "",
                             vid: "", courseTitle: "", sec: 0, si: 0, startMs: 0, endMs: 0, dueDay: 20001, originDevice: "mac")
        db.saveSrs(cards: [card, tricky])
        XCTAssertEqual(db.loadSrs().count, 2)
        XCTAssertEqual(db.loadVocab().count, 1)
        XCTAssertEqual(db.loadSrs().last?.front, "good morning")

        // 可独立用 SQL 做关系查询
        let phrases = try db.rows("SELECT kind, front FROM srs_cards WHERE due_day <= ?", [.int(20000)]) { s -> String in
            String(cString: sqlite3_column_text(s, 0)) + ":" + String(cString: sqlite3_column_text(s, 1))
        }
        XCTAssertEqual(phrases, ["word:grit"])

        // 设置项读写
        db.setSetting("sevenStep", forKey: "shadow.learningTrack")
        db.setSetting(nil, forKey: "shadow.learningTrack")
        XCTAssertNil(db.getSetting("shadow.learningTrack"))

        // 重新打开文件持久化仍在
        let reopened = AppDatabase(url: dbURL())
        XCTAssertEqual(reopened.loadSrs().count, 2)
        XCTAssertEqual(reopened.loadVocab()["grit"]?.st, 1)

        // 删除同步：传空数组后表清空
        reopened.saveSrs(cards: [])
        XCTAssertEqual(AppDatabase(url: dbURL()).loadSrs().count, 0)
    }

    func testMindMapAndVideoCacheInSQLite() throws {
        let db = AppDatabase(url: dbURL())
        let doc = MindMapDocument(videoId: "vid/1", title: "测试导图", source: "local",
                                  root: MindMapNode(title: "根"))
        let data = try JSONEncoder().encode(doc)
        db.saveMindMapData(vid: "vid_1", data: data)
        let got = try JSONDecoder().decode(MindMapDocument.self, from: db.mindMapData(vid: "vid_1")!)
        XCTAssertEqual(got.title, "测试导图")

        db.saveVideoData(vid: "abc", data: Data("{\"id\":\"abc\"}".utf8))
        XCTAssertNotNil(db.videoData(vid: "abc"))
    }

    func testLegacyJSONAndUserDefaultsMigrationArchivesOldFiles() throws {
        let fm = FileManager.default
        let dataDir = tempDir.appendingPathComponent("ParrotShadowing", isDirectory: true)
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let mmDir = dataDir.appendingPathComponent("mindmaps", isDirectory: true)
        try fm.createDirectory(at: mmDir, withIntermediateDirectories: true)
        let cacheDir = tempDir.appendingPathComponent("VideoCache", isDirectory: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        // 写旧版 JSON 文件
        let vocabDict = ["perseverance": VocabEntry(st: 3, at: "7 天后", word: "perseverance", addedTs: 123.5)]
        try JSONEncoder().encode(vocabDict).write(to: dataDir.appendingPathComponent("vocab.json"))
        try Data("{\"order\":[],\"items\":{}}".utf8).write(to: dataDir.appendingPathComponent("phrases.json"))
        try JSONEncoder().encode(ProgressStore()).write(to: dataDir.appendingPathComponent("progress.json"))
        let prompt = [PromptFeature(id: "p1", title: "自定义卡", detail: "", prompt: "解析 {{sentence}}", builtin: false)]
        try JSONEncoder().encode(prompt).write(to: dataDir.appendingPathComponent("prompts.json"))
        try Data("{}".utf8).write(to: mmDir.appendingPathComponent("v1.json"))
        try Data("{}".utf8).write(to: cacheDir.appendingPathComponent("vid1.json"))

        // 隔离的 UserDefaults suite
        let suiteName = "test.shadow.migration.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }
        defs.set("ls100", forKey: "shadow.learningTrack")
        defs.set(["old-card-1"], forKey: "shadow.srsRemovedIds")

        let db = AppDatabase(url: dataDir.appendingPathComponent("shadowing.sqlite"))
        XCTAssertTrue(db.migrateLegacyIfNeeded(dataDir: dataDir, defaults: defs, videoCacheDir: cacheDir))

        // 数据完整进入 SQLite
        XCTAssertEqual(db.loadVocab()["perseverance"]?.st, 3)
        XCTAssertEqual(db.loadPrompts().first?.prompt, "解析 {{sentence}}")
        XCTAssertNotNil(db.rawStateBlob("progress"))
        XCTAssertNotNil(db.mindMapData(vid: "v1"))
        XCTAssertNotNil(db.videoData(vid: "vid1"))
        XCTAssertEqual(db.getSetting("shadow.learningTrack"), "ls100")

        // 旧 JSON 已从运行目录移走并归档到 backups/pre-sqlite-*
        XCTAssertFalse(fm.fileExists(atPath: dataDir.appendingPathComponent("vocab.json").path))
        XCTAssertFalse(fm.fileExists(atPath: dataDir.appendingPathComponent("phrases.json").path))
        XCTAssertFalse(fm.fileExists(atPath: mmDir.appendingPathComponent("v1.json").path))
        XCTAssertFalse(fm.fileExists(atPath: cacheDir.appendingPathComponent("vid1.json").path))
        let backups = try fm.contentsOfDirectory(at: dataDir.appendingPathComponent("backups"), includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 1)
        let bdir = backups[0]
        XCTAssertTrue(fm.fileExists(atPath: bdir.appendingPathComponent("vocab.json").path))
        XCTAssertTrue(fm.fileExists(atPath: bdir.appendingPathComponent("mindmaps/v1.json").path))
        XCTAssertTrue(fm.fileExists(atPath: bdir.appendingPathComponent("video_cache/vid1.json").path))
        XCTAssertTrue(fm.fileExists(atPath: bdir.appendingPathComponent("userdefaults_shadow.plist").path))

        // UserDefaults 已清除已迁移键
        XCTAssertNil(defs.object(forKey: "shadow.learningTrack"))
        XCTAssertNil(defs.object(forKey: "shadow.srsRemovedIds"))

        // 二次调用幂等：不会重复迁移或覆盖新写入的数据
        db.saveVocab(["grit": VocabEntry(st: 0, at: "今天", word: "grit", addedTs: 999)])
        XCTAssertFalse(db.migrateLegacyIfNeeded(dataDir: dataDir, defaults: defs, videoCacheDir: cacheDir))
        XCTAssertEqual(db.loadVocab().count, 1)
        XCTAssertEqual(db.loadVocab()["grit"]?.st, 0)
    }

    func testEmptyFreshDirectoryMigrationCreatesDatabaseOnly() throws {
        let db = AppDatabase(url: dbURL())
        let sname = "test.empty.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: sname)!
        defer { suite.removePersistentDomain(forName: sname) }
        XCTAssertTrue(db.migrateLegacyIfNeeded(dataDir: tempDir, defaults: suite, videoCacheDir: tempDir))
        XCTAssertFalse(db.migrateLegacyIfNeeded(dataDir: tempDir, defaults: suite, videoCacheDir: tempDir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbURL().path))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
        XCTAssertEqual(names.filter { $0.hasSuffix(".json") }, [])
    }
}
