import Foundation
import AVFoundation
import ShadowCore

/// 基于 AVPlayer 的句段在线流播放器（云端 /api/audio 支持 HTTP Range，直接边下边播 + 精确 seek）。
@MainActor
final class SegmentPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = false
    @Published private(set) var isSeeking = false
    @Published private(set) var positionMs: Double = 0 // 相对当前句段起点毫秒
    @Published private(set) var currentAbsMs: Double = 0 // 音频绝对时间轴毫秒（用于精确词级高亮）
    @Published private(set) var loadError: String = ""
    @Published private(set) var durationSec: Double = 0
    @Published private(set) var loopIteration = 0 // 连续循环已完成遍数

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var segStartSec: Double = 0
    private var segEndSec: Double = 0
    private var rate: Float = 1.0
    private var muted = false
    private var lapToken = 0
    private var repeatRange = false
    private var loopGap = false
    private var onEnd: (() -> Void)?
    private var preparedUrlString: String?


    func prepareAndPlay(url: URL, startMs: Int, endMs: Int, speed: Float, repeatRange: Bool = false, completion: @escaping () -> Void) {
        loadError = ""
        let key = url.absoluteString
        lapToken += 1
        let token = lapToken
        self.repeatRange = repeatRange
        loopGap = false
        loopIteration = 0

        if player == nil || preparedUrlString != key {
            isPreparing = true
            preparedUrlString = key
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            let p = AVPlayer(playerItem: item)
            p.isMuted = muted
            player = p
            attachObserver(p)
            Task {
                do {
                    let dur = try await asset.load(.duration)
                    let sec = CMTimeGetSeconds(dur)
                    guard token == self.lapToken else { return }
                    if !sec.isFinite || sec <= 0 {
                        self.isPreparing = false
                        self.loadError = "音频流无法解析（服务端可能正在拉流或上游不可用），请稍后重试"
                        return
                    }
                    self.durationSec = sec
                    self.isPreparing = false
                    self.seekAndPlay(p, startMs: startMs, endMs: endMs, speed: speed, onEnd: completion)
                } catch {
                    guard token == self.lapToken else { return }
                    self.isPreparing = false
                    self.loadError = "音频加载失败：\(error.localizedDescription)"
                }
            }
        } else if let p = player {
            seekAndPlay(p, startMs: startMs, endMs: endMs, speed: speed, onEnd: completion)
        }
    }

    func setMuted(_ m: Bool) {
        muted = m
        player?.isMuted = m
    }

    private func seekAndPlay(_ p: AVPlayer, startMs: Int, endMs: Int, speed: Float, onEnd: @escaping () -> Void) {
        lapToken += 1
        let token = lapToken
        segStartSec = Double(startMs) / 1000.0
        segEndSec = Double(endMs) / 1000.0
        rate = speed
        self.onEnd = onEnd
        positionMs = 0
        currentAbsMs = Double(startMs)
        isSeeking = true
        loopGap = false
        p.pause()
        let t = CMTime(seconds: segStartSec, preferredTimescale: 600)
        p.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self, token == self.lapToken else { return }
                self.isSeeking = false
                guard ok else {
                    self.loadError = "定位到句子时间轴失败"
                    return
                }
                self.isPlaying = true
                self.player?.defaultRate = self.rate
                self.player?.play()
            }
        }
    }

    /// 在已加载音频内精确跳转（保持循环区间或仅定位单点）。若目标超出当前播放区间，同时把区间终点延伸到文件尾。
    func seek(toAbsMs ms: Int, endMs: Int? = nil) {
        guard let p = player else { return }
        lapToken += 1
        let token = lapToken
        if let endMs { segEndSec = Double(endMs) / 1000.0 }
        let targetSec = max(0, Double(ms) / 1000.0)
        let wasPlaying = isPlaying
        currentAbsMs = targetSec * 1000.0
        positionMs = max(0, (targetSec - segStartSec) * 1000.0)
        loopGap = false
        isSeeking = true
        p.pause()
        let t = CMTime(seconds: targetSec, preferredTimescale: 600)
        p.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self, token == self.lapToken else { return }
                self.isSeeking = false
                if ok && wasPlaying {
                    self.isPlaying = true
                    self.player?.defaultRate = self.rate
                    self.player?.play()
                } else if !ok {
                    self.loadError = "时间轴跳转失败"
                }
            }
        }
    }

    func resume() {
        guard let p = player, !isSeeking else { return }
        isPlaying = true
        p.defaultRate = rate
        p.play()
    }

    func pause() {
        lapToken += 1
        loopGap = false
        isSeeking = false
        player?.pause()
        isPlaying = false
    }

    func updateRate(_ r: Float) {
        rate = r
        if isPlaying, !isSeeking { player?.defaultRate = r; player?.play() }
    }

    func stopRepeat() {
        repeatRange = false
    }

    func stop() {
        lapToken += 1
        player?.pause()
        repeatRange = false
        loopGap = false
        isPlaying = false
        isPreparing = false
        isSeeking = false
        onEnd = nil
    }

    func releaseAll() {
        stop()
        stopObserver()
        player?.replaceCurrentItem(with: nil)
        player = nil
        preparedUrlString = nil
        positionMs = 0
    }

    private func stopObserver() {
        if let obs = timeObserver, let p = player { p.removeTimeObserver(obs) }
        timeObserver = nil
    }

    private func attachObserver(_ p: AVPlayer) {
        stopObserver()
        let interval = CMTime(seconds: 0.04, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let now = CMTimeGetSeconds(time)
            guard now.isFinite else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isSeeking, !self.loopGap else { return }
                let rel = (now - self.segStartSec) * 1000.0
                self.positionMs = max(0, rel)
                self.currentAbsMs = now * 1000.0
                if self.isPlaying && self.segEndSec > self.segStartSec && now >= self.segEndSec - 0.04 {
                    if self.repeatRange {
                        // AB / 单句连续循环：短暂停顿后精确回到区间起点，保持 isPlaying 状态不打断
                        self.loopIteration += 1
                        self.loopGap = true
                        self.isSeeking = true
                        self.player?.pause()
                        self.positionMs = (self.segEndSec - self.segStartSec) * 1000
                        let tok = self.lapToken
                        let startMs = Int((self.segStartSec * 1000).rounded())
                        let endMs = Int((self.segEndSec * 1000).rounded())
                        let spd = self.rate
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 360_000_000)
                            guard let self, !Task.isCancelled, tok == self.lapToken, self.repeatRange, let p = self.player else { return }
                            self.seekAndPlay(p, startMs: startMs, endMs: endMs, speed: spd, onEnd: {})
                        }
                    } else {
                        self.player?.pause()
                        self.isPlaying = false
                        self.positionMs = (self.segEndSec - self.segStartSec) * 1000
                        let cb = self.onEnd
                        self.onEnd = nil
                        cb?()
                    }
                }
            }
        }
    }
}

