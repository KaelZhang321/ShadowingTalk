import Foundation

/// 课程音频本机磁盘缓存：首次下载后本地 AVPlayer 播放，句子定位毫秒级、循环遍数零网络抖动，支持离线练习。
actor AudioCacheManager {
    static let shared = AudioCacheManager()

    private let dir: URL
    private var inflight: [String: Task<URL, Error>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent("ParrotShadowing/audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func localURLIfCached(_ vid: String) -> URL? {
        let f = dir.appendingPathComponent("\(vid).m4a")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: f.path),
              let size = attrs[.size] as? Int, size > 32_768 else { return nil }
        return f
    }

    private func pruneLRU(keep: Int = 12) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        let sorted = files.filter { $0.pathExtension == "m4a" }.map { u -> (URL, Date) in
            let vals = try? u.resourceValues(forKeys: [.contentModificationDateKey])
            return (u, vals?.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 > $1.1 }
        if sorted.count > keep {
            for (u, _) in sorted.dropFirst(keep) { try? FileManager.default.removeItem(at: u) }
        }
    }

    func cachedOrDownload(vid: String, fullProxyURL: URL,
                          onProgress: @escaping @Sendable (Double, Int64, Int64?) -> Void) async throws -> URL {
        if fullProxyURL.isFileURL && FileManager.default.fileExists(atPath: fullProxyURL.path) {
            onProgress(1.0, 0, 0)
            return fullProxyURL
        }
        if let u = localURLIfCached(vid) {
            onProgress(1.0, 0, 0)
            return u
        }
        if let t = inflight[vid] { return try await t.value }

        let task = Task<URL, Error> {
            let delegate = ProgressDelegate(onProgress: onProgress)
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (tmp, resp) = try await session.download(from: fullProxyURL)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw APIError.http(http.statusCode, "下载课程音频失败")
            }
            let target = self.dir.appendingPathComponent("\(vid).m4a")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: tmp, to: target)
            self.pruneLRU(keep: 12)
            return target
        }
        inflight[vid] = task
        defer { inflight.removeValue(forKey: vid) }
        return try await task.value
    }

    func cacheSizeMB() -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        let sum = files.reduce(0) { acc, u in
            let sz = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return acc + sz
        }
        return Int(sum / (1024 * 1024))
    }

    func clearCache() -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return true }
        for f in files { try? FileManager.default.removeItem(at: f) }
        return true
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate {
        let onProgress: @Sendable (Double, Int64, Int64?) -> Void
        init(onProgress: @escaping @Sendable (Double, Int64, Int64?) -> Void) { self.onProgress = onProgress }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            let frac = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
            onProgress(frac, totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // 文件已在 downloadTask 内移动到目标路径（此处不移动，系统负责清理临时文件）
        }
    }
}
