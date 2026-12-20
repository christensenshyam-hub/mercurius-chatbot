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
        #expect(AppEntryView.debateReminderSettings(enabled: false, hour: 17, minute: 0, day: .open) == nil)
        #expect(AppEntryView.debateReminderSettings(enabled: true, hour: 17, minute: 0, day: .off) == nil)
        #expect(AppEntryView.debateReminderSettings(enabled: true, hour: 16, minute: 30, day: .open)
                == S(hour: 16, minute: 30, skipToday: false))
        #expect(AppEntryView.debateReminderSettings(enabled: true, hour: 16, minute: 30, day: .skipToday)
                == S(hour: 16, minute: 30, skipToday: true))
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
