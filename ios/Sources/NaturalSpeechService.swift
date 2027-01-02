import AVFoundation
import Combine
import FluidAudio
import Foundation

/// Renders English neural speech offline with the bundled Kokoro CoreML assets.
/// On iOS versions where the vendor reports untreatable CoreML/BNNS crashes we
/// deliberately refuse to initialize the engine and fall back to system TTS.
actor NaturalSpeechRenderer {
    static let shared = NaturalSpeechRenderer()
    private var manager: KokoroAneManager?
    private var modelRoot: URL?
    private var initTask: Task<(KokoroAneManager, URL), Error>?
    private var busy = false
    private var cache: [String: Data] = [:]
    private var order: [String] = []
    private var loadGeneration = 0
    private let maxCacheEntries = 24
    private let maxCacheBytes = 32 * 1024 * 1024

    func warmUpIfAvailable() async {
        guard manager == nil else { return }
        if NeuralSpeechSafety.isCrashProne() { return }
        let generation = loadGeneration
        do {
            let engine = try await ensureManager()
            if generation == loadGeneration {
                manager = engine
                modelRoot = SpeechModelStorage.activeCompleteRoot()
            }
        } catch {
            NSLog("[NaturalSpeech] warmup skipped: %@", error.localizedDescription)
        }
    }

    func isReady() async -> Bool {
        if manager != nil { return true }
        await warmUpIfAvailable()
        return manager != nil
    }

    func reloadModels() {
        loadGeneration &+= 1
        initTask?.cancel()
        initTask = nil
        if let old = manager {
            Task { await old.cleanup() }
        }
        manager = nil
        modelRoot = nil
        cache.removeAll()
        order.removeAll()
    }

    func render(_ text: String, rate: Int, voice: NeuralSpeechVoice) async throws -> Data {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw NSError(domain: "NaturalSpeech", code: 2, userInfo: [NSLocalizedDescriptionKey: "待朗读文本为空。"])
        }
        guard value.count <= 2000 else {
            throw NSError(domain: "NaturalSpeech", code: 3, userInfo: [NSLocalizedDescriptionKey: "文本过长，转用系统语音。"])
        }
        let speed = min(1.35, max(0.55, Double(rate) / 165.0))
        let engine = try await ensureManager()
        let resolvedVoice = resolveVoice(voice)
        let key = "\(resolvedVoice.rawValue)|\(speed)|\(value)"
        if let cached = cache[key] {
            return cached
        }
        while busy {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        let data = try await engine.synthesize(text: value, voice: resolvedVoice.rawValue, speed: Float(speed))
        try Task.checkCancellation()
        if data.count <= 12 * 1024 * 1024 {
            cache[key] = data
            order.append(key)
            while order.count > maxCacheEntries || cache.values.reduce(0, { $0 + $1.count }) > maxCacheBytes, let first = order.first {
                order.removeFirst()
                cache.removeValue(forKey: first)
            }
        }
        return data
    }

    private func resolveVoice(_ voice: NeuralSpeechVoice) -> NeuralSpeechVoice {
        guard let root = modelRoot else { return .heart }
        if voice == .heart || FileManager.default.fileExists(atPath: SpeechModelStorage.voicePackURL(root: root, voice: voice).path) {
            return voice
        }
        return .heart
    }

    private func ensureManager() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let initTask { return try await initTask.value.0 }
        let generation = loadGeneration
        let task = Task { try await self.loadEngine() }
        initTask = task
        do {
            let (engine, root) = try await task.value
            if generation == loadGeneration {
                manager = engine
                modelRoot = root
            }
            initTask = nil
            return engine
        } catch {
            initTask = nil
            throw error
        }
    }

    private func loadEngine() async throws -> (KokoroAneManager, URL) {
        guard !NeuralSpeechSafety.isCrashProne() else {
            throw NSError(domain: "NaturalSpeech", code: 4, userInfo: [NSLocalizedDescriptionKey: NeuralSpeechSafety.warning ?? "当前 iOS 版本存在 Kokoro Core ML 已知崩溃风险，已使用系统语音回退。"])
        }
        guard let root = SpeechModelStorage.activeCompleteRoot() else {
            let missing = SpeechModelStorage.missingRelativePaths(in: SpeechModelStorage.modelsRoot)
            let hint = missing.isEmpty ? "模型尚未安装" : "缺少 \(missing.prefix(2).joined(separator: ", "))"
            throw NSError(domain: "NaturalSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "本地 Kokoro 语音模型尚未安装（\(hint)）。请在「我的 → 本地语音模型」下载。"])
        }
        ModelHub.offlineMode = true
        var preload: Set<String> = [NeuralSpeechVoice.heart.rawValue]
        if FileManager.default.fileExists(atPath: SpeechModelStorage.voicePackURL(root: root, voice: .michael).path) {
            preload.insert(NeuralSpeechVoice.michael.rawValue)
        }
        let engine = KokoroAneManager(variant: .english, defaultVoice: NeuralSpeechVoice.heart.rawValue, directory: root)
        try await engine.initialize(preloadVoices: preload)
        return (engine, root)
    }
}

