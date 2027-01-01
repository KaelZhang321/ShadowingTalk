import Foundation
import AppKit
import AVFoundation
import CryptoKit
import ShadowCore

struct LocalVideoAudioTrackInfo: Identifiable, Equatable, Sendable {
    var id: Int32            // AVAssetTrack.trackID
    var index: Int           // 0-based order
    var languageCode: String // e.g. "en", "zh", "und"
    var title: String
    var channels: Int
    var sampleRate: Int
    var durationSec: Int
    var isDefaultEnabled: Bool
    var isLikelyEnglish: Bool

    var displayLabel: String {
        let ord = "音轨 \(index + 1)"
        let langDesc: String = {
            let low = languageCode.lowercased()
            if low.hasPrefix("en") { return "英语 (\(languageCode))" }
            if low.hasPrefix("zh") || low == "chi" || low == "zho" || low == "cmn" { return "中文 (\(languageCode))" }
            if low == "yue" { return "粤语 (\(languageCode))" }
            if low == "ja" || low == "jpn" { return "日语 (\(languageCode))" }
            if low == "ko" || low == "kor" { return "韩语 (\(languageCode))" }
            if low.isEmpty || low == "und" { return "未标语言" }
            return languageCode
        }()
        var parts: [String] = [ord]
        if !title.isEmpty {
            parts.append(title)
        } else {
            parts.append(langDesc)
        }
        if channels > 0 {
            parts.append("\(channels)ch")
        }
        return parts.joined(separator: " · ")
    }
}

struct LocalVideoInspection {
    var sourceURL: URL
    var fileName: String
    var suggestedTitle: String
    var fileExtension: String
    var fileSizeBytes: Int64
    var durationSec: Int
    var width: Int
    var height: Int
    var codec: String
    var mediaHash: String
    var videoMd5: String
    var thumbnail: NSImage?
    var autoDetectedSubtitleURL: URL?
    var audioTracks: [LocalVideoAudioTrackInfo] = []
    var recommendedAudioTrackID: Int32? = nil
}

struct StagedLocalVideo {
    var vid: String
    var videoPath: String
    var audioPath: String
    var analysisWavPath: String = ""
    var coverPath: String
    var fileSizeBytes: Int64
    var audioTrackID: Int32 = 0
}

struct VideoMigrationItem {
    var vid: String
    var title: String
    var oldPath: String
    var newPath: String
    var fileSizeBytes: Int64
}

struct VideoMigrationReport {
    var migrated: [VideoMigrationItem]
    var skipped: [String]
    var failures: [(title: String, reason: String)]
}

enum LocalVideoError: LocalizedError {
    case unsupportedFormat(String)
    case fileNotFound(String)
    case notPlayable(String)
    case missingAudioTrack
    case missingVideoTrack
    case directoryNotWritable(String)
    case insufficientDiskSpace(needed: Int64, available: Int64)
    case copyVerificationFailed(String)
    case audioExportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "暂不支持 .\(ext) 格式。当前支持 MP4 / MOV / M4V 原生格式（含 H.264 与 HEVC），请先转为 MP4 或 MOV 后上传。"
        case .fileNotFound(let p):
            return "找不到视频文件：\(p)"
        case .notPlayable(let name):
            return "视频文件「\(name)」无法被 macOS 原生解码播放（可能已损坏或使用不受支持的视频编码）。"
        case .missingAudioTrack:
            return "该视频不包含音轨，无法进行语音识别与跟读练习。"
        case .missingVideoTrack:
            return "该文件不包含视频画面轨，请改用「导入学习材料」导入纯音频。"
        case .directoryNotWritable(let p):
            return "目标目录不可写入（\(p)），请检查文件夹权限或更换存储目录。"
        case .insufficientDiskSpace(let needed, let available):
            return "磁盘剩余空间不足：需要约 \(LocalVideoPolicy.formatByteSize(needed))，当前仅剩 \(LocalVideoPolicy.formatByteSize(available))。"
        case .copyVerificationFailed(let name):
            return "复制视频文件「\(name)」校验未通过（大小不一致），已自动回滚临时文件。"
        case .audioExportFailed(let msg):
            return "提取视频音轨失败：\(msg)"
        }
    }
}

enum LocalVideoManager {
    static let dirSettingsKey = "shadow.localVideoDir"
    static let autoOpenSettingsKey = "shadow.localVideoAutoOpen"

