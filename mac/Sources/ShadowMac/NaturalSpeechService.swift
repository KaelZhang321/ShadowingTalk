import AppKit
import AVFoundation
import FluidAudio
import ShadowCore

/// Serialized inference worker, with a bounded in-memory WAV cache. Never plays audio.
actor NaturalSpeechRenderer {
    static let shared = NaturalSpeechRenderer()
    private var manager: KokoroAneManager?
    private var modelRoot: URL?
    private var initTask: Task<(KokoroAneManager, URL), Error>?
    private var busy = false
    private var cache: [String: Data] = [:]
    private var order: [String] = []
    private var loadGeneration = 0

    /// 启动时后台静默预热 Kokoro 模型，避免首次点击单词/例句发音按钮时等待 3–5 秒无声音响应。
    func warmUpIfAvailable() {
        guard manager == nil, initTask == nil else { return }
        let generation = loadGeneration
        let task = Task {
            try await Self.loadEngine()
        }
        initTask = task
        Task {
            do {
                let (engine, root) = try await task.value
                if self.loadGeneration == generation {
                    self.manager = engine
                    self.modelRoot = root
                }
            } catch {
                NSLog("[NaturalSpeech] 后台预热跳过（将按需回退系统语音）: %@", error.localizedDescription)
            }
            if self.loadGeneration == generation { self.initTask = nil }
        }
    }

    /// 供即时点击场景判断模型是否已预热完成；若尚未就绪则同时触发后台预热，调用方可立即用系统语音发声而不干等。
    func isReady() -> Bool {
        if manager != nil { return true }
        warmUpIfAvailable()
        return false
    }

    /// 模型下载/卸载后刷新内存中的引擎与缓存，下一次发音将按新模型目录重新加载。
    func reloadModels() {
        loadGeneration += 1
        initTask?.cancel()
        initTask = nil
        manager = nil
        modelRoot = nil
        cache.removeAll()
        order.removeAll()
    }

    private static func loadEngine() async throws -> (KokoroAneManager, URL) {
        ModelHub.offlineMode = true
        guard let root = SpeechModelStorage.activeCompleteRoot() else {
            let missing = SpeechModelStorage.missingRelativePaths(in: SpeechModelStorage.modelsRoot)
            throw NSError(domain: "NaturalSpeech", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "本地 Kokoro 语音模型尚未安装（缺少 \(missing.prefix(2).joined(separator: ", "))）。请在「设置 → 本地语音模型」下载或放置模型。"
            ])
        }
        var preload: Set<String> = ["af_heart"]
        if FileManager.default.fileExists(atPath: SpeechModelStorage.voicePackURL(in: root, voice: .michael).path) {
            preload.insert("am_michael")
        }
        let engine = KokoroAneManager(variant: .english, defaultVoice: "af_heart", directory: root)
        try await engine.initialize(preloadVoices: preload)
        return (engine, root)
    }

    private func ensureManager() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let initTask {
            let (engine, root) = try await initTask.value
            self.manager = engine
            self.modelRoot = root
            return engine
        }
        let generation = loadGeneration
        let t = Task { try await Self.loadEngine() }
        initTask = t
        do {
            let (engine, root) = try await t.value
            if generation == loadGeneration {
                self.manager = engine
                self.modelRoot = root
            }
            self.initTask = nil
            return engine
        } catch {
            self.initTask = nil
            throw error
        }
    }

    func render(_ text: String, rate: Double, voice: NeuralSpeechVoice = .heart) async throws -> Data {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NaturalSpeech", code: 2, userInfo: [NSLocalizedDescriptionKey: "Empty speech text"])
        }
        guard text.count <= 2000 else {
            throw NSError(domain: "NaturalSpeech", code: 3, userInfo: [NSLocalizedDescriptionKey: "Speech segment exceeds 2000 characters; using system voice instead of unbounded inference"])
        }
        let speed = min(1.35, max(0.55, rate / 165))
        let engine = try await ensureManager()
        let root = modelRoot ?? SpeechModelStorage.modelsRoot
        let resolvedVoice: NeuralSpeechVoice
        if voice == .heart || FileManager.default.fileExists(atPath: SpeechModelStorage.voicePackURL(in: root, voice: voice).path) {
            resolvedVoice = voice
        } else {
            resolvedVoice = .heart
        }
        let key = "\(resolvedVoice.rawValue)|\(speed)|\(text)"
        if let data = cache[key] { return data }
        while busy { try await Task.sleep(nanoseconds: 30_000_000) }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        if let data = cache[key] { return data }
        try Task.checkCancellation()
        let data = try await engine.synthesize(text: text, voice: resolvedVoice.rawValue, speed: Float(speed))
        try Task.checkCancellation()
        if data.count <= 12_000_000 {
            while !order.isEmpty && (order.count >= 24 || cache.values.reduce(0, { $0 + $1.count }) + data.count > 32_000_000) {
                cache.removeValue(forKey: order.removeFirst())
            }
            cache[key] = data; order.append(key)
        }
        return data
    }
}

