import Testing
import Foundation
@testable import PersistenceKit

private func freshDefaults(_ tag: String) -> UserDefaults {
    UserDefaults(suiteName: "test-\(tag)-\(UUID().uuidString)")!
}

@MainActor
@Suite("StreakStore")
struct StreakStoreTests {
    @Test("update sets current and tracks best across a reset")
    func updateBest() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        #expect(store.current == 0)
        store.update(streak: 3)
        #expect(store.current == 3)
        #expect(store.best == 3)
        // Server reset the streak (e.g. a missed day) — current drops, best holds.
        store.update(streak: 1)
        #expect(store.current == 1)
        #expect(store.best == 3)
    }

    @Test("ignores non-positive streaks")
    func ignoresZero() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.update(streak: 0)
        #expect(store.current == 0)
    }

    @Test("persists across instances")
    func persists() {
        let d = freshDefaults("streak")
        StreakStore(defaults: d).update(streak: 5)
        #expect(StreakStore(defaults: d).current == 5)
    }

    @Test("seed anchors freshness to the server's last_session_date, not the fetch time")
    func seedUsesServerRecency() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        // A lapsed user's session row still carries the old streak — seeding
        // must not re-stamp it as freshly confirmed.
        store.seed(streak: 5, lastSessionDate: "2020-01-01")
        #expect(store.current == 5)
        #expect(store.best == 5)
        #expect(!store.isCurrentFresh)
    }

    @Test("seed with a recent last_session_date is fresh")
    func seedRecentIsFresh() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        // Today in the server's format (yyyy-MM-dd, UTC) — ISO8601's default
        // time zone is GMT, matching the server's date stamping.
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        store.seed(streak: 2, lastSessionDate: today)
        #expect(store.isCurrentFresh)
    }

    @Test("seed with a missing or unparseable date never freshens the cache")
    func seedBadDateStaysStale() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 4, lastSessionDate: "not-a-date")
        #expect(store.current == 4)
        #expect(!store.isCurrentFresh)
        store.seed(streak: 4, lastSessionDate: nil)
        #expect(!store.isCurrentFresh)
    }

    @Test("seed never regresses a fresher on-device confirmation")
    func seedKeepsNewerStamp() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.update(streak: 5)   // chat-confirmed just now
        // The row's midnight-UTC date is older than the live confirmation —
        // seeding must not un-freshen it.
        store.seed(streak: 5, lastSessionDate: "2020-01-01")
        #expect(store.isCurrentFresh)
    }

    @Test("A chat two local days ago is still fresh: today is the last day a chat saves it")
    func freshOnLastSaveDay() {
        // B04/B09: the server keeps the streak through one missed day, so a
        // chat confirmed on Monday is alive all of Wednesday — more than 48h
        // after the chat for most of the day.
        let d = freshDefaults("streak")
        let cal = Calendar.current
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: cal.startOfDay(for: Date()))!
        d.set(5, forKey: "engagement.streak.current")
        d.set(twoDaysAgo, forKey: "engagement.streak.updatedAt")
        let store = StreakStore(defaults: d)
        #expect(store.isCurrentFresh)

        let threeDaysAgo = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: Date()))!
        let lapsed = freshDefaults("streak")
        lapsed.set(5, forKey: "engagement.streak.current")
        // Late on day D-3 by the calendar, not by elapsed seconds: a 23-hour
        // DST day would put "start + 23 h" on D-2.
        lapsed.set(cal.date(bySettingHour: 22, minute: 0, second: 0, of: threeDaysAgo)!, forKey: "engagement.streak.updatedAt")
        #expect(!StreakStore(defaults: lapsed).isCurrentFresh)
    }

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    @Test("A chat stamp stays fresh all of its last save day, past 48h, and not a minute after")
    func updateStampFreshThroughLastSaveDay() {
        let chicago = calendar("America/Chicago")
        let mon7am = chicago.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 7))!
        let wed8am = chicago.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 8))!   // 49h later
        let wed2359 = chicago.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 23, minute: 59))!
        let thu0001 = chicago.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 0, minute: 1))!
        #expect(StreakStore.isFresh(current: 5, stamp: mon7am, now: wed8am, calendar: chicago))
        #expect(StreakStore.isFresh(current: 5, stamp: mon7am, now: wed2359, calendar: chicago))
        #expect(!StreakStore.isFresh(current: 5, stamp: mon7am, now: thu0001, calendar: chicago))
        #expect(!StreakStore.isFresh(current: 0, stamp: mon7am, now: wed8am, calendar: chicago))
        #expect(!StreakStore.isFresh(current: 5, stamp: nil, now: wed8am, calendar: chicago))
    }

    @Test("A seeded UTC-midnight stamp west of UTC stays fresh through its server day + 2")
    func seedStampFreshWestOfUTC() throws {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 5, lastSessionDate: "2026-12-14")
        let stamp = try #require(store.lastUpdatedAt)          // Sun 18:00 in Chicago
        let chicago = calendar("America/Chicago")
        let tue1900 = chicago.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 19))!
        let wed2300 = chicago.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 23))!
        let thu0001 = chicago.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 0, minute: 1))!
        #expect(StreakStore.isFresh(current: 5, stamp: stamp, now: tue1900, calendar: chicago))
        #expect(StreakStore.isFresh(current: 5, stamp: stamp, now: wed2300, calendar: chicago))
        #expect(!StreakStore.isFresh(current: 5, stamp: stamp, now: thu0001, calendar: chicago))
    }

    @Test("A seed's UTC-midnight stamp is the server's day, even west of UTC")
    func seedStampIsItsUTCDay() throws {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 3, lastSessionDate: "2026-09-21")
        let stamp = try #require(store.lastUpdatedAt)
        // Read locally in New York this is 20:00 on the 20th.
        let newYork = calendar("America/New_York")
        let day = StreakStore.confirmedDay(for: stamp, calendar: newYork)
        #expect(newYork.dateComponents([.year, .month, .day, .hour], from: day)
                == DateComponents(year: 2026, month: 9, day: 21, hour: 0))
        let tokyo = calendar("Asia/Tokyo")
        #expect(tokyo.dateComponents([.day], from: StreakStore.confirmedDay(for: stamp, calendar: tokyo)).day == 21)
    }

    @Test("A seed stamp reads as the same day in Buddhist and Japanese device calendars",
          arguments: [(Calendar.Identifier.buddhist, "Asia/Bangkok"), (.japanese, "Asia/Tokyo")])
    func seedStampInNonGregorianCalendars(identifier: Calendar.Identifier, zone: String) throws {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 3, lastSessionDate: "2026-09-21")
        let stamp = try #require(store.lastUpdatedAt)
        var deviceCalendar = Calendar(identifier: identifier)
        deviceCalendar.timeZone = TimeZone(identifier: zone)!
        let expected = calendar(zone).date(from: DateComponents(year: 2026, month: 9, day: 21))!
        #expect(StreakStore.confirmedDay(for: stamp, calendar: deviceCalendar) == expected)
        #expect(StreakStore.confirmedDay(for: stamp, calendar: calendar(zone)) == expected)
    }

    @Test("A seed for today counts as confirmed today, even west of UTC")
    func seedTodayIsConfirmedToday() throws {
        let chicago = calendar("America/Chicago")
        let now = chicago.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 10))!
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 3, lastSessionDate: "2026-09-24")
        let stamp = try #require(store.lastUpdatedAt)
        // The raw stamp is 19:00 on the 23rd in Chicago…
        #expect(!chicago.isDate(stamp, inSameDayAs: now))
        // …but it confirms the 24th, the day the server counted.
        #expect(StreakStore.isConfirmed(on: now, stamp: stamp, calendar: chicago))
        #expect(!StreakStore.isConfirmed(on: now.addingTimeInterval(86_400), stamp: stamp, calendar: chicago))
        #expect(!StreakStore.isConfirmed(on: now, stamp: nil, calendar: chicago))

        // The store's own reading, with today's date in the host's zone.
        var hostGregorian = Calendar(identifier: .gregorian)
        hostGregorian.timeZone = .current
        let host = hostGregorian.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", host.year!, host.month!, host.day!)
        let seeded = StreakStore(defaults: freshDefaults("streak"))
        seeded.seed(streak: 2, lastSessionDate: today)
        #expect(seeded.confirmedToday)
    }

    @Test("An in-app confirmation is the local day of the chat")
    func updateStampIsItsLocalDay() {
        let newYork = calendar("America/New_York")
        // 21:30 on Monday the 21st in New York is already the 22nd in UTC.
        let lateChat = newYork.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 21, minute: 30))!
        let day = StreakStore.confirmedDay(for: lateChat, calendar: newYork)
        #expect(newYork.dateComponents([.month, .day, .hour], from: day)
                == DateComponents(month: 9, day: 21, hour: 0))
    }

    @Test("No confirmation, no confirmed day")
    func noConfirmedDay() {
        #expect(StreakStore(defaults: freshDefaults("streak")).lastConfirmedDay == nil)
    }

    @Test("The save deadline is the end of the server's last save day, in New York time")
    func saveDeadlineInServerZone() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let endOfWed = newYork.date(from: DateComponents(year: 2026, month: 7, day: 9))!
        // A chat moment: 12:00 Pacific Monday is Monday in New York too.
        let monNoonPT = newYork.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 15))!
        #expect(StreakStore.saveDeadline(stamp: monNoonPT) == endOfWed)
        // 22:30 Pacific Monday is already Tuesday on the server.
        let monLatePT = newYork.date(from: DateComponents(year: 2026, month: 7, day: 7, hour: 1, minute: 30))!
        #expect(StreakStore.saveDeadline(stamp: monLatePT)
                == newYork.date(from: DateComponents(year: 2026, month: 7, day: 10)))
        // A launch seed stamps UTC midnight of the server's date: that date.
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 3, lastSessionDate: "2026-07-06")
        #expect(store.saveDeadline == endOfWed)
        #expect(StreakStore.saveDeadline(stamp: nil) == nil)
    }

    private var newYork: Calendar { calendar("America/New_York") }

    @Test("A streak lapses at the server's cutoff, not in its forgiven grace day")
    func lapsesAtServerCutoff() {
        let ny = newYork
        // A chat Monday 10:00 New York: Tuesday is the missed day the server
        // forgives, Wednesday the last save day.
        let monChat = ny.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
        let tueEvening = ny.date(from: DateComponents(year: 2026, month: 7, day: 7, hour: 21))!
        let wedLate = ny.date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 23, minute: 59))!
        let thuMidnight = ny.date(from: DateComponents(year: 2026, month: 7, day: 9))!
        #expect(!StreakStore.isLapsed(current: 5, stamp: monChat, now: tueEvening))
        #expect(!StreakStore.isLapsed(current: 5, stamp: monChat, now: wedLate))
        #expect(StreakStore.isLapsed(current: 5, stamp: monChat, now: thuMidnight))
        // Nothing to lapse at 0; no stamp, no claim either way.
        #expect(!StreakStore.isLapsed(current: 0, stamp: monChat, now: thuMidnight))
        #expect(!StreakStore.isLapsed(current: 5, stamp: nil, now: thuMidnight))
        // West of New York the cutoff comes first: 21:30 Pacific on the last
        // save day is already past it.
        let la = calendar("America/Los_Angeles")
        #expect(!StreakStore.isLapsed(current: 5, stamp: monChat,
                                      now: la.date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 20, minute: 30))!))
        #expect(StreakStore.isLapsed(current: 5, stamp: monChat,
                                     now: la.date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 21, minute: 30))!))
    }

    @Test("A lapsed streak shows 0 at once, keeps its best, and agrees with the server's reset to 1")
    func lapsedDisplaysReset() {
        let ny = newYork
        let store = StreakStore(defaults: freshDefaults("streak"))
        // The launch seed of a row whose last chat was Monday 2026-07-06:
        // the server row still says 5 until the next chat.
        store.seed(streak: 5, lastSessionDate: "2026-07-06")
        let wed = ny.date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 12))!
        let fri = ny.date(from: DateComponents(year: 2026, month: 7, day: 10, hour: 12))!
        // Grace day: still alive, still 5, no "ended" line.
        #expect(store.displayed(now: wed) == 5)
        #expect(store.endedStreak(now: wed) == nil)
        // Past the cutoff: no active streak, best kept.
        #expect(store.displayed(now: fri) == 0)
        #expect(store.best == 5)
        #expect(store.endedStreak(now: fri)
                == StreakStore.EndedStreak(days: 5, lapsedAt: ny.date(from: DateComponents(year: 2026, month: 7, day: 9))!))
        // The next chat: the server starts over at 1, and so does the chip.
        store.update(streak: 1)
        #expect(store.displayed == 1)
        #expect(!store.isLapsed())
        #expect(store.endedStreak() == nil)
        #expect(store.best == 5)
        #expect(store.isCurrentAlive)
    }

    @Test("A one-day streak ending gets no line; a stale row is not alive")
    func oneDayEndsQuietly() {
        let store = StreakStore(defaults: freshDefaults("streak"))
        store.seed(streak: 1, lastSessionDate: "2020-01-01")
        #expect(store.isLapsed())
        #expect(store.displayed == 0)
        #expect(store.endedStreak() == nil)
        #expect(!store.isCurrentAlive)
    }
}