    static var defaultDirectoryURL: URL {
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return base.appendingPathComponent(LocalVideoPolicy.defaultFolderName, isDirectory: true)
    }

    static var currentDirectoryURL: URL {
        let saved = AppSettings.string(dirSettingsKey).trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.isEmpty { return defaultDirectoryURL }
        return URL(fileURLWithPath: (saved as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var isUsingDefaultDirectory: Bool {
        currentDirectoryURL.standardizedFileURL.path == defaultDirectoryURL.standardizedFileURL.path
    }

    static var autoOpenWhenReady: Bool {
        get { AppSettings.bool(autoOpenSettingsKey, default: true) }
        set { AppSettings.set(newValue, forKey: autoOpenSettingsKey) }
    }

    static func saveDirectoryPath(_ url: URL) {
        let std = url.standardizedFileURL.path
        if std == defaultDirectoryURL.standardizedFileURL.path {
            AppSettings.set("", forKey: dirSettingsKey)
        } else {
            AppSettings.set(std, forKey: dirSettingsKey)
        }
    }

    static func ensureDirectoryWritable(_ dir: URL) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw LocalVideoError.directoryNotWritable(dir.path)
        }
        let probe = dir.appendingPathComponent(".st_write_probe_\(UUID().uuidString)")
        do {
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? fm.removeItem(at: probe)
        } catch {
            throw LocalVideoError.directoryNotWritable(dir.path)
        }
    }

    static func freeDiskSpaceBytes(at dir: URL) -> Int64? {
        var check = dir
        let fm = FileManager.default
        while !fm.fileExists(atPath: check.path) && check.pathComponents.count > 1 {
            check = check.deletingLastPathComponent()
        }
        if let vals = try? check.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = vals.volumeAvailableCapacityForImportantUsage, important > 0 {
                return important
            }
            if let regular = vals.volumeAvailableCapacity, regular > 0 {
                return Int64(regular)
            }
        }
        return nil
    }

