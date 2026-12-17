import Foundation
import CurriculumFeature
import PersistenceKit

/// The one small card Home may show above Merc (under the CTAs on a short
/// screen). At most one at a time, so Home stays calm: the line about a
/// streak that just ended, else the daily streak reminder offer, else the
/// weekly-nudge offer. And one ask per visit: once a card is answered or
/// dismissed, the next waits for another visit. Each is decided by
/// `ReminderCardStore`'s rules; this picks between them and holds the words.
enum HomeNotice: Equatable {
    /// A streak of `days` ended (past the server's save deadline). One
    /// gentle line, shown on one Home visit per lapse, dismissable.
    case streakEnded(days: Int)
    /// The daily streak reminder, offered once a streak reaches 2 days.
    case streakReminder
    /// The weekly nudges, offered after the first finished lesson.
    case weeklyReminders

    /// - Parameter answeredThisVisit: a card was already answered or
    ///   dismissed on this Home visit. Then none follows it: one ask per
    ///   visit, so saying yes (or no) to one never brings up the next.
    static func resolve(
        quiet: Bool,
        answeredThisVisit: Bool,
        endedStreak: StreakStore.EndedStreak?,
        showsStreakOffer: Bool,
        showsWeeklyCard: Bool
    ) -> HomeNotice? {
        guard !quiet, !answeredThisVisit else { return nil }
        if let endedStreak { return .streakEnded(days: endedStreak.days) }
        if showsStreakOffer { return .streakReminder }
        if showsWeeklyCard { return .weeklyReminders }
        return nil
    }

    /// How long after a streak ends Home still mentions it. Later, the chip's
    /// 0 and "Best" say enough: a line about a streak that ended weeks ago
    /// (say, on the first visit after an update) isn't news.
    static let lapseLineWindow: TimeInterval = 7 * 86_400

    /// The ended streak Home shows a line about on this visit. Decided again
    /// whenever the streak may have changed (a launch or foreground seed, a
    /// chat), so:
    ///
    /// - a line already showing (`showing`) stays while the streak is still
    ///   that ended one, and goes if a newer seed or a chat finds it alive;
    /// - otherwise a line shows only once a server seed since the app came
    ///   to the foreground has confirmed the cache (`seedConfirmed`): a turn
    ///   that failed mid-stream still moved the server's streak on, which the
    ///   cache doesn't know until it is seeded again;
    /// - for a streak the server has ended (not one in its grace day:
    ///   `ended` is nil then), within `lapseLineWindow` of the end, on the
    ///   Deep dive (Basics has no streak), on a visit where no card was
    ///   answered yet, and whose line no earlier visit showed.
    ///
    /// The caller records a newly decided line as shown.
    @MainActor
    static func lapseForVisit(
        showing: StreakStore.EndedStreak?,
        ended: StreakStore.EndedStreak?,
        seedConfirmed: Bool,
        answeredThisVisit: Bool,
        track: CurriculumTrack,
        store: ReminderCardStore,
        now: Date = Date()
    ) -> StreakStore.EndedStreak? {
        if let showing { return ended == showing ? showing : nil }
        guard seedConfirmed, !answeredThisVisit, let ended, track == .deepDive, !store.isQuiet,
              now.timeIntervalSince(ended.lapsedAt) < lapseLineWindow,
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