/// The day's streak save (`pendingBump`): the first served turn of a server
/// day publishes it, nothing else does.
@MainActor
@Suite("StreakStore day save")
struct StreakBumpTests {
    private var newYork: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func ny(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        newYork.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test("The first update of a new day publishes the save; a second one that day doesn't")
    func firstUpdateOfTheDay() throws {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.update(streak: 1, now: ny(15, 18))
        let first = try #require(store.pendingBump)
        #expect(first.days == 1)
        store.clearBump(first)
        #expect(store.pendingBump == nil)

        // Yesterday's stamp, today's first turn: Day 2 is saved.
        store.update(streak: 2, now: ny(16, 9))
        let bump = try #require(store.pendingBump)
        #expect(bump.days == 2)
        store.clearBump(bump)

        // The same day again: already saved, nothing to celebrate.
        store.update(streak: 2, now: ny(16, 21))
        #expect(store.pendingBump == nil)
    }

    @Test("A second update the same day leaves an uncleared save as it was")
    func sameDayKeepsTheSave() throws {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.update(streak: 1, now: ny(15, 18))
        let bump = try #require(store.pendingBump)
        store.update(streak: 1, now: ny(15, 18, 5))
        #expect(store.pendingBump == bump)
    }

    @Test("Days are the server's: 11 PM Pacific is already tomorrow in New York")
    func serverDays() throws {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.update(streak: 3, now: ny(16, 10))
        store.clearBump(try #require(store.pendingBump))
        // 23:30 New York on the 16th: still the 16th, no new save.
        store.update(streak: 3, now: ny(16, 23, 30))
        #expect(store.pendingBump == nil)
        // 00:30 New York on the 17th (21:30 the 16th in Los Angeles): a new day.
        store.update(streak: 4, now: ny(17, 0, 30))
        #expect(store.pendingBump?.days == 4)
    }

    @Test("A seed never publishes a save, and a seeded today stops the next update's")
    func seedNeverBumps() {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.seed(streak: 5, lastSessionDate: "2026-12-15")
        #expect(store.pendingBump == nil)
        store.seed(streak: 6, lastSessionDate: "2026-12-16")
        #expect(store.pendingBump == nil)
        // The server already counted the 16th (another device, say): a turn
        // on this device the same day isn't a new save.
        store.update(streak: 6, now: ny(16, 15))
        #expect(store.pendingBump == nil)
        // The next day is.
        store.update(streak: 7, now: ny(17, 8))
        #expect(store.pendingBump?.days == 7)
    }

    @Test("clearBump with a stale id leaves the newer save in place")
    func staleClearIsIgnored() throws {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.update(streak: 1, now: ny(15, 18))
        let old = try #require(store.pendingBump)
        // Not cleared before the next day's save replaces it.
        store.update(streak: 2, now: ny(16, 9))
        let current = try #require(store.pendingBump)
        #expect(current.id != old.id)
        store.clearBump(old)
        #expect(store.pendingBump == current)
        store.clearBump(StreakBump(days: 2))
        #expect(store.pendingBump == current)
        store.clearBump(current)
        #expect(store.pendingBump == nil)
    }

    @Test("The host can hold a save back (Basics), and the day still counts as saved")
    func celebrationGate() {
        let store = StreakStore(defaults: freshDefaults("bump"))
        store.celebratesSaves = { false }
        store.update(streak: 2, now: ny(16, 9))
        #expect(store.pendingBump == nil)
        #expect(store.current == 2)
        // Back on the Deep dive the same day: that day was already saved.
        store.celebratesSaves = { true }
        store.update(streak: 2, now: ny(16, 12))
        #expect(store.pendingBump == nil)
    }

    @Test("The save isn't persisted, and Start Over clears it")
    func notPersisted() {
        let d = freshDefaults("bump")
        let store = StreakStore(defaults: d)
        store.update(streak: 1, now: ny(15, 18))
        #expect(store.pendingBump != nil)
        #expect(StreakStore(defaults: d).pendingBump == nil)
        store.reset()
        #expect(store.pendingBump == nil)
    }

    @Test("Saved today: the local day or the server's, so Home never promises a chat that can't grow the streak")
    func savedTodayReadsBothDays() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // 10 PM Pacific on the 15th is 1 AM New York on the 16th.
        let lateChat = ny(16, 1)
        // 8 AM Pacific on the 16th: a new local day, but still the server's
        // 16th — a chat now wouldn't grow the streak, so today reads saved.
        #expect(!StreakStore.isConfirmed(on: ny(16, 11), stamp: lateChat, calendar: pacific))
        #expect(StreakStore.isSavedToday(stamp: lateChat, now: ny(16, 11), local: pacific))
        // 9:30 PM Pacific on the 16th is the server's 17th: open again.
        #expect(!StreakStore.isSavedToday(stamp: lateChat, now: ny(17, 0, 30), local: pacific))
        // Saved on the local day alone also counts (8 PM Pacific, then 10 PM).
        #expect(StreakStore.isSavedToday(stamp: ny(15, 23), now: ny(16, 1), local: pacific))
        // Yesterday on both: not saved.
        #expect(!StreakStore.isSavedToday(stamp: ny(15, 9), now: ny(16, 15), local: pacific))
        #expect(!StreakStore.isSavedToday(stamp: nil, now: ny(16, 15), local: pacific))
    }
}

@MainActor
@Suite("AchievementStore")
struct AchievementStoreTests {
    @Test("award is idempotent; first earn returns true")
    func awardOnce() {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        #expect(store.award(AchievementCatalog.firstConversation) == true)
        #expect(store.award(AchievementCatalog.firstConversation) == false)
        #expect(store.has(AchievementCatalog.firstConversation))
        #expect(store.earnedCount == 1)
    }

