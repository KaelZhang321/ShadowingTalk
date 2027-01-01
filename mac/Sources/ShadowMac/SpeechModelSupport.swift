import Foundation
import FluidAudio
import ShadowCore

// MARK: - 本地神经语音模型配置（Kokoro / CoreML，离线推理）

enum NeuralSpeechVoice: String, CaseIterable, Identifiable {
    case heart = "af_heart"
    case michael = "am_michael"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .heart: return "Heart · 自然女声"
        case .michael: return "Michael · 自然男声"
        }
    }

    var shortName: String {
        switch self {
        case .heart: return "Heart · 女声"
        case .michael: return "Michael · 男声"
        }
    }
}

enum NeuralVoicePreferences {
    static let key = "shadow.speech.neuralVoice"

    static var preferred: NeuralSpeechVoice {
        get {
            let raw = AppSettings.string(key, default: NeuralSpeechVoice.heart.rawValue)
            return NeuralSpeechVoice(rawValue: raw) ?? .heart
        }
        set { AppSettings.set(newValue.rawValue, forKey: key) }
    }
}

enum SpeechModelStorage {
    static let modelsRootName = "Kokoro-v1.0"

    /// 模型文件位于 `root/kokoro-82m-coreml/ANE/...` 与 `root/kokoro/...`；这里列出离线推理的最小完整集合。
    static var requiredRelativePaths: [String] {
        ModelNames.KokoroAne.requiredModels.union(["af_heart.bin", ModelNames.KokoroAne.vocoderFloat32])
            .map { "kokoro-82m-coreml/ANE/" + $0 }
            + ModelNames.G2P.requiredModels.map { "kokoro/" + $0 }
            + ["kokoro/us_lexicon_cache.json"]
    }

    static var modelsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing/Models/\(modelsRootName)", isDirectory: true)
    }

    static var legacyRoots: [URL] {
        var roots: [URL] = []
        if let env = ProcessInfo.processInfo.environment["SHADOW_KOKORO_MODELS"], !env.isEmpty {
            roots.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        roots.append(support.appendingPathComponent("Nexus/Assets/\(modelsRootName)", isDirectory: true))
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        roots.append(cache.appendingPathComponent("ParrotShadowing/\(modelsRootName)", isDirectory: true))
        return roots
    }

    static func missingRelativePaths(in root: URL) -> [String] {
        requiredRelativePaths.filter { path in
            !FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
        }
    }

    static func isComplete(_ root: URL) -> Bool {
        missingRelativePaths(in: root).isEmpty
    }

    /// 新模型目录优先；其次兼容用户先前放在 Nexus / Caches / 环境变量中的本地模型。
    static func activeCompleteRoot() -> URL? {
        if isComplete(modelsRoot) { return modelsRoot }
        return legacyRoots.first(where: isComplete)
    }

    static func voicePackURL(in root: URL, voice: NeuralSpeechVoice) -> URL {
        root.appendingPathComponent("kokoro-82m-coreml/ANE/\(voice.rawValue).bin")
    }

    static func directorySize(_ root: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    static func formatBytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: count)
    }
}