@MainActor
final class NaturalSpeechService {
    static let shared = NaturalSpeechService()
    private var identity = SpeechRequestIdentity()
    private var task: Task<Void, Never>?
    private var playback: SpeechPlayback?
    private var cancelled: (() -> Void)?
    private var owner: UUID?

    func stop(owner: UUID? = nil) {
        if let owner, owner != self.owner { return }
        identity.invalidate()
        task?.cancel()
        task = nil
        playback?.stop()
        playback = nil
        let callback = cancelled
        cancelled = nil
        self.owner = nil
        callback?()
    }

    func speak(
        _ text: String,
        language: String = "en-US",
        rate: Int = 165,
        owner: UUID,
        onCancel: (() -> Void)? = nil,
        completion: @escaping () -> Void = {}
    ) {
        stop()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { completion(); return }
        self.owner = owner
        cancelled = onCancel
        let token = identity.current
        let selectedVoice = NeuralVoicePreferences.preferred
        let systemLanguage = SpeechPolicy.systemLanguage(text: value, language: language)
        let lower = language.lowercased()
        let usEnglish = lower.hasPrefix("en-us") || lower == "en"
        let canUseNeural = systemLanguage == nil && usEnglish && !NeuralSpeechSafety.isCrashProne()

        task = Task { @MainActor [weak self] in
            var data: Data?
            if canUseNeural {
                let ready = await NaturalSpeechRenderer.shared.isReady()
                let timeout: UInt64 = ready ? 4_500_000_000 : 1_800_000_000
                data = await Self.renderWithTimeout(text: value, rate: rate, voice: selectedVoice, timeoutNanoseconds: timeout)
            }
            guard let self, !Task.isCancelled, self.identity.accepts(token) else { return }
            let session = SpeechPlayback { [weak self] in
                guard let self else { return }
                self.playback = nil
                self.cancelled = nil
                self.owner = nil
                completion()
            }
            self.playback = session
            session.start(text: value, language: systemLanguage ?? language, rate: rate, data: data)
        }
    }

    private static func renderWithTimeout(text: String, rate: Int, voice: NeuralSpeechVoice, timeoutNanoseconds: UInt64) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                do {
                    return try await NaturalSpeechRenderer.shared.render(text, rate: rate, voice: voice)
                } catch {
                    NSLog("[NaturalSpeech] render unavailable; system fallback: %@", error.localizedDescription)
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }
}

@MainActor
private final class SpeechPlayback: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private var audio: AVAudioPlayer?
    private var synthesizer: AVSpeechSynthesizer?
    private let completion: () -> Void
    private var fallbackText = ""
    private var fallbackLanguage = "en-US"
    private var fallbackRate = 165
    private var finished = false

    init(completion: @escaping () -> Void) {
        self.completion = completion
        super.init()
    }

    func start(text: String, language: String, rate: Int, data: Data?) {
        fallbackText = text
        fallbackLanguage = language
        fallbackRate = rate
        if let data, let player = try? AVAudioPlayer(data: data) {
            audio = player
            player.delegate = self
            player.prepareToPlay()
            if player.play() { return }
            audio = nil
        }
        startSystemSpeech()
    }

    private func startSystemSpeech() {
        let utterance = AVSpeechUtterance(string: fallbackText)
        utterance.voice = preferredVoice(for: fallbackLanguage)
        let scale = max(0.55, min(1.35, Double(fallbackRate) / 165.0))
        utterance.rate = Float(max(0.3, min(0.65, 0.45 * scale)))
        let synth = AVSpeechSynthesizer()
        synth.delegate = self
        synthesizer = synth
        synth.speak(utterance)
    }

    private func preferredVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.caseInsensitiveCompare(language) == .orderedSame ||
            $0.language.lowercased().hasPrefix(language.lowercased())
        }
        let ranked = voices.sorted { lhs, rhs in
            func score(_ voice: AVSpeechSynthesisVoice) -> Int {
                switch voice.quality {
                case .premium: return 3
                case .enhanced: return 2
                case .default: return 1
                @unknown default: return 0
                }
            }
            return score(lhs) > score(rhs)
        }
        return ranked.first ?? AVSpeechSynthesisVoice(language: language)
    }

    func stop() {
        if finished { return }
        finished = true
        audio?.stop()
        audio?.delegate = nil
        audio = nil
        if let synthesizer {
            synthesizer.stopSpeaking(at: .immediate)
            synthesizer.delegate = nil
            self.synthesizer = nil
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        audio?.stop()
        audio?.delegate = nil
        audio = nil
        synthesizer?.delegate = nil
        synthesizer = nil
        completion()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if flag {
                self.finish()
            } else {
                self.audio = nil
                self.startSystemSpeech()
            }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.audio?.delegate = nil
            self.audio = nil
            self.startSystemSpeech()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finish() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finish() }
    }
}
