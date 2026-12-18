import Foundation
import Testing
@testable import AppFeature
import PersistenceKit
import CurriculumFeature

@Suite("Cold-launch resume")
@MainActor
struct LaunchResumeTests {

    private let now = Date(timeIntervalSince1970: 1_790_244_000)

    @Test("Active within 30 minutes on a destination tab: reopen that tab")
    func resumesRecentTab() {
        let store = LastActivityStore(defaults: freshDefaults("resume.recent"))
        store.touch(now: now.addingTimeInterval(-29 * 60))
        store.lastTab = AppShellView.Tab.curriculum.rawValue
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == .curriculum)

        store.lastTab = AppShellView.Tab.chat.rawValue
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == .chat)
    }

    @Test("Older than 30 minutes, never active, or a clock that went backwards: Home")
    func staleGoesHome() {
        let store = LastActivityStore(defaults: freshDefaults("resume.stale"))
        store.lastTab = AppShellView.Tab.chat.rawValue
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == nil)

        store.touch(now: now.addingTimeInterval(-31 * 60))
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == nil)

        store.touch(now: now.addingTimeInterval(60))
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == nil)
    }

    @Test("Never resumes around the consent gate")
    func gateWins() {
        #expect(LaunchResume.tab(isRecent: true, lastTab: "curriculum", gateShows: true) == nil)
    }

    @Test("Going Home clears the tab, so the next launch starts at Home")
    func homeClearsTab() {
        let store = LastActivityStore(defaults: freshDefaults("resume.home"))
        store.touch(now: now)
        store.lastTab = nil
        #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == nil)
    }

    @Test("Action tabs and unknown values are never resumed")
    func onlyDestinations() {
        #expect(LaunchResume.tab(isRecent: true, lastTab: "history", gateShows: false) == nil)
        #expect(LaunchResume.tab(isRecent: true, lastTab: "newChat", gateShows: false) == nil)
        #expect(LaunchResume.tab(isRecent: true, lastTab: "settings", gateShows: false) == nil)
        #expect(AppShellView.Tab.chat.isDestination && AppShellView.Tab.curriculum.isDestination)
    }

    @Test("The launch-time gate check reads the persisted flags")
    func gateShowsAtLaunch() {
        let defaults = freshDefaults("resume.gate")
        #expect(AppEntryView.gateShowsAtLaunch(defaults: defaults))
        defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        #expect(AppEntryView.gateShowsAtLaunch(defaults: defaults), "onboarding not finished yet")
        defaults.set(true, forKey: OnboardingFlow.storageKey)
        #expect(!AppEntryView.gateShowsAtLaunch(defaults: defaults))
    }
}

/// No tight wall-clock bounds here: under `swift test --parallel` every
/// @MainActor test shares the main thread, and a neighbour holding it for a
/// couple of seconds delays both the work and the timer. Ordering is pinned
/// with a gate instead, and each time bound is loose enough to survive that.
@Suite("LaunchWork.waitAtMost")
@MainActor
struct LaunchWorkTests {

    @Test("Returns when the work finishes, well before the limit")
    func fastWork() async {
        var ran = false
        let clock = ContinuousClock()
        let start = clock.now
        await LaunchWork.waitAtMost(.seconds(60)) { ran = true }
        #expect(ran)
        // Half the limit: it returned because the work completed, not
        // because the timer fired.
        #expect(start.duration(to: clock.now) < .seconds(30))
    }

    @Test("Stops waiting at the limit; the work still finishes afterwards",
          .timeLimit(.minutes(1)))
    func slowWork() async {
        var finished = false
        // The work can't finish until the test opens this gate, which it
        // does only after `waitAtMost` has returned.
        let (gate, openGate) = AsyncStream<Void>.makeStream()
        let clock = ContinuousClock()
        let start = clock.now
        await LaunchWork.waitAtMost(.milliseconds(50)) {
            for await _ in gate { break }
            finished = true
        }
        #expect(!finished, "the wait ended at the limit, before the work")
        // Loose on purpose: it proves only that the wait didn't hang on the
        // gated work.
        #expect(start.duration(to: clock.now) < .seconds(10))

        openGate.yield()
        openGate.finish()
        #expect(await eventually { finished }, "the work keeps running past the limit")
    }
}

@Suite("Home reminder card")
@MainActor
struct ReminderCardStoreTests {

    struct Row: Sendable, CustomTestStringConvertible {
        let weeklyEnabled: Bool
        var dailyEnabled = false
        let handled: Bool
        let onboardingComplete: Bool
        var finishedLesson = true
        let permission: ReminderCardStore.Permission?
        let shows: Bool
        var testDescription: String {
            "weekly \(weeklyEnabled), daily \(dailyEnabled), handled \(handled), onboarded \(onboardingComplete), "
                + "lesson \(finishedLesson), "
                + "permission \(permission.map { "\($0)" } ?? "unknown") → \(shows ? "shown" : "hidden")"
        }
    }

