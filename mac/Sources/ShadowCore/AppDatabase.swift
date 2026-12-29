import Foundation
import SQLite3

// MARK: - macOS 系统内置 SQLite 数据库（libsqlite3，无第三方依赖）
//
// 存储位置：~/Library/Application Support/ParrotShadowing/shadowing.sqlite
// - 学习进度 / 偏好 / 课程库 / 成长 / 100LS：state_blobs（Codable 二进制载荷）
// - 生词 / 短语 / 复习队列 / SRS 卡片 / 精讲 / 录音索引 / Prompt 卡：独立关系表（常用字段独立成列 + 完整 Codable 载荷）
// - 思维导图缓存 / 课程详情离线缓存：独立表（替代 mindmaps/*.json 与 Caches/*.json）
// - 设置项（原 UserDefaults 的 shadow.*）：settings 表
// 首次启动自动迁移旧 JSON 文件与 UserDefaults，事务校验通过后把旧 JSON 移入 backups/pre-sqlite-* 归档目录，
// 运行期只读写 SQLite，不再读写业务 JSON 文件或 UserDefaults。

public enum SQLValue {
    case text(String)
    case int(Int64)
    case double(Double)
    case blob(Data)
    case null
}

public enum AppDatabaseError: Error, LocalizedError {
    case openFailed(String)
    case sqlFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let m): return "SQLite 打开失败：\(m)"
        case .sqlFailed(let m): return "SQLite 执行失败：\(m)"
        }
    }
}

public final class AppDatabase: @unchecked Sendable {
    public let url: URL
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var transactionDepth = 0
    private static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static let sharedLock = NSLock()
    private static var _shared: AppDatabase?

    /// 默认数据库：测试模式落在独立临时目录，绝不触碰用户真实数据库。
    public static var shared: AppDatabase {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        if let s = _shared { return s }
        let db = AppDatabase(url: defaultURL())
        _shared = db
        return db
    }

    @discardableResult
    public static func configureDefault(url: URL) -> AppDatabase {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        if let s = _shared, s.url == url { return s }
        if _shared != nil {
            // 测试切换目录时允许替换默认实例（旧实例由引用方继续持有）
        }
        let db = AppDatabase(url: url)
        _shared = db
        return db
    }

    public static func defaultURL() -> URL {
        let args = CommandLine.arguments
        if args.contains("--ui-snapshot") || args.contains("--selfcheck") || args.contains("--mode-audit") {
            return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_shadow_test_support/shadowing.sqlite")
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing", isDirectory: true)
        return dir.appendingPathComponent("shadowing.sqlite")
    }

    public init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? open()
    }

    deinit {
        if let h = handle { sqlite3_close(h) }
    }

