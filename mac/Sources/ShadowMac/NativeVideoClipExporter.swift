import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import ShadowCore

/// 独立两阶段强制对齐器扩展协议（预留 `Qwen3-ForcedAligner-0.6B` Apache 2.0 GGUF/CoreML 接入点）。
/// 严禁接入非商用权重（如 CrisperWhisper 2.0、Whisper-Scicom CC BY-NC 4.0、MMS-300M CC-BY-NC）。
protocol ForcedAlignerProvider: Sendable {
    var providerName: String { get }
    var isModelReady: Bool { get }
    /// 将已有文本（外挂 SRT 或 ASR 文本）对齐到统一 16 kHz 单声道无压缩 PCM 分析轨，输出词级时间戳。
    func align(samples16k: [Float], sampleRate: Int, text: String, language: String) async throws -> [NativeWordToken]
}

struct SyncCalibrationReport: Sendable {
    let detectedBeepOnsetMs: Double
    let idealMs: Double
    let deltaMs: Double
    let passed: Bool
}

enum VideoClipExportError: LocalizedError {
    case invalidRange
    case missingMediaTracks
    case setupFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRange: return "裁剪区间无效（终点必须大于起点）。"
        case .missingMediaTracks: return "源视频缺少可用的视频或音频轨道。"
        case .setupFailed(let msg): return "初始化帧级重编码裁剪器失败：\(msg)"
        case .writeFailed(let msg): return "帧级重编码导出失败：\(msg)"
        }
    }
}

