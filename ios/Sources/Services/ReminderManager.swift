import Foundation
import UIKit
import UserNotifications

/// Local daily study & FSRS review reminder scheduler (zero remote tracking, 100% on-device).
@MainActor
final class ReminderManager: ObservableObject {
    static let shared = ReminderManager()
    private static let notificationID = "com.kael.shadowingtalk.daily-reminder"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "settings.reminderEnabled")
        }
    }
    @Published var hour: Int {
        didSet {
            UserDefaults.standard.set(hour, forKey: "settings.reminderHour")
        }
    }
    @Published var minute: Int {
        didSet {
            UserDefaults.standard.set(minute, forKey: "settings.reminderMinute")
        }
    }
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var statusNote: String?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "settings.reminderEnabled")
        hour = d.object(forKey: "settings.reminderHour") != nil ? d.integer(forKey: "settings.reminderHour") : 20
        minute = d.object(forKey: "settings.reminderMinute") != nil ? d.integer(forKey: "settings.reminderMinute") : 30
    }

    var reminderDate: Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date()
    }

    func setTime(from date: Date, dueCount: Int, todaySeconds: Int, goalMinutes: Int) async {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        hour = comps.hour ?? 20
        minute = comps.minute ?? 30
        if enabled {
            await reschedule(dueCount: dueCount, todaySeconds: todaySeconds, goalMinutes: goalMinutes)
        }
    }

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func setEnabled(_ next: Bool, dueCount: Int, todaySeconds: Int, goalMinutes: Int) async {
        if !next {
            enabled = false
            statusNote = nil
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
            return
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        switch settings.authorizationStatus {
        case .notDetermined:
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                await refreshAuthorizationStatus()
                if granted {
                    enabled = true
                    statusNote = nil
                    await reschedule(dueCount: dueCount, todaySeconds: todaySeconds, goalMinutes: goalMinutes)
                } else {
                    enabled = false
                    statusNote = "通知权限未开启，可在系统设置中允许鹦鹉跟读发送提醒。"
                }
            } catch {
                enabled = false
                statusNote = "请求通知权限失败：\(error.localizedDescription)"
            }
        case .denied:
            enabled = false
            statusNote = "系统通知权限已关闭，请前往「设置 → 鹦鹉跟读 → 通知」开启。"
        default:
            enabled = true
            statusNote = nil
            await reschedule(dueCount: dueCount, todaySeconds: todaySeconds, goalMinutes: goalMinutes)
        }
    }

    /// Rebuilds the local reminder schedule. If today's goal is met AND no FSRS cards are due,
    /// avoids nagging today and schedules cleanly for tomorrow's slot.
    func reschedule(dueCount: Int, todaySeconds: Int, goalMinutes: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        guard enabled else { return }

        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let goalMet = todaySeconds >= max(5, goalMinutes) * 60
        let content = UNMutableNotificationContent()
        content.sound = .default
        if dueCount > 0 && !goalMet {
            let remain = max(1, goalMinutes - todaySeconds / 60)
            content.title = "今天还有 \(dueCount) 张表达待复习"
            content.body = "再跟读 \(remain) 分钟即可达成今日目标，保持语感。"
        } else if dueCount > 0 {
            content.title = "FSRS 科学复习提醒"
            content.body = "有 \(dueCount) 条生词与表达已到期，花 3 分钟巩固记忆。"
        } else {
            content.title = "每日跟读时间到了"
            content.body = "打开鹦鹉跟读，完成今天的口语跟读练习。"
        }

        let cal = Calendar.current
        let now = Date()
        var targetComps = DateComponents()
        targetComps.hour = hour
        targetComps.minute = minute

        if goalMet && dueCount == 0 {
            // Skip today if target time is still ahead; schedule exact trigger for tomorrow
            if let tomorrow = cal.date(byAdding: .day, value: 1, to: now) {
                var nextDay = cal.dateComponents([.year, .month, .day], from: tomorrow)
                nextDay.hour = hour
                nextDay.minute = minute
                let trigger = UNCalendarNotificationTrigger(dateMatching: nextDay, repeats: false)
                let req = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
                try? await center.add(req)
                return
            }
        }

        let trigger = UNCalendarNotificationTrigger(dateMatching: targetComps, repeats: true)
        let req = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
        try? await center.add(req)
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
