import Foundation
import SwiftUI
import AppKit
import Combine
import ShadowCore

enum ExportDataKind: String, CaseIterable, Identifiable {
    case vocab, phrases, lessons
    var id: String { rawValue }
    var title: String {
        switch self {
        case .vocab: return "生词本"
        case .phrases: return "短语库"
        case .lessons: return "精讲库"
        }
    }
}

enum SidebarItem: String, CaseIterable, Identifiable {
    case home, shelf, practice, review, phrases, words, lessons, stats, guide, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .shelf: return "学习"
        case .practice: return "跟读工作台"
        case .review: return "复习"
        case .phrases: return "短语"
        case .words: return "单词"
        case .lessons: return "精讲"
        case .stats: return "成长"
        case .guide: return "怎么学"
        case .settings: return "设置"
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .shelf: return "books.vertical"
        case .practice: return "play.circle"
        case .review: return "text.book.closed"
        case .phrases: return "book.closed"
        case .words: return "character.book.closed"
        case .lessons: return "person.2.wave.2"
        case .stats: return "chart.line.uptrend.xyaxis"
        case .guide: return "lightbulb"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    /// 供全局划词浮窗 / AppDelegate 打开现有查词弹窗时取得当前窗口的 AppState。
    static weak var current: AppState?

    let deck: Deck
    private let fileDir: URL
    let db: AppDatabase
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var importModelObservation: AnyCancellable?

    @Published var baseURL: String
    @Published var engineMode: String // "local" = 本机独立引擎（默认），"remote" = 连接远端服务器
    let localEngine = LocalEngine()
    let importModel = CustomImportModel()
    lazy var prefetch: CoursePrefetchManager = CoursePrefetchManager(app: self)
    @Published var health: HealthInfo?
    @Published var healthLoading = false
    @Published var catalog: [Video] = []
    @Published var meta: CatalogMeta?
    @Published var catalogLoading = false
    @Published var catalogError: String?

    @Published var progress = ProgressStore()
    let review = ReviewQueue()
    let vocab = VocabBook()
    let phraseBook = PhraseBook()
    let lessonStore = LessonStore()
    let attemptLog = AttemptLog()
    // v2.0 增量：统一 FSRS 牌组、Prompt 自定义库与全局功能面板开关
    let srsDeck = SrsDeck()
    let promptLibrary = PromptLibrary()
    var pendingSrsRemoveIds: [String] = []
    @Published var srsSyncing = false
    @Published var lastSrsSyncStatus = ""
    @Published var srsSyncBase: String = AppDefaults.defaultBase
    // 账号体系与学习进度云同步（Mac / 后续 iOS 共用）
    @Published var accountUser: AccountUser?
    @Published var accountSyncing = false
    @Published var accountLastSyncStatus = ""
    @Published var accountLastSyncAt: Double = 0
    @Published var accountServerBase: String = AppDefaults.defaultBase
    var accountToken: String = ""
    var accountSyncTask: Task<Void, Never>?
    var accountAutoSyncReady = false
    var accountRestoreInProgress = false
    @Published var showMindMapSheet = false
    @Published var showReportCardSheet = false
    @Published var showPromptLibrarySheet = false
    @Published var showExampleSearchSheet = false
    @Published var showMaterialImportSheet = false
    @Published var showLocalVideoUploadSheet = false
    @Published var localVideoDirPath: String = LocalVideoManager.currentDirectoryURL.path
    @Published var enrichmentStatuses: [String: EnrichmentStatus] = [:]
    @Published var cloudSyncStates: [String: CloudSyncStatus] = [:]
    var enrichmentPollTask: Task<Void, Never>?
    @Published var mindMapTargetCourse: Video? = nil
    @Published var prefs = StudyPrefs()
    @Published var courseLibrary = CourseLibraryData()
    @Published var growthLedger = GrowthLedger()
    @Published var learningTrack: LearningTrack
    @Published var soeConfig = SOEPublicConfig()
    var ls100Archive = LS100Archive()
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
    @Published var globalWordLookup: WordCardContext?
    @Published var courseCache: [String: Video] = [:] // id -> 全文 Video
    @Published var toast: String?

