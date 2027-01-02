import AVFoundation
import Combine
import MediaPlayer

extension Notification.Name {
    static let playerRemotePlay = Notification.Name("player.remote.play")
    static let playerRemotePause = Notification.Name("player.remote.pause")
    static let playerRemoteNext = Notification.Name("player.remote.next")
    static let playerRemotePrevious = Notification.Name("player.remote.previous")
}

/// High-frequency playback clock isolated from PlayerModel so 10Hz ticks only re-render leaf views.
@MainActor final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
}

@MainActor final class PlayerModel: ObservableObject {
    static let speeds: [Double] = [0.5, 0.75, 0.85, 1.0, 1.1, 1.25]
    let player = AVPlayer()
    let clock = PlaybackClock()

    @Published var playing = false
    @Published var paused = false
    @Published var error: String?
    @Published var completed = false
    @Published var completedFullPass = false
    @Published var speed: Double = 1.0
    @Published var interruptions = 0
    @Published var isLooping = false
    @Published var loopCompletions = 0

    var position: Double {
        get { clock.position }
        set { clock.position = newValue }
    }

    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var remoteTokens: [Any] = []
    private var rangeStart: Double = 0
    private var rangeEnd: Double?
    private var fullPass = false
    private var loop = false
    private var generation: UInt64 = 0
    private var seeking = false
    private var audioSessionActive = false
    private var nowPlayingTitle = ""
    private var nowPlayingSubtitle = ""
    private var nowPlayingDuration: Double = 0
    private var lastNowPlayingUpdate: Double = -1

