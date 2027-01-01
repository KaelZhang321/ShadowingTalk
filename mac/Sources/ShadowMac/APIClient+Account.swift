import Foundation
import ShadowCore

extension APIClient {
    private func accountRequest(_ base: String, path: String, method: String = "GET",
                                token: String? = nil, body: [String: Any]? = nil,
                                timeout: TimeInterval = 20) async throws -> (Int, Data, [String: Any]) {
        let b = normalizeBase(base)
        guard let url = URL(string: b + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let host = url.host?.lowercased() ?? ""
        let session: URLSession
        if host == "127.0.0.1" || host == "localhost" {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.connectionProxyDictionary = [:]
            session = URLSession(configuration: cfg)
        } else {
            session = URLSession.shared
        }
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw APIError.network("无法连接账号服务器：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, data, obj)
    }

    private func decodeAccount<T: Decodable>(_ type: T.Type, code: Int, data: Data, obj: [String: Any]) throws -> T {
        guard (200..<300).contains(code) else {
            let detail = (obj["detail"] as? String) ?? (obj["error"] as? String) ?? "请求失败"
            throw APIError.http(code, detail)
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw APIError.network("账号服务器返回解析失败：\(error.localizedDescription)") }
    }

    func accountRegister(base: String, email: String, password: String, username: String, platform: String = "mac", device: String = "macOS") async throws -> AccountAuthResponse {
        let (code, data, obj) = try await accountRequest(base, path: "/api/auth/register", method: "POST", body: [
            "email": email, "password": password, "username": username, "platform": platform, "device": device
        ], timeout: 20)
        return try decodeAccount(AccountAuthResponse.self, code: code, data: data, obj: obj)
    }

    func accountLogin(base: String, email: String, password: String, platform: String = "mac", device: String = "macOS") async throws -> AccountAuthResponse {
        let (code, data, obj) = try await accountRequest(base, path: "/api/auth/login", method: "POST", body: [
            "email": email, "password": password, "platform": platform, "device": device
        ], timeout: 20)
        return try decodeAccount(AccountAuthResponse.self, code: code, data: data, obj: obj)
    }

    func accountLogout(base: String, token: String) async {
        _ = try? await accountRequest(base, path: "/api/auth/logout", method: "POST", token: token, timeout: 8)
    }

    func accountMe(base: String, token: String) async throws -> AccountUser {
        let (code, data, obj) = try await accountRequest(base, path: "/api/auth/me", token: token, timeout: 10)
        let res: AccountMeResponse = try decodeAccount(AccountMeResponse.self, code: code, data: data, obj: obj)
        return res.user
    }

    func accountSyncPull(base: String, token: String) async throws -> AccountSyncPullResponse {
        let (code, data, obj) = try await accountRequest(base, path: "/api/sync/progress", token: token, timeout: 25)
        return try decodeAccount(AccountSyncPullResponse.self, code: code, data: data, obj: obj)
    }

    func accountSyncPush(base: String, token: String, snapshot: LearningProgressSnapshot) async throws -> AccountSyncPushResponse {
        let encoded = try JSONEncoder().encode(snapshot)
        guard let payload = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw APIError.network("本地学习进度序列化失败")
        }
        let (code, data, obj) = try await accountRequest(base, path: "/api/sync/progress", method: "POST", token: token, body: [
            "payload": payload,
            "updatedAt": snapshot.updatedAt,
            "device": snapshot.device,
            "platform": snapshot.platform
        ], timeout: 45)
        return try decodeAccount(AccountSyncPushResponse.self, code: code, data: data, obj: obj)
    }
}
