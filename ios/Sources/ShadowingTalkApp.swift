import SwiftUI
import UIKit

enum AppTab: Hashable { case today, practice, courses, profile }
enum CourseFilter: String, CaseIterable, Identifiable {
    case all = "全部", studying = "在学", downloaded = "已下载", favorites = "收藏", fromMac = "来自 Mac"
    var id: String { rawValue }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(AppTheme.Dark.background) : UIColor(AppTheme.Light.surface)
        }
        appearance.shadowColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(AppTheme.Dark.navBorder) : UIColor(AppTheme.Light.navBorder)
        }
        let selected = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(AppTheme.Dark.primary) : UIColor(AppTheme.Light.primary)
        }
        let normal = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(AppTheme.Dark.textTertiary) : UIColor(AppTheme.Light.textTertiary)
        }
        for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            item.normal.iconColor = normal
            item.normal.titleTextAttributes = [.foregroundColor: normal]
            item.selected.iconColor = selected
            item.selected.titleTextAttributes = [.foregroundColor: selected]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        NeuralSpeechSafety.checkCrashGuardOnLaunch()
        LexiconStore.preloadAsync()
        Task { @MainActor in SystemSpeechPool.shared.warmUp() }
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        if identifier == BackgroundDownloadManager.sessionIdentifier {
            BackgroundDownloadManager.shared.registerBackgroundCompletionHandler(completionHandler)
        } else {
            completionHandler()
        }
    }
}

enum OrientationLock {
    @MainActor static func apply(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.orientationLock = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        }
    }
}

@main struct ShadowingTalkApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = LibraryStore()
    @StateObject private var saved = SavedExpressionStore()
    @StateObject private var account = AccountSession()
    @StateObject private var sync = CloudSyncManager()
    @StateObject private var srs = FSRS6Store()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(saved)
                .environmentObject(account)
                .environmentObject(sync)
                .environmentObject(srs)
        }
    }
}