    init() {
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.handleInterruption(note) }
        }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.handleRouteChange(note) }
        }
        configureRemoteCommands()
    }

    func configureNowPlaying(title: String, subtitle: String, duration: Double) {
        nowPlayingTitle = title; nowPlayingSubtitle = subtitle; nowPlayingDuration = duration
        refreshNowPlaying(force: true)
    }
    func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
    private func refreshNowPlaying(force: Bool = false) {
        guard force || abs(clock.position - lastNowPlayingUpdate) >= 0.5 else { return }
        lastNowPlayingUpdate = clock.position
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPMediaItemPropertyArtist: nowPlayingSubtitle,
            MPMediaItemPropertyPlaybackDuration: nowPlayingDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? speed : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        remoteTokens.append(center.playCommand.addTarget { _ in
            NotificationCenter.default.post(name: .playerRemotePlay, object: nil); return .success
        })
        remoteTokens.append(center.pauseCommand.addTarget { _ in
            NotificationCenter.default.post(name: .playerRemotePause, object: nil); return .success
        })
        remoteTokens.append(center.nextTrackCommand.addTarget { _ in
            NotificationCenter.default.post(name: .playerRemoteNext, object: nil); return .success
        })
        remoteTokens.append(center.previousTrackCommand.addTarget { _ in
            NotificationCenter.default.post(name: .playerRemotePrevious, object: nil); return .success
        })
    }
    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw), type == .began else { return }
        pauseForSystemInterruption()
    }
    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw), reason == .oldDeviceUnavailable else { return }
        pauseForSystemInterruption()
    }
    func invalidateAudioSession() {
        audioSessionActive = false
    }

    private func ensureAudioSession() throws {
        guard !audioSessionActive else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        audioSessionActive = true
    }

    private func pauseForSystemInterruption() {
        audioSessionActive = false
        guard playing || seeking else { return }
        if seeking {
            stop()
            clock.position = rangeStart
        } else {
            pause()
        }
        interruptions &+= 1
        refreshNowPlaying(force: true)
    }
    private func observePlayback(generation expected: UInt64, item: AVPlayerItem) {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == expected, !self.seeking, self.playing else { return }
                let seconds = self.player.currentTime().seconds
                self.clock.position = seconds.isFinite ? seconds : 0
                self.refreshNowPlaying()
                if self.playing, let end = self.rangeEnd, self.clock.position >= end {
                    self.finish(generation: expected)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finish(generation: expected) }
        }
    }
    private func finish(generation expected: UInt64) {
        guard generation == expected, playing, !seeking else { return }
        if loop && !fullPass {
            loopCompletions &+= 1
            restartLoop(generation: expected)
            return
        }
        let finishedFullPass = fullPass
        stop()
        completedFullPass = finishedFullPass
        completed = true
        refreshNowPlaying(force: true)
    }
    private func restartLoop(generation expected: UInt64) {
        let start = rangeStart
        seeking = true
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.generation == expected else { return }
                self.seeking = false
                guard finished else { self.error = "循环定位失败，请重试。"; self.stop(); return }
                self.clock.position = start
                if self.playing { self.player.playImmediately(atRate: Float(self.speed)) }
            }
        }
    }
    func load(_ url: URL?) {
        stop()
        guard let url else { player.replaceCurrentItem(with: nil); return }
        let item = AVPlayerItem(url: url)
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .failed {
                Task { @MainActor in self?.error = "媒体无法播放，请检查文件格式或重新下载。"; self?.stop() }
            }
        }
        player.replaceCurrentItem(with: item)
    }
    func play(from start: Double, to end: Double?, full: Bool, loop: Bool = false) {
        guard let item = player.currentItem else {
            stop()
            error = "没有可播放的本地媒体。"
            return
        }
        do {
            try ensureAudioSession()
        } catch {
            stop()
            self.error = "音频会话无法启动：\(error.localizedDescription)"
            return
        }
        // Seamless transition without toggling `playing` false -> true (eliminates double-hitch & IPC churn).
        generation &+= 1
        let expected = generation
        player.currentItem?.cancelPendingSeeks()
        if let observer { player.removeTimeObserver(observer); self.observer = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }

        if loopCompletions != 0 { loopCompletions = 0 }
        if completed { completed = false }
        if completedFullPass { completedFullPass = false }
        let targetStart = max(0, start)
        rangeStart = targetStart
        rangeEnd = end
        fullPass = full
        let nextLoop = loop && !full
        self.loop = nextLoop
        if isLooping != nextLoop { isLooping = nextLoop }
        if paused { paused = false }
        if !playing { playing = true }
        // Immediately snap clock to new sentence start so subtitle & slider never flash stale timestamps.
        clock.position = targetStart
        seeking = true

        let tol = CMTime(seconds: 0.015, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: targetStart, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.generation == expected, self.player.currentItem === item else { return }
                self.seeking = false
                guard finished else {
                    self.error = "播放定位未完成，请重试。"
                    self.stop()
                    return
                }
                self.clock.position = targetStart
                self.observePlayback(generation: expected, item: item)
                self.player.playImmediately(atRate: Float(self.speed))
                self.refreshNowPlaying(force: true)
            }
        }
    }

    /// Seek interactively within the active range (clamped safely to [rangeStart, rangeEnd]).
    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let clamped: Double
        if let end = rangeEnd {
            clamped = min(max(seconds, rangeStart), max(rangeStart, end - 0.05))
        } else {
            clamped = max(rangeStart, seconds)
        }
        let wasPlaying = playing
        seeking = true
        let expected = generation
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.generation == expected else { return }
                self.seeking = false
                guard finished else { return }
                self.clock.position = clamped
                if wasPlaying && self.playing {
                    self.player.playImmediately(atRate: Float(self.speed))
                }
                self.refreshNowPlaying(force: true)
            }
        }
    }

    func setSpeed(_ value: Double) {
        guard Self.speeds.contains(value) else { return }
        speed = value
        if playing { player.rate = Float(value) }
        refreshNowPlaying(force: true)
    }
    func setLoop(_ value: Bool) {
        loop = value && !fullPass
        isLooping = loop
    }
    func pause() {
        guard playing else { return }
        if seeking {
            generation &+= 1
            player.currentItem?.cancelPendingSeeks()
            seeking = false
        }
        player.pause()
        playing = false
        paused = true
        refreshNowPlaying(force: true)
    }
    func resume() {
        guard paused, let item = player.currentItem else { return }
        if seeking {
            generation &+= 1
            player.currentItem?.cancelPendingSeeks()
            seeking = false
        }
        let currentSec = player.currentTime().seconds
        let needsSeek = !currentSec.isFinite || abs(currentSec - clock.position) > 0.35 || observer == nil
        if needsSeek {
            play(from: clock.position, to: rangeEnd, full: fullPass, loop: loop)
            return
        }
        do {
            try ensureAudioSession()
        } catch { self.error = "音频会话无法启动：\(error.localizedDescription)"; return }
        paused = false
        playing = true
        player.playImmediately(atRate: Float(speed))
        refreshNowPlaying(force: true)
    }
    func stop() {
        generation &+= 1
        seeking = false
        if playing { playing = false }
        if paused { paused = false }
        loop = false
        if isLooping { isLooping = false }
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        if let observer { player.removeTimeObserver(observer); self.observer = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        refreshNowPlaying(force: true)
    }
    deinit {
        if let observer { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        let center = MPRemoteCommandCenter.shared()
        for token in remoteTokens { center.playCommand.removeTarget(token); center.pauseCommand.removeTarget(token); center.nextTrackCommand.removeTarget(token); center.previousTrackCommand.removeTarget(token) }
    }
}
