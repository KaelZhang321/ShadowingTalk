import Foundation
import SwiftUI
import ShadowCore

/// 学习后智能预取：开始学习某门课程后，后台低优先级串行处理本课音频缓存、服务端音频/中文字幕、
/// 以及学习列表中后续课程的音频与课程字幕预取。全程不阻塞播放，不抢占练习会话状态。
@MainActor
final class CoursePrefetchManager: ObservableObject {
    struct CoursePrefetchStatus: Equatable {
        var running = false
        var audioCached = false
        var audioText = ""
        var audioFraction: Double = 0
        var serverAudioText = ""
        var zhText = ""
        var nextCoursesText = ""
    }

    @Published var statuses: [String: CoursePrefetchStatus] = [:]
    @Published var serverCache: [String: CourseCacheStatus] = [:]
    @Published var autoPrefetchEnabled: Bool {
        didSet { AppSettings.set(autoPrefetchEnabled, forKey: CoursePrefetchPlanner.autoPrefetchEnabledKey) }
    }
    @Published var prefetchNextEnabled: Bool {
        didSet { AppSettings.set(prefetchNextEnabled, forKey: CoursePrefetchPlanner.prefetchNextCoursesKey) }
    }
    @Published var prefetchCount: Int {
        didSet {
            let n = CoursePrefetchPlanner.normalizedCount(prefetchCount)
            if n != prefetchCount { prefetchCount = n; return }
            AppSettings.set(n, forKey: CoursePrefetchPlanner.prefetchCountKey)
        }
    }

    private weak var app: AppState?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var currentFocusVid = ""
    private let isTestMode: Bool

    init(app: AppState) {
        self.app = app
        let testMode = CommandLine.arguments.contains("--ui-snapshot")
            || CommandLine.arguments.contains("--selfcheck")
            || CommandLine.arguments.contains("--mode-audit")
        isTestMode = testMode
        if testMode {
            autoPrefetchEnabled = false
            prefetchNextEnabled = false
            prefetchCount = CoursePrefetchPlanner.defaultPrefetchCount
        } else {
            autoPrefetchEnabled = AppSettings.bool(CoursePrefetchPlanner.autoPrefetchEnabledKey, default: true)
            prefetchNextEnabled = AppSettings.bool(CoursePrefetchPlanner.prefetchNextCoursesKey, default: true)
            let rawCount = AppSettings.int(CoursePrefetchPlanner.prefetchCountKey, default: CoursePrefetchPlanner.defaultPrefetchCount)
            prefetchCount = CoursePrefetchPlanner.normalizedCount(rawCount)
        }
    }

    func status(for vid: String) -> CoursePrefetchStatus {
        statuses[vid] ?? CoursePrefetchStatus()
    }

    func refreshServerStatus(vid: String) async {
        guard let app, !vid.isEmpty, !isTestMode else { return }
        if let cs = try? await APIClient.shared.fetchCourseCacheStatus(app.baseURL, videoId: vid) {
            serverCache[vid] = cs
        }
    }

    func onCourseOpened(_ course: Video) {
        currentFocusVid = course.id
        guard autoPrefetchEnabled, !isTestMode else { return }
        startPipeline(course: course, includeNext: prefetchNextEnabled)
    }

    func onStudyStarted(_ course: Video) {
        currentFocusVid = course.id
        guard autoPrefetchEnabled, !isTestMode else { return }
        startPipeline(course: course, includeNext: prefetchNextEnabled)
    }

    /// 手动「立即预取」：无视自动开关立即跑一遍当前课 + 后续预取。
    func runNow(course: Video, includeNext: Bool? = nil) {
        currentFocusVid = course.id
        startPipeline(course: course, includeNext: includeNext ?? prefetchNextEnabled)
    }

    func cancelAll() {
        for (_, t) in tasks { t.cancel() }
        tasks.removeAll()
    }