    @Test("unknown id is rejected")
    func unknownId() {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        #expect(store.award("not_a_real_badge") == false)
    }

    @Test("lastEarned is set on new award and clears")
    func lastEarned() throws {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        store.award(AchievementCatalog.debater)
        let earned = try #require(store.lastEarned)
        #expect(earned.id == AchievementCatalog.debater)
        store.clearLastEarned(earned)
        #expect(store.lastEarned == nil)
    }

    @Test("burst awards queue their toasts FIFO instead of clobbering the first")
    func burstAwardsQueue() throws {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        // e.g. streak 3 + streak 7 newly awarded in one loop after a reinstall.
        store.award(AchievementCatalog.streak3)
        store.award(AchievementCatalog.streak7)
        let first = try #require(store.lastEarned)
        #expect(first.id == AchievementCatalog.streak3)
        store.clearLastEarned(first)
        #expect(store.lastEarned?.id == AchievementCatalog.streak7)
    }

    @Test("a duplicate clear (second presenter layer) can't swallow the next queued toast")
    func duplicateClearIsHeadGuarded() throws {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        store.award(AchievementCatalog.streak3)
        store.award(AchievementCatalog.streak7)
        let first = try #require(store.lastEarned)
        store.clearLastEarned(first)
        store.clearLastEarned(first)   // stale clear from another attached presenter
        #expect(store.lastEarned?.id == AchievementCatalog.streak7)
    }