    private func open() throws {
        lock.lock()
        defer { lock.unlock() }
        if handle != nil { return }
        var h: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &h, flags, nil) == SQLITE_OK, let opened = h else {
            let msg = h.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if let h { sqlite3_close(h) }
            throw AppDatabaseError.openFailed(msg)
        }
        handle = opened
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try exec("PRAGMA busy_timeout=5000;")
        try exec("PRAGMA foreign_keys=ON;")
        try createSchema()
    }

    private func createSchema() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS state_blobs (
            key TEXT PRIMARY KEY,
            payload BLOB NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS vocab (
            word TEXT PRIMARY KEY,
            st INTEGER NOT NULL,
            at_label TEXT NOT NULL,
            added_ts REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS phrases (
            id TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            english TEXT NOT NULL,
            chinese TEXT NOT NULL,
            vid TEXT NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS review_items (
            k TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            text TEXT NOT NULL,
            due_day INTEGER NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS srs_cards (
            id TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            kind TEXT NOT NULL,
            front TEXT NOT NULL,
            due_day INTEGER NOT NULL,
            stability REAL NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS lessons (
            id TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            vid TEXT NOT NULL,
            english TEXT NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS attempts (
            id TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS prompts (
            id TEXT PRIMARY KEY,
            pos INTEGER NOT NULL,
            title TEXT NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS mindmaps (
            vid TEXT PRIMARY KEY,
            payload BLOB NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS video_cache (
            vid TEXT PRIMARY KEY,
            payload BLOB NOT NULL,
            updated_at REAL NOT NULL
        );
        """)
    }

    // MARK: - 底层 SQL 封装（全部使用预处理参数绑定）

    private func bind(_ values: [SQLValue], to stmt: OpaquePointer) {
        for (i, v) in values.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .text(let s):
                sqlite3_bind_text(stmt, idx, s, -1, Self.transientDestructor)
            case .int(let n):
                sqlite3_bind_int64(stmt, idx, n)
            case .double(let d):
                sqlite3_bind_double(stmt, idx, d)
            case .blob(let d):
                if d.isEmpty {
                    sqlite3_bind_blob(stmt, idx, "", 0, Self.transientDestructor)
                } else {
                    d.withUnsafeBytes { buf in
                        sqlite3_bind_blob(stmt, idx, buf.baseAddress, Int32(d.count), Self.transientDestructor)
                    }
                }
            case .null:
                sqlite3_bind_null(stmt, idx)
            }
        }
    }

    @discardableResult
    public func exec(_ sql: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return false }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(h, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(h))
            sqlite3_free(err)
            throw AppDatabaseError.sqlFailed("\(sql): \(msg)")
        }
        return true
    }

    @discardableResult
    public func run(_ sql: String, _ values: [SQLValue] = []) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            let msg = String(cString: sqlite3_errmsg(h))
            throw AppDatabaseError.sqlFailed("\(sql): \(msg)")
        }
        defer { sqlite3_finalize(s) }
        bind(values, to: s)
        let rc = sqlite3_step(s)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw AppDatabaseError.sqlFailed("\(sql): rc=\(rc) \(String(cString: sqlite3_errmsg(h)))")
        }
        return true
    }

    public func rows<T>(_ sql: String, _ values: [SQLValue] = [], map: (OpaquePointer) -> T) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw AppDatabaseError.sqlFailed("\(sql): \(String(cString: sqlite3_errmsg(h)))")
        }
        defer { sqlite3_finalize(s) }
        bind(values, to: s)
        var out: [T] = []
        while sqlite3_step(s) == SQLITE_ROW {
            out.append(map(s))
        }
        return out
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let isOuter = transactionDepth == 0
        if isOuter { try exec("BEGIN IMMEDIATE") }
        transactionDepth += 1
        defer { transactionDepth -= 1 }
        do {
            let result = try body()
            if isOuter { try exec("COMMIT") }
            return result
        } catch {
            if isOuter { try? exec("ROLLBACK") }
            throw error
        }
    }

    // MARK: - 元数据与设置

    public func metaValue(_ key: String) -> String? {
        (try? rows("SELECT value FROM meta WHERE key = ? LIMIT 1", [.text(key)], map: { s -> String? in
            sqlite3_column_text(s, 0).map { String(cString: $0) }
        }))?.first ?? nil
    }

    public func setMeta(_ key: String, _ value: String) {
        _ = try? run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [.text(key), .text(value)])
    }

    public func getSetting(_ key: String) -> String? {
        (try? rows("SELECT value FROM settings WHERE key = ? LIMIT 1", [.text(key)], map: { s -> String? in
            sqlite3_column_text(s, 0).map { String(cString: $0) }
        }))?.first ?? nil
    }

    public func setSetting(_ value: String?, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        if let value {
            _ = try? run("INSERT OR REPLACE INTO settings (key, value, updated_at) VALUES (?, ?, ?)",
                         [.text(key), .text(value), .double(Date().timeIntervalSince1970)])
        } else {
            _ = try? run("DELETE FROM settings WHERE key = ?", [.text(key)])
        }
    }

    public func allSettings() -> [String: String] {
        let pairs = (try? rows("SELECT key, value FROM settings", [], map: { s -> (String, String)? in
            guard let k = sqlite3_column_text(s, 0).map({ String(cString: $0) }),
                  let v = sqlite3_column_text(s, 1).map({ String(cString: $0) }) else { return nil }
            return (k, v)
        })) ?? []
        return Dictionary(pairs.compactMap { $0 }, uniquingKeysWith: { _, b in b })
    }

    // MARK: - 单例状态（Codable Blob）

    public func saveState<T: Encodable>(_ key: String, _ value: T) {
        guard let d = try? JSONEncoder().encode(value) else { return }
        _ = try? run("INSERT OR REPLACE INTO state_blobs (key, payload, updated_at) VALUES (?, ?, ?)",
                     [.text(key), .blob(d), .double(Date().timeIntervalSince1970)])
    }

    public func loadState<T: Decodable>(_ key: String, as type: T.Type = T.self) -> T? {
        guard let d = rawStateBlob(key) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }

    public func rawStateBlob(_ key: String) -> Data? {
        let blobs = (try? rows("SELECT payload FROM state_blobs WHERE key = ? LIMIT 1", [.text(key)], map: { s -> Data? in
            guard let bytes = sqlite3_column_blob(s, 0) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))
        })) ?? []
        return blobs.first ?? nil
    }

    // MARK: - 关系集合读写（每行一条记录，payload 保留完整 Codable 字段）

    private func syncRows(table: String, idCol: String, values rows: [(id: String, cols: [SQLValue])], insertSQL: String) throws {
        try transaction {
            try exec("DELETE FROM \(table)")
            for r in rows {
                try run(insertSQL, r.cols)
            }
        }
        _ = idCol
    }

    public func saveVocab(_ dict: [String: VocabEntry]) {
        let rows: [(String, [SQLValue])] = dict.keys.sorted().compactMap { k in
            guard let e = dict[k] else { return nil }
            return (k, [.text(k), .int(Int64(e.st)), .text(e.at), .double(e.addedTs)])
        }
        try? syncRows(table: "vocab", idCol: "word", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO vocab (word, st, at_label, added_ts) VALUES (?, ?, ?, ?)")
    }

    public func loadVocab() -> [String: VocabEntry] {
        let rows = (try? rows("SELECT word, st, at_label, added_ts FROM vocab", [], map: { s -> (String, VocabEntry) in
            let w = sqlite3_column_text(s, 0).map { String(cString: $0) } ?? ""
            let label = sqlite3_column_text(s, 2).map { String(cString: $0) } ?? ""
            let e = VocabEntry(st: Int(sqlite3_column_int(s, 1)), at: label, word: w, addedTs: sqlite3_column_double(s, 3))
            return (w, e)
        })) ?? []
        return Dictionary(rows, uniquingKeysWith: { _, b in b })
    }

    public func savePhrases(order: [String], items: [String: PhraseEntry]) {
        var list: [(String, [SQLValue])] = []
        for (i, id) in order.enumerated() {
            guard let p = items[id], let d = try? JSONEncoder().encode(p) else { continue }
            list.append((id, [.text(id), .int(Int64(i)), .text(p.english), .text(p.chinese), .text(p.vid), .blob(d)]))
        }
        for (id, p) in items where !order.contains(id) {
            guard let d = try? JSONEncoder().encode(p) else { continue }
            list.append((id, [.text(id), .int(Int64(list.count)), .text(p.english), .text(p.chinese), .text(p.vid), .blob(d)]))
        }
        try? syncRows(table: "phrases", idCol: "id", values: list,
                      insertSQL: "INSERT OR REPLACE INTO phrases (id, pos, english, chinese, vid, payload) VALUES (?, ?, ?, ?, ?, ?)")
    }

    public func loadPhrases() -> (order: [String], items: [String: PhraseEntry]) {
        let pairs = (try? rows("SELECT id, payload FROM phrases ORDER BY pos ASC", [], map: { s -> (String, PhraseEntry)? in
            guard let id = sqlite3_column_text(s, 0).map({ String(cString: $0) }) else { return nil }
            let bytes = sqlite3_column_blob(s, 1)
            let data = bytes.map { Data(bytes: $0, count: Int(sqlite3_column_bytes(s, 1))) } ?? Data()
            guard let p = try? JSONDecoder().decode(PhraseEntry.self, from: data) else { return nil }
            return (id, p)
        }))?.compactMap { $0 } ?? []
        var items: [String: PhraseEntry] = [:]
        for (id, p) in pairs { items[id] = p }
        return (pairs.map { $0.0 }, items)
    }

    public func saveReview(items: [ReviewItem]) {
        let rows: [(String, [SQLValue])] = items.enumerated().compactMap { i, r in
            guard let d = try? JSONEncoder().encode(r) else { return nil }
            return (r.text, [.text(r.text.lowercased()), .int(Int64(i)), .text(r.text), .int(Int64(r.dueDay)), .blob(d)])
        }
        try? syncRows(table: "review_items", idCol: "k", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO review_items (k, pos, text, due_day, payload) VALUES (?, ?, ?, ?, ?)")
    }

    public func loadReview() -> [ReviewItem] {
        (try? rows("SELECT payload FROM review_items ORDER BY pos ASC", [], map: { s -> ReviewItem? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return try? JSONDecoder().decode(ReviewItem.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
        }))?.compactMap { $0 } ?? []
    }

    public func saveSrs(cards: [SrsCard]) {
        let rows: [(String, [SQLValue])] = cards.enumerated().compactMap { i, c in
            guard let d = try? JSONEncoder().encode(c) else { return nil }
            return (c.id, [.text(c.id), .int(Int64(i)), .text(c.kind), .text(c.front), .int(Int64(c.dueDay)), .double(c.stability), .blob(d)])
        }
        try? syncRows(table: "srs_cards", idCol: "id", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO srs_cards (id, pos, kind, front, due_day, stability, payload) VALUES (?, ?, ?, ?, ?, ?, ?)")
    }

    public func loadSrs() -> [SrsCard] {
        (try? rows("SELECT payload FROM srs_cards ORDER BY pos ASC", [], map: { s -> SrsCard? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return try? JSONDecoder().decode(SrsCard.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
        }))?.compactMap { $0 } ?? []
    }

    public func saveLessons(_ list: [IntensiveLesson]) {
        let rows: [(String, [SQLValue])] = list.enumerated().compactMap { i, l in
            guard let d = try? JSONEncoder().encode(l) else { return nil }
            return (l.id, [.text(l.id), .int(Int64(i)), .text(l.vid), .text(l.english), .blob(d)])
        }
        try? syncRows(table: "lessons", idCol: "id", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO lessons (id, pos, vid, english, payload) VALUES (?, ?, ?, ?, ?)")
    }

    public func loadLessons() -> [IntensiveLesson] {
        (try? rows("SELECT payload FROM lessons ORDER BY pos ASC", [], map: { s -> IntensiveLesson? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return try? JSONDecoder().decode(IntensiveLesson.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
        }))?.compactMap { $0 } ?? []
    }

    public func saveAttempts(_ list: [AttemptRecord]) {
        let rows: [(String, [SQLValue])] = list.enumerated().compactMap { i, a in
            guard let d = try? JSONEncoder().encode(a) else { return nil }
            return (a.id, [.text(a.id), .int(Int64(i)), .blob(d)])
        }
        try? syncRows(table: "attempts", idCol: "id", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO attempts (id, pos, payload) VALUES (?, ?, ?)")
    }

    public func loadAttempts() -> [AttemptRecord] {
        (try? rows("SELECT payload FROM attempts ORDER BY pos ASC", [], map: { s -> AttemptRecord? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return try? JSONDecoder().decode(AttemptRecord.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
        }))?.compactMap { $0 } ?? []
    }

    public func savePrompts(_ list: [PromptFeature]) {
        let rows: [(String, [SQLValue])] = list.enumerated().compactMap { i, p in
            guard let d = try? JSONEncoder().encode(p) else { return nil }
            return (p.id, [.text(p.id), .int(Int64(i)), .text(p.title), .blob(d)])
        }
        try? syncRows(table: "prompts", idCol: "id", values: rows,
                      insertSQL: "INSERT OR REPLACE INTO prompts (id, pos, title, payload) VALUES (?, ?, ?, ?)")
    }

    public func loadPrompts() -> [PromptFeature] {
        (try? rows("SELECT payload FROM prompts ORDER BY pos ASC", [], map: { s -> PromptFeature? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return try? JSONDecoder().decode(PromptFeature.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
        }))?.compactMap { $0 } ?? []
    }

    // MARK: - 思维导图与课程详情缓存（替代 JSON 磁盘缓存）

    public func saveMindMapData(vid: String, data: Data) {
        _ = try? run("INSERT OR REPLACE INTO mindmaps (vid, payload, updated_at) VALUES (?, ?, ?)",
                     [.text(vid), .blob(data), .double(Date().timeIntervalSince1970)])
    }

    public func mindMapData(vid: String) -> Data? {
        let blobs = (try? rows("SELECT payload FROM mindmaps WHERE vid = ? LIMIT 1", [.text(vid)], map: { s -> Data? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0)))
        })) ?? []
        return blobs.first ?? nil
    }

    public func saveVideoData(vid: String, data: Data) {
        _ = try? run("INSERT OR REPLACE INTO video_cache (vid, payload, updated_at) VALUES (?, ?, ?)",
                     [.text(vid), .blob(data), .double(Date().timeIntervalSince1970)])
    }

    public func videoData(vid: String) -> Data? {
        let blobs = (try? rows("SELECT payload FROM video_cache WHERE vid = ? LIMIT 1", [.text(vid)], map: { s -> Data? in
            guard let b = sqlite3_column_blob(s, 0) else { return nil }
            return Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0)))
        })) ?? []
        return blobs.first ?? nil
    }

    // MARK: - 首次启动迁移旧 JSON / UserDefaults 数据（先备份 → 事务写入 → 校验 → 归档移走）

    public static func defaultVideoCacheDir() -> URL? {
        try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ParrotShadowing/videos", isDirectory: true)
    }

    @discardableResult
    public func migrateLegacyIfNeeded(dataDir: URL, defaults: UserDefaults = .standard,
                                      videoCacheDir: URL? = defaultVideoCacheDir()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if metaValue("legacy_migrated_v1") == "1" { return false }

        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let backupDir = dataDir.appendingPathComponent("backups/pre-sqlite-\(stamp)", isDirectory: true)

        // 收集旧数据文件
        let legacyNames = ["progress.json", "review.json", "vocab.json", "phrases.json", "lessons.json",
                           "attempts.json", "srs_deck.json", "prompts.json", "prefs.json", "growth.json",
                           "course_library.json", "ls100.json"]
        var legacyFiles: [URL] = []
        for name in legacyNames {
            let u = dataDir.appendingPathComponent(name)
            if fm.fileExists(atPath: u.path) { legacyFiles.append(u) }
        }
        let mindMapDir = dataDir.appendingPathComponent("mindmaps", isDirectory: true)
        let mindMapFiles = (try? fm.contentsOfDirectory(at: mindMapDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" } ?? []

        let udDict = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("shadow.") }
        let videoFiles = videoCacheDir.flatMap { try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" } } ?? []
        let hadAnyLegacy = !legacyFiles.isEmpty || !mindMapFiles.isEmpty || !udDict.isEmpty || !videoFiles.isEmpty

        if hadAnyLegacy {
            try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            // 1) 先完整复制到备份目录
            for f in legacyFiles {
                try? fm.copyItem(at: f, to: backupDir.appendingPathComponent(f.lastPathComponent))
            }
            if !mindMapFiles.isEmpty {
                let bmm = backupDir.appendingPathComponent("mindmaps", isDirectory: true)
                try? fm.createDirectory(at: bmm, withIntermediateDirectories: true)
                for f in mindMapFiles { try? fm.copyItem(at: f, to: bmm.appendingPathComponent(f.lastPathComponent)) }
            }
            if !videoFiles.isEmpty {
                let bvc = backupDir.appendingPathComponent("video_cache", isDirectory: true)
                try? fm.createDirectory(at: bvc, withIntermediateDirectories: true)
                for f in videoFiles { try? fm.copyItem(at: f, to: bvc.appendingPathComponent(f.lastPathComponent)) }
            }
            if let udData = try? PropertyListSerialization.data(fromPropertyList: udDict, format: .xml, options: 0) {
                try? udData.write(to: backupDir.appendingPathComponent("userdefaults_shadow.plist"), options: .atomic)
            }
        }

        // 记录迁移前是否有独立 SRS 文件（决定是否需要从旧三源首次合并）
        let hadSrsFile = legacyFiles.contains { $0.lastPathComponent == "srs_deck.json" }

        // 2) 事务写入 SQLite
        do {
            try transaction {
                func readJSON<T: Decodable>(_ name: String, as type: T.Type) -> T? {
                    let u = dataDir.appendingPathComponent(name)
                    guard let d = try? Data(contentsOf: u) else { return nil }
                    return try? JSONDecoder().decode(type, from: d)
                }
                if let p = readJSON("progress.json", as: ProgressStore.self) { saveState("progress", p) }
                if let v = readJSON("vocab.json", as: [String: VocabEntry].self) { saveVocab(v) }
                if let l = readJSON("lessons.json", as: WrapperV2DTO.self) { saveLessons(l.lessons) }
                else if let arr = readJSON("lessons.json", as: [IntensiveLesson].self) { saveLessons(arr) }
                if let a = readJSON("attempts.json", as: [AttemptRecord].self) { saveAttempts(a) }
                if let pr = readJSON("prompts.json", as: [PromptFeature].self) {
                    savePrompts(pr)
                    setMeta("prompts_initialized", "1")
                }
                if let pf = readJSON("prefs.json", as: StudyPrefs.self) { saveState("prefs", pf) }
                if let g = readJSON("growth.json", as: GrowthLedger.self) { saveState("growth", g) }
                if let cl = readJSON("course_library.json", as: CourseLibraryData.self) { saveState("course_library", cl) }
                if let lsRaw = try? Data(contentsOf: dataDir.appendingPathComponent("ls100.json")),
                   let decoded = try? JSONDecoder().decode(LS100Archive.self, from: lsRaw) {
                    saveState("ls100", decoded)
                }

                // 复习队列（Wrapper 含 order + map）
                if let rd = try? Data(contentsOf: dataDir.appendingPathComponent("review.json")),
                   let w = try? JSONDecoder().decode(ReviewWrapperDTO.self, from: rd) {
                    saveReview(items: w.order.compactMap { w.map[$0] })
                }
                // 短语本
                if let pd = try? Data(contentsOf: dataDir.appendingPathComponent("phrases.json")),
                   let w = try? JSONDecoder().decode(PhraseWrapperDTO.self, from: pd) {
                    var ord = w.order.filter { w.items[$0] != nil }
                    for k in w.items.keys where !ord.contains(k) { ord.append(k) }
                    savePhrases(order: ord, items: w.items)
                }
                // SRS
                if let sd = try? Data(contentsOf: dataDir.appendingPathComponent("srs_deck.json")),
                   let w = try? JSONDecoder().decode(SrsWrapperDTO.self, from: sd) {
                    saveSrs(cards: w.order.compactMap { w.items[$0] })
                } else if let sd = try? Data(contentsOf: dataDir.appendingPathComponent("srs_deck.json")),
                          let arr = try? JSONDecoder().decode([SrsCard].self, from: sd) {
                    saveSrs(cards: arr)
                }

                // 思维导图缓存
                for f in mindMapFiles {
                    guard let d = try? Data(contentsOf: f) else { continue }
                    let vid = f.deletingPathExtension().lastPathComponent
                    saveMindMapData(vid: vid, data: d)
                }
                // 设置项
                for (k, val) in udDict {
                    if let s = val as? String { setSetting(s, forKey: k) }
                    else if let n = val as? NSNumber { setSetting(n.stringValue, forKey: k) }
                    else if let arr = val as? [String], let jd = try? JSONEncoder().encode(arr), let js = String(data: jd, encoding: .utf8) {
                        setSetting(js, forKey: k)
                    }
                }
                // 课程视频缓存
                for f in videoFiles {
                    guard let d = try? Data(contentsOf: f) else { continue }
                    saveVideoData(vid: f.deletingPathExtension().lastPathComponent, data: d)
                }
                setMeta("srs_legacy_file_present", hadSrsFile ? "1" : "0")
            }
        } catch {
            return false
        }

        // 3) 校验：源文件中的生词数与 DB 行数一致（若非空则必须完全匹配）
        if let vd = try? Data(contentsOf: dataDir.appendingPathComponent("vocab.json")),
           let srcVocab = try? JSONDecoder().decode([String: VocabEntry].self, from: vd) {
            let dbVocab = loadVocab()
            guard srcVocab.allSatisfy({ dbVocab[$0.key]?.word == $0.value.word && dbVocab[$0.key]?.st == $0.value.st }) else {
                return false
            }
        }

        setMeta("legacy_migrated_v1", "1")
        setMeta("legacy_migrated_at", ISO8601DateFormatter().string(from: Date()))

        // 4) 迁移校验通过：把旧 JSON 原文件移入归档备份目录（不留在运行目录、不删除备份），清除已迁移 UserDefaults
        if hadAnyLegacy {
            try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            func archiveAfterVerifiedCopy(_ src: URL, _ dst: URL) {
                guard fm.fileExists(atPath: src.path) else { return }
                if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
                let a = (try? fm.attributesOfItem(atPath: src.path))?[.size] as? NSNumber
                let b = (try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber
                if let a, let b, a == b { try? fm.removeItem(at: src) }
            }
            for f in legacyFiles { archiveAfterVerifiedCopy(f, backupDir.appendingPathComponent(f.lastPathComponent)) }
            if !mindMapFiles.isEmpty {
                let bmm = backupDir.appendingPathComponent("mindmaps", isDirectory: true)
                for f in mindMapFiles { archiveAfterVerifiedCopy(f, bmm.appendingPathComponent(f.lastPathComponent)) }
                if let remaining = try? fm.contentsOfDirectory(atPath: mindMapDir.path), remaining.isEmpty {
                    try? fm.removeItem(at: mindMapDir)
                }
            }
            for f in videoFiles {
                archiveAfterVerifiedCopy(f, backupDir.appendingPathComponent("video_cache/\(f.lastPathComponent)"))
            }
            for key in udDict.keys {
                defaults.removeObject(forKey: key)
            }
        }
        return true
    }

    // DTO 仅用于一次性迁移解码旧 Wrapper JSON（不在运行期落盘）
    private struct ReviewWrapperDTO: Codable { var order: [String]; var map: [String: ReviewItem] }
    private struct PhraseWrapperDTO: Codable { var order: [String]; var items: [String: PhraseEntry] }
    private struct SrsWrapperDTO: Codable { var order: [String]; var items: [String: SrsCard] }
    private struct WrapperV2DTO: Codable { var lessons: [IntensiveLesson] }
}

// MARK: - AppSettings：替代 UserDefaults 的 shadow.* 设置项（读写 SQLite settings 表）

public enum AppSettings {
    public static func string(_ key: String, default fallback: String = "") -> String {
        AppDatabase.shared.getSetting(key) ?? fallback
    }
    public static func optionalString(_ key: String) -> String? {
        AppDatabase.shared.getSetting(key)
    }
    public static func set(_ value: String, forKey key: String) {
        AppDatabase.shared.setSetting(value, forKey: key)
    }
    public static func remove(_ key: String) {
        AppDatabase.shared.setSetting(nil, forKey: key)
    }
    public static func bool(_ key: String, default fallback: Bool = false) -> Bool {
        guard let raw = AppDatabase.shared.getSetting(key) else { return fallback }
        return raw == "1" || raw.lowercased() == "true"
    }
    public static func set(_ value: Bool, forKey key: String) {
        AppDatabase.shared.setSetting(value ? "1" : "0", forKey: key)
    }
    public static func double(_ key: String, default fallback: Double = 0) -> Double {
        guard let raw = AppDatabase.shared.getSetting(key), let d = Double(raw) else { return fallback }
        return d
    }
    public static func set(_ value: Double, forKey key: String) {
        AppDatabase.shared.setSetting(String(value), forKey: key)
    }
    public static func int(_ key: String, default fallback: Int = 0) -> Int {
        guard let raw = AppDatabase.shared.getSetting(key), let n = Int(raw) else { return fallback }
        return n
    }
    public static func set(_ value: Int, forKey key: String) {
        AppDatabase.shared.setSetting(String(value), forKey: key)
    }
    public static func stringArray(_ key: String) -> [String] {
        guard let raw = AppDatabase.shared.getSetting(key), let data = raw.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return arr
    }
    public static func setArray(_ value: [String], forKey key: String) {
        guard let data = try? JSONEncoder().encode(value), let raw = String(data: data, encoding: .utf8) else { return }
        AppDatabase.shared.setSetting(raw, forKey: key)
    }
}
