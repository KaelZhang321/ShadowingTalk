import Foundation
import AVFoundation
import ShadowCore

/// 基于 AVPlayer 的精确区间播放器：
/// - 支持全文件流式区间（prepareAndPlay）与「已按采样精剪的本地 WAV 片段」播放（prepareAndPlayClip）；
/// - 本地精剪 WAV 的末尾就是最后一个采样，物理上不可能播出切点之外的任何下一句音频；
/// - 非循环区间使用 AVPlayerItem.forwardPlaybackEndTime（渲染线程精确停）+ 边界时间观察者 + DidPlayToEndTime 三重保障，
///   周期观察者只负责 UI 进度刷新与极小阈值兜底，不再因 40ms 定时器延迟多放尾音。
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
    private var boundaryObserver: Any?
    private var endNotification: NSObjectProtocol?
    private weak var observerHost: AVPlayer?
    private var segStartSec: Double = 0 // 媒体时间轴上的区间起点
    private var segEndSec: Double = 0   // 媒体时间轴上的区间终点
    private var absOriginSec: Double = 0 // 媒体 segStartSec 对应的绝对音频时间轴秒数
    private var rate: Float = 1.0
    private var muted = false
    private var lapToken = 0
    private var repeatRange = false
    private var loopGap = false
    private var itemReady = false
    private var onEnd: (() -> Void)?
    private(set) var preparedUrlString: String?

    /// 在全文件 URL 上播放绝对毫秒区间 [startMs, endMs)。autoplay=false 时 seek 完成后停在起点（用于暂停态拖动进度条，绝不异步偷播）。
    func prepareAndPlay(url: URL, startMs: Int, endMs: Int, speed: Float, repeatRange: Bool = false,
                        autoplay: Bool = true, completion: @escaping () -> Void) {
        loadError = ""
        let key = url.absoluteString
        lapToken += 1
        let token = lapToken
        self.repeatRange = repeatRange
        loopGap = false
        loopIteration = 0

        if player == nil || preparedUrlString != key || !itemReady {
            isPreparing = true
            itemReady = false
            preparedUrlString = key
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            let p = AVPlayer(playerItem: item)
            p.isMuted = muted
            player = p
            attachObserver(p, item: item)
            Task { [weak self] in
                do {
                    let dur = try await asset.load(.duration)
                    let sec = CMTimeGetSeconds(dur)
                    guard let self, token == self.lapToken else { return }
                    if !sec.isFinite || sec <= 0 {
                        self.isPreparing = false
                        self.itemReady = false
                        self.loadError = "音频流无法解析（服务端可能正在拉流或上游不可用），请稍后重试"
                        return
                    }
                    self.durationSec = sec
                    self.itemReady = true
                    self.isPreparing = false
                    let origin = Double(startMs) / 1000.0
                    self.seekAndPlay(p, startMs: startMs, endMs: endMs, speed: speed,
                                     absOriginSec: origin, mediaStartSec: origin, autoplay: autoplay, onEnd: completion)
                } catch {
                    guard let self, token == self.lapToken else { return }
                    self.isPreparing = false
                    self.itemReady = false
                    self.loadError = "音频加载失败：\(error.localizedDescription)"
                }
            }
        } else if let p = player {
            isPreparing = false
            let origin = Double(startMs) / 1000.0
            seekAndPlay(p, startMs: startMs, endMs: endMs, speed: speed,
                        absOriginSec: origin, mediaStartSec: origin, autoplay: autoplay, onEnd: completion)
        }
    }

    /// 播放「已物理精剪到 [cutStartMs, cutEndMs)」的本地 WAV 片段：媒体时间 0 对应绝对时间轴 cutStartMs。
    /// 片段文件本身不包含区间外采样，因此 100% 不会播出切点外的下一句词或笑声。
    func prepareAndPlayClip(url: URL, cutStartMs: Int, cutEndMs: Int, speed: Float,
                            repeatRange: Bool = false, fromOffsetMs: Int = 0, completion: @escaping () -> Void) {
        guard cutEndMs > cutStartMs else { return }
        loadError = ""
        let key = url.absoluteString
        lapToken += 1
        let token = lapToken
        self.repeatRange = repeatRange
        loopGap = false
        loopIteration = 0
        let durSec = Double(cutEndMs - cutStartMs) / 1000.0
        let origin = Double(cutStartMs) / 1000.0 // 媒体 0 秒对应的绝对时间轴秒数

        if player == nil || preparedUrlString != key || !itemReady {
            isPreparing = true
            itemReady = false
            preparedUrlString = key
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            let p = AVPlayer(playerItem: item)
            p.isMuted = muted
            player = p
            attachObserver(p, item: item)
            Task { [weak self] in
                let sec = (try? await asset.load(.duration)).flatMap { CMTimeGetSeconds($0) } ?? durSec
                guard let self, token == self.lapToken else { return }
                self.durationSec = sec > 0 && sec.isFinite ? sec : durSec
                self.itemReady = true
                self.isPreparing = false
                let realDurMs = (self.durationSec > 0 ? min(durSec, self.durationSec + 0.005) : durSec) * 1000.0
                let off = min(max(0, fromOffsetMs), max(0, Int(realDurMs.rounded()) - 60))
                let mediaStartSec = Double(off) / 1000.0
                let endMs = Int(realDurMs.rounded())
                self.seekAndPlay(p, startMs: off, endMs: max(off + 50, endMs), speed: speed,
                                 absOriginSec: origin + mediaStartSec, mediaStartSec: mediaStartSec, onEnd: completion)
            }
        } else if let p = player {
            isPreparing = false
            let off = min(max(0, fromOffsetMs), max(0, Int((durSec * 1000.0).rounded()) - 60))
            let mediaStartSec = Double(off) / 1000.0
            seekAndPlay(p, startMs: off, endMs: max(off + 50, Int((durSec * 1000.0).rounded())), speed: speed,
                        absOriginSec: origin + mediaStartSec, mediaStartSec: mediaStartSec, onEnd: completion)
        }
    }

    func setMuted(_ m: Bool) {
        muted = m
        player?.isMuted = m
    }

    private func seekAndPlay(_ p: AVPlayer, startMs: Int, endMs: Int, speed: Float,
                             absOriginSec: Double, mediaStartSec: Double, autoplay: Bool = true, onEnd: @escaping () -> Void) {
        lapToken += 1
        let token = lapToken
        segStartSec = mediaStartSec
        segEndSec = max(mediaStartSec + 0.05, Double(endMs - startMs) / 1000.0 + mediaStartSec)
        self.absOriginSec = absOriginSec
        rate = speed
        self.onEnd = autoplay ? onEnd : nil
        positionMs = 0
        currentAbsMs = absOriginSec * 1000.0
        isSeeking = true
        loopGap = false
        p.pause()
        applyEndControls(to: p)
        let t = CMTime(seconds: mediaStartSec, preferredTimescale: 60_000)
        p.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self, token == self.lapToken else { return }
                self.isSeeking = false
                guard ok else {
                    self.loadError = "定位到句子时间轴失败"
                    return
                }
                if autoplay {
                    self.isPlaying = true
                    self.player?.defaultRate = self.rate
                    self.player?.play()
                } else {
                    // 暂停态定位：seek 完成后保持暂停，不触发起播也不挂 onEnd
                    self.isPlaying = false
                    self.player?.pause()
                }
            }
        }
    }

    private func absToMediaSec(_ absMs: Double) -> Double {
        segStartSec + (absMs / 1000.0 - absOriginSec)
    }

    private func applyEndControls(to p: AVPlayer) {
        if let item = p.currentItem {
            if repeatRange {
                item.forwardPlaybackEndTime = .invalid
            } else {
                item.forwardPlaybackEndTime = CMTime(seconds: segEndSec, preferredTimescale: 60_000)
            }
        }
        scheduleBoundaryObserver(p)
    }

    private func scheduleBoundaryObserver(_ p: AVPlayer) {
        if let b = boundaryObserver { p.removeTimeObserver(b); boundaryObserver = nil }
        let endSec = segEndSec
        let tok = lapToken
        boundaryObserver = p.addBoundaryTimeObserver(
            forTimes: [NSValue(time: CMTime(seconds: endSec, preferredTimescale: 60_000))],
            queue: .main
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, tok == self.lapToken else { return }
                self.handleRangeReachedEnd()
            }
        }
    }

    /// 在已加载音频内精确跳转。ms 为绝对音频时间轴毫秒。
    func seek(toAbsMs ms: Int, endMs: Int? = nil) {
        guard let p = player else { return }
        lapToken += 1
        let token = lapToken
        if let endMs {
            segEndSec = max(segStartSec + 0.05, absToMediaSec(Double(endMs)))
        }
        let targetMediaSec = max(0, absToMediaSec(Double(ms)))
        let wasPlaying = isPlaying
        currentAbsMs = Double(ms)
        positionMs = max(0, (targetMediaSec - segStartSec) * 1000.0)
        loopGap = false
        isSeeking = true
        p.pause()
        applyEndControls(to: p)
        let t = CMTime(seconds: targetMediaSec, preferredTimescale: 60_000)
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

    @discardableResult
    func resume() -> Bool {
        guard let p = player, itemReady, !isSeeking else { return false }
        let nowSec = CMTimeGetSeconds(p.currentTime())
        // 若播放器已经停在当前区间末尾（forwardPlaybackEndTime 附近），直接 p.play() 不会发声，返回 false 让调用方重新起播
        if nowSec.isFinite && segEndSec > segStartSec && nowSec >= segEndSec - 0.05 {
            return false
        }
        isPlaying = true
        applyEndControls(to: p)
        p.defaultRate = rate
        p.play()
        return true
    }

    func pause() {
        lapToken += 1
        loopGap = false
        isPreparing = false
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
        if let p = player { applyEndControls(to: p) }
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
        if let item = player?.currentItem { item.forwardPlaybackEndTime = .invalid }
    }

    func releaseAll() {
        stop()
        stopObserver()
        player?.replaceCurrentItem(with: nil)
        player = nil
        preparedUrlString = nil
        itemReady = false
        positionMs = 0
    }

    private func stopObserver() {
        let host = observerHost ?? player
        if let obs = timeObserver, let host { host.removeTimeObserver(obs) }
        timeObserver = nil
        if let b = boundaryObserver, let host { host.removeTimeObserver(b) }
        boundaryObserver = nil
        if let n = endNotification { NotificationCenter.default.removeObserver(n); endNotification = nil }
        observerHost = nil
    }

    private func attachObserver(_ p: AVPlayer, item: AVPlayerItem) {
        stopObserver()
        observerHost = p
        endNotification = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isSeeking, !self.loopGap else { return }
                self.handleRangeReachedEnd()
            }
        }
        // 20Hz（50ms）周期刷新 UI 进度；仅在播放中且变化 >= 25ms 时触发 SwiftUI 重绘（降低主线程开销 ~75%）；
        // 精确停点仍由 forwardPlaybackEndTime + boundaryObserver 毫秒级保证。
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let now = CMTimeGetSeconds(time)
            guard now.isFinite else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isSeeking, !self.loopGap else { return }
                let rel = max(0, (now - self.segStartSec) * 1000.0)
                let nextAbs = (self.absOriginSec + (now - self.segStartSec)) * 1000.0
                if abs(rel - self.positionMs) >= 25.0 || abs(nextAbs - self.currentAbsMs) >= 25.0 {
                    self.positionMs = rel
                    self.currentAbsMs = nextAbs
                }
                // 兜底检查：forwardPlaybackEndTime 与边界观察者正常时不会走到这里
                if self.isPlaying && self.segEndSec > self.segStartSec && now >= self.segEndSec - 0.005 {
                    self.handleRangeReachedEnd()
                }
            }
        }
    }

    private func handleRangeReachedEnd() {
        guard isPlaying || repeatRange else { return }
        guard !isSeeking, !loopGap else { return }
        if repeatRange {
            loopIteration += 1
            loopGap = true
            isSeeking = true
            player?.pause()
            positionMs = (segEndSec - segStartSec) * 1000
            let tok = lapToken
            let mediaStartMs = Int((segStartSec * 1000.0).rounded())
            let mediaEndMs = Int((segEndSec * 1000.0).rounded())
            let spd = rate
            let origin = absOriginSec
            let cb = onEnd
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self, !Task.isCancelled, tok == self.lapToken, self.repeatRange, let p = self.player else { return }
                self.seekAndPlay(p, startMs: mediaStartMs, endMs: mediaEndMs, speed: spd,
                                 absOriginSec: origin, mediaStartSec: Double(mediaStartMs) / 1000.0, onEnd: cb ?? {})
            }
        } else {
            player?.pause()
            isPlaying = false
            positionMs = (segEndSec - segStartSec) * 1000
            currentAbsMs = (absOriginSec + (segEndSec - segStartSec)) * 1000.0
            let cb = onEnd
            onEnd = nil
            cb?()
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
        let rawAvgDb = Float(20 * log10(max(rms, 1.0) / 32768.0))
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

        // 自适应人声门限：小音量/远场麦克风也能正确检测起音、停顿与有效人声平均音量
        let peakEnv = env.max() ?? 0
        let activeLevel = max(3, min(14, Int(Float(peakEnv) * 0.45)))
        var onset = -1, lastLoud = -1
        for idx in 0..<env.count where env[idx] >= activeLevel {
            if onset < 0 {
                let near = (idx + 1 < env.count && env[idx + 1] >= activeLevel) || (idx > 0 && env[idx - 1] >= activeLevel)
                if near || idx == 0 { onset = idx }
            }
            lastLoud = idx
        }
        let onsetMs = onset >= 0 ? onset * 50 : -1
        var pauseRatio: Float = 0
        if onset >= 0 && lastLoud > onset {
            var quiet = 0
            for k in onset...lastLoud where env[k] < activeLevel { quiet += 1 }
            pauseRatio = Float(quiet) / Float(lastLoud - onset + 1)
        }
        // 仅统计发声帧的平均 dB，避免开头/结尾长时间静音把平均音量拉到“未检测到人声”
        let activeLevels = env.filter { $0 >= activeLevel }
        let avgDb: Float
        if activeLevels.isEmpty {
            avgDb = rawAvgDb
        } else {
            let sum = activeLevels.reduce(0.0) { $0 + Double($1) / 100.0 * 38.0 - 42.0 }
            avgDb = Float(sum / Double(activeLevels.count))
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

/// 录音回放器（试听自己的跟读录音或精确原声片段；带播放结束回调，避免按钮卡死在「停止」态）。
@MainActor
final class AudioPreviewPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingPath: String = ""
    private var player: AVAudioPlayer?

    func toggle(path: String) {
        if playingPath == path, player?.isPlaying == true {
            stop()
            return
        }
        play(path: path)
    }

    func play(path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            stop()
            return
        }
        player?.delegate = nil
        player?.stop()
        do {
            let p = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
            p.delegate = self
            p.currentTime = 0
            p.prepareToPlay()
            if p.play() {
                player = p
                playingPath = path
            } else {
                player = nil
                playingPath = ""
            }
        } catch {
            NSLog("[AudioPreviewPlayer] 播放失败 %@: %@", path, error.localizedDescription)
            player = nil
            playingPath = ""
        }
    }

    func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
        playingPath = ""
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.playingPath = ""
            self.player = nil
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.playingPath = ""
            self.player = nil
        }
    }
}
