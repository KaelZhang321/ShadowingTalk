import AVFoundation
import Combine
import Foundation

/// High-frequency recording & playback telemetry isolated from SOERecorder so 16Hz updates only re-render leaf views.
@MainActor final class RecorderMeter: ObservableObject {
    @Published var elapsed: TimeInterval = 0
    @Published var meterLevel: CGFloat = 0
    @Published var playbackProgress: Double = 0
}

/// Records a 16 kHz mono WAV for Tencent SOE scoring, extracts real waveform envelopes, and plays back recordings.
@MainActor
final class SOERecorder: NSObject, ObservableObject {
    let meter = RecorderMeter()

    @Published var isRecording = false
    @Published var isEvaluating = false
    @Published var isPlayingRecording = false
    @Published var didAutoStop = false
    @Published var recordingWaveform: [CGFloat] = []

    var elapsed: TimeInterval { meter.elapsed }
    var meterLevel: CGFloat { meter.meterLevel }
    var playbackProgress: Double { meter.playbackProgress }

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var playbackTimer: Timer?
    private var player: AVAudioPlayer?
    private(set) var recordingURL: URL?

    static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func start(maxDuration: TimeInterval = 20) throws {
        stopPlayback()
        if let previous = recordingURL {
            try? FileManager.default.removeItem(at: previous)
            recordingURL = nil
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("soe-recording-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()
        guard recorder.record() else {
            throw LibraryError.message("无法开始录音，请检查麦克风是否可用。")
        }
        self.recorder = recorder
        recordingURL = url
        recordingWaveform = []
        meter.elapsed = 0
        meter.meterLevel = 0
        didAutoStop = false
        isRecording = true
        timer?.invalidate()
        let recTimer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(maxDuration: maxDuration) }
        }
        RunLoop.main.add(recTimer, forMode: .common)
        timer = recTimer
    }

    private func tick(maxDuration: TimeInterval) {
        guard isRecording, let recorder else { return }
        meter.elapsed = recorder.currentTime
        recorder.updateMeters()
        let db = recorder.averagePower(forChannel: 0)
        let normalized = max(0, min(1, (db + 55) / 51))
        meter.meterLevel = CGFloat(normalized)
        if meter.elapsed >= maxDuration {
            _ = stop()
            didAutoStop = true
        }
    }

    @discardableResult
    func stop() -> URL? {
        timer?.invalidate()
        timer = nil
        let url = recordingURL
        let wasActive = isRecording || recorder != nil
        recorder?.stop()
        recorder = nil
        meter.meterLevel = 0
        if isRecording { isRecording = false }
        guard wasActive else { return url }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        if let url {
            let captured = url
            Task.detached(priority: .utility) {
                let bars = Self.extractWAVEnvelope(url: captured, count: 36)
                await MainActor.run { [weak self] in
                    guard let self, self.recordingURL == captured else { return }
                    self.recordingWaveform = bars
                }
            }
        }
        return url
    }

    func playRecording(onFinish: (() -> Void)? = nil) {
        guard let url = recordingURL else { onFinish?(); return }
        stopPlayback()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            self.player = player
            guard player.play() else { onFinish?(); return }
            isPlayingRecording = true
            meter.playbackProgress = 0
            playbackTimer?.invalidate()
            let pbTimer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let player = self.player else { return }
                    if player.isPlaying && player.duration > 0 {
                        self.meter.playbackProgress = min(1, max(0, player.currentTime / player.duration))
                    } else {
                        self.stopPlayback()
                        onFinish?()
                    }
                }
            }
            RunLoop.main.add(pbTimer, forMode: .common)
            playbackTimer = pbTimer
        } catch {
            isPlayingRecording = false
            meter.playbackProgress = 0
            onFinish?()
        }
    }

    func stopPlayback() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        player?.stop()
        player = nil
        isPlayingRecording = false
        meter.playbackProgress = 0
    }

    func discardRecording() {
        stopPlayback()
        _ = stop()
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
        recordingWaveform = []
        meter.elapsed = 0
        meter.meterLevel = 0
        didAutoStop = false
    }

    /// Reads 16-bit PCM WAV samples and downsamples into normalized peak bars [0.12 ... 1.0].
    nonisolated static func extractWAVEnvelope(url: URL, count: Int) -> [CGFloat] {
        guard count > 0, let data = try? Data(contentsOf: url), data.count > 44 else { return [] }
        let sampleCount = (data.count - 44) / 2
        guard sampleCount > 0 else { return [] }
        let strideLen = max(1, sampleCount / count)
        var peaks = [CGFloat](repeating: 0.12, count: count)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let samples = base.advanced(by: 44).assumingMemoryBound(to: Int16.self)
            var maxPeak: CGFloat = 0.001
            for b in 0..<count {
                let start = b * strideLen
                let end = min(sampleCount, start + strideLen)
                var localMax: Int32 = 0
                var i = start
                let step = max(1, (end - start) / 120)
                while i < end {
                    let v = abs(Int32(samples[i]))
                    if v > localMax { localMax = v }
                    i += step
                }
                let norm = CGFloat(localMax) / 32768.0
                peaks[b] = norm
                if norm > maxPeak { maxPeak = norm }
            }
            for b in 0..<count {
                peaks[b] = max(0.14, min(1.0, (peaks[b] / maxPeak)))
            }
        }
        return peaks
    }

    /// Extracts normalized amplitude bars from an audio/video file segment [startSec, endSec] off the main thread.
    nonisolated static func extractMediaEnvelope(url: URL, startSec: Double, endSec: Double, count: Int = 36) async -> [CGFloat] {
        guard count > 0, endSec > startSec else { return [] }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, startSec), preferredTimescale: 600),
            end: CMTime(seconds: endSec, preferredTimescale: 600)
        )
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var allPeaks: [CGFloat] = []
        while let sampleBuffer = output.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
            let len = CMBlockBufferGetDataLength(block)
            if len >= 2 {
                var buf = [Int16](repeating: 0, count: len / 2)
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: buf.count * 2, destination: &buf)
                var localMax: Int32 = 0
                let step = max(1, buf.count / 32)
                var i = 0
                while i < buf.count {
                    let v = abs(Int32(buf[i]))
                    if v > localMax { localMax = v }
                    i += step
                }
                allPeaks.append(CGFloat(localMax) / 32768.0)
            }
        }
        guard !allPeaks.isEmpty else { return [] }
        let maxVal = max(0.001, allPeaks.max() ?? 1)
        var result = [CGFloat](repeating: 0.14, count: count)
        for i in 0..<count {
            let s = (i * allPeaks.count) / count
            let e = max(s + 1, ((i + 1) * allPeaks.count) / count)
            let sliceMax = allPeaks[s..<min(e, allPeaks.count)].max() ?? 0
            result[i] = max(0.14, min(1.0, sliceMax / maxVal))
        }
        return result
    }

    deinit {
        timer?.invalidate()
        playbackTimer?.invalidate()
    }
}
