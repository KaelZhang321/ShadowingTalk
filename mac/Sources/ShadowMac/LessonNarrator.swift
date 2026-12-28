import Foundation
import AppKit
import UniformTypeIdentifiers
import ShadowCore

/// 双语精讲朗读器：按 segment.language 在 zh-CN 与 en-US 声线间自动切换（本机 NSSpeechSynthesizer，不耗 Token）。
@MainActor
final class LessonNarrator: NSObject, ObservableObject, NSSpeechSynthesizerDelegate {
    static let shared = LessonNarrator()

    @Published private(set) var activeKey: String? = nil
    @Published private(set) var segmentIndex: Int = 0

    private let synth = NSSpeechSynthesizer()
    private var queue: [LessonSpeechSegment] = []
    private var idx = 0
    private var currentKey: String?

    private override init() {
        super.init()
        synth.delegate = self
    }

    private func voice(for lang: String) -> NSSpeechSynthesizer.VoiceName? {
        let available = NSSpeechSynthesizer.availableVoices
        if lang.lowercased().hasPrefix("zh") {
            return available.first { $0.rawValue.contains("zh_CN") || $0.rawValue.contains("zh-CN") }
                ?? available.first { $0.rawValue.contains("zh") }
        }
        return available.first { $0.rawValue.contains("en_US") || $0.rawValue.contains("en-US") }
            ?? available.first { $0.rawValue.lowercased().contains("en_") }
    }

    func toggle(key: String, segments: [LessonSpeechSegment], rate: Double = 165) {
        if activeKey == key {
            stop()
            return
        }
        speak(key: key, segments: segments, rate: rate)
    }

    func speak(key: String, segments: [LessonSpeechSegment], rate: Double = 165) {
        synth.stopSpeaking()
        let filtered = segments.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !filtered.isEmpty else { activeKey = nil; return }
        queue = filtered
        idx = 0
        currentKey = key
        activeKey = key
        synth.rate = Float(min(220, max(110, rate)))
        speakCurrent()
    }

    private func speakCurrent() {
        guard idx < queue.count else { stop(); return }
        segmentIndex = idx
        let seg = queue[idx]
        if let v = voice(for: seg.language) { synth.setVoice(v) }
        // 英文段略放慢以听清发音，中文讲解保持设置语速
        if seg.language.lowercased().hasPrefix("en") {
            synth.rate = min(synth.rate, 170)
        }
        synth.startSpeaking(seg.text)
    }

    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.activeKey == self.currentKey, self.currentKey != nil else { return }
            self.idx += 1
            if self.idx >= self.queue.count {
                self.stop()
            } else {
                self.speakCurrent()
            }
        }
    }

    func stop() {
        synth.stopSpeaking()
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

/// 短语库 / 精讲库共用的原声片段播放器：优先读已缓存本地音频，否则 GET 取流后用独立 AVPlayer 播放指定区间。
@MainActor
final class OriginalSnippetPlayer: ObservableObject {
    let player = SegmentPlayer()
    @Published var playingKey: String? = nil
    private var loadingKeys: Set<String> = []

    func toggle(key: String, app: AppState, vid: String, startMs: Int, endMs: Int) {
        if playingKey == key && player.isPlaying {
            player.pause(); playingKey = nil; return
        }
        guard !loadingKeys.contains(key) else { return }
        player.pause()
        let local = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Caches/ParrotShadowing/audio/\(vid).m4a")
        if FileManager.default.fileExists(atPath: local.path) {
            playingKey = key
            player.prepareAndPlay(url: local, startMs: startMs, endMs: endMs, speed: 1.0) { [weak self] in
                self?.playingKey = nil
            }
            return
        }
        loadingKeys.insert(key)
        Task { [weak self] in
            guard let self else { return }
            defer { self.loadingKeys.remove(key) }
            do {
                let info = try await APIClient.shared.stream(app.baseURL, vid)
                guard let url = app.audioProxyURL(info.resolvedURLPath) else { return }
                self.playingKey = key
                self.player.prepareAndPlay(url: url, startMs: startMs, endMs: endMs, speed: 1.0) { [weak self] in
                    self?.playingKey = nil
                }
            } catch {
                app.showToast("试听失败：\(error.localizedDescription)")
            }
        }
    }

    func stop() { player.stop(); playingKey = nil }
}