    static func folderStats(at dir: URL) -> (count: Int, totalBytes: Int64) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return (0, 0)
        }
        var count = 0
        var total: Int64 = 0
        for u in items where LocalVideoPolicy.isSupportedVideoURL(u) {
            if let vals = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), vals.isRegularFile == true {
                count += 1
                total += Int64(vals.fileSize ?? 0)
            }
        }
        return (count, total)
    }

    static func detectSiblingSubtitle(for videoURL: URL) -> URL? {
        let fm = FileManager.default
        let base = videoURL.deletingPathExtension()
        let candidates = [
            base.appendingPathExtension("srt"),
            base.appendingPathExtension("en.srt"),
            base.appendingPathExtension("vtt"),
            base.appendingPathExtension("en.vtt"),
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    /// 流式计算完整视频文件 MD5（4MB 分块，零内存峰值，用于跨设备/云端同视频匹配）。
    static func computeFileMD5(url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = Insecure.MD5()
        let chunkLen = 4 * 1024 * 1024
        while true {
            try Task.checkCancellation()
            let chunk = try fh.read(upToCount: chunkLen)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 计算快速内容指纹：SHA256(文件大小 + 首 1MB + 尾 1MB)，2GB 文件也能毫秒级完成。
    static func computeMediaHash(url: URL) throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        hasher.update(data: Data("sz:\(fileSize)|".utf8))
        let chunkLen = 1_048_576
        if let head = try fh.read(upToCount: chunkLen) {
            hasher.update(data: head)
        }
        if fileSize > Int64(chunkLen) {
            let tailOffset = UInt64(max(0, fileSize - Int64(chunkLen)))
            try fh.seek(toOffset: tailOffset)
            if let tail = try fh.read(upToCount: chunkLen) {
                hasher.update(data: tail)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func inspectVideo(url: URL) async throws -> LocalVideoInspection {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw LocalVideoError.fileNotFound(url.path)
        }
        let ext = url.pathExtension.lowercased()
        guard LocalVideoPolicy.isSupportedVideoExtension(ext) else {
            throw LocalVideoError.unsupportedFormat(ext.isEmpty ? "未知" : ext)
        }

        let attrs = try fm.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let asset = AVURLAsset(url: url)

        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard playable else {
            throw LocalVideoError.notPlayable(url.lastPathComponent)
        }
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        guard let vTrack = videoTracks.first else {
            throw LocalVideoError.missingVideoTrack
        }
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard !audioTracks.isEmpty else {
            throw LocalVideoError.missingAudioTrack
        }

        let durCM = (try? await asset.load(.duration)) ?? .zero
        let durationSec = max(1, Int(CMTimeGetSeconds(durCM).isFinite ? CMTimeGetSeconds(durCM) : 0))

        let natSize = (try? await vTrack.load(.naturalSize)) ?? .zero
        let transform = (try? await vTrack.load(.preferredTransform)) ?? .identity
        let transformed = natSize.applying(transform)
        let width = max(0, Int(abs(transformed.width).rounded()))
        let height = max(0, Int(abs(transformed.height).rounded()))

        var codecName = "H.264"
        if let descs = try? await vTrack.load(.formatDescriptions), let first = descs.first {
            let subType = CMFormatDescriptionGetMediaSubType(first)
            let fourCC = fourCCString(subType)
            switch fourCC.lowercased() {
            case "avc1", "avc3": codecName = "H.264"
            case "hvc1", "hev1": codecName = "HEVC"
            case "apcn", "apch", "apcs", "apco": codecName = "ProRes"
            default: codecName = fourCC.isEmpty ? "Native" : fourCC
            }
        }

        let thumb = generateThumbnailImage(asset: asset, durationSec: durationSec)
        let (hash, md5) = try await Task.detached(priority: .userInitiated) {
            let h = try computeMediaHash(url: url)
            let m = try computeFileMD5(url: url)
            return (h, m)
        }.value
        let siblingSub = detectSiblingSubtitle(for: url)

        let audioTrackInfos = await inspectAudioTracks(asset: asset, loadedTracks: audioTracks)
        let recommendedTrackID = audioTrackInfos.first(where: \.isLikelyEnglish)?.id
            ?? audioTrackInfos.first(where: \.isDefaultEnabled)?.id
            ?? audioTrackInfos.first?.id

        return LocalVideoInspection(
            sourceURL: url,
            fileName: url.lastPathComponent,
            suggestedTitle: url.deletingPathExtension().lastPathComponent,
            fileExtension: ext,
            fileSizeBytes: fileSize,
            durationSec: durationSec,
            width: width,
            height: height,
            codec: codecName,
            mediaHash: hash,
            videoMd5: md5,
            thumbnail: thumb,
            autoDetectedSubtitleURL: siblingSub,
            audioTracks: audioTrackInfos,
            recommendedAudioTrackID: recommendedTrackID
        )
    }

    /// 检查本地视频内的全部音轨（用于多语种视频如国/粤/英三语，避免混音或误用中文轨）。
    static func inspectAudioTracks(url: URL) async -> [LocalVideoAudioTrackInfo] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        return await inspectAudioTracks(asset: asset, loadedTracks: tracks)
    }

    private static func inspectAudioTracks(asset: AVURLAsset, loadedTracks: [AVAssetTrack]) async -> [LocalVideoAudioTrackInfo] {
        var out: [LocalVideoAudioTrackInfo] = []
        out.reserveCapacity(loadedTracks.count)
        for (idx, t) in loadedTracks.enumerated() {
            let extLang = try? await t.load(.extendedLanguageTag)
            let codeLang = try? await t.load(.languageCode)
            let lang = (extLang ?? codeLang ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let enabled = (try? await t.load(.isEnabled)) ?? (idx == 0)
            let tr = (try? await t.load(.timeRange)) ?? .zero
            let durSec = max(0, Int(CMTimeGetSeconds(tr.duration).isFinite ? CMTimeGetSeconds(tr.duration).rounded() : 0))

            var title = ""
            if let meta = try? await t.load(.metadata) {
                for m in meta {
                    let keyStr = (m.identifier?.rawValue ?? "").lowercased()
                    if keyStr.contains("name") || keyStr.contains("title") || m.commonKey == .commonKeyTitle {
                        if let v = try? await m.load(.stringValue), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            title = v.trimmingCharacters(in: .whitespacesAndNewlines)
                            break
                        }
                    }
                }
            }

            var ch = 0
            var sr = 0
            if let descs = try? await t.load(.formatDescriptions), let d = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee {
                ch = Int(asbd.mChannelsPerFrame)
                sr = Int(asbd.mSampleRate.rounded())
            }

            let lowLang = lang.lowercased()
            let lowTitle = title.lowercased()
            let likelyEn = lowLang.hasPrefix("en")
                || lowLang == "eng"
                || lowTitle.contains("english")
                || lowTitle.contains("英语")
                || lowTitle.contains("英文")
                || lowTitle == "eng"

            out.append(LocalVideoAudioTrackInfo(
                id: t.trackID,
                index: idx,
                languageCode: lang,
                title: title,
                channels: ch,
                sampleRate: sr,
                durationSec: durSec,
                isDefaultEnabled: enabled,
                isLikelyEnglish: likelyEn
            ))
        }
        return out
    }

    /// 严格解析单条音轨（严禁将多语种视频的全部音轨混入同一个 `AVAssetReaderAudioMixOutput`！）。
    /// 优先级：显式指定 `preferredTrackID` → 标注为英语的音轨 → 默认启用的音轨 → 第 1 条音轨。
    static func resolveSingleAudioTrack(from asset: AVURLAsset, preferredTrackID: Int32? = nil) async throws -> AVAssetTrack {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw LocalVideoError.missingAudioTrack
        }
        if tracks.count == 1 {
            return tracks[0]
        }
        if let wanted = preferredTrackID, wanted > 0, let hit = tracks.first(where: { $0.trackID == wanted }) {
            return hit
        }
        let infos = await inspectAudioTracks(asset: asset, loadedTracks: tracks)
        if let en = infos.first(where: \.isLikelyEnglish), let hit = tracks.first(where: { $0.trackID == en.id }) {
            return hit
        }
        if let def = infos.first(where: \.isDefaultEnabled), let hit = tracks.first(where: { $0.trackID == def.id }) {
            return hit
        }
        return tracks[0]
    }

    /// 导出指定单条音轨的 8 秒试听 WAV（自动定位到有人声能量的片段，避开片头静音/片厂 Logo），用于多音轨听辨英语原声。
    static func exportTrackPreviewWAV(from videoURL: URL, trackID: Int32, durationSec: Double = 8.0) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        let track = try await resolveSingleAudioTrack(from: asset, preferredTrackID: trackID)
        let totalDur = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)
        let safeTotal = totalDur.isFinite ? max(1.0, totalDur) : 30.0
        let clipDur = min(durationSec, max(1.0, safeTotal))

        let outDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_track_preview", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let outURL = outDir.appendingPathComponent("preview_t\(track.trackID)_\(UUID().uuidString.prefix(6)).wav")

        try await Task.detached(priority: .userInitiated) {
            func decodeWindow(startSec: Double, durSec: Double) throws -> (Data, Double) {
                let reader = try AVAssetReader(asset: asset)
                reader.timeRange = CMTimeRange(
                    start: CMTime(seconds: max(0, startSec), preferredTimescale: 600),
                    duration: CMTime(seconds: max(0.5, durSec), preferredTimescale: 600)
                )
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                    AVNumberOfChannelsKey: 1,
                    AVSampleRateKey: 16_000,
                ]
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
                output.alwaysCopiesSampleData = false
                guard reader.canAdd(output) else {
                    throw LocalVideoError.audioExportFailed("无法创建音轨试听解码器")
                }
                reader.add(output)
                guard reader.startReading() else {
                    throw LocalVideoError.audioExportFailed(reader.error?.localizedDescription ?? "试听解码启动失败")
                }
                var pcm = Data()
                var sumSq = 0.0
                var count = 0
                while let sb = output.copyNextSampleBuffer() {
                    if let block = CMSampleBufferGetDataBuffer(sb) {
                        let len = CMBlockBufferGetDataLength(block)
                        if len > 0 {
                            var bytes = [UInt8](repeating: 0, count: len)
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: &bytes)
                            pcm.append(contentsOf: bytes)
                            bytes.withUnsafeBytes { raw in
                                let i16 = raw.bindMemory(to: Int16.self)
                                for v in i16 {
                                    let f = Double(v) / 32768.0
                                    sumSq += f * f
                                }
                                count += i16.count
                            }
                        }
                    }
                }
                let rms = count > 0 ? sqrt(sumSq / Double(count)) : 0.0
                return (pcm, rms)
            }

            // 在片头后若干候选点快速探测（每点 1.5s），优先挑出有人声能量的位置，避开片头纯静音或厂标
            let maxStart = max(0.0, safeTotal - clipDur)
            let probeOffsets: [Double] = safeTotal > 180
                ? [140.0, 195.0, 90.0, 260.0, 45.0, 15.0].map { min(maxStart, $0) }
                : [min(maxStart, safeTotal * 0.15), min(maxStart, safeTotal * 0.35), 0.0]

            var chosenStart = probeOffsets.first ?? 0.0
            var bestRms = -1.0
            for candidate in probeOffsets {
                if let (_, rms) = try? decodeWindow(startSec: candidate, durSec: min(1.5, clipDur)) {
                    if rms > bestRms {
                        bestRms = rms
                        chosenStart = candidate
                    }
                    if rms >= 0.025 {
                        chosenStart = candidate
                        break
                    }
                }
            }

            let (pcm, _) = try decodeWindow(startSec: chosenStart, durSec: clipDur)
            guard pcm.count >= 32 else {
                throw LocalVideoError.audioExportFailed("该音轨未解出有效声音采样")
            }
            try NativeDrillExporter.writeMono16BitWAV(pcm: pcm, sampleRate: 16_000, to: outURL)
        }.value

        return outURL
    }

    private static func fourCCString(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    private static func generateThumbnailImage(asset: AVURLAsset, durationSec: Int) -> NSImage? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 540)
        // 优先取约 10% 处（3~15 秒），避开片头纯黑帧
        let seekSec = min(15.0, max(1.0, Double(durationSec) * 0.1))
        let candidates = [seekSec, 0.5, 0.0]
        for s in candidates {
            let t = CMTime(seconds: s, preferredTimescale: 600)
            if let cg = try? gen.copyCGImage(at: t, actualTime: nil) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        return nil
    }

    private static func writeJPEG(image: NSImage, to url: URL) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.84]) else {
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 4MB 分块流式复制文件：先写 `.part`，校验大小后原子改名，彻底避免大文件内存峰值。
    static func streamCopyFile(from src: URL, to dst: URL, tempSuffix: String = ".part",
                               onProgress: (@Sendable (Int64, Int64) -> Void)? = nil) throws {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: src.path)
        let total = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)

        let tmp = dst.deletingLastPathComponent()
            .appendingPathComponent(".\(dst.lastPathComponent).\(UUID().uuidString.prefix(8))\(tempSuffix)")
        fm.createFile(atPath: tmp.path, contents: nil)
        do {
            let reader = try FileHandle(forReadingFrom: src)
            let writer = try FileHandle(forWritingTo: tmp)
            defer {
                try? reader.close()
                try? writer.close()
            }
            var copied: Int64 = 0
            let chunkSize = 4 * 1024 * 1024
            while true {
                try Task.checkCancellation()
                let data = try reader.read(upToCount: chunkSize)
                guard let data, !data.isEmpty else { break }
                try writer.write(contentsOf: data)
                copied += Int64(data.count)
                onProgress?(copied, total)
            }
            try writer.synchronize()
            let tmpAttrs = try fm.attributesOfItem(atPath: tmp.path)
            let written = (tmpAttrs[.size] as? NSNumber)?.int64Value ?? 0
            guard written == total else {
                throw LocalVideoError.copyVerificationFailed(src.lastPathComponent)
            }
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.moveItem(at: tmp, to: dst)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    /// 阶段 1：流式复制进 `ShadowingTalkVideo` + 截取封面帧 + 导出指定单音轨 `.m4a` 主时钟音轨（本地识别时同步直解同一单音轨 16k PCM 分析轨）。
    static func stageVideoForImport(inspection: LocalVideoInspection, vid: String, title: String,
                                    destinationDir: URL,
                                    selectedAudioTrackID: Int32? = nil,
                                    skipAnalysisWav: Bool = false,
                                    onProgress: @escaping @Sendable (Double, String) -> Void) async throws -> StagedLocalVideo {
        try ensureDirectoryWritable(destinationDir)
        let needed = LocalVideoPolicy.requiredFreeBytes(forTotalFileBytes: inspection.fileSizeBytes, includeAudioMargin: true)
        if let avail = freeDiskSpaceBytes(at: destinationDir), avail < needed {
            throw LocalVideoError.insufficientDiskSpace(needed: needed, available: avail)
        }

        let targetName = LocalVideoPolicy.safeFileName(title: title, videoId: vid, fileExtension: inspection.fileExtension)
        let targetVideoURL = destinationDir.appendingPathComponent(targetName)

        // 1) 流式复制原视频到托管目录（若源已在目标目录且同名，直接生成不冲突副本，保留原文件）
        onProgress(0.03, "正在复制视频到 \(destinationDir.lastPathComponent)…")
        try await Task.detached(priority: .userInitiated) {
            try streamCopyFile(from: inspection.sourceURL, to: targetVideoURL) { copied, total in
                let frac = total > 0 ? Double(copied) / Double(total) : 1.0
                let msg = "正在复制视频（\(LocalVideoPolicy.formatByteSize(copied)) / \(LocalVideoPolicy.formatByteSize(total))）…"
                onProgress(0.03 + 0.14 * frac, msg)
            }
        }.value

        // 2) 截取封面帧到临时目录（后续由本机引擎归档到 covers/<vid>.jpg）
        let stagingDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_video_stage_\(vid)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        var coverPath = ""
        onProgress(0.18, "正在截取视频封面帧…")
        let coverURL = stagingDir.appendingPathComponent("\(vid).jpg")
        let asset = AVURLAsset(url: targetVideoURL)
        let thumbImg = inspection.thumbnail ?? generateThumbnailImage(asset: asset, durationSec: inspection.durationSec)
        if let thumbImg, writeJPEG(image: thumbImg, to: coverURL) {
            coverPath = coverURL.path
        }

        // 解析最终单一音轨（绝不混音多语种音轨）
        let chosenTrack = try await resolveSingleAudioTrack(
            from: asset,
            preferredTrackID: selectedAudioTrackID ?? inspection.recommendedAudioTrackID
        )
        let resolvedTrackID = chosenTrack.trackID

        // 3) 提取标准 .m4a 主时钟播放轨（与分析轨严格使用同一条单音轨，彻底消除多语种错位与混音）
        onProgress(0.20, skipAnalysisWav ? "正在提取选定单音轨（.m4a）…" : "正在提取选定单音轨（.m4a）与 16 kHz 无损分析轨…")
        let audioURL = stagingDir.appendingPathComponent("\(vid).m4a")
        try await extractAudioM4A(from: targetVideoURL, to: audioURL, audioTrackID: resolvedTrackID)
        var analysisPath = ""
        if !skipAnalysisWav {
            let analysisWavURL = stagingDir.appendingPathComponent("\(vid)_analysis_16k.wav")
            do {
                try await extractAnalysisWAV16k(from: targetVideoURL, to: analysisWavURL, audioTrackID: resolvedTrackID)
                analysisPath = analysisWavURL.path
            } catch {
                NSLog("[LocalVideo] 直解 16k PCM 分析轨失败，将由 ASR 直接从源视频解码: %@", error.localizedDescription)
            }
        }
        onProgress(0.25, skipAnalysisWav ? "视频入库与音轨提取完成，准备拉取云端课程…" : "视频入库与音轨提取完成，正在生成字幕与学习内容…")

        return StagedLocalVideo(
            vid: vid,
            videoPath: targetVideoURL.path,
            audioPath: audioURL.path,
            analysisWavPath: analysisPath,
            coverPath: coverPath,
            fileSizeBytes: inspection.fileSizeBytes,
            audioTrackID: resolvedTrackID
        )
    }

    /// 直接从源视频的**单一目标音轨**解码无压缩 16 kHz 单声道 `pcm_s16le` WAV 供 VAD / ASR / 波谷精修共享同一无损时间域。
    /// 严禁把多音轨视频的所有音轨混音后送入 ASR（否则国语/粤语/英语叠加会导致字幕全部错乱）。
    static func extractAnalysisWAV16k(from sourceURL: URL, to destURL: URL, audioTrackID: Int32? = nil) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destURL.path) { try? fm.removeItem(at: destURL) }

        let asset = AVURLAsset(url: sourceURL)
        let allTracks = try await asset.loadTracks(withMediaType: .audio)
        if !allTracks.isEmpty {
            let track = try await resolveSingleAudioTrack(from: asset, preferredTrackID: audioTrackID)
            do {
                try await Task.detached(priority: .userInitiated) {
                    let reader = try AVAssetReader(asset: asset)
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false,
                        AVLinearPCMIsBigEndianKey: false,
                        AVLinearPCMIsNonInterleaved: false,
                        AVNumberOfChannelsKey: 1,
                        AVSampleRateKey: 16_000,
                    ]
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
                    output.alwaysCopiesSampleData = false
                    guard reader.canAdd(output) else {
                        throw LocalVideoError.audioExportFailed("无法创建 16 kHz 单音轨 PCM 解码输出")
                    }
                    reader.add(output)
                    guard reader.startReading() else {
                        throw LocalVideoError.audioExportFailed(reader.error?.localizedDescription ?? "AVAssetReader 启动失败")
                    }
                    var pcmData = Data()
                    while let sb = output.copyNextSampleBuffer() {
                        if let block = CMSampleBufferGetDataBuffer(sb) {
                            let len = CMBlockBufferGetDataLength(block)
                            if len > 0 {
                                var bytes = [UInt8](repeating: 0, count: len)
                                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: &bytes)
                                pcmData.append(contentsOf: bytes)
                            }
                        }
                    }
                    guard reader.status != .failed, pcmData.count >= 32 else {
                        throw LocalVideoError.audioExportFailed(reader.error?.localizedDescription ?? "未解出有效 PCM 采样")
                    }
                    try NativeDrillExporter.writeMono16BitWAV(pcm: pcmData, sampleRate: 16_000, to: destURL)
                }.value
                if fm.fileExists(atPath: destURL.path) { return }
            } catch {
                NSLog("[LocalVideo] AVAssetReader 单音轨 16k WAV 解码失败: %@", error.localizedDescription)
                if allTracks.count > 1 {
                    throw error
                }
            }
        }

        try await Task.detached(priority: .userInitiated) {
            try NativeDrillExporter.runAfconvert(args: ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", sourceURL.path, destURL.path])
        }.value
    }

    /// 提取指定单一音轨到 `.m4a` 主时钟播放文件（使用 `AVMutableComposition` 隔离单条音轨，支持导出非默认禁用音轨如多语种 MP4 中的英语原声轨）。
    static func extractAudioM4A(from videoURL: URL, to destURL: URL, audioTrackID: Int32? = nil) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destURL.path) { try? fm.removeItem(at: destURL) }

        let asset = AVURLAsset(url: videoURL)
        let allTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let chosenTrack: AVAssetTrack? = allTracks.isEmpty ? nil : (try? await resolveSingleAudioTrack(from: asset, preferredTrackID: audioTrackID))

        // 多音轨或指定了具体音轨时，用 AVMutableComposition 仅插入该单条音轨再导出，确保即使原轨 isEnabled==false 也能准确导出
        var exportAsset: AVAsset = asset
        if let track = chosenTrack, (allTracks.count > 1 || (audioTrackID ?? 0) > 0) {
            let comp = AVMutableComposition()
            if let mt = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let loadedTr = try? await track.load(.timeRange)
                let fallbackDur = (try? await asset.load(.duration)) ?? .zero
                let tr = loadedTr ?? CMTimeRange(start: .zero, duration: fallbackDur)
                if tr.duration.isValid && CMTimeGetSeconds(tr.duration) > 0 {
                    try mt.insertTimeRange(tr, of: track, at: tr.start.isValid && CMTimeGetSeconds(tr.start) > 0 ? tr.start : .zero)
                    exportAsset = comp
                }
            }
        }

        if let exporter = AVAssetExportSession(asset: exportAsset, presetName: AVAssetExportPresetAppleM4A) {
            exporter.outputURL = destURL
            exporter.outputFileType = .m4a
            await exporter.export()
            if exporter.status == .completed, fm.fileExists(atPath: destURL.path) {
                return
            }
            NSLog("[LocalVideo] AVAssetExportSession 单音轨 m4a 导出未完成（status=%d, err=%@），切换 PCM→AAC 兜底",
                  exporter.status.rawValue, exporter.error?.localizedDescription ?? "none")
        }

        // 若为多音轨视频，先用单音轨解码成临时 WAV 再转 AAC，绝不直接对原视频运行 afconvert（避免抓错默认中文轨）
        if let track = chosenTrack, allTracks.count > 1 {
            let tmpWav = destURL.deletingLastPathComponent().appendingPathComponent(".tmp_track_\(track.trackID)_\(UUID().uuidString.prefix(6)).wav")
            defer { try? fm.removeItem(at: tmpWav) }
            try await extractAnalysisWAV16k(from: videoURL, to: tmpWav, audioTrackID: track.trackID)
            try await Task.detached(priority: .userInitiated) {
                try NativeDrillExporter.runAfconvert(args: ["-f", "m4af", "-d", "aac", tmpWav.path, destURL.path])
            }.value
            if fm.fileExists(atPath: destURL.path) { return }
        }

        // 单音轨兜底：直接 macOS 原生 afconvert
        try await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            p.arguments = ["-f", "m4af", "-d", "aac", videoURL.path, destURL.path]
            let errPipe = Pipe()
            p.standardError = errPipe
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 || !FileManager.default.fileExists(atPath: destURL.path) {
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw LocalVideoError.audioExportFailed(String(err.prefix(180)))
            }
        }.value
    }

    /// 更改存储目录时安全迁移已有本地视频（原子复制 + 校验大小，由调用方更新元数据后再清理旧副本）。
    static func migrateVideos(courses: [Video], to targetDir: URL,
                              onProgress: @escaping @Sendable (Int, Int, String) -> Void) async throws -> VideoMigrationReport {
        try ensureDirectoryWritable(targetDir)
        let fm = FileManager.default
        let targetStd = targetDir.standardizedFileURL.path

        var candidates: [(Video, URL, Int64)] = []
        var skipped: [String] = []
        var totalBytes: Int64 = 0

        for c in courses where c.isLocalVideo && !c.localVideoPath.isEmpty {
            let src = URL(fileURLWithPath: c.localVideoPath).standardizedFileURL
            guard fm.fileExists(atPath: src.path) else {
                skipped.append(c.title)
                continue
            }
            if src.deletingLastPathComponent().standardizedFileURL.path == targetStd {
                skipped.append(c.title)
                continue
            }
            let sz = ((try? fm.attributesOfItem(atPath: src.path)[.size]) as? NSNumber)?.int64Value ?? c.fileSizeBytes
            totalBytes += sz
            candidates.append((c, src, sz))
        }

        if !candidates.isEmpty {
            let needed = LocalVideoPolicy.requiredFreeBytes(forTotalFileBytes: totalBytes, includeAudioMargin: false)
            if let avail = freeDiskSpaceBytes(at: targetDir), avail < needed {
                throw LocalVideoError.insufficientDiskSpace(needed: needed, available: avail)
            }
        }

        var migrated: [VideoMigrationItem] = []
        var failures: [(title: String, reason: String)] = []
        let totalCount = candidates.count

        for (idx, (course, src, sz)) in candidates.enumerated() {
            onProgress(idx + 1, totalCount, "正在迁移 \(idx + 1)/\(totalCount)：\(course.title)")
            var dst = targetDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) {
                let unique = LocalVideoPolicy.safeFileName(title: course.title, videoId: course.id, fileExtension: src.pathExtension)
                dst = targetDir.appendingPathComponent(unique)
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try streamCopyFile(from: src, to: dst, tempSuffix: ".migrating")
                }.value
                migrated.append(VideoMigrationItem(
                    vid: course.id,
                    title: course.title,
                    oldPath: src.path,
                    newPath: dst.path,
                    fileSizeBytes: sz
                ))
            } catch {
                failures.append((course.title, error.localizedDescription))
            }
        }
        return VideoMigrationReport(migrated: migrated, skipped: skipped, failures: failures)
    }
}

