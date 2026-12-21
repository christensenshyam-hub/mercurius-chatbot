import Foundation
import Observation

/// Holds the student's current learning streak for display.
///
/// The streak itself is **computed server-side** (`db.updateStreak`): it counts
/// consecutive days with at least one chat, with a one-day grace gap. The server
/// returns the authoritative value on every chat `complete` event and from
/// `GET /api/session`. This store just caches the latest value so the UI can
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

    /// The day's streak save, to celebrate once: set by `update(streak:)`
    /// when a served chat or lesson turn confirms a server day that wasn't
    /// confirmed before (the first save of the day). Never set by `seed`,
    /// never persisted — a relaunch doesn't celebrate again. The toast
    /// clears it with `clearBump(_:)`.
    public private(set) var pendingBump: StreakBump?

    /// Whether a save may be celebrated right now. The host points it at the
    /// learner's course: Basics shows no streak (BEGINNER_GUIDE §2.5), but
    /// its chat turns still move the server's streak, so a Basics learner's
    /// save is recorded without a toast. Defaults to always.
    @ObservationIgnored public var celebratesSaves: @MainActor () -> Bool = { true }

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

    /// Whether a chat right now would leave the streak where it is: today is
    /// confirmed on the local calendar OR on the server's
    /// (`serverStreakTimeZone`). What Home and the Progress hero read before
    /// saying "today's saved" — and, when false, before promising that one
    /// chat today grows the streak. Local alone isn't enough: a Pacific
    /// learner whose 10 PM chat landed on the next New York day can't grow
    /// the streak again until 9 PM the next local day, so a "one chat today
    /// makes it a 2-day streak" line all that day would be false.
    public var savedToday: Bool {
        Self.isSavedToday(stamp: lastUpdatedAt, now: Date(), local: .current)
    }

    /// `savedToday` with the clock and local calendar explicit.
    nonisolated public static func isSavedToday(stamp: Date?, now: Date, local: Calendar) -> Bool {
        isConfirmed(on: now, stamp: stamp, calendar: local)
            || isConfirmed(on: now, stamp: stamp, calendar: serverCalendar)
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

    /// Whether the cached streak has ended on the server: `now` is past
    /// `saveDeadline`, so the next chat starts over at 1. A streak in its
    /// forgiven grace day is not lapsed. Nothing to lapse at 0, and a value
    /// with no stamp (cached before stamps existed) is left as it is.
    public func isLapsed(now: Date = Date()) -> Bool {
        Self.isLapsed(current: current, stamp: lastUpdatedAt, now: now)
    }

    nonisolated public static func isLapsed(current: Int, stamp: Date?, now: Date) -> Bool {
        guard current > 0, let deadline = saveDeadline(stamp: stamp) else { return false }
        return now >= deadline
    }

    /// The streak to draw (the chip, the Progress hero, the Live Activity):
    /// `current`, or 0 once it has lapsed. The server keeps the old number
    /// in its row until the next chat resets it to 1, so the cache can't be
    /// shown as it is. `best` is untouched.
    public var displayed: Int { displayed(now: Date()) }

    public func displayed(now: Date) -> Int {
        isLapsed(now: now) ? 0 : current
    }

    /// A streak Home may say is alive: confirmed recently enough
    /// (`isCurrentFresh`) and not past the server's cutoff, which west of
    /// New York comes before the local day ends.
    public var isCurrentAlive: Bool {
        isCurrentFresh && !isLapsed()
    }

    /// The streak that just ended, for Home's one gentle line about it:
    /// its length, and the deadline it lapsed at (which names this lapse,
    /// so the line shows once per lapse). Nil while the streak is alive,
    /// in its grace day, or was a single day.
    public func endedStreak(now: Date = Date()) -> EndedStreak? {
        guard isLapsed(now: now), current >= 2, let deadline = saveDeadline else { return nil }
        return EndedStreak(days: current, lapsedAt: deadline)
    }

    /// A streak that has ended: how long it ran, and when it lapsed.
    public struct EndedStreak: Equatable, Sendable {
        public let days: Int
        public let lapsedAt: Date

        public init(days: Int, lapsedAt: Date) {
            self.days = days
            self.lapsedAt = lapsedAt
        }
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
    ///
    /// The first update of a server day (in `serverStreakTimeZone`, read as
    /// `confirmedDay` and `saveDeadline` read it) also publishes
    /// `pendingBump`, unless `celebratesSaves` says no. A later update the
    /// same day doesn't: that day is already saved.
    public func update(streak: Int) {
        update(streak: streak, now: Date())
    }

    func update(streak: Int, now: Date) {
        guard streak > 0 else { return }
        let alreadySavedToday = Self.isConfirmed(on: now, stamp: lastUpdatedAt, calendar: Self.serverCalendar)
        current = streak
        lastUpdatedAt = now
        if !alreadySavedToday, celebratesSaves() {
            pendingBump = StreakBump(days: streak)
        }
        defaults.set(current, forKey: Key.current)
        defaults.set(lastUpdatedAt, forKey: Key.updatedAt)
        if streak > best {
            best = streak
            defaults.set(best, forKey: Key.best)
        }
    }

    /// Clear the celebrated save once its toast is done. Head-guarded like
    /// `AchievementStore.clearLastEarned`: the toast is attached at several
    /// layers, and a late clear for an older save must not swallow a newer
    /// one.
    public func clearBump(_ bump: StreakBump) {
        guard pendingBump?.id == bump.id else { return }
        pendingBump = nil
    }

    /// A Gregorian calendar in `serverStreakTimeZone`: the server's days.
    nonisolated static var serverCalendar: Calendar {
        var server = Calendar(identifier: .gregorian)
        server.timeZone = serverStreakTimeZone
        return server
    }

    /// Seed the cache from the launch fetch of `GET /api/session`. The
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
        pendingBump = nil
        defaults.removeObject(forKey: Key.current)
        defaults.removeObject(forKey: Key.best)
        defaults.removeObject(forKey: Key.updatedAt)
    }
}

/// A day's streak save to celebrate (`StreakStore.pendingBump`): the
/// streak the save reached. Each save gets its own id, so a toast clearing
/// an older one can't clear a newer one.
public struct StreakBump: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let days: Int

    public init(id: UUID = UUID(), days: Int) {
        self.id = id
        self.days = days
    }
}
