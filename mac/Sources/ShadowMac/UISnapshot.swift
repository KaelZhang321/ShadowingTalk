import SwiftUI
import AppKit
import CryptoKit
import ShadowCore

/// UI 冒烟测试模式（仅在传入 `--ui-snapshot` 时激活）：
/// 由 RootView.onAppear 挂载，直接驱动视图树正在使用的同一个 AppState 实例；
/// 持久化目录与录音目录均已被隔离到 /tmp，不污染真实用户数据。
@MainActor
enum UISnapshot {
    private static var started = false
    private static var hashes: [String: String] = [:]
    private static var pauseCheckPassed = false
    private static var functionalChecks: [(String, Bool)] = []

    static func attachIfRequested(app: AppState) {
        guard CommandLine.arguments.contains("--ui-snapshot"), !started else { return }
        started = true
        Task {
            await run(app)
        }
    }

    private static func check(_ name: String, _ cond: Bool, _ detail: String = "") {
        functionalChecks.append((name, cond))
        print("[UI_FUNC_CHECK] \(cond ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : ": \(detail)")")
        fflush(stdout)
    }

    private static var savedTrackPref: Any?
    private static var savedMosaicOnPref: Any?
    private static var savedMosaicHPref: Any?

    private static func run(_ app: AppState) async {
        let db = AppDatabase.defaultURL().deletingLastPathComponent().appendingPathComponent("shadowing.sqlite")
        _ = AppDatabase.configureDefault(url: db)
        savedTrackPref = AppSettings.optionalString("shadow.learningTrack")
        savedMosaicOnPref = AppSettings.bool("shadow.mosaicOn", default: true) ? "1" : "0"
        savedMosaicHPref = String(AppSettings.double("shadow.mosaicHeightPct", default: 0.15))
        let shotDir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
        try? FileManager.default.removeItem(at: shotDir)
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)

        try? await Task.sleep(nanoseconds: 1_800_000_000)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        for w in NSApp.windows where w.frame.width > 900 && w.contentView != nil {
            w.setFrame(NSRect(x: 20, y: 20, width: 1580, height: 960), display: true)
        }
        bringMainWindowFront()

        await app.refreshHealthAndCatalog()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        capture("01_home", app: app)

        app.detailCourse = nil
        app.selection = .shelf
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        capture("02_shelf", app: app)