    private func updateStatus(_ vid: String, _ mutate: (inout CoursePrefetchStatus) -> Void) {
        var st = statuses[vid] ?? CoursePrefetchStatus()
        mutate(&st)
        statuses[vid] = st
    }

    private func startPipeline(course: Video, includeNext: Bool) {
        let vid = course.id
        if let old = tasks[vid], !old.isCancelled {
            // 同课已在跑：更新后续预取意图即可，不重复下载
            return
        }
        tasks[vid] = Task { [weak self] in
            await self?.pipelineBody(course: course, includeNext: includeNext)
            self?.tasks[vid] = nil
        }
    }

    private func pipelineBody(course: Video, includeNext: Bool) async {
        guard let app else { return }
        let vid = course.id
        updateStatus(vid) { $0.running = true }

        // 1. 当前课字幕/全文进内存与磁盘缓存（已有时不强制重拉）
        var full = course
        if full.sections.isEmpty || (full.sections.allSatisfy { $0.sentences.isEmpty }) {
            if let lite = app.catalog.first(where: { $0.id == vid }) ?? (app.detailCourse?.id == vid ? app.detailCourse : nil) {
                if let fetched = try? await app.fetchFullVideo(lite, forceRefresh: false) {
                    full = fetched
                }
            }
        } else {
            app.courseCache[vid] = full
        }
        let totalSents = full.sections.reduce(0) { $0 + $1.sentences.count }

        // 2. 本地视频已将原视频与单音轨 .m4a 存储在本地，其翻译与精讲已统一合并到「分段后台补齐」：
        // 不再重复下载代理音频，也不再私自触发全课中文字幕翻译（避免与 1-20 / 21-40 分段补齐冲突抢占大模型）
        if full.isLocalVideo {
            updateStatus(vid) {
                $0.audioCached = true
                $0.audioFraction = 1.0
                $0.audioText = "本地视频音轨已就绪（无需网络预取）"
                $0.zhText = "已合并至「分段后台补齐」统一管理"
                $0.running = false
            }
            return
        }

        // 2. 在线课程：本课音频缓存到 Mac 本地（若 PracticeSession 已下载过则直接命中）
        if await AudioCacheManager.shared.localURLIfCached(vid) != nil {
            updateStatus(vid) { $0.audioCached = true; $0.audioFraction = 1.0; $0.audioText = "本机音频已缓存（秒开）" }
        } else {
            updateStatus(vid) { $0.audioText = "正在缓存本课音频…"; $0.audioFraction = 0 }
            if let stream = try? await APIClient.shared.stream(app.baseURL, vid) {
                let raw = stream.resolvedURLPath
                let audioURL: URL? = raw.hasPrefix("http") ? URL(string: raw) : app.audioProxyURL(raw)
                if let audioURL {
                    _ = try? await AudioCacheManager.shared.cachedOrDownload(vid: vid, fullProxyURL: audioURL) { frac, _, _ in
                        Task { @MainActor in
                            self.updateStatus(vid) {
                                $0.audioFraction = frac
                                $0.audioText = frac >= 1 ? "本机音频已缓存（秒开）" : String(format: "本机音频缓存中 %.0f%%", frac * 100)
                            }
                        }
                    }
                    if await AudioCacheManager.shared.localURLIfCached(vid) != nil {
                        updateStatus(vid) { $0.audioCached = true; $0.audioFraction = 1.0; $0.audioText = "本机音频已缓存（秒开）" }
                    }
                }
            }
        }

        // 3. 服务端后台预取（音频落地 + 本机模式下中文补齐）
        if !Task.isCancelled {
            if let jid = try? await APIClient.shared.startServerPrefetch(app.baseURL, videoId: vid, downloadAudio: true, zh: true) {
                updateStatus(vid) { $0.serverAudioText = "服务端正在预取音频与字幕…" }
                for _ in 0..<45 {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if let job = try? await APIClient.shared.fetchMaterialJob(app.baseURL, jobId: jid) {
                        updateStatus(vid) { $0.serverAudioText = job.isDone ? job.message : job.message }
                        if !job.isRunning { break }
                    } else { break }
                }
                await refreshServerStatus(vid: vid)
            } else {
                await refreshServerStatus(vid: vid)
            }
        }

        // 4. 本机模式下若中文未全齐则后台触发翻译并轮询
        if app.engineMode == "local", !Task.isCancelled {
            let zhDoneNow = full.sections.flatMap(\.sentences).filter { !$0.zh.isEmpty }.count
            if zhDoneNow < totalSents, totalSents > 0 {
                updateStatus(vid) { $0.zhText = CoursePrefetchPlanner.zhStatusLabel(done: zhDoneNow, total: totalSents, running: true) }
                _ = try? await APIClient.shared.translateZh(app.baseURL, videoId: vid)
                for _ in 0..<120 {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard let zp = try? await APIClient.shared.fetchZhProgress(app.baseURL, videoId: vid) else { break }
                    updateStatus(vid) { $0.zhText = CoursePrefetchPlanner.zhStatusLabel(done: zp.done, total: zp.total, running: zp.running) }
                    if !zp.running {
                        if let fresh = try? await APIClient.shared.video(app.baseURL, vid, useDiskCache: false) {
                            app.courseCache[vid] = fresh
                            if app.detailCourse?.id == vid, app.activePractice?.course.id != vid {
                                app.detailCourse = fresh
                            }
                        }
                        break
                    }
                }
            } else if totalSents > 0 {
                updateStatus(vid) { $0.zhText = CoursePrefetchPlanner.zhStatusLabel(done: zhDoneNow, total: totalSents, running: false) }
            }
        }

        // 5. 后续课程预取：按「在学 → 收藏 → 其他」排序优先当前课后面的可播放课
        guard includeNext, prefetchNextEnabled, !Task.isCancelled else {
            updateStatus(vid) { $0.running = false }
            return
        }
        let ordered = CourseLibraryData.sortedVideos(app.catalog, using: app.courseLibrary)
        let nextList = CoursePrefetchPlanner.upNextPlayable(currentID: vid, ordered: ordered, limit: prefetchCount)
        for (idx, nextLite) in nextList.enumerated() {
            if Task.isCancelled || currentFocusVid != vid { break }
            let label = "正在预取第 \(idx + 1)/\(nextList.count) 门：《\(nextLite.title.prefix(22))》"
            updateStatus(vid) { $0.nextCoursesText = label }
            // 字幕/课程 JSON 进缓存
            let nextFull = try? await app.fetchFullVideo(nextLite, forceRefresh: false)
            if let nf = nextFull {
                await APIClient.shared.saveVideoDiskCache(nf)
            }
            // 后续课音频预下载到 Mac 本地
            if await AudioCacheManager.shared.localURLIfCached(nextLite.id) == nil {
                if let stream = try? await APIClient.shared.stream(app.baseURL, nextLite.id) {
                    let raw = stream.resolvedURLPath
                    let audioURL: URL? = raw.hasPrefix("http") ? URL(string: raw) : app.audioProxyURL(raw)
                    if let audioURL {
                        _ = try? await AudioCacheManager.shared.cachedOrDownload(vid: nextLite.id, fullProxyURL: audioURL) { _, _, _ in }
                    }
                }
            }
            // 本机模式下让服务端也预热后续课音频（不翻全课中文，节省算力）
            _ = try? await APIClient.shared.startServerPrefetch(app.baseURL, videoId: nextLite.id, downloadAudio: true, zh: false)
        }
        if currentFocusVid == vid {
            let doneText = nextList.isEmpty ? "暂无可预取的后续课程" : "已预取后续 \(nextList.count) 门课程（字幕 + 音频）"
            updateStatus(vid) { $0.nextCoursesText = doneText }
        }
        updateStatus(vid) { $0.running = false }
    }
}
