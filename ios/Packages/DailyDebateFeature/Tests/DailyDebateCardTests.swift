import Testing
import Foundation
import NetworkingKit
@testable import DailyDebateFeature

@Suite("Daily Debate card states")
struct DailyDebateCardTests {
    typealias Card = DailyDebateCard

    func resolve(live: DailyDebateToday? = nil, cached: DailyDebateToday? = nil, loading: Bool = false,
                 failure: DailyDebateFailure? = nil) -> Card {
        Card.resolve(live: live, cached: cached, loading: loading, failure: failure)
    }

    @Test("Hidden while the server says off, before launch, or never seen on")
    func hidden() {
        #expect(resolve(live: .disabled) == .hidden)
        #expect(resolve(live: Fixture.today(enabled: false)) == .hidden)
        #expect(resolve(live: DailyDebateToday(enabled: true, available: false, reason: "not_started")) == .hidden)
        // A dark feature never shows an error card or a spinner.
        #expect(resolve(loading: true) == .hidden)
        #expect(resolve(failure: .transport(.offline)) == .hidden)
        #expect(resolve(failure: .transport(.server(status: 500))) == .hidden)
        // A POST said off.
        #expect(resolve(live: Fixture.today(), failure: .disabled) == .hidden)
    }

    @Test("Unplayed: number, teaser, Play")
    func unplayed() {
        let card = resolve(live: Fixture.today())
        #expect(card.content == .unplayed(number: 14, teaser: Fixture.puzzle.teaser, rematch: false))
        #expect(card.canPlay)
    }

    @Test("In progress shows the tiles so far; played shows tiles, score and streak")
    func progress() {
        let inProgress = resolve(live: Fixture.today(attempt: Fixture.attempt(tiles: [.green, .gray]), canStart: false))
        #expect(inProgress.content == .inProgress(number: 14, tiles: [.green, .gray]))
        let tiles: [DailyDebateTile] = [.green, .yellow, .green, .gray, .green]
        let played = resolve(live: Fixture.today(attempt: Fixture.attempt(tiles: tiles, status: .complete, score: 73),
                                                 canStart: false))
        #expect(played.content == .played(number: 14, tiles: tiles, score: 73, streak: 6))
    }

    @Test("An earlier unfinished debate comes first, then today's")
    func finishEarlier() {
        let open = DailyDebateOpenAttempt(puzzleNumber: 13, title: "Older", side: .against, tiles: [.yellow],
                                          nextRound: 2)
        #expect(resolve(live: Fixture.today(open: open)).content == .finishEarlier(open, todayNumber: 14))
        #expect(resolve(live: Fixture.today(open: open, canStart: false)).content
                == .finishEarlier(open, todayNumber: nil))
    }

    @Test("Resting shows the server's copy; restarting has its own state")
    func resting() {
        let resting = resolve(live: Fixture.today(canStart: false, available: false, reason: "resting",
                                                  message: "Mars is resting, back soon. Your streak is safe today."))
        #expect(resting.content == .resting(message: "Mars is resting, back soon. Your streak is safe today."))
        #expect(resolve(live: Fixture.today(canStart: false, available: false, reason: "restarting")).content
                == .restarting)
        // A finished debate still shows its result while resting.
        let tiles: [DailyDebateTile] = [.green, .green, .green, .green, .green]
        let done = resolve(live: Fixture.today(attempt: Fixture.attempt(tiles: tiles, status: .complete, score: 100),
                                               canStart: false, available: false, reason: "resting"))
        #expect(done.content == .played(number: 14, tiles: tiles, score: 100, streak: 6))
    }

    @Test("Offline: the cached state with Play off. Other failures: Try again")
    func offlineAndFailed() {
        let cached = Fixture.today()
        let offline = resolve(cached: cached, failure: .transport(.offline))
        #expect(offline.content == .unplayed(number: 14, teaser: Fixture.puzzle.teaser, rematch: false))
        #expect(offline.isOffline)
        #expect(!offline.canPlay)
        #expect(resolve(cached: cached, failure: .transport(.server(status: 502))).content == .failed)
        #expect(resolve(cached: cached, loading: true).content == .loading)
        // A live answer stays on screen when a later refresh fails offline.
        let live = resolve(live: cached, failure: .transport(.offline))
        #expect(live.isOffline)
        #expect(live.content == .unplayed(number: 14, teaser: Fixture.puzzle.teaser, rematch: false))
    }

    @Test("Nothing left to start today: come back tomorrow")
    func comeBackTomorrow() {
        #expect(resolve(live: Fixture.today(canStart: false)).content == .comeBackTomorrow(number: 14))
    }
}
