import Testing
import Foundation
import Observation
import NetworkingKit
import PersistenceKit
@testable import DailyDebateFeature

/// What today means for the Daily Debate reminder, and the result screen's
/// one-time ask.
@Suite("Daily Debate reminder day")
struct DailyDebateReminderDayTests {
    typealias Day = DailyDebateReminderDay
    /// `Fixture.today`'s day.
    static let fixtureDay = "2027-01-24"

    func resolve(active: Bool = true, live: DailyDebateToday? = nil, cached: DailyDebateToday? = nil,
                 failure: DailyDebateFailure? = nil, localDay: String = fixtureDay,
                 liveIsCurrent: Bool = false) -> Day {
        Day.resolve(isActive: active, live: live, cached: cached, failure: failure, localDay: localDay,
                    liveIsCurrent: liveIsCurrent)
    }

    static let played = Fixture.today(
        attempt: Fixture.attempt(tiles: [.green, .yellow, .green, .gray, .green], status: .complete, score: 73),
        canStart: false)

    @Test("Off: switched off, not launched, or a POST said off")
    func off() {
        #expect(resolve(live: .disabled) == .off)
        #expect(resolve(live: Fixture.today(enabled: false)) == .off)
        #expect(resolve(live: DailyDebateToday(enabled: true, available: false, reason: "not_started")) == .off)
        #expect(resolve(live: Fixture.today(), failure: .disabled) == .off)
    }

    @Test("Open while today's debate can still be played (new, started, or an earlier one to finish)")
    func open() {
        #expect(resolve(live: Fixture.today()) == .open)
        #expect(resolve(live: Fixture.today(attempt: Fixture.attempt(tiles: [.green]), canStart: false)) == .open)
        let earlier = DailyDebateOpenAttempt(puzzleNumber: 13, title: nil, side: .for, tiles: [.green], nextRound: 2)
        #expect(resolve(live: Fixture.today(open: earlier)) == .open)
        // A deploy is a moment, not a day off.
        #expect(resolve(live: Fixture.today(available: false, reason: "restarting")) == .open)
        // Offline: the cached copy stands in.
        #expect(resolve(cached: Fixture.today(), failure: .transport(.offline)) == .open)
    }

    @Test("Skip today once it's played, closed for a later one, or the game is resting")
    func skipToday() {
        #expect(resolve(live: Self.played) == .skipToday)
        #expect(resolve(cached: Self.played) == .skipToday)
        #expect(resolve(live: Fixture.today(attempt: Fixture.attempt(tiles: [.green], status: .closed),
                                            canStart: false)) == .skipToday)
        #expect(resolve(live: Fixture.today(available: false, reason: "resting", message: "Back soon")) == .skipToday)
    }

    @Test("Unknown (leave reminders as they are) until the center is active and has an answer")
    func unknown() {
        // A cold launch re-plans before `activate(true)`: that pass must not
        // read as "off" and clear today's reminders.
        #expect(resolve(active: false, live: Fixture.today()) == .unknown)
        #expect(resolve(active: false, cached: Self.played) == .unknown)
        // Active, first load still on its way (or offline) with nothing cached.
        #expect(resolve() == .unknown)
        #expect(resolve(failure: .transport(.offline)) == .unknown)
        // A known "off" still wins.
        #expect(resolve(failure: .disabled) == .off)
    }

    @Test("An answer from an earlier day says nothing about today: open")
    func staleDay() {
        #expect(resolve(cached: Self.played, localDay: "2027-01-25") == .open)
        #expect(resolve(live: Self.played, localDay: "2027-01-25") == .open)
        // A cached answer stays date-checked even beside a current flag.
        #expect(resolve(cached: Self.played, localDay: "2027-01-25", liveIsCurrent: true) == .open)
    }

    @Test("A current live answer is trusted even when its day isn't the device's (zone fallback, clock)")
    func currentLiveAnswer() {
        #expect(resolve(live: Self.played, localDay: "2027-01-25", liveIsCurrent: true) == .skipToday)
        #expect(resolve(live: Fixture.today(), localDay: "2027-01-25", liveIsCurrent: true) == .open)
    }

    @Test("Day keys are in the zone the app sends the server")
    func dayKey() {
        // 2026-12-20 03:00 UTC is still the 19th in Chicago.
        let date = Date(timeIntervalSince1970: 1_797_735_600)
        #expect(Day.dayKey(date, timeZone: TimeZone(identifier: "UTC")!) == "2026-12-20")
        #expect(Day.dayKey(date, timeZone: TimeZone(identifier: "America/Chicago")!) == "2026-12-19")
    }

    @Test("The center reports its day from its live answer")
    @MainActor
    func centerDay() async throws {
        let api = FakeDebating()
        await api.script(today: [.success(Self.played)])
        let center = Fixture.center(api)
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .unknown)
        #expect(center.nextPuzzleDate == nil)
        await center.activate(true)
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .skipToday)
        // The live answer is current (an hour to its rollover): its content
        // counts even on a device whose date string differs.
        #expect(center.reminderDay(localDay: "2027-01-25") == .skipToday)
        let next = try #require(center.nextPuzzleDate)
        #expect(abs(next.timeIntervalSinceNow - 3600) < 5)
        center.deactivate()
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .unknown)
    }

    @Test("Under 13 found mid-debate (D9): the 7-day block turns the reminders off at once, and they come back when it lifts")
    @MainActor
    func ageBlockTurnsRemindersOff() async throws {
        let api = FakeDebating()
        let open = Fixture.today(attempt: Fixture.attempt(), canStart: false)
        await api.script(today: [.success(open), .success(open)])
        let block = FakeAgeBlock()
        let center = Fixture.center(api, ageBlock: block)
        await center.activate(true)
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .open)

        // Recording the block is an observed change of reminderDay, so the
        // host's onChange(of:) refreshes (and clears) the reminders.
        var changed = false
        withObservationTracking {
            _ = center.reminderDay
        } onChange: {
            changed = true
        }
        center.didSeeUnderThirteen(puzzleNumber: open.attempt?.puzzleNumber ?? 1)
        #expect(changed)
        #expect(block.records == 1)
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .off)
        #expect(center.reminderDay == .off)

        // The 7 days are up: back to what today's answer says.
        block.active = false
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .open)
    }

    @Test("A device already under the gate's block gets no Daily Debate reminder, even before an answer")
    @MainActor
    func gateBlockKeepsRemindersOff() {
        let center = Fixture.center(FakeDebating(), ageBlock: FakeAgeBlock(active: true))
        #expect(center.reminderDay(localDay: Self.fixtureDay) == .off)
    }
}