    @Test("Offered once to an onboarded student whose reminders are all off, after a finished lesson, unless iOS refused notifications",
          arguments: [
              // A 2.2 install that never allowed notifications.
              Row(weeklyEnabled: false, handled: false, onboardingComplete: true, permission: .notDetermined, shows: true),
              // A 2.2 install that allowed them, then turned the daily reminder off: asked, not subscribed.
              Row(weeklyEnabled: false, handled: false, onboardingComplete: true, permission: .allowed, shows: true),
              Row(weeklyEnabled: false, handled: false, onboardingComplete: true, permission: .denied, shows: false),
              Row(weeklyEnabled: false, handled: false, onboardingComplete: true, permission: nil, shows: false),
              // Already on (Progress hub, "Your path"): nothing to offer.
              Row(weeklyEnabled: true, handled: false, onboardingComplete: true, permission: .allowed, shows: false),
              // The daily streak reminder is on (said yes on Home, or in
              // Progress): reminders aren't off, so no second ask.
              Row(weeklyEnabled: false, dailyEnabled: true, handled: false, onboardingComplete: true,
                  permission: .allowed, shows: false),
              // "Remind me", "Not now", or the switch flipped on "Your path".
              Row(weeklyEnabled: false, handled: true, onboardingComplete: true, permission: .notDetermined, shows: false),
              Row(weeklyEnabled: false, handled: true, onboardingComplete: true, permission: .allowed, shows: false),
              Row(weeklyEnabled: false, handled: false, onboardingComplete: false, permission: .notDetermined, shows: false),
              // No lesson finished yet: it waits for that good moment.
              Row(weeklyEnabled: false, handled: false, onboardingComplete: true, finishedLesson: false,
                  permission: .notDetermined, shows: false),
          ])
    func visibility(_ row: Row) {
        #expect(ReminderCardStore.shows(
            weeklyEnabled: row.weeklyEnabled,
            dailyEnabled: row.dailyEnabled,
            handled: row.handled,
            onboardingComplete: row.onboardingComplete,
            hasFinishedLesson: row.finishedLesson,
            permission: row.permission
        ) == row.shows)
    }

    @Test("No lesson left in the followed course: no twice-a-week offer the planner wouldn't keep")
    func noOfferOnceCourseFinished() {
        #expect(ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: false, handled: false,
                                        onboardingComplete: true, hasFinishedLesson: true,
                                        courseFinished: false, permission: .allowed))
        #expect(!ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: false, handled: false,
                                         onboardingComplete: true, hasFinishedLesson: true,
                                         courseFinished: true, permission: .allowed))
        #expect(!ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: false, handled: false,
                                         onboardingComplete: true, hasFinishedLesson: true,
                                         courseFinished: true, permission: .notDetermined))
    }

    @Test("'Not now' persists as handled, so the card never comes back")
    func notNowPersists() {
        let defaults = freshDefaults("card.notNow")
        ReminderCardStore(defaults: defaults).markHandled()
        let reloaded = ReminderCardStore(defaults: defaults)
        #expect(!ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: false, handled: reloaded.isHandled,
                                         onboardingComplete: true, hasFinishedLesson: true,
                                         permission: .notDetermined))
    }

    @Test("Handled persists across instances")
    func persists() {
        let defaults = freshDefaults("card")
        let first = ReminderCardStore(defaults: defaults)
        #expect(!first.isHandled)
        first.markHandled()
        #expect(first.isHandled)
        #expect(ReminderCardStore(defaults: defaults).isHandled)
        #expect(defaults.bool(forKey: ReminderCardStore.storageKey))
    }

    struct StreakRow: Sendable, CustomTestStringConvertible {
        let streak: Int
        let dailyEnabled: Bool
        let handled: Bool
        let permission: ReminderCardStore.Permission?
        let shows: Bool
        var testDescription: String {
            "streak \(streak), daily \(dailyEnabled), handled \(handled), "
                + "permission \(permission.map { "\($0)" } ?? "unknown") → \(shows ? "shown" : "hidden")"
        }
    }

    @Test("The daily streak reminder is offered once a streak reaches 2 days",
          arguments: [
              StreakRow(streak: 2, dailyEnabled: false, handled: false, permission: .notDetermined, shows: true),
              StreakRow(streak: 9, dailyEnabled: false, handled: false, permission: .allowed, shows: true),
              StreakRow(streak: 1, dailyEnabled: false, handled: false, permission: .allowed, shows: false),
              StreakRow(streak: 0, dailyEnabled: false, handled: false, permission: .allowed, shows: false),
              StreakRow(streak: 3, dailyEnabled: true, handled: false, permission: .allowed, shows: false),
              StreakRow(streak: 3, dailyEnabled: false, handled: true, permission: .allowed, shows: false),
              StreakRow(streak: 3, dailyEnabled: false, handled: false, permission: .denied, shows: false),
              StreakRow(streak: 3, dailyEnabled: false, handled: false, permission: nil, shows: false),
          ])
    func streakOffer(_ row: StreakRow) {
        #expect(ReminderCardStore.showsStreakOffer(
            streak: row.streak, dailyEnabled: row.dailyEnabled,
            handled: row.handled, permission: row.permission
        ) == row.shows)
    }

    @Test("The streak offer and the lapse note persist, and Start over clears every offer")
    func resetClearsOffers() {
        let defaults = freshDefaults("card.reset")
        let store = ReminderCardStore(defaults: defaults)
        let lapse = Date(timeIntervalSince1970: 1_800_000_000)
        store.markHandled()
        store.markStreakOfferHandled()
        store.markLapseNoticeShown(lapse)
        let reloaded = ReminderCardStore(defaults: defaults)
        #expect(reloaded.isHandled && reloaded.streakOfferHandled)
        #expect(reloaded.hasShownLapseNotice(lapse))
        #expect(!reloaded.hasShownLapseNotice(lapse.addingTimeInterval(86_400)))

        reloaded.reset()
        #expect(!reloaded.isHandled && !reloaded.streakOfferHandled && reloaded.lapseNoticeShownFor == nil)
        let afterReset = ReminderCardStore(defaults: defaults)
        #expect(!afterReset.isHandled && !afterReset.streakOfferHandled)
        #expect(!afterReset.hasShownLapseNotice(lapse))
    }
}

