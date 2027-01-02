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
    static let experimentalKey = "shadow.speech.allowExperimentalOS27"
    static let inFlightKey = "shadow.speech.kokoroInFlight"
    static let circuitTrippedKey = "shadow.speech.kokoroCircuitTripped"

    /// Matches FluidAudio's documented crash-prone OS lines for Kokoro Core ML.
    static func isCrashProne(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        if version.majorVersion >= 27 { return true }
        if version.majorVersion == 26 && version.minorVersion >= 4 { return true }
        return false
    }

    static var isExperimentalEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: experimentalKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: experimentalKey)
            if newValue {
                UserDefaults.standard.set(false, forKey: circuitTrippedKey)
            }
        }
    }

    static var didTripCircuitBreaker: Bool {
        UserDefaults.standard.bool(forKey: circuitTrippedKey)
    }

    /// True when Kokoro Core ML synthesis is allowed to run (always on safe OS; opt-in with crash breaker on iOS 26.4+/27).
    static var canRunKokoro: Bool {
        !isCrashProne() || isExperimentalEnabled
    }

    /// Detects if a prior uncatchable native crash occurred inside Kokoro Core ML and trips the circuit breaker.
    static func checkCrashGuardOnLaunch() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: inFlightKey) {
            defaults.set(false, forKey: inFlightKey)
            defaults.set(false, forKey: experimentalKey)
            defaults.set(true, forKey: circuitTrippedKey)
        }
    }

    static func beginKokoroOperation() {
        UserDefaults.standard.set(true, forKey: inFlightKey)
    }

    static func endKokoroOperation() {
        UserDefaults.standard.set(false, forKey: inFlightKey)
    }

    static var warning: String? {
        guard isCrashProne() else { return nil }
        let ver = "\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)"
        if didTripCircuitBreaker {
            return "检测到上次本地神经语音在 iOS \(ver) 触发了系统底层异常，已自动熔断并切回系统语音。"
        }
        if isExperimentalEnabled {
            return "已在 iOS \(ver) 实验性开启本地 Kokoro（无 Metal 路径）；若遇系统底层偶发闪退，下次启动将自动熔断切回系统语音。"
        }
        return "当前 iOS \(ver) 存在 Apple Core ML/BNNS 已知偶发崩溃风险，默认使用系统语音；下载模型后可在下方实验性开启并附带自动熔断保护。"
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
            let verified = FileManager.default.fileExists(atPath: root.appendingPathComponent("shadow-installation.json").path) && !isUsingLegacyDirectory
            phase = .ready(bytes: 0, verified: verified)
            statusDetail = "本地 Kokoro 模型已安装\(verified ? " · 已校验" : "")"
            Task.detached(priority: .utility) {
                let bytes = SpeechModelStorage.directorySize(root)
                await MainActor.run { [weak self] in
                    guard let self, self.downloadTask == nil, self.activeDirectory == root else { return }
                    self.phase = .ready(bytes: bytes, verified: verified)
                    self.statusDetail = "本地 Kokoro 模型已安装 · \(SpeechModelStorage.formatBytes(bytes))\(verified ? " · 已校验" : "")"
                }
            }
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
        phase = .downloading(progress: 1)
        statusDetail = "正在检测最快模型下载源…"
        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                let previousOffline = ModelHub.offlineMode
                let previousBaseURL = ModelRegistry.baseURL
                ModelHub.offlineMode = false
                defer {
                    ModelHub.offlineMode = previousOffline
                    ModelRegistry.baseURL = previousBaseURL
                }

                let (baseURL, sourceLabel) = try await Self.resolveReachableRegistry()
                try Task.checkCancellation()
                ModelRegistry.baseURL = baseURL

                self.applyProgress(4, stage: "正在下载核心语音模型（\(sourceLabel)）")
                try await KokoroAneResourceDownloader.ensureModels(
                    directory: self.directory,
                    additionalModelNames: [ModelNames.KokoroAne.vocoderFloat32]
                ) { [weak self] progress in
                    // ModelHub reserves 0.0-0.5 for network download and 0.5-1.0 for CoreML compile.
                    let normalized = min(1.0, max(0.0, progress.fractionCompleted * 2.0))
                    let percent = 4 + Int((normalized * 68.0).rounded())
                    Task { @MainActor [weak self] in
                        self?.applyProgress(percent, stage: "正在下载核心语音模型（\(sourceLabel)）")
                    }
                }
                try Task.checkCancellation()

                self.applyProgress(73, stage: "正在下载 G2P 音素引擎（\(sourceLabel)）")
                try await KokoroAneResourceDownloader.ensureG2PAssets(directory: self.directory) { [weak self] progress in
                    let normalized = min(1.0, max(0.0, progress.fractionCompleted * 2.0))
                    let percent = 73 + Int((normalized * 15.0).rounded())
                    Task { @MainActor [weak self] in
                        self?.applyProgress(percent, stage: "正在下载 G2P 音素引擎（\(sourceLabel)）")
                    }
                }
                try Task.checkCancellation()

                self.applyProgress(89, stage: "正在下载美式音标词典（\(sourceLabel)）")
                _ = try await KokoroAneResourceDownloader.ensureLexiconCache("us_lexicon_cache.json", directory: self.directory)
                try Task.checkCancellation()

                let repoDir = self.directory.appendingPathComponent("kokoro-82m-coreml/ANE", isDirectory: true)
                for (idx, voice) in NeuralSpeechVoice.allCases.enumerated() {
                    self.applyProgress(93 + idx * 3, stage: "正在下载 \(voice.shortName) 声线")
                    try await KokoroAneResourceDownloader.ensureVoicePack(voice.rawValue, repoDirectory: repoDir)
                }
                try Task.checkCancellation()

                self.phase = .verifying
                self.statusDetail = "正在校验模型完整性…"
                let missing = SpeechModelStorage.missingRelativePaths(in: self.directory)
                guard missing.isEmpty else {
                    throw NSError(domain: "LocalSpeechModel", code: 1, userInfo: [NSLocalizedDescriptionKey: "模型文件不完整：缺少 \(missing.prefix(3).joined(separator: ", "))"])
                }
                var verified = false
                if NeuralSpeechSafety.canRunKokoro {
                    NeuralSpeechSafety.beginKokoroOperation()
                    defer { NeuralSpeechSafety.endKokoroOperation() }
                    let engine = KokoroAneManager(variant: .english, defaultVoice: "af_heart", directory: self.directory)
                    try await engine.initialize(preloadVoices: Set(NeuralSpeechVoice.allCases.map(\.rawValue)))
                    await engine.cleanup()
                    verified = true
                }
                try Task.checkCancellation()
                let targetDir = self.directory
                let bytes = await Task.detached(priority: .utility) {
                    SpeechModelStorage.directorySize(targetDir)
                }.value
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
                    : "模型已下载 · \(SpeechModelStorage.formatBytes(bytes)) · 可在下方实验性开启或使用系统语音"
                if NeuralSpeechSafety.canRunKokoro {
                    await NaturalSpeechRenderer.shared.reloadModels()
                    await NaturalSpeechRenderer.shared.warmUpIfAvailable()
                }
            } catch is CancellationError {
                self.phase = .notInstalled
                self.statusDetail = "已取消下载；已下载分片已保留，可继续下载"
            } catch {
                self.phase = .failed(error.localizedDescription)
                self.statusDetail = "下载失败：\(error.localizedDescription)"
            }
            self.downloadTask = nil
            self.objectWillChange.send()
        }
    }

    private static func resolveReachableRegistry() async throws -> (baseURL: String, label: String) {
        let candidates: [(base: String, label: String)] = [
            ("https://huggingface.co", "HuggingFace 官方源"),
            ("https://hf-mirror.com", "国内镜像源")
        ]
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let results: [(index: Int, base: String, label: String, ok: Bool)] = await withTaskGroup(of: (Int, String, String, Bool).self) { group in
            for (idx, item) in candidates.enumerated() {
                group.addTask {
                    guard let url = URL(string: "\(item.base)/api/models/FluidInference/kokoro-82m-coreml/tree/main/ANE") else {
                        return (idx, item.base, item.label, false)
                    }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 6
                    do {
                        let (data, resp) = try await session.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                              let first = data.first(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }),
                              first == UInt8(ascii: "[") else {
                            return (idx, item.base, item.label, false)
                        }
                        return (idx, item.base, item.label, true)
                    } catch {
                        return (idx, item.base, item.label, false)
                    }
                }
            }
            var collected: [(Int, String, String, Bool)] = []
            for await r in group { collected.append(r) }
            return collected.sorted { $0.0 < $1.0 }
        }

        if let best = results.first(where: { $0.ok }) {
            return (best.base, best.label)
        }
        throw NSError(
            domain: "LocalSpeechModel",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "无法连接模型服务器（HuggingFace 官方源与国内镜像源均不可达），请检查网络后重试。"]
        )
    }

    private func applyProgress(_ percent: Int, stage: String) {
        guard case .downloading = phase else { return }
        let next = min(99, max(phaseProgress, percent))
        phase = .downloading(progress: next)
        statusDetail = "\(stage) \(next)%…"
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
    @ObservedObject private var manager = LocalSpeechModelManager.shared
    @AppStorage(NeuralVoicePreferences.key) private var selectedVoiceRaw = NeuralSpeechVoice.heart.rawValue
    @AppStorage(NeuralSpeechSafety.experimentalKey) private var experimentalEnabled = false
    @AppStorage(NeuralSpeechSafety.circuitTrippedKey) private var circuitTripped = false
    private let previewOwner = UUID()

    private var activeEngineLabel: String {
        if manager.phase.isReady && NeuralSpeechSafety.canRunKokoro {
            return "Kokoro 离线神经语音"
        }
        return "iOS 系统语音"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                iconTile
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("本地神经语音模型").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                        Spacer(minLength: 4)
                        Badge(activeEngineLabel, color: manager.phase.isReady && NeuralSpeechSafety.canRunKokoro ? Brand.success : Brand.muted)
                    }
                    Text(manager.statusDetail.isEmpty ? "尚未下载；当前使用系统语音回退" : manager.statusDetail)
                        .font(.caption)
                        .foregroundStyle(isFailedPhase ? Brand.red : Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let warning = NeuralSpeechSafety.warning {
                Label(warning, systemImage: circuitTripped ? "bolt.trianglebadge.exclamationmark.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(circuitTripped ? Brand.red : Brand.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if NeuralSpeechSafety.isCrashProne() && manager.phase.isReady {
                Toggle(isOn: Binding(
                    get: { experimentalEnabled },
                    set: { value in
                        experimentalEnabled = value
                        if value { circuitTripped = false }
                        Task {
                            await NaturalSpeechRenderer.shared.reloadModels()
                            if value { await NaturalSpeechRenderer.shared.warmUpIfAvailable() }
                        }
                        Haptics.selection()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("实验性启用本地 Kokoro")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                        Text("开启后点词与例句使用离线神经音色，含崩溃自动熔断")
                            .font(.caption2)
                            .foregroundStyle(Brand.muted)
                    }
                }
                .tint(Brand.cyan)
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
                    Button {
                        NaturalSpeechService.shared.speak("Practice makes progress. Keep speaking every day.", language: "en-US", owner: previewOwner)
                        Haptics.selection()
                    } label: {
                        Label("试听", systemImage: "speaker.wave.2.fill")
                    }
                    .buttonStyle(GhostButtonStyle())
                    Button("移除模型") { manager.uninstall() }.buttonStyle(SecondaryButtonStyle())
                    Button("重新检查") { manager.refresh() }.buttonStyle(GhostButtonStyle())
                } else {
                    Button("下载语音模型") { manager.startDownload() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            Text("Kokoro-82M CoreML 离线语音模型（Heart / Michael）；下载支持 HuggingFace 官方源与国内镜像自动切换，未安装或关闭时自动回退系统英语语音。")
                .font(.caption2).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .onDisappear { NaturalSpeechService.shared.stop(owner: previewOwner) }
    }

    private var isFailedPhase: Bool {
        if case .failed = manager.phase { return true }
        return false
    }

    private var iconTile: some View {
        Image(systemName: "waveform.badge.mic")
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.green)
            .frame(width: 36, height: 36)
            .background(Brand.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
