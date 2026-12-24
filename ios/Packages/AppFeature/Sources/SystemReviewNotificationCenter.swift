import Foundation
import EngagementFeature
import StudyFeature
import UserNotifications

/// iOS's notification center for review reminders. `NotificationScheduler`
/// keeps the older learning reminders; both ask the same center for
/// permission.
@MainActor
final class SystemReviewNotificationCenter: ReviewNotificationCenter {
    func permission() async -> ReminderPermission {
        guard let center = NotificationScheduler.center else { return .denied }
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        default: return .allowed
        }
    }

    func requestPermission() async -> Bool {
        guard let center = NotificationScheduler.center else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingIds() async -> [String] {
        guard let center = NotificationScheduler.center else { return [] }
        return await center.pendingNotificationRequests().map(\.identifier)
    }

    func remove(ids: [String]) {
        NotificationScheduler.center?.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func add(_ reminder: ReviewReminder) async throws {
        try await NotificationScheduler.center?.add(Self.request(for: reminder))
    }

    /// A dated one-off at the student's local time. Its words are the same
    /// every time and name no subject or topic (`ReviewReminder`).
    static func request(for reminder: ReviewReminder, deviceCalendar: Calendar = .current) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.userInfo = [NotificationRouter.opensStudyKey: true]
        return UNNotificationRequest(
            identifier: reminder.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: reminder.fireDate(in: deviceCalendar), repeats: false))
    }
}
