import ActivityKit
import Combine
import Foundation

/// Starts, updates and ends the Dynamic Island / Lock Screen Live Activity for a practice session.
@MainActor
final class PracticeLiveActivity: ObservableObject {
    private var activity: Activity<ShadowingActivityAttributes>?

    init() {
        activity = Activity<ShadowingActivityAttributes>.activities.first
    }

    func update(courseTitle: String, trackTitle: String, state: ShadowingActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = ShadowingActivityAttributes(courseTitle: courseTitle, trackTitle: trackTitle)
        let content = ActivityContent(state: state, staleDate: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let existing = self.activity,
               existing.activityState == .active,
               existing.attributes.courseTitle == courseTitle,
               existing.attributes.trackTitle == trackTitle {
                await existing.update(content)
            } else {
                if let old = self.activity {
                    await old.end(nil, dismissalPolicy: .immediate)
                    self.activity = nil
                }
                do {
                    self.activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
                } catch {
                    self.activity = nil
                }
            }
        }
    }

    func end() {
        guard let current = activity else { return }
        activity = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}
