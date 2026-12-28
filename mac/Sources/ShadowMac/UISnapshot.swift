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

    private static func run(_ app: AppState) async {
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
                    session.switchMode(.freeListen)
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
                    check("自由精听 AB 循环真实播放并重复（loopIteration>=1）", abOk)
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
                        let refWords = WordAligner.referenceWords(from: curS)
                        var demoTokens: [RecognizedToken] = []
                        for (wi, w) in refWords.enumerated() where wi != 1 {
                            let st = Int(Double(wi) / Double(max(1, refWords.count)) * Double(curS.durMs) * 0.9) + 80
                            demoTokens.append(RecognizedToken(text: w.lowercased(), startMs: st, endMs: st + 210))
                        }
                        demoTokens.append(RecognizedToken(text: "again", startMs: curS.durMs - 120, endMs: curS.durMs + 40))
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
                  session.abA == expectedRange?.startMs && session.abB == expectedRange?.endMs)
            let aBefore = session.abA
            if let a = aBefore {
                session.scrubTimeline(toMs: a + 60)
                check("区间内进度条定位不篡改 A 边界", session.abLoopOn && session.abA == a)
            }
            session.exitLoopAtStart()
            check("exitLoopAtStart 清空循环并保留 A 定位语义", !session.abLoopOn && session.abA == nil)
            session.stopAll()
        } else {
            check("选句循环测试会话存在", false)
        }

        // 第 20 屏：添加自定义链接弹窗（生产导入状态机驱动，切到挂载 .sheet 的学习页再打开）
        app.selection = .shelf
        app.detailCourse = nil
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        app.importModel.urlText = "https://www.bilibili.com/video/BV1YS4y1o7aq"
        app.importModel.openSheet()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        capture("20_import_link", app: app, preferSheet: true)
        let hasImportSheetWindow = NSApp.windows.contains { $0.isVisible && $0.frame.width > 400 && $0.frame.width < 1000 && $0.frame.height < 800 }
        let winSizes = NSApp.windows.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ",")
        check("添加链接弹窗在学习页以真实窗口呈现并绑定共享导入模型",
              app.importModel.isPresented && !app.importModel.urlText.isEmpty && hasImportSheetWindow && hashes["20_import_link"] != nil,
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

        // 第 22 屏：100LS 单句听说模式 + 原视频马赛克遮罩（新版「视频→小字幕卡→底部操作」三层练习布局）
        UserDefaults.standard.set(true, forKey: "shadow.mosaicOn")
        UserDefaults.standard.set(0.22, forKey: "shadow.mosaicHeightPct")
        if let session = app.activePractice, !session.sentences.isEmpty {
            app.selection = .practice
            session.lastScore = nil
            session.shadowCompare = nil
            session.rightTab = 0
            session.switchMode(.ls100)
            try? await Task.sleep(nanoseconds: 700_000_000)
            check("快捷切换至 100LS 模式后字幕进入盲听隐藏态", session.mode == .ls100 && session.subMode == .hidden)
            session.enterLS100Stage(LS100Stage.sentenceLoop.rawValue, autoplay: false)
            session.setLS100TargetPasses(100)
            session.player.setMuted(true)
            // 预热练习中该课视频缓存（若此前已下载则立即返回）
            _ = try? await APIClient.shared.prepareLocalVideo(app.baseURL, session.course.id)
            let before = session.ls100Progress.progress(forSentence: session.P.s)
            session.ls100Progress.recordListen(si: session.P.s)
            session.ls100Progress.recordSpeak(si: session.P.s)
            let after = session.ls100Progress.progress(forSentence: session.P.s)
            check("100LS 听说进度按完整一遍（听+说）累计", after.completedPasses - before.completedPasses == 1,
                  "\(before.completedPasses) -> \(after.completedPasses)")
            session.setLS100TargetPasses(50)
            check("100LS 目标遍数可调（100→50）", session.ls100Progress.targetPasses == 50)
            session.setLS100TargetPasses(100)
            session.lsPhase = .speak
            session.lsSpeakRemaining = 3.6
            session.lsSpeakTotal = 5.4
            session.setSubMode(.english)
            session.ls100Progress.showSubtitleOnSpeak = true
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            session.player.setMuted(true)
            session.pausePlayback()
            session.lsPhase = .speak
            capture("22_ls100_video_mosaic", app: app)
            session.stopAll()
        } else {
            check("100LS 测试会话存在", false)
        }

        // 校验截图非空白、哈希互不相同，并且所有功能断言通过
        let values = Array(hashes.values)
        let unique = Set(values).count
        let failedNames = functionalChecks.filter { !$0.1 }.map { $0.0 }
        let ok = hashes.count >= 22 && unique == hashes.count && pauseCheckPassed && failedNames.isEmpty
        print("UI_SNAPSHOT_CAPTURED=\(hashes.count) UNIQUE_HASHES=\(unique) PAUSE_OK=\(pauseCheckPassed) FUNC_FAILED=\(failedNames.joined(separator: "|"))")
        print("UI_SNAPSHOT_RESULT=\(ok ? "PASS" : "FAIL")")
        fflush(stdout)
        try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "parrot_shadow_test_support")
        app.localEngine.stopSync()
        exit(ok ? 0 : 1)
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
