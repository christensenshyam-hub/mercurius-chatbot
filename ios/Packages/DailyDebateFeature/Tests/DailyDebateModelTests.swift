import Testing
import Foundation
import NetworkingKit
import PersistenceKit
@testable import DailyDebateFeature

@MainActor
@Suite("Daily Debate center")
struct DailyDebateCenterTests {

    @Test("No network before activation (consent); activation loads and shows the card")
    func activation() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today())])
        let center = Fixture.center(api)
        await center.refresh()
        #expect(await api.todayCalls == 0)
        #expect(!center.isVisible)
        await center.activate(true)
        #expect(await api.todayCalls == 1)
        #expect(await api.zones == ["America/Chicago"])
        #expect(center.isVisible)
        #expect(center.card.content == .unplayed(number: 14, teaser: Fixture.puzzle.teaser, rematch: false))
    }

    @Test("A game opened during the first load waits for it instead of failing")
    func refreshJoinsInFlightLoad() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today())])
        await api.setTodayDelay(.milliseconds(200))
        let center = Fixture.center(api)
        let activation = Task { await center.activate(true) }
        try? await Task.sleep(for: .milliseconds(20))
        let game = center.makeGame(.today)
        await game.load()
        await activation.value
        #expect(await api.todayCalls == 1)
        #expect(game.stage == .pickSide)
    }

    @Test("Off on the server: hidden, and the cached copy goes")
    func disabled() async {
        let api = FakeDebating()
        let store = Fixture.store()
        store.save(Fixture.today())
        await api.script(today: [.success(.disabled)])
        let center = Fixture.center(api, store: store)
        await center.activate(true)
        #expect(!center.isVisible)
        #expect(store.cachedToday == nil)
    }

    @Test("Offline at launch: the cached card with Play off")
    func offlineCached() async {
        let api = FakeDebating()
        let store = Fixture.store()
        store.save(Fixture.today())
        let center = Fixture.center(api, store: store)
        await center.activate(true)
        #expect(center.card.isOffline)
        #expect(center.isVisible)
    }

    @Test("The countdown runs on the monotonic clock from nextInSec")
    func countdown() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today(nextInSec: 100))])
        let center = Fixture.center(api)
        await center.activate(true)
        let now = ContinuousClock.now
        let left = center.secondsUntilNext(at: now) ?? -1
        #expect((99...100).contains(left))
        #expect(center.secondsUntilNext(at: now.advanced(by: .seconds(40))).map { (59...60).contains($0) } == true)
        #expect(center.secondsUntilNext(at: now.advanced(by: .seconds(500))) == 0)
    }

    @Test("Share usage counts is off: no count goes out")
    func countsSwitchedOff() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today())])
        let center = Fixture.center(api, mayCount: { false })
        await center.activate(true)
        center.noteCardShown()
        center.noteShared()
        center.noteReminderOptIn()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.tallies.isEmpty)
    }

    @Test("Viewed counts once per foreground")
    func viewedTally() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today()), .success(Fixture.today())])
        let center = Fixture.center(api)
        await center.activate(true)
        center.noteCardShown()
        center.noteCardShown()
        await center.foreground()
        center.noteCardShown()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.tallies == [.viewed, .viewed])
    }

    @Test("Delete my data clears the live state, the cache and the drafts")
    func reset() async {
        let api = FakeDebating()
        let store = Fixture.store()
        await api.script(today: [.success(Fixture.today())])
        let center = Fixture.center(api, store: store)
        await center.activate(true)
        store.setDraft("half an argument", puzzle: 14, round: 1)
        center.reset()
        #expect(center.today == nil)
        #expect(store.cachedToday == nil)
        #expect(store.draft(puzzle: 14, round: 1) == "")
        #expect(!center.isVisible)
    }

    @Test("Delete my data with consent kept loads today's debate again under the new identity")
    func resetReloads() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today()), .success(Fixture.today())])
        let center = Fixture.center(api)
        await center.activate(true)
        center.reset()
        #expect(!center.isVisible)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.todayCalls == 2)
        #expect(center.isVisible)
    }

    @Test("Withdrawing consent right after the reset stops its reload")
    func resetThenWithdraw() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today()), .success(Fixture.today())])
        let center = Fixture.center(api)
        await center.activate(true)
        center.reset()
        center.deactivate()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.todayCalls == 1)
        #expect(!center.isVisible)
    }

    @Test("A card left on screen through the background counts viewed again on foreground")
    func viewedOnForegroundWhileShown() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today()), .success(Fixture.today())])
        let center = Fixture.center(api)
        await center.activate(true)
        center.cardVisibilityChanged(true)
        await center.foreground()
        center.cardVisibilityChanged(false)
        await center.foreground()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.tallies == [.viewed, .viewed])
    }

    @Test("The bar button counts each foreground it is on screen for, whatever the Home card does")
    func viewedFromEntry() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today()), .success(Fixture.today())])
        let center = Fixture.center(api)
        await center.activate(true)
        center.cardVisibilityChanged(true)
        center.entryVisibilityChanged(true)
        center.cardVisibilityChanged(false)
        await center.foreground()
        center.entryVisibilityChanged(false)
        await center.foreground()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await api.tallies == [.viewed, .viewed])
    }
}

