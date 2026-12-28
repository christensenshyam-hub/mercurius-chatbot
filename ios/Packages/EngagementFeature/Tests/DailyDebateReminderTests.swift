import Testing
import Foundation
import PersistenceKit
@testable import EngagementFeature

/// The Daily Debate reminder family (`mercurius.debate.<day>`): one a day at
/// the student's time, none today once there's nothing left to play, its own
/// prefix, its copy, and the `mercurius://daily-debate` tap target.
struct DailyDebateReminderPlannerTests {

    /// Fixed clock: 2026-12-20 10:00 UTC.
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(day: Int = 20, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func plan(now: Date? = nil, hour: Int = 17, minute: Int = 0,
                      skipToday: Bool = false) -> [ReminderPlanner.PlannedReminder] {
        ReminderPlanner.debatePlan(now: now ?? at(hour: 10), calendar: calendar,
                                   settings: .init(hour: hour, minute: minute, skipToday: skipToday))
    }

    @Test("Off (no settings) plans nothing")
    func offPlansNothing() {
        #expect(ReminderPlanner.debatePlan(now: at(hour: 10), calendar: calendar, settings: nil).isEmpty)
    }

    @Test("A Daily Debate reminder is Mars's, in words and picture; every other one stays Merc's")
    @MainActor
    func marsReminds() {
        for line in ReminderPlanner.debateLines {
            #expect(!line.body.split { !$0.isLetter }.contains("Merc"), "\(line.body)")
        }
        #expect(MercNotificationArt.host(ofReminder: "mercurius.debate.2026-12-20") == .mars)
        #expect(MercNotificationArt.host(ofReminder: "mercurius.reminder.2026-12-20") == .merc)
    }

    @Test("A short horizon: a switched-off game goes quiet within days on a device that never opens the app")
    func shortHorizon() {
        #expect(ReminderPlanner.debateHorizonDays == 3)
    }

    @Test("One a day at the chosen time for the horizon, today included while it's still ahead")
    func oneADay() {
        let p = plan(hour: 16, minute: 45)
        #expect(p.count == ReminderPlanner.debateHorizonDays)
        #expect(p.map(\.fireDate.day) == [20, 21, 22])
        #expect(p.allSatisfy { $0.fireDate.hour == 16 && $0.fireDate.minute == 45 })
        #expect(p.first?.id == "mercurius.debate.2026-12-20")
        #expect(Set(p.map(\.id)).count == p.count)
    }

    @Test("Today's slot is dropped once its time has passed")
    func pastSlotDropped() {
        #expect(plan(now: at(hour: 17)).first?.fireDate.day == 21)
        #expect(plan(now: at(hour: 18)).count == ReminderPlanner.debateHorizonDays - 1)
        #expect(plan(now: at(hour: 16, minute: 59)).first?.fireDate.day == 20)
    }

    @Test("Nothing left to play today: no reminder today, later days keep theirs")
    func skipToday() {
        let p = plan(skipToday: true)
        #expect(p.map(\.fireDate.day) == [21, 22])
    }

    @Test("Crosses a month and a year end")
    func crossesYearEnd() {
        let p = plan(now: at(day: 30, hour: 10))
        #expect(p.map(\.id) == ["mercurius.debate.2026-12-30", "mercurius.debate.2026-12-31",
                                "mercurius.debate.2027-01-01"])
    }

    @Test("Its own prefix: disjoint from the streak and weekly families")
    func ownPrefix() {
        let p = plan()
        #expect(p.allSatisfy { $0.id.hasPrefix(ReminderPlanner.debateIdPrefix) })
        #expect(p.allSatisfy { !$0.id.hasPrefix(ReminderPlanner.idPrefix) })
        #expect(p.allSatisfy { !$0.id.hasPrefix(ReminderPlanner.weeklyIdPrefix) })
        // And the other families never use it.
        let weekly = ReminderPlanner.schedule(
            now: at(hour: 10), calendar: calendar, daily: nil,
            week: .init(weekStart: ReminderPlanner.weekStart(containing: at(hour: 10), calendar: calendar),
                        done: 0, goal: 2))
        #expect(!weekly.isEmpty)
        #expect(weekly.allSatisfy { !$0.id.hasPrefix(ReminderPlanner.debateIdPrefix) })
    }

    @Test("Plain, kind copy that rotates: no streak pressure, no guilt, short enough for a banner")
    func copy() {
        let bodies = Set(plan().map(\.body))
        #expect(bodies.count > 1)
        for line in ReminderPlanner.debateLines.map(\.body) {
            #expect(!line.isEmpty)
            #expect(line.count <= 90)
            let lower = line.lowercased()
            // True for a student halfway through today's debate too.
            for word in ["streak", "miss", "lose", "don't forget", "last chance", "!", "pick a side"] {
                #expect(!lower.contains(word), "\(line) contains \(word)")
            }
        }
        #expect(ReminderPlanner.debateLines.allSatisfy { $0.pose != .sleep })
    }

    @Test("Settings clamp an out-of-range time")
    func clamps() {
        let s = ReminderPlanner.DebateSettings(hour: 30, minute: -5, skipToday: false)
        #expect(s.hour == 23)
        #expect(s.minute == 0)
    }

    @Test("Delivered reminders that are no longer true leave Notification Center")
    func staleDelivered() {
        let now = at(hour: 18)
        let delivered = ["mercurius.debate.2026-12-19", "mercurius.debate.2026-12-20",
                         "mercurius.reminder.2026-12-20", "mercurius.weekly.2026-12-20"]
        let open = ReminderPlanner.DebateSettings(hour: 17, minute: 0, skipToday: false)
        let done = ReminderPlanner.DebateSettings(hour: 17, minute: 0, skipToday: true)
        // Still open today: only yesterday's goes.
        #expect(ReminderPlanner.staleDeliveredDebateIds(delivered, now: now, calendar: calendar, settings: open)
                == ["mercurius.debate.2026-12-19"])
        // Played today, or the reminder / the game is off: today's goes too.
        let both = ["mercurius.debate.2026-12-19", "mercurius.debate.2026-12-20"]
        #expect(ReminderPlanner.staleDeliveredDebateIds(delivered, now: now, calendar: calendar, settings: done)
                == both)
        #expect(ReminderPlanner.staleDeliveredDebateIds(delivered, now: now, calendar: calendar, settings: nil)
                == both)
    }
}

