#if os(iOS) || os(macOS)
import Foundation
import os
import UserNotifications

/// The app's `UNUserNotificationCenter` delegate (the iPhone's and the
/// Mac's): shows reminders as banners while the app is open — but not while
/// the student is inside a lesson or a unit check, where "a lesson is
/// waiting" would only interrupt the one they're doing (retention audit
/// 2026-12-16, finding 17) — and turns a tapped reminder into "open this
/// lesson" via `onOpenLesson`, or a tapped Daily Debate reminder into "open
/// the game" via `onOpenDailyDebate`.
///
/// The app must install `shared` as the center's delegate before launch
/// finishes, or a tap that cold-launches the app is never delivered. A tap
/// that arrives before `onOpenLesson` is set is held and handed over as
/// soon as it is.
@MainActor
public final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationRouter()

    /// Called on the main actor with the lesson id from a tapped reminder.
    public var onOpenLesson: ((String) -> Void)? {
        didSet { deliverHeldLesson() }
    }

    /// Called when a tapped notification carried `opensStudyKey` (a review
    /// reminder). Held like a lesson until it is set.
    public var onOpenStudy: (() -> Void)? {
        didSet {
            guard holdsStudy, let onOpenStudy else { return }
            holdsStudy = false
            onOpenStudy()
        }
    }

    public nonisolated static let opensStudyKey = "mercurius.opensStudy"

    private var heldLessonId: String?
    private var holdsStudy = false

    /// Called on the main actor when a Daily Debate reminder is tapped
    /// (`DailyDebateDeepLink`). Held like a lesson until it is set.
    public var onOpenDailyDebate: (() -> Void)? {
        didSet { deliverHeldDailyDebate() }
    }

    private var heldDailyDebate = false

    /// Whether a lesson, a unit check or the Daily Debate game fills the
    /// screen. Set by Home and the shell on the main actor; read by
    /// `willPresent`, which the system may call off it, so it sits behind a
    /// lock.
    private nonisolated let lessonShowing = OSAllocatedUnfairLock(initialState: false)

    /// The student is inside a lesson, a unit check or the Daily Debate game:
    /// reminders that arrive meanwhile (today's debate reminder among them)
    /// go quietly to Notification Center instead of a banner.
    public var isInLesson: Bool {
        get { lessonShowing.withLock { $0 } }
        set { lessonShowing.withLock { $0 = newValue } }
    }

    override private init() {
        super.init()
    }

    /// How a reminder that arrives while the app is open shows: a banner
    /// with sound normally; only in the Notification Center list while a
    /// lesson is on screen.
    nonisolated static func presentationOptions(inLesson: Bool) -> UNNotificationPresentationOptions {
        inLesson ? [.list] : [.banner, .list, .sound]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(Self.presentationOptions(inLesson: lessonShowing.withLock { $0 }))
    }

    // Completion-handler form on purpose: the system expects its completion
    // on the main thread, which a nonisolated async witness doesn't guarantee.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let lessonId = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? LessonDeepLink.lessonId(fromUserInfo: response.notification.request.content.userInfo)
            : nil
        let opensStudy = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            && response.notification.request.content.userInfo[Self.opensStudyKey] as? Bool == true
        if let lessonId {
            Task { @MainActor in self.open(lessonId) }
        } else if opensStudy {
            Task { @MainActor in self.openStudy() }
        }
        let opensDailyDebate = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            && DailyDebateDeepLink.matches(userInfo: response.notification.request.content.userInfo)
        if opensDailyDebate {
            Task { @MainActor in self.openDailyDebate() }
        }
        completionHandler()
    }

    private func open(_ lessonId: String) {
        if let onOpenLesson {
            onOpenLesson(lessonId)
        } else {
            heldLessonId = lessonId
        }
    }

    private func openStudy() {
        if let onOpenStudy { onOpenStudy() } else { holdsStudy = true }
    }

    private func openDailyDebate() {
        if let onOpenDailyDebate {
            onOpenDailyDebate()
        } else {
            heldDailyDebate = true
        }
    }

    private func deliverHeldDailyDebate() {
        guard let onOpenDailyDebate, heldDailyDebate else { return }
        heldDailyDebate = false
        onOpenDailyDebate()
    }

    private func deliverHeldLesson() {
        guard let onOpenLesson, let lessonId = heldLessonId else { return }
        heldLessonId = nil
        onOpenLesson(lessonId)
    }
}
#endif