/// 线程安全的录音采样与 50ms 包络累加器（在 AVAudioEngine 音频回调队列工作，不触碰主线程状态）
final class SampleAccumulator {
    private let lock = NSLock()
    private var samples: [Float] = []
    let sampleRate: Double
    private var lastFrameEndSample: Int = 0
    private var env: [Int] = []

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    func append(_ newSamples: [Float]) {
        lock.lock(); samples.append(contentsOf: newSamples); lock.unlock()
    }

    /// 读取当前实时包络（返回最新一帧电平与已完成帧数）
    func currentEnvelopeAndLevel() -> (env: [Int], level: Int) {
        lock.lock()
        let snap = samples
        lock.unlock()
        let perFrame = max(1, Int(round(sampleRate * 0.05)))
        var e: [Int] = []
        var i = 0
        while i + perFrame <= snap.count {
            var sq = 0.0
            for j in i..<(i + perFrame) { let v = Double(snap[j] * 32768); sq += v * v }
            e.append(ShadowScore.rmsToLevel((sq / Double(perFrame)).squareRoot()))
            i += perFrame
        }
        let latest = e.last ?? 0
        return (e, latest)
    }

    func snapshotAll() -> [Float] {
        lock.lock(); let s = samples; lock.unlock(); return s
    }
}

