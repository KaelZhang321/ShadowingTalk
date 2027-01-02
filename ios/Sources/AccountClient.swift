import Foundation

private struct AccountErrorEnvelope: Decodable {
    let error: String?
    let detail: String?
    let code: String?
}

private struct AccountOKReply: Decodable {
    let ok: Bool?
}

enum AccountClientError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let value): return value
        }
    }
}

/// Reserved client for docs/ACCOUNT_SYNC_API.md endpoints.
struct AccountClient {
    static let defaultBaseURL = "https://152.136.109.23"

    let baseURL: String

    init(baseURL: String) {
        self.baseURL = AccountClient.normalizeBase(baseURL)
    }

    static func normalizeBase(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value.isEmpty ? defaultBaseURL : value
    }

    private func makeURL(path: String) throws -> URL {
        guard let url = URL(string: baseURL + path),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              url.host != nil,
              url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else {
            throw AccountClientError.message("账号服务器地址无效或未使用 HTTPS：\(baseURL)")
        }
        return url
    }

    private func request<T: Decodable>(
        _ type: T.Type,
        path: String,
        method: String = "GET",
        token: String? = nil,
        body: [String: Any]? = nil,
        timeout: TimeInterval = 20
    ) async throws -> T {
        var request = URLRequest(url: try makeURL(path: path), timeoutInterval: timeout)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 10
        let session = URLSession(configuration: configuration, delegate: SameOriginDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw AccountClientError.message("账号服务器请求超时，请检查网络后重试。")
        } catch {
            throw AccountClientError.message("无法连接账号服务器：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw AccountClientError.message("未收到有效的账号服务响应。")
        }
        guard (200...299).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(AccountErrorEnvelope.self, from: data)
            let message = envelope?.detail ?? envelope?.error ?? "账号服务返回 HTTP \(http.statusCode)"
            throw AccountClientError.message(message)
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw AccountClientError.message("账号服务返回格式异常，请稍后重试。")
        }
    }

    func register(email: String, password: String, username: String, platform: String = "ios", device: String = "iPhone") async throws -> AccountAuthResponse {
        try await request(AccountAuthResponse.self, path: "/api/auth/register", method: "POST", body: [
            "email": email,
            "password": password,
            "username": username,
            "platform": platform,
            "device": device
        ], timeout: 20)
    }

    func login(email: String, password: String, platform: String = "ios", device: String = "iPhone") async throws -> AccountAuthResponse {
        try await request(AccountAuthResponse.self, path: "/api/auth/login", method: "POST", body: [
            "email": email,
            "password": password,
            "platform": platform,
            "device": device
        ], timeout: 20)
    }

    func logout(token: String) async {
        _ = try? await request(AccountOKReply.self, path: "/api/auth/logout", method: "POST", token: token, timeout: 8)
    }

    func me(token: String) async throws -> AccountUser {
        let response = try await request(AccountMeResponse.self, path: "/api/auth/me", token: token, timeout: 10)
        return response.user
    }

    func meSession(token: String) async throws -> AccountMeResponse {
        try await request(AccountMeResponse.self, path: "/api/auth/me", token: token, timeout: 10)
    }

    func pullProgress(token: String) async throws -> AccountSyncPullResponse {
        try await request(AccountSyncPullResponse.self, path: "/api/sync/progress", token: token, timeout: 25)
    }

    func pushProgress(token: String, snapshot: LearningProgressSnapshot, force: Bool = false) async throws -> AccountSyncPushResponse {
        let encoded = try JSONEncoder().encode(snapshot)
        guard let payload = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw AccountClientError.message("本地进度快照序列化失败。")
        }
        return try await request(AccountSyncPushResponse.self, path: "/api/sync/progress", method: "POST", token: token, body: [
            "payload": payload,
            "updatedAt": snapshot.updatedAt,
            "device": snapshot.device,
            "platform": snapshot.platform,
            "force": force
        ], timeout: 45)
    }

    func sessions(token: String) async throws -> [AccountDeviceSession] {
        let response = try await request(AccountSessionsResponse.self, path: "/api/auth/sessions", token: token, timeout: 12)
        return response.items
    }

    func revokeSession(token: String, sessionId: String? = nil, othersOnly: Bool = false) async throws -> AccountRevokeSessionsResponse {
        var body: [String: Any] = ["othersOnly": othersOnly]
        if let sessionId { body["sessionId"] = sessionId }
        return try await request(AccountRevokeSessionsResponse.self, path: "/api/auth/sessions/revoke", method: "POST", token: token, body: body, timeout: 12)
    }

    func rotateCloudToken(token: String) async throws -> String {
        let response = try await request(AccountRotateCloudTokenResponse.self, path: "/api/auth/rotate-cloud-token", method: "POST", token: token, body: [:], timeout: 12)
        return response.cloudToken
    }
}
