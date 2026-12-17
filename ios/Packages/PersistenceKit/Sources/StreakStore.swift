import Foundation
import Observation

/// Holds the student's current learning streak for display.
///
/// The streak itself is **computed server-side** (`db.updateStreak`): it counts
/// consecutive days with at least one chat, with a one-day grace gap. The server
/// returns the authoritative value on every chat `complete` event and from
/// `GET /api/session/:id`. This store just caches the latest value so the UI can
/// show it instantly (including before the first chat of a session) and tracks
/// the personal best.
///
/// `@Observable` so the header chip and Progress screen update reactively; cached
/// in `UserDefaults` (injectable for tests). Main-actor isolated to match the
/// other stores and because it's read/written from view models on the main actor.
@MainActor
@Observable
public final class StreakStore {
    /// Latest server-reported streak. `0` means "no streak yet" (fresh install,
    /// before the first chat or session fetch).
    public private(set) var current: Int
    /// Highest streak this device has ever seen.
    public private(set) var best: Int
    /// When the server last confirmed `current`. `nil` for values cached
    /// before this field existed (treated as not fresh).
    public private(set) var lastUpdatedAt: Date?

    @ObservationIgnored private let defaults: UserDefaults
    private enum Key {
        static let current = "engagement.streak.current"
        static let best = "engagement.streak.best"
        static let updatedAt = "engagement.streak.updatedAt"
    }