@MainActor
@Suite("Daily Debate game")
struct DailyDebateGameTests {

    func game(_ api: FakeDebating, today: DailyDebateToday = Fixture.today(),
              target: DailyDebateTarget = .today, store: DailyDebateStore? = nil) async -> DailyDebateGameModel {
        await api.script(today: [.success(today)])
        let center = Fixture.center(api, store: store)
        await center.activate(true)
        let model = center.makeGame(target)
        model.sleep = { _ in }
        await model.load()
        return model
    }

    @Test("A new debate starts on the side pick; the opener is Merc's other side")
    func pickSide() async {
        let api = FakeDebating()
        let model = await game(api)
        #expect(model.stage == .pickSide)
        await api.script(start: [.success(.init(attempt: Fixture.attempt(side: .for), puzzle: Fixture.puzzle,
                                                resumed: false))])
        await model.choose(.for)
        #expect(model.stage == .debating)
        #expect(model.studentSide == .for)
        #expect(model.opener == "MERC ARGUES AGAINST")
        #expect(model.nextRound == 1)
        #expect(await api.sentStarts.map(\.side) == [.for])
    }

    @Test("Five rounds to the result; drafts clear as rounds land")
    func fullDebate() async {
        let api = FakeDebating()
        let store = Fixture.store()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false), store: store)
        #expect(model.stage == .debating)
        let tiles: [DailyDebateTile] = [.green, .yellow, .green, .gray, .green]
        for (index, tile) in tiles.enumerated() {
            await api.script(round: [.success(Fixture.scored(round: index + 1, tile: tile,
                                                             tilesSoFar: Array(tiles.prefix(index))))])
            model.draft = "  Argument \(index + 1) because reasons  "
            #expect(store.draft(puzzle: 14, round: index + 1).hasPrefix("  Argument"))
            await model.send()
            #expect(model.revealedRound == index + 1)
            #expect(store.draft(puzzle: 14, round: index + 1) == "")
        }
        #expect(await api.sentRounds.map(\.argument).first == "Argument 1 because reasons")
        #expect(model.tiles == tiles)
        #expect(model.attempt?.status == .complete)
        #expect(model.attempt?.score == 73)
        #expect(model.currentStreak == 7)
        #expect(model.draft.isEmpty)
        model.showResult()
        #expect(model.stage == .result)
        #expect(model.shareText == """
            Mercurius Daily Debate #14
            🟩🟨🟩⬜🟩  73/100
            🔥 7 day streak
            https://trymercurius.com/get
            """)
    }

    @Test("Resume after a force-quit: the server's round and the saved draft")
    func resume() async {
        let api = FakeDebating()
        let store = Fixture.store()
        store.setDraft("half-typed", puzzle: 14, round: 3)
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(tiles: [.green, .yellow]),
                                                         canStart: false), store: store)
        #expect(model.stage == .debating)
        #expect(model.nextRound == 3)
        #expect(model.draft == "half-typed")
        #expect(model.attempt?.rounds.count == 2)
    }

    @Test("A finished debate reopens on its result")
    func reopenFinished() async {
        let api = FakeDebating()
        let tiles: [DailyDebateTile] = [.green, .green, .green, .green, .green]
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(tiles: tiles, status: .complete,
                                                                                  score: 100), canStart: false))
        #expect(model.stage == .result)
        #expect(model.shareText?.contains("100/100") == true)
    }

    @Test("Finish #N resumes the earlier debate through an idempotent start, with its own side")
    func finishEarlier() async {
        let api = FakeDebating()
        let earlier = DailyDebateAttempt(puzzleNumber: 13, side: .against, tiles: [.yellow], nextRound: 2,
                                         rounds: [DailyDebateRound(round: 1, argument: "a", rebuttal: "r",
                                                                   tile: .yellow, reason: "why")])
        await api.script(start: [.success(.init(attempt: earlier, puzzle: Fixture.puzzle, resumed: true))])
        let model = await game(api, target: .earlier(puzzleNumber: 13, side: .against))
        #expect(model.stage == .debating)
        #expect(await api.sentStarts.map(\.number) == [13])
        #expect(await api.sentStarts.map(\.side) == [.against])
        #expect(model.nextRound == 2)
    }

    @Test("A timeout resends the same round by itself; offline keeps the draft and offers Retry")
    func resends() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await api.script(round: [.failure(.transport(.timeout)), .failure(.inFlight(retryAfter: 3)),
                                 .success(Fixture.scored(round: 1, tile: .green, tilesSoFar: []))])
        model.draft = "Because it is fair."
        await model.send()
        #expect(await api.sentRounds.map(\.round) == [1, 1, 1])
        #expect(model.tiles == [.green])
        #expect(model.sendError == nil)

        model.draft = "Round two words."
        await model.send()   // nothing scripted: offline
        #expect(model.sendError != nil)
        #expect(model.draft == "Round two words.")
        #expect(model.nextRound == 2)
        #expect(!model.isSending)
    }

    @Test("Crisis: support sheet, round not used, draft cleared")
    func crisis() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await api.script(round: [.success(.crisis(message: "SERVER CRISIS COPY", round: 1))])
        model.draft = "something worrying"
        await model.send()
        #expect(model.crisisMessage == "SERVER CRISIS COPY")
        #expect(model.nextRound == 1)
        #expect(model.draft.isEmpty)
    }

    @Test("Under 13 mid-debate (D9): the server's copy, the app's stop, and the debate's messages forgotten")
    func under13() async {
        let api = FakeDebating()
        let store = Fixture.store()
        let block = FakeAgeBlock()
        await api.script(today: [.success(Fixture.today(attempt: Fixture.attempt(tiles: [.green]), canStart: false))])
        let center = Fixture.center(api, store: store, ageBlock: block)
        await center.activate(true)
        let model = center.makeGame(.today)
        model.sleep = { _ in }
        await model.load()
        #expect(model.stage == .debating)
        #expect(center.isVisible)
        store.setDraft("a later round's draft", puzzle: 14, round: 3)
        store.setDraft("another debate's draft", puzzle: 13, round: 2)

        await api.script(round: [.success(.under13(message: "Made for 13 and up", round: 2))])
        model.draft = "I'm 12"
        await model.send()

        // The server's under-13 copy in place of the debate (no new wording).
        #expect(model.stage == .blocked(message: "Made for 13 and up"))
        #expect(model.notice == nil)
        // The app's under-13 stop is up: no card, no entry, no request.
        #expect(block.records == 1)
        #expect(center.isAgeBlocked)
        #expect(!center.isVisible)
        // What the device held of the debate's messages is gone; the tiles
        // stay, as on the server (API.md §5.3).
        #expect(model.attempt?.rounds.isEmpty == true)
        #expect(model.tiles == [.green])
        #expect(model.draft.isEmpty)
        #expect(store.draft(puzzle: 14, round: 2).isEmpty)
        #expect(store.draft(puzzle: 14, round: 3).isEmpty)
        #expect(store.draft(puzzle: 13, round: 2) == "another debate's draft")
        #expect(store.cachedToday?.attempt?.rounds.isEmpty == true)
        #expect(store.cachedToday?.attempt?.tiles == [.green])
        #expect(center.today?.attempt?.rounds.isEmpty == true)
        #expect(await api.sentRounds.map(\.round) == [2])

        let calls = await api.todayCalls
        await center.refresh()
        await center.foreground()
        #expect(await api.todayCalls == calls)
        await model.retryLoad()
        #expect(model.stage == .blocked(message: DailyDebateFailure.under13Fallback))
        #expect(await api.sentStarts.isEmpty)
    }

    @Test("The under-13 stop keeps Daily Debate shut; without it (one that isn't stored, after a relaunch), it loads again")
    func ageBlocked() async {
        let api = FakeDebating()
        let block = FakeAgeBlock(active: true)
        await api.script(today: [.success(Fixture.today())])
        let center = Fixture.center(api, ageBlock: block)
        await center.activate(true)
        #expect(await api.todayCalls == 0)
        #expect(!center.isVisible)
        let model = center.makeGame(.today)
        await model.load()
        #expect(model.stage == .blocked(message: DailyDebateFailure.under13Fallback))
        let earlier = center.makeGame(.earlier(puzzleNumber: 13, side: .for))
        await earlier.load()
        #expect(earlier.stage == .blocked(message: DailyDebateFailure.under13Fallback))
        #expect(await api.sentStarts.isEmpty)
        #expect(block.records == 0)

        block.active = false
        await center.foreground()
        #expect(await api.todayCalls == 1)
        #expect(center.isVisible)
    }

    @Test("Round limit locks the composer; closed blocks the debate")
    func limits() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await api.script(round: [.failure(.roundLimit(message: "No more today."))])
        model.draft = "One more"
        await model.send()
        #expect(model.inputLocked)
        #expect(!model.canSend)
        #expect(model.notice == "No more today.")

        let other = FakeDebating()
        let closed = await game(other, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await other.script(round: [.failure(.closed(attempt: nil))])
        closed.draft = "Late"
        await closed.send()
        #expect(closed.stage == .blocked(message: DailyDebateFailure.closed(attempt: nil).userMessage))
    }

    @Test("Out of order resyncs from the server's attempt")
    func outOfOrder() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await api.script(start: [.success(.init(attempt: Fixture.attempt(tiles: [.green]), puzzle: Fixture.puzzle,
                                                resumed: true))],
                         round: [.failure(.outOfOrder(expectedRound: 2, attempt: nil))])
        model.draft = "Words"
        await model.send()
        #expect(model.nextRound == 2)
        #expect(model.tiles == [.green])
    }

    @Test("Start refusals: not live, resting and network limits block with the server's copy")
    func startRefusals() async {
        for (failure, expected) in [
            (DailyDebateFailure.resting(message: "Resting copy", streakSafe: true), "Resting copy"),
            (.dailyLimit(message: "Network copy"), "Network copy"),
            (.notLive(todayNumber: 15), DailyDebateFailure.notLive(todayNumber: nil).userMessage),
        ] {
            let api = FakeDebating()
            let model = await game(api)
            await api.script(today: [.success(Fixture.today())], start: [.failure(failure)])
            await model.choose(.against)
            #expect(model.stage == .blocked(message: expected))
        }
        let api = FakeDebating()
        let model = await game(api)
        await model.choose(.for)   // nothing scripted: offline
        #expect(model.stage == .failed(message: DailyDebateFailure.transport(.offline).userMessage))
    }

    @Test("Earlier debate open: today's offers Finish #N first, never straight to the side pick")
    func finishFirst() async {
        let open = DailyDebateOpenAttempt(puzzleNumber: 13, title: "Earlier", side: .against, tiles: [.yellow],
                                          nextRound: 2)
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(open: open))
        #expect(model.stage == .finishFirst(open, todayNumber: 14))
        model.playTodayInstead()
        #expect(model.stage == .pickSide)
        #expect(await api.sentStarts.isEmpty)

        let other = FakeDebating()
        let finishing = await game(other, today: Fixture.today(open: open))
        let earlier = DailyDebateAttempt(puzzleNumber: 13, side: .against, tiles: [.yellow], nextRound: 2,
                                         rounds: [DailyDebateRound(round: 1, argument: "a", rebuttal: "r",
                                                                   tile: .yellow, reason: "why")])
        await other.script(start: [.success(.init(attempt: earlier, puzzle: Fixture.puzzle, resumed: true))])
        await finishing.finishEarlier()
        #expect(finishing.stage == .debating)
        #expect(await other.sentStarts.map(\.number) == [13])
        #expect(await other.sentStarts.map(\.side) == [.against])

        // Today's can't start: Finish only.
        let third = FakeDebating()
        let onlyFinish = await game(third, today: Fixture.today(open: open, canStart: false))
        #expect(onlyFinish.stage == .finishFirst(open, todayNumber: nil))
        onlyFinish.playTodayInstead()
        #expect(onlyFinish.stage == .finishFirst(open, todayNumber: nil))

        // The card's "Play #N" (chosen next to its "Finish #N") goes straight on.
        let fourth = FakeDebating()
        let chosen = await game(fourth, today: Fixture.today(open: open), target: .todayOverEarlier)
        #expect(chosen.stage == .pickSide)
    }

    @Test("Switched off since /today: a 404 disabled hides the card and the entry at once")
    func disabledOnPost() async {
        let api = FakeDebating()
        let model = await game(api)
        await api.script(start: [.failure(.disabled)])
        #expect(model.center.isVisible)
        await model.choose(.for)
        #expect(model.stage == .blocked(message: DailyDebateFailure.disabled.userMessage))
        #expect(!model.center.isVisible)

        let other = FakeDebating()
        let round = await game(other, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        await other.script(round: [.failure(.disabled)])
        round.draft = "Words"
        await round.send()
        #expect(!round.center.isVisible)
    }

    @Test("Restarting (a deploy) offers Try again, which fetches today's again")
    func restarting() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(available: false, reason: "restarting"))
        #expect(model.stage == .failed(message: DailyDebateCopy.restarting))
        await api.script(today: [.success(Fixture.today())])
        await model.retryLoad()
        #expect(model.stage == .pickSide)
        #expect(await api.todayCalls == 2)
    }

    @Test("The cap counts code points as the server does; an emoji is never split")
    func inputCapCodePoints() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        // 395 + 3 x 2 = 401 code points, though only 398 Characters.
        model.draft = String(repeating: "a", count: 395) + String(repeating: "👍🏽", count: 3)
        #expect(model.draftLength == 399)
        #expect(model.draft == String(repeating: "a", count: 395) + "👍🏽👍🏽")
        #expect(model.canSend)
        // A flag is 2 code points: one more would be 401.
        model.draft = String(repeating: "a", count: 399) + "🇺🇸"
        #expect(model.draft == String(repeating: "a", count: 399))
        #expect(DailyDebateGameModel.capped("ab👨‍👩‍👧", to: 4) == "ab")
        #expect(DailyDebateGameModel.length("👨‍👩‍👧") == 5)
    }

    @Test("Input is capped at the server's 400 characters; blank text can't be sent")
    func inputCap() async {
        let api = FakeDebating()
        let model = await game(api, today: Fixture.today(attempt: Fixture.attempt(), canStart: false))
        model.draft = String(repeating: "a", count: 450)
        #expect(model.draft.count == 400)
        #expect(model.canSend)
        model.draft = "   \n "
        #expect(!model.canSend)
    }
}

/// The session id Settings' reset swaps (a new identity).
@MainActor
final class SessionBox {
    var id = "old-session"
}

/// Delete my data while a round is on its way (the Mac's Settings window
/// opens over an open debate): nothing of the erased session goes out under
/// the new id, and no late answer lands in the new identity's card or store.
@MainActor
@Suite("Daily Debate: erasing while a round is on its way")
struct DailyDebateEraseTests {

    func setUp(_ api: FakeDebating, store: DailyDebateStore,
               box: SessionBox) async -> (DailyDebateCenter, DailyDebateGameModel) {
        await api.script(today: [.success(Fixture.today(attempt: Fixture.attempt(), canStart: false))])
        let center = DailyDebateCenter(api: api, store: store, sessionId: { box.id },
                                       timeZone: { "America/Chicago" })
        await center.activate(true)
        let model = center.makeGame(.today)
        model.sleep = { _ in }
        await model.load()
        #expect(model.stage == .debating)
        return (center, model)
    }

    /// Settings' order: `beforeErase` stops the games, the server delete,
    /// a new id, then the reset.
    func erase(_ center: DailyDebateCenter, _ box: SessionBox) {
        center.stopGames()
        box.id = "new-session"
        center.reset()
    }

    @Test("No resend or resync under the new id: the new identity's one attempt stays untaken")
    func noResendUnderNewId() async {
        let api = FakeDebating()
        let store = Fixture.store()
        let box = SessionBox()
        let (center, model) = await setUp(api, store: store, box: box)
        await api.setRoundDelay(.milliseconds(300))
        // The new identity's /today; then what would follow without the
        // stop: in_flight (an auto-resend), no_attempt (a resync), and a
        // /start that would take the new identity's attempt.
        await api.script(today: [.success(Fixture.today())],
                         start: [.success(.init(attempt: Fixture.attempt(), puzzle: Fixture.puzzle,
                                                resumed: false))],
                         round: [.failure(.inFlight(retryAfter: 1)), .failure(.noAttempt)])
        model.draft = "The erased learner's argument"
        let send = Task { await model.send() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.isSending)
        erase(center, box)
        #expect(model.isStopped)
        await send.value
        try? await Task.sleep(for: .milliseconds(100))   // the reset's reload
        #expect(await api.roundSessionIds == ["old-session"])
        #expect(await api.sentStarts.isEmpty)
        #expect(center.today?.attempt == nil)
        #expect(center.card.content == .unplayed(number: 14, teaser: Fixture.puzzle.teaser, rematch: false))
        #expect(store.cachedToday?.attempt == nil)
        #expect(store.draft(puzzle: 14, round: 1) == "")
    }

    @Test("A scored answer that lands after the reset writes nothing to the new card or store")
    func lateAnswerDropped() async {
        let api = FakeDebating()
        let store = Fixture.store()
        let box = SessionBox()
        let (center, model) = await setUp(api, store: store, box: box)
        await api.setRoundDelay(.milliseconds(300))
        await api.script(today: [.success(Fixture.today())],
                         round: [.success(Fixture.scored(round: 1, tile: .green, tilesSoFar: []))])
        model.draft = "The erased learner's argument"
        let send = Task { await model.send() }
        try? await Task.sleep(for: .milliseconds(50))
        // The reset alone (the iPhone's Settings, a consent withdrawal's
        // erase) stops the game too.
        box.id = "new-session"
        center.reset()
        await send.value
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.tiles.isEmpty)
        #expect(center.today?.attempt == nil)
        #expect(store.cachedToday?.attempt == nil)
        #expect(store.draft(puzzle: 14, round: 1) == "")
    }

    @Test("Consent withdrawn mid-round: no resend")
    func consentWithdrawn() async {
        let api = FakeDebating()
        let box = SessionBox()
        let (center, model) = await setUp(api, store: Fixture.store(), box: box)
        await api.setRoundDelay(.milliseconds(300))
        await api.script(round: [.failure(.transport(.timeout)),
                                 .success(Fixture.scored(round: 1, tile: .green, tilesSoFar: []))])
        model.draft = "Words"
        let send = Task { await model.send() }
        try? await Task.sleep(for: .milliseconds(50))
        center.deactivate()
        await send.value
        #expect(await api.roundSessionIds.count == 1)
        #expect(model.tiles.isEmpty)
    }

    @Test("A send keeps the session id it started with, resends included")
    func sessionIdPinned() async {
        let api = FakeDebating()
        let box = SessionBox()
        let (_, model) = await setUp(api, store: Fixture.store(), box: box)
        await api.setRoundDelay(.milliseconds(150))
        await api.script(round: [.failure(.transport(.timeout)),
                                 .success(Fixture.scored(round: 1, tile: .green, tilesSoFar: []))])
        model.draft = "Words"
        let send = Task { await model.send() }
        try? await Task.sleep(for: .milliseconds(50))
        box.id = "minted-meanwhile"
        await send.value
        #expect(await api.roundSessionIds == ["old-session", "old-session"])
        #expect(model.tiles == [.green])
    }

    @Test("A game made after the reset plays normally")
    func newGameAfterReset() async {
        let api = FakeDebating()
        let box = SessionBox()
        let (center, old) = await setUp(api, store: Fixture.store(), box: box)
        await api.script(today: [.success(Fixture.today(attempt: Fixture.attempt(), canStart: false))])
        erase(center, box)
        try? await Task.sleep(for: .milliseconds(50))
        let model = center.makeGame(.today)
        model.sleep = { _ in }
        await model.load()
        #expect(old.isStopped)
        #expect(!model.isStopped)
        await api.script(round: [.success(Fixture.scored(round: 1, tile: .yellow, tilesSoFar: []))])
        model.draft = "Fresh"
        await model.send()
        #expect(model.tiles == [.yellow])
        #expect(center.today?.attempt?.tiles == [.yellow])
        #expect(await api.roundSessionIds == ["new-session"])
    }
}
