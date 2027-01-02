import AVFoundation
import Combine
import FluidAudio
import Foundation
import SwiftUI

enum SpeechPolicy {
    /// Returns a forced system language for non-English text, or nil for English neural TTS.
    static func systemLanguage(text: String, language: String) -> String? {
        if language.lowercased().hasPrefix("zh") { return "zh-CN" }
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja-JP" }
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko-KR" }
        if text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0x20000...0x2FA1F).contains($0.value) }) { return "zh-CN" }
        return language.lowercased().hasPrefix("en") ? nil : language
    }
}

struct SpeechRequestIdentity {
    private(set) var current = UUID()
    @discardableResult mutating func invalidate() -> UUID {
        current = UUID()
        return current
    }
    func accepts(_ token: UUID) -> Bool { current == token }
}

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
        guard let raw = UserDefaults.standard.string(forKey: key), let value = NeuralSpeechVoice(rawValue: raw) else {
            return .heart
        }
        return value
    }
    static func set(_ voice: NeuralSpeechVoice) {
        UserDefaults.standard.set(voice.rawValue, forKey: key)
    }
}

enum NeuralSpeechSafety {
    /// Matches FluidAudio's documented crash-prone OS lines for Kokoro Core ML.
    static func isCrashProne(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        if version.majorVersion >= 27 { return true }
        if version.majorVersion == 26 && version.minorVersion >= 4 { return true }
        return false
    }
    static var warning: String? {
        guard isCrashProne() else { return nil }
        return "当前 iOS 版本（\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)）存在 Kokoro Core ML 已知崩溃风险，已自动使用系统语音回退；模型仍可下载，待系统版本修复后启用。"
    }
}

enum SpeechModelStorage {
    static let modelsRootName = "Kokoro-v1.0"

