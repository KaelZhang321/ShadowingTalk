import Foundation
import ShadowCore

enum APIError: LocalizedError {
    case badURL
    case http(Int, String)
    case audioUnavailable(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务器地址格式不正确"
        case .http(let code, let msg): return "HTTP \(code)：\(msg)"
        case .audioUnavailable(let msg): return msg.isEmpty ? "该课程暂无可播放音频源" : msg
        case .network(let msg): return msg
        }
    }
}

actor APIClient {
    static let shared = APIClient()

    nonisolated func normalizeBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return AppDefaults.defaultBase }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        return s
    }

    private func get<T: Decodable>(_ base: String, _ path: String, timeout: TimeInterval) async throws -> T {
        let b = normalizeBase(base)
        guard let url = URL(string: b + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.network("无法连接服务器 \(b)：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? (obj?["error"] as? String) ?? String(data: data, encoding: .utf8)?.prefix(120).description ?? ""
            if code == 502, (obj?["error"] as? String) == "audio_unavailable" {
                throw APIError.audioUnavailable(detail)
            }
            throw APIError.http(code, String(detail.prefix(200)))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.network("解析服务器返回失败：\(error.localizedDescription)")
        }
    }

    func health(_ base: String) async throws -> HealthInfo {
        try await get(base, "/api/health", timeout: 8)
    }

    func catalog(_ base: String) async throws -> CatalogResponse {
        try await get(base, "/api/catalog", timeout: 60)
    }

    func video(_ base: String, _ id: String, useDiskCache: Bool = true) async throws -> Video {
        let cacheDir = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ParrotShadowing/videos", isDirectory: true)
        if let cacheDir {
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
        let file = cacheDir?.appendingPathComponent("\(id).json")
        do {
            let v: Video = try await get(base, "/api/video/\(id)", timeout: 30)
            if let file {
                if let out = try? JSONEncoder().encode(v) { try? out.write(to: file, options: .atomic) }
            }
            return v
        } catch {
            // 网络失败但有本地缓存时兜底
            if useDiskCache, let file, let data = try? Data(contentsOf: file),
               let v = try? JSONDecoder().decode(Video.self, from: data) {
                return v
            }
            throw error
        }
    }

    func stream(_ base: String, _ id: String) async throws -> StreamInfo {
        let b = normalizeBase(base)
        guard let url = URL(string: b + "/api/stream/\(id)") else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "GET"
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.network("取流失败：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if !(200..<300).contains(code) || (obj?["ok"] as? Bool) == false || (obj?["audioPlayable"] as? Bool) == false {
            let detail = (obj?["detail"] as? String) ?? (obj?["error"] as? String) ?? "音频源暂不可用（HTTP \(code)）"
            throw APIError.audioUnavailable(detail)
        }
        guard let info = try? JSONDecoder().decode(StreamInfo.self, from: data),
              !info.resolvedURLPath.isEmpty else {
            throw APIError.audioUnavailable("服务端未返回可用的音频代理地址")
        }
        return info
    }

    func ai(_ base: String, kind: String, prompt: String) async throws -> AIResponse {
        let b = normalizeBase(base)
        guard let url = URL(string: b + "/api/ai") else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 32)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["kind": kind, "prompt": prompt])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let r = try JSONDecoder().decode(AIResponse.self, from: data)
        if code != 200 || !r.ok {
            throw APIError.http(code, r.detail ?? r.error ?? "LLM 不可用")
        }
        return r
    }
}

enum AppDefaults {
    static let defaultBase = "http://152.136.109.23:8765"
}