    @Test("reset clears earned badges and any pending toasts")
    func resetClearsQueue() {
        let store = AchievementStore(defaults: freshDefaults("ach"))
        store.award(AchievementCatalog.debater)
        store.reset()
        #expect(store.earnedCount == 0)
        #expect(store.lastEarned == nil)
    }

    @Test("streak milestones are cumulative")
    func milestones() {
        #expect(AchievementCatalog.streakMilestones(for: 2).isEmpty)
        #expect(AchievementCatalog.streakMilestones(for: 3) == [AchievementCatalog.streak3])
        #expect(AchievementCatalog.streakMilestones(for: 14).count == 3)
    }

    @Test("every catalog id resolves to metadata")
    func catalogIntegrity() {
        for achievement in AchievementCatalog.all {
            #expect(AchievementCatalog.achievement(id: achievement.id) != nil)
        }
        #expect(Set(AchievementCatalog.all.map(\.id)).count == AchievementCatalog.all.count)
    }

    @Test("the retired report-card badge is gone from the catalog")
    func reportCardRetired() {
        #expect(AchievementCatalog.achievement(id: "report_card") == nil)
        #expect(!AchievementCatalog.all.contains { $0.title == "Self-Aware" })
    }

    @Test("earned ids no longer in the catalog are dropped on load")
    func orphanIdsFiltered() {
        let d = freshDefaults("ach")
        d.set(["report_card", AchievementCatalog.debater, "not_a_real_badge"],
              forKey: "engagement.achievements.earned")
        let store = AchievementStore(defaults: d)
        #expect(store.earned == [AchievementCatalog.debater])
        #expect(store.earnedCount == 1)
        #expect(!store.has("report_card"))
        #expect(store.earnedCount <= AchievementCatalog.all.count)
    }
}

@MainActor
@Suite("ReminderStore")
struct ReminderStoreTests {
    @Test("defaults: every reminder off, daily time 6:00 PM")
    func defaults() {
        let store = ReminderStore(defaults: freshDefaults("rem"))
        #expect(store.enabled == false)
        #expect(store.weeklyEnabled == false)
        #expect(store.hour == 18)
        #expect(store.minute == 0)
    }