@Suite("Home's one card")
@MainActor
struct HomeNoticeTests {
    private let ended = StreakStore.EndedStreak(days: 5, lapsedAt: Date(timeIntervalSince1970: 1_800_000_000))

    @Test("One card at a time: an ended streak, then the streak offer, then the weekly offer")
    func priority() {
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: false, endedStreak: ended, showsStreakOffer: false, showsWeeklyCard: true)
                == .streakEnded(days: 5))
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: false, endedStreak: nil, showsStreakOffer: true, showsWeeklyCard: true)
                == .streakReminder)
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: false, endedStreak: nil, showsStreakOffer: false, showsWeeklyCard: true)
                == .weeklyReminders)
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: false, endedStreak: nil, showsStreakOffer: false, showsWeeklyCard: false)
                == nil)
    }

    @Test("UI tests see no card")
    func quiet() {
        #expect(HomeNotice.resolve(quiet: true, answeredThisVisit: false, endedStreak: ended, showsStreakOffer: true, showsWeeklyCard: true)
                == nil)
    }

    @Test("One ask per visit: answering or dismissing a card brings up no other until the next visit")
    func oneAskPerVisit() {
        // Day 2 of a streak, weekly card unanswered: the streak offer leads.
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: false, endedStreak: nil,
                                   showsStreakOffer: true, showsWeeklyCard: true) == .streakReminder)
        // "Remind me" or "Not now": the offer is handled, and the weekly card,
        // still eligible, waits for another visit.
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: true, endedStreak: nil,
                                   showsStreakOffer: false, showsWeeklyCard: true) == nil)
        // Dismissing the ended-streak line: the same.
        #expect(HomeNotice.resolve(quiet: false, answeredThisVisit: true, endedStreak: nil,
                                   showsStreakOffer: false, showsWeeklyCard: true) == nil)
        // And after "Remind me" turned the daily reminder on, the weekly card
        // isn't offered on any visit.
        #expect(!ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: true, handled: false,
                                         onboardingComplete: true, hasFinishedLesson: true, permission: .allowed))
    }

    private func lapse(
        showing: StreakStore.EndedStreak? = nil,
        ended: StreakStore.EndedStreak?,
        seedConfirmed: Bool = true,
        answered: Bool = false,
        track: CurriculumTrack = .deepDive,
        store: ReminderCardStore,
        daysAfter: Double = 1
    ) -> StreakStore.EndedStreak? {
        HomeNotice.lapseForVisit(
            showing: showing, ended: ended, seedConfirmed: seedConfirmed, answeredThisVisit: answered,
            track: track, store: store,
            now: (ended ?? self.ended).lapsedAt.addingTimeInterval(daysAfter * 86_400)
        )
    }

    @Test("An ended streak's line shows on one Home visit, on the Deep dive only")
    func lapseOncePerLapse() {
        let store = ReminderCardStore(defaults: freshDefaults("notice.lapse"))
        #expect(lapse(ended: ended, store: store) == ended)
        // Basics has no streak, so no line about one ending.
        #expect(lapse(ended: ended, track: .basics, store: store) == nil)
        // No ended streak (alive, in its grace day, or one day long).
        #expect(lapse(ended: nil, store: store) == nil)

        store.markLapseNoticeShown(ended.lapsedAt)
        #expect(lapse(ended: ended, store: store) == nil)
        // A later streak that ends gets its own line.
        let next = StreakStore.EndedStreak(days: 3, lapsedAt: ended.lapsedAt.addingTimeInterval(20 * 86_400))
        #expect(lapse(ended: next, store: store) == next)

        let quiet = ReminderCardStore(defaults: freshDefaults("notice.quiet"))
        quiet.isQuiet = true
        #expect(lapse(ended: ended, store: quiet) == nil)
    }

    @Test("The line waits for a recent server seed: a failed chat turn may have kept the streak alive")
    func lapseWaitsForSeed() {
        let store = ReminderCardStore(defaults: freshDefaults("notice.seed"))
        #expect(lapse(ended: ended, seedConfirmed: false, store: store) == nil)
        #expect(lapse(ended: ended, seedConfirmed: true, store: store) == ended)
    }

    @Test("A line on screen stays while the streak is still ended, and goes if a seed finds it alive")
    func lapseShowingKeepsOrDrops() {
        let store = ReminderCardStore(defaults: freshDefaults("notice.showing"))
        store.markLapseNoticeShown(ended.lapsedAt)
        // Recorded as shown when it appeared; re-deciding doesn't hide it,
        // even before the next foreground's seed.
        #expect(lapse(showing: ended, ended: ended, seedConfirmed: false, store: store) == ended)
        // The seed says the server's streak moved on (alive again).
        #expect(lapse(showing: ended, ended: nil, store: store) == nil)
    }

    @Test("No line after another card was answered on this visit")
    func lapseAfterAnswer() {
        let store = ReminderCardStore(defaults: freshDefaults("notice.answered"))
        #expect(lapse(ended: ended, answered: true, store: store) == nil)
        #expect(!store.hasShownLapseNotice(ended.lapsedAt))
    }

    @Test("Only a recent lapse gets a line: one from weeks ago (say, before an update) doesn't")
    func lapseRecentOnly() {
        let store = ReminderCardStore(defaults: freshDefaults("notice.recent"))
        #expect(lapse(ended: ended, store: store, daysAfter: 0) == ended)
        #expect(lapse(ended: ended, store: store, daysAfter: 6.9) == ended)
        #expect(lapse(ended: ended, store: store, daysAfter: 7) == nil)
        #expect(lapse(ended: ended, store: store, daysAfter: 60) == nil)
    }

    @Test("A seed counts as recent for a quarter hour")
    func seedPolicy() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!StreakSeedPolicy.isConfirmed(seededAt: nil, now: now))
        #expect(StreakSeedPolicy.isConfirmed(seededAt: now, now: now))
        #expect(StreakSeedPolicy.isConfirmed(seededAt: now.addingTimeInterval(-14 * 60), now: now))
        #expect(!StreakSeedPolicy.isConfirmed(seededAt: now.addingTimeInterval(-15 * 60), now: now))
        // A clock moved back doesn't make an old seed look new.
        #expect(!StreakSeedPolicy.isConfirmed(seededAt: now.addingTimeInterval(60), now: now))
    }

    @Test("The words: warm, short, no guilt")
    func copy() {
        let line = HomeNotice.streakEnded(days: 5)
        #expect(line.title == "Your 5-day streak ended. Start a new one today?")
        #expect(line.detail == nil)
        #expect(line.acceptTitle == nil)
        #expect(HomeNotice.streakReminder.title == "Want Merc to help you keep your streak going?")
        #expect(HomeNotice.streakReminder.detail
                == "One reminder a day, only while you have a streak. You can change the time in Progress.")
        #expect(HomeNotice.streakReminder.acceptTitle == "Remind me")
        // The weekly card keeps its words and its UI-test identifiers.
        #expect(HomeNotice.weeklyReminders.title == "Want Merc to remind you twice a week?")
        #expect(HomeNotice.weeklyReminders.identifier == "home.reminderCard")
        for notice in [line, .streakReminder, .weeklyReminders] {
            let words = (notice.title + " " + (notice.detail ?? "")).lowercased()
            for guilt in ["lost", "broke", "miss", "fail", "don't let", "!"] {
                #expect(!words.contains(guilt), "\(notice): \(guilt)")
            }
        }
    }
}
