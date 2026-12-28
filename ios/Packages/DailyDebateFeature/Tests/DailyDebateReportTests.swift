import Testing
import Foundation
import NetworkingKit
@testable import DailyDebateFeature

/// "Report response" on Merc's lines (App Store Guideline 1.2).
@MainActor
@Suite("Reporting a line in Daily Debate")
struct DailyDebateReportTests {

    func game(_ reporting: FakeReporting?) async -> (DailyDebateGameModel, DailyDebateCenter) {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today(attempt: Fixture.attempt(tiles: [.green, .gray])))])
        let center = Fixture.center(api, reporting: reporting)
        await center.activate(true)
        let game = center.makeGame(.today)
        await game.load()
        return (game, center)
    }

    @Test("A rebuttal goes with its reason, the argument it answered, and Daily Debate as the mode")
    func rebuttal() async throws {
        let reporting = FakeReporting()
        let (game, _) = await game(reporting)
        let round = try #require(game.attempt?.rounds.last)
        let outcome = await game.report(DailyDebateReportable(round.rebuttal, answering: round.argument),
                                        reason: .harmful)
        #expect(outcome == .sent)
        let sent = try #require(await reporting.sent.first)
        #expect(sent.content == "reb")
        #expect(sent.reason == .harmful)
        #expect(sent.userMessage == "arg 2")
        #expect(sent.sessionId == "session-under-test")
        // The server's schema is strict: only `chat` or `lesson`, and a mode
        // of at most 32 characters.
        #expect(sent.context.surface == "chat")
        #expect(sent.context.mode == "daily_debate")
        #expect(sent.context.lessonId == nil)
    }

    @Test("The opener has no argument before it")
    func opener() async throws {
        let reporting = FakeReporting()
        let (game, _) = await game(reporting)
        let opener = try #require(game.opener)
        #expect(await game.report(DailyDebateReportable(opener), reason: .wrong) == .sent)
        let sent = try #require(await reporting.sent.first)
        #expect(sent.content == "MERC ARGUES AGAINST")
        #expect(sent.userMessage == nil)
    }

    @Test("A failure says why, never \"Reported\"")
    func failure() async {
        let (game, _) = await game(FakeReporting(failure: .offline))
        #expect(await game.report(DailyDebateReportable("reb"), reason: .other)
            == .failed("You're offline. Reconnect and try again."))
    }

    @Test("Nothing is sent once the game is stopped (Delete my data), or with nowhere to send it")
    func stopped() async {
        let reporting = FakeReporting()
        let (stoppedGame, center) = await game(reporting)
        center.stopGames()
        #expect(await stoppedGame.report(DailyDebateReportable("reb"), reason: .other)
            == .failed("Reporting isn't available right now."))
        #expect(await reporting.sent.isEmpty)

        let (unwired, _) = await game(nil)
        #expect(await unwired.report(DailyDebateReportable("reb"), reason: .other)
            == .failed("Reporting isn't available right now."))
    }
}