    init() {
        deck = Deck.loadBundled()
        let isTestMode = CommandLine.arguments.contains("--ui-snapshot") || CommandLine.arguments.contains("--selfcheck") || CommandLine.arguments.contains("--mode-audit")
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
        db = AppDatabase.configureDefault(url: dir.appendingPathComponent("shadowing.sqlite"))
        db.migrateLegacyIfNeeded(dataDir: dir)
        MicRecorder.outputDirectory = dir.appendingPathComponent("recordings", isDirectory: true)
        ClipExtractor.workDirectory = dir.appendingPathComponent("clips", isDirectory: true)

        let savedMode = AppSettings.string("shadow.engineMode", default: "local")
        let initialMode = (savedMode == "remote") ? "remote" : "local"
        engineMode = initialMode
        if initialMode == "local" {
            baseURL = "http://127.0.0.1:18765"
        } else {
            baseURL = AppSettings.string("shadow.serverBase", default: AppDefaults.defaultBase)
        }
        var localProgress = ProgressStore()
        if let p: ProgressStore = db.loadState("progress") {
            localProgress = p
        }
        progress = localProgress
        var localLib = CourseLibraryData()
        if let lib: CourseLibraryData = db.loadState("course_library") {
            localLib = lib
        } else if !localProgress.last.vid.isEmpty, localProgress.last.sec > 0 {
            localLib.recordStudy(vid: localProgress.last.vid, sec: localProgress.last.sec,
                                 sentence: localProgress.last.s, now: Date().timeIntervalSince1970)
        }
        courseLibrary = localLib
        review.replaceAll(db.loadReview())
        vocab.replaceAll(db.loadVocab())
        let phLoaded = db.loadPhrases()
        phraseBook.replaceAll(order: phLoaded.order, items: phLoaded.items)
        lessonStore.replaceAll(db.loadLessons())
        attemptLog.replaceAll(db.loadAttempts())
        let srsLoaded = db.loadSrs()
        var dict: [String: SrsCard] = [:]
        for c in srsLoaded { dict[c.id] = c }
        srsDeck.replaceAll(order: srsLoaded.map { $0.id }, items: dict)
        if db.metaValue("srs_initialized") != "1" {
            // 首次进入统一复习中心：若旧版已有 srs_deck.json 则完全保留其 FSRS 进度；
            // 仅从未生成过 srs_deck.json 时才合并旧三源（review/vocab/phraseBook）。
            if db.metaValue("srs_legacy_file_present") != "1" {
                srsDeck.migrateLegacy(review: review, phrases: phraseBook, vocab: vocab)
            }
            db.setMeta("srs_initialized", "1")
            db.saveSrs(cards: srsDeck.all)
        }
        let promptRows = db.loadPrompts()
        if !promptRows.isEmpty { promptLibrary.replaceAll(promptRows) }
        db.savePrompts(promptLibrary.items)
        pendingSrsRemoveIds = AppSettings.stringArray("shadow.srsRemovedIds")
        srsSyncBase = AppSettings.string("shadow.srsSyncBase", default: AppDefaults.defaultBase)
        if let p: StudyPrefs = db.loadState("prefs") {
            prefs = p
        }
        if CommandLine.arguments.contains("--open-import-sheet") {
            let prefill: String? = {
                guard let i = CommandLine.arguments.firstIndex(of: "--open-import-sheet"), i + 1 < CommandLine.arguments.count else { return nil }
                let next = CommandLine.arguments[i + 1]
                return next.hasPrefix("-") ? nil : next
            }()
            selection = .shelf
            importModel.openSheet(prefill: prefill)
        }
        if let g: GrowthLedger = db.loadState("growth") {
            growthLedger = g
        }
        ls100Archive = (db.loadState("ls100") as LS100Archive?) ?? LS100Archive()
        let savedTrack = AppSettings.string("shadow.learningTrack", default: "sevenStep")
        learningTrack = LearningTrack.from(storageRaw: savedTrack)
        soeConfig.enabled = AppSettings.bool("shadow.soeEnabled", default: true)
        // importModel 是嵌套的 ObservableObject：仅修改 isPresented 不会自动刷新
        // 观察 AppState 的首页与根窗口。转发其变化，保证首页点击「添加链接」立即弹出，
        // 同时让导入进度、错误与完成状态在所有入口实时可见。
        importModelObservation = importModel.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        saveStudyNow()
        loadStoredAccountSession()
        accountAutoSyncReady = true
        Self.current = self
    }