@Suite("Daily Debate reminder ask")
@MainActor
struct DailyDebateReminderAskTests {

    /// Scripted hooks that record what the ask did.
    @MainActor
    final class Hooks {
        var on = false
        var denied = false
        var grant = true
        var enabledAt: [DailyDebateReminderTime] = []
        var time = DailyDebateReminderTime(hour: 17, minute: 0)

        func make() -> DailyDebateReminderHooks {
            DailyDebateReminderHooks(
                isOn: { self.on },
                isDenied: { self.denied },
                initialTime: { self.time },
                enable: { picked in
                    self.enabledAt.append(picked)
                    if self.grant { self.on = true }
                    return self.grant
                }
            )
        }
    }

    func make(_ hooks: Hooks?, store: DailyDebateStore = Fixture.store()) async
        -> (DailyDebateReminderAsk, DailyDebateCenter, FakeDebating) {
        let api = FakeDebating()
        let center = Fixture.center(api, store: store)
        center.reminderHooks = hooks?.make()
        return (DailyDebateReminderAsk(center: center), center, api)
    }

    /// Lets the detached tally task land.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }

    @Test("Decision table: only a finished debate, once, while the reminder is off and the host wired it")
    func shows() {
        #expect(DailyDebateReminderOffer.shows(hooked: true, complete: true, answered: false, reminderOn: false))
        #expect(!DailyDebateReminderOffer.shows(hooked: false, complete: true, answered: false, reminderOn: false))
        #expect(!DailyDebateReminderOffer.shows(hooked: true, complete: false, answered: false, reminderOn: false))
        #expect(!DailyDebateReminderOffer.shows(hooked: true, complete: true, answered: true, reminderOn: false))
        #expect(!DailyDebateReminderOffer.shows(hooked: true, complete: true, answered: false, reminderOn: true))
    }

    @Test("Offered on the first finished result, at the stored time")
    func offered() async {
        let hooks = Hooks()
        hooks.time = .init(hour: 16, minute: 30)
        let (ask, _, _) = await make(hooks)
        await ask.decide(complete: true)
        #expect(ask.phase == .offered)
        #expect(ask.time == .init(hour: 16, minute: 30))
    }

