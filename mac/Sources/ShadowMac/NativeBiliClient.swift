import Foundation

/// 纯 Swift 原生哔哩哔哩音频/视频/封面解析客户端（替代 Python `app.py` B站代理与 `yt-dlp` B站下载）。
actor NativeBiliClient {
    static let shared = NativeBiliClient()

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    static let referer = "https://www.bilibili.com/"

    struct CachedStream {
        var url: String
        var mime: String
        var expires: Date
    }

    struct BiliVideoInfo {
        var bvid: String
        var cid: Int64
        var title: String
        var owner: String
        var durationSec: Int
        var coverURL: String
    }

    private var audioCache: [String: CachedStream] = [:]
    private var videoCache: [String: CachedStream] = [:]

    private func makeRequest(_ url: URL, timeout: TimeInterval = 20) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.referer, forHTTPHeaderField: "Referer")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        return req
    }

    static func extractBVID(from urlString: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(BV[0-9A-Za-z]{10})"#) else { return nil }
        let ns = urlString as NSString
        if let m = re.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return nil
    }

    func fetchVideoInfo(bvid: String) async throws -> BiliVideoInfo {
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)") else {
            throw APIError.badURL
        }
        let (data, resp) = try await URLSession.shared.data(for: makeRequest(url))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? Int) == 0,
              let info = root["data"] as? [String: Any] else {
            throw APIError.http(code > 0 ? code : 502, "B站视频信息获取失败（\(bvid)）")
        }
        let cid = (info["cid"] as? Int64) ?? Int64((info["cid"] as? Int) ?? 0)
        let title = (info["title"] as? String) ?? bvid
        let owner = ((info["owner"] as? [String: Any])?["name"] as? String) ?? "哔哩哔哩"
        let dur = (info["duration"] as? Int) ?? 0
        var pic = (info["pic"] as? String) ?? ""
        if pic.hasPrefix("http://") { pic = "https://" + pic.dropFirst(7) }
        guard cid > 0 else { throw APIError.http(502, "B站视频缺少 cid") }
        return BiliVideoInfo(bvid: bvid, cid: cid, title: title, owner: owner, durationSec: dur, coverURL: pic)
    }

    func resolveAudioStreamURL(bvid: String, cid: Int64, refresh: Bool = false) async throws -> (url: URL, mime: String) {
        let key = "\(bvid)|\(cid)"
        if !refresh, let hit = audioCache[key], hit.expires.timeIntervalSinceNow > 90, let u = URL(string: hit.url) {
            return (u, hit.mime)
        }
        guard let apiURL = URL(string: "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=16&fnval=16&fourk=0") else {
            throw APIError.badURL
        }
        let (data, _) = try await URLSession.shared.data(for: makeRequest(apiURL, timeout: 15))
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? Int) == 0,
              let d = root["data"] as? [String: Any] else {
            throw APIError.http(502, "B站音频流解析失败（\(bvid)）")
        }
        let dashAudio = ((d["dash"] as? [String: Any])?["audio"] as? [[String: Any]]) ?? []
        var chosen: (String, String)? = nil
        for a in dashAudio {
            let u = (a["baseUrl"] as? String) ?? (a["base_url"] as? String) ?? ""
            let mime = (a["mimeType"] as? String) ?? "audio/mp4"
            if !u.isEmpty && (mime.contains("audio/mp4") || u.contains(".m4s")) {
                chosen = (u, mime); break
            }
        }
        if chosen == nil {
            for a in dashAudio {
                let u = (a["baseUrl"] as? String) ?? (a["base_url"] as? String) ?? ""
                if !u.isEmpty { chosen = (u, (a["mimeType"] as? String) ?? "audio/mp4"); break }
            }
        }
        if chosen == nil {
            for item in (d["durl"] as? [[String: Any]]) ?? [] {
                if let u = item["url"] as? String, !u.isEmpty {
                    chosen = (u, "audio/mp4"); break
                }
            }
        }
        guard let (rawURL, mime) = chosen, let finalURL = URL(string: rawURL) else {
            throw APIError.http(502, "未找到可用的 B站音频流")
        }
        audioCache[key] = CachedStream(url: rawURL, mime: mime, expires: Date().addingTimeInterval(1500))
        return (finalURL, mime)
    }

    func resolveVideoStreamURL(bvid: String, cid: Int64) async throws -> URL {
        let key = "v|\(bvid)|\(cid)"
        if let hit = videoCache[key], hit.expires.timeIntervalSinceNow > 90, let u = URL(string: hit.url) {
            return u
        }
        // 优先请求单文件 MP4（fnval=1），其次 DASH H.264 视频流
        if let apiURL = URL(string: "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=32&fnval=1&platform=html5&high_quality=1"),
           let (data, _) = try? await URLSession.shared.data(for: makeRequest(apiURL, timeout: 15)),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (root["code"] as? Int) == 0,
           let d = root["data"] as? [String: Any],
           let durl = (d["durl"] as? [[String: Any]])?.first,
           let raw = durl["url"] as? String, let u = URL(string: raw) {
            videoCache[key] = CachedStream(url: raw, mime: "video/mp4", expires: Date().addingTimeInterval(1500))
            return u
        }
        guard let dashURL = URL(string: "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=32&fnval=16&fourk=0") else {
            throw APIError.badURL
        }
        let (data, _) = try await URLSession.shared.data(for: makeRequest(dashURL, timeout: 15))
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? Int) == 0,
              let d = root["data"] as? [String: Any],
              let videos = ((d["dash"] as? [String: Any])?["video"] as? [[String: Any]]) else {
            throw APIError.http(502, "B站视频流解析失败")
        }
        // 优先 H.264 (codecid == 7 / avc1) 且 ≤480p
        let avc = videos.filter { ($0["codecid"] as? Int) == 7 || (($0["codecs"] as? String) ?? "").hasPrefix("avc") }
        let pool = avc.isEmpty ? videos : avc
        let sorted = pool.sorted { (($0["height"] as? Int) ?? 1080) < (($1["height"] as? Int) ?? 1080) }
        for item in sorted {
            if let raw = (item["baseUrl"] as? String) ?? (item["base_url"] as? String), let u = URL(string: raw) {
                videoCache[key] = CachedStream(url: raw, mime: "video/mp4", expires: Date().addingTimeInterval(1500))
                return u
            }
        }
        throw APIError.http(502, "未找到可用的 B站 H.264 视频流")
    }

    func downloadStream(from url: URL, to destURL: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (tmpURL, resp) = try await URLSession.shared.download(for: makeRequest(url, timeout: 300))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            try? fm.removeItem(at: tmpURL)
            throw APIError.http(code, "B站媒体下载失败（HTTP \(code)）")
        }
        if fm.fileExists(atPath: destURL.path) { try? fm.removeItem(at: destURL) }
        try fm.moveItem(at: tmpURL, to: destURL)
    }

    func downloadAudioToLocal(bvid: String, cid: Int64, destURL: URL) async throws {
        let (streamURL, _) = try await resolveAudioStreamURL(bvid: bvid, cid: cid)
        do {
            try await downloadStream(from: streamURL, to: destURL)
        } catch {
            let (freshURL, _) = try await resolveAudioStreamURL(bvid: bvid, cid: cid, refresh: true)
            try await downloadStream(from: freshURL, to: destURL)
        }
    }

    func downloadCover(from urlString: String, to destURL: URL) async {
        guard let u = URL(string: urlString), !urlString.isEmpty else { return }
        try? await downloadStream(from: u, to: destURL)
    }
}
