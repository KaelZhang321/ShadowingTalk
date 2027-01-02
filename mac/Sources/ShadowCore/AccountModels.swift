import Foundation

/// 账号信息（Mac / iOS 共用接口结构）。
public struct AccountUser: Codable, Equatable, Identifiable {
    public var id: String
    public var email: String
    public var username: String
    public var createdAt: Double?

    public init(id: String, email: String, username: String, createdAt: Double? = nil) {
        self.id = id; self.email = email; self.username = username; self.createdAt = createdAt
    }
}

public struct AccountAuthResponse: Codable, Equatable {
    public var ok: Bool?
    public var token: String
    public var cloudToken: String?
    public var expiresAt: Double?
    public var user: AccountUser
}

public struct AccountMeResponse: Codable {
    public var ok: Bool?
    public var user: AccountUser
    public var cloudToken: String?
}

public struct AccountSyncPullResponse: Codable {
    public var ok: Bool?
    public var hasData: Bool
    public var revision: Int
    public var updatedAt: Double
    public var device: String?
    public var platform: String?
    public var payload: LearningProgressSnapshot?
}

public struct AccountSyncPushResponse: Codable {
    public var ok: Bool?
    public var accepted: Bool
    public var revision: Int
    public var updatedAt: Double
    public var device: String?
    public var platform: String?
    public var detail: String?
}

/// 短语库同步载荷（保留顺序与完整词条）。
public struct PhraseSyncBundle: Codable, Equatable {
    public var order: [String]
    public var items: [String: PhraseEntry]

    public init(order: [String], items: [String: PhraseEntry]) {
        self.order = order; self.items = items
    }
}

/// 学习进度快照：账号云同步的完整载荷，iOS 端后续复用同一 schema。
public struct LearningProgressSnapshot: Codable {
    public var schemaVersion: Int
    public var device: String
    public var platform: String
    public var updatedAt: Double
    public var progress: ProgressStore
    public var courseLibrary: CourseLibraryData
    public var growth: GrowthLedger
    public var ls100: LS100Archive
    public var vocab: [String: VocabEntry]
    public var phrases: PhraseSyncBundle
    public var review: [ReviewItem]
    public var srs: [SrsCard]
    public var attempts: [AttemptRecord]
    public var lessons: [IntensiveLesson]

    public init(schemaVersion: Int = 1, device: String = "mac", platform: String = "macOS",
                updatedAt: Double = Date().timeIntervalSince1970,
                progress: ProgressStore, courseLibrary: CourseLibraryData,
                growth: GrowthLedger, ls100: LS100Archive,
                vocab: [String: VocabEntry], phrases: PhraseSyncBundle,
                review: [ReviewItem], srs: [SrsCard],
                attempts: [AttemptRecord], lessons: [IntensiveLesson]) {
        self.schemaVersion = schemaVersion
        self.device = device
        self.platform = platform
        self.updatedAt = updatedAt
        self.progress = progress
        self.courseLibrary = courseLibrary
        self.growth = growth
        self.ls100 = ls100
        self.vocab = vocab
        self.phrases = phrases
        self.review = review
        self.srs = srs
        self.attempts = attempts
        self.lessons = lessons
    }
}
