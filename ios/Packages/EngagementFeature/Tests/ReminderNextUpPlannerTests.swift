import Testing
import Foundation
@testable import EngagementFeature

/// Pins how the planner names the student's next lesson: the weekly nudges
/// say it in their copy, the daily rotation carries it as a subtitle, the
/// streak-defense line keeps its one message, and without a next lesson
/// every line is exactly the generic copy it was.
struct ReminderNextUpPlannerTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Monday 2026-07-06 10:00 UTC, in the week that started Thursday the 2nd.
    private var morning: Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
    }

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: d))!
    }

    private let nextUp = ReminderPlanner.NextUp(lessonId: "u2_l3", name: "Lesson 2.3 — How models learn")

    private func week(done: Int, goal: Int = 2, finished: Bool = false) -> ReminderPlanner.WeekProgress {
        ReminderPlanner.WeekProgress(weekStart: day(2), done: done, goal: goal, courseFinished: finished)
    }

    @Test("Weekly nudges name the next lesson in every slot and week")
    func weeklyNamesLesson() {
        let named = ReminderPlanner.weeklyPlan(now: morning, calendar: calendar,
                                               week: week(done: 0), nextUp: nextUp)
        #expect(!named.isEmpty)
        for nudge in named {
            #expect(nudge.body.contains("Lesson 2.3 — How models learn"), "\(nudge.body)")
            #expect(!nudge.body.contains("This week's lesson is waiting —"))
            #expect(nudge.subtitle == nil)   // the body already names it
        }
        // This week's Wednesday (the 8th), nothing done yet (the week of
        // 2 July rotates to variant 3).
        #expect(named.first?.body
                == "Up for some learning with Merc? Next up: Lesson 2.3 — How models learn.")
        // Next week's Sunday (the 12th) starts that week at zero.
        #expect(named.first { $0.fireDate.day == 12 }?.body
                == "This week's first lesson is ready: Lesson 2.3 — How models learn. Six minutes with Merc?")
    }

    @Test("Each weekly line names the lesson, and none calls Sunday a new week")
    func weeklyLinesWithNextUp() {
        let wed = ReminderPlanner.wednesdaySlot.weekday
        let sun = ReminderPlanner.sundaySlot.weekday
        #expect(ReminderPlanner.weeklyLine(weekday: wed, done: 1, nextUp: nextUp)
                == "One more lesson rounds out your week. Next up: Lesson 2.3 — How models learn.")
        #expect(ReminderPlanner.weeklyLine(weekday: sun, done: 1, nextUp: nextUp)
                == "One lesson down this week. Next up: Lesson 2.3 — How models learn.")
        for weekday in [wed, sun] {
            for done in [0, 1] {
                let line = ReminderPlanner.weeklyLine(weekday: weekday, done: done, nextUp: nextUp)
                #expect(line.contains(nextUp.name))
                #expect(!line.localizedCaseInsensitiveContains("new week"))
            }
        }
    }

    @Test("A title that ends in a question mark gets no second full stop")
    func questionTitlePunctuation() {
        let question = ReminderPlanner.NextUp(lessonId: "b1_l1",
                                              name: "Basics Lesson 1.1 — What is an AI chatbot?")
        let wed = ReminderPlanner.wednesdaySlot.weekday
        let sun = ReminderPlanner.sundaySlot.weekday
        #expect(ReminderPlanner.weeklyLine(weekday: sun, done: 0, nextUp: question)
                == "This week's first lesson is ready: Basics Lesson 1.1 — What is an AI chatbot? Six minutes with Merc?")
        #expect(ReminderPlanner.weeklyLine(weekday: wed, done: 1, nextUp: question)
                == "One more lesson rounds out your week. Next up: Basics Lesson 1.1 — What is an AI chatbot?")
        for weekday in [wed, sun] {
            for done in [0, 1] {
                let line = ReminderPlanner.weeklyLine(weekday: weekday, done: done, nextUp: question)
                #expect(!line.contains("?."), "\(line)")
            }
        }
    }

    @Test("Without a next lesson the weekly copy is exactly the generic copy")
    func weeklyFallback() {
        let generic = ReminderPlanner.weeklyPlan(now: morning, calendar: calendar, week: week(done: 1))
        let explicitNil = ReminderPlanner.weeklyPlan(now: morning, calendar: calendar,
                                                     week: week(done: 1), nextUp: nil)
        #expect(generic == explicitNil)
        #expect(generic.first?.body == "Good momentum this week. Merc's ready for your next lesson.")
        #expect(generic.allSatisfy { $0.subtitle == nil })
    }

    @Test("A finished course or a met goal still gets no weekly nudges")
    func weeklyGatesUnchanged() {
        #expect(ReminderPlanner.weeklyPlan(now: morning, calendar: calendar,
                                           week: week(done: 0, finished: true), nextUp: nextUp).isEmpty)
        let met = ReminderPlanner.weeklyPlan(now: morning, calendar: calendar,
                                             week: week(done: 2), nextUp: nextUp)
        // This week's goal is met: its Wednesday (the 8th) gets none; the
        // first nudge is next week's Sunday.
        #expect(met.first?.fireDate.day == 12)
        #expect(!met.contains { $0.fireDate.month == 7 && $0.fireDate.day == 8 })
    }

    @Test("Daily rotation keeps its Merc line and adds the next lesson as a subtitle")
    func dailySubtitle() {
        let p = ReminderPlanner.plan(now: morning, calendar: calendar, hour: 18, minute: 0,
                                     streak: nil, chattedToday: false, nextUp: nextUp)
        #expect(p.count == 14)
        for reminder in p {
            #expect(ReminderPlanner.dailyLines.contains { $0.body == reminder.body })
            #expect(reminder.subtitle == "Next up: Lesson 2.3 — How models learn")
        }
        let generic = ReminderPlanner.plan(now: morning, calendar: calendar, hour: 18, minute: 0,
                                           streak: nil, chattedToday: false)
        #expect(generic.map(\.body) == p.map(\.body))
        #expect(generic.allSatisfy { $0.subtitle == nil })
    }

    @Test("The streak-defense line keeps its one message: no subtitle")
    func defenseHasNoSubtitle() {
        let p = ReminderPlanner.plan(now: morning, calendar: calendar, hour: 18, minute: 0,
                                     streak: 4, streakDay: day(6), chattedToday: false, nextUp: nextUp)
        #expect(p.map(\.fireDate.day) == [6, 7, 8])
        #expect(p[2].pose == .sleep)
        #expect(p[2].subtitle == nil)
        #expect(p.prefix(2).allSatisfy { $0.subtitle == nextUp.subtitle })
    }

    @Test("schedule passes the next lesson to both families")
    func scheduleBothFamilies() {
        let daily = ReminderPlanner.DailySettings(hour: 18, minute: 0, streak: 4,
                                                  streakDay: day(6), chattedToday: false)
        let all = ReminderPlanner.schedule(now: morning, calendar: calendar,
                                           daily: daily, week: week(done: 0), nextUp: nextUp)
        let weekly = all.filter { $0.id.hasPrefix(ReminderPlanner.weeklyIdPrefix) }
        let rotation = all.filter { $0.id.hasPrefix(ReminderPlanner.idPrefix) && $0.pose != .sleep }
        #expect(!weekly.isEmpty && !rotation.isEmpty)
        #expect(weekly.allSatisfy { $0.body.contains(nextUp.name) })
        #expect(rotation.allSatisfy { $0.subtitle == nextUp.subtitle })
        // Same days, same ids as the generic plan: only the words change.
        let generic = ReminderPlanner.schedule(now: morning, calendar: calendar, daily: daily, week: week(done: 0))
        #expect(generic.map(\.id) == all.map(\.id))
    }

    @Test("Only the lesson a tap opens is named")
    func namedOnlyWhenTapMatches() {
        #expect(NotificationScheduler.namedNextUp(nextUp, nextLessonId: "u2_l3") == nextUp)
        #expect(NotificationScheduler.namedNextUp(nextUp, nextLessonId: "u2_l4") == nil)
        #expect(NotificationScheduler.namedNextUp(nextUp, nextLessonId: nil) == nil)
        #expect(NotificationScheduler.namedNextUp(nil, nextLessonId: "u2_l3") == nil)
        let blank = ReminderPlanner.NextUp(lessonId: "u2_l3", name: "")
        #expect(NotificationScheduler.namedNextUp(blank, nextLessonId: "u2_l3") == nil)
    }
}