    @Test("Not while the debate is still going: decided again once it's done")
    func waitsForComplete() async {
        let (ask, _, _) = await make(Hooks())
        await ask.decide(complete: false)
        #expect(ask.phase == .checking)
        await ask.decide(complete: true)
        #expect(ask.phase == .offered)
    }

    @Test("Remind me: the picked time is turned on, the ask is answered, opted_in is tallied")
    func accept() async {
        let hooks = Hooks()
        let store = Fixture.store()
        let (ask, _, api) = await make(hooks, store: store)
        await ask.decide(complete: true)
        ask.time = .init(hour: 7, minute: 45)
        await ask.accept()
        #expect(ask.phase == .set(.init(hour: 7, minute: 45)))
        #expect(hooks.enabledAt == [.init(hour: 7, minute: 45)])
        #expect(store.reminderOfferAnswered)
        await settle()
        #expect(await api.tallies == [.notificationOptedIn])
    }

    @Test("iOS says no: one line on Settings, answered, nothing tallied")
    func refused() async {
        let hooks = Hooks()
        hooks.grant = false
        let store = Fixture.store()
        let (ask, _, api) = await make(hooks, store: store)
        await ask.decide(complete: true)
        await ask.accept()
        #expect(ask.phase == .refused)
        #expect(store.reminderOfferAnswered)
        await settle()
        #expect(await api.tallies.isEmpty)
    }

    @Test("Not now: closed and never asked again")
    func decline() async {
        let store = Fixture.store()
        let (ask, center, _) = await make(Hooks(), store: store)
        await ask.decide(complete: true)
        ask.decline()
        #expect(ask.phase == .closed)
        #expect(store.reminderOfferAnswered)
        let again = DailyDebateReminderAsk(center: center)
        await again.decide(complete: true)
        #expect(again.phase == .closed)
    }

    @Test("No ask: no hooks (the Mac for now), reminder already on, or notifications refused in Settings")
    func noAsk() async {
        let (bare, _, _) = await make(nil)
        await bare.decide(complete: true)
        #expect(bare.phase == .closed)

        let on = Hooks()
        on.on = true
        let (alreadyOn, _, _) = await make(on)
        await alreadyOn.decide(complete: true)
        #expect(alreadyOn.phase == .closed)

        let denied = Hooks()
        denied.denied = true
        let store = Fixture.store()
        let (refusedInSettings, _, _) = await make(denied, store: store)
        await refusedInSettings.decide(complete: true)
        #expect(refusedInSettings.phase == .closed)
        // Not an answer: if they turn notifications back on, it can ask.
        #expect(!store.reminderOfferAnswered)
    }

    @Test("The Progress hub's switch counts as an opt-in too: tallied once, and the ask isn't shown after")
    func progressSwitch() async {
        let store = Fixture.store()
        let (_, center, api) = await make(Hooks(), store: store)
        center.noteReminderTurnedOn()
        #expect(store.reminderOfferAnswered)
        await settle()
        #expect(await api.tallies == [.notificationOptedIn])
        // Turned off later in Progress: the result screen still doesn't ask.
        let again = DailyDebateReminderAsk(center: center)
        await again.decide(complete: true)
        #expect(again.phase == .closed)
    }

    @Test("VoiceOver hears the answer when the card's buttons go away")
    func announcements() {
        typealias Card = DailyDebateReminderCard
        let five = DailyDebateReminderTime(hour: 17, minute: 0)
        #expect(Card.announcement(for: .set(five)) == Card.Copy.set(Card.format(five)))
        #expect(Card.announcement(for: .refused) == Card.Copy.refused)
        for quiet in [Card.Phase.checking, .offered, .asking, .closed] {
            #expect(Card.announcement(for: quiet) == nil)
        }
    }

    @Test("A second tap while asking does nothing")
    func noDoubleAccept() async {
        let hooks = Hooks()
        let (ask, _, _) = await make(hooks)
        await ask.decide(complete: true)
        await ask.accept()
        await ask.accept()
        ask.decline()
        #expect(hooks.enabledAt.count == 1)
        #expect(ask.phase == .set(.init(hour: 17, minute: 0)))
    }

    @Test("The card's words")
    func copy() {
        typealias Copy = DailyDebateReminderCard.Copy
        #expect(Copy.title == "Want a reminder for tomorrow's debate?")
        #expect(Copy.set("5:00 PM").contains("5:00 PM"))
        for line in [Copy.title, Copy.detail, Copy.set("5:00 PM"), Copy.refused] {
            #expect(!line.lowercased().contains("streak"))
            #expect(!line.contains("!"))
        }
    }
}