struct DailyDebateDeepLinkTests {
    private func matches(_ raw: String) -> Bool {
        URL(string: raw).map(DailyDebateDeepLink.matches) ?? false
    }

    @Test("The link and its variants")
    func link() {
        #expect(DailyDebateDeepLink.urlString == "mercurius://daily-debate")
        #expect(matches(DailyDebateDeepLink.urlString))
        #expect(matches("mercurius://daily-debate/"))
        #expect(matches("Mercurius://Daily-Debate"))
    }

    @Test("Other schemes, hosts and paths are not it")
    func notIt() {
        #expect(!matches("https://daily-debate"))
        #expect(!matches("mercurius://lesson/u1_l3"))
        #expect(!matches("mercurius://session"))
        #expect(!matches("mercurius://daily-debate/14"))
        #expect(!matches("mercurius://dailydebate"))
    }

    @Test("Carried in a notification's userInfo, and never read as a lesson")
    func userInfo() {
        let info: [AnyHashable: Any] = [LessonDeepLink.userInfoKey: DailyDebateDeepLink.urlString]
        #expect(DailyDebateDeepLink.matches(userInfo: info))
        #expect(LessonDeepLink.lessonId(fromUserInfo: info) == nil)
        let lesson: [AnyHashable: Any] = [LessonDeepLink.userInfoKey: LessonDeepLink.urlString(forLesson: "u1_l3")]
        #expect(!DailyDebateDeepLink.matches(userInfo: lesson))
        #expect(!DailyDebateDeepLink.matches(userInfo: [:]))
        #expect(!DailyDebateDeepLink.matches(userInfo: [LessonDeepLink.userInfoKey: 3]))
    }
}

@MainActor
struct DailyDebateReminderEnablerTests {
    private func store() -> ReminderStore {
        let suite = "test.debateReminder.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return ReminderStore(defaults: defaults)
    }

    @Test("Turning every reminder off turns the Daily Debate one off too")
    func disableAllIncludesDebate() {
        let s = store()
        s.enabled = true
        s.weeklyEnabled = true
        s.debateEnabled = true
        ReminderEnabler.disableAll(store: s, scheduler: NotificationScheduler())
        #expect(!s.enabled && !s.weeklyEnabled && !s.debateEnabled)
    }

    @Test("Without permission (the test host has no notification center) nothing is stored")
    func deniedStoresNothing() async {
        let s = store()
        let granted = await ReminderEnabler.enableDailyDebate(hour: 7, minute: 15, store: s,
                                                              scheduler: NotificationScheduler(),
                                                              streakStore: nil)
        #expect(!granted)
        #expect(!s.debateEnabled)
        #expect(s.debateHour == ReminderStore.defaultDebateHour)
        let other = await ReminderEnabler.enable(.dailyDebate, store: s, scheduler: NotificationScheduler(),
                                                 streakStore: nil)
        #expect(!other)
        #expect(!s.debateEnabled)
    }
}
