import Foundation
import CurriculumFeature
import PersistenceKit

/// The one small card Home may show above Merc (under the CTAs on a short
/// screen). At most one at a time, so Home stays calm: the line about a
/// streak that just ended, else the daily streak reminder offer, else the
/// weekly-nudge offer. Each is decided by `ReminderCardStore`'s rules;
/// this picks between them and holds the words.
enum HomeNotice: Equatable {
    /// A streak of `days` ended (past the server's save deadline). One
    /// gentle line, shown on one Home visit per lapse, dismissable.
    case streakEnded(days: Int)
    /// The daily streak reminder, offered once a streak reaches 2 days.
    case streakReminder
    /// The weekly nudges, offered after the first finished lesson.
    case weeklyReminders

    static func resolve(
        quiet: Bool,
        endedStreak: StreakStore.EndedStreak?,
        showsStreakOffer: Bool,
        showsWeeklyCard: Bool
    ) -> HomeNotice? {
        guard !quiet else { return nil }
        if let endedStreak { return .streakEnded(days: endedStreak.days) }
        if showsStreakOffer { return .streakReminder }
        if showsWeeklyCard { return .weeklyReminders }
        return nil
    }

    /// The ended streak Home shows a line about on this visit: one the
    /// server has ended (not one in its grace day: `endedStreak` is nil
    /// then), on the Deep dive (Basics has no streak), whose line no
    /// earlier visit showed. The caller records it as shown.
    @MainActor
    static func lapseForVisit(
        ended: StreakStore.EndedStreak?,
        track: CurriculumTrack,
        store: ReminderCardStore
    ) -> StreakStore.EndedStreak? {
        guard let ended, track == .deepDive, !store.isQuiet,
              !store.hasShownLapseNotice(ended.lapsedAt) else { return nil }
        return ended
    }

    // MARK: - Copy

    var title: String {
        switch self {
        case .streakEnded(let days):
            return "Your \(days)-day streak ended. Start a new one today?"
        case .streakReminder:
            return "Want Merc to help you keep your streak going?"
        case .weeklyReminders:
            return "Want Merc to remind you twice a week?"
        }
    }

    var detail: String? {
        switch self {
        case .streakEnded:
            return nil
        case .streakReminder:
            return "One reminder a day, only while you have a streak. You can change the time in Progress."
        case .weeklyReminders:
            return "Wednesday at 7 PM and Sunday at 6 PM. You can change this in Progress."
        }
    }

    /// The accept button's words; nil for the ended-streak line, which only
    /// closes (Home's own buttons are the way to start again).
    var acceptTitle: String? {
        switch self {
        case .streakEnded: return nil
        case .streakReminder, .weeklyReminders: return "Remind me"
        }
    }

    static let notNowTitle = "Not now"
    static let dismissLabel = "Dismiss"

    var symbol: String {
        switch self {
        case .streakEnded: return "flame"
        case .streakReminder, .weeklyReminders: return "bell.badge"
        }
    }

    /// Stable identifiers for UI tests: the weekly card keeps its old ones.
    var identifier: String {
        switch self {
        case .streakEnded: return "home.streakEnded"
        case .streakReminder: return "home.streakReminderCard"
        case .weeklyReminders: return "home.reminderCard"
        }
    }
}