/// One global playback owner. A fresh delegate per utterance prevents stale callbacks.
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
        task?.cancel(); task = nil
        playback?.stop(); playback = nil
        self.owner = nil
        let callback = cancelled; cancelled = nil
        callback?()
    }

    func speak(_ text: String, language: String = "en-US", rate: Double = 165,
               owner: UUID, onCancel: (() -> Void)? = nil, completion: @escaping () -> Void = {}) {
        stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { completion(); return }
        self.owner = owner; cancelled = onCancel
        let voice = NeuralVoicePreferences.preferred
        let token = identity.current
        let lower = language.lowercased()
        let usEnglish = lower.hasPrefix("en-us") || lower == "en"
        task = Task { [weak self] in
            let systemLanguage = SpeechPolicy.systemLanguage(text: text, language: language)
            var data: Data?
            // Kokoro 只有美式英文声线：仅 en-US 使用神经语音；en-GB 直接走系统英式声线，避免英音读成美音。
            if systemLanguage == nil && usEnglish {
                // 若 Kokoro 尚在冷启动预热中，最多等待 1.8s；超时立即回退系统语音，保证每次点击发声按钮都有即时声音响应
                let ready = await NaturalSpeechRenderer.shared.isReady()
                let timeoutNs: UInt64 = ready ? 4_500_000_000 : 1_800_000_000
                data = await Self.renderWithTimeout(text: text, rate: rate, voice: voice, timeoutNs: timeoutNs)
            }
            guard !Task.isCancelled, let self, self.identity.accepts(token) else { return }
            let session = SpeechPlayback { [weak self] in
                guard let self, self.identity.accepts(token) else { return }
                self.playback = nil; self.cancelled = nil; self.owner = nil
                completion()
            }
            self.playback = session
            session.start(text: text, language: systemLanguage ?? language, rate: rate, data: data)
        }
    }

    private nonisolated static func renderWithTimeout(text: String, rate: Double, voice: NeuralSpeechVoice, timeoutNs: UInt64) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                do {
                    return try await NaturalSpeechRenderer.shared.render(text, rate: rate, voice: voice)
                } catch is CancellationError {
                    return nil
                } catch {
                    NSLog("[NaturalSpeech] %@ unavailable; system fallback: %@", voice.rawValue, error.localizedDescription)
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNs)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

@MainActor
private final class SpeechPlayback: NSObject, AVAudioPlayerDelegate, NSSpeechSynthesizerDelegate {
    private var audio: AVAudioPlayer?
    private var synth: NSSpeechSynthesizer?
    private var completion: (() -> Void)?
    private var fallbackText: String = ""
    private var fallbackLanguage: String = "en-US"
    private var fallbackRate: Double = 165

    init(completion: @escaping () -> Void) { self.completion = completion }

    func start(text: String, language: String, rate: Double, data: Data?) {
        fallbackText = text
        fallbackLanguage = language
        fallbackRate = rate
        if let data {
            do {
                let player = try AVAudioPlayer(data: data)
                audio = player; player.delegate = self
                player.prepareToPlay()
                if player.play() { return }
                NSLog("[NaturalSpeech] AVAudioPlayer refused playback; system fallback")
            } catch { NSLog("[NaturalSpeech] WAV playback failed: %@", error.localizedDescription) }
        }
        startSystemSpeech(text: text, language: language, rate: rate)
    }