    static var supportRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing", isDirectory: true)
    }
    static var modelsRoot: URL {
        supportRoot.appendingPathComponent("Models", isDirectory: true).appendingPathComponent(modelsRootName, isDirectory: true)
    }
    static var legacyRoots: [URL] {
        var roots: [URL] = []
        if let env = ProcessInfo.processInfo.environment["SHADOW_KOKORO_MODELS"], !env.isEmpty {
            roots.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        roots.append(supportRoot.appendingPathComponent("Nexus/Assets", isDirectory: true).appendingPathComponent(modelsRootName, isDirectory: true))
        roots.append(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing", isDirectory: true)
            .appendingPathComponent(modelsRootName, isDirectory: true))
        return roots
    }

    static var requiredRelativePaths: [String] {
        let ane = ModelNames.KokoroAne.requiredModels.union(["af_heart.bin", ModelNames.KokoroAne.vocoderFloat32])
            .map { "kokoro-82m-coreml/ANE/\($0)" }
        let g2p = ModelNames.G2P.requiredModels.map { "kokoro/\($0)" }
        return ane + g2p + ["kokoro/us_lexicon_cache.json"]
    }

    static func missingRelativePaths(in root: URL) -> [String] {
        requiredRelativePaths.filter { relative in
            !FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
        }
    }
    static func isComplete(_ root: URL) -> Bool {
        missingRelativePaths(in: root).isEmpty
    }
    static func activeCompleteRoot() -> URL? {
        if let env = ProcessInfo.processInfo.environment["SHADOW_KOKORO_MODELS"], !env.isEmpty {
            let root = URL(fileURLWithPath: env, isDirectory: true)
            if isComplete(root) { return root }
        }
        if isComplete(modelsRoot) { return modelsRoot }
        if let legacy = legacyRoots.first(where: { isComplete($0) }) { return legacy }
        return nil
    }
    static func voicePackURL(root: URL, voice: NeuralSpeechVoice) -> URL {
        root.appendingPathComponent("kokoro-82m-coreml/ANE/\(voice.rawValue).bin")
    }
    static func directorySize(_ root: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

enum LocalSpeechModelPhase: Equatable {
    case notInstalled
    case downloading(progress: Int)
    case verifying
    case ready(bytes: Int64, verified: Bool)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .downloading, .verifying: return true
        default: return false
        }
    }
    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

@MainActor
final class LocalSpeechModelManager: ObservableObject {
    static let shared = LocalSpeechModelManager()

    @Published private(set) var phase: LocalSpeechModelPhase = .notInstalled
    @Published private(set) var statusDetail = ""
    @Published private(set) var activeDirectory: URL?
    @Published private(set) var isUsingLegacyDirectory = false

    let directory = SpeechModelStorage.modelsRoot
    private var downloadTask: Task<Void, Never>?
    private var manifestURL: URL { directory.appendingPathComponent("shadow-installation.json") }

    private init() { refresh() }

    func refresh() {
        guard downloadTask == nil else { return }
        if let root = SpeechModelStorage.activeCompleteRoot() {
            activeDirectory = root
            isUsingLegacyDirectory = root != directory
            let bytes = SpeechModelStorage.directorySize(root)
            let verified = FileManager.default.fileExists(atPath: root.appendingPathComponent("shadow-installation.json").path) && !isUsingLegacyDirectory
            phase = .ready(bytes: bytes, verified: verified)
            statusDetail = "本地 Kokoro 模型已安装 · \(SpeechModelStorage.formatBytes(bytes))\(verified ? " · 已校验" : "")"
        } else {
            activeDirectory = nil
            isUsingLegacyDirectory = false
            phase = .notInstalled
            statusDetail = "尚未下载；当前使用系统语音回退"
        }
    }

    func startDownload() {
        guard downloadTask == nil else { return }
        if phase.isReady && !isUsingLegacyDirectory { return }
        phase = .downloading(progress: 0)
        statusDetail = "正在准备语音资源…"
        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                let previousOffline = ModelHub.offlineMode
                ModelHub.offlineMode = false
                defer { ModelHub.offlineMode = previousOffline }

                try await KokoroAneResourceDownloader.ensureModels(directory: self.directory) { [weak self] progress in
                    let percent = min(100, max(0, Int(progress.fractionCompleted * 100)))
                    Task { @MainActor [weak self] in
                        self?.applyProgress(percent)
                    }
                }
                try Task.checkCancellation()
                try await KokoroAneResourceDownloader.ensureG2PAssets(directory: self.directory)
                _ = await KokoroAneResourceDownloader.ensureEnglishLexicon(directory: self.directory)
                try Task.checkCancellation()
                let repoDir = self.directory.appendingPathComponent("kokoro-82m-coreml/ANE", isDirectory: true)
                for voice in NeuralSpeechVoice.allCases {
                    try await KokoroAneResourceDownloader.ensureVoicePack(voice.rawValue, repoDirectory: repoDir)
                }
                try Task.checkCancellation()
                self.phase = .verifying
                self.statusDetail = "正在校验模型文件…"
                let missing = SpeechModelStorage.missingRelativePaths(in: self.directory)
                guard missing.isEmpty else {
                    throw NSError(domain: "LocalSpeechModel", code: 1, userInfo: [NSLocalizedDescriptionKey: "模型文件不完整：缺少 \(missing.prefix(3).joined(separator: ", "))"])
                }
                var verified = false
                if !NeuralSpeechSafety.isCrashProne() {
                    let engine = KokoroAneManager(variant: .english, defaultVoice: "af_heart", directory: self.directory)
                    try await engine.initialize(preloadVoices: Set(NeuralSpeechVoice.allCases.map(\.rawValue)))
                    await engine.cleanup()
                    verified = true
                }
                try Task.checkCancellation()
                let bytes = SpeechModelStorage.directorySize(self.directory)
                let manifest: [String: Any] = [
                    "formatVersion": 1,
                    "verifiedAt": ISO8601DateFormatter().string(from: Date()),
                    "byteCount": bytes,
                    "verified": verified
                ]
                if let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]) {
                    try? data.write(to: self.manifestURL, options: .atomic)
                }
                self.activeDirectory = self.directory
                self.isUsingLegacyDirectory = false
                self.phase = .ready(bytes: bytes, verified: verified)
                self.statusDetail = verified
                    ? "本地神经语音已就绪（CoreML 离线）· \(SpeechModelStorage.formatBytes(bytes)) · 已校验"
                    : "模型已下载 · \(SpeechModelStorage.formatBytes(bytes)) · 当前 iOS 版本使用系统语音回退"
                if !NeuralSpeechSafety.isCrashProne() {
                    await NaturalSpeechRenderer.shared.reloadModels()
                    await NaturalSpeechRenderer.shared.warmUpIfAvailable()
                }
            } catch is CancellationError {
                self.phase = .notInstalled
                self.statusDetail = "已取消下载；当前使用系统语音回退"
            } catch {
                self.phase = .failed(error.localizedDescription)
                self.statusDetail = "下载或校验失败：\(error.localizedDescription)"
            }
            self.downloadTask = nil
            self.objectWillChange.send()
        }
    }

    private func applyProgress(_ percent: Int) {
        guard case .downloading = phase else { return }
        phase = .downloading(progress: max(phaseProgress, percent))
        statusDetail = "正在下载语音模型 \(max(phaseProgress, percent))%…"
    }
    private var phaseProgress: Int {
        if case .downloading(let value) = phase { return value }
        return 0
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func uninstall() {
        downloadTask?.cancel()
        downloadTask = nil
        try? FileManager.default.removeItem(at: directory)
        activeDirectory = nil
        isUsingLegacyDirectory = false
        phase = .notInstalled
        statusDetail = "模型已移除；当前使用系统语音回退"
        Task { await NaturalSpeechRenderer.shared.reloadModels() }
    }
}

