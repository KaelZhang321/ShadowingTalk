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
        if LocalEngine.isNativeMode(base) {
            return await NativeCorpusStore.shared.searchExamples(query: query, scope: scope, limit: limit)
        }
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

    // MARK: - 本地视频上传与一站式学习内容生成

    func importLocalVideoJob(_ base: String, payload: [String: Any]) async throws -> String {
        let (code, obj) = try await extraPost(base, path: "/api/local/import_video", body: payload, timeout: 60)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? "本地视频导入任务创建失败")
    }

    func fetchEnrichmentStatuses(_ base: String, videoId: String? = nil) async throws -> [String: EnrichmentStatus] {
        if LocalEngine.isNativeMode(base) {
            return await NativeLocalVideoService.shared.statuses(videoId: videoId)
        }
        var path = "/api/local/enrichment/status"
        if let vid = videoId, !vid.isEmpty,
           let enc = vid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "?id=\(enc)"
        }
        let (code, data) = try await extraGet(base, pathAndQuery: path, timeout: 15)
        guard code == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let itemsObj = obj["items"] as? [String: Any] else {
            return [:]
        }
        let itemsData = try JSONSerialization.data(withJSONObject: itemsObj)
        return (try? JSONDecoder().decode([String: EnrichmentStatus].self, from: itemsData)) ?? [:]
    }

    func controlEnrichment(_ base: String, videoId: String, action: String, sectionN: Int = 0,
                           startSection: Int = 0, endSection: Int = 0) async throws -> EnrichmentStatus {
        if LocalEngine.isNativeMode(base) {
            return try await NativeLocalVideoService.shared.control(
                vid: videoId, action: action, sectionN: sectionN,
                startSection: startSection, endSection: endSection
            )
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/enrichment/control",
                                             body: [
                                                "videoId": videoId, "action": action,
                                                "sectionN": sectionN,
                                                "startSection": startSection, "endSection": endSection
                                             ],
                                             timeout: 20)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "补齐任务控制失败")
        }
        if let stObj = obj["status"],
           let stData = try? JSONSerialization.data(withJSONObject: stObj),
           let st = try? JSONDecoder().decode(EnrichmentStatus.self, from: stData) {
            return st
        }
        return EnrichmentStatus()
    }

    func syncLocalVideoDir(_ base: String, videoDir: String) async throws {
        if LocalEngine.isNativeMode(base) {
            await NativeCorpusStore.shared.saveKnownVideoDir(videoDir)
            return
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/video_config",
                                             body: ["videoDir": videoDir], timeout: 15)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "同步本地视频目录配置失败")
        }
    }

    func renameCustomCourse(_ base: String, videoId: String, title: String) async throws -> Video {
        if LocalEngine.isNativeMode(base) {
            return try await NativeCorpusStore.shared.renameCustomCourse(vid: videoId, newTitle: title)
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/course/rename",
                                              body: ["videoId": videoId, "title": title], timeout: 20)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "修改课程名称失败")
        }
        return try await video(base, videoId, useDiskCache: false)
    }

    func updateLocalVideoPath(_ base: String, videoId: String, videoPath: String) async throws {
        if LocalEngine.isNativeMode(base) {
            try await NativeCorpusStore.shared.updateLocalVideoPath(vid: videoId, newPath: videoPath)
            return
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/video_path",
                                             body: ["videoId": videoId, "videoPath": videoPath], timeout: 20)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "更新视频文件路径失败")
        }
    }

    func deleteLocalCourse(_ base: String, videoId: String, deleteVideoFile: Bool) async throws -> Bool {
        if LocalEngine.isNativeMode(base) {
            await NativeLocalVideoService.shared.cancelForDeletion(vid: videoId)
            return try await NativeCorpusStore.shared.deleteLocalCourse(vid: videoId, deleteVideoFile: deleteVideoFile)
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/course/delete",
                                             body: ["videoId": videoId, "deleteVideoFile": deleteVideoFile],
                                             timeout: 25)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "删除本地课程失败")
        }
        return (obj["deletedVideoFile"] as? Bool) ?? false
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
        if LocalEngine.isNativeMode(base) {
            guard let audioURL = await NativeCorpusStore.shared.localMediaFile(for: vid) else {
                throw APIError.http(400, "课程本地音频尚未缓存，请先播放或缓存该课程音频后再导出")
            }
            let drillItems: [NativeDrillExporter.DrillItem] = items.map { it in
                NativeDrillExporter.DrillItem(
                    startMs: (it["startMs"] as? Int) ?? 0,
                    endMs: (it["endMs"] as? Int) ?? 0,
                    text: (it["text"] as? String) ?? "",
                    zh: (it["zh"] as? String) ?? ""
                )
            }
            let outDir = await NativeCorpusStore.shared.exportsDir
            return try await NativeDrillExporter.export(
                sourceAudioURL: audioURL, items: drillItems, outDir: outDir,
                gapRatio: gapRatio, minGapMs: minGapMs
            )
        }
        let (code, obj) = try await extraPost(base, path: "/api/local/export_drill",
                                             body: ["vid": vid, "items": items, "gapRatio": gapRatio, "minGapMs": minGapMs],
                                             timeout: 180)
        guard code == 200, let m4a = obj["m4aPath"] as? String, let srt = obj["srtPath"] as? String else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "练习音频导出失败")
        }
        return (m4a, srt)
    }
}
