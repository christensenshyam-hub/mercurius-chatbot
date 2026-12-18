import Foundation
import Testing
@testable import AppFeature
import EngagementFeature

/// The reminder offered on the student's very first lesson-complete sheet
/// (`ReminderCardStore.firstFinishOffer`) and how its answer is recorded.
@Suite("First-finish reminder offer")
@MainActor
struct FirstFinishReminderOfferTests {

    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        var total = 1
        var first = true
        var basics = false
        var weekly = false
        var daily = false
        var handled = false
        var streakHandled = false
        var quiet = false
        var permission: ReminderCardStore.Permission? = .notDetermined
        let offer: HomeNotice?
        var testDescription: String { name }
    }

    @Test("Offered only on the first finished lesson ever, by track, while every reminder is off and iOS hasn't refused",
          arguments: [
              Row(name: "Deep dive, first finish → streak reminder", offer: .streakReminder),
              Row(name: "Basics, first finish → weekly nudges", basics: true, offer: .weeklyReminders),
              Row(name: "allowed permission still asks", permission: .allowed, offer: .streakReminder),
              // Not the first completion of this lesson (a replay).
              Row(name: "second completion of the same lesson", first: false, offer: nil),
              // A first completion, but another lesson was finished before (either track).
              Row(name: "second lesson finished (total 2)", total: 2, offer: nil),
              Row(name: "Basics, second lesson finished", total: 2, basics: true, offer: nil),
              Row(name: "daily reminder already on", daily: true, offer: nil),
              Row(name: "weekly nudges already on", weekly: true, offer: nil),
              Row(name: "Basics, weekly already on", basics: true, weekly: true, offer: nil),
              Row(name: "Basics, daily already on", basics: true, daily: true, offer: nil),
              // The matching offer was answered (here or on Home).
              Row(name: "Deep dive, streak offer handled", streakHandled: true, offer: nil),
              Row(name: "Basics, weekly card handled", basics: true, handled: true, offer: nil),
              // The other track's flag doesn't hold this one back.
              Row(name: "Deep dive, only the weekly card handled", handled: true, offer: .streakReminder),
              Row(name: "Basics, only the streak offer handled", basics: true, streakHandled: true,
                  offer: .weeklyReminders),
              Row(name: "UI tests (quiet)", quiet: true, offer: nil),
              Row(name: "iOS notifications denied", permission: .denied, offer: nil),
              Row(name: "permission not known yet", permission: nil, offer: nil),
          ])
    func decisionTable(_ row: Row) {
        #expect(ReminderCardStore.firstFinishOffer(
            totalCompletedAfter: row.total,
            isFirstCompletion: row.first,
            isBasics: row.basics,
            weeklyEnabled: row.weekly,
            dailyEnabled: row.daily,
            handled: row.handled,
            streakOfferHandled: row.streakHandled,
            isQuiet: row.quiet,
            permission: row.permission
        ) == row.offer)
    }

    @Test("Answering marks the flag Home's card for the same reminder reads, so it is never asked twice")
    func answerMarksHomeFlag() {
        let streakDefaults = freshDefaults("firstFinish.streak")
        let deepDive = ReminderCardStore(defaults: streakDefaults)
        deepDive.markFirstFinishOfferHandled(.streakReminder)
        #expect(deepDive.streakOfferHandled)
        #expect(!deepDive.isHandled)
        #expect(!ReminderCardStore.showsStreakOffer(streak: 2, dailyEnabled: false,
                                                    handled: ReminderCardStore(defaults: streakDefaults).streakOfferHandled,
                                                    permission: .allowed))

        let weeklyDefaults = freshDefaults("firstFinish.weekly")
        let basics = ReminderCardStore(defaults: weeklyDefaults)
        basics.markFirstFinishOfferHandled(.weeklyReminders)
        #expect(basics.isHandled)
        #expect(!basics.streakOfferHandled)
        // Home's weekly card reads `isHandled`.
        #expect(ReminderCardStore(defaults: weeklyDefaults).isHandled)
    }

    @Test("The card reuses Home's approved offer words; only 'Day 1' and 'Reminder set' are new")
    func copy() {
        #expect(HomeNotice.streakReminder.title == "Want Merc to help you keep your streak going?")
        #expect(HomeNotice.weeklyReminders.title == "Want Merc to remind you twice a week?")
        #expect(HomeNotice.streakReminder.acceptTitle == "Remind me")
        #expect(HomeNotice.notNowTitle == "Not now")
        #expect(FirstFinishReminderCard.dayOneTitle == "Day 1")
        #expect(FirstFinishReminderCard.dayOneLine == "You're on the board. Come back tomorrow to keep it going.")
        #expect(FirstFinishReminderCard.reminderSetTitle == "Reminder set")
    }
}
