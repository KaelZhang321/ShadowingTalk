import Foundation
import AppKit
import UniformTypeIdentifiers
import ShadowCore

/// 双语精讲队列：英文 af_heart 本地自然语音，中文系统声音。
@MainActor
final class LessonNarrator: NSObject, ObservableObject {
    static let shared = LessonNarrator()

    @Published private(set) var activeKey: String? = nil
    @Published private(set) var segmentIndex: Int = 0

    private let owner = UUID()
    private var rate: Double = 165
    private var queue: [LessonSpeechSegment] = []
    private var idx = 0
    private var currentKey: String?

    private override init() {
        super.init()
    }

    func toggle(key: String, segments: [LessonSpeechSegment], rate: Double = 165) {
        if activeKey == key {
            stop()
            return
        }
        speak(key: key, segments: segments, rate: rate)
    }

    func speak(key: String, segments: [LessonSpeechSegment], rate: Double = 165) {
        stop()
        let filtered = segments.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !filtered.isEmpty else { activeKey = nil; return }
        queue = filtered
        idx = 0
        currentKey = key
        activeKey = key
        self.rate = min(220, max(110, rate))
        speakCurrent()
    }

    private func speakCurrent() {
        guard idx < queue.count else { stop(); return }
        segmentIndex = idx
        let seg = queue[idx]
        NaturalSpeechService.shared.speak(seg.text, language: seg.language,
            rate: seg.language.lowercased().hasPrefix("en") ? min(rate, 170) : rate,
            owner: owner, onCancel: { [weak self] in
                self?.queue = []; self?.activeKey = nil; self?.currentKey = nil
            }) { [weak self] in
            guard let self, self.currentKey != nil else { return }
            self.idx += 1
            if self.idx >= self.queue.count {
                self.stop()
            } else {
                self.speakCurrent()
            }
        }
    }

    func stop() {
        NaturalSpeechService.shared.stop(owner: owner)
        queue = []
        idx = 0
        currentKey = nil
        activeKey = nil
    }
}

enum ExportHelper {
    @MainActor
    static func saveWithPanel(rows: [[String]], format: ExportFormat, defaultName: String, app: AppState) {
        if rows.isEmpty {
            app.showToast("当前列表为空，暂无可导出的条目")
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出为 \(format.title)"
        panel.nameFieldStringValue = defaultName + "." + format.fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.canCreateDirectories = true
        let resp = panel.runModal()
        guard resp == .OK, let url = panel.url else { return }
        let data = ExportEncoder.encode(rows: rows, format: format)
        do {
            try data.write(to: url, options: .atomic)
            app.showToast("已导出 \(rows.count) 条到 \(url.lastPathComponent)")
        } catch {
            app.showToast("导出失败：\(error.localizedDescription)")
        }
    }
}

/// 短语库 / 精讲库共用的原声片段播放器：优先读原生语料库与本地缓存音频（支持本地导入视频），否则 GET 取流后用独立 AVPlayer 播放指定区间。
@MainActor
final class OriginalSnippetPlayer: ObservableObject {
    let player = SegmentPlayer()
    @Published var playingKey: String? = nil
    private var loadingKeys: Set<String> = []
    private var watchTask: Task<Void, Never>?

    func toggle(key: String, app: AppState, vid: String, startMs: Int, endMs: Int) {
        if playingKey == key && (player.isPlaying || player.isPreparing) {
            stop()
            return
        }
        guard !loadingKeys.contains(key) else { return }
        stop()
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 800, endMs)
        let cacheLocal = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Caches/ParrotShadowing/audio/\(vid).m4a")
        loadingKeys.insert(key)
        Task { [weak self] in
            guard let self else { return }
            defer { self.loadingKeys.remove(key) }
            // 1. 优先查 NativeCorpusStore（本地上传视频与自定义课程均存放于此）
            if let nativeLocal = await NativeCorpusStore.shared.localMediaFile(for: vid) {
                self.startPlayback(key: key, url: nativeLocal, startMs: safeStart, endMs: safeEnd, app: app)
                return
            }
            // 2. 次选旧本地音频缓存目录
            if FileManager.default.fileExists(atPath: cacheLocal.path) {
                self.startPlayback(key: key, url: cacheLocal, startMs: safeStart, endMs: safeEnd, app: app)
                return
            }
            // 3. 否则走流地址解析（兼容 file://、本机路径与 HTTP 代理路径）
            do {
                let info = try await APIClient.shared.stream(app.baseURL, vid)
                let resolved = info.resolvedURLPath
                let url: URL?
                if resolved.hasPrefix("file://") {
                    url = URL(string: resolved)
                } else if resolved.hasPrefix("/") && FileManager.default.fileExists(atPath: resolved) {
                    url = URL(fileURLWithPath: resolved)
                } else {
                    url = app.audioProxyURL(resolved)
                }
                guard let url else {
                    app.showToast("试听失败：未获取到可用音频地址")
                    return
                }
                self.startPlayback(key: key, url: url, startMs: safeStart, endMs: safeEnd, app: app)
            } catch {
                app.showToast("试听失败：\(error.localizedDescription)")
            }
        }
    }

    private func startPlayback(key: String, url: URL, startMs: Int, endMs: Int, app: AppState) {
        playingKey = key
        player.prepareAndPlay(url: url, startMs: startMs, endMs: endMs, speed: 1.0) { [weak self] in
            guard let self, self.playingKey == key else { return }
            self.playingKey = nil
        }
        watchTask?.cancel()
        watchTask = Task { @MainActor [weak self] in
            for _ in 0..<80 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self, self.playingKey == key else { return }
                if !self.player.loadError.isEmpty {
                    let err = self.player.loadError
                    self.playingKey = nil
                    app.showToast("试听失败：\(err)")
                    return
                }
                if self.player.isPlaying { return }
            }
        }
    }

    func stop() {
        watchTask?.cancel()
        watchTask = nil
        player.stop()
        playingKey = nil
    }
}
