import SwiftUI
import AppKit
import ShadowCore

@main
struct ShadowMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup("鹦鹉跟读 Mac") {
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
            }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 880)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 鹦鹉跟读 Mac") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        NSApplication.AboutPanelOptionKey.applicationName: "鹦鹉跟读 Mac",
                        NSApplication.AboutPanelOptionKey.applicationVersion: "1.6.5",
                        NSApplication.AboutPanelOptionKey.credits: "原生 Swift / SwiftUI · 七步影子跟读法\n内置本机独立引擎（语料/取流/切句/链接导入，无需外部服务器）\n内置 Anki 词根词库与本地节奏评分引擎"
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
