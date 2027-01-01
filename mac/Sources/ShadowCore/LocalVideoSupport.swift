import Foundation

/// 本地视频上传与存储目录管理的纯逻辑规则（跨平台可单测，不依赖 AppKit / AVFoundation）。
public enum LocalVideoPolicy {
    public static let defaultFolderName = "ShadowingTalkVideo"
    public static let supportedExtensions: Set<String> = ["mp4", "mov", "m4v"]
    public static let subtitleExtensions: Set<String> = ["srt", "vtt"]

    /// 检查扩展名是否属于受支持的原生视频格式（MP4 / MOV / M4V）。
    public static func isSupportedVideoExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }

    public static func isSupportedVideoURL(_ url: URL) -> Bool {
        isSupportedVideoExtension(url.pathExtension)
    }

    public static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "mov": return "video/quicktime"
        default: return "video/mp4"
        }
    }

    /// 生成既可读又不重名冲突的落盘文件名：`<安全标题>_<vid>.<ext>`。
    public static func safeFileName(title: String, videoId: String, fileExtension: String) -> String {
        let ext = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let safeExt = supportedExtensions.contains(ext) ? ext : "mp4"
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        var cleaned = String(trimmed.unicodeScalars.map { scalar -> Character in
            if allowed.contains(scalar) || scalar.value >= 0x4E00 {
                return Character(scalar)
            }
            return "_"
        })
        cleaned = cleaned
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "__+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-."))
        if cleaned.isEmpty { cleaned = "video" }
        if cleaned.count > 48 {
            cleaned = String(cleaned.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "_-."))
            if cleaned.isEmpty { cleaned = "video" }
        }
        let cleanId = videoId.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let suffix = cleanId.isEmpty ? "local" : cleanId
        return "\(cleaned)_\(suffix).\(safeExt)"
    }

    /// 计算上传入库或迁移所需的安全磁盘余量（拷贝文件 + 派生音轨/临时缓冲，最低保留 200 MB 余量）。
    public static func requiredFreeBytes(forTotalFileBytes bytes: Int64, includeAudioMargin: Bool = true) -> Int64 {
        let clamped = max(0, bytes)
        let audioExtra: Int64 = includeAudioMargin ? Int64(Double(clamped) * 0.2) : 0
        let reserve: Int64 = 200 * 1024 * 1024
        return clamped + audioExtra + reserve
    }

    /// 规范化自定义课程名称：合并多余空白与换行、限制最大长度 120 字；空标题返回 nil。
    public static func sanitizeCourseTitle(_ raw: String, maxLength: Int = 120) -> String? {
        let collapsed = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(max(1, maxLength)))
    }

    /// 在已有课程目录中按内容指纹或完整 MD5 查找重复上传的本地视频。
    public static func findDuplicate(mediaHash: String, videoMd5: String = "", in catalog: [Video]) -> Video? {
        let h = mediaHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let m = videoMd5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !h.isEmpty || !m.isEmpty else { return nil }
        return catalog.first { v in
            guard v.isLocalVideo else { return false }
            if !m.isEmpty && !v.videoMd5.isEmpty && v.videoMd5.lowercased() == m { return true }
            if !h.isEmpty && !v.mediaHash.isEmpty && v.mediaHash.lowercased() == h { return true }
            return false
        }
    }

    public static func formatByteSize(_ bytes: Int64) -> String {
        let b = max(0, bytes)
        let mb = Double(b) / 1_048_576.0
        if mb < 1.0 {
            return String(format: "%.0f KB", Double(b) / 1024.0)
        } else if mb < 1024.0 {
            return String(format: "%.1f MB", mb)
        } else {
            return String(format: "%.2f GB", mb / 1024.0)
        }
    }

    public static func formatDuration(_ sec: Int) -> String {
        let s = max(0, sec)
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%02d:%02d", m, r)
    }

    // MARK: - 分段后台补齐（默认每 20 节一批）

    public static let defaultEnrichmentBatchSize = 20

    public struct EnrichmentSectionBatch: Identifiable, Equatable, Sendable {
        public let startSection: Int
        public let endSection: Int

        public init(startSection: Int, endSection: Int) {
            self.startSection = startSection
            self.endSection = endSection
        }

        public var id: String { "\(startSection)-\(endSection)" }
        public var label: String { "\(startSection)-\(endSection) 节" }
        public var sectionCount: Int { max(0, endSection - startSection + 1) }
    }

    /// 按固定步长（默认 20 节）将整门课拆分为可控的分段区间，如 `1-20`、`21-40`、`41-60`…
    public static func enrichmentBatches(totalSections: Int, batchSize: Int = defaultEnrichmentBatchSize) -> [EnrichmentSectionBatch] {
        guard totalSections > 0 else { return [] }
        let step = max(1, batchSize)
        var out: [EnrichmentSectionBatch] = []
        var cur = 1
        while cur <= totalSections {
            let end = min(totalSections, cur + step - 1)
            out.append(EnrichmentSectionBatch(startSection: cur, endSection: end))
            cur = end + 1
        }
        return out
    }

    /// 长视频首次导入或重建字幕后默认只先补齐首批（如 1-20 节），避免 100+ 节长视频长时间占满大模型；
    /// 若总节数 <= 20，则返回 `(0, 0)` 表示全课一次补齐。
    public static func defaultInitialEnrichmentRange(totalSections: Int, batchSize: Int = defaultEnrichmentBatchSize) -> (start: Int, end: Int) {
        let step = max(1, batchSize)
        guard totalSections > step else { return (0, 0) }
        return (1, step)
    }

    /// 计算某个分段区间 `[startSection, endSection]` 内的中文字幕与 AI 精讲卡完成度（按小节与按句双统计）。
    public static func batchProgress(for sections: [CourseSection], readyLessonStartMs: Set<Int>,
                                     startSection: Int, endSection: Int) -> (sectionsDone: Int, sectionsTotal: Int, sentencesDone: Int, sentencesTotal: Int) {
        let scoped = sections.filter { $0.n >= startSection && $0.n <= endSection }
        var secDone = 0
        var sentDone = 0
        var sentTotal = 0
        for sec in scoped {
            let sents = sec.sentences
            sentTotal += sents.count
            let completedInSec = sents.filter { s in
                !s.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && readyLessonStartMs.contains(s.startMs)
            }.count
            sentDone += completedInSec
            if !sents.isEmpty && completedInSec >= sents.count {
                secDone += 1
            }
        }
        return (secDone, scoped.count, sentDone, sentTotal)
    }
}