struct LocalSpeechModelSection: View {
    @StateObject private var manager = LocalSpeechModelManager.shared
    @AppStorage(NeuralVoicePreferences.key) private var selectedVoiceRaw = NeuralSpeechVoice.heart.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                iconTile
                VStack(alignment: .leading, spacing: 4) {
                    Text("本地神经语音模型").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                    Text(manager.statusDetail.isEmpty ? "尚未下载；当前使用系统语音回退" : manager.statusDetail)
                        .font(.caption).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let warning = NeuralSpeechSafety.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundStyle(Brand.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("神经语音音色", selection: $selectedVoiceRaw) {
                ForEach(NeuralSpeechVoice.allCases) { voice in
                    Text(voice.shortName).tag(voice.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedVoiceRaw) { _, value in
                if let voice = NeuralSpeechVoice(rawValue: value) { NeuralVoicePreferences.set(voice) }
            }
            switch manager.phase {
            case .downloading(let progress):
                ProgressView(value: Double(progress), total: 100).tint(Brand.green)
            case .verifying:
                ProgressView().controlSize(.small).tint(Brand.green)
            default:
                EmptyView()
            }
            HStack(spacing: 10) {
                if manager.phase.isBusy {
                    Button("取消下载") { manager.cancelDownload() }.buttonStyle(SecondaryButtonStyle())
                } else if manager.phase.isReady {
                    Button("移除模型") { manager.uninstall() }.buttonStyle(SecondaryButtonStyle())
                    Button("重新检查") { manager.refresh() }.buttonStyle(GhostButtonStyle())
                } else {
                    Button("下载语音模型") { manager.startDownload() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            Text("Kokoro-82M CoreML 离线语音模型（Heart / Michael）；下载需要网络，下载后离线可用。未安装时自动回退系统英语语音。")
                .font(.caption2).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Brand.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
    }

    private var iconTile: some View {
        Image(systemName: "waveform.badge.mic")
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.green)
            .frame(width: 36, height: 36)
            .background(Brand.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
