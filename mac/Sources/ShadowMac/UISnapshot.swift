import SwiftUI
import AppKit
import CryptoKit
import ShadowCore

/// UI 冒烟测试模式（仅在传入 `--ui-snapshot` 时激活）：
/// 由 RootView.onAppear 挂载，直接驱动视图树正在使用的同一个 AppState 实例；
/// 持久化目录已被 AppState 隔离到 /tmp，不污染真实用户数据。
@MainActor
enum UISnapshot {
    private static var started = false
    private static var hashes: [String: String] = [:]
    private static var pauseCheckPassed = false

    static func attachIfRequested(app: AppState) {
        guard CommandLine.arguments.contains("--ui-snapshot"), !started else { return }
        started = true
        Task {
            await run(app)
        }
    }

    private static func run(_ app: AppState) async {
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        bringMainWindowFront()

        app.baseURL = AppDefaults.defaultBase
        await app.refreshHealthAndCatalog()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        capture("01_home", app: app)

        app.detailCourse = nil
        app.selection = .shelf
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        capture("02_shelf", app: app)

        if let lite = app.catalog.first(where: { $0.audioPlayable }) {
            await app.openCourse(lite, origin: .shelf)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            capture("03_course_detail", app: app)
            if let full = app.detailCourse, let sec = full.sections.first {
                app.startPractice(full: full, section: sec)
                app.activePractice?.player.setMuted(true)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                app.activePractice?.player.setMuted(true)
                app.activePractice?.pausePlayback()
                try? await Task.sleep(nanoseconds: 900_000_000)
                let pausedOk = app.activePractice.map { !$0.player.isPlaying && $0.P.paused } ?? false
                pauseCheckPassed = pausedOk
                print("[UI_PAUSE_CHECK] stayedPaused=\(pausedOk)")
                capture("04_practice", app: app)

                // 单词卡 sheet（独立窗口，抓 sheet 自身）
                if let s0 = sec.sentences.first, let firstWord = s0.words.first {
                    let ctx = WordCardContext(raw: firstWord.w, ctxS: s0, ctxSi: 0, ctxWi: 0)
                    app.activePractice?.selectedWord = ctx
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    capture("05_word_card", app: app, preferSheet: true)
                    app.activePractice?.selectedWord = nil
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }

                // 本地合成包络评分卡渲染（写入隔离的临时目录，不影响真实记录）
                if let curS = sec.sentences.first {
                    app.activePractice?.lastScore = mockScore(s: curS)
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
                capture("06_score_card", app: app)
                app.activePractice?.lastScore = nil
                app.activePractice?.stopAll()
            }
        }

        // 填充少量隔离演示数据以渲染复习页 / 生词本 / 学习记录的真实布局
        if let s0 = app.activePractice?.section.sentences.first {
            app.review.add(s0.text, vid: app.activePractice!.course.id, sec: 1, si: 0, today: Dates.today() - 1)
            _ = app.vocab.toggle("creativity", atLabel: "第1节 · 第1句")
            _ = app.vocab.toggle("school", atLabel: "首页词库")
            for _ in 0..<3 { app.vocab.advance("school") }
            app.progress.recordScore(ScoreRecord(date: Dates.ymd(Dates.today()), vid: app.activePractice!.course.id,
                                                 sentence: s0.text, total: 86, grade: "良好",
                                                 rhythm: 85, complete: 92, fluency: 84, volume: 88, onset: 80))
        }

        app.selection = .review
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("07_review", app: app)

        app.selection = .words
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("08_vocab", app: app)

        app.selection = .stats
        try? await Task.sleep(nanoseconds: 800_000_000)
        capture("09_stats", app: app)

        app.selection = .settings
        try? await Task.sleep(nanoseconds: 900_000_000)
        capture("10_settings", app: app)

        // 校验截图非空白且哈希互不相同（证明各页面真实切换渲染）
        let values = Array(hashes.values)
        let unique = Set(values).count
        let ok = hashes.count >= 10 && unique == hashes.count && pauseCheckPassed
        print("UI_SNAPSHOT_CAPTURED=\(hashes.count) UNIQUE_HASHES=\(unique) PAUSE_OK=\(pauseCheckPassed)")
        print("UI_SNAPSHOT_RESULT=\(ok ? "PASS" : "FAIL")")
        fflush(stdout)
        try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "parrot_shadow_test_support")
        exit(ok ? 0 : 1)
    }

    private static func mockScore(s: Sentence) -> ShadowScore.Result {
        let frames = max(1, Int(round(Double(s.durMs) / 50.0)))
        let ref = ShadowScore.referenceRhythm(s: s, frames: frames)
        let env = Array(repeating: 4, count: 8) + ref.map { $0 > 0 ? 52 : 4 }
        return ShadowScore.score(s: s, recDurMs: s.durMs + 400, onsetMs: 400, avgDb: -30, peakDb: -12, pauseRatioIn: 0.12, env: env)
    }

    private static func bringMainWindowFront() {
        for w in NSApp.windows where w.frame.width > 900 && w.contentView != nil {
            w.makeKeyAndOrderFront(nil)
            w.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func capture(_ name: String, app: AppState, preferSheet: Bool = false) {
        let dir = URL(fileURLWithPath: "/tmp/parrot_ui_shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 刷新主窗口与所有可见窗口（含 sheet）
        for w in NSApp.windows where w.contentView != nil {
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
        }
        if preferSheet {
            // sheet 窗口为独立 NSWindow，尺寸小于主窗口且可见
            if let sheet = NSApp.windows.filter({ $0.isVisible && $0.frame.width < 900 && $0.frame.width > 250 }).last {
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