    /// 从划词浮窗 / 菜单打开现有查词弹窗（显示翻译详情内容）。
    func openWordLookup(with text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        globalWordLookup = WordCardContext(raw: clean, ctxS: nil, ctxSi: 0, ctxWi: 0,
                                            autoSpeak: LanguagePair.detect(for: clean) == .enToZh)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "ShadowingTalk" && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    var soeUsable: Bool { soeConfig.configured && (soeConfig.enabled && AppSettings.bool("shadow.soeEnabled", default: true)) }

    func setLearningTrack(_ track: LearningTrack) {
        guard let old = activePractice else {
            if learningTrack == track { return }
            learningTrack = track
            AppSettings.set(track.rawValue, forKey: "shadow.learningTrack")
            return
        }
        let targetMode: PracticeMode = old.section.sentences.isEmpty ? .freeListen : track.practiceMode
        if learningTrack == track, old.mode == targetMode { return }

        learningTrack = track
        AppSettings.set(track.rawValue, forKey: "shadow.learningTrack")

        // 无缝重建到同课程、同小节、同句的新模式会话（静音待命不自动外放），不再把会话置 nil 让工作台变空白页
        let resumeS = old.displaySentenceIndex
        let resumeStep = track == .sevenStep ? old.P.step : nil
        let keepQuick = track == .sevenStep ? old.P.quick : false
        let course = old.course
        let sec = old.section
        old.stopAll()
        let newS = PracticeSession(app: self, full: course, section: sec, resumeS: resumeS,
                                   quick: keepQuick, mode: targetMode,
                                   resumeStep: resumeStep, autoplayOnEnter: false)
        activePractice = newS
        saveLastSession(LastSession(vid: course.id, sec: sec.n, s: newS.P.s, step: newS.P.step,
                                    quick: newS.P.quick, isRest: sec.sentences.isEmpty, restIndex: 0))
        newS.onEnter()
        showToast("已切换至「\(track.fullTitle)」，保持在第 \(sec.n) 节第 \(resumeS + 1) 句 · 按空格开始")
    }

    /// 明确退出练习回小节列表：彻底清理会话引用（避免留下 stopAll 后 focusTimer 已销毁的僵尸会话被侧栏重新打开）。
    func exitPracticeToShelf() {
        guard let s = activePractice else { selection = .shelf; return }
        s.stopAll()
        detailCourse = s.course
        detailOrigin = .shelf
        activePractice = nil
        selection = .shelf
    }

    func refreshSOEConfig() async {
        if let cfg = try? await APIClient.shared.fetchSOEConfig(baseURL) {
            soeConfig = cfg
        }
    }

    var vocabRevision: Int { studyStamp }
    var dataDirectory: URL { fileDir }
    var growth: GrowthSummary {
        GrowthSummary.compute(progress: progress, ledger: growthLedger, phrases: phraseBook, lessons: lessonStore)
    }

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
        db.saveState("progress", progress)
        db.saveReview(items: review.all)
        db.saveVocab(vocab.items)
        db.savePhrases(order: phraseBook.order, items: phraseBook.items)
        db.saveLessons(lessonStore.lessons)
        db.saveAttempts(attemptLog.records)
        db.saveSrs(cards: srsDeck.all)
        db.savePrompts(promptLibrary.items)
        db.saveState("prefs", prefs)
        db.saveState("growth", growthLedger)
        saveCourseLibraryNow()
        if accountAutoSyncReady && !accountToken.isEmpty && !accountRestoreInProgress {
            scheduleAccountSync()
        }
    }

    func saveCourseLibraryNow() {
        db.saveState("course_library", courseLibrary)
        if accountAutoSyncReady && !accountToken.isEmpty && !accountRestoreInProgress {
            scheduleAccountSync()
        }
    }

