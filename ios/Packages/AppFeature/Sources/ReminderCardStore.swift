import Foundation
import Observation
import CurriculumFeature
#if os(iOS) || os(macOS)
import UserNotifications
import EngagementFeature
#endif

/// Home's one-time offers and notes (`HomeNotice`), and whether each was
/// answered:
///
/// - the weekly-nudge card, offered once the student has engaged (a
///   finished or started lesson, or a recent chat). "Your path" marks it handled only when the student flips its
///   reminder switch there, not just for showing it (retention audit
///   finding 3);
/// - the daily streak reminder, offered once when a streak reaches 2 days;
/// - the line about a streak that ended, shown on one Home visit per lapse
///   (finding 4).
///
/// "Start over" clears all three (`reset`): the student's journey starts
/// again, and so do the offers.
@MainActor
@Observable
final class ReminderCardStore {
    static let storageKey = "home.reminderCard.handled"
    static let streakOfferKey = "home.streakReminderOffer.handled"
    static let lapseNoticeKey = "home.streakEndedNotice.shownFor"

    private(set) var isHandled: Bool
    /// The daily streak reminder offer was accepted or dismissed.
    private(set) var streakOfferHandled: Bool
    /// The lapse (named by its deadline) whose line Home has shown.
    private(set) var lapseNoticeShownFor: Date?
    /// UI tests: no offers or notes at all, so Home's CTAs stay where every
    /// test expects them. In memory only.
    var isQuiet = false

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isHandled = defaults.bool(forKey: Self.storageKey)
        self.streakOfferHandled = defaults.bool(forKey: Self.streakOfferKey)
        self.lapseNoticeShownFor = defaults.object(forKey: Self.lapseNoticeKey) as? Date
    }

    /// Accepted, dismissed, or answered in onboarding — never shown again.
    func markHandled() {
        guard !isHandled else { return }
        isHandled = true
        defaults.set(true, forKey: Self.storageKey)
    }

    /// The streak reminder offer was accepted or dismissed — never again.
    func markStreakOfferHandled() {
        guard !streakOfferHandled else { return }
        streakOfferHandled = true
        defaults.set(true, forKey: Self.streakOfferKey)
    }

    /// Home has shown the line for the streak that lapsed at `lapsedAt`.
    func markLapseNoticeShown(_ lapsedAt: Date) {
        lapseNoticeShownFor = lapsedAt
        defaults.set(lapsedAt, forKey: Self.lapseNoticeKey)
    }

    /// Whether Home has already shown the line for this lapse.
    func hasShownLapseNotice(_ lapsedAt: Date) -> Bool {
        lapseNoticeShownFor == lapsedAt
    }

    /// "Start over": every offer and note can come back.
    func reset() {
        isHandled = false
        streakOfferHandled = false
        lapseNoticeShownFor = nil
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.streakOfferKey)
        defaults.removeObject(forKey: Self.lapseNoticeKey)
    }

    /// Where iOS stands on notifications for Mercurius.
    enum Permission: Equatable {
        case notDetermined
        case denied
        /// Authorized, provisional or ephemeral.
        case allowed
    }

    /// Offered once to a student whose reminders are all off (the weekly
    /// nudges and the daily streak reminder: one who said yes to the daily
    /// one isn't asked again for more), after onboarding, once they have
    /// engaged (`hasEngaged`: a finished lesson, a lesson in progress, or a
    /// recent chat with Merc — not only a finished lesson, since a student
    /// who chats or is part way through a lesson is just as likely to come
    /// back). An authorized install is asked too, since nudges it never
    /// chose stay off. Not when iOS notifications are off — Home shouldn't
    /// ask for what iOS Settings has refused — and not before the
    /// permission is known (`nil`). And not once the followed course has
    /// no lesson left (`courseFinished`, the planner's own rule): the card
    /// promises a nudge twice a week, and the planner then sends at most
    /// one a week, about a unit check (`ReminderPlanner.checkPlan`).
    static func shows(
        weeklyEnabled: Bool,
        dailyEnabled: Bool,
        handled: Bool,
        onboardingComplete: Bool,
        hasEngaged: Bool,
        courseFinished: Bool = false,
        permission: Permission?
    ) -> Bool {
        guard !weeklyEnabled, !dailyEnabled, !handled, onboardingComplete, hasEngaged,
              !courseFinished, let permission else { return false }
        return permission != .denied
    }

    /// Whether the student has engaged enough for the weekly-nudge offer
    /// (`shows`): a lesson finished on either track, a lesson in progress
    /// (started, not finished), or a recent chat (`hasRecentChat`: Home's
    /// "Pick up your last chat").
    @MainActor
    static func hasEngaged(progress: CurriculumProgressStore, hasRecentChat: Bool) -> Bool {
        if hasRecentChat { return true }
        if progress.totalCompleted(in: .deepDive) + progress.totalCompleted(in: .basics) > 0 { return true }
        return progress.inProgress.keys.contains { progress.state(of: $0) == .inProgress }
    }

    /// The daily streak reminder, offered once: a live streak of at least
    /// 2 days, the reminder off, the offer never answered, and iOS not set
    /// against notifications.
    static func showsStreakOffer(
        streak: Int,
        dailyEnabled: Bool,
        handled: Bool,
        permission: Permission?
    ) -> Bool {
        guard streak >= 2, !dailyEnabled, !handled, let permission else { return false }
        return permission != .denied
    }

    /// The reminder offered on the lesson-complete sheet of the student's
    /// very first finished lesson (both tracks counted): the moment that
    /// went well, a day before Home would next be opened. The Deep dive is
    /// offered the daily streak reminder (Home's `.streakReminder`), Basics
    /// the weekly nudges (`.weeklyReminders`: Basics has no streak). The
    /// same once-only flags as Home's cards, so an offer answered here is
    /// never asked again there, and the other way round.
    ///
    /// Nil unless this completion is the first one ever
    /// (`isFirstCompletion` and one lesson finished in all); with any
    /// reminder already on; once that offer was answered; for UI tests
    /// (`isQuiet`); and while iOS notifications are off or not yet known.
    static func firstFinishOffer(
        totalCompletedAfter: Int,
        isFirstCompletion: Bool,
        isBasics: Bool,
        weeklyEnabled: Bool,
        dailyEnabled: Bool,
        handled: Bool,
        streakOfferHandled: Bool,
        isQuiet: Bool,
        permission: Permission?
    ) -> HomeNotice? {
        guard isFirstCompletion, totalCompletedAfter == 1, !weeklyEnabled, !dailyEnabled, !isQuiet,
              let permission, permission != .denied else { return nil }
        if isBasics { return handled ? nil : .weeklyReminders }
        return streakOfferHandled ? nil : .streakReminder
    }

    /// Records the answer to a first-finish offer in the flag Home's card
    /// for the same reminder reads.
    func markFirstFinishOfferHandled(_ offer: HomeNotice) {
        switch offer {
        case .streakReminder: markStreakOfferHandled()
        case .weeklyReminders: markHandled()
        case .streakEnded: break
        }
    }

    static func notificationPermission() async -> Permission {
        #if os(iOS) || os(macOS)
        // No center outside an app bundle (the Mac's `swift test` host).
        guard let center = NotificationScheduler.center else { return .notDetermined }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .denied
        @unknown default: return .denied
        }
        #else
        return .notDetermined
        #endif
    }
}
