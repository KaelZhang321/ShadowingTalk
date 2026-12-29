import Foundation
import AVFoundation
import SwiftUI
import ShadowCore

/// 自定义链接导入状态机（生产 UI 与诊断测试共用）：
/// 提交链接 → 轮询本机引擎进度 → 无英文字幕时调 macOS 端侧语音识别分片转写并回传 → 完成刷新书架并打开课程。
@MainActor
final class CustomImportModel: ObservableObject {
    @Published var isPresented = false
    @Published var urlText = ""
    @Published var isRunning = false
    @Published var stageTitle = ""
    @Published var progress: Double = 0
    @Published var message = ""
    @Published var errorMessage = ""
    @Published var lastDoneVideoId = ""
    @Published var lastDoneMessage = ""
    @Published var logLines: [String] = []

    private var task: Task<Void, Never>?

    func openSheet(prefill: String? = nil) {
        if let prefill, !prefill.isEmpty, !isRunning { urlText = prefill }
        isPresented = true
    }

    func closeSheet() {
        isPresented = false
    }

    func cancelImport() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    func start(url: String, app: AppState) {
        let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        task?.cancel()
        task = Task { @MainActor in
            await run(rawURL: raw, app: app)
        }
    }

    /// 从 TXT/MD/EPUB/SRT/本地音视频导入课程：payload 传给本机引擎 /api/local/import_material，之后复用同一轮询与 ASR 兜底。
    func startMaterial(payload: [String: Any], app: AppState) {
        task?.cancel()
        task = Task { @MainActor in
            _ = await runMaterial(payload: payload, app: app)
        }
    }

    func runMaterialAndWait(payload: [String: Any], app: AppState) async -> Bool {
        await runMaterial(payload: payload, app: app)
        return errorMessage.isEmpty && !lastDoneVideoId.isEmpty
    }

    private func runMaterial(payload: [String: Any], app: AppState) async -> Bool {
        return await executeImport(app: app, sheetAutoClose: true) { base in
            try await APIClient.shared.importMaterialJob(base, payload: payload)
        }
    }

    func runAndWait(url: String, app: AppState) async -> Bool {
        await run(rawURL: url.trimmingCharacters(in: .whitespacesAndNewlines), app: app)
        return errorMessage.isEmpty && !lastDoneVideoId.isEmpty
    }

    private func appendLog(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if logLines.last != t { logLines.append(t) }
        if logLines.count > 80 { logLines.removeFirst(logLines.count - 80) }
    }

    private func run(rawURL: String, app: AppState) async {
        guard !rawURL.isEmpty else { return }
        _ = await executeImport(app: app, sheetAutoClose: true) { base in
            try await APIClient.shared.importCustomLink(base, url: rawURL)
        }
    }

    private func executeImport(app: AppState, sheetAutoClose: Bool, starter: (String) async throws -> String) async -> Bool {
        isRunning = true
        errorMessage = ""
        lastDoneVideoId = ""
        lastDoneMessage = ""
        progress = 0.01
        stageTitle = "提交导入任务"
        message = ""
        logLines = []
        defer { isRunning = false }

        do {
            if app.engineMode != "local" {
                await app.setEngineMode("local")
            }
            if app.localEngine.baseURL.isEmpty {
                _ = await app.localEngine.ensureStarted()
            }
            let localBase = app.localEngine.baseURL
            guard !localBase.isEmpty else {
                throw APIError.network(localEngineErrorText(app))
            }
            let jobId = try await starter(localBase)
            appendLog("已创建导入任务 \(jobId)")
            var asrAttempted = false
            var lastStageLogged = ""

            // 防止用户在导入长音频（本机语音识别分片转写）期间切到后台触发 App Nap 冻结任务
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                 reason: "ParrotShadowing custom link import")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 1_400_000_000)
                let job = try await APIClient.shared.importJobStatus(localBase, jobId: jobId)
                progress = max(progress, job.progress)
                stageTitle = job.stage
                message = job.message
                if job.stage != lastStageLogged {
                    lastStageLogged = job.stage
                    appendLog("阶段：\(job.stage)")
                }

                if job.status == "error" {
                    errorMessage = job.message.isEmpty ? "导入失败，请检查链接或网络后重试" : job.message
                    appendLog("错误：" + errorMessage)
                    return false
                }

