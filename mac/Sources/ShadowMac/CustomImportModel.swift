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
        _ = await runMaterial(payload: payload, app: app)
        return errorMessage.isEmpty && !lastDoneVideoId.isEmpty
    }

    private func runMaterial(payload: [String: Any], app: AppState) async -> Bool {
        if app.engineMode == "local" {
            return await runNativeImport(app: app, autoOpenCourse: true) { onProgress in
                try await NativeMaterialImporter.importMaterial(payload: payload, onProgress: onProgress)
            }
        }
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

    /// 本地视频一站式上传：Swift 流式复制到 ShadowingTalkVideo + 截封面 + 抽单音轨 → 本机引擎自动生成字幕/翻译/语法精讲/导图。
    func startLocalVideoUpload(inspection: LocalVideoInspection, title: String, subtitleURL: URL?,
                               selectedAudioTrackID: Int32? = nil,
                               autoEnrich: Bool, autoOpen: Bool, app: AppState) {
        task?.cancel()
        task = Task { @MainActor in
            _ = await runLocalVideoUpload(inspection: inspection, title: title, subtitleURL: subtitleURL,
                                          selectedAudioTrackID: selectedAudioTrackID,
                                          autoEnrich: autoEnrich, autoOpen: autoOpen, app: app)
        }
    }

    /// 命中服务器相同视频 MD5 时：仅本地入库视频与指定单音轨，直接从服务器拉取全部字幕、中文译文、逐句精讲与思维导图（免重新识别与大模型等待）。
    func startLocalVideoPullFromServer(inspection: LocalVideoInspection, title: String,
                                       selectedAudioTrackID: Int32? = nil,
                                       autoOpen: Bool, app: AppState) {
        task?.cancel()
        task = Task { @MainActor in
            _ = await runLocalVideoPullFromServer(inspection: inspection, title: title,
                                                  selectedAudioTrackID: selectedAudioTrackID,
                                                  autoOpen: autoOpen, app: app)
        }
    }

    private func runLocalVideoPullFromServer(inspection: LocalVideoInspection, title: String,
                                             selectedAudioTrackID: Int32? = nil,
                                             autoOpen: Bool, app: AppState) async -> Bool {
        isRunning = true
        errorMessage = ""
        lastDoneVideoId = ""
        lastDoneMessage = ""
        progress = 0.04
        stageTitle = "阶段 1/2 · 本地视频入库与音轨提取"
        message = "正在复制视频到本地目录并提取跟读音轨…"
        logLines = []

        let vid = "imp_v" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(9).lowercased()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? inspection.suggestedTitle
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let stagingDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_video_stage_\(vid)", isDirectory: true)

        do {
            let destDir = LocalVideoManager.currentDirectoryURL
            appendLog("目标存储目录：\(destDir.path)")
            appendLog("匹配视频 MD5：\(inspection.videoMd5)")
            let staged = try await LocalVideoManager.stageVideoForImport(
                inspection: inspection, vid: vid, title: cleanTitle, destinationDir: destDir,
                selectedAudioTrackID: selectedAudioTrackID, skipAnalysisWav: true
            ) { [weak self] p, msg in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progress = max(self.progress, p * 1.6)
                    self.message = msg
                }
            }
            if Task.isCancelled {
                isRunning = false
                try? FileManager.default.removeItem(at: stagingDir)
                return false
            }

            stageTitle = "阶段 2/2 · 从服务器拉取课程与讲解"
            progress = 0.48
            message = "正在从同步服务器拉取字幕、中文译文与逐句语法精讲卡…"
            appendLog("正在拉取云端课程包（MD5=\(inspection.videoMd5.prefix(12))…）")

            let bundle = try await VideoCloudSyncService.shared.pullRemote(md5: inspection.videoMd5, baseURL: app.srsSyncBase)
            await NativeCorpusStore.shared.saveKnownVideoDir(destDir.path)
            if app.engineMode != "local" {
                await app.setEngineMode("local")
            }
            if app.localEngine.baseURL.isEmpty {
                _ = await app.localEngine.ensureStarted()
            }

            let built = try await NativeLocalVideoService.shared.importPulledFromServer(
                vid: vid, title: cleanTitle, staged: staged, inspection: inspection, bundle: bundle
            ) { [weak self] p, stg, msg in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progress = max(self.progress, p)
                    self.stageTitle = stg
                    self.message = msg
                    self.appendLog("\(stg)：\(msg)")
                }
            }
            try? FileManager.default.removeItem(at: stagingDir)

            progress = 1.0
            stageTitle = "拉取完成"
            lastDoneVideoId = built.id
            lastDoneMessage = message
            isRunning = false

            app.courseCache.removeValue(forKey: built.id)
            await app.refreshHealthAndCatalog()
            Task { @MainActor in
                if bundle.mindMap == nil {
                    await app.generateAndSaveInitialMindMap(for: built.id)
                }
                await app.refreshEnrichmentStatuses()
            }
            if autoOpen, let lite = app.catalog.first(where: { $0.id == built.id }) {
                if app.showLocalVideoUploadSheet {
                    app.showLocalVideoUploadSheet = false
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                await app.openCourse(lite, origin: .shelf)
            } else {
                app.showToast("已从服务器拉取全部课程讲解，可在书架立即开始学习")
            }
            return true
        } catch is CancellationError {
            isRunning = false
            try? FileManager.default.removeItem(at: stagingDir)
            return false
        } catch {
            isRunning = false
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            appendLog("拉取失败：" + errorMessage)
            try? FileManager.default.removeItem(at: stagingDir)
            return false
        }
    }

    private func runLocalVideoUpload(inspection: LocalVideoInspection, title: String, subtitleURL: URL?,
                                     selectedAudioTrackID: Int32? = nil,
                                     autoEnrich: Bool, autoOpen: Bool, app: AppState) async -> Bool {
        isRunning = true
        errorMessage = ""
        lastDoneVideoId = ""
        lastDoneMessage = ""
        progress = 0.02
        stageTitle = "阶段 1/4 · 视频入库与媒体解析"
        message = "正在准备本地视频目录…"
        logLines = []

        let vid = "imp_v" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(9).lowercased()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? inspection.suggestedTitle
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let stagingDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_video_stage_\(vid)", isDirectory: true)

        do {
            let destDir = LocalVideoManager.currentDirectoryURL
            appendLog("目标存储目录：\(destDir.path)")
            let staged = try await LocalVideoManager.stageVideoForImport(
                inspection: inspection, vid: vid, title: cleanTitle, destinationDir: destDir,
                selectedAudioTrackID: selectedAudioTrackID
            ) { [weak self] p, msg in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progress = max(self.progress, p)
                    self.message = msg
                }
            }
            if Task.isCancelled {
                isRunning = false
                try? FileManager.default.removeItem(at: stagingDir)
                return false
            }
            appendLog("已复制视频到：\(staged.videoPath)")

            var srtText = ""
            if let subURL = subtitleURL {
                srtText = (try? String(contentsOf: subURL, encoding: .utf8))
                    ?? (try? String(contentsOf: subURL, encoding: .isoLatin1))
                    ?? ""
                if !srtText.isEmpty {
                    appendLog("已挂载外挂字幕：\(subURL.lastPathComponent)")
                }
            }

            // 同步当前存储目录给本机原生存储，再由纯 Swift 引擎执行 2/3/4 阶段内容生成（零 Python）
            await NativeCorpusStore.shared.saveKnownVideoDir(destDir.path)
            if app.engineMode != "local" {
                await app.setEngineMode("local")
            }
            if app.localEngine.baseURL.isEmpty {
                _ = await app.localEngine.ensureStarted()
            }
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                 reason: "ShadowingTalk native local video import")
            defer { ProcessInfo.processInfo.endActivity(activity) }

            let built = try await NativeLocalVideoService.shared.importStagedVideo(
                vid: vid, title: cleanTitle, staged: staged, inspection: inspection,
                subtitleText: srtText, autoEnrich: autoEnrich
            ) { [weak self] p, stg, msg in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progress = max(self.progress, p)
                    self.stageTitle = stg
                    self.message = msg
                    self.appendLog("\(stg)：\(msg)")
                }
            }
            try? FileManager.default.removeItem(at: stagingDir)

            progress = 1.0
            stageTitle = "导入完成"
            lastDoneVideoId = built.id
            lastDoneMessage = message
            isRunning = false

            app.courseCache.removeValue(forKey: built.id)
            await app.refreshHealthAndCatalog()
            Task { @MainActor in
                await app.generateAndSaveInitialMindMap(for: built.id)
                await app.refreshEnrichmentStatuses()
            }
            if autoOpen, let lite = app.catalog.first(where: { $0.id == built.id }) {
                if app.showLocalVideoUploadSheet {
                    app.showLocalVideoUploadSheet = false
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                await app.openCourse(lite, origin: .shelf)
            } else {
                app.showToast("本地视频课程已就绪，可在书架查看并开始学习")
            }
            return true
        } catch is CancellationError {
            isRunning = false
            try? FileManager.default.removeItem(at: stagingDir)
            return false
        } catch {
            isRunning = false
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            appendLog("错误：" + errorMessage)
            try? FileManager.default.removeItem(at: stagingDir)
            return false
        }
    }

    private func run(rawURL: String, app: AppState) async {
        guard !rawURL.isEmpty else { return }
        if app.engineMode == "local" {
            _ = await runNativeImport(app: app, autoOpenCourse: true) { onProgress in
                if NativeBiliClient.extractBVID(from: rawURL) != nil {
                    return try await NativeMaterialImporter.importBilibiliLink(urlString: rawURL, onProgress: onProgress)
                }
                if YouTubeBridge.isYouTubeURL(rawURL) || YouTubeBridge.extractVideoId(from: rawURL) != nil {
                    return try await YouTubeBridge.shared.importYouTubeLink(url: rawURL, onProgress: onProgress)
                }
                throw APIError.http(400, "暂仅支持粘贴 YouTube 或哔哩哔哩（BV 号）视频链接；本地视频请使用「上传本地视频」")
            }
            return
        }
        _ = await executeImport(app: app, sheetAutoClose: true) { base in
            try await APIClient.shared.importCustomLink(base, url: rawURL)
        }
    }

    private func runNativeImport(app: AppState, autoOpenCourse: Bool,
                                 work: @escaping (@escaping @Sendable (Double, String, String) -> Void) async throws -> Video) async -> Bool {
        isRunning = true
        errorMessage = ""
        lastDoneVideoId = ""
        lastDoneMessage = ""
        progress = 0.02
        stageTitle = "准备导入"
        message = "正在初始化原生导入引擎…"
        logLines = []
        defer { isRunning = false }

        do {
            if app.engineMode != "local" {
                await app.setEngineMode("local")
            }
            if app.localEngine.baseURL.isEmpty {
                _ = await app.localEngine.ensureStarted()
            }
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                 reason: "ShadowingTalk native import")
            defer { ProcessInfo.processInfo.endActivity(activity) }

            let built = try await work { [weak self] p, stg, msg in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progress = max(self.progress, p)
                    self.stageTitle = stg
                    self.message = msg
                    self.appendLog("\(stg)：\(msg)")
                }
            }
            progress = 1.0
            stageTitle = "导入完成"
            lastDoneVideoId = built.id
            lastDoneMessage = message
            app.courseCache.removeValue(forKey: built.id)
            await app.refreshHealthAndCatalog()
            if autoOpenCourse, let lite = app.catalog.first(where: { $0.id == built.id }) {
                if isPresented {
                    isPresented = false
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                await app.openCourse(lite, origin: .shelf)
            } else {
                app.showToast("课程已导入，可在学习页查看")
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            appendLog("错误：" + errorMessage)
            return false
        }
    }

    private func executeImport(app: AppState, sheetAutoClose: Bool, autoOpenCourse: Bool = true,
                               initialProgress: Double = 0.01, keepLogs: Bool = false,
                               starter: (String) async throws -> String) async -> Bool {
        isRunning = true
        errorMessage = ""
        lastDoneVideoId = ""
        lastDoneMessage = ""
        progress = max(initialProgress, 0.01)
        stageTitle = keepLogs ? "阶段 2/4 · 字幕与学习内容生成" : "提交导入任务"
        if !keepLogs {
            message = ""
            logLines = []
        }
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
                    if autoOpenCourse, let lite = app.catalog.first(where: { $0.id == job.videoId }) {
                        if sheetAutoClose && isPresented {
                            isPresented = false
                            try? await Task.sleep(nanoseconds: 200_000_000)
                        }
                        if sheetAutoClose && app.showLocalVideoUploadSheet {
                            app.showLocalVideoUploadSheet = false
                            try? await Task.sleep(nanoseconds: 200_000_000)
                        }
                        await app.openCourse(lite, origin: .shelf)
                    } else {
                        app.showToast("课程已就绪，可在书架查看并开始学习")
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