    @Test("An upgraded install (no weekly key) reads weekly off, whatever its daily choice")
    func upgradeReadsWeeklyOff() {
        for daily in [true, false] {
            let d = freshDefaults("rem")
            d.set(daily, forKey: "engagement.reminder.enabled")
            let store = ReminderStore(defaults: d)
            #expect(store.enabled == daily)
            #expect(store.weeklyEnabled == false)
            // Nothing is written until the student chooses.
            #expect(d.object(forKey: "engagement.reminder.weeklyEnabled") == nil)
        }
    }

    @Test("persists changes across instances")
    func persists() {
        let d = freshDefaults("rem")
        let store = ReminderStore(defaults: d)
        store.enabled = true
        store.weeklyEnabled = false
        store.hour = 9
        store.minute = 30
        let reloaded = ReminderStore(defaults: d)
        #expect(reloaded.enabled == true)
        #expect(reloaded.weeklyEnabled == false)
        #expect(reloaded.hour == 9)
        #expect(reloaded.minute == 30)
    }

    @Test("weekly nudges read the stored key; an explicit off survives")
    func weeklyKey() {
        let d = freshDefaults("rem")
        d.set(false, forKey: "engagement.reminder.weeklyEnabled")
        #expect(ReminderStore(defaults: d).weeklyEnabled == false)
        let store = ReminderStore(defaults: d)
        store.weeklyEnabled = true
        #expect(ReminderStore(defaults: d).weeklyEnabled == true)
    }
}

@MainActor
@Suite("LastActivityStore")
struct LastActivityStoreTests {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    @Test("a fresh store has no activity and is never within any window")
    func empty() {
        let store = LastActivityStore(defaults: freshDefaults("act"))
        #expect(store.lastActivityAt == nil)
        #expect(store.lastTab == nil)
        #expect(!store.isWithin(30 * 60, now: t0))
    }