    // MARK: - 课程收藏、正在学章节标记与最近学习记录

    @discardableResult
    func toggleFavoriteCourse(_ vid: String) -> Bool {
        let fav = courseLibrary.toggleFavorite(vid: vid)
        saveCourseLibraryNow()
        objectWillChange.send()
        showToast(fav ? "已收藏课程，首页与语料册将优先展示" : "已取消收藏")
        return fav
    }

    func markCourseStudying(_ vid: String, section: Int) {
        guard section > 0 else { return }
        courseLibrary.markStudying(vid: vid, section: section)
        saveCourseLibraryNow()
        objectWillChange.send()
        showToast("已标记「我在学」：本课第 \(section) 节")
    }

    func toggleStudyMark(vid: String, section: Int) {
        if courseLibrary.markedSection(for: vid) == section {
            clearStudyMark(vid)
        } else {
            markCourseStudying(vid, section: section)
        }
    }

    func clearStudyMark(_ vid: String) {
        courseLibrary.clearMark(vid: vid)
        saveCourseLibraryNow()
        objectWillChange.send()
        showToast("已取消本课的「正在学」标记（收藏与学习记录保留）")
    }

    private var studyActivityThrottle: [String: Double] = [:]

    /// 进入练习、切句或切节时自动更新「最近学习」时间与学到的小节（15 秒内同节同句不重复写盘）。
    func recordStudyActivity(vid: String, sec: Int, sentence: Int) {
        guard !vid.isEmpty, sec > 0 else { return }
        let now = Date().timeIntervalSince1970
        let prevTs = studyActivityThrottle[vid] ?? 0
        let prev = courseLibrary.entry(for: vid)
        if prev?.lastStudiedSec != sec || prev?.lastStudiedSentence != sentence || now - prevTs >= 15 {
            studyActivityThrottle[vid] = now
            courseLibrary.recordStudy(vid: vid, sec: sec, sentence: sentence, now: now)
            saveCourseLibraryNow()
        }
    }

    /// 直接进入课程被标记为「我在学」的小节（未手动标记时退回最近学习小节或下一未练小节）。
    func startMarkedStudy(_ lite: Video) async {
        let secN = courseLibrary.markedSection(for: lite.id) ?? 0
        if let full = try? await fetchFullVideo(lite, forceRefresh: false) {
            let target = full.sections.first(where: { $0.n == secN })
                ?? full.sections.first(where: { $0.n == courseLibrary.entry(for: lite.id)?.lastStudiedSec })
                ?? full.sections.first(where: { !progress.isDone(full.id, $0.n) })
                ?? full.sections.first
            if let target {
                let e = courseLibrary.entry(for: lite.id)
                let resumeS = (e?.lastStudiedSec == target.n) ? (e?.lastStudiedSentence ?? 0) : 0
                startPractice(full: full, section: target, resumeS: min(max(0, resumeS), max(0, target.sentences.count - 1)))
            }
        } else {
            await openCourse(lite, origin: .home)
            showToast("正在打开课程目录，请手动选择小节开始学习")
        }
    }

    func loadLS100Progress(vid: String, sec: Int) -> LS100SectionProgress {
        ls100Archive.sections[LS100Archive.key(vid: vid, sec: sec)] ?? LS100SectionProgress()
    }

    func saveLS100Progress(_ p: LS100SectionProgress, vid: String, sec: Int) {
        ls100Archive.sections[LS100Archive.key(vid: vid, sec: sec)] = p
        db.saveState("ls100", ls100Archive)
        if accountAutoSyncReady && !accountToken.isEmpty && !accountRestoreInProgress {
            scheduleAccountSync()
        }
    }

    func savePrefs() {
        db.saveState("prefs", prefs)
        objectWillChange.send()
    }

    // MARK: - 短语本、精讲缓存与录音历史操作