/// 多音轨试听播放器：导出指定单条音轨的 8 秒人声片段并播放，帮助用户快速听辨国语 / 粤语 / 英语原声轨。
@MainActor
final class LocalVideoTrackPreviewPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingTrackID: Int32? = nil
    @Published var loadingTrackID: Int32? = nil
    @Published var errorMessage: String = ""

    private var player: AVAudioPlayer? = nil
    private var currentTask: Task<Void, Never>? = nil
    private var tempURL: URL? = nil

    func togglePreview(videoURL: URL, trackID: Int32) {
        if playingTrackID == trackID || loadingTrackID == trackID {
            stop()
            return
        }
        stop()
        errorMessage = ""
        loadingTrackID = trackID
        currentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let wavURL = try await LocalVideoManager.exportTrackPreviewWAV(from: videoURL, trackID: trackID, durationSec: 8.0)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: wavURL)
                    return
                }
                let p = try AVAudioPlayer(contentsOf: wavURL)
                p.delegate = self
                p.prepareToPlay()
                self.tempURL = wavURL
                self.player = p
                self.loadingTrackID = nil
                self.playingTrackID = trackID
                p.play()
            } catch is CancellationError {
                self.loadingTrackID = nil
            } catch {
                self.loadingTrackID = nil
                self.playingTrackID = nil
                self.errorMessage = "试听失败：\(error.localizedDescription)"
            }
        }
    }

    func stop() {
        currentTask?.cancel()
        currentTask = nil
        player?.stop()
        player = nil
        loadingTrackID = nil
        playingTrackID = nil
        if let u = tempURL {
            try? FileManager.default.removeItem(at: u)
            tempURL = nil
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.stop()
        }
    }
}
