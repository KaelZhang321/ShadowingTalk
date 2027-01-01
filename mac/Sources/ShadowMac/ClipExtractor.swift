import Foundation
import AVFoundation
import CoreMedia
import ShadowCore

/// 本地物理区间截取器：直接从本机已缓存的音频文件精确解码出指定毫秒区间（参考用 ffmpeg 抽 16k 单声道 WAV；
/// 本实现用系统原生 AVAssetReaderAudioMixOutput 重采样与混音，无需用户安装 ffmpeg，也不受远程流波动影响）。
enum ClipExtractorError: LocalizedError {
    case noAudioTrack
    case invalidRange
    case tooLong
    case readFailed(String)
    case exportFailed(String)
    case emptyResult

    var errorDescription: String? {
        switch self {
        case .noAudioTrack: return "文件中没有可用的音轨。"
        case .invalidRange: return "截取区间时间无效（终点必须大于起点）。"
        case .tooLong: return "单次提取区间超过 60 秒，请先缩小 AB 区间。"
        case .readFailed(let m): return "原声解码失败：\(m)"
        case .exportFailed(let m): return "导出音频片段失败：\(m)"
        case .emptyResult: return "该区间未提取到有效声音（可能超出音频时长）。"
        }
    }
}

struct ExtractedAudio {
    let samples: [Float]
    let sampleRate: Int
    let durationMs: Int
    let wavPath: String
}

enum ClipExtractor {
    /// 参考原声与词片段缓存目录；AppState 在初始化时指向与数据目录一致的隔离目录（测试模式自动落 /tmp）
    static var workDirectory: URL?

    static func clipsDir(_ sub: String) -> URL {
        let base = workDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing/clips", isDirectory: true)
        let dir = base.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 精确解码 [startMs, endMs) 到 16kHz 单声道 PCM16（结果按参数缓存 WAV，重复评分/对照零解码开销）
    static func extract16kMono(source: URL, startMs: Int, endMs: Int, cacheKey: String? = nil) async throws -> ExtractedAudio {
        let dur = endMs - startMs
        guard startMs >= 0, dur > 0 else { throw ClipExtractorError.invalidRange }
        guard dur <= 60_000 else { throw ClipExtractorError.tooLong }

        // 未显式给 cacheKey 时按（文件路径+起止毫秒）生成确定性键，同样复用并保留 WAV 供精确回放
        var h: UInt64 = 1469598103934665603
        for byte in "\(source.path)|\(startMs)|\(endMs)".utf8 { h = (h ^ UInt64(byte)) &* 1099511628211 }
        let key = cacheKey ?? String(format: "range_%016llx", h)
        let cacheFile: URL = clipsDir("ref_wav").appendingPathComponent(key + ".wav")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: cacheFile.path),
           let size = attrs[.size] as? Int, size > 1000,
           let data = try? Data(contentsOf: cacheFile), let parsed = AudioSignal.parseWavPCM16(data) {
            return ExtractedAudio(samples: parsed.samples, sampleRate: parsed.sampleRate,
                                  durationMs: Int(Double(parsed.samples.count) * 1000.0 / Double(parsed.sampleRate)),
                                  wavPath: cacheFile.path)
        }

        let asset = AVURLAsset(url: source)
        let track: AVAssetTrack
        do {
            track = try await LocalVideoManager.resolveSingleAudioTrack(from: asset)
        } catch {
            throw ClipExtractorError.noAudioTrack
        }

        let outURL = cacheFile
        let targetRate = 16_000

        // 在后台线程同步读取 AVAssetReader（单音轨隔离，避免多语种视频混音）
        let task = Task.detached(priority: .userInitiated) { () async throws -> ExtractedAudio in
            await Task.yield()
            let reader: AVAssetReader
            do { reader = try AVAssetReader(asset: asset) }
            catch { throw ClipExtractorError.readFailed(error.localizedDescription) }

            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: targetRate
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw ClipExtractorError.readFailed("无法添加单音轨解码输出") }
            reader.add(output)
            reader.timeRange = CMTimeRange(
                start: CMTime(value: Int64(startMs), timescale: 1000),
                end: CMTime(value: Int64(endMs), timescale: 1000)
            )
            guard reader.startReading() else {
                throw ClipExtractorError.readFailed(reader.error?.localizedDescription ?? "AVAssetReader 启动失败")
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
            let frameCount = pcmData.count / 2
            guard reader.status != .failed else {
                throw ClipExtractorError.readFailed(reader.error?.localizedDescription ?? "读取中途失败")
            }
            guard frameCount > 0 else { throw ClipExtractorError.emptyResult }

            let samples: [Float] = pcmData.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).map { Float($0) / 32768.0 }
            }
            let wav = AudioSignal.makeWavData(samples: samples, sampleRate: targetRate)
            try wav.write(to: outURL, options: .atomic)
            let actualDurMs = Int(Double(frameCount) * 1000.0 / Double(targetRate))
            return ExtractedAudio(samples: samples, sampleRate: targetRate, durationMs: actualDurMs, wavPath: outURL.path)
        }
        return try await task.value
    }

    /// 从 16k 原声或录音中按识别时间戳切出单词片段 WAV 写到缓存并返回路径（供点词回放片段）
    static func writeWordExcerpt(samples: [Float], sampleRate: Int, startMs: Int, endMs: Int, paddingMs: Int = 80, tag: String) throws -> String {
        let cut = AudioSignal.excerpt(samples: samples, sampleRate: sampleRate, startMs: startMs, endMs: endMs, paddingMs: paddingMs)
        guard !cut.isEmpty else { throw ClipExtractorError.emptyResult }
        let safeTag = tag.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined().prefix(20)
        let url = clipsDir("excerpts").appendingPathComponent("ex_\(safeTag)_\(startMs)_\(endMs).wav")
        try AudioSignal.makeWavData(samples: cut, sampleRate: sampleRate).write(to: url, options: .atomic)
        return url.path
    }

    /// 导出用户可保存的 m4a 区间音频文件（AVAssetExportSession 无损/高质 AAC 导出，时间区间精确到毫秒）
    static func exportM4A(source: URL, startMs: Int, endMs: Int, to destination: URL) async throws -> URL {
        let dur = endMs - startMs
        guard dur > 0 else { throw ClipExtractorError.invalidRange }
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw ClipExtractorError.noAudioTrack }
        try? FileManager.default.removeItem(at: destination)

        let preset = AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetAppleM4A)
            ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ClipExtractorError.exportFailed("无法创建 AVAssetExportSession")
        }
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: Double(startMs) / 1000.0, preferredTimescale: 600),
            duration: CMTime(seconds: Double(dur) / 1000.0, preferredTimescale: 600)
        )
        session.shouldOptimizeForNetworkUse = false
        do {
            try await session.export(to: destination, as: .m4a)
        } catch {
            throw ClipExtractorError.exportFailed(error.localizedDescription)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        guard size > 100 else { throw ClipExtractorError.emptyResult }
        return destination
    }
}
