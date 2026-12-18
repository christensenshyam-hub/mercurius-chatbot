import Foundation
#if os(iOS) || os(macOS)
import UserNotifications
#endif

/// Clears DELIVERED reminders whose claim is no longer true.
///
/// Re-planning (`NotificationScheduler.refresh`) replaces the PENDING
/// reminders, but a reminder that has already fired stays in Notification
/// Center and on the Lock Screen until the student swipes it away. Left
/// there, it goes on saying something that has stopped being true: a streak
/// "on the line" after the chat that saved it, "this week's first lesson is
/// ready" after the week's goal is met, a pile of last week's nudges after
/// two weeks away. Every re-plan (launch, foreground, a streak save, a
/// finished lesson) sweeps them, so the banner never outlives its claim.
///
/// Only Mercurius' own reminder identifiers are ever removed — the planned
/// daily and weekly families and the pre-plan era's repeating id — never
/// "everything delivered".
///
/// Pure (`staleIdentifiers`) plus a thin `clear(from:)` over
/// `DeliveredReminderCenter`, so both are unit-testable without a real
/// notification center.
public enum DeliveredReminderSweep {

    /// One delivered notification, as the sweep needs it.
    public struct Delivered: Equatable, Sendable {
        public let id: String
        /// When it was delivered.
        public let date: Date
        public let body: String

        public init(id: String, date: Date, body: String) {
            self.id = id
            self.date = date
            self.body = body
        }
    }

    /// What is true now, read at the re-plan. Nil (the `cancel` path, where
    /// no streak or week is read) applies only the day rule.
    public struct State: Equatable, Sendable {
        /// Today is already saved (`StreakStore.confirmedToday`).
        public let chattedToday: Bool
        /// A chat today still saves a live streak.
        public let streakSavable: Bool
        /// This week's lessons against the goal, when the composition root
        /// provides it.
        public let week: ReminderPlanner.WeekProgress?

        public init(chattedToday: Bool, streakSavable: Bool, week: ReminderPlanner.WeekProgress?) {
            self.chattedToday = chattedToday
            self.streakSavable = streakSavable
            self.week = week
        }

        /// The state from the scheduler's refresh inputs. The streak is
        /// savable while there is a live one (`streak`, confirmed on
        /// `streakDay`), today is still within its save window, and the
        /// server's cutoff (`saveDeadline`, when known) hasn't passed.
        public init(
            now: Date,
            calendar: Calendar = .current,
            streak: Int?,
            streakDay: Date?,
            saveDeadline: Date?,
            chattedToday: Bool,
            week: ReminderPlanner.WeekProgress?
        ) {
            var savable = false
            if let streak, streak > 0, let streakDay {
                savable = ReminderPlanner.dailyHorizon(now: now, streakDay: streakDay, calendar: calendar) > 0
                    && (saveDeadline.map { now < $0 } ?? true)
            }
            self.init(chattedToday: chattedToday, streakSavable: savable, week: week)
        }
    }

    /// The pre-plan era's repeating daily reminder (the scheduler also
    /// clears its pending request on every refresh).
    static let legacyDailyId = "mercurius.daily.reminder"

    /// A daily-family reminder: the rotation lines and the streak defense.
    static func isDaily(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlanner.idPrefix) || id == legacyDailyId
    }

    /// A weekly nudge (including the pre-AUD-36 repeating "….wed"/"….sun").
    static func isWeekly(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlanner.weeklyIdPrefix)
    }

    /// The opening of each weekly line that says the week has no lesson done
    /// yet ("This week's first lesson is ready", "This week's lesson is
    /// waiting"), taken from the planner's own copy so the two never drift.
    static let nothingDoneStems: [String] = ReminderPlanner.weeklySlots.map { slot in
        let line = ReminderPlanner.weeklyLine(weekday: slot.weekday, done: 0)
        return line.components(separatedBy: " — ").first ?? line
    }

    /// Whether a weekly nudge's copy says nothing is done this week.
    static func saysNothingDone(_ body: String) -> Bool {
        nothingDoneStems.contains { !$0.isEmpty && body.hasPrefix($0) }
    }

    /// The delivered Mercurius reminders that are no longer true:
    ///
    /// - any reminder delivered before today: each one speaks about its own
    ///   day ("today", "this week's", a streak's last save day);
    /// - today's daily reminder once today is saved, or once no chat can
    ///   save the streak any more (the defense line would be false, and the
    ///   daily family only exists to protect a streak);
    /// - today's weekly nudge once the week's goal is met or the course is
    ///   finished, or once a lesson is done when it says none is.
    ///
    /// Identifiers that aren't Mercurius reminders are never returned.
    public static func staleIdentifiers(
        in delivered: [Delivered],
        now: Date,
        calendar: Calendar = .current,
        state: State?
    ) -> [String] {
        let today = calendar.startOfDay(for: now)
        var stale: [String] = []
        for note in delivered {
            let daily = isDaily(note.id)
            let weekly = isWeekly(note.id)
            guard daily || weekly else { continue }

            if calendar.startOfDay(for: note.date) < today {
                stale.append(note.id)
                continue
            }
            guard let state else { continue }
            if daily, state.chattedToday || !state.streakSavable {
                stale.append(note.id)
            } else if weekly, let week = state.week,
                      week.goalMet || week.courseFinished || (week.done > 0 && saysNothingDone(note.body)) {
                stale.append(note.id)
            }
        }
        // One delivered request per identifier is the norm; dedupe anyway.
        var seen = Set<String>()
        return stale.filter { seen.insert($0).inserted }
    }

    /// Read what is delivered, remove the stale Mercurius reminders, and
    /// return their identifiers.
    @discardableResult
    static func clear(
        from center: DeliveredReminderCenter,
        now: Date,
        calendar: Calendar = .current,
        state: State?
    ) async -> [String] {
        let delivered = await center.deliveredReminders()
        let stale = staleIdentifiers(in: delivered, now: now, calendar: calendar, state: state)
        if !stale.isEmpty {
            center.removeDeliveredReminders(withIdentifiers: stale)
        }
        return stale
    }
}

/// The two notification-center calls the sweep makes, so it can run against
/// a mock in tests. `UNUserNotificationCenter` is the real one.
protocol DeliveredReminderCenter: AnyObject {
    func deliveredReminders() async -> [DeliveredReminderSweep.Delivered]
    func removeDeliveredReminders(withIdentifiers identifiers: [String])
}

#if os(iOS) || os(macOS)
extension UNUserNotificationCenter: DeliveredReminderCenter {
    func deliveredReminders() async -> [DeliveredReminderSweep.Delivered] {
        await deliveredNotifications().map {
            DeliveredReminderSweep.Delivered(id: $0.request.identifier, date: $0.date,
                                             body: $0.request.content.body)
        }
    }

    func removeDeliveredReminders(withIdentifiers identifiers: [String]) {
        removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}
#endif