    @Test("touch stamps the time; isWithin is a half-open window")
    func touchAndWindow() {
        let store = LastActivityStore(defaults: freshDefaults("act"))
        store.touch(now: t0)
        #expect(store.lastActivityAt == t0)
        #expect(store.isWithin(30 * 60, now: t0))
        #expect(store.isWithin(30 * 60, now: t0.addingTimeInterval(29 * 60)))
        #expect(!store.isWithin(30 * 60, now: t0.addingTimeInterval(30 * 60)))
        #expect(!store.isWithin(30 * 60, now: t0.addingTimeInterval(2 * 60 * 60)))
    }

    @Test("a stamp in the future (clock moved back) is not recent")
    func futureStampIsNotRecent() {
        let store = LastActivityStore(defaults: freshDefaults("act"))
        store.touch(now: t0)
        #expect(!store.isWithin(30 * 60, now: t0.addingTimeInterval(-60)))
    }

    @Test("stamp and last tab persist across instances; nil clears the tab")
    func persists() {
        let d = freshDefaults("act")
        let store = LastActivityStore(defaults: d)
        store.touch(now: t0)
        store.lastTab = "curriculum"
        let reloaded = LastActivityStore(defaults: d)
        #expect(reloaded.lastActivityAt == t0)
        #expect(reloaded.lastTab == "curriculum")
        reloaded.lastTab = nil
        #expect(LastActivityStore(defaults: d).lastTab == nil)
    }

