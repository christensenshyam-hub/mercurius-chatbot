import Foundation
import Testing
@testable import EngagementFeature

@Suite("The older reminders, once review reminders took over")
@MainActor
struct NotificationSchedulerRetiredTests {
    private let now = Date(timeIntervalSince1970: 1_797_940_800)

    private func plan(_ scheduler: NotificationScheduler) -> [ReminderPlanner.PlannedReminder] {
        scheduler.plan(now: now,
                       daily: .init(hour: 23, minute: 0, streak: 4, streakDay: now, chattedToday: false, saveDeadline: nil),
                       week: .unknown(now: now))
    }

    @Test("Nothing is planned, whatever is stored, and it never asks iOS")
    func retired() async {
        let scheduler = NotificationScheduler(isRetired: true)
        #expect(plan(scheduler).isEmpty)
        #expect(await scheduler.requestPermission() == false)
    }

    @Test("Flag off: as before")
    func asBefore() {
        #expect(!plan(NotificationScheduler()).isEmpty)
    }
}
