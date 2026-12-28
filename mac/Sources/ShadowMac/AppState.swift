import Foundation
import SwiftUI
import AppKit
import ShadowCore

enum SidebarItem: String, CaseIterable, Identifiable {
    case home, shelf, practice, review, words, stats, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .shelf: return "在线语料册"
        case .practice: return "跟读练习"
        case .review: return "明日复习"
        case .words: return "生词与词库"
        case .stats: return "学习记录"
        case .settings: return "设置与诊断"
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "square.grid.2x2.fill"
        case .practice: return "waveform.circle.fill"
        case .review: return "calendar.badge.clock"
        case .words: return "text.book.closed.fill"
        case .stats: return "chart.bar.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    let deck: Deck
    private let fileDir: URL
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    @Published var baseURL: String
    @Published var health: HealthInfo?
    @Published var healthLoading = false
    @Published var catalog: [Video] = []
    @Published var meta: CatalogMeta?
    @Published var catalogLoading = false
    @Published var catalogError: String?

    @Published var progress = ProgressStore()
    let review = ReviewQueue()
    let vocab = VocabBook()
    private var studyStamp = 0

    @Published var selection: SidebarItem = .home {
        didSet {
            if selection != .practice || oldValue != .practice {
                if oldValue == .practice && selection != .practice {
                    activePractice?.suspendAudioOnBackground()
                }
            }
        }
    }
    @Published var detailCourse: Video? // 在语料册中打开的课程详情（已拉全文）
    @Published var detailLoading = false
    @Published var detailError: String?
    @Published var detailOrigin: SidebarItem = .shelf // 从首页还是语料册点进详情，返回时回到哪里

    @Published var activePractice: PracticeSession?
    @Published var courseCache: [String: Video] = [:] // id -> 全文 Video
    @Published var toast: String?