    @Test("a later touch moves the stamp")
    func retouch() {
        let store = LastActivityStore(defaults: freshDefaults("act"))
        store.touch(now: t0)
        store.touch(now: t0.addingTimeInterval(3600))
        #expect(store.lastActivityAt == t0.addingTimeInterval(3600))
        #expect(store.isWithin(60, now: t0.addingTimeInterval(3630)))
    }
}

@MainActor
@Suite("ReviewPromptStore")
struct ReviewPromptStoreTests {
    private let firstLaunch = UUID()
    private let laterLaunch = UUID()

    /// A store on a later launch than the one that first opened the app.
    private func returningStore(
        _ d: UserDefaults, version: String? = "2.3.3", reminderAsked: Bool = false
    ) -> ReviewPromptStore {
        _ = ReviewPromptStore(defaults: d, appVersion: version, launchId: firstLaunch,
                              reminderAskedThisLaunch: { false })
        return ReviewPromptStore(defaults: d, appVersion: version, launchId: laterLaunch,
                                 reminderAskedThisLaunch: { reminderAsked })
    }

    @Test("the 3rd finished lesson is the first to earn an ask, and every later one does until it's used")
    func earnsFromTheThirdLesson() {
        let store = returningStore(freshDefaults("review"))
        #expect(store.completedLessons == 0)
        let earned = (1...5).map { _ in store.recordCompletion() }
        #expect(earned == [false, false, true, true, true])
        #expect(store.completedLessons == 5)
    }

