import SwiftUI
import UIKit

enum AppTab: Hashable { case today, practice, courses, review, profile }
enum CourseFilter: String, CaseIterable, Identifiable {
    case all = "全部", studying = "在学", downloaded = "已下载", fromMac = "来自 Mac"
    var id: String { rawValue }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let bg = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 7/255, green: 12/255, blue: 20/255, alpha: 1)
                : UIColor(red: 242/255, green: 246/255, blue: 251/255, alpha: 1)
        }
        let selected = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 85/255, green: 200/255, blue: 245/255, alpha: 1)
                : UIColor(red: 13/255, green: 142/255, blue: 208/255, alpha: 1)
        }
        let normal = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 140/255, green: 155/255, blue: 179/255, alpha: 1)
                : UIColor(red: 94/255, green: 113/255, blue: 137/255, alpha: 1)
        }
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = bg
        appearance.shadowColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.08)
                : UIColor(white: 0, alpha: 0.08)
        }
        for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            item.normal.iconColor = normal
            item.normal.titleTextAttributes = [.foregroundColor: normal]
            item.selected.iconColor = selected
            item.selected.titleTextAttributes = [.foregroundColor: selected]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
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
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store).environmentObject(saved).environmentObject(account)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dynamicTypeSize) private var systemSize
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("settings.largeText") private var large = false
    @AppStorage("settings.reduceMotion") private var reduceMotion = false
    @AppStorage("settings.appearance") private var appearance = "system"
    @State private var tab: AppTab = .today
    @State private var filter: CourseFilter = .all

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { TodayView(tab: $tab, filter: $filter) }
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(AppTab.today)
            NavigationStack { PracticeHomeView(tab: $tab) }
                .tabItem { Label("跟读", systemImage: "waveform") }.tag(AppTab.practice)
            NavigationStack { CoursesView(tab: $tab, filter: $filter) }
                .tabItem { Label("学习库", systemImage: "square.grid.2x2.fill") }.tag(AppTab.courses)
            NavigationStack { ProfileView() }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(AppTab.profile)
        }
        .tint(Brand.green)
        .foregroundStyle(Brand.ink)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .environment(\.dynamicTypeSize, large ? max(systemSize, .xxxLarge) : systemSize)
        .environment(\.appReduceMotion, systemMotion || reduceMotion)
        .transaction { if systemMotion || reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        .alert("需要留意", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("知道了", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}
