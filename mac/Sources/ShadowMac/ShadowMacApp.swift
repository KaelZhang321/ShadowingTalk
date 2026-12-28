import SwiftUI
import AppKit
import ShadowCore

@main
struct ShadowMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup("鹦鹉跟读 Mac") {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 1080, minHeight: 700)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 880)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 鹦鹉跟读 Mac") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        NSApplication.AboutPanelOptionKey.applicationName: "鹦鹉跟读 Mac",
                        NSApplication.AboutPanelOptionKey.applicationVersion: "1.3.0",
                        NSApplication.AboutPanelOptionKey.credits: "原生 Swift / SwiftUI · 七步影子跟读法\n云端语料与音频代理服务实时同步\n内置 Anki 词根词库与本地节奏评分引擎"
                    ])
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if SelfCheck.startAsyncIfRequested() { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