/// 纯 Swift 原生 AVFoundation 帧级精准视频裁剪器：
/// - **严禁流复制（`-c copy`）**：使用 `AVAssetReader` + `AVAssetWriter` 对视频轨（H.264）与音频轨（PCM 解码 → 微淡化 → 单次 AAC 编码）
///   执行帧级精准重编码，彻底杜绝 GOP 关键帧 2–10s 漂移；
/// - 连读紧贴边（`gap < 40 ms`）自动施加 12 ms 线性淡入/淡出消除硬切爆音；
/// - 开启 `shouldOptimizeForNetworkUse = true`（等效 `-movflags +faststart`）。
enum NativeVideoClipExporter {
    /// 帧级精准重编码裁剪单句视频切片。
    static func exportClip(
        sourceVideoURL: URL,
        outputMP4URL: URL,
        startMs: Int,
        endMs: Int,
        gapPrevMs: Int = 1_000,
        gapNextMs: Int = 1_000,
        tightGapThreshMs: Int = 40,
        audioTrackID: Int32? = nil
    ) async throws {
        let durMs = max(50, endMs - startMs)
        guard startMs >= 0, endMs > startMs else { throw VideoClipExportError.invalidRange }

        let asset = AVURLAsset(url: sourceVideoURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let selectedAudioTrack = try? await LocalVideoManager.resolveSingleAudioTrack(from: asset, preferredTrackID: audioTrackID)
        guard let vTrack = videoTracks.first else {
            throw VideoClipExportError.missingMediaTracks
        }

        let natSize = try await vTrack.load(.naturalSize)
        let preferredTransform = try await vTrack.load(.preferredTransform)
        let outW = max(16, (Int(abs(natSize.width).rounded()) / 2) * 2)
        let outH = max(16, (Int(abs(natSize.height).rounded()) / 2) * 2)

        let fm = FileManager.default
        try fm.createDirectory(at: outputMP4URL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: outputMP4URL.path) {
            try fm.removeItem(at: outputMP4URL)
        }

        let startTime = CMTime(value: Int64(startMs), timescale: 1000)
        let durTime = CMTime(value: Int64(durMs), timescale: 1000)
        let timeRange = CMTimeRange(start: startTime, duration: durTime)

        let needFadeIn = gapPrevMs < tightGapThreshMs
        let needFadeOut = gapNextMs < tightGapThreshMs
        let fadeMs = min(12.0, Double(durMs) * 0.25)

        try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = timeRange

            let writer = try AVAssetWriter(outputURL: outputMP4URL, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true

            // 视频解码 & H.264 帧级重编码
            let vReadSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
            let vOutput = AVAssetReaderTrackOutput(track: vTrack, outputSettings: vReadSettings)
            vOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(vOutput) else {
                throw VideoClipExportError.setupFailed("无法添加视频解码轨")
            }
            reader.add(vOutput)

            let vWriteSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: outW,
                AVVideoHeightKey: outH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: max(1_500_000, outW * outH * 4),
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: vWriteSettings)
            vInput.expectsMediaDataInRealTime = false
            vInput.transform = preferredTransform
            guard writer.canAdd(vInput) else {
                throw VideoClipExportError.setupFailed("无法添加 H.264 视频编码轨")
            }
            writer.add(vInput)

            // 音频 PCM 解码（仅单一目标音轨，严禁混音多语种轨道；可选施加连读微淡化）→ 单次 AAC 192 kbps 编码
            var aOutput: AVAssetReaderTrackOutput? = nil
            var aInput: AVAssetWriterInput? = nil
            let audioSR = 48_000
            let audioCh = 1
            if let aTrack = selectedAudioTrack {
                let aReadSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                    AVNumberOfChannelsKey: audioCh,
                    AVSampleRateKey: audioSR,
                ]
                let ao = AVAssetReaderTrackOutput(track: aTrack, outputSettings: aReadSettings)
                ao.alwaysCopiesSampleData = false
                if reader.canAdd(ao) {
                    reader.add(ao)
                    aOutput = ao
                    let aWriteSettings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVNumberOfChannelsKey: audioCh,
                        AVSampleRateKey: audioSR,
                        AVEncoderBitRateKey: 192_000,
                    ]
                    let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: aWriteSettings)
                    ai.expectsMediaDataInRealTime = false
                    if writer.canAdd(ai) {
                        writer.add(ai)
                        aInput = ai
                    }
                }
            }

            guard reader.startReading() else {
                throw VideoClipExportError.setupFailed(reader.error?.localizedDescription ?? "AVAssetReader 启动失败")
            }
            guard writer.startWriting() else {
                throw VideoClipExportError.setupFailed(writer.error?.localizedDescription ?? "AVAssetWriter 启动失败")
            }
            writer.startSession(atSourceTime: startTime)

            let group = DispatchGroup()
            let vQueue = DispatchQueue(label: "shadow.vclip.video")
            let aQueue = DispatchQueue(label: "shadow.vclip.audio")

            group.enter()
            vInput.requestMediaDataWhenReady(on: vQueue) {
                while vInput.isReadyForMoreMediaData {
                    if let sb = vOutput.copyNextSampleBuffer() {
                        if !vInput.append(sb) {
                            vInput.markAsFinished()
                            group.leave()
                            return
                        }
                    } else {
                        vInput.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }

            if let ao = aOutput, let ai = aInput {
                let totalExpectedSamples = max(1, durMs * audioSR / 1000)
                let fadeSamples = max(1, Int(fadeMs * Double(audioSR) / 1000.0))
                var processedSamples = 0

                group.enter()
                ai.requestMediaDataWhenReady(on: aQueue) {
                    while ai.isReadyForMoreMediaData {
                        if let sb = ao.copyNextSampleBuffer() {
                            if (needFadeIn || needFadeOut),
                               let fadedSB = Self.applyPCM16Fade(
                                sampleBuffer: sb,
                                sampleOffset: processedSamples,
                                totalSamples: totalExpectedSamples,
                                fadeSamples: fadeSamples,
                                fadeIn: needFadeIn,
                                fadeOut: needFadeOut
                               ) {
                                processedSamples += CMSampleBufferGetNumSamples(sb)
                                if !ai.append(fadedSB) {
                                    ai.markAsFinished()
                                    group.leave()
                                    return
                                }
                            } else {
                                processedSamples += CMSampleBufferGetNumSamples(sb)
                                if !ai.append(sb) {
                                    ai.markAsFinished()
                                    group.leave()
                                    return
                                }
                            }
                        } else {
                            ai.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                    cont.resume()
                }
            }
            if reader.status == .failed {
                writer.cancelWriting()
                throw VideoClipExportError.writeFailed(reader.error?.localizedDescription ?? "读取中断")
            }

            await writer.finishWriting()
            if writer.status != .completed {
                throw VideoClipExportError.writeFailed(writer.error?.localizedDescription ?? "写入未完成")
            }
        }.value
    }

    private static func applyPCM16Fade(
        sampleBuffer: CMSampleBuffer,
        sampleOffset: Int,
        totalSamples: Int,
        fadeSamples: Int,
        fadeIn: Bool,
        fadeOut: Bool
    ) -> CMSampleBuffer? {
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        let inFadeIn = fadeIn && sampleOffset < fadeSamples
        let inFadeOut = fadeOut && (sampleOffset + numSamples) > max(0, totalSamples - fadeSamples)
        guard inFadeIn || inFadeOut,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return sampleBuffer
        }

        let byteLen = CMBlockBufferGetDataLength(block)
        guard byteLen >= 2 else { return sampleBuffer }
        var bytes = [UInt8](repeating: 0, count: byteLen)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteLen, destination: &bytes) == noErr else {
            return sampleBuffer
        }

        let count = byteLen / 2
        bytes.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                let globalIdx = sampleOffset + i
                var gain = 1.0
                if fadeIn && globalIdx < fadeSamples {
                    gain = min(gain, Double(globalIdx) / Double(fadeSamples))
                }
                if fadeOut && globalIdx >= totalSamples - fadeSamples {
                    let rem = max(0, totalSamples - 1 - globalIdx)
                    gain = min(gain, Double(rem) / Double(fadeSamples))
                }
                if gain < 1.0 {
                    let scaled = Double(ptr[i]) * gain
                    ptr[i] = Int16(max(-32768.0, min(32767.0, scaled.rounded())))
                }
            }
        }

        var newBlock: CMBlockBuffer?
        let status = bytes.withUnsafeMutableBytes { raw -> OSStatus in
            var bb: CMBlockBuffer?
            let st1 = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: byteLen,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: byteLen,
                flags: 0,
                blockBufferOut: &bb
            )
            guard st1 == noErr, let created = bb, let base = raw.baseAddress else { return st1 }
            let st2 = CMBlockBufferReplaceDataBytes(with: base, blockBuffer: created, offsetIntoDestination: 0, dataLength: byteLen)
            newBlock = created
            return st2
        }
        guard status == noErr, let outBlock = newBlock,
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return sampleBuffer
        }

        var timing = CMSampleTimingInfo()
        CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing)
        var outSB: CMSampleBuffer?
        let st = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: outBlock,
            formatDescription: formatDesc,
            sampleCount: numSamples,
            presentationTimeStamp: timing.presentationTimeStamp,
            packetDescriptions: nil,
            sampleBufferOut: &outSB
        )
        return st == noErr ? outSB : sampleBuffer
    }

    // MARK: - 2.000 s 合成音画同步校准夹具（纯原生免 FFmpeg）

    /// 生成 4.0 s 基准 MP4（25 fps 黑屏 + 第 50 帧 2.000 s 白帧 + [2.000s, 2.050s) 1 kHz 嘟声），
    /// 用 `exportClip` 在 2.000 s 处重编码切入并反测新切片中嘟声落点（理想 ≈ 0 ms，要求 |Δt| <= 15 ms）。
    static func runSyncCalibration(maxAllowedDeltaMs: Double = 15.0) async throws -> SyncCalibrationReport {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_sync_cal_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let fixtureMP4 = dir.appendingPathComponent("fixture.mp4")
        let cutMP4 = dir.appendingPathComponent("cut_from_2s.mp4")

        try await writeSyntheticFixtureMP4(to: fixtureMP4)
        try await exportClip(
            sourceVideoURL: fixtureMP4,
            outputMP4URL: cutMP4,
            startMs: 2_000,
            endMs: 3_000,
            gapPrevMs: 500,
            gapNextMs: 500
        )

        let cutSamples = try await NativeASRService.shared.decodeUnified16kMono(from: cutMP4)
        let onset = AlignmentRefinement.measureBeepOnsetMs(samples: cutSamples, sampleRate: 16_000, amplitudeThreshold: 0.05) ?? Double.nan
        let delta = onset.isFinite ? onset : Double.infinity
        return SyncCalibrationReport(
            detectedBeepOnsetMs: onset,
            idealMs: 0.0,
            deltaMs: delta,
            passed: abs(delta) <= maxAllowedDeltaMs
        )
    }

    private static func writeSyntheticFixtureMP4(to url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let w = 320, h = 180, fps: Int32 = 25, totalFrames = 100 // 4.000s
            let audioSR = 48_000, totalAudioSamples = audioSR * 4

            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let vSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: w,
                AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 800_000,
                    AVVideoMaxKeyFrameIntervalKey: 250,
                ],
            ]
            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
            vInput.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: vInput,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: w,
                    kCVPixelBufferHeightKey as String: h,
                ]
            )
            writer.add(vInput)

            let aSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: audioSR,
                AVEncoderBitRateKey: 192_000,
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aSettings)
            aInput.expectsMediaDataInRealTime = false
            writer.add(aInput)

            guard writer.startWriting() else {
                throw VideoClipExportError.setupFailed(writer.error?.localizedDescription ?? "校准夹具写入启动失败")
            }
            writer.startSession(atSourceTime: .zero)

            // 写 100 帧视频：第 50 帧（2.000 s）全白，其余全黑
            for f in 0..<totalFrames {
                while !vInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                var pb: CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
                if let pb {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let byteCount = CVPixelBufferGetBytesPerRow(pb) * h
                        memset(base, f == 50 ? 255 : 0, byteCount)
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: fps))
                }
            }
            vInput.markAsFinished()

            // 写 4.000 s 音频：[2.000 s, 2.050 s) 1 kHz 正弦波嘟声，其余静音
            var asbd = AudioStreamBasicDescription(
                mSampleRate: Float64(audioSR),
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                mBytesPerPacket: 2,
                mFramesPerPacket: 1,
                mBytesPerFrame: 2,
                mChannelsPerFrame: 1,
                mBitsPerChannel: 16,
                mReserved: 0
            )
            var formatDesc: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc)

            if let formatDesc {
                let blockFrames = 4096
                let beepStart = audioSR * 2
                let beepEnd = audioSR * 2 + (audioSR * 50 / 1000)
                var pos = 0
                while pos < totalAudioSamples {
                    while !aInput.isReadyForMoreMediaData {
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    let n = min(blockFrames, totalAudioSamples - pos)
                    var pcm = [Int16](repeating: 0, count: n)
                    for i in 0..<n {
                        let g = pos + i
                        if g >= beepStart && g < beepEnd {
                            let t = Double(g - beepStart) / Double(audioSR)
                            pcm[i] = Int16(0.5 * 32767.0 * sin(2.0 * Double.pi * 1000.0 * t))
                        }
                    }
                    let byteLen = n * 2
                    var bb: CMBlockBuffer?
                    CMBlockBufferCreateWithMemoryBlock(
                        allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteLen,
                        blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                        offsetToData: 0, dataLength: byteLen, flags: 0, blockBufferOut: &bb
                    )
                    if let bb {
                        pcm.withUnsafeBytes { raw in
                            if let base = raw.baseAddress {
                                _ = CMBlockBufferReplaceDataBytes(with: base, blockBuffer: bb, offsetIntoDestination: 0, dataLength: byteLen)
                            }
                        }
                        var sb: CMSampleBuffer?
                        let pts = CMTime(value: CMTimeValue(pos), timescale: CMTimeScale(audioSR))
                        if CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                            allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: formatDesc,
                            sampleCount: n, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sb
                        ) == noErr, let sb {
                            aInput.append(sb)
                        }
                    }
                    pos += n
                }
            }
            aInput.markAsFinished()

            await writer.finishWriting()
            if writer.status != .completed {
                throw VideoClipExportError.writeFailed(writer.error?.localizedDescription ?? "校准夹具生成失败")
            }
        }.value
    }
}
