import Foundation

/// Minimal JSON value used for the cross-device progress snapshot so iOS can
/// round-trip the shared schema without depending on macOS model types yet.
public enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public struct AccountUser: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var email: String
    public var username: String
    public var createdAt: Double?

    public init(id: String, email: String, username: String, createdAt: Double? = nil) {
        self.id = id
        self.email = email
        self.username = username
        self.createdAt = createdAt
    }
}

public struct AccountAuthResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var token: String
    public var cloudToken: String?
    public var expiresAt: Double?
    public var user: AccountUser

    public init(ok: Bool? = true, token: String, cloudToken: String? = nil, expiresAt: Double? = nil, user: AccountUser) {
        self.ok = ok
        self.token = token
        self.cloudToken = cloudToken
        self.expiresAt = expiresAt
        self.user = user
    }
}

public struct AccountMeResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var user: AccountUser
    public var cloudToken: String?

    public init(ok: Bool? = true, user: AccountUser, cloudToken: String? = nil) {
        self.ok = ok
        self.user = user
        self.cloudToken = cloudToken
    }
}

public struct AccountSyncPullResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var hasData: Bool
    public var revision: Int
    public var updatedAt: Double
    public var device: String?
    public var platform: String?
    public var storedAt: Double?
    public var payload: LearningProgressSnapshot?
}

public struct AccountSyncPushResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var accepted: Bool
    public var revision: Int
    public var updatedAt: Double
    public var device: String?
    public var platform: String?
    public var detail: String?
}

public struct AccountDeviceSession: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var platform: String
    public var device: String
    public var createdAt: Double
    public var lastSeenAt: Double
    public var expiresAt: Double
    public var current: Bool
}

public struct AccountSessionsResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var items: [AccountDeviceSession]
}

public struct AccountRevokeSessionsResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var revoked: Int
    public var items: [AccountDeviceSession]
}

public struct AccountRotateCloudTokenResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var cloudToken: String
}

/// Shared cross-device snapshot schema (docs/ACCOUNT_SYNC_API.md, v1).
/// Nested fields use JSONValue so Mac/TV payloads round-trip losslessly while
/// iOS prepares its own field mapping in a later version.
public struct LearningProgressSnapshot: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var device: String
    public var platform: String
    public var updatedAt: Double
    public var progress: JSONValue
    public var courseLibrary: JSONValue
    public var growth: JSONValue
    public var ls100: JSONValue
    public var vocab: JSONValue
    public var phrases: JSONValue
    public var review: JSONValue
    public var srs: JSONValue
    public var attempts: JSONValue
    public var lessons: JSONValue

    public init(
        schemaVersion: Int = 1,
        device: String = "iPhone",
        platform: String = "iOS",
        updatedAt: Double = Date().timeIntervalSince1970,
        progress: JSONValue = .object([
            "last": .object([:]),
            "done": .object([:]),
            "focus": .object([:]),
            "scores": .array([]),
            "loopCfg": .object([:]),
            "targetLevel": .string("")
        ]),
        courseLibrary: JSONValue = .object(["entries": .object([:])]),
        growth: JSONValue = .object(["extraSentenceDays": .object([:])]),
        ls100: JSONValue = .object(["sections": .object([:])]),
        vocab: JSONValue = .object([:]),
        phrases: JSONValue = .object(["order": .array([]), "items": .object([:])]),
        review: JSONValue = .array([]),
        srs: JSONValue = .array([]),
        attempts: JSONValue = .array([]),
        lessons: JSONValue = .array([])
    ) {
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
