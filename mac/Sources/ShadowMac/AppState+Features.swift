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
        let kind = SrsCardKind.classify(front: clean)
        if let existing = srsDeck.find(kind: kind, front: clean) {
            srsDeck.remove(id: existing.id)
            if !pendingSrsRemoveIds.contains(existing.id) { pendingSrsRemoveIds.append(existing.id) }
            AppSettings.setArray(pendingSrsRemoveIds, forKey: "shadow.srsRemovedIds")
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
        AppSettings.setArray(pendingSrsRemoveIds, forKey: "shadow.srsRemovedIds")
        notifyStudyChange()
        saveStudyNow()
    }

    // MARK: - 跨端 SRS 同步（Mac ↔ 云端/TV 服务端）

    func setSrsSyncBase(_ url: String) {
        let u = APIClient.shared.normalizeBase(url.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !u.isEmpty else { return }
        srsSyncBase = u
        AppSettings.set(u, forKey: "shadow.srsSyncBase")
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
            AppSettings.setArray([], forKey: "shadow.srsRemovedIds")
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
        db.savePrompts(promptLibrary.items)
        db.setMeta("prompts_initialized", "1")
        notifyStudyChange()
    }

    // MARK: - 思维导图持久化与跳句

    func loadMindMap(vid: String) -> MindMapDocument? {
        let safe = vid.replacingOccurrences(of: "/", with: "_")
        guard let d = db.mindMapData(vid: safe) else { return nil }
        return try? JSONDecoder().decode(MindMapDocument.self, from: d)
    }

    func saveMindMap(_ doc: MindMapDocument) {
        let safe = doc.videoId.replacingOccurrences(of: "/", with: "_")
        if let d = try? JSONEncoder().encode(doc) {
            db.saveMindMapData(vid: safe, data: d)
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

    // MARK: - 本地视频管理与后台内容补齐

    func enrichmentStatus(for course: Video) -> EnrichmentStatus? {
        enrichmentStatuses[course.id] ?? course.enrichmentStatus
    }

    func syncLocalVideoDirToEngine() async {
        localVideoDirPath = LocalVideoManager.currentDirectoryURL.path
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else { return }
        try? await APIClient.shared.syncLocalVideoDir(base, videoDir: localVideoDirPath)
    }

    func refreshEnrichmentStatuses() async {
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else { return }
        if let map = try? await APIClient.shared.fetchEnrichmentStatuses(base) {
            let prev = enrichmentStatuses
            enrichmentStatuses = map
            // 若有正在查看的课程精讲数增长，刷新课程缓存以立即看到新生成的译文与精讲
            if let cur = detailCourse,
               let nextSt = map[cur.id],
               (prev[cur.id]?.lessonsDone != nextSt.lessonsDone || prev[cur.id]?.zhDone != nextSt.zhDone) {
                courseCache.removeValue(forKey: cur.id)
                if let refreshed = try? await APIClient.shared.video(base, cur.id) {
                    courseCache[cur.id] = refreshed
                    if detailCourse?.id == cur.id { detailCourse = refreshed }
                }
            }
            let hasActive = map.values.contains { $0.isEnriching }
            if hasActive {
                ensureEnrichmentPolling()
            } else {
                enrichmentPollTask?.cancel()
                enrichmentPollTask = nil
            }
        }
    }

    func ensureEnrichmentPolling() {
        guard enrichmentPollTask == nil else { return }
        enrichmentPollTask = Task { @MainActor [weak self] in
            defer { self?.enrichmentPollTask = nil }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, let self else { break }
                let base = self.localEngine.baseURL.isEmpty ? self.baseURL : self.localEngine.baseURL
                guard LocalEngine.isLocalhostURL(base) else { break }
                guard let map = try? await APIClient.shared.fetchEnrichmentStatuses(base) else { continue }
                let prev = self.enrichmentStatuses
                self.enrichmentStatuses = map
                for (vid, st) in map {
                    if let old = prev[vid], (old.lessonsDone != st.lessonsDone || old.zhDone != st.zhDone || old.state != st.state) {
                        self.courseCache.removeValue(forKey: vid)
                        if self.detailCourse?.id == vid, let refreshed = try? await APIClient.shared.video(base, vid) {
                            self.courseCache[vid] = refreshed
                            self.detailCourse = refreshed
                        }
                        if old.state != "ready_full" && st.state == "ready_full" {
                            let title = self.catalog.first(where: { $0.id == vid })?.title ?? "本地视频"
                            self.showToast("「\(title)」全课中文字幕与语法精讲已全部补齐 ✓")
                        } else if old.isEnriching && !st.isEnriching && st.state == "paused" && st.hasActiveRange {
                            let title = self.catalog.first(where: { $0.id == vid })?.title ?? "本地视频"
                            self.showToast("「\(title)」第 \(st.rangeStartSection)-\(st.rangeEndSection) 节已补齐 ✓，可在「课程设置」继续下一批")
                        }
                    }
                }
                if !map.values.contains(where: { $0.isEnriching }) {
                    break
                }
            }
        }
    }

    func controlEnrichment(videoId: String, action: String, sectionN: Int = 0,
                           startSection: Int = 0, endSection: Int = 0) async {
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else {
            showToast("仅在本机独立引擎模式下支持补齐控制")
            return
        }
        do {
            let st = try await APIClient.shared.controlEnrichment(
                base, videoId: videoId, action: action, sectionN: sectionN,
                startSection: startSection, endSection: endSection
            )
            enrichmentStatuses[videoId] = st
            if st.isEnriching { ensureEnrichmentPolling() }
            switch action {
            case "pause": showToast("已暂停后台补齐")
            case "enrich_range": showToast("开始分段补齐第 \(st.rangeStartSection)-\(st.rangeEndSection) 节中文字幕与语法精讲")
            case "enrich_all": showToast("开始补齐全课剩余中文字幕与语法精讲")
            case "resume", "retry":
                if st.hasActiveRange {
                    showToast("已继续分段补齐第 \(st.rangeStartSection)-\(st.rangeEndSection) 节")
                } else {
                    showToast("已继续后台补齐中文与语法精讲")
                }
            case "prioritize_section": showToast("已优先排程生成第 \(sectionN) 节精讲")
            default: break
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func cloudSyncStatus(for course: Video) -> CloudSyncStatus? {
        if let live = cloudSyncStates[course.id] { return live }
        return course.cloudSyncStatus
    }

    func refreshCloudSyncStatus(for course: Video) async {
        guard course.isLocalVideo else { return }
        if cloudSyncStates[course.id]?.isSyncing == true { return }
        let st = await VideoCloudSyncService.shared.refreshStatus(for: course.id, baseURL: srsSyncBase)
        cloudSyncStates[course.id] = st
        if var cached = courseCache[course.id] {
            cached.cloudSyncStatus = st
            courseCache[course.id] = cached
        }
        if var detail = detailCourse, detail.id == course.id {
            detail.cloudSyncStatus = st
            detailCourse = detail
        }
    }

    func syncLocalVideoToServer(videoId: String) async -> Bool {
        let prev = cloudSyncStates[videoId] ?? courseCache[videoId]?.cloudSyncStatus ?? detailCourse?.cloudSyncStatus
        var syncing = prev ?? CloudSyncStatus()
        syncing.state = "syncing"
        syncing.stageMessage = "正在准备同步 MD5 与学习内容（不上传原视频）…"
        syncing.lastError = ""
        cloudSyncStates[videoId] = syncing

        do {
            let summary = try await VideoCloudSyncService.shared.pushCourse(vid: videoId, baseURL: srsSyncBase) { msg in
                Task { @MainActor [weak self] in
                    guard let self, var st = self.cloudSyncStates[videoId], st.isSyncing else { return }
                    st.stageMessage = msg
                    self.cloudSyncStates[videoId] = st
                }
            }
            let doneStatus = CloudSyncStatus(
                state: "synced",
                stageMessage: "已同步至服务器（不上传原始视频）",
                lastSyncedAt: summary.updatedAt > 0 ? summary.updatedAt : Int(Date().timeIntervalSince1970),
                syncedSentences: summary.totalSentences,
                syncedZhDone: summary.zhDone,
                syncedLessonsDone: summary.lessonsDone,
                hasAudio: summary.hasAudio,
                audioSizeBytes: summary.audioSizeBytes,
                hasMindMap: summary.hasMindMap,
                lastError: "",
                serverBase: VideoCloudSyncService.resolveSyncServerBase(override: srsSyncBase)
            )
            cloudSyncStates[videoId] = doneStatus
            if let refreshed = await NativeCorpusStore.shared.fullVideo(id: videoId, youtubeReachable: false) {
                courseCache[videoId] = refreshed
                if detailCourse?.id == videoId { detailCourse = refreshed }
            }
            let audioPart = summary.hasAudio ? " · 音频 \(LocalVideoPolicy.formatByteSize(summary.audioSizeBytes))" : ""
            showToast("已同步至服务器 ✓（MD5 \(summary.md5.prefix(8))… · \(summary.totalSentences) 句 / \(summary.lessonsDone) 张精讲\(audioPart)）")
            return true
        } catch {
            let errText = error.localizedDescription
            var failed = prev ?? CloudSyncStatus()
            failed.state = "failed"
            failed.stageMessage = "同步失败：\(errText)"
            failed.lastError = errText
            cloudSyncStates[videoId] = failed
            showToast("同步课程到服务器失败：\(errText)")
            return false
        }
    }

    func renameCustomCourse(course: Video, newTitle: String) async -> Bool {
        guard let clean = LocalVideoPolicy.sanitizeCourseTitle(newTitle) else {
            showToast("课程名称不能为空")
            return false
        }
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else {
            showToast("仅在本机模式下支持修改导入课程名称")
            return false
        }
        do {
            let updated = try await APIClient.shared.renameCustomCourse(base, videoId: course.id, title: clean)
            await APIClient.shared.saveVideoDiskCache(updated)
            courseCache[course.id] = updated
            if detailCourse?.id == course.id {
                detailCourse = updated
            }
            if let idx = catalog.firstIndex(where: { $0.id == course.id }) {
                catalog[idx].title = updated.title
                catalog[idx].titleFull = updated.titleFull
            }
            if var mm = loadMindMap(vid: course.id) {
                mm.title = updated.title
                saveMindMap(mm)
            }
            if updated.isLocalVideo && updated.enrichmentStatus?.state == "ready_full" {
                let vid = updated.id
                Task.detached(priority: .utility) {
                    await VideoCloudSyncService.shared.autoPushIfEnabled(vid: vid)
                }
            }
            showToast("已将课程重命名为「\(updated.title)」")
            return true
        } catch {
            showToast("修改课程名称失败：\(error.localizedDescription)")
            return false
        }
    }

    func relinkLocalVideo(course: Video, newURL: URL) async -> Bool {
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else { return false }
        do {
            try await APIClient.shared.updateLocalVideoPath(base, videoId: course.id, videoPath: newURL.path)
            courseCache.removeValue(forKey: course.id)
            await refreshHealthAndCatalog()
            if detailCourse?.id == course.id, let refreshed = try? await APIClient.shared.video(base, course.id) {
                courseCache[course.id] = refreshed
                detailCourse = refreshed
            }
            showToast("已重新绑定本地视频文件 ✓")
            return true
        } catch {
            showToast("重新绑定失败：\(error.localizedDescription)")
            return false
        }
    }

    func deleteLocalCourse(course: Video, deleteVideoFile: Bool) async -> Bool {
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        guard LocalEngine.isLocalhostURL(base) else { return false }
        do {
            if activePractice?.course.id == course.id {
                activePractice?.stopAll()
                activePractice = nil
            }
            let deletedFile = try await APIClient.shared.deleteLocalCourse(base, videoId: course.id, deleteVideoFile: deleteVideoFile)
            courseCache.removeValue(forKey: course.id)
            enrichmentStatuses.removeValue(forKey: course.id)
            if detailCourse?.id == course.id {
                detailCourse = nil
                selection = .shelf
            }
            await refreshHealthAndCatalog()
            showToast(deletedFile ? "已删除课程及本地视频副本" : "已移除课程记录（视频文件已保留）")
            return true
        } catch {
            showToast("删除失败：\(error.localizedDescription)")
            return false
        }
    }

    /// 本地视频导入就绪后自动生成并持久化课程思维导图（本地秒出 + 可用时静默 AI 精编）。
    func generateAndSaveInitialMindMap(for vid: String) async {
        let base = localEngine.baseURL.isEmpty ? baseURL : localEngine.baseURL
        var fetched = try? await APIClient.shared.video(base, vid)
        if fetched == nil { fetched = await videoById(vid) }
        guard let full = fetched else { return }
        let sents = full.sections.flatMap(\.sentences)
        guard !sents.isEmpty else { return }
        let chs = full.chapters.map { CourseChapter(title: $0.title, startSec: $0.startSec, endSec: $0.endSec) }
        let localDoc = MindMapBuilder.localDocument(videoId: full.id, title: full.title, chapters: chs, sentences: sents)
        saveMindMap(localDoc)

        // 若已配置 AI 模型，后台静默升级为 AI 结构化思维导图
        guard health?.llm.configured == true else { return }
        if let res = try? await APIClient.shared.ai(
            base, kind: "custom",
            prompt: MindMapBuilder.llmPrompt(title: full.title, sentences: sents),
            systemPrompt: "你是英语课程结构分析师。严格只输出用户要求的 JSON（含 title 与 branches 树，节点带 sentenceIndex 整数下标），不要输出其他文字。",
            maxTokens: 3000
        ), let text = res.text,
           let aiDoc = MindMapBuilder.parseLLM(text: text, videoId: full.id, title: full.title, sentences: sents) {
            saveMindMap(aiDoc)
        }
    }
}