    init() {
        deck = Deck.loadBundled()
        let isTestMode = CommandLine.arguments.contains("--ui-snapshot") || CommandLine.arguments.contains("--selfcheck")
        let dir: URL
        if isTestMode {
            dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_shadow_test_support", isDirectory: true)
            if CommandLine.arguments.contains("--ui-snapshot") {
                try? FileManager.default.removeItem(at: dir)
            }
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ParrotShadowing", isDirectory: true)
        }
        fileDir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        baseURL = UserDefaults.standard.string(forKey: "shadow.serverBase") ?? AppDefaults.defaultBase
        if let d = try? Data(contentsOf: dir.appendingPathComponent("progress.json")),
           let p = try? JSONDecoder().decode(ProgressStore.self, from: d) {
            progress = p
        }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("review.json")) { review.restore(from: d) }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("vocab.json")) { vocab.restore(from: d) }
    }

    var vocabRevision: Int { studyStamp }

    func showToast(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { if self?.toast == msg { self?.toast = nil } }
        }
    }

    func notifyStudyChange() {
        studyStamp += 1
        objectWillChange.send()
        saveStudyDebounced()
    }

    func saveStudyDebounced() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.saveStudyNow() }
        }
    }

    func saveStudyNow() {
        if let d = try? JSONEncoder().encode(progress) {
            try? d.write(to: fileDir.appendingPathComponent("progress.json"), options: .atomic)
        }
        if let d = review.encoded() {
            try? d.write(to: fileDir.appendingPathComponent("review.json"), options: .atomic)
        }
        if let d = vocab.encoded() {
            try? d.write(to: fileDir.appendingPathComponent("vocab.json"), options: .atomic)
        }
    }

    func addFocus(seconds: Int) {
        progress.addFocus(seconds: seconds)
        saveStudyDebounced()
    }

    func markSectionDone(_ vid: String, _ secN: Int) {
        progress.markDone(vid, secN)
        notifyStudyChange()
    }

    func saveLastSession(_ s: LastSession) {
        progress.last = s
        saveStudyDebounced()
    }

    func toggleVocab(wordKey: String, atLabel: String) -> Bool {
        let exists = vocab.toggle(wordKey, atLabel: atLabel)
        notifyStudyChange()
        showToast(exists ? "已加入生词本：\(wordKey)" : "已移出生词本：\(wordKey)")
        return exists
    }

    func toggleReview(chunk: String, vid: String, sec: Int, si: Int) {
        let today = Dates.today()
        if review.contains(chunk) {
            review.remove(chunk)
            showToast("已移出明日复习队列")
        } else {
            review.add(chunk, vid: vid, sec: sec, si: si, today: today)
            showToast("已加入明日复习队列（明天到期）")
        }
        notifyStudyChange()
    }

    // MARK: - 网络加载

    func refreshHealthAndCatalog(base: String? = nil) async {
        let b = APIClient.shared.normalizeBase(base ?? baseURL)
        if base != nil {
            baseURL = b
            UserDefaults.standard.set(b, forKey: "shadow.serverBase")
        }
        healthLoading = true
        do {
            let h = try await APIClient.shared.health(b)
            health = h
        } catch {
            health = nil
            showToast(error.localizedDescription)
        }
        healthLoading = false

        catalogLoading = true
        catalogError = nil
        do {
            let c = try await APIClient.shared.catalog(b)
            catalog = c.videos
            meta = c.meta
            // 缓存轻量目录索引，方便下次未刷新前也能显示封面与标题
        } catch {
            catalogError = error.localizedDescription
        }
        catalogLoading = false
    }

    func fetchFullVideo(_ lite: Video) async throws -> Video {
        if let cached = courseCache[lite.id], cached.sections.contains(where: { !$0.sentences.isEmpty }) || !lite.audioPlayable {
            return cached
        }
        let v = try await APIClient.shared.video(baseURL, lite.id)
        courseCache[v.id] = v
        return v
    }

    func videoById(_ id: String) async -> Video? {
        if let v = courseCache[id], !v.sections.isEmpty { return v }
        if let lite = catalog.first(where: { $0.id == id }) {
            return try? await fetchFullVideo(lite)
        }
        if let v = try? await APIClient.shared.video(baseURL, id) {
            courseCache[id] = v
            return v
        }
        return nil
    }

    func openCourse(_ lite: Video, origin: SidebarItem = .shelf) async {
        detailOrigin = origin
        detailLoading = true
        detailError = nil
        if selection != .shelf { selection = .shelf }
        do {
            let v = try await fetchFullVideo(lite)
            // 合并 lite 的 audioPlayable/audioSource 与全文的小节
            detailCourse = v
        } catch {
            detailError = error.localizedDescription
        }
        detailLoading = false
    }

    func audioProxyURL(_ proxyPath: String) -> URL? {
        let base = APIClient.shared.normalizeBase(baseURL)
        let path = proxyPath.hasPrefix("/") ? proxyPath : "/" + proxyPath
        return URL(string: base + path)
    }

    /// 选一门「可播放」课程推荐：优先同级难度且未完成，返回 lite 列表项
    func recommendedPlayable(excludeId: String? = nil) -> Video? {
        let playable = catalog.filter { $0.audioPlayable && $0.id != excludeId }
        if playable.isEmpty { return nil }
        let lvl = activePractice?.course.level ?? ""
        if !lvl.isEmpty, let same = playable.first(where: { $0.level == lvl && progress.doneCount($0.id) < max(1, $0.sections.count) }) {
            return same
        }
        return playable.first { $0.id != progress.last.vid } ?? playable.first
    }

    /// 「今日练习」推荐课程：取一个可播且还有未完成小节的课
    func todayPracticeCandidate() -> Video? {
        let playable = catalog.filter { $0.audioPlayable }
        if let lastId = progress.last.vid as String?, !lastId.isEmpty,
           let found = playable.first(where: { $0.id == lastId }) { return found }
        return playable.first { progress.doneCount($0.id) < max(1, $0.sections.count) } ?? playable.first
    }

    func findNextSectionInFull(_ full: Video, afterN currentN: Int) -> CourseSection? {
        let diffs = full.sections.map { $0.difficulty }
        let done = full.sections.map { progress.isDone(full.id, $0.n) }
        let curIdx = full.sections.firstIndex(where: { $0.n == currentN }) ?? 0
        let next = Plan.nextSection(diffs, done, curIdx)
        if next >= 0 && next < full.sections.count { return full.sections[next] }
        return full.sections.first { !progress.isDone(full.id, $0.n) }
    }

    func switchToPlayableCourse() {
        guard let rec = recommendedPlayable(excludeId: activePractice?.course.id) else {
            showToast("当前目录暂无标记为可播放的其他课程")
            return
        }
        activePractice?.stopAll()
        activePractice = nil
        Task {
            await openCourse(rec, origin: .shelf)
            if let full = detailCourse {
                let sec = full.sections.first ?? CourseSection(id: "", n: 1, startMs: 0, endMs: 30000, startLabel: "", endLabel: "", durationSec: 30, sentenceCount: 0, wpm: 0, level: "", levelBasis: "", difficulty: "", changes: [], sentences: [])
                startPractice(full: full, section: sec, resumeS: 0)
            }
        }
    }

    func startPractice(full: Video, section: CourseSection, resumeS: Int = 0, quick: Bool = false) {
        let s = PracticeSession(app: self, full: full, section: section, resumeS: resumeS, quick: quick)
        activePractice?.stopAll()
        activePractice = s
        detailCourse = full
        selection = .practice
        saveLastSession(LastSession(vid: full.id, sec: section.n, s: s.P.s, step: s.P.step, quick: s.P.quick, isRest: false, restIndex: 0))
        s.onEnter()
    }

    func resumeLast() async {
        let last = progress.last
        guard !last.vid.isEmpty else { showToast("还没有学习记录，先挑一门课程开始吧"); return }
        if let lite = catalog.first(where: { $0.id == last.vid }) {
            await openCourse(lite, origin: .home)
            if let full = detailCourse, let sec = full.sections.first(where: { $0.n == last.sec }) ?? full.sections.first {
                startPractice(full: full, section: sec, resumeS: last.s, quick: last.quick)
            }
        } else if let full = try? await APIClient.shared.video(baseURL, last.vid), let sec = full.sections.first {
            startPractice(full: full, section: sec, resumeS: last.s, quick: last.quick)
        } else {
            showToast("找不到上次学习的课程")
        }
    }
}
