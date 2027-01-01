import AVFoundation
import Combine
import Foundation

/// Records a short 16 kHz mono WAV for Tencent SOE scoring and plays it back.
@MainActor
final class SOERecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    @Published var isEvaluating = false
    @Published var isPlayingRecording = false
    @Published var didAutoStop = false

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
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
        recorder.prepareToRecord()
        guard recorder.record() else {
            throw LibraryError.message("无法开始录音，请检查麦克风是否可用。")
        }
        self.recorder = recorder
        recordingURL = url
        elapsed = 0
        didAutoStop = false
        isRecording = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(maxDuration: maxDuration) }
        }
    }

    private func tick(maxDuration: TimeInterval) {
        guard isRecording else { return }
        elapsed = recorder?.currentTime ?? elapsed
        if elapsed >= maxDuration {
            _ = stop()
            didAutoStop = true
        }
    }

    @discardableResult
    func stop() -> URL? {
        timer?.invalidate()
        timer = nil
        let url = recordingURL
        recorder?.stop()
        recorder = nil
        if isRecording { isRecording = false }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        return url
    }

    func playRecording() {
        guard let url = recordingURL else { return }
        stopPlayback()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            self.player = player
            guard player.play() else { return }
            isPlayingRecording = true
            let duration = player.duration
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.15) { [weak self] in
                Task { @MainActor in self?.isPlayingRecording = false }
            }
        } catch {
            isPlayingRecording = false
        }
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        isPlayingRecording = false
    }

    func discardRecording() {
        stopPlayback()
        _ = stop()
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
        elapsed = 0
        didAutoStop = false
    }
}
