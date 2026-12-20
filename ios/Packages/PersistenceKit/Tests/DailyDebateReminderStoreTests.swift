import Testing
import Foundation
@testable import PersistenceKit

/// The Daily Debate reminder's stored preference and time, and the result
/// screen's one-time ask.
@MainActor
@Suite("Daily Debate reminder storage")
struct DailyDebateReminderStoreTests {
    func freshDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "test.debateReminderStore.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Off by default, at 5:00 PM, and nothing written until chosen")
    func defaults() {
        let d = freshDefaults()
        let store = ReminderStore(defaults: d)
        #expect(store.debateEnabled == false)
        #expect(store.debateHour == 17)
        #expect(store.debateMinute == 0)
        #expect(d.object(forKey: "engagement.reminder.debateEnabled") == nil)
        // Its own time: the streak reminder's default is untouched.
        #expect(store.hour == 18)
    }

    @Test("Persists across instances, apart from the streak reminder's time")
    func persists() {
        let d = freshDefaults()
        let store = ReminderStore(defaults: d)
        store.debateEnabled = true
        store.debateHour = 7
        store.debateMinute = 30
        let again = ReminderStore(defaults: d)
        #expect(again.debateEnabled)
        #expect(again.debateHour == 7)
        #expect(again.debateMinute == 30)
        #expect(again.hour == 18)
        #expect(again.enabled == false)
    }

    @Test("A midnight time survives (0 is not read as unset)")
    func midnight() {
        let d = freshDefaults()
        let store = ReminderStore(defaults: d)
        store.debateHour = 0
        store.debateMinute = 0
        #expect(ReminderStore(defaults: d).debateHour == 0)
    }

    @Test("The ask's answer persists, and Delete my data forgets it")
    func offerAnswered() {
        let d = freshDefaults()
        let store = DailyDebateStore(defaults: d)
        #expect(store.reminderOfferAnswered == false)
        store.reminderOfferAnswered = true
        #expect(DailyDebateStore(defaults: d).reminderOfferAnswered)
        store.reset()
        #expect(store.reminderOfferAnswered == false)
        #expect(DailyDebateStore(defaults: d).reminderOfferAnswered == false)
        #expect(DailyDebateStore.Key.all.allSatisfy { d.object(forKey: $0) == nil })
    }
}