    @Test("an ask is claimed once per app version")
    func oncePerVersion() {
        let d = freshDefaults("review")
        let store = returningStore(d)
        for _ in 1...3 { store.recordCompletion() }
        #expect(store.claimAsk(inLesson: false))
        #expect(store.lastAskedVersion == "2.3.3")
        #expect(!store.recordCompletion())                 // 4th: this version already asked
        #expect(!store.claimAsk(inLesson: false))
        #expect(store.decision(inLesson: false) == .skip(.alreadyAskedThisVersion))

        let next = ReviewPromptStore(defaults: d, appVersion: "2.4.0", launchId: UUID(),
                                     reminderAskedThisLaunch: { false })
        #expect(next.recordCompletion())                   // a new version may ask again
        #expect(next.claimAsk(inLesson: false))
        #expect(next.lastAskedVersion == "2.4.0")
    }

    @Test("a stale instance can't claim the ask another instance already used")
    func staleInstanceIsIdempotent() {
        let d = freshDefaults("review")
        let a = returningStore(d)
        let b = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: laterLaunch,
                                  reminderAskedThisLaunch: { false })
        for _ in 1...3 { a.recordCompletion() }
        #expect(a.claimAsk(inLesson: false))
        #expect(!b.recordCompletion())                     // count 4 — no second ask
        #expect(!b.claimAsk(inLesson: false))
        #expect(b.completedLessons == 4)
    }

    @Test("the launch that first opened the app never asks; the next launch may")
    func firstSession() {
        let d = freshDefaults("review")
        let first = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: firstLaunch,
                                      reminderAskedThisLaunch: { false })
        #expect(first.isFirstSession)
        for _ in 1...3 { first.recordCompletion() }
        #expect(first.decision(inLesson: false) == .skip(.firstSession))
        #expect(!first.claimAsk(inLesson: false))
        #expect(first.lastAskedVersion == nil)             // the budget is untouched

        let again = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: firstLaunch,
                                      reminderAskedThisLaunch: { false })
        #expect(again.isFirstSession)                      // same launch, another instance

        let later = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: laterLaunch,
                                      reminderAskedThisLaunch: { false })
        #expect(!later.isFirstSession)
        #expect(later.claimAsk(inLesson: false))
    }

    @Test("an install that already finished lessons isn't in its first session")
    func upgradedInstallIsNotNew() {
        let d = freshDefaults("review")
        d.set(2, forKey: "review.completedLessons")
        let store = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: firstLaunch,
                                      reminderAskedThisLaunch: { false })
        #expect(!store.isFirstSession)
        #expect(store.recordCompletion())                  // 3rd
        #expect(store.claimAsk(inLesson: false))
    }

    @Test("an install that was asked under the old budget isn't in its first session")
    func legacyPromptedInstallIsNotNew() {
        let d = freshDefaults("review")
        d.set([3], forKey: "review.promptedCounts")
        let store = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: firstLaunch,
                                      reminderAskedThisLaunch: { false })
        #expect(!store.isFirstSession)
    }

    @Test("no ask on a launch that asked about reminders, nor mid-lesson")
    func reminderAndLessonBlock() {
        let d = freshDefaults("review")
        let store = returningStore(d, reminderAsked: true)
        for _ in 1...3 { store.recordCompletion() }
        #expect(store.decision(inLesson: false) == .skip(.reminderAskedThisLaunch))
        #expect(!store.claimAsk(inLesson: false))

        let quiet = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: UUID(),
                                      reminderAskedThisLaunch: { false })
        #expect(!quiet.claimAsk(inLesson: true))
        #expect(quiet.lastAskedVersion == nil)
        #expect(quiet.claimAsk(inLesson: false))
    }

    @Test("without a readable version there's no ask")
    func unknownVersion() {
        let store = returningStore(freshDefaults("review"), version: nil)
        for _ in 1...3 { #expect(!store.recordCompletion()) }
        #expect(!store.claimAsk(inLesson: false))
    }

    @Test("the count survives a new instance")
    func persistsAcrossInstances() {
        let d = freshDefaults("review")
        let first = returningStore(d)
        first.recordCompletion()
        first.recordCompletion()
        let second = ReviewPromptStore(defaults: d, appVersion: "2.3.3", launchId: UUID(),
                                       reminderAskedThisLaunch: { false })
        #expect(second.completedLessons == 2)
        #expect(second.recordCompletion())
    }
}