private struct ShortcutPracticeLaunch: Identifiable {
    let id = UUID()
    let material: Material
    let track: LearningTrack
}

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CloudSyncManager
    @EnvironmentObject private var srs: FSRS6Store
    @ObservedObject private var shortcutRouter = AppShortcutRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var systemSize
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("settings.largeText") private var large = false
    @AppStorage("settings.reduceMotion") private var reduceMotion = false
    @AppStorage("settings.appearance") private var appearance = "system"
    @State private var tab: AppTab = .today
    @State private var filter: CourseFilter = .all
    @State private var shortcutPractice: ShortcutPracticeLaunch?
    @State private var shortcutReview = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { TodayView(tab: $tab, filter: $filter) }
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(AppTab.today)
            NavigationStack { PracticeHomeView(tab: $tab) }
                .tabItem { Label("跟读", systemImage: "waveform") }.tag(AppTab.practice)
            NavigationStack { CoursesView(tab: $tab, filter: $filter) }
                .tabItem { Label("学习库", systemImage: "square.grid.2x2.fill") }.tag(AppTab.courses)
            NavigationStack { ProfileView(tab: $tab) }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(AppTab.profile)
        }
        .tint(Brand.green)
        .foregroundStyle(Brand.ink)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .environment(\.dynamicTypeSize, large ? max(systemSize, .xxxLarge) : systemSize)
        .environment(\.appReduceMotion, systemMotion || reduceMotion)
        .transaction { if systemMotion || reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        .task {
            #if DEBUG
            applyDebugCaptureArgsIfNeeded()
            #endif
            srs.syncWithSavedExpressions(saved.items, tombstones: saved.deletedTombstones)
            srs.onMutation = { sync.markLocalDirtyAndScheduleSync() }
            sync.attach(
                account: account,
                store: store,
                saved: saved,
                onPullSRS: { remoteSRS in
                    srs.applyRemoteSRS(remoteSRS, tombstones: saved.deletedTombstones)
                    srs.syncWithSavedExpressions(saved.items, tombstones: saved.deletedTombstones)
                },
                onBuildSRS: {
                    srs.syncWithSavedExpressions(saved.items, tombstones: saved.deletedTombstones)
                    return srs.exportSRSJSON()
                }
            )
            await account.ensureCloudToken()
            store.bindAccountToken(account.activeCloudToken)
            if account.isLoggedIn {
                await sync.syncNow(trigger: "launch")
            }
            handleShortcutIfNeeded()
        }
        .onChange(of: account.activeCloudToken) { _, newToken in
            store.bindAccountToken(newToken)
            if account.isLoggedIn {
                Task { await sync.syncNow(trigger: "login") }
            } else {
                sync.resetForLogout()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && account.isLoggedIn {
                Task { await sync.syncNow(trigger: "foreground") }
            } else if phase == .background {
                let goal = max(5, UserDefaults.standard.integer(forKey: "settings.dailyGoalMinutes"))
                Task {
                    await ReminderManager.shared.reschedule(
                        dueCount: srs.dueCount,
                        todaySeconds: store.studyStats.todaySeconds,
                        goalMinutes: goal == 0 ? 20 : goal
                    )
                }
            }
        }
        .onChange(of: saved.items) { _, newItems in
            srs.syncWithSavedExpressions(newItems, tombstones: saved.deletedTombstones)
        }
        .onChange(of: shortcutRouter.pendingAction) { _, _ in
            handleShortcutIfNeeded()
        }
        .onOpenURL { url in
            if url.host == "practice" {
                AppShortcutRouter.shared.trigger(.resumeLast)
            }
        }
        .fullScreenCover(item: $shortcutPractice) { launch in
            NavigationStack {
                PracticeView(material: launch.material, section: nil, initialTrack: launch.track)
            }
        }
        .sheet(isPresented: $shortcutReview) {
            NavigationStack {
                ReviewView(tab: $tab)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("关闭") { shortcutReview = false }
                        }
                    }
            }
        }
        .alert("需要留意", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("知道了", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private func handleShortcutIfNeeded() {
        guard let action = shortcutRouter.consume() else { return }
        switch action {
        case .openReview:
            shortcutReview = true
        case .resumeLast, .startSevenSteps, .startHundredLS:
            if action == .resumeLast && (shortcutRouter.isPracticeScreenActive || shortcutPractice != nil) {
                return
            }
            if let material = store.lastMaterial ?? store.visibleOffline.first?.material {
                let study: Material
                if case .stale = store.availability(for: material) {
                    study = store.snapshot(for: material)?.material ?? material
                } else {
                    study = material
                }
                if store.availability(for: material) != .textOnly && store.availability(for: material).isUsable {
                    let chosenTrack: LearningTrack
                    switch action {
                    case .startSevenSteps: chosenTrack = .seven
                    case .startHundredLS: chosenTrack = .hundred
                    default: chosenTrack = store.preferredTrack(for: study) ?? .seven
                    }
                    shortcutPractice = ShortcutPracticeLaunch(material: study, track: chosenTrack)
                } else {
                    tab = .courses
                }
            } else {
                tab = .courses
            }
        }
    }

    #if DEBUG
    private func applyDebugCaptureArgsIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--capture-theme"), idx + 1 < args.count {
            let theme = args[idx + 1]
            if ["light", "dark", "system"].contains(theme) {
                appearance = theme
            }
        }
        if let idx = args.firstIndex(of: "--capture-tab"), idx + 1 < args.count {
            switch args[idx + 1] {
            case "today": tab = .today
            case "practice": tab = .practice
            case "courses": tab = .courses
            case "profile": tab = .profile
            case "review": shortcutReview = true
            case "workbench":
                let mat = store.lastMaterial ?? store.visibleOffline.first?.material ?? .demo
                shortcutPractice = ShortcutPracticeLaunch(material: mat, track: .hundred)
            default: break
            }
        }
    }
    #endif
}
