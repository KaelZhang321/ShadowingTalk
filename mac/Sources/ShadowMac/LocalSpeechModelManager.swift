import AppKit
import Combine
import FluidAudio
import Foundation
import ShadowCore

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

/// 本地 Kokoro 神经语音模型设置：检测已有旧模型、下载/校验 Heart + Michael 声线、卸载与刷新引擎。
@MainActor
final class LocalSpeechModelManager: ObservableObject {
    static let shared = LocalSpeechModelManager()

    @Published private(set) var phase: LocalSpeechModelPhase = .notInstalled
    @Published private(set) var statusDetail: String = "尚未检测"
    @Published private(set) var activeDirectory: URL?
    @Published private(set) var isUsingLegacyDirectory = false

    let directory: URL = SpeechModelStorage.modelsRoot
    private var downloadTask: Task<Void, Never>?

    private var manifestURL: URL { directory.appendingPathComponent("shadow-installation.json") }

    private init() {
        refresh()
    }

    var isInstalled: Bool { phase.isReady }
    var isDownloading: Bool { phase.isBusy }
    var usesManagedDirectory: Bool { activeDirectory?.standardizedFileURL == directory.standardizedFileURL }

    func refresh() {
        guard downloadTask == nil else { return }
        if let root = SpeechModelStorage.activeCompleteRoot() {
            activeDirectory = root
            isUsingLegacyDirectory = root.standardizedFileURL != directory.standardizedFileURL
            let bytes = SpeechModelStorage.directorySize(root)
            let manifest = (try? Data(contentsOf: manifestURL)).flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }
            let verified = manifest != nil && !isUsingLegacyDirectory
            phase = .ready(bytes: bytes, verified: verified)
            let tail = verified ? "已校验" : (isUsingLegacyDirectory ? "检测到旧版模型目录" : "已安装")
            let extra = isUsingLegacyDirectory ? " · \(root.path)" : ""
            statusDetail = "本地神经语音已就绪（CoreML 离线）· \(SpeechModelStorage.formatBytes(bytes)) · \(tail)\(extra)"
        } else {
            activeDirectory = nil
            isUsingLegacyDirectory = false
            phase = .notInstalled
            statusDetail = "尚未下载；当前使用 macOS 系统语音回退"
        }
        objectWillChange.send()
    }

    func startDownload() {
        guard downloadTask == nil else { return }
        if phase.isReady && !isUsingLegacyDirectory { return }
        phase = .downloading(progress: 0)
        isUsingLegacyDirectory = false
        statusDetail = "正在准备语音资源…"
        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                let previousOffline = ModelHub.offlineMode
                ModelHub.offlineMode = false
                defer { ModelHub.offlineMode = previousOffline }
                try await KokoroAneResourceDownloader.ensureModels(directory: self.directory) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let percent = min(100, max(0, Int(progress.fractionCompleted * 100)))
                        self.applyProgress(percent)
                    }
                }
                try Task.checkCancellation()
                // 英文 G2P 与 Misaki 词典缓存（缺失时前端会退化，提前补齐并校验）。
                try await KokoroAneResourceDownloader.ensureG2PAssets(directory: self.directory)
                _ = await KokoroAneResourceDownloader.ensureEnglishLexicon(directory: self.directory)
                try Task.checkCancellation()
                let repoDir = self.directory.appendingPathComponent("kokoro-82m-coreml/ANE", isDirectory: true)
                for voice in NeuralSpeechVoice.allCases {
                    try await KokoroAneResourceDownloader.ensureVoicePack(voice.rawValue, repoDirectory: repoDir)
                }
                try Task.checkCancellation()
                self.phase = .verifying
                self.statusDetail = "正在加载资源并校验 Heart / Michael…"
                let engine = KokoroAneManager(variant: .english, defaultVoice: "af_heart", directory: self.directory)
                try await engine.initialize(preloadVoices: Set(NeuralSpeechVoice.allCases.map(\.rawValue)))
                await engine.cleanup()
                try Task.checkCancellation()
                let missing = SpeechModelStorage.missingRelativePaths(in: self.directory)
                guard missing.isEmpty else {
                    throw NSError(domain: "LocalSpeechModel", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "模型文件不完整：缺少 \(missing.prefix(3).joined(separator: ", "))"])
                }
                let bytes = SpeechModelStorage.directorySize(self.directory)
                let manifest: [String: Any] = [
                    "formatVersion": 1,
                    "verifiedAt": ISO8601DateFormatter().string(from: Date()),
                    "byteCount": bytes
                ]
                if let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]) {
                    try? data.write(to: self.manifestURL, options: .atomic)
                }
                self.activeDirectory = self.directory
                self.isUsingLegacyDirectory = false
                self.phase = .ready(bytes: bytes, verified: true)
                self.statusDetail = "本地神经语音已就绪（CoreML 离线）· \(SpeechModelStorage.formatBytes(bytes)) · 已校验"
                await NaturalSpeechRenderer.shared.reloadModels()
                await NaturalSpeechRenderer.shared.warmUpIfAvailable()
            } catch is CancellationError {
                self.phase = .notInstalled
                self.statusDetail = "已取消；已下载的分片已保留，可继续下载"
            } catch {
                self.phase = .failed(error.localizedDescription)
                self.statusDetail = "下载中断，已保留断点进度：\(error.localizedDescription)"
            }
            self.downloadTask = nil
            self.objectWillChange.send()
        }
    }

    private func applyProgress(_ percent: Int) {
        if case .downloading(let old) = phase, old == percent { return }
        phase = .downloading(progress: percent)
        statusDetail = "正在下载语音引擎… \(percent)%"
        objectWillChange.send()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        statusDetail = "正在取消；已保留可续传的分片…"
        objectWillChange.send()
    }

    func uninstall() {
        downloadTask?.cancel()
        downloadTask = nil
        if FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.removeItem(at: directory)
        }
        refresh()
        if isInstalled {
            // 自己的模型目录已删除，但旧版路径仍完整：提示用户当前继续使用旧目录。
            statusDetail = "已移除下载目录；仍检测到旧版模型目录，继续可用。"
        } else {
            statusDetail = "语音包已移除，学习记录未改变；将回退 macOS 系统语音"
        }
        Task {
            await NaturalSpeechRenderer.shared.reloadModels()
        }
    }

    func openModelFolder() {
        let target = activeDirectory ?? directory
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}
