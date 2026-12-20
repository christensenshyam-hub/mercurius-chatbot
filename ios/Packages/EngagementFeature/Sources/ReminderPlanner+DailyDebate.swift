import Foundation

/// The Daily Debate reminder family (`mercurius.debate.<day>`): one plain
/// reminder a day at the student's own time, only while today's debate is
/// still open. Planned like the daily family, as dated one-offs re-planned on
/// every launch, foreground and debate update, so a day already played (or a
/// day the game is resting) never gets one, and a student who stops opening
/// the app hears nothing after `debateHorizonDays`.
///
/// The plan lives on the device: switching the game off on the server (or a
/// resting day) only reaches a device the next time its app opens and hears
/// `/today`. Until then the reminders it already holds still fire, which is
/// why the horizon is short.
///
/// Its own prefix and its own pass in the scheduler: clearing or planning it
/// never touches the streak or weekly families, and theirs never touch it.
extension ReminderPlanner {

    /// Identifier prefix for the Daily Debate reminders. Disjoint from
    /// `idPrefix` and `weeklyIdPrefix`.
    public static let debateIdPrefix = "mercurius.debate."

    /// How many days, starting today, one plan covers. Short on purpose: it
    /// bounds how long reminders keep firing on a device that hasn't opened
    /// the app since the game was switched off.
    public static let debateHorizonDays = 3

    /// One re-plan's instruction for the Daily Debate family.
    public enum DebateUpdate: Equatable, Sendable {
        /// The game's state isn't known yet this launch (not loaded): leave
        /// pending and delivered reminders exactly as they are.
        case unchanged
        /// Clear and plan from these settings (nil: none, delivered ones
        /// removed).
        case plan(DebateSettings?)
    }

    /// The Daily Debate reminder's inputs. The composition root builds them
    /// only while the reminder is on AND the feature is on (nil otherwise:
    /// nothing planned).
    public struct DebateSettings: Equatable, Sendable {
        public let hour: Int
        public let minute: Int
        /// Nothing left to play today (today's debate is done, or the game is
        /// resting): today's slot is dropped. Later days still get theirs.
        public let skipToday: Bool

        public init(hour: Int, minute: Int, skipToday: Bool) {
            self.hour = min(max(hour, 0), 23)
            self.minute = min(max(minute, 0), 59)
            self.skipToday = skipToday
        }
    }

    /// Plain and kind: an invitation, never a streak warning or a guilt line.
    /// Rotated by day of the year.
    static let debateLines: [(body: String, pose: Pose)] = [
        ("Today's Daily Debate is up. Come make your case when you have a few minutes.", .thinking),
        ("A new debate topic is waiting. Merc is ready to argue the other side.", .wave),
        ("Today's debate is ready whenever you are. Five short rounds.", .happy),
        ("New day, new topic. Come see what Merc has to say.", .thinking),
        ("Got a few minutes? Today's Daily Debate is open.", .wave),
    ]

    /// The Daily Debate reminders from `now` on: one per day at the chosen
    /// time for `horizonDays` days. Today's is dropped when its time has
    /// passed or `skipToday` is set. Nil settings → none.
    public static func debatePlan(
        now: Date,
        calendar: Calendar = .current,
        settings: DebateSettings?,
        horizonDays: Int = debateHorizonDays
    ) -> [PlannedReminder] {
        guard let settings else { return [] }
        return (0..<max(horizonDays, 0)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let fire = calendar.date(bySettingHour: settings.hour, minute: settings.minute,
                                           second: 0, of: day)
            else { return nil }
            if offset == 0, fire <= now || settings.skipToday { return nil }
            var comps = calendar.dateComponents([.year, .month, .day], from: fire)
            comps.hour = settings.hour
            comps.minute = settings.minute
            let dayOfYear = calendar.ordinality(of: .day, in: .year, for: fire) ?? 0
            let line = debateLines[dayOfYear % debateLines.count]
            return PlannedReminder(id: debateIdPrefix + dayKey(comps), fireDate: comps,
                                   body: line.body, pose: line.pose)
        }
    }

    /// Delivered Daily Debate reminders that no longer say anything true:
    /// every earlier day's, and today's too once there is nothing left to
    /// play today (or the reminder or the feature is off). They come out of
    /// Notification Center, so a tap never lands on yesterday's invitation.
    public static func staleDeliveredDebateIds(
        _ delivered: [String],
        now: Date,
        calendar: Calendar = .current,
        settings: DebateSettings?
    ) -> [String] {
        let comps = calendar.dateComponents([.year, .month, .day], from: now)
        let todayId = debateIdPrefix + dayKey(comps)
        let keepsToday = settings.map { !$0.skipToday } ?? false
        return delivered.filter { id in
            id.hasPrefix(debateIdPrefix) && !(keepsToday && id == todayId)
        }
    }
}