/// 麦克风录音（AVAudioEngine input tap）：按 50ms 帧计算与 TV 一致的能量包络 0..100，落盘标准 WAV。
@MainActor
final class MicRecorder: ObservableObject {
    struct RecordingResult {
        var ok: Bool
        var error: String
        var path: String
        var durMs: Int
        var avgDb: Float
        var peakDb: Float
        var onsetMs: Int
        var pauseRatio: Float
        var env: [Int]
    }

    @Published private(set) var isRecording = false
    @Published private(set) var level = 0 // 0..100 实时电平
    @Published private(set) var elapsedMs = 0

    private var engine: AVAudioEngine?
    private let workQueue = DispatchQueue(label: "com.fubao.shadow.mac.recorder")
    private var acc: SampleAccumulator?
    private var startDate = Date()
    private var timer: Timer?
    private var lastResult: RecordingResult?
    /// 默认写入 Application Support，可由 AppState 在测试模式下重定向到隔离临时目录
    static var outputDirectory: URL?

    static var micPermissionStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                cont.resume(returning: granted)
            }
        }
    }

    func start(maxSeconds: Int = 30) -> String? {
        if isRecording { return nil }
        if MicRecorder.micPermissionStatus == .denied || MicRecorder.micPermissionStatus == .restricted {
            return "麦克风权限未开启：请在 macOS「系统设置 → 隐私与安全性 → 麦克风」中允许「鹦鹉跟读」，或点设置页的申请权限按钮。"
        }
        let eng = AVAudioEngine()
        let input = eng.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            return "未找到可用麦克风输入设备（当前采样率为 0），请检查外接麦克风或系统输入源。"
        }
        let acc = SampleAccumulator(sampleRate: format.sampleRate)
        self.acc = acc
        lastResult = nil
        level = 0; elapsedMs = 0

        let channelCount = Int(format.channelCount)
        input.installTap(onBus: 0, bufferSize: 1600, format: format) { [weak self] buffer, _ in
            guard let self, let acc = self.acc, let chData = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var mono = [Float](repeating: 0, count: n)
            for ch in 0..<channelCount {
                let ptr = chData[ch]
                for i in 0..<n { mono[i] += ptr[i] }
            }
            let inv = 1.0 / Float(channelCount)
            for i in 0..<n { mono[i] *= inv }
            acc.append(mono)
        }

        do {
            eng.prepare()
            try eng.start()
        } catch {
            input.removeTap(onBus: 0)
            return "麦克风启动失败：\(error.localizedDescription)"
        }
        engine = eng
        isRecording = true
        startDate = Date()

        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                let ms = Int(Date().timeIntervalSince(self.startDate) * 1000)
                self.elapsedMs = ms
                self.level = self.acc?.currentEnvelopeAndLevel().level ?? 0
                if ms >= maxSeconds * 1000 { _ = self.stop() }
            }
        }
        return nil
    }

    func stop() -> RecordingResult? {
        guard isRecording else { return lastResult }
        isRecording = false
        timer?.invalidate(); timer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil

        let dir = Self.outputDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing/recordings", isDirectory: true)
        let out = Self.computeResult(samples: acc?.snapshotAll() ?? [], sampleRate: acc?.sampleRate ?? 48000, dir: dir)
        lastResult = out
        return out
    }

    private nonisolated static func computeResult(samples: [Float], sampleRate: Double, dir: URL) -> RecordingResult {
        let sampleCount = samples.count
        if sampleCount < Int(sampleRate * 0.125) {
            return RecordingResult(ok: false, error: "录音太短（不足 0.15 秒）", path: "", durMs: 0,
                                   avgDb: -90, peakDb: -90, onsetMs: -1, pauseRatio: 0, env: [])
        }
        // 1) 写 WAV（原生采样率，单声道 Int16）
        var pcm16 = [Int16](repeating: 0, count: sampleCount)
        var sumSq = 0.0, peak: Float = 0
        for i in 0..<sampleCount {
            let s = max(-1, min(1, samples[i]))
            let v = Int32((s * 32768).rounded())
            pcm16[i] = Int16(max(-32768, min(32767, v)))
            let iv = Double(v)
            sumSq += iv * iv
            if abs(s) > peak { peak = abs(s) }
        }
        let durMs = Int(round(Double(sampleCount) * 1000.0 / sampleRate))
        let rms = (sumSq / Double(sampleCount)).squareRoot()
        let avgDb = Float(20 * log10(max(rms, 1.0) / 32768.0))
        let peakDb = Float(20 * log10(max(Double(peak), 1e-5)))

        // 2) 50ms 能量包络（与 TV Recorder 相同的 rmsToLevel 公式）
        let perFrame = max(1, Int(round(sampleRate * 0.05)))
        var env: [Int] = []
        var i = 0
        while i < sampleCount {
            let end = min(sampleCount, i + perFrame)
            var sq = 0.0
            for j in i..<end { let v = Double(pcm16[j]); sq += v * v }
            env.append(ShadowScore.rmsToLevel((sq / Double(end - i)).squareRoot()))
            i += perFrame
        }

        var onset = -1, lastLoud = -1
        for idx in 0..<env.count where env[idx] >= 14 {
            if onset < 0 {
                let near = (idx + 1 < env.count && env[idx + 1] >= 14) || (idx > 0 && env[idx - 1] >= 14)
                if near || idx == 0 { onset = idx }
            }
            lastLoud = idx
        }
        let onsetMs = onset >= 0 ? onset * 50 : -1
        var pauseRatio: Float = 0
        if onset >= 0 && lastLoud > onset {
            var quiet = 0
            for k in onset...lastLoud where env[k] < 14 { quiet += 1 }
            pauseRatio = Float(quiet) / Float(lastLoud - onset + 1)
        }

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("rec_\(Int(Date().timeIntervalSince1970 * 1000)).wav")
        let path = writeWav(url: url, pcm: pcm16, sampleRate: Int(sampleRate)) ? url.path : ""
        return RecordingResult(ok: !path.isEmpty, error: path.isEmpty ? "录音文件写入失败" : "",
                               path: path, durMs: durMs, avgDb: avgDb, peakDb: peakDb,
                               onsetMs: onsetMs, pauseRatio: pauseRatio, env: env)
    }

    private nonisolated static func writeWav(url: URL, pcm: [Int16], sampleRate: Int) -> Bool {
        var data = Data()
        let byteRate = UInt32(sampleRate * 2)
        let dataSize = UInt32(pcm.count * 2)
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!)
        u32(36 + dataSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(byteRate); u16(2); u16(16)
        data.append("data".data(using: .ascii)!)
        u32(dataSize)
        pcm.withUnsafeBytes { raw in
            if let base = raw.baseAddress { data.append(contentsOf: UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: Int(dataSize))) }
        }
        do { try data.write(to: url, options: .atomic); return true } catch { return false }
    }
}

/// 录音回放器（试听自己的跟读录音）。
@MainActor
final class AudioPreviewPlayer: ObservableObject {
    @Published var playingPath: String = ""
    private var player: AVAudioPlayer?

    func toggle(path: String) {
        if playingPath == path, player?.isPlaying == true {
            player?.stop(); playingPath = ""; return
        }
        guard !path.isEmpty, let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) else { return }
        p.play()
        player = p; playingPath = path
    }

    func play(path: String) {
        guard !path.isEmpty, let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) else { return }
        player?.stop()
        p.currentTime = 0
        p.play()
        player = p; playingPath = path
    }

    func stop() { player?.stop(); playingPath = "" }
}
