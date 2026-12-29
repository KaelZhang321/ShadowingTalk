import Foundation
import ShadowCore

struct ExampleSearchHit: Codable, Equatable, Identifiable {
    var vid: String
    var courseTitle: String
    var sectionN: Int
    var startMs: Int
    var endMs: Int
    var text: String
    var zh: String
    var level: String
    var durationSec: Int
    var custom: Bool
    var id: String { "\(vid)-\(startMs)-\(endMs)" }
}

extension APIClient {
    private func extraSession(for url: URL) -> URLSession {
        let host = url.host?.lowercased() ?? ""
        if host == "127.0.0.1" || host == "localhost" {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.connectionProxyDictionary = [:]
            return URLSession(configuration: cfg)
        }
        return URLSession.shared
    }

    private func extraPost(_ base: String, path: String, body: [String: Any], timeout: TimeInterval = 60) async throws -> (Int, [String: Any]) {
        guard let url = URL(string: normalizeBase(base) + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await extraSession(for: url).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, obj)
    }

    private func extraGet(_ base: String, pathAndQuery: String, timeout: TimeInterval = 30) async throws -> (Int, Data) {
        guard let url = URL(string: normalizeBase(base) + pathAndQuery) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await extraSession(for: url).data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    // MARK: - 全库例句搜索

    func searchExamples(_ base: String, query: String, scope: String = "all", limit: Int = 80) async throws -> (total: Int, items: [ExampleSearchHit]) {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return (0, []) }
        let (code, data) = try await extraGet(base, pathAndQuery: "/api/search?q=\(q)&scope=\(scope)&limit=\(limit)", timeout: 25)
        guard code == 200 else { throw APIError.http(code, "搜索请求失败（HTTP \(code)）") }
        let obj = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let itemsData = try JSONSerialization.data(withJSONObject: obj["items"] as? [Any] ?? [])
        let items = (try? JSONDecoder().decode([ExampleSearchHit].self, from: itemsData)) ?? []
        return (obj["total"] as? Int ?? items.count, items)
    }

    // MARK: - 材料导入（TXT/MD/EPUB/SRT/VTT/本地音视频）

    func importMaterialJob(_ base: String, payload: [String: Any]) async throws -> String {
        let (code, obj) = try await extraPost(base, path: "/api/local/import_material", body: payload, timeout: 90)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? "材料导入任务创建失败")
    }

    // MARK: - 跨端 SRS 同步（Mac ↔ 服务端 ↔ TV）

    func srsFetch(_ base: String) async throws -> [SrsCard] {
        let (code, data) = try await extraGet(base, pathAndQuery: "/api/srs", timeout: 30)
        guard code == 200 else { throw APIError.http(code, "SRS 拉取失败（HTTP \(code)）") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawItems = obj["items"] as? [Any] else { return [] }
        let d = try JSONSerialization.data(withJSONObject: rawItems)
        return (try? JSONDecoder().decode([SrsCard].self, from: d)) ?? []
    }

    func srsMerge(_ base: String, cards: [SrsCard], removeIds: [String] = []) async throws -> [SrsCard] {
        let enc = JSONEncoder()
        let cardsData = try enc.encode(cards)
        let rawCards = (try JSONSerialization.jsonObject(with: cardsData)) as? [Any] ?? []
        let (code, obj) = try await extraPost(base, path: "/api/srs",
                                             body: ["items": rawCards, "removeIds": removeIds], timeout: 40)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "SRS 同步失败（HTTP \(code)）")
        }
        let rawItems = (obj["items"] as? [Any]) ?? []
        let d = try JSONSerialization.data(withJSONObject: rawItems)
        return (try? JSONDecoder().decode([SrsCard].self, from: d)) ?? []
    }

    // MARK: - 跟读留白练习包导出

    func exportDrill(_ base: String, vid: String, items: [[String: Any]], gapRatio: Double = 1.3, minGapMs: Int = 1600) async throws -> (m4a: String, srt: String) {
        let (code, obj) = try await extraPost(base, path: "/api/local/export_drill",
                                             body: ["vid": vid, "items": items, "gapRatio": gapRatio, "minGapMs": minGapMs],
                                             timeout: 180)
        guard code == 200, let m4a = obj["m4aPath"] as? String, let srt = obj["srtPath"] as? String else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "练习音频导出失败")
        }
        return (m4a, srt)
    }
}
