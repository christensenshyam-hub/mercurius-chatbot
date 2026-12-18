import Testing
import Foundation
@testable import EngagementFeature

/// Pins which DELIVERED reminders the re-plan clears: a fired reminder must
/// not stay in Notification Center saying something that stopped being true
/// (truth policy), and only Mercurius' own identifiers are ever touched.
/// Fixed UTC calendar and clock, so runs are deterministic anywhere.
struct DeliveredReminderSweepTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, month: Int = 7) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// Wednesday 2026-07-08, 20:00 — the last day of the app's Thursday week.
    private var now: Date { date(8, 20) }
    private var weekStart: Date { date(2, 0) }

    private func defense(on day: Int = 8, hour: Int = 18) -> DeliveredReminderSweep.Delivered {
        .init(id: "mercurius.reminder.2026-07-0\(day)", date: date(day, hour),
              body: ReminderPlanner.defenseLine(streak: 6))
    }

    private func weekly(on day: Int = 8, hour: Int = 19, done: Int = 0) -> DeliveredReminderSweep.Delivered {
        let weekday = calendar.component(.weekday, from: date(day, hour))
        return .init(id: "mercurius.weekly.2026-07-0\(day)", date: date(day, hour),
                     body: ReminderPlanner.weeklyLine(weekday: weekday, done: done))
    }

    private func state(chattedToday: Bool = false, streakSavable: Bool = true,
                       done: Int = 0, goal: Int = 2, courseFinished: Bool = false) -> DeliveredReminderSweep.State {
        .init(chattedToday: chattedToday, streakSavable: streakSavable,
              week: .init(weekStart: weekStart, done: done, goal: goal, courseFinished: courseFinished))
    }

    private func stale(_ delivered: [DeliveredReminderSweep.Delivered],
                       _ state: DeliveredReminderSweep.State?) -> [String] {
        DeliveredReminderSweep.staleIdentifiers(in: delivered, now: now, calendar: calendar, state: state)
    }

    // MARK: - The daily family

    @Test("A streak saved after the 6 PM defense line clears that line")
    func savedStreakClearsDefense() {
        #expect(stale([defense()], state(chattedToday: true)) == ["mercurius.reminder.2026-07-08"])
    }

    @Test("A defense line stays while the streak is still on the line")
    func liveDefenseStays() {
        #expect(stale([defense()], state()).isEmpty)
    }

    @Test("Once no chat can save the streak, today's defense line goes")
    func lapsedStreakClearsDefense() {
        #expect(stale([defense()], state(streakSavable: false)) == ["mercurius.reminder.2026-07-08"])
    }

    @Test("Yesterday's reminder goes the next day, whatever the state")
    func yesterdayGoes() {
        let rotation = DeliveredReminderSweep.Delivered(
            id: "mercurius.reminder.2026-07-07", date: date(7, 18),
            body: ReminderPlanner.dailyLines[0].body)
        #expect(stale([rotation], state()) == ["mercurius.reminder.2026-07-07"])
        #expect(stale([defense(on: 7)], state()) == ["mercurius.reminder.2026-07-07"])
    }

    @Test("The pre-plan era's repeating daily reminder is ours too")
    func legacyDaily() {
        let legacy = DeliveredReminderSweep.Delivered(id: "mercurius.daily.reminder", date: date(1, 18), body: "x")
        #expect(stale([legacy], state()) == ["mercurius.daily.reminder"])
    }

    // MARK: - The weekly family

    @Test("Sunday's 'first lesson is ready' is gone once the week's goal is met")
    func metGoalClearsWeekly() {
        // Delivered today (a Wednesday) — the goal met since clears it.
        #expect(stale([weekly()], state(done: 2)) == ["mercurius.weekly.2026-07-08"])
        // And Sunday's, three days on, is gone by the day rule anyway.
        #expect(stale([weekly(on: 5, hour: 18)], state(done: 0)) == ["mercurius.weekly.2026-07-05"])
    }

    @Test("A finished course clears today's weekly nudge")
    func finishedCourseClearsWeekly() {
        #expect(stale([weekly()], state(courseFinished: true)) == ["mercurius.weekly.2026-07-08"])
    }

    @Test("Every lesson done: the open check's nudge stays until that check is passed")
    func checkNudgeStaysWhileTheCheckIsOpen() {
        // #136 + #143: once every lesson is done the planner's only weekly
        // nudge is the next check's, whatever the week's lesson goal.
        let check = DeliveredReminderSweep.Delivered(
            id: "mercurius.weekly.2026-07-05", date: date(8, 19),
            body: ReminderPlanner.checkLine(unit: "4"))
        func finished(nextCheck: String?, done: Int = 0) -> DeliveredReminderSweep.State {
            .init(chattedToday: false, streakSavable: true,
                  week: .init(weekStart: weekStart, done: done, goal: 2,
                              courseFinished: true, nextCheckUnit: nextCheck))
        }
        #expect(stale([check], finished(nextCheck: "4")).isEmpty)
        #expect(stale([check], finished(nextCheck: "4", done: 2)).isEmpty)
        // Unit 4 passed: Unit 5's check is next, or no check is left.
        #expect(stale([check], finished(nextCheck: "5")) == ["mercurius.weekly.2026-07-05"])
        #expect(stale([check], finished(nextCheck: nil)) == ["mercurius.weekly.2026-07-05"])
        // A lesson nudge still goes once the course is finished.
        #expect(stale([weekly()], finished(nextCheck: "4")) == ["mercurius.weekly.2026-07-08"])
        // A lesson is left again (the student switched course): the check
        // nudge was about the other course.
        #expect(stale([check], state()) == ["mercurius.weekly.2026-07-05"])
        #expect(DeliveredReminderSweep.checkLineEnding == "'s lessons are done. Ready for the check?")
    }

    @Test("A nudge saying no lesson is done goes once one is; a true one stays")
    func nothingDoneCopy() {
        // "This week's lesson is waiting" after a lesson today: untrue.
        #expect(stale([weekly(done: 0)], state(done: 1)) == ["mercurius.weekly.2026-07-08"])
        // "One more lesson rounds out your week" with one done: still true.
        #expect(stale([weekly(done: 1)], state(done: 1)).isEmpty)
        // Nothing done, goal not met: still true.
        #expect(stale([weekly(done: 0)], state(done: 0)).isEmpty)
    }

    @Test("A nudge that names the lesson is read by its opening too")
    func namedNothingDoneCopy() {
        let named = DeliveredReminderSweep.Delivered(
            id: "mercurius.weekly.2026-07-08", date: date(8, 19),
            body: "This week's lesson is waiting: Lesson 2.3 — How models learn. Six minutes with Merc?")
        #expect(stale([named], state(done: 1)) == ["mercurius.weekly.2026-07-08"])
        #expect(stale([named], state(done: 0)).isEmpty)
    }

    @Test("A reminder naming a lesson that is no longer next goes; the current one stays")
    func namedNextUpGoesStale() {
        let current = "Lesson 2.4 — Training data"
        let finished = ReminderPlanner.NextUp(lessonId: "u2_l3", name: "Lesson 2.3 — How models learn")
        // Sunday's "One lesson down" nudge naming 2.3, with the week's goal
        // not yet met: only the named lesson makes it untrue.
        let weeklyNamed = DeliveredReminderSweep.Delivered(
            id: "mercurius.weekly.2026-07-08", date: date(8, 19),
            body: ReminderPlanner.weeklyLine(weekday: 1, done: 1, nextUp: finished))
        // A daily rotation line names it in its subtitle.
        let dailyNamed = DeliveredReminderSweep.Delivered(
            id: "mercurius.reminder.2026-07-08", date: date(8, 18),
            body: "Merc has a question for you.", subtitle: finished.subtitle)
        let goal3 = state(done: 1, goal: 3)
        // Without the next-up check (the cancel path, older callers): stays.
        #expect(stale([weeklyNamed, dailyNamed], goal3).isEmpty)
        // 2.3 done, 2.4 next: both go.
        #expect(Set(stale([weeklyNamed, dailyNamed], goal3.checkingNextUp(current)))
                == ["mercurius.weekly.2026-07-08", "mercurius.reminder.2026-07-08"])
        // Reminders now name nothing (generic copy): a named one goes too.
        #expect(stale([weeklyNamed], goal3.checkingNextUp(nil)) == ["mercurius.weekly.2026-07-08"])
        // Still the next lesson: stays.
        #expect(stale([weeklyNamed, dailyNamed], goal3.checkingNextUp(finished.name)).isEmpty)
        // Generic copy never names a lesson, so the check leaves it alone.
        #expect(stale([weekly(done: 1)], goal3.checkingNextUp(current)).isEmpty)
        #expect(stale([defense()], goal3.checkingNextUp(current)).isEmpty)
    }

    @Test("Basics names are read as lesson names too")
    func basicsNamedNextUp() {
        let note = DeliveredReminderSweep.Delivered(
            id: "mercurius.weekly.2026-07-08", date: date(8, 19),
            body: "One lesson down this week. Next up: Basics Lesson 1.2 — What a chatbot is.")
        #expect(DeliveredReminderSweep.namesALesson(note.body))
        #expect(stale([note], state(done: 1, goal: 3).checkingNextUp("Basics Lesson 1.3 — Prompts")).count == 1)
        #expect(stale([note], state(done: 1, goal: 3).checkingNextUp("Basics Lesson 1.2 — What a chatbot is")).isEmpty)
    }

    @Test("The 'nothing done' openings come from the planner's own copy")
    func stems() {
        #expect(Set(DeliveredReminderSweep.nothingDoneStems) == [
            "This week's first lesson is ready",
            "This week's lesson is waiting",
        ])
        for done in 1...3 {
            for slot in ReminderPlanner.weeklySlots {
                #expect(!DeliveredReminderSweep.saysNothingDone(
                    ReminderPlanner.weeklyLine(weekday: slot.weekday, done: done)))
            }
        }
    }

    // MARK: - Scope

    @Test("After two weeks away, the pile of old nudges clears in one sweep")
    func twoWeeksAway() {
        let pile: [DeliveredReminderSweep.Delivered] = [
            .init(id: "mercurius.weekly.2026-06-21", date: date(21, 18, month: 6), body: "a"),
            .init(id: "mercurius.weekly.2026-06-24", date: date(24, 19, month: 6), body: "b"),
            .init(id: "mercurius.reminder.2026-06-25", date: date(25, 18, month: 6), body: "c"),
            .init(id: "mercurius.weekly.2026-06-28", date: date(28, 18, month: 6), body: "d"),
            .init(id: "mercurius.weekly.2026-07-01", date: date(1, 19), body: "e"),
            .init(id: "mercurius.weekly.2026-07-05", date: date(5, 18), body: "f"),
        ]
        #expect(stale(pile, state()) == pile.map(\.id))
    }

    @Test("Other identifiers are never touched, however old")
    func othersUntouched() {
        let others: [DeliveredReminderSweep.Delivered] = [
            .init(id: "com.example.other", date: date(1, 9), body: "Your streak is on the line"),
            .init(id: "mercurius.demo.sleep", date: date(1, 9), body: "demo"),
            .init(id: "mercurius.reminders", date: date(1, 9), body: "not our prefix"),
        ]
        #expect(stale(others, state(chattedToday: true, streakSavable: false, done: 5)).isEmpty)
        #expect(stale(others, nil).isEmpty)
    }

    @Test("Without a state (reminders turned off) only reminders before today go")
    func noStateDayRuleOnly() {
        let delivered = [defense(), weekly(), defense(on: 7)]
        #expect(stale(delivered, nil) == ["mercurius.reminder.2026-07-07"])
    }

    // MARK: - The state from refresh inputs

    @Test("The streak is savable only while it's live and before the cutoff")
    func savable() {
        let monday = date(6, 0)
        func make(streak: Int?, streakDay: Date?, deadline: Date?) -> Bool {
            DeliveredReminderSweep.State(now: now, calendar: calendar, streak: streak, streakDay: streakDay,
                                         saveDeadline: deadline, chattedToday: false, week: nil).streakSavable
        }
        // Confirmed Monday: Wednesday is the last save day.
        #expect(make(streak: 4, streakDay: monday, deadline: nil))
        #expect(make(streak: 4, streakDay: monday, deadline: date(9, 0)))
        // Past the server's cutoff (west of its zone, before local midnight).
        #expect(!make(streak: 4, streakDay: monday, deadline: date(8, 19)))
        // Confirmed Sunday: Tuesday was the last save day.
        #expect(!make(streak: 4, streakDay: date(5, 0), deadline: nil))
        // No live streak.
        #expect(!make(streak: nil, streakDay: monday, deadline: nil))
        #expect(!make(streak: 0, streakDay: monday, deadline: nil))
        #expect(!make(streak: 4, streakDay: nil, deadline: nil))
    }

    // MARK: - Against the center

    @Test("The sweep removes exactly the stale ones from the center")
    func clearsFromCenter() async {
        let center = MockDeliveredCenter([
            defense(),
            weekly(),
            .init(id: "com.example.other", date: date(1, 9), body: "x"),
            defense(on: 7),
        ])
        let removed = await DeliveredReminderSweep.clear(from: center, now: now, calendar: calendar,
                                                         state: state(chattedToday: true, done: 2))
        #expect(Set(removed) == ["mercurius.reminder.2026-07-08", "mercurius.weekly.2026-07-08",
                                 "mercurius.reminder.2026-07-07"])
        #expect(center.removeCalls.count == 1)
        #expect(Set(center.removeCalls.first ?? []) == Set(removed))
        #expect(center.delivered.map(\.id) == ["com.example.other"])
    }

    @Test("Nothing stale: the center isn't asked to remove anything")
    func nothingToClear() async {
        let center = MockDeliveredCenter([defense(), weekly()])
        let removed = await DeliveredReminderSweep.clear(from: center, now: now, calendar: calendar, state: state())
        #expect(removed.isEmpty)
        #expect(center.removeCalls.isEmpty)
        #expect(center.delivered.count == 2)
    }
}

/// An in-memory delivered list standing in for `UNUserNotificationCenter`.
final class MockDeliveredCenter: DeliveredReminderCenter {
    var delivered: [DeliveredReminderSweep.Delivered]
    var removeCalls: [[String]] = []

    init(_ delivered: [DeliveredReminderSweep.Delivered]) {
        self.delivered = delivered
    }

    func deliveredReminders() async -> [DeliveredReminderSweep.Delivered] { delivered }

    func removeDeliveredReminders(withIdentifiers identifiers: [String]) {
        removeCalls.append(identifiers)
        delivered.removeAll { identifiers.contains($0.id) }
    }
}