    private func startSystemSpeech(text: String, language: String, rate: Double) {
        audio?.delegate = nil; audio?.stop(); audio = nil
        let speech = NSSpeechSynthesizer()
        synth = speech; speech.delegate = self
        if let voice = Self.preferredSystemVoice(for: language) { speech.setVoice(voice) }
        speech.rate = Float(rate)
        if !speech.startSpeaking(text) {
            // 指定语音失败时退回系统默认语音重试一次，防止静默吞掉
            let fallback = NSSpeechSynthesizer()
            synth = fallback; fallback.delegate = self
            fallback.rate = Float(rate)
            if let voice = Self.preferredSystemVoice(for: language) { fallback.setVoice(voice) }
            if !fallback.startSpeaking(text) { finish() }
        }
    }

    /// 从系统语音中挑选现代可懂度高的声线，排除 macOS 老式 Eloquence / 趣味音效声线（如 Albert、Bad News、Bubbles）。
    private static func preferredSystemVoice(for language: String) -> NSSpeechSynthesizer.VoiceName? {
        let normalized = language.replacingOccurrences(of: "-", with: "_").lowercased()
        let localePrefix = (normalized == "en" || normalized.isEmpty) ? "en_us" : normalized
        let preferredNames: [String: Set<String>] = [
            "en_us": ["samantha", "ava", "zoe", "allison", "evan", "nathan", "tom", "susan", "alex", "joanna", "matthew"],
            "en_gb": ["daniel", "serena", "kate", "oliver", "arthur", "martha", "tessa", "moira"],
        ]
        let noveltyTokens = ["albert", "badnews", "bad news", "bahh", "bells", "boing", "bubbles", "cellos", "deranged", "fred", "goodnews", "good news", "hysterical", "jester", "junior", "kathy", "organ", "princess", "ralph", "trinoids", "whisper", "wobble", "zarvox", "superstar"]
        let preferred = preferredNames[localePrefix] ?? []
        var best: (score: Int, voice: NSSpeechSynthesizer.VoiceName)?
        var firstNormal: NSSpeechSynthesizer.VoiceName?
        for voice in NSSpeechSynthesizer.availableVoices {
            let attrs = NSSpeechSynthesizer.attributes(forVoice: voice)
            let locale = ((attrs[.localeIdentifier] as? String) ?? "").replacingOccurrences(of: "-", with: "_").lowercased()
            guard locale.hasPrefix(localePrefix) else { continue }
            let id = voice.rawValue.lowercased()
            let name = ((attrs[.name] as? String) ?? "").lowercased()
            let baseName = name.split(separator: " ").first.map(String.init) ?? name
            let isNovelty = id.contains("speech.synthesis.voice") || noveltyTokens.contains(where: { name.contains($0) || id.contains($0) })
            let isEloquence = id.contains("eloquence")
            if isNovelty { continue }
            if firstNormal == nil { firstNormal = voice }
            var score = 0
            if id.contains("com.apple.voice.") { score += 50 }
            if id.contains("premium") { score += 30 }
            else if id.contains("enhanced") { score += 22 }
            else if id.contains("compact") { score += 16 }
            if isEloquence { score -= 25 } else { score += 15 }
            if preferred.contains(baseName) || preferred.contains(where: { name.hasPrefix($0) }) { score += 40 }
            if locale == localePrefix { score += 5 }
            if best == nil || score > best!.score { best = (score, voice) }
        }
        return best?.voice ?? firstNormal
    }

    func stop() {
        completion = nil
        audio?.delegate = nil; audio?.stop()
        synth?.delegate = nil; synth?.stopSpeaking()
    }

    private func finish() { let callback = completion; completion = nil; callback?() }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.audio === player else { return }
            if !flag {
                self.startSystemSpeech(text: self.fallbackText, language: self.fallbackLanguage, rate: self.fallbackRate)
                return
            }
            self.finish()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.audio === player else { return }
            NSLog("[NaturalSpeech] AVAudioPlayer decode error; system fallback: %@", error?.localizedDescription ?? "unknown")
            self.startSystemSpeech(text: self.fallbackText, language: self.fallbackLanguage, rate: self.fallbackRate)
        }
    }

    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor [weak self] in self?.finish() }
    }
}
