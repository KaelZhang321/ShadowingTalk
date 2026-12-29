import SwiftUI
import AppKit
import ShadowCore

@main
struct ShadowMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup("ShadowingTalk") {
            if CommandLine.arguments.contains("--test-import-url") || CommandLine.arguments.contains("--selfcheck") || CommandLine.arguments.contains("--mode-audit") || FileManager.default.fileExists(atPath: "/tmp/parrot_test_import_url.txt") {
                EmptyView()
            } else {
                RootView()
                    .environmentObject(app)
                    .frame(minWidth: 1080, minHeight: 700)
                    .sheet(isPresented: Binding(get: { app.importModel.isPresented }, set: { app.importModel.isPresented = $0 })) {
                        ImportLinkView()
                            .environmentObject(app)
                    }
                    .sheet(isPresented: $app.showMaterialImportSheet) {
                        MaterialImportView().environmentObject(app)
                    }
                    .sheet(isPresented: $app.showExampleSearchSheet) {
                        ExampleSearchView().environmentObject(app)
                    }
                    .sheet(isPresented: $app.showPromptLibrarySheet) {
                        PromptLibraryView().environmentObject(app)
                    }
                    .sheet(isPresented: $app.showReportCardSheet) {
                        ReportCardView().environmentObject(app)
                    }
                    .sheet(isPresented: $app.showMindMapSheet) {
                        if let c = app.mindMapTargetCourse ?? app.activePractice?.course ?? app.detailCourse {
                            CourseMapView(course: c, practiceSession: app.activePractice?.course.id == c.id ? app.activePractice : nil)
                                .environmentObject(app)
                        } else {
                            VStack(spacing: 12) {
                                Text("请先在课程详情或练习页打开一门课，再生成思维导图")
                                    .font(.title3).foregroundStyle(Theme.textSecondary)
                                Button("知道了") { app.showMindMapSheet = false }.toyPrimary(fontSize: 13)
                            }.padding(40)
                        }
                    }
            }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 880)
        .commands {
            CommandMenu("学习工具") {
                Button("跟读姿势（盲听+单句循环+0.75x）") { app.activePractice?.toggleShadowPose() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(app.activePractice == nil)
                Button("悬浮迷你播放器开关") { FloatingMiniPlayerController.shared.toggle(app: app) }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button("思维导图 / 时间轴大纲") {
                    app.mindMapTargetCourse = app.activePractice?.course ?? app.detailCourse
                    app.showMindMapSheet = true
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Prompt 自定义卡片库") { app.showPromptLibrarySheet = true }
                Button("全库例句搜索") { app.showExampleSearchSheet = true }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("导入学习材料（TXT/EPUB/SRT/音视频）") { app.showMaterialImportSheet = true }
                Button("今日跟读战报卡") { app.showReportCardSheet = true }
            }
            CommandGroup(replacing: .appInfo) {
                Button("关于 ShadowingTalk") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        NSApplication.AboutPanelOptionKey.applicationName: "ShadowingTalk",
                        NSApplication.AboutPanelOptionKey.applicationVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0",
                        NSApplication.AboutPanelOptionKey.credits: "ShadowingTalk（鹦鹉跟读）· 原生 Swift / SwiftUI\n100LS 原书五阶段 / 七步跟读 · 全文逐句字幕 · 课程收藏与在学标记\n内置本机独立引擎（语料/取流/切句/链接导入，无需外部服务器）"
                    ])
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// macOS 27 的 `open --args` 在部分场景会丢弃启动参数；非交互验收可用该临时标记文件传入待测链接。
    private static let markerPath = "/tmp/parrot_test_import_url.txt"

    private static var markerExists: Bool {
        FileManager.default.fileExists(atPath: markerPath)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ModeAudit.startIfRequested() { return }
        if SelfCheck.startAsyncIfRequested() { return }
        var targetURL: String? = nil
        if let idx = CommandLine.arguments.firstIndex(of: "--test-import-url"), idx + 1 < CommandLine.arguments.count {
            targetURL = CommandLine.arguments[idx + 1]
        } else if Self.markerExists, let content = try? String(contentsOfFile: Self.markerPath, encoding: .utf8) {
            targetURL = content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let targetURL, !targetURL.isEmpty {
            runImportTest(targetURL: targetURL)
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func runImportTest(targetURL: String) {
        NSApp.setActivationPolicy(.regular)
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "ParrotShadowing import CLI verification")
        Task { @MainActor in
            try? "task entered\n".write(toFile: "/tmp/import_trace.log", atomically: true, encoding: .utf8)
            let app = AppState()
            app.engineMode = "local"
            await app.refreshHealthAndCatalog()
            if let fh = try? FileHandle(forWritingTo: URL(fileURLWithPath: "/tmp/import_trace.log")) {
                fh.seekToEndOfFile()
                try? fh.write(contentsOf: Data("after refresh\n".utf8))
                try? fh.close()
            }
            let ok = await app.importModel.runAndWait(url: targetURL, app: app)
            ProcessInfo.processInfo.endActivity(activity)
            let summary: [String: Any] = [
                "ok": ok,
                "videoId": app.importModel.lastDoneVideoId,
                "message": app.importModel.lastDoneMessage.isEmpty ? app.importModel.errorMessage : app.importModel.lastDoneMessage,
                "catalogCount": app.catalog.count,
                "catalogTopId": app.catalog.first?.id ?? "",
            ]
            if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
                let outURL = app.localEngine.dataDir.appendingPathComponent("test_import_result.json")
                try? data.write(to: outURL)
            }
            app.localEngine.stopSync()
            try? await Task.sleep(nanoseconds: 500_000_000)
            exit(ok ? 0 : 1)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 悬浮小窗打开期间保持「仅小窗」互斥：点击 Dock 图标不弹出大窗口，用户关闭小窗即恢复主窗口
        if FloatingMiniPlayerController.shared.isVisible { return false }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 小窗显示期间，主窗口只是 orderOut 隐藏；此时不能把最后一个主窗隐藏误判为退出。
        // 小窗关闭时会先恢复主窗，再清除 isVisible，因此正常关闭主窗仍保持原有退出行为。
        !FloatingMiniPlayerController.shared.isVisible
    }
}