    @discardableResult
    func togglePhrase(english: String, vid: String, courseTitle: String, sec: Int, si: Int, startMs: Int, endMs: Int, chinese: String? = nil) -> Bool {
        let clean = english.trimmingCharacters(in: .whitespacesAndNewlines)
        // 防御旧调用方：单词永远进入生词本与 SRS 单词卡，不再写入短语库。
        guard SrsCardKind.classify(front: clean) != .word else {
            return toggleVocab(wordKey: clean, atLabel: "今天")
        }
        let id = PhraseBook.makeID(english: clean, vid: vid, startMs: startMs)
        if phraseBook.contains(id: id) {
            phraseBook.remove(id: id)
            if let sc = srsDeck.find(kind: .phrase, front: clean) {
                srsDeck.remove(id: sc.id)
                if !pendingSrsRemoveIds.contains(sc.id) { pendingSrsRemoveIds.append(sc.id) }
            }
            notifyStudyChange()
            saveStudyNow()
            showToast("已移出短语库")
            return false
        }
        let zh = chinese ?? LessonBuilder.phraseGloss(deck: deck, text: clean)
        let (_, isNew) = phraseBook.add(english: clean, chinese: zh, vid: vid, courseTitle: courseTitle,
                                        sec: sec, si: si, startMs: startMs, endMs: endMs)
        addSrsPhrase(front: clean, back: zh, vid: vid, courseTitle: courseTitle, startMs: startMs, endMs: endMs, sourceZh: zh)
        notifyStudyChange()
        showToast(isNew ? "已收藏到短语库" : "短语已更新")
        return true
    }

    func isPhraseSaved(english: String, vid: String, startMs: Int) -> Bool {
        phraseBook.contains(id: PhraseBook.makeID(english: english, vid: vid, startMs: startMs))
    }

    func removePhrase(id: String) { phraseBook.remove(id: id); notifyStudyChange() }
    func markPhraseReview(id: String, remembered: Bool) {
        phraseBook.markReview(id: id, remembered: remembered)
        notifyStudyChange()
    }
    func updatePhrase(id: String, chinese: String, note: String) {
        phraseBook.updateText(id: id, chinese: chinese, note: note)
        notifyStudyChange()
    }

    func saveLesson(_ l: IntensiveLesson) {
        lessonStore.upsert(l)
        notifyStudyChange()
    }
    func deleteLesson(id: String) { lessonStore.remove(id: id); notifyStudyChange() }

    func recordAttempt(vid: String, sec: Int, si: Int, s: Sentence, path: String, durMs: Int, sc: ShadowScore.Result) {
        let fmt = DateFormatter(); fmt.dateFormat = "HH:mm:ss"
        let ts = Date().timeIntervalSince1970
        let rec = AttemptRecord(vid: vid, sec: sec, si: si, sentence: s.text, startMs: s.startMs, endMs: s.endMs,
                                ts: ts, timeLabel: fmt.string(from: Date()), path: path, durMs: durMs,
                                total: sc.total, valid: sc.valid, grade: sc.grade)
        attemptLog.add(rec)
        progress.recordScore(ScoreRecord(date: Dates.ymd(Dates.today()), vid: vid, sentence: s.text,
                                         total: sc.total, grade: sc.grade,
                                         rhythm: sc.rhythm, complete: sc.complete,
                                         fluency: sc.fluency, volume: sc.volume, onset: sc.onset))
        growthLedger.recordPracticedSentence("\(vid):\(s.startMs)")
        notifyStudyChange()
    }

