import Testing
import Foundation
@testable import AppFeature
import DailyDebateFeature
import EngagementFeature

/// The app's side of the Daily Debate reminder: what the planner gets, and
/// where a tapped reminder (`mercurius://daily-debate`) goes.
@Suite("Daily Debate reminder wiring")
struct DailyDebateReminderWiringTests {

    @Test("The planner gets nothing while the reminder or the game is off")
    func settings() {
        typealias S = ReminderPlanner.DebateSettings
        #expect(AppEntryView.debateReminderUpdate(enabled: false, hour: 17, minute: 0, day: .open) == .plan(nil))
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 17, minute: 0, day: .off) == .plan(nil))
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 16, minute: 30, day: .open)
                == .plan(S(hour: 16, minute: 30, skipToday: false)))
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 16, minute: 30, day: .skipToday)
                == .plan(S(hour: 16, minute: 30, skipToday: true)))
    }

    @Test("Before the game has loaded this launch, the family is left as it is (cold launch keeps today's)")
    func unknownLeavesAlone() {
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 17, minute: 0, day: .unknown) == .unchanged)
        // Turned off is known at once.
        #expect(AppEntryView.debateReminderUpdate(enabled: false, hour: 17, minute: 0, day: .unknown) == .plan(nil))
    }

    @Test("Played, but today's reminder falls after the server's rollover: it's for the next puzzle and stays")
    func rolloverBeforeReminder() {
        typealias S = ReminderPlanner.DebateSettings
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Brisbane")!   // UTC+10, no DST
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 10))!
        // New York's midnight is 15:00 in Brisbane.
        let rollover = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 15))!
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 17, minute: 0, day: .skipToday,
                                                  nextPuzzleDate: rollover, now: now, calendar: cal)
                == .plan(S(hour: 17, minute: 0, skipToday: false)))
        // A reminder before the rollover is for the puzzle just played: skipped.
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 12, minute: 0, day: .skipToday,
                                                  nextPuzzleDate: rollover, now: now, calendar: cal)
                == .plan(S(hour: 12, minute: 0, skipToday: true)))
        // The usual case: the rollover is the device's midnight.
        let midnight = cal.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        #expect(AppEntryView.debateReminderUpdate(enabled: true, hour: 23, minute: 59, day: .skipToday,
                                                  nextPuzzleDate: midnight, now: now, calendar: cal)
                == .plan(S(hour: 23, minute: 59, skipToday: true)))
    }

    @Test("Reminder banners stay quiet over a lesson, a unit check or the debate game")
    func quietBanners() {
        #expect(!AppShellView.quietsBanners(shellCovered: false, debateOpen: false))
        #expect(AppShellView.quietsBanners(shellCovered: true, debateOpen: false))
        #expect(AppShellView.quietsBanners(shellCovered: false, debateOpen: true))
    }

    @Test("A tapped reminder waits for the gate, the first load and a lesson; is dropped when the game is off")
    func route() {
        typealias R = DailyDebateLinkRoute
        #expect(R.resolve(gateShowing: true, visible: true, answered: true, covered: false) == .wait)
        #expect(R.resolve(gateShowing: false, visible: true, answered: true, covered: false) == .open)
        // The cached copy says on while the first load runs: open.
        #expect(R.resolve(gateShowing: false, visible: true, answered: false, covered: false) == .open)
        #expect(R.resolve(gateShowing: false, visible: true, answered: true, covered: true) == .wait)
        // Not loaded yet (or consent not current): hold it.
        #expect(R.resolve(gateShowing: false, visible: false, answered: false, covered: false) == .wait)
        // The server said off: forget it.
        #expect(R.resolve(gateShowing: false, visible: false, answered: true, covered: false) == .drop)
    }
}