    /// The server keeps a streak through one missed day: a chat up to two
    /// days after the last one continues it (`diffDays <= 2` in
    /// `db.updateStreak`). Counted in days, not hours — the reminder planner
    /// reads the same constant.
    nonisolated public static let streakGraceDays = 2

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.current = defaults.integer(forKey: Key.current)
        self.best = defaults.integer(forKey: Key.best)
        self.lastUpdatedAt = defaults.object(forKey: Key.updatedAt) as? Date
    }

    /// Whether `current` was confirmed recently enough to make an active
    /// claim about it (e.g. the Home greeting's "Day N — keep your streak
    /// alive!"). A weeks-old cache can describe a streak that already
    /// lapsed — passive displays may still show the number, but copy that
    /// asserts the streak is alive should check this first.
    ///
    /// Fresh through the END of the last local day a chat can still save the
    /// streak (its confirmed day + `streakGraceDays`), so the reminders, the
    /// Live Activity's "Streak ends in" countdown and Home all see the streak
    /// alive on the day it is most at risk.
    public var isCurrentFresh: Bool {
        Self.isFresh(current: current, stamp: lastUpdatedAt, now: Date(), calendar: .current)
    }

    /// `isCurrentFresh` with the clock and calendar explicit: alive while
    /// today (in `calendar`) is no later than `confirmedDay(for: stamp)` +
    /// `streakGraceDays` — the same rule as `ReminderPlanner.dailyHorizon`.
    nonisolated public static func isFresh(current: Int, stamp: Date?, now: Date, calendar: Calendar) -> Bool {
        guard current > 0, let stamp else { return false }
        let day = confirmedDay(for: stamp, calendar: calendar)
        guard let lastSaveDay = calendar.date(byAdding: .day, value: streakGraceDays, to: day) else { return false }
        return calendar.startOfDay(for: now) <= lastSaveDay
    }

    /// Whether the streak was confirmed today (local calendar) — i.e. the user
    /// already chatted today and the day is "saved". Drives the streak-defense
    /// reminder: no point warning someone about a day they already banked.
    /// Reads the same day `lastConfirmedDay` does, so a launch seed counts on
    /// the server's day rather than the evening before it.
    public var confirmedToday: Bool {
        Self.isConfirmed(on: Date(), stamp: lastUpdatedAt, calendar: .current)
    }

    /// The start (in the local calendar) of the day the streak was last
    /// confirmed on — the day the server counts its one-day grace gap from.
    /// Nil when nothing was ever confirmed.
    public var lastConfirmedDay: Date? {
        lastUpdatedAt.map { Self.confirmedDay(for: $0, calendar: .current) }
    }

    /// The zone the server counts streak days in: `lib/productDay.js`'s
    /// default STREAK_TZ. Local days can be off from it by a few hours.
    nonisolated public static let serverStreakTimeZone = TimeZone(identifier: "America/New_York")!

    /// The moment the streak lapses on the server: the end of its last save
    /// day (the confirmed day + `streakGraceDays`), counted in
    /// `serverStreakTimeZone`. A chat after this starts over at 1. Nil when
    /// nothing was ever confirmed.
    public var saveDeadline: Date? {
        Self.saveDeadline(stamp: lastUpdatedAt)
    }

    /// `saveDeadline` for an explicit stamp. The stamp is read as
    /// `confirmedDay` reads it, in the server's zone: a chat moment falls on
    /// that zone's day, a launch seed (UTC midnight of the server's date) is
    /// that date.
    nonisolated public static func saveDeadline(stamp: Date?) -> Date? {
        guard let stamp else { return nil }
        var server = Calendar(identifier: .gregorian)
        server.timeZone = serverStreakTimeZone
        let day = confirmedDay(for: stamp, calendar: server)
        return server.date(byAdding: .day, value: streakGraceDays + 1, to: day)
    }

    /// `update` stamps the moment of the chat, read in `calendar`. `seed`
    /// stamps UTC midnight of the server's `last_session_date`, which west of
    /// UTC reads locally as the evening before — so a stamp at exactly UTC
    /// midnight is taken as that date. The date is rebuilt in a Gregorian
    /// calendar (in `calendar`'s zone): a Buddhist or Japanese device calendar
    /// would read its year in that calendar's era.
    nonisolated public static func confirmedDay(for stamp: Date, calendar: Calendar) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        guard stamp == utc.startOfDay(for: stamp),
              let day = local.date(from: utc.dateComponents([.year, .month, .day], from: stamp))
        else { return calendar.startOfDay(for: stamp) }
        return calendar.startOfDay(for: day)
    }

    /// Whether `stamp` confirms the day containing `now`, read as
    /// `confirmedDay` reads it.
    nonisolated static func isConfirmed(on now: Date, stamp: Date?, calendar: Calendar) -> Bool {
        guard let stamp else { return false }
        return calendar.isDate(confirmedDay(for: stamp, calendar: calendar), inSameDayAs: now)
    }

    /// Record the latest authoritative streak from the server. No-op for
    /// non-positive values (the server's minimum is 1).
    ///
    /// Only for values the server just recomputed (the chat `complete` event) —
    /// "now" is genuinely when the server confirmed the streak was alive. For
    /// the launch fetch of the raw session row, use `seed(streak:lastSessionDate:)`
    /// instead, which anchors freshness to the server's own recency.
    public func update(streak: Int) {
        guard streak > 0 else { return }
        current = streak
        lastUpdatedAt = Date()
        defaults.set(current, forKey: Key.current)
        defaults.set(lastUpdatedAt, forKey: Key.updatedAt)
        if streak > best {
            best = streak
            defaults.set(best, forKey: Key.best)
        }
    }

    /// Seed the cache from the launch fetch of `GET /api/session/:id`. The
    /// session row's stored streak is only recomputed when the user chats, so a
    /// lapsed user's row can carry a dead streak for weeks — stamping
    /// `lastUpdatedAt` with the fetch time would defeat `isCurrentFresh` and let
    /// the Home greeting claim a dead streak is alive. Freshness is therefore
    /// taken from the server's own `last_session_date` ("yyyy-MM-dd", the
    /// server's streak day): a month-old row seeds a month-old `lastUpdatedAt`
    /// and stays not-fresh.
    ///
    /// The stamp only ever moves FORWARD: the date parses to UTC midnight of
    /// the last chat day, so a same-day chat confirmation recorded by
    /// `update(streak:)` is more precise and must not be regressed. A missing
    /// or unparseable date seeds the value but never refreshes the stamp.
    public func seed(streak: Int, lastSessionDate: String?) {
        guard streak > 0 else { return }
        current = streak
        defaults.set(current, forKey: Key.current)
        if streak > best {
            best = streak
            defaults.set(best, forKey: Key.best)
        }
        if let confirmedAt = Self.parseSessionDate(lastSessionDate),
           confirmedAt > (lastUpdatedAt ?? .distantPast) {
            lastUpdatedAt = confirmedAt
            defaults.set(lastUpdatedAt, forKey: Key.updatedAt)
        }
    }

    /// Parse the server's `last_session_date` — a "yyyy-MM-dd" day in its
    /// STREAK_TZ, not a UTC date — as UTC midnight of that date.
    private static func parseSessionDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }

    /// Clear cached streak data. Called from "Start Over" so a session reset
    /// also clears the on-device streak display (the server record is separate).
    public func reset() {
        current = 0
        best = 0
        lastUpdatedAt = nil
        defaults.removeObject(forKey: Key.current)
        defaults.removeObject(forKey: Key.best)
        defaults.removeObject(forKey: Key.updatedAt)
    }
}
