import AppIntents
import Combine
import Foundation

enum ShortcutAction: Equatable {
    case resumeLast
    case startSevenSteps
    case startHundredLS
    case openReview
}

/// Bridges Siri Shortcuts (AppIntents) into RootView navigation cleanly on MainActor.
@MainActor
final class AppShortcutRouter: ObservableObject {
    static let shared = AppShortcutRouter()
    @Published var pendingAction: ShortcutAction?
    var isPracticeScreenActive = false

    private init() {}

    func trigger(_ action: ShortcutAction) {
        pendingAction = action
    }

    func consume() -> ShortcutAction? {
        defer { pendingAction = nil }
        return pendingAction
    }
}

struct StartLastPracticeIntent: AppIntent {
    static var title: LocalizedStringResource = "继续上次跟读"
    static var description = IntentDescription("打开鹦鹉跟读并继续上次训练的课程。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppShortcutRouter.shared.trigger(.resumeLast) }
        return .result()
    }
}

struct StartSevenStepsIntent: AppIntent {
    static var title: LocalizedStringResource = "开始七步跟读"
    static var description = IntentDescription("以七步跟读模式开始训练。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppShortcutRouter.shared.trigger(.startSevenSteps) }
        return .result()
    }
}

struct StartHundredLSIntent: AppIntent {
    static var title: LocalizedStringResource = "开始 100LS 跟读"
    static var description = IntentDescription("以 100LS 五阶段模式开始训练。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppShortcutRouter.shared.trigger(.startHundredLS) }
        return .result()
    }
}

struct OpenSavedReviewIntent: AppIntent {
    static var title: LocalizedStringResource = "打开表达回顾"
    static var description = IntentDescription("打开本机收藏的单词与句子回顾队列。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppShortcutRouter.shared.trigger(.openReview) }
        return .result()
    }
}

struct ShadowingAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLastPracticeIntent(),
            phrases: [
                "用\(.applicationName)继续跟读",
                "在\(.applicationName)继续上次训练"
            ],
            shortTitle: "继续跟读",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: StartSevenStepsIntent(),
            phrases: [
                "用\(.applicationName)开始七步跟读"
            ],
            shortTitle: "七步跟读",
            systemImageName: "waveform.path"
        )
        AppShortcut(
            intent: StartHundredLSIntent(),
            phrases: [
                "用\(.applicationName)开始 100LS"
            ],
            shortTitle: "100LS 训练",
            systemImageName: "repeat"
        )
        AppShortcut(
            intent: OpenSavedReviewIntent(),
            phrases: [
                "打开\(.applicationName)表达回顾",
                "用\(.applicationName)复习收藏"
            ],
            shortTitle: "表达回顾",
            systemImageName: "bookmark.fill"
        )
    }
}