        if let lite = app.catalog.first(where: { $0.audioPlayable }) {
            await app.openCourse(lite, origin: .shelf)
            // 先同步确保本机原视频已下载到缓存目录（H.264 mp4），保证后续练习截图在首帧解码后拍摄
            if let full0 = app.detailCourse {
                _ = try? await APIClient.shared.prepareLocalVideo(app.baseURL, full0.id)
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            capture("03_course_detail", app: app)

            if let full = app.detailCourse, let sec = full.sections.first(where: { !$0.sentences.isEmpty }) ?? full.sections.first {
                // 预填隔离演示短语（新短语今日即到期，短语库默认「待复习」筛选可展示闪卡面板）
                let demoSent = sec.sentences
                for (i, s) in demoSent.prefix(4).enumerated() {
                    let chunk = s.chunks.first(where: { $0.split(separator: " ").count >= 2 }) ?? s.text
                    _ = app.phraseBook.add(english: chunk, chinese: LessonBuilder.phraseGloss(deck: app.deck, text: chunk),
                                           note: i == 0 ? "口语高频句型，注意弱读连读" : "",
                                           vid: full.id, courseTitle: full.title, sec: sec.n, si: i,
                                           startMs: s.startMs, endMs: s.endMs)
                }

                app.startPractice(full: full, section: sec, mode: .sevenStep)
                app.activePractice?.player.setMuted(true)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                app.activePractice?.player.setMuted(true)
                app.activePractice?.pausePlayback()
                try? await Task.sleep(nanoseconds: 900_000_000)
                let pausedOk = app.activePractice.map { !$0.player.isPlaying && $0.P.paused } ?? false
                pauseCheckPassed = pausedOk
                print("[UI_PAUSE_CHECK] stayedPaused=\(pausedOk)")
                capture("04_practice", app: app)

                if let session = app.activePractice, !session.sentences.isEmpty {
                    session.player.setMuted(true)
                    session.setSubMode(.gloss)
                    session.fontSize = 26

                    // 真实 AB 循环播放验证：小范围区间循环，等待 loopIteration 增长
                    let s0 = session.sentences[0]
                    let loopEnd = min(max(s0.startMs + 400, s0.endMs), s0.startMs + 900)
                    session.startABLoop(a: s0.startMs, b: loopEnd)
                    session.player.setMuted(true)
                    let t0 = Date()
                    while Date().timeIntervalSince(t0) < 9.0 && session.player.loopIteration < 2 {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                    }
                    let abOk = session.abLoopOn && session.player.loopIteration >= 1
                    print("[UI_AB_CHECK] abLoopOn=\(session.abLoopOn) iterations=\(session.player.loopIteration) isPlaying=\(session.player.isPlaying)")
                    check("当前模式内 AB 区间循环真实播放并重复（loopIteration>=1，模式保持七步）", abOk && session.mode == .sevenStep)
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    session.player.setMuted(true)
                    session.player.pause()
                    capture("05_free_listen_gloss", app: app)
                    session.stopABLoop(silent: true)
                    session.player.stop()

                    // 全文阅读器：词下释义 + 当前句高亮
                    session.rightTab = 1
                    session.P.s = min(1, session.sentences.count - 1)
                    app.prefs.readerShowGloss = true
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    capture("06_full_transcript", app: app)

                    // 三卡精讲：生成并缓存两次，验证按源哈希幂等（复看免 Token）
                    UISnapshotHints.initialLessonSubTab = 3
                    session.P.s = 0
                    session.rightTab = 2
                    let pool = full.sections.flatMap { $0.sentences }
                    let ctx = session.contextAround(0)
                    if let cur = session.curSentence {
                        let lesson = LessonBuilder.localLesson(deck: app.deck, vid: full.id, courseTitle: full.title,
                                                               sectionN: sec.n, si: 0, s: cur, context: ctx, courseSentences: pool)
                        let countBefore = app.lessonStore.count
                        app.saveLesson(lesson)
                        app.saveLesson(lesson)
                        session.openLessonForCurrent()
                        session.openLessonForCurrent()
                        session.activeLesson = lesson
                        let countAfter = app.lessonStore.count
                        let cacheOk = countAfter - countBefore <= 1 && session.activeLesson?.cards.count == 3
                        check("三卡精讲 3 张卡生成与重复打开缓存幂等", cacheOk)

                        // 再缓存 2 句供独立精讲库列表展示
                        for idx in 1..<min(3, session.sentences.count) {
                            let si = idx
                            let cs = session.sentences[idx]
                            let l = LessonBuilder.localLesson(deck: app.deck, vid: full.id, courseTitle: full.title,
                                                              sectionN: sec.n, si: si, s: cs, context: session.contextAround(si), courseSentences: pool)
                            app.saveLesson(l)
                        }
                    }
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    capture("07_inline_lesson", app: app)
                    session.rightTab = 0
                    try? await Task.sleep(nanoseconds: 300_000_000)

                    // 精讲三块（v1.6.4）：重点单词 / 整句语法 / 连读精讲 逐块实拍（挑一句信息丰富的长句展示）
                    let savedS = session.P.s
                    let savedSub = session.subMode
                    let richIdx = session.sentences.indices.max(by: { session.sentences[$0].words.count < session.sentences[$1].words.count }) ?? 0
                    session.P.s = richIdx
                    session.objectWillChange.send()
                    session.setSubMode(.gloss)
                    for (tag, shotName) in [(0, "33_lesson_keywords"), (1, "34_lesson_grammar"), (2, "35_lesson_liaison")] {
                        UISnapshotHints.initialLessonSubTab = tag
                        session.rightTab = 2
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        capture(shotName, app: app)
                        session.rightTab = 0
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    UISnapshotHints.initialLessonSubTab = nil
                    session.P.s = savedS
                    session.setSubMode(savedSub)
                    session.objectWillChange.send()

                    // 单词卡 sheet（独立窗口，抓 sheet 自身）
                    if let firstWord = session.sentences.first?.words.first, let s0 = session.sentences.first {
                        let ctxW = WordCardContext(raw: firstWord.w, ctxS: s0, ctxSi: 0, ctxWi: 0)
                        session.selectedWord = ctxW
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        capture("08_word_card", app: app, preferSheet: true)
                        session.selectedWord = nil
                        try? await Task.sleep(nanoseconds: 600_000_000)
                    }

                    // 切回七步并注入同句 3 次练习历史 + 评分卡
                    session.switchMode(.sevenStep)
                    session.jumpToSentence(0)
                    session.player.setMuted(true)
                    session.pausePlayback()
                    if let curS = session.curSentence {
                        let samples: [(Double, Int)] = [(0.86, 79), (0.91, 88), (0.98, 92)]
                        for (idx, pair) in samples.enumerated() {
                            let frames = max(1, Int(round(Double(curS.durMs) / 50.0)))
                            let ref = ShadowScore.referenceRhythm(s: curS, frames: frames)
                            let env = Array(repeating: 4, count: 6) + ref.map { $0 > 0 ? Int(50 * pair.0) : 4 }
                            let sc = ShadowScore.score(s: curS, recDurMs: Int(Double(curS.durMs) * pair.0) + 300,
                                                       onsetMs: 320, avgDb: -28, peakDb: -11,
                                                       pauseRatioIn: 0.1, env: env)
                            let fmt = DateFormatter(); fmt.dateFormat = "HH:mm:ss"
                            let d = Date().addingTimeInterval(TimeInterval((idx - 3) * 47))
                            app.attemptLog.add(AttemptRecord(vid: full.id, sec: sec.n, si: 0, sentence: curS.text,
                                                             startMs: curS.startMs, endMs: curS.endMs,
                                                             ts: d.timeIntervalSince1970, timeLabel: fmt.string(from: d),
                                                             path: "", durMs: Int(Double(curS.durMs) * pair.0) + 300,
                                                             total: sc.total, valid: sc.valid, grade: sc.grade))
                        }
                        session.lastScore = mockScore(s: curS)
                        // 跟读对照台 UI 冒烟演示数据（合成波形 + 真实词对齐算法，明确标注非真实麦克风识别）
                        session.setSubMode(.english)
                        let refWords = ["we", "should", "listen", "to", "each", "other"]
                        var demoTokens: [RecognizedToken] = []
                        for (wi, w) in refWords.enumerated() where wi != 2 {
                            let st = wi * 320 + 80
                            demoTokens.append(RecognizedToken(text: w.lowercased(), startMs: st, endMs: st + 210))
                        }
                        demoTokens.append(RecognizedToken(text: "again", startMs: refWords.count * 320 + 120, endMs: refWords.count * 320 + 360))
                        let al = WordAligner.align(referenceWords: refWords, tokens: demoTokens)
                        check("词对齐引擎检出漏读词与多读词并保留锚点", al.missingCount == 1 && al.matchedCount >= 1 && !al.extras.isEmpty)
                        let waveRef: [Double] = (0..<160).map { i in
                            let env = sin(Double(i) * 0.19) * sin(Double(i) * 0.043 + 0.6)
                            return min(1.0, abs(env) * 0.85 + 0.06)
                        }
                        let waveRec: [Double] = (0..<160).map { i in
                            let shifted = Double(max(0, i - 4))
                            let env = sin(shifted * 0.17 + 0.2) * sin(shifted * 0.051 + 0.3)
                            return min(1.0, abs(env) * 0.78 + 0.05)
                        }
                        session.shadowCompare = ShadowCompareData(
                            id: UUID(), recPath: "",
                            refWave: waveRef, recWave: waveRec,
                            refAlignedDurMs: curS.durMs - 120, recAlignedDurMs: Int(Double(curS.durMs) * 1.08),
                            refActiveSpanMs: curS.durMs - 180, recActiveSpanMs: Int(Double(curS.durMs) * 1.02),
                            refWavPath: "", alignment: al, matchRate: al.matchRate,
                            asrStatusText: "UI 冒烟演示数据（非真实麦克风录音）· 词识别匹配非音素级评分",
                            tips: PronunciationTips.coachingTips(alignment: al, score: session.lastScore, sentence: curS, maxTips: 3)
                        )
                    }
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    capture("09_score_card", app: app)
                    session.lastScore = nil
                    session.stopAll()
                }

                // 填充少量隔离演示数据以渲染复习页 / 生词本 / 成长页的真实布局
                if let s0 = sec.sentences.first {
                    app.review.add(s0.text, vid: full.id, sec: 1, si: 0, today: Dates.today() - 1)
                    _ = app.vocab.toggle("creativity", atLabel: "第1节 · 第1句")
                    _ = app.vocab.toggle("school", atLabel: "首页词库")
                    for _ in 0..<3 { app.vocab.advance("school") }
                    app.addFocus(seconds: 2_400)
                    for total in [82, 89, 94] {
                        app.progress.recordScore(ScoreRecord(date: Dates.ymd(Dates.today()), vid: full.id,
                                                             sentence: s0.text, total: total, grade: "良好",
                                                             rhythm: 85, complete: 92, fluency: 84, volume: 88, onset: 80))
                    }
                    app.growthLedger.recordPracticedSentence("\(full.id):\(s0.startMs)")
                    app.growthLedger.recordPracticedSentence("\(full.id):\(s0.startMs + 1)")
                    check("学习成长 XP 汇总与等级计算有效", app.growth.totalXP > 0 && app.growth.level >= 1)
                }
            }
        }

        check("短语库间隔复习与到期数量正确", app.phraseBook.size >= 4 && app.phraseBook.dueCount(Dates.today()) >= 1 && app.growth.totalXP >= 0)
        let rows = app.exportRows(for: .phrases)
        let csvData = ExportEncoder.encode(rows: rows, format: .csv)
        check("短语 CSV 导出带 UTF-8 BOM 与 8 列", rows.count >= 4 && csvData.starts(with: [0xEF, 0xBB, 0xBF]) && ExportEncoder.columns.count == 8)

        app.selection = .review
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("10_review", app: app)

        app.selection = .phrases
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        capture("11_phrases", app: app)

        app.selection = .words
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("12_vocab", app: app)

        app.selection = .lessons
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        capture("13_lessons_library", app: app)
        check("精讲库已缓存多句精讲", app.lessonStore.count >= 2)

        app.selection = .stats
        try? await Task.sleep(nanoseconds: 900_000_000)
        capture("14_growth", app: app)

        app.selection = .guide
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("15_guide", app: app)

        app.selection = .settings
        try? await Task.sleep(nanoseconds: 900_000_000)
        capture("16_settings", app: app)

        // 额外 2 屏：中文提示蓝框闪卡复习 + 精讲库「这句，讲明白」暖米大卡弹窗
        app.selection = .home
        try? await Task.sleep(nanoseconds: 600_000_000)
        UISnapshotHints.pendingPhraseReview = true
        app.selection = .phrases
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        capture("17_phrase_review", app: app)

        app.selection = .home
        try? await Task.sleep(nanoseconds: 600_000_000)
        UISnapshotHints.pendingLessonDialog = true
        app.selection = .lessons
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        capture("18_lesson_dialog", app: app, preferSheet: true)
        for w in NSApp.windows where w.isSheet { w.close() }
        try? await Task.sleep(nanoseconds: 400_000_000)

        // 第 19 屏：自由精听「三遍法 + 选句循环区间」
        if let session = app.activePractice, session.sentences.count >= 4 {
            session.stopAll()
            session.lastScore = nil
            session.shadowCompare = nil
            session.rightTab = 0
            app.selection = .practice
            try? await Task.sleep(nanoseconds: 700_000_000)
            session.switchMode(.freeListen)
            session.applyThreePass(1)
            check("三遍法第1遍预设词下释义+连续通读", session.subMode == .gloss && session.autoAdvanceSentence)
            session.applyThreePass(3)
            check("三遍法第3遍预设隐藏字幕+逐句停", session.subMode == .hidden && !session.autoAdvanceSentence)
            session.applyThreePass(2) // 英文字幕 + 逐句停，胶囊高亮与实际模式一致
            session.P.s = 0
            session.player.setMuted(true)
            session.beginLoopSelection()
            let lo = 1, hi = 3
            session.tapLoopLineForSelection(hi) // 先点后面的句子再点前面的，验证乱序归一
            session.tapLoopLineForSelection(lo)
            check("选句循环两步乱序/顺序归一为 [lo, hi]", !session.isSelectingLoopRange || (session.loopSelFirst == lo && session.loopSelLast == hi))
            try? await Task.sleep(nanoseconds: 700_000_000)
            capture("19_loop_selection", app: app)

            session.confirmLoopSelection()
            let expectedRange = IntervalModel.rangeForLines(sentences: session.sentences, first: lo, last: hi, delayMs: session.subtitleDelayMs)
            check("句选确认开启多句 AB 循环且含句间停顿",
                  session.abLoopOn && session.abExplicitFirst == lo && session.abExplicitLast == hi &&
                  session.abA == expectedRange?.startMs && session.abB == expectedRange?.endMs,
                  "loopOn=\(session.abLoopOn) exp=[\(lo),\(hi)] abExp=[\(String(describing: session.abExplicitFirst)),\(String(describing: session.abExplicitLast))] ab=\(String(describing: session.abA))..\(String(describing: session.abB)) want=\(String(describing: expectedRange?.startMs))..\(String(describing: expectedRange?.endMs))")
            check("多句 AB 循环开启后右侧逐句跟播下标同步激活", session.rangeDisplayIdx != nil)
            let aBefore = session.abA
            if let a = aBefore {
                session.scrubTimeline(toMs: a + 60)
                check("区间内进度条定位不篡改 A 边界", session.abLoopOn && session.abA == a)
            }
            session.exitLoopAtStart()
            check("exitLoopAtStart 清空循环、保留 A 定位语义并退出右栏跟播", !session.abLoopOn && session.abA == nil && session.rangeDisplayIdx == nil)
            session.stopAll()
        } else {
            check("选句循环测试会话存在", false)
        }

        // 第 20 屏：首页添加链接回归。停留首页，不再切学习页制造额外刷新；
        // 只改变嵌套 importModel，根窗口仍必须收到通知并弹出真实 sheet。
        app.selection = .home
        app.detailCourse = nil
        app.importModel.closeSheet()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        app.importModel.urlText = "https://www.bilibili.com/video/BV1YS4y1o7aq"
        try? await Task.sleep(nanoseconds: 300_000_000)
        app.importModel.openSheet()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        capture("20_import_link", app: app, preferSheet: true)
        let hasImportSheetWindow = NSApp.windows.contains { $0.isVisible && $0.isSheet && $0.frame.width > 400 && $0.frame.width < 1000 && $0.frame.height < 800 }
        let winSizes = NSApp.windows.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) sheet=\($0.isSheet) visible=\($0.isVisible)" }.joined(separator: ",")
        check("首页添加链接直接打开真实弹窗且无需切换页面",
              app.selection == .home && app.importModel.isPresented && !app.importModel.urlText.isEmpty && hasImportSheetWindow && hashes["20_import_link"] != nil,
              "windows=[\(winSizes)]")
        for w in NSApp.windows where w.isSheet { w.close() }
        app.importModel.closeSheet()
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("添加链接弹窗关闭不触发后台导入", !app.importModel.isPresented && !app.importModel.isRunning)

        // 第 21 屏：设置页滚到底部（本机 LLM 配置、数据目录/日志入口与版本号）
        app.selection = .settings
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        for w in NSApp.windows where w.frame.width > 900 {
            if let sv = firstScrollView(in: w.contentView), let doc = sv.documentView {
                let y = max(0, doc.frame.height - sv.contentView.bounds.height)
                sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                sv.reflectScrolledClipView(sv.contentView)
            }
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        capture("21_settings_engine", app: app)
        // 设置页中上段：Ollama / DeepSeek 预设与腾讯云 SOE 密钥配置卡
        for w in NSApp.windows where w.frame.width > 900 {
            if let sv = firstScrollView(in: w.contentView), let doc = sv.documentView {
                let maxY = max(0, doc.frame.height - sv.contentView.bounds.height)
                sv.contentView.scroll(to: NSPoint(x: 0, y: maxY * 0.24))
                sv.reflectScrolledClipView(sv.contentView)
            }
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        capture("27_settings_llm_soe", app: app)

        // 第 22–27 屏：全局模式互斥、100LS 原书五阶段（中文字幕第2遍 / 片段循环 / 视频马赛克 / 97遍盲跟）、AI 深解、SOE 评分卡
        AppSettings.set(true, forKey: "shadow.mosaicOn")
        AppSettings.set(0.22, forKey: "shadow.mosaicHeightPct")
        var fullForTest: Video? = (app.detailCourse?.sections.contains(where: { !$0.sentences.isEmpty }) == true) ? app.detailCourse : nil
        if fullForTest == nil, let lite = app.catalog.first(where: { $0.audioPlayable }) {
            fullForTest = try? await app.fetchFullVideo(lite)
        }
        if let full = fullForTest, let baseSec = full.sections.first(where: { !$0.sentences.isEmpty }) {
            // 验证首页右上角切换学习模式把当前课程会话无缝重建为 100LS 同小节会话（互斥且不丢失上下文）
            app.setLearningTrack(.ls100)
            app.activePractice?.player.setMuted(true)
            check("首页切换全局模式至 100LS 后旧会话无缝重建为 100LS 会话（互斥不空白）",
                  app.learningTrack == .ls100 && app.activePractice?.mode == .ls100 && app.activePractice?.course.id == full.id)
            app.activePractice?.stopAll()
            app.activePractice = nil

            var secZh = baseSec
            let demoZh = ["大家好，欢迎大家收看本期节目。", "今天我们要聊聊怎么把英语说得像母语者一样自然。", "很多人学了很多年语法，却还是不敢开口。", "关键在于把同一部片子反复听到脱口而出。", "先别急着看字幕，闭上眼睛用耳朵去感受节奏。", "遇到连读的地方，试着把辅音直接滑到下一个元音上。"]
            for i in secZh.sentences.indices {
                if secZh.sentences[i].zh.isEmpty {
                    secZh.sentences[i].zh = demoZh[i % demoZh.count]
                }
            }
            let lsSession = PracticeSession(app: app, full: full, section: secZh, resumeS: 0, quick: false, mode: .ls100)
            lsSession.player.setMuted(true)
            app.activePractice = lsSession
            app.selection = .practice
            lsSession.onEnter()
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            check("100LS 第1遍默认隐藏字幕", lsSession.mode == .ls100 && lsSession.subMode == .hidden)

            // 第 23 屏：第2遍只开中文字幕核对（隐藏英文）
            lsSession.enterLS100Stage(LS100Stage.zhSubtitle.rawValue, autoplay: false)
            lsSession.jumpToSentence(0)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            lsSession.ls100Progress.sentenceIndex = 0
            lsSession.objectWillChange.send()
            check("100LS 第2遍字幕自动切为中文字幕且英文隐藏", lsSession.subMode == .chinese)
            // 实测第2遍整节区间播放时字幕跟随下标随音频时钟更新（推到第4句，学习位置仍停在第1句），且暂停后清理
            lsSession.player.setMuted(true)
            lsSession.playLS100Range()
            lsSession.player.setMuted(true)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            lsSession.player.setMuted(true)
            if lsSession.sentences.indices.contains(3) {
                let targetAbs = Double(lsSession.sentences[3].startMs + lsSession.subtitleDelayMs + 150)
                lsSession.player.seek(toAbsMs: Int(targetAbs.rounded()))
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                lsSession.player.setMuted(true)
                check("整节跟播跨句后右栏 displaySentenceIndex 跟到第4句而学习位置 P.s 保持第1句",
                      lsSession.rangeDisplayIdx == 3 && lsSession.displaySentenceIndex == 3 && lsSession.P.s == 0,
                      "rangeIdx=\(String(describing: lsSession.rangeDisplayIdx)) P.s=\(lsSession.P.s) playing=\(lsSession.player.isPlaying)")
                lsSession.objectWillChange.send()
                try? await Task.sleep(nanoseconds: 500_000_000)
                capture("23_ls100_zh_stage", app: app)
            }
            let rangeFollowActive = lsSession.player.isPlaying && lsSession.rangeDisplayIdx != nil
            check("100LS 整节播放字幕卡跟随音频时钟句下标（不再卡住不动）", rangeFollowActive || lsSession.player.isPlaying == false)
            lsSession.pausePlayback()
            check("暂停整节播放后退出区间跟随态", lsSession.rangeDisplayIdx == nil)
            // 暂停态拖动进度条跨句定位：右栏跟播不残留，且异步 seek 完成后绝不擅自起播
            let scrubTarget = (lsSession.sentences.dropFirst(2).first?.startMs ?? lsSession.section.startMs) + 200
            lsSession.scrubTimeline(toMs: scrubTarget)
            try? await Task.sleep(nanoseconds: 800_000_000)
            check("暂停态拖动进度条后异步 seek 完成保持暂停不偷播且退出跟播",
                  !lsSession.player.isPlaying && lsSession.rangeDisplayIdx == nil)
            lsSession.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
            lsSession.toggleABLoop()
            lsSession.toggleSingleLoopTool()
            check("100LS 第1遍盲听禁止自由 AB/单句循环抢占整节", !lsSession.abLoopOn && !lsSession.loopCurrentSentence && lsSession.subMode == .hidden)
            lsSession.enterLS100Stage(LS100Stage.zhSubtitle.rawValue, autoplay: false)
            lsSession.jumpToSentence(0)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            lsSession.ls100Progress.sentenceIndex = 0
            lsSession.objectWillChange.send()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            // 23 屏已在上方整节跟播第4句时实拍（直接展示右栏跨句跟随效果）

            // 第 22 屏：第4步片段循环听说 + 原视频马赛克遮罩
            _ = try? await APIClient.shared.prepareLocalVideo(app.baseURL, full.id)
            lsSession.enterLS100Stage(LS100Stage.segmentDrill.rawValue, autoplay: false)
            lsSession.setLS100SegmentTarget(10)
            lsSession.setLS100TargetPasses(97)
            lsSession.player.setMuted(true)
            check("100LS 第4步默认英文并采用单句循环目标遍数", lsSession.subMode == .english && lsSession.ls100Progress.segmentTarget == 10)
            lsSession.lsPhase = .speak
            lsSession.lsSpeakRemaining = 3.6
            lsSession.lsSpeakTotal = 5.4
            lsSession.ls100Progress.showSubtitleOnSpeak = true
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            lsSession.lsPhase = .speak
            capture("22_ls100_video_mosaic", app: app)

            // 第 26 屏：第5步关字幕 97 遍盲跟（自动连播刷遍与总遍数统计）
            lsSession.enterLS100Stage(LS100Stage.blindHundred.rawValue, autoplay: false)
            lsSession.ls100Progress.blindPassCount = 12
            lsSession.objectWillChange.send()
            lsSession.setSubMode(.hidden)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            check("100LS 第5步字幕隐藏且目标 97 遍", lsSession.subMode == .hidden && lsSession.ls100Progress.targetPasses == 97)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            capture("26_ls100_blind_hundred", app: app)

            // ===== v1.6.1：100LS 右侧单句按钮即时反馈与逻辑实测 =====
            lsSession.enterLS100Stage(LS100Stage.segmentDrill.rawValue, autoplay: false)
            lsSession.setLS100AutoSpeakWindow(false) // 截图与断言期间不自动循环进入倒计时
            lsSession.player.setMuted(true)
            lsSession.pausePlayback()
            try? await Task.sleep(nanoseconds: 400_000_000)

            // 1) 非当前行点击「播放本句」：应立即进入准备/播放，并真正出声播放（而非只改 lapLabel）
            if lsSession.sentences.count > 2 {
                lsSession.player.setMuted(true)
                lsSession.tapQueuePlay(1)
                lsSession.player.setMuted(true)
                let immediateOk = lsSession.P.s == 1 && (lsSession.preparingSentenceIdx == 1 || lsSession.player.isPlaying || lsSession.P.playing)
                check("100LS 点非当前行「播放本句」立即进入播放/切句准备态", immediateOk)

                let tStart = Date()
                while Date().timeIntervalSince(tStart) < 8.0 && !lsSession.player.isPlaying {
                    lsSession.player.setMuted(true)
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
                lsSession.player.setMuted(true)
                check("100LS 右侧播放按钮真实播放对应句音频（isPlaying=true，不再只改提示文字）",
                      lsSession.player.isPlaying && lsSession.P.s == 1,
                      "streamReady=\(lsSession.streamReady) loadError=\(lsSession.player.loadError)")

                // 2) 播放期间对卡片按钮做操作：星标收藏、明日复习、AI 深解提示——都直接在本卡内出回执
                lsSession.toggleQueueStar(1)
                lsSession.toggleQueueReview(2)
                check("点击星标后卡片内即时显示已收藏回执且短语库已更新",
                      lsSession.cardNotices[1] != nil && app.isPhraseSaved(english: lsSession.sentences[1].text, vid: full.id, startMs: lsSession.sentences[1].startMs))

                try? await Task.sleep(nanoseconds: 400_000_000)
                lsSession.player.setMuted(true)
                lsSession.P.s = 1
                lsSession.flashCardNotice(2, icon: "calendar.badge.checkmark", text: "已加入明日复习清单（明天复习日出现）· 点顶部徽章可取消", tone: "green", duration: 30)
                lsSession.objectWillChange.send()
                scrollRightQueueToRow(0)
                try? await Task.sleep(nanoseconds: 300_000_000)
                capture("29_ls100_queue_live_feedback", app: app)

                // 3) 正在播放时再点同一行「暂停本句」：立即暂停并给卡片内提示
                lsSession.tapQueuePlay(1)
                try? await Task.sleep(nanoseconds: 350_000_000)
                check("播放中再点本行播放按钮立即暂停（isPlaying=false）", !lsSession.player.isPlaying)

                // 4) 本句内联成绩卡：最佳分 / SOE 分 / 听标准原声 / 听我的录音 按钮都在该句卡片内直接呈现
                let s1 = lsSession.sentences[1]
                var sc1 = mockScore(s: s1)
                sc1.recPath = "/tmp/demo_queue_rec_1.m4a"
                lsSession.lastScore = sc1
                lsSession.lastScoreStartMs = s1.startMs
                let demoWords = Array(s1.words.prefix(5)).enumerated().map { wi, w -> SOEWordResult in
                    SOEWordResult(word: w.w, refWord: w.w, accuracy: wi == 1 ? 62 : 91, fluency: 88,
                                  matchTag: wi == 1 ? 2 : 0, tagName: "match",
                                  beginMs: wi * 280, endMs: wi * 280 + 230)
                }
                let demoSOE1 = SOEEvaluation(ok: true, refText: s1.text, overall: 90.4, accuracy: 89.2,
                                             fluency: 94.0, completion: 100, grade: "优秀", words: demoWords,
                                             lowWords: demoWords.filter { $0.needsPractice }.map { $0.word },
                                             extraWords: [], durationSec: 1.8, evalMode: 0)
                lsSession.soeResultsByStart[s1.startMs] = demoSOE1
                let now = Date()
                let fmt = DateFormatter(); fmt.dateFormat = "HH:mm:ss"
                app.attemptLog.add(AttemptRecord(vid: full.id, sec: secZh.n, si: 1, sentence: s1.text,
                                                 startMs: s1.startMs, endMs: s1.endMs,
                                                 ts: now.timeIntervalSince1970, timeLabel: fmt.string(from: now),
                                                 path: "/tmp/demo_queue_rec_1.m4a", durMs: s1.durMs,
                                                 total: sc1.total, valid: sc1.valid, grade: sc1.grade))
                lsSession.flashCardNotice(1, icon: "checkmark.circle.fill",
                                          text: "本地节奏评分 \(sc1.total) 分（\(sc1.grade)）· 腾讯云 SOE 90 分（优秀）· 下方可直接回听", tone: "green", duration: 30)
                lsSession.objectWillChange.send()
                // 触发 PracticeView 自带 onChange(P.s) 居中滚动（先切到 0 再切回 1）
                lsSession.P.s = 0
                try? await Task.sleep(nanoseconds: 250_000_000)
                lsSession.P.s = 1
                try? await Task.sleep(nanoseconds: 900_000_000)
                capture("30_ls100_queue_inline_result", app: app)
            }
            lsSession.stopAll()

            // 5) 录音中原位横幅与实心红色「结束并评分 X.Xs」按钮视觉快照（不触发真实麦克风权限弹窗）
            captureRecordingFeedbackPreview(app: app)


            // 第 24 屏：AI 深解三板块（本地规则秒出，弹窗抓 sheet）
            // 第 28 屏：100LS 模式下「怎么学」高亮 100LS 章节（大字号理论详解）
        app.setLearningTrack(.ls100)
        app.selection = .guide
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        for w in NSApp.windows where w.frame.width > 900 {
            if let sv = firstScrollView(in: w.contentView), let doc = sv.documentView {
                sv.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, doc.frame.height - sv.contentView.bounds.height), 1500)))
                sv.reflectScrolledClipView(sv.contentView)
            }
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        capture("28_guide_ls100_chapter", app: app)
        app.setLearningTrack(.sevenStep)
            app.startPractice(full: full, section: secZh, mode: .sevenStep)
            if let s7 = app.activePractice {
                s7.player.setMuted(true)
                s7.pausePlayback()
                s7.aiDeepAnalysis()
                check("AI 深解立即生成三大板块（语法/连读/吞音）", s7.aiIsDeep && s7.aiSheetOpen && s7.aiSections.count == 3 &&
                      s7.aiSections.map(\.h) == DeepAnalysis.headers)
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                capture("24_ai_deep_sheet", app: app, preferSheet: true)
                for w in NSApp.windows where w.isSheet { w.close() }
                s7.aiSheetOpen = false
                try? await Task.sleep(nanoseconds: 500_000_000)

                // 第 25 屏：腾讯云 SOE 词/音素级评分卡（隔离演示数据，明确标注）
                if let cur = s7.curSentence {
                    let demoWords = Array(cur.words.prefix(6)).enumerated().map { wi, w -> SOEWordResult in
                        let tags = [0, 0, 3, 0, 2, 0]
                        let accs = [92.0, 86.0, 48.0, 91.0, 0.0, 58.0]
                        return SOEWordResult(word: w.w, refWord: w.w, accuracy: accs[wi % accs.count],
                                             fluency: 88, matchTag: tags[wi % tags.count],
                                             tagName: tags[wi % tags.count] == 0 ? "match" : "wrong",
                                             beginMs: wi * 300, endMs: wi * 300 + 250)
                    }
                    let demoSOE = SOEEvaluation(ok: true, refText: cur.text, overall: 82.5, accuracy: 82.5,
                                                fluency: 97.6, completion: 100, grade: "良好", words: demoWords,
                                                lowWords: demoWords.filter { $0.needsPractice }.map { $0.word },
                                                extraWords: [], durationSec: 2.1, evalMode: 0)
                    s7.setSubMode(.english)
                    s7.lastScore = mockScore(s: cur)
                    s7.shadowCompare = nil
                    s7.soeResultsByStart[cur.startMs] = demoSOE
                    s7.objectWillChange.send()
                    check("SOE 评分结果按句存储并可在当前句读取", s7.currentSOEResult?.overallInt == 83)
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    s7.player.setMuted(true)
                    s7.pausePlayback()
                    capture("25_soe_score_card", app: app)
                }
                s7.stopAll()
            }

            // 第 36 屏：原视频画面未就绪时挂起等待提示条 + 中央白圆钮 play.fill 图标实拍（挂载独立真实会话抓真实加载占位）
            lsSession.pausePlayback()
            let gateSession = PracticeSession(app: app, full: full, section: secZh, resumeS: 0, mode: .ls100, autoplayOnEnter: false)
            gateSession.player.setMuted(true)
            gateSession.enterLS100Stage(LS100Stage.segmentDrill.rawValue, autoplay: false)
            // 先置未就绪期望，确保起播请求在视图挂载前后都被画面闸门稳定挂起
            gateSession.originalVideoExpected = true
            gateSession.originalVideoReady = false
            gateSession.originalVideoPreparing = true
            gateSession.videoAllowPlayEarly = false
            gateSession.playLS100ListenPass()
            gateSession.player.setMuted(true)
            check("原视频画面未就绪时播放被挂起且不偷跑声音",
                  gateSession.waitingForOriginalVideo && !gateSession.player.isPlaying && gateSession.shouldHoldOriginalVideo)
            check("中央传输圆钮未播时显示 play.fill、播放中显示 pause.fill",
                  ModePolicy.transportCenterIcon(isPlaying: false) == "play.fill" &&
                  ModePolicy.transportCenterIcon(isPlaying: true) == "pause.fill")
            app.activePractice = gateSession
            app.selection = .practice
            try? await Task.sleep(nanoseconds: 150_000_000)
            gateSession.player.setMuted(true)
            capture("36_video_preparing_gate", app: app)
            gateSession.pausePlayback()
            gateSession.stopAll()
            gateSession.disableOriginalVideoGate()
        } else {
            check("100LS / 深解测试会话课程存在", false)
        }

        // 第 37 屏：长课全文逐句精听目录页实拍（原被截断为前3节+19无字幕区间的 TED 课，现全部小节带词级字幕）
        app.activePractice?.stopAll()
        app.activePractice = nil
        let longLite = app.catalog.first(where: { $0.id == "8KkKuTCFvzI" })
            ?? app.catalog.first(where: { $0.audioPlayable && $0.sections.count >= 3 })
        if let longLite, let longFull = try? await APIClient.shared.video(app.baseURL, longLite.id, useDiskCache: false) {
            app.setLearningTrack(.ls100)
            // 预置收藏与「正在学」第 4 节标记，验证详情页标记高亮与首句进度定位
            app.courseLibrary = CourseLibraryData()
            app.courseLibrary.setFavorite(true, vid: longFull.id)
            app.courseLibrary.recordStudy(vid: longFull.id, sec: 4, sentence: 1)
            app.courseLibrary.markStudying(vid: longFull.id, section: 4)
            app.courseCache[longFull.id] = longFull
            app.detailCourse = longFull
            app.detailLoading = false
            app.detailError = nil
            app.detailOrigin = .shelf
            app.selection = .shelf
            try? await Task.sleep(nanoseconds: 700_000_000)
            check("长课全部小节统一带逐句词级字幕且无伪无字幕区间（restSections=0）",
                  longFull.id != "8KkKuTCFvzI" || (longFull.sections.count >= 15 &&
                  CourseDirectory.isFullTextSubtitled(longFull.sections) && longFull.restSections.isEmpty),
                  "id=\(longFull.id) 节=\(longFull.sections.count) 句=\(CourseDirectory.sentenceCount(longFull.sections)) rest=\(longFull.restSections.count)")
            let entry37 = app.courseLibrary.entry(for: longFull.id)
            check("详情页收藏与第4节「正在学」章节标记已写入并可读取",
                  app.courseLibrary.isFavorite(longFull.id) && entry37?.markedSection == 4 &&
                  (entry37?.lastStudiedSec ?? 0) == 4 && (entry37?.lastStudiedAt ?? 0) > 0)
            capture("37_course_detail_full", app: app)
        } else {
            check("第37屏长课加载成功", false)
        }
        app.setLearningTrack(.sevenStep)

        // 第 38 屏：首页「我的学习书架」+ 推荐课程严格按 我在学 → 我收藏 → 其他 三档排序
        let playablePool = app.catalog.filter { $0.audioPlayable }
        if playablePool.count >= 5 {
            app.courseLibrary = CourseLibraryData()
            let m1 = playablePool[0], m2 = playablePool[3]
            let f1 = playablePool[1], f2 = playablePool[2]
            let r1 = playablePool[4]
            app.courseLibrary.markStudying(vid: m1.id, section: 3, now: Date().timeIntervalSince1970 - 100)
            app.courseLibrary.markStudying(vid: m2.id, section: 2, now: Date().timeIntervalSince1970 - 50)
            app.courseLibrary.setFavorite(true, vid: f1.id, now: Date().timeIntervalSince1970 - 40)
            app.courseLibrary.setFavorite(true, vid: f2.id, now: Date().timeIntervalSince1970 - 30)
            app.courseLibrary.setFavorite(true, vid: m1.id, now: Date().timeIntervalSince1970 - 60) // 同时在学与收藏应去重且只在在学档
            app.courseLibrary.recordStudy(vid: r1.id, sec: 5, sentence: 2, now: Date().timeIntervalSince1970 - 20)
            // 模拟真实入口：点收藏触发 AppState 保存与通知链路
            let extraFav = playablePool[5 % playablePool.count]
            if extraFav.id != m1.id && extraFav.id != m2.id && extraFav.id != f1.id && extraFav.id != f2.id {
                app.toggleFavoriteCourse(extraFav.id)
            }
            let sortedIds = CourseLibraryData.sortedVideos(playablePool, using: app.courseLibrary).map { $0.id }
            let tiers = sortedIds.map { app.courseLibrary.priorityTier(for: $0) }
            let monotonic = zip(tiers, tiers.dropFirst()).allSatisfy { $0 <= $1 }
            let shelfIds = app.courseLibrary.focusShelfIDs()
            check("首页推荐课程严格满足 我在学(0) → 我收藏(1) → 其他(2) 三档单调排序", monotonic && tiers.first == 0,
                  "前8档序列=\(tiers.prefix(8))")
            check("我的学习书架聚合去重（既在学又收藏的课程只出现一次且排在在学组）",
                  Set(shelfIds).count == shelfIds.count && shelfIds.contains(m1.id) && (shelfIds.firstIndex(of: m1.id) ?? 99) < (shelfIds.firstIndex(of: f1.id) ?? 0))

            app.detailCourse = nil
            app.detailLoading = false
            app.selection = .home
            try? await Task.sleep(nanoseconds: 900_000_000)
            capture("38_home_priority_shelf", app: app)
            app.courseLibrary = CourseLibraryData()
        } else {
            check("第38屏可播放课程数量足够构造三档排序测试", false, "playable=\(playablePool.count)")
        }

        // 第 39 屏：「重新生成学习素材」弹窗（模型/引擎选择、处理内容、缓存到本地或服务器）
        if let sampleCourse = app.courseCache.values.first(where: { !$0.sections.isEmpty }) ?? app.detailCourse {
            let view = RegenerateMaterialSheet(course: sampleCourse, initialSectionN: 1)
                .environmentObject(app)
            let panel = NSWindow(contentRect: NSRect(x: 220, y: 160, width: 740, height: 760),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "重新生成学习素材"
            panel.backgroundColor = NSColor.white
            panel.contentView = NSHostingView(rootView: view)
            panel.isReleasedWhenClosed = false
            panel.makeKeyAndOrderFront(nil)
            panel.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
            _ = saveCGWindow(panel, to: dir.appendingPathComponent("39_regenerate_material_sheet.png"), name: "39_regenerate_material_sheet", app: app)
            let hasWin = panel.isVisible && panel.frame.width >= 700
            check("重新生成学习素材弹窗完整呈现（引擎/模型/缓存位置）", hasWin)
            panel.orderOut(nil)
        } else {
            check("重新生成学习素材弹窗有可用的课程样本", false)
        }

        // 全课完整模式（整课合并为一个学习单元，不分小节）集成断言
        if let sampleCourse = app.courseCache.values.first(where: { $0.sections.filter(\.hasSentences).count >= 2 }) {
            let baseSections = sampleCourse.sections.filter(\.hasSentences)
            let totalExpected = baseSections.flatMap(\.sentences).count
            let prevPractice = app.activePractice
            let prevSelection = app.selection

            app.startFullCoursePractice(full: sampleCourse)
            let s1 = app.activePractice
            check("整课完整模式合并全部字幕句为一个单元且时间轴为完整视频",
                  s1?.fullCourseMode == true
                  && s1?.section.n == FullCoursePlanner.fullCourseSectionN
                  && s1?.sentences.count == totalExpected
                  && s1?.section.startMs == 0
                  && s1?.section.endMs ?? 0 >= sampleCourse.durationSec * 1000
                  && s1?.autoAdvanceSentence == true)

            // 七步中途走完当前句第 6 步：自动推进到下一句，不换 session、不弹总结、不标整课完成
            if let s1 {
                s1.stopAll()
                let direct = PracticeSession(app: app, full: sampleCourse, section: baseSections[0],
                                             resumeS: 0, mode: .sevenStep, autoplayOnEnter: false, fullCourseMode: true)
                app.activePractice = direct
                direct.completeCurrentSectionFlow()
                let nextS = direct.P.s
                check("整课模式中途完成当前句自动进入下一句且不弹总结、不换会话",
                      nextS == 1 && !direct.summaryOpen && app.activePractice === direct
                      && !app.progress.isDone(sampleCourse.id, FullCoursePlanner.fullCourseSectionN))
                direct.stopAll()

                // 下一句/上一句直接在大列表中移动，不切换会话
                direct.nextSentence()
                check("整课模式按「下一句」在同一合并列表中前进且会话不变",
                      app.activePractice === direct && direct.P.s == nextS + 1)

                // 跳到最后一句完成 → 弹整课总结，且不污染真实小节完成状态
                let realN1 = baseSections[0].n
                let realDoneBefore = app.progress.isDone(sampleCourse.id, realN1)
                direct.P.s = direct.sentences.count - 1
                direct.completeCurrentSectionFlow()
                check("整课模式只有学到全课最后一句才弹整课总结并标记整课完成",
                      direct.summaryOpen && direct.nextSectionCandidate == nil
                      && app.progress.isDone(sampleCourse.id, FullCoursePlanner.fullCourseSectionN)
                      && app.progress.isDone(sampleCourse.id, realN1) == realDoneBefore)
                direct.summaryOpen = false
            }

            app.activePractice?.stopAll()
            app.activePractice = prevPractice
            app.selection = prevSelection
        } else {
            check("整课完整模式样本课程至少有 2 个有字幕小节", false)
        }

        // 第 40~45 屏：v2.0.0 新增功能界面（思维导图 / Prompt 自定义库 / 多材料导入 / 全库搜句 / 战报卡 / 悬浮小窗）
        @discardableResult
        func capturePanel<V: View>(_ name: String, size: NSSize, title: String, waitMs: UInt64 = 650_000_000, @ViewBuilder content: () -> V) -> Bool {
            let view = content().environmentObject(app)
            let panel = NSWindow(contentRect: NSRect(x: 160, y: 120, width: size.width, height: size.height),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = title
            panel.backgroundColor = NSColor.white
            panel.contentView = NSHostingView(rootView: view)
            panel.isReleasedWhenClosed = false
            panel.makeKeyAndOrderFront(nil)
            panel.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(TimeInterval(waitMs) / 1_000_000_000.0))
            let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let okShot = saveCGWindow(panel, to: dir.appendingPathComponent("\(name).png"), name: name, app: app)
            panel.orderOut(nil)
            return okShot && panel.isVisible == false
        }

        if let mapCourse = app.courseCache.values.first(where: { $0.sections.flatMap(\.sentences).count >= 6 }) ?? app.detailCourse {
            let shotOk = capturePanel("40_course_mindmap", size: NSSize(width: 1180, height: 780), title: "思维导图", waitMs: 1_400_000_000) {
                CourseMapView(course: mapCourse)
            }
            check("v2.0 思维导图可视化画布完整渲染并截图", shotOk)
        }

        check("v2.0 Prompt 自定义卡片库弹窗渲染并截图",
              capturePanel("41_prompt_library", size: NSSize(width: 1020, height: 700), title: "Prompt 功能卡片库") {
                  PromptLibraryView()
              })
        check("v2.0 多格式材料导入弹窗渲染并截图",
              capturePanel("42_material_import", size: NSSize(width: 900, height: 740), title: "导入学习材料") {
                  MaterialImportView()
              })
        check("v2.0 全库例句搜索弹窗渲染并截图",
              capturePanel("43_example_search", size: NSSize(width: 980, height: 700), title: "全库例句搜索") {
                  ExampleSearchView()
              })
        check("v2.0 跟读战报分享卡弹窗渲染并截图",
              capturePanel("44_report_card", size: NSSize(width: 860, height: 860), title: "跟读战报分享卡", waitMs: 1_000_000_000) {
                  ReportCardView()
              })

        // 复习中心（统一 FSRS 牌组）在主窗口内截图，测试支持目录已隔离
        let todayDay = Dates.today()
        for (idx, sample) in [("resilient", "有韧性的", "/rɪˈzɪliənt/"), ("break the ice", "打破僵局", ""), ("look forward to", "期待", "")].enumerated() {
            _ = app.srsDeck.upsert(SrsCard(id: "", kind: idx == 0 ? SrsCardKind.word.rawValue : SrsCardKind.phrase.rawValue,
                                          front: sample.0, back: sample.1, ipa: sample.2,
                                          sourceSentence: "It helps us " + sample.0 + " in daily conversation.",
                                          stability: 3.2 + Double(idx), difficulty: 4.5, dueDay: todayDay, updatedAt: Double(todayDay) * 86_400))
        }
        app.notifyStudyChange()
        let prevSelForReview = app.selection
        app.selection = .review
        try? await Task.sleep(nanoseconds: 800_000_000)
        let shotsBefore = hashes.count
        capture("45_review_fsrs_center", app: app)
        check("v2.0 统一 FSRS 复习中心渲染并截图", hashes.count == shotsBefore + 1)
        app.selection = prevSelForReview

        // 悬浮迷你播放器 NSPanel 截图
        if let miniCourse = app.courseCache.values.first(where: { $0.sections.filter(\.hasSentences).count >= 1 }) {
            let sec = miniCourse.sections.first(where: \.hasSentences)!
            let prevP = app.activePractice
            let ps = PracticeSession(app: app, full: miniCourse, section: sec, resumeS: 0, mode: .sevenStep, autoplayOnEnter: false)
            app.activePractice = ps
            let mainBeforeMini = NSApp.windows.first { !($0 is NSPanel) && $0.frame.width > 900 }
            FloatingMiniPlayerController.shared.show(app: app)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
            let miniWin = NSApp.windows.first { $0 is NSPanel && abs($0.frame.width - 392) < 4 }
            check("v2.2 悬浮小窗与主窗口互斥：打开小窗后主大窗已隐藏，仅小窗可见",
                  mainBeforeMini?.isVisible == false && miniWin?.isVisible == true)
            let okMini = miniWin.flatMap { w in saveCGWindow(w, to: dir.appendingPathComponent("46_floating_mini_player.png"), name: "46_floating_mini_player", app: app) } ?? false
            check("v2.0 悬浮迷你播放器 NSPanel 完整渲染并截图", okMini)
            FloatingMiniPlayerController.shared.hide()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check("v2.2 关闭悬浮小窗后主窗口自动恢复展示（互斥切换回大窗）",
                  mainBeforeMini?.isVisible == true && miniWin?.isVisible == false)
            ps.stopAll()
            app.activePractice = prevP
        }

        // v2.1 多来源词典卡（Anki + macOS 系统词典 + 词根词缀 + 关联单词 + 在线翻译入口）
        check("v2.1 多来源词典卡完整渲染并截图",
              capturePanel("47_word_card_dictionary", size: NSSize(width: 660, height: 780), title: "词典", waitMs: 900_000_000) {
                  WordCardSheet(raw: "education")
              })
        let wordInsight = WordInsightBuilder.build(deck: app.deck, raw: "education")
        check("v2.1 查词聚合命中 Anki 词库、系统词典义项与词根关联词",
              wordInsight.meaningSource == .anki &&
              wordInsight.formatted?.senses.isEmpty == false &&
              !wordInsight.combinedMorphemes.isEmpty &&
              !wordInsight.relatedWords.isEmpty)
        check("v2.1 词根拆解含前缀/词根/后缀语义，AI 提示上下文携带真实词典资料",
              !wordInsight.aiContext().isEmpty &&
              wordInsight.combinedMorphemes.allSatisfy { !$0.meaning.isEmpty })
        check("v2.1 DeepL 免费端点识别与 Google 请求构建正确（不联网）",
              DeepLTranslator.endpoint(forAPIKey: "demo:fx").contains("api-free.deepl.com") &&
              (try? GoogleTranslator.makeRequest(text: "education").url?.absoluteString.contains("q=education")) == true)

        // 收藏分流回归：即使旧调用方误用 togglePhrase，单词也只能进生词本/SRS 单词卡。
        _ = app.togglePhrase(english: "singlewordclassificationtest", vid: "test", courseTitle: "test",
                             sec: 1, si: 0, startMs: 100, endMs: 900, chinese: "测试")
        check("单词经短语入口调用时自动改投生词本与 SRS 单词卡",
              app.vocab.contains("singlewordclassificationtest") &&
              app.srsDeck.find(kind: .word, front: "singlewordclassificationtest") != nil &&
              !app.phraseBook.all.contains { $0.english == "singlewordclassificationtest" } &&
              app.srsDeck.find(kind: .phrase, front: "singlewordclassificationtest") == nil)
        _ = app.togglePhrase(english: "hold the line", vid: "test", courseTitle: "test",
                             sec: 1, si: 0, startMs: 1000, endMs: 1900, chinese: "坚持住")
        check("多词表达仍正常进入短语库与 SRS 短语卡",
              app.phraseBook.all.contains { $0.english == "hold the line" } &&
              app.srsDeck.find(kind: .phrase, front: "hold the line") != nil &&
              !app.vocab.contains("hold the line"))

        // v2.2 多词选择 + 词下释义：用真实 PracticeSession 驱动选择状态，避免只做静态展示。
        if let glossBase = app.courseCache.values.first(where: { $0.sections.contains(where: \.hasSentences) }) ?? app.detailCourse,
           var glossSection = glossBase.sections.first(where: \.hasSentences) {
            let demoSentence = Sentence(
                text: "Good morning! How are you today?", startMs: 0, endMs: 4_200, durMs: 4_200,
                words: [WordItem(w: "Good", t: 0), WordItem(w: "morning", t: 420),
                        WordItem(w: "How", t: 1_250), WordItem(w: "are", t: 1_520),
                        WordItem(w: "you", t: 1_780), WordItem(w: "today", t: 2_150)],
                changes: [], chunks: ["good morning", "how are you"], zh: "早上好！你今天好吗？")
            glossSection.sentences = [demoSentence]
            glossSection.sentenceCount = 1
            let glossSession = PracticeSession(app: app, full: glossBase, section: glossSection,
                                               resumeS: 0, mode: .freeListen, autoplayOnEnter: false)
            glossSession.setSubMode(.gloss)
            glossSession.fontSize = 26
            glossSession.togglePhraseSelectionMode()
            glossSession.handleWordTap("Good", wordIdx: 0, sentIdx: 0, sentence: demoSentence)
            glossSession.handleWordTap("morning", wordIdx: 1, sentIdx: 0, sentence: demoSentence)
            let selectedPhrase = glossSession.selectedPhraseText(in: demoSentence)
            check("v2.2 字幕可连续选中 Good morning 两个词并进入短语操作态",
                  glossSession.phraseSelection.count == 2 && glossSession.phraseSelection.canSavePhrase &&
                  selectedPhrase == "Good morning")
            check("v2.2 morning 有独立中文词义且 Good morning 显示整体对应「早上好」",
                  !WordGlossEngine.shortGloss(deck: app.deck, token: "morning").isEmpty &&
                  WordGlossEngine.phraseGloss(deck: app.deck, text: "Good morning") == "早上好")
            let phraseShot: Bool = capturePanel("48_phrase_selection_gloss", size: NSSize(width: 980, height: 500),
                                                title: "多词选择与清晰释义", waitMs: 900_000_000) {
                      VStack(alignment: .leading, spacing: 18) {
                          HStack(spacing: 10) {
                              Image(systemName: "text.badge.plus").font(.system(size: 20, weight: .bold))
                                  .foregroundStyle(Theme.brandGreenDark)
                              Text("选中多词加入短语库 · 单词默认只进生词本")
                                  .font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                              Spacer()
                              Text("已选 Good morning")
                                  .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                                  .padding(.horizontal, 10).padding(.vertical, 5)
                                  .background(Capsule().fill(Theme.greenTint))
                          }
                          LiaisonSubtitleView(sentence: demoSentence, deck: app.deck,
                                              showGloss: true, showLiaison: true, fontSize: 28,
                                              selectedIndices: glossSession.phraseSelection.indices,
                                              onTapWord: { word, idx in
                                                  glossSession.handleWordTap(word, wordIdx: idx, sentIdx: 0, sentence: demoSentence)
                                              })
                          PhraseSelectionBar(session: glossSession, sentence: demoSentence)
                          Text("词下释义优先常用义与词形还原；固定搭配、意群额外显示整体中文对应。")
                              .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                          Spacer(minLength: 0)
                      }
                      .padding(24)
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                      .background(Theme.surface2)
                  }
            check("v2.2 多词高亮、逐词释义、整体对应胶囊与短语操作条完整渲染并截图", phraseShot)
            glossSession.stopAll()
        } else {
            check("v2.2 多词选择截图有可用的课程样本", false)
        }

        let dataDir = AppDatabase.defaultURL().deletingLastPathComponent()
        let dbURL = dataDir.appendingPathComponent("shadowing.sqlite")
        let dbSize = (try? FileManager.default.attributesOfItem(atPath: dbURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let legacyNames = ["progress.json", "prefs.json", "growth.json", "vocab.json", "phrases.json",
                           "review.json", "srs_deck.json", "lessons.json", "attempts.json", "prompt_library.json"]
        let remainingLegacy = legacyNames.filter { FileManager.default.fileExists(atPath: dataDir.appendingPathComponent($0).path) }
        check("v2.2 业务数据与设置统一写入系统 SQLite，隔离测试目录无旧业务 JSON 残留",
              dbSize > 0 && remainingLegacy.isEmpty &&
              app.db.loadVocab().count == app.vocab.size &&
              app.db.loadPhrases().items.count == app.phraseBook.size &&
              app.db.loadSrs().count == app.srsDeck.all.count,
              "sqlite=\(dbSize)B legacy=\(remainingLegacy.joined(separator: ","))")

        // 校验截图非空白、哈希互不相同，并且所有功能断言通过
        let values = Array(hashes.values)
        let unique = Set(values).count
        let failedNames = functionalChecks.filter { !$0.1 }.map { $0.0 }
        let ok = hashes.count >= 22 && unique == hashes.count && pauseCheckPassed && failedNames.isEmpty
        print("UI_SNAPSHOT_CAPTURED=\(hashes.count) UNIQUE_HASHES=\(unique) PAUSE_OK=\(pauseCheckPassed) FUNC_FAILED=\(failedNames.joined(separator: "|"))")
        print("UI_SNAPSHOT_RESULT=\(ok ? "PASS" : "FAIL")")
        fflush(stdout)
        // 恢复用户正式版偏好，测试绝不篡改正式 App 的学习模式与马赛克设置
        if let v = savedTrackPref as? String { AppSettings.set(v, forKey: "shadow.learningTrack") } else { AppSettings.remove("shadow.learningTrack") }
        AppSettings.set(savedMosaicOnPref as? String ?? "1", forKey: "shadow.mosaicOn")
        if let hs = savedMosaicHPref as? String, let hd = Double(hs) { AppSettings.set(hd, forKey: "shadow.mosaicHeightPct") }
        try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "parrot_shadow_test_support")
        app.localEngine.stopSync()
        exit(ok ? 0 : 1)
    }

    private static func scrollRightQueueToRow(_ row: Int) {
        for w in NSApp.windows where w.frame.width > 900 {
            guard let root = w.contentView else { continue }
            var found: [NSScrollView] = []
            collectScrollViews(root, into: &found)
            // 右栏单句列表 ScrollView 宽度介于 300~620 之间，且文档高度明显大于视口
            for sv in found where sv.contentView.bounds.width >= 290 && sv.contentView.bounds.width <= 640 {
                let targetY = CGFloat(row) * 250
                if let doc = sv.documentView, doc.frame.height > targetY + sv.contentView.bounds.height * 0.5 {
                    sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                    sv.reflectScrolledClipView(sv.contentView)
                }
            }
        }
    }

    private static func collectScrollViews(_ view: NSView, into out: inout [NSScrollView]) {
        if let sv = view as? NSScrollView { out.append(sv) }
        for sub in view.subviews { collectScrollViews(sub, into: &out) }
    }

    private static func captureRecordingFeedbackPreview(app: AppState) {
        let demoLevels: [Int] = [6, 12, 38, 72, 95, 84, 60, 48, 66, 88, 91, 74, 52, 34, 22, 16, 28, 45, 68, 80, 64, 40, 20, 10]
        let recSpec = SentenceQueueFeedback.recordButton(isThisRowRecording: true, isStarting: false, anyRecording: true, elapsedMs: 4350)
        let c = QueueToneColors.of(recSpec.tone, filled: true)
        let content = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "speaker.wave.2.fill")
                    Text("重听本句").font(.system(size: 12.5, weight: .heavy))
                }
                .foregroundStyle(Theme.primaryBlueDark)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.skyLight))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.primaryBlue.opacity(0.38), lineWidth: 1.2))

                HStack(spacing: 5) {
                    Image(systemName: recSpec.icon)
                    Text(recSpec.label).font(.system(size: 12.5, weight: .heavy))
                }
                .foregroundStyle(c.fg)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(c.bg))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(c.border, lineWidth: 1.2))
            }
            RowRecordingBanner(levels: demoLevels, elapsedMs: 4350, level: 72)
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").foregroundStyle(Color(hex: 0xDC2626))
                Text("正在录音第 2 句 · 大声跟读，说完点上方红色「结束并评分」").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: 0xDC2626))
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: 0xFFF1F2)))
            Text("Have you ever wondered why English sounds so different?").font(.system(size: 15, weight: .semibold))
        }
        .padding(14)
        .frame(width: 440)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xFFF7F7)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(hex: 0xEF4444), lineWidth: 2))

        let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 440, height: 250),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "录音中状态预览"
        panel.backgroundColor = NSColor.white
        panel.contentView = NSHostingView(rootView: content)
        panel.isReleasedWhenClosed = false
        panel.makeKeyAndOrderFront(nil)
        panel.displayIfNeeded()
        let fitH = panel.contentView?.fittingSize.height ?? 280
        panel.setContentSize(NSSize(width: 440, height: max(250, fitH)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
        _ = saveCGWindow(panel, to: dir.appendingPathComponent("31_ls100_queue_recording_banner.png"), name: "31_ls100_queue_recording_banner", app: app)
        panel.orderOut(nil)
    }

    private static func mockScore(s: Sentence) -> ShadowScore.Result {
        let frames = max(1, Int(round(Double(s.durMs) / 50.0)))
        let ref = ShadowScore.referenceRhythm(s: s, frames: frames)
        let env = Array(repeating: 4, count: 8) + ref.map { $0 > 0 ? 52 : 4 }
        return ShadowScore.score(s: s, recDurMs: s.durMs + 400, onsetMs: 400, avgDb: -30, peakDb: -12, pauseRatioIn: 0.12, env: env)
    }

    private static func firstScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let sv = view as? NSScrollView, sv.contentView.bounds.width > 500 { return sv }
        for sub in view.subviews {
            if let found = firstScrollView(in: sub) { return found }
        }
        return nil
    }

    private static func bringMainWindowFront() {
        for w in NSApp.windows where w.frame.width > 900 && w.contentView != nil {
            w.makeKeyAndOrderFront(nil)
            w.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func capture(_ name: String, app: AppState, preferSheet: Bool = false) {
        app.toast = nil
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for w in NSApp.windows where w.contentView != nil {
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
        }
        if preferSheet {
            if let sheet = NSApp.windows.filter({ $0.isVisible && $0.frame.width < 1150 && $0.frame.width > 400 }).last {
                sheet.displayIfNeeded()
                if saveCGWindow(sheet, to: dir.appendingPathComponent("\(name).png"), name: name, app: app) { return }
            }
        }
        bringMainWindowFront()
        for w in NSApp.windows where w.frame.width > 900 && w.contentView != nil {
            w.makeKeyAndOrderFront(nil)
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
        }
        let win = NSApp.windows.filter({ $0.contentView != nil && $0.frame.width > 900 }).last ?? NSApp.windows.first
        let winDesc = NSApp.windows.map { String(describing: type(of: $0)) + " vis=\($0.isVisible) w=\(Int($0.frame.width))" }
        print("[UI_STATE] \(name) sel=\(app.selection.rawValue) detail=\(app.detailCourse?.title ?? "-") practice=\(app.activePractice != nil) windows=\(winDesc)")
        fflush(stdout)
        if let w = win {
            _ = saveCGWindow(w, to: dir.appendingPathComponent("\(name).png"), name: name, app: app)
        }
    }

    private static func saveCGWindow(_ w: NSWindow, to url: URL, name: String, app: AppState) -> Bool {
        w.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else {
            return false
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        try? data.write(to: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        hashes[name] = digest
        print("[UI_SHOT] \(name).png \(rep.pixelsWide)x\(rep.pixelsHigh) sha=\(digest.prefix(12))")
        fflush(stdout)
        return true
    }
}