    func exportRows(for kind: ExportDataKind) -> [[String]] {
        switch kind {
        case .vocab:
            return vocab.items.values.sorted { $0.word < $1.word }.map { v in
                let e = deck.words[v.word]
                return [v.word, e?.p ?? "", e?.zh ?? "", "", v.at, "生词本", "", VocabBook.dueLabel(v.st)]
            }
        case .phrases:
            return phraseBook.all.map { p in
                [p.english, "", p.chinese, p.english, p.note, "\(p.courseTitle) · 第\(p.sec)节",
                 "\(Fmt.fmtMs(p.startMs))–\(Fmt.fmtMs(p.endMs))", "短语"]
            }
        case .lessons:
            return lessonStore.lessons.map { l in
                [l.english, "", l.overallMeaning, l.context.prefix(2).joined(separator: " / "),
                 l.cards.map { "\($0.title)：\($0.focus)" }.joined(separator: "；"),
                 l.courseTitle, "\(Fmt.fmtMs(l.startMs))–\(Fmt.fmtMs(l.endMs))", "精讲"]
            }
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
        recordStudyActivity(vid: s.vid, sec: s.sec, sentence: s.s)
        saveStudyDebounced()
    }

    func toggleVocab(wordKey: String, atLabel: String) -> Bool {
        let exists = vocab.toggle(wordKey, atLabel: atLabel)
        if exists {
            let e = deck.words[wordKey]
            let clean = wordKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind = SrsCardKind.classify(front: clean)
            srsDeck.upsert(SrsCard(id: SrsDeck.makeID(kind: kind, front: clean), kind: kind.rawValue,
                                   front: clean, back: e?.zh ?? "", ipa: e?.p ?? "",
                                   dueDay: Dates.today(), originDevice: "mac"))
        } else if let sc = srsDeck.find(kind: .word, front: wordKey) ?? srsDeck.find(kind: .phrase, front: wordKey) {
            srsDeck.remove(id: sc.id)
            if !pendingSrsRemoveIds.contains(sc.id) { pendingSrsRemoveIds.append(sc.id) }
        }
        saveStudyNow()
        notifyStudyChange()
        showToast(exists ? "已加入生词本与复习中心：\(wordKey)" : "已移出生词本：\(wordKey)")
        return exists
    }

    func toggleReview(chunk: String, vid: String, sec: Int, si: Int) {
        let today = Dates.today()
        if review.contains(chunk) {
            review.remove(chunk)
            if let sc = srsDeck.find(kind: .phrase, front: chunk) {
                srsDeck.remove(id: sc.id)
                if !pendingSrsRemoveIds.contains(sc.id) { pendingSrsRemoveIds.append(sc.id) }
            }
            showToast("已移出明日复习队列")
        } else {
            review.add(chunk, vid: vid, sec: sec, si: si, today: today)
            addSrsPhrase(front: chunk, back: "", vid: vid)
            showToast("已加入复习中心（明天到期）")
        }
        notifyStudyChange()
    }

    // MARK: - 网络加载

    func refreshHealthAndCatalog(base: String? = nil) async {
        healthLoading = true
        catalogLoading = true
        catalogError = nil

        if engineMode == "local" {
            let localBase = (base != nil && LocalEngine.isLocalhostURL(base!)) ? base! : await localEngine.ensureStarted()
            guard !localBase.isEmpty else {
                health = nil
                catalogError = localEngine.errorMessage.isEmpty ? "本机独立引擎启动失败" : localEngine.errorMessage
                healthLoading = false
                catalogLoading = false
                return
            }
            baseURL = localBase
            do {
                let h = try await APIClient.shared.health(localBase)
                health = h
            } catch {
                health = nil
                catalogError = error.localizedDescription
            }
            healthLoading = false
            do {
                let c = try await APIClient.shared.catalog(localBase)
                catalog = c.videos
                meta = c.meta
                catalogError = nil
            } catch {
                catalogError = error.localizedDescription
            }
            if let scfg = try? await APIClient.shared.fetchSOEConfig(localBase) {
                soeConfig = scfg
            }
            try? await APIClient.shared.syncLocalVideoDir(localBase, videoDir: LocalVideoManager.currentDirectoryURL.path)
            await refreshEnrichmentStatuses()
            catalogLoading = false
            return
        }

        let b = APIClient.shared.normalizeBase(base ?? baseURL)
        baseURL = b
        AppSettings.set(b, forKey: "shadow.serverBase")
        do {
            let h = try await APIClient.shared.health(b)
            health = h
        } catch {
            health = nil
            if base != nil { showToast(error.localizedDescription) }
        }
        healthLoading = false

        do {
            let c = try await APIClient.shared.catalog(b)
            catalog = c.videos
            meta = c.meta
        } catch {
            catalogError = error.localizedDescription
        }
        if let scfg = try? await APIClient.shared.fetchSOEConfig(b) {
            soeConfig = scfg
        }
        catalogLoading = false
    }

    func setEngineMode(_ mode: String, remoteBase: String? = nil) async {
        let next = (mode == "remote") ? "remote" : "local"
        if next == engineMode {
            if next == "local" { await refreshHealthAndCatalog() }
            return
        }
        activePractice?.stopAll()
        activePractice = nil
        detailCourse = nil
        courseCache = [:]
        engineMode = next
        AppSettings.set(next, forKey: "shadow.engineMode")
        if next == "local" {
            await refreshHealthAndCatalog()
        } else {
            localEngine.stopSync()
            let saved = remoteBase ?? AppSettings.string("shadow.serverBase", default: AppDefaults.defaultBase)
            baseURL = APIClient.shared.normalizeBase(saved)
            AppSettings.set(baseURL, forKey: "shadow.serverBase")
            await refreshHealthAndCatalog(base: baseURL)
        }
    }

    func restartLocalEngineWithProxy(_ proxy: String) async -> Bool {
        activePractice?.stopAll()
        activePractice = nil
        courseCache = [:]
        let b = await localEngine.restartWithProxy(proxy)
        guard !b.isEmpty else {
            catalogError = localEngine.errorMessage
            return false
        }
        baseURL = b
        let llmBase = AppSettings.string("shadow.llmBase")
        let llmKey = AppSettings.string("shadow.llmKey")
        let llmModel = AppSettings.string("shadow.llmModel")
        if !llmBase.isEmpty {
            try? await APIClient.shared.configureLocalLLM(b, llmBase: llmBase, key: llmKey, model: llmModel)
        }
        await refreshHealthAndCatalog(base: b)
        return health != nil
    }

    func applyLocalLLMConfig(llmBase: String, key: String, model: String) async -> Bool {
        AppSettings.set(llmBase, forKey: "shadow.llmBase")
        AppSettings.set(key, forKey: "shadow.llmKey")
        AppSettings.set(model, forKey: "shadow.llmModel")
        let b = engineMode == "local" ? await localEngine.ensureStarted() : ""
        guard !b.isEmpty else { return false }
        if llmBase.trimmingCharacters(in: .whitespaces).isEmpty {
            try? await APIClient.shared.configureLocalLLM(b, llmBase: "", key: "", model: model.isEmpty ? "deepseek-chat" : model)
            await refreshHealthAndCatalog(base: b)
            return health != nil
        }
        try? await APIClient.shared.configureLocalLLM(b, llmBase: llmBase, key: key, model: model)
        await refreshHealthAndCatalog(base: b)
        return health != nil
    }

    func fetchFullVideo(_ lite: Video, forceRefresh: Bool = false) async throws -> Video {
        if !forceRefresh, let cached = courseCache[lite.id], cached.sections.contains(where: { !$0.sentences.isEmpty }) || !lite.audioPlayable {
            return cached
        }
        do {
            let v = try await APIClient.shared.video(baseURL, lite.id)
            courseCache[v.id] = v
            return v
        } catch {
            if let cached = courseCache[lite.id], !cached.sections.isEmpty { return cached }
            throw error
        }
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
        // 已有同课内容时静默刷新，不再整页闪 loading；且强制拉最新字幕/中文（不命中旧内存缓存）
        detailLoading = (detailCourse?.id != lite.id)
        detailError = nil
        if selection != .shelf { selection = .shelf }
        do {
            let v = try await fetchFullVideo(lite, forceRefresh: true)
            // 合并 lite 的 audioPlayable/audioSource 与全文的小节
            detailCourse = v
            prefetch.onCourseOpened(v)
        } catch {
            detailError = error.localizedDescription
        }
        detailLoading = false
    }

    func audioProxyURL(_ proxyPath: String) -> URL? {
        if proxyPath.hasPrefix("file://") || proxyPath.hasPrefix("http://") || proxyPath.hasPrefix("https://") {
            return URL(string: proxyPath)
        }
        if proxyPath.hasPrefix("/") && FileManager.default.fileExists(atPath: proxyPath) {
            return URL(fileURLWithPath: proxyPath)
        }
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

    func startPractice(full: Video, section: CourseSection, resumeS: Int = 0, quick: Bool = false, mode: PracticeMode? = nil, resumeStep: Int? = nil, fullCourseMode: Bool = false) {
        // 默认严格服从全局唯一学习路线（首页右上角选定）；显式 mode 仅供内部工具/快照测试使用
        let baseMode = mode ?? learningTrack.practiceMode
        let effectiveMode: PracticeMode = section.sentences.isEmpty ? .freeListen : baseMode
        let s = PracticeSession(app: self, full: full, section: section, resumeS: resumeS, quick: quick, mode: effectiveMode, resumeStep: resumeStep, fullCourseMode: fullCourseMode)
        activePractice?.stopAll()
        activePractice = s
        detailCourse = full
        selection = .practice
        saveLastSession(LastSession(vid: full.id, sec: s.section.n, s: s.P.s, step: s.P.step, quick: s.P.quick, isRest: s.section.sentences.isEmpty, restIndex: 0))
        s.onEnter()
        prefetch.onStudyStarted(full)
    }

    /// 「完整开始（全课）」：整门课合并为一个完整学习单元（不分小节、一条完整视频时间轴、一份完整字幕列表）。
    /// startFromUnfinished 为 true 时从首个未完成真实小节的首句（在整课大列表中的位置）继续。
    func startFullCoursePractice(full: Video, startFromUnfinished: Bool = false) {
        guard let merged = FullCoursePlanner.mergedSection(in: full.sections, courseDurationSec: full.durationSec) else {
            showToast("本课暂无带逐句字幕的内容，无法开启全课完整模式")
            return
        }
        var resumeS = 0
        if startFromUnfinished {
            resumeS = FullCoursePlanner.resumeIndexForFirstUnfinished(in: full.sections, mergedSentences: merged.sentences) {
                self.progress.isDone(full.id, $0)
            }
        }
        startPractice(full: full, section: merged, resumeS: resumeS, fullCourseMode: true)
        showToast("已开启全课完整模式：不分小节 · 完整音频与全课 \(merged.sentences.count) 句 · 当前路线「\(learningTrack.title)」")
    }

    func resumeLast() async {
        let last = progress.last
        guard !last.vid.isEmpty else { showToast("还没有学习记录，先挑一门课程开始吧"); return }
        if last.sec == FullCoursePlanner.fullCourseSectionN {
            // 上次学习的是「全课完整模式」：直接恢复整课合并单元与上次句子位置
            var full = detailCourse?.id == last.vid ? detailCourse : nil
            if full == nil, let lite = catalog.first(where: { $0.id == last.vid }) {
                await openCourse(lite, origin: .home)
                full = detailCourse
            }
            if full == nil { full = try? await APIClient.shared.video(baseURL, last.vid) }
            if let full {
                startPractice(full: full, section: full.sections.first!, resumeS: last.s, quick: last.quick, resumeStep: last.step, fullCourseMode: true)
                return
            }
        }
        if let lite = catalog.first(where: { $0.id == last.vid }) {
            await openCourse(lite, origin: .home)
            if let full = detailCourse,
               let sec = ModePolicy.findLastSection(in: full.sections, restSections: full.restSections, last: last) ?? full.sections.first {
                let rest = sec.sentences.isEmpty
                startPractice(full: full, section: sec, resumeS: rest ? 0 : last.s, quick: rest ? false : last.quick, resumeStep: rest ? 0 : last.step)
            } else {
                showToast("找不到上次学习的小节，请从课程目录重新进入")
            }
        } else if let full = try? await APIClient.shared.video(baseURL, last.vid),
                  let sec = ModePolicy.findLastSection(in: full.sections, restSections: full.restSections, last: last) ?? full.sections.first {
            let rest = sec.sentences.isEmpty
            startPractice(full: full, section: sec, resumeS: rest ? 0 : last.s, quick: rest ? false : last.quick, resumeStep: rest ? 0 : last.step)
        } else {
            showToast("找不到上次学习的课程")
        }
    }
}
