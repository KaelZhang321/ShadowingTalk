import Foundation
import ShadowCore

extension AppState {
    // MARK: - 星标收词（单词/短语/句块统一进 SRS 牌组）

    func isWordCollectedInSrs(_ word: String) -> Bool {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return false }
        if srsDeck.find(kind: .word, front: w) != nil { return true }
        return srsDeck.find(kind: .phrase, front: w) != nil
    }

    @discardableResult
    func toggleSrsWord(front: String, ipa: String = "", back: String = "", note: String = "",
                       sourceSentence: String = "", sourceZh: String = "",
                       contextBefore: String = "", contextAfter: String = "",
                       vid: String = "", courseTitle: String = "", sec: Int = 0, si: Int = 0,
                       startMs: Int = 0, endMs: Int = 0) -> Bool {
        let clean = front.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        let isSingleWord = !clean.contains(" ")
        let kind: SrsCardKind = isSingleWord ? .word : .phrase
        if let existing = srsDeck.find(kind: kind, front: clean) {
            srsDeck.remove(id: existing.id)
            if !pendingSrsRemoveIds.contains(existing.id) { pendingSrsRemoveIds.append(existing.id) }
            UserDefaults.standard.set(pendingSrsRemoveIds, forKey: "shadow.srsRemovedIds")
            notifyStudyChange()
            saveStudyNow()
            showToast("已从复习中心移除「\(clean)」")
            return false
        }
        let card = SrsCard(id: SrsDeck.makeID(kind: kind, front: clean), kind: kind.rawValue,
                           front: clean, back: back, ipa: ipa, note: note,
                           sourceSentence: sourceSentence, sourceZh: sourceZh,
                           contextBefore: contextBefore, contextAfter: contextAfter,
                           vid: vid, courseTitle: courseTitle, sec: sec, si: si, startMs: startMs, endMs: endMs,
                           dueDay: Dates.today(), originDevice: "mac")
        srsDeck.upsert(card)
        notifyStudyChange()
        saveStudyNow()
        showToast("已星标收进复习中心（FSRS）：\(clean)")
        return true
    }

    func addSrsPhrase(front: String, back: String, vid: String = "", courseTitle: String = "",
                      startMs: Int = 0, endMs: Int = 0, sourceZh: String = "") {
        let clean = front.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let card = SrsCard(id: SrsDeck.makeID(kind: .phrase, front: clean), kind: SrsCardKind.phrase.rawValue,
                           front: clean, back: back, sourceSentence: clean, sourceZh: sourceZh,
                           vid: vid, courseTitle: courseTitle, startMs: startMs, endMs: endMs,
                           dueDay: Dates.today(), originDevice: "mac")
        srsDeck.upsert(card)
        notifyStudyChange()
        saveStudyNow()
    }

    func removeSrsCard(id: String) {
        srsDeck.remove(id: id)
        if !pendingSrsRemoveIds.contains(id) { pendingSrsRemoveIds.append(id) }
        UserDefaults.standard.set(pendingSrsRemoveIds, forKey: "shadow.srsRemovedIds")
        notifyStudyChange()
        saveStudyNow()
    }

    // MARK: - 跨端 SRS 同步（Mac ↔ 云端/TV 服务端）

    func setSrsSyncBase(_ url: String) {
        let u = APIClient.shared.normalizeBase(url.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !u.isEmpty else { return }
        srsSyncBase = u
        UserDefaults.standard.set(u, forKey: "shadow.srsSyncBase")
    }

    func syncSrsWithServer() async {
        guard !srsSyncing else { return }
        srsSyncing = true
        defer { srsSyncing = false }
        saveStudyNow()
        let base = APIClient.shared.normalizeBase(srsSyncBase)
        do {
            let remote = try await APIClient.shared.srsFetch(base)
            srsDeck.mergeRemote(remote)
            let merged = try await APIClient.shared.srsMerge(base, cards: srsDeck.all, removeIds: pendingSrsRemoveIds)
            srsDeck.mergeRemote(merged)
            pendingSrsRemoveIds = []
            UserDefaults.standard.set([], forKey: "shadow.srsRemovedIds")
            saveStudyNow()
            notifyStudyChange()
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            lastSrsSyncStatus = "已同步 \(df.string(from: Date())) · 共 \(srsDeck.size) 张卡"
            showToast("复习卡同步完成：共 \(srsDeck.size) 张")
        } catch {
            lastSrsSyncStatus = "同步失败：\(error.localizedDescription)（本地数据完好）"
            showToast("跨端同步暂未完成：\(error.localizedDescription)")
        }
    }

    // MARK: - Prompt 卡片库持久化

    func savePromptLibraryNow() {
        if let d = promptLibrary.encoded() {
            try? d.write(to: dataDirectory.appendingPathComponent("prompts.json"), options: .atomic)
        }
        notifyStudyChange()
    }

    // MARK: - 思维导图持久化与跳句

    private var mindMapDir: URL {
        let dir = dataDirectory.appendingPathComponent("mindmaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func loadMindMap(vid: String) -> MindMapDocument? {
        let safe = vid.replacingOccurrences(of: "/", with: "_")
        guard let d = try? Data(contentsOf: mindMapDir.appendingPathComponent("\(safe).json")) else { return nil }
        return try? JSONDecoder().decode(MindMapDocument.self, from: d)
    }

    func saveMindMap(_ doc: MindMapDocument) {
        let safe = doc.videoId.replacingOccurrences(of: "/", with: "_")
        if let d = try? JSONEncoder().encode(doc) {
            try? d.write(to: mindMapDir.appendingPathComponent("\(safe).json"), options: .atomic)
        }
    }

    /// 跳到任意课程指定时间点的句子直接开始跟读（用于例句搜索、SRS 出处与导图节点点击）。
    func jumpToCourseSentence(vid: String, startMs: Int, endMs: Int) async {
        var full: Video? = nil
        if vid.hasPrefix("imp_") && localEngine.baseURL.isEmpty == false {
            full = try? await APIClient.shared.video(localEngine.baseURL, vid)
        }
        if full == nil { full = await videoById(vid) }
        guard let full else {
            showToast("找不到该句所属的课程字幕")
            return
        }
        var flat: [(CourseSection, Int, Sentence)] = []
        for sec in full.sections where !sec.sentences.isEmpty {
            for (i, s) in sec.sentences.enumerated() { flat.append((sec, i, s)) }
        }
        let exact = flat.filter { $0.2.startMs == startMs }
        let covering = flat.filter { $0.2.startMs <= startMs && startMs < $0.2.endMs }.sorted { $0.2.startMs > $1.2.startMs }
        guard let pick = exact.first ?? covering.first ?? flat.first else {
            showToast("该课程暂无可用字幕句子")
            return
        }
        if activePractice != nil { activePractice?.stopAll() }
        startPractice(full: full, section: pick.0, resumeS: pick.1)
    }
}
