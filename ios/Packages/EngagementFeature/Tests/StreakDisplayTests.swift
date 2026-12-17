import Testing
import Foundation
import PersistenceKit
@testable import EngagementFeature

/// The streak surfaces never show a "0": at zero the flame stands alone with
/// the invitation, in the visible copy and in VoiceOver.
struct StreakDisplayTests {

    @Test("Zero: no number, the invitation instead")
    func zeroState() {
        let d = StreakDisplay(count: 0)
        #expect(d.isZero)
        #expect(d.countText == nil)
        #expect(d.heroMessage == "Start your streak today — one lesson does it")
        #expect(d.spokenStreak == "Start your streak today — one lesson does it.")
        #expect(!d.spokenStreak.contains("0"))
        #expect(!d.heroMessage.contains("0"))
    }

    @Test("A negative count is treated as no streak")
    func negativeIsZero() {
        #expect(StreakDisplay(count: -2) == StreakDisplay(count: 0))
    }

    @Test("One day is singular")
    func oneDay() {
        let d = StreakDisplay(count: 1)
        #expect(!d.isZero)
        #expect(d.countText == "1")
        #expect(d.spokenStreak == "Current streak: 1 day.")
        #expect(d.heroMessage == "You're on the board. Come back tomorrow to keep it going.")
    }

    @Test("Several days show the number")
    func severalDays() {
        let d = StreakDisplay(count: 12)
        #expect(d.countText == "12")
        #expect(d.spokenStreak == "Current streak: 12 days.")
        #expect(d.heroMessage == "Keep it alive — one conversation a day.")
    }

    @Test("Best stays visible after a streak ends, and only while it beats what shows")
    func bestLine() {
        // Ended: the count is back to none, the best still shows.
        #expect(StreakDisplay(count: 0).bestLine(best: 5) == "Best: 5 days")
        #expect(StreakDisplay(count: 0).bestLine(best: 1) == "Best: 1 day")
        #expect(StreakDisplay(count: 2).bestLine(best: 5) == "Best: 5 days")
        #expect(StreakDisplay(count: 5).bestLine(best: 5) == nil)
        #expect(StreakDisplay(count: 0).bestLine(best: 0) == nil)
    }

    @Test("A lapsed streak draws as none on the chip and the hero")
    @MainActor
    func lapsedStoreDrawsZero() {
        let store = StreakStore(defaults: UserDefaults(suiteName: "test-display-\(UUID().uuidString)")!)
        store.seed(streak: 6, lastSessionDate: "2020-01-01")
        let display = StreakDisplay(count: store.displayed)
        #expect(display.isZero)
        #expect(display.countText == nil)
        #expect(display.bestLine(best: store.best) == "Best: 6 days")
    }
}

/// `ReminderEnabler` on the macOS test host, where permission is never
/// granted: a denial must leave the stored preferences untouched.
@MainActor
struct ReminderEnablerTests {

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "test-enabler-\(UUID().uuidString)")!
    }

    @Test("Denied permission reports false and changes nothing", arguments: [ReminderEnabler.Kind.weekly, .daily])
    func denialLeavesPreferences(kind: ReminderEnabler.Kind) async {
        let store = ReminderStore(defaults: freshDefaults())
        let granted = await ReminderEnabler.enable(
            kind, store: store, scheduler: NotificationScheduler(),
            streakStore: StreakStore(defaults: freshDefaults())
        )
        #expect(!granted)
        #expect(store.enabled == false)
        #expect(store.weeklyEnabled == false)
    }

    @Test("A denial leaves a reminder the student already chose on")
    func denialKeepsOtherChoice() async {
        let store = ReminderStore(defaults: freshDefaults())
        store.weeklyEnabled = true
        let granted = await ReminderEnabler.enable(
            .daily, store: store, scheduler: NotificationScheduler(), streakStore: nil
        )
        #expect(!granted)
        #expect(store.enabled == false)
        #expect(store.weeklyEnabled == true)
    }

    @Test("Turning everything off stores both preferences as false, not as missing keys")
    func disableAll() {
        let defaults = freshDefaults()
        let store = ReminderStore(defaults: defaults)
        store.enabled = true
        store.weeklyEnabled = true
        ReminderEnabler.disableAll(store: store, scheduler: NotificationScheduler())
        #expect(store.enabled == false)
        #expect(store.weeklyEnabled == false)
        #expect(defaults.object(forKey: "engagement.reminder.enabled") as? Bool == false)
        #expect(defaults.object(forKey: "engagement.reminder.weeklyEnabled") as? Bool == false)
        let reloaded = ReminderStore(defaults: defaults)
        #expect(!reloaded.enabled && !reloaded.weeklyEnabled)
    }
}

#if os(macOS)
/// The Mac schedules reminders too, but `swift test` runs outside an app
/// bundle, where `UNUserNotificationCenter.current()` traps: there is no
/// center there, so nothing is asked or scheduled.
@MainActor
struct NotificationCenterHostTests {
    @Test("No notification center outside an app bundle")
    func noCenterInTestHost() async {
        #expect(NotificationScheduler.center == nil)
        #expect(await NotificationScheduler().notificationsAuthorized() == false)
    }
}
#endif