                if job.status == "need_asr" && !asrAttempted {
                    asrAttempted = true
                    stageTitle = "本机端侧语音识别中"
                    progress = 0.87
                    message = "正在把音频分片交给 macOS 英文语音识别…（首次如弹权限框请点击允许）"
                    appendLog("开始本机语音识别：" + job.audioPath)
                    let tokens = await transcribeAudioInChunks(audioPath: job.audioPath, jobId: jobId) { [weak self] p, msg in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.progress = max(self.progress, p)
                            self.message = msg
                        }
                    }
                    if Task.isCancelled { return false }
                    if tokens.isEmpty {
                        try? await APIClient.shared.finishImportASR(localBase, jobId: jobId, tokens: [])
                        errorMessage = "本机语音识别未识别出有效英文词序列。请确认该视频为英文语音，并在「系统设置 → 隐私与安全性 → 语音识别」为本 App 开启权限后重试。"
                        appendLog("ASR 失败：未获得有效词序列")
                        return false
                    }
                    appendLog("语音识别完成：\(tokens.count) 个词元，正在装配整句…")
                    try await APIClient.shared.finishImportASR(localBase, jobId: jobId, tokens: tokens)
                    continue
                }

                if job.status == "done" {
                    progress = 1.0
                    stageTitle = "导入完成"
                    message = job.message
                    appendLog(job.message)
                    lastDoneVideoId = job.videoId
                    lastDoneMessage = job.message
                    app.courseCache.removeValue(forKey: job.videoId)
                    await app.refreshHealthAndCatalog()
                    if let lite = app.catalog.first(where: { $0.id == job.videoId }) {
                        if sheetAutoClose && isPresented {
                            isPresented = false
                            try? await Task.sleep(nanoseconds: 200_000_000)
                        }
                        await app.openCourse(lite, origin: .shelf)
                    } else {
                        app.showToast("课程已导入，可在学习页查看")
                    }
                    return true
                }
            }
            return false
        } catch is CancellationError {
            return false
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            appendLog("导入异常：" + errorMessage)
            return false
        }
    }

    private func localEngineErrorText(_ app: AppState) -> String {
        app.localEngine.errorMessage.isEmpty ? "本机独立引擎尚未就绪" : app.localEngine.errorMessage
    }

    private func transcribeAudioInChunks(audioPath: String, jobId: String,
                                         onProgress: @escaping @MainActor (Double, String) -> Void) async -> [RecognizedToken] {
        let srcURL = URL(fileURLWithPath: audioPath)
        guard FileManager.default.fileExists(atPath: audioPath) else { return [] }
        let asset = AVURLAsset(url: srcURL)
        let durSec = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        let durationMs = Int(durSec * 1000.0)
        guard durationMs > 1000 else { return [] }

        let coreStep = 24_000
        let totalChunks = max(1, Int(ceil(Double(durationMs) / Double(coreStep))))
        var all: [RecognizedToken] = []
        var coreStart = 0
        var idx = 0
        while coreStart < durationMs {
            if Task.isCancelled { return [] }
            idx += 1
            let coreEnd = min(durationMs, coreStart + coreStep)
            let winStart = max(0, coreStart - 1_500)
            let winEnd = min(durationMs, winStart + 27_500)
            do {
                let ex = try await ClipExtractor.extract16kMono(source: srcURL, startMs: winStart, endMs: winEnd,
                                                               cacheKey: "asrimp4_\(jobId)_\(coreStart)")
                let res = await SpeechTranscriber.transcribeShortClip(wavPath: ex.wavPath, timeoutSeconds: 35)
                var kept = 0
                for t in res.tokens {
                    let absS = winStart + t.startMs
                    let absE = min(winStart + ex.durationMs, max(absS + 30, winStart + t.endMs))
                    let mid = (absS + absE) / 2
                    if mid >= coreStart && mid < coreEnd {
                        all.append(RecognizedToken(text: t.text, startMs: absS, endMs: absE))
                        kept += 1
                    }
                }
                try? FileManager.default.removeItem(atPath: ex.wavPath)
                appendLog("第 \(idx)/\(totalChunks) 段（\(winStart/1000)s-\(winEnd/1000)s，音频 \(ex.durationMs/1000)s）：原始 \(res.tokens.count) 词，入句 \(kept) 词")
                onProgress(0.87 + 0.07 * Double(idx) / Double(totalChunks),
                           "本机语音识别中：第 \(idx)/\(totalChunks) 段（已识别 \(all.count) 词）")
            } catch {
                appendLog("第 \(idx)/\(totalChunks) 段切片异常：\(error.localizedDescription)")
                onProgress(0.87 + 0.07 * Double(idx) / Double(totalChunks),
                           "第 \(idx) 段切片跳过（\(error.localizedDescription)）")
            }
            coreStart += coreStep
        }
        return all.sorted { $0.startMs < $1.startMs }
    }
}
