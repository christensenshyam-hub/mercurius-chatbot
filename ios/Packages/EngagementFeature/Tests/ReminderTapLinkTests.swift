import Testing
import Foundation
@testable import EngagementFeature

/// Pins which lesson a tapped reminder opens: a chat-only student's DAILY
/// reminder (a chat invitation) opens no lesson; the weekly nudges, and the
/// daily ones once the path is started, open the next lesson.
@Suite("Reminder tap link")
struct ReminderTapLinkTests {

    @Test("Planned ids map to their family")
    func families() {
        let daily = ReminderPlanner.idPrefix + "2026-12-18"
        let weekly = ReminderPlanner.weeklyIdPrefix + "2026-12-20"
        #expect(NotificationScheduler.family(ofReminderId: daily) == .daily)
        #expect(NotificationScheduler.family(ofReminderId: weekly) == .weekly)
        #expect(NotificationScheduler.family(ofReminderId: "mercurius.daily.reminder") == nil)
        #expect(NotificationScheduler.family(ofReminderId: "mercurius.demo.sleep") == nil)
    }

    @Test("Every id the planner emits carries a family")
    func plannerIdsHaveFamilies() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 9)))
        let daily = ReminderPlanner.DailySettings(hour: 17, minute: 0, streak: 3, streakDay: now,
                                                  chattedToday: false, saveDeadline: nil)
        let week = ReminderPlanner.WeekProgress.unknown(now: now, calendar: calendar)
        let planned = ReminderPlanner.schedule(now: now, calendar: calendar, daily: daily, week: week)
        #expect(planned.contains { NotificationScheduler.family(ofReminderId: $0.id) == .daily })
        #expect(planned.contains { NotificationScheduler.family(ofReminderId: $0.id) == .weekly })
        #expect(planned.allSatisfy { NotificationScheduler.family(ofReminderId: $0.id) != nil })
    }

    @Test("Path not started: the daily reminder opens no lesson, the weekly nudge still does")
    func chatOnlyStudent() {
        #expect(NotificationScheduler.tapLessonId(family: .daily, nextLessonId: "u1_l1",
                                                  dailyOpensLesson: false) == nil)
        #expect(NotificationScheduler.tapLessonId(family: .weekly, nextLessonId: "u1_l1",
                                                  dailyOpensLesson: false) == "u1_l1")
    }

    @Test("Path started: every reminder opens the next lesson")
    func startedStudent() {
        #expect(NotificationScheduler.tapLessonId(family: .daily, nextLessonId: "u1_l2",
                                                  dailyOpensLesson: true) == "u1_l2")
        #expect(NotificationScheduler.tapLessonId(family: .weekly, nextLessonId: "u1_l2",
                                                  dailyOpensLesson: true) == "u1_l2")
    }

    @Test("No next lesson (course finished): no reminder carries a link")
    func noNextLesson() {
        for family in [NotificationScheduler.ReminderFamily.daily, .weekly] {
            for opens in [true, false] {
                #expect(NotificationScheduler.tapLessonId(family: family, nextLessonId: nil,
                                                          dailyOpensLesson: opens) == nil)
            }
        }
    }

    @Test("Unknown ids keep the link (only the daily family is gated)")
    func unknownFamilyKeepsLink() {
        #expect(NotificationScheduler.tapLessonId(family: nil, nextLessonId: "u1_l1",
                                                  dailyOpensLesson: false) == "u1_l1")
    }

}
