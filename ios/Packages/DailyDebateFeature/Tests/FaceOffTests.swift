import Testing
import Foundation
import NetworkingKit
import PersistenceKit
#if os(macOS)
import SwiftUI
#endif
@testable import DailyDebateFeature

/// The website's face-off in the app: its words, its notes, and what a
/// failed start or an earlier debate does.
@Suite("Daily Debate face-off")
@MainActor
struct FaceOffTests {
    typealias Copy = DailyDebateCopy

    @Test("Mars has every line: the opponent is never called Merc")
    func marsEverywhere() {
        let failures: [DailyDebateFailure] = [
            .transport(.offline), .transport(.timeout), .transport(.connectionLost), .transport(.server(status: 500)),
            .restarting(retryAfter: 1), .busy(retryAfter: 1), .inFlight(retryAfter: 1), .disabled, .closed(attempt: nil),
        ]
        var lines = failures.flatMap {
            [$0.userMessage, Copy.roundError($0, fallback: $0.userMessage), Copy.startError($0, fallback: $0.userMessage)]
        }
        lines += DailyDebateSide.allCases.flatMap { [Copy.sideHint($0), Copy.sidePicked($0), Copy.sidesLine(student: $0)] }
        lines += [Copy.intro, Copy.introNumbered, Copy.pickSidePrompt, Copy.restarting, Copy.restingFallback,
                  Copy.sendHint, Copy.thinking, Copy.slow, Copy.shareImageTitle(number: 7, score: 73)]
        for line in lines {
            #expect(!line.split { !$0.isLetter }.contains("Merc"), "\(line)")
        }
        #expect(Copy.opponent == "Mars")
        #expect(Copy.sidePicked(.for) == "You picked For. Mars argues Against.")
    }

    @Test("The counter turns gold at 360, and VoiceOver hears 50 left, 20 left and the limit, once each")
    func counter() {
        #expect(!Copy.isNearLimit(359, of: 400))
        #expect(Copy.isNearLimit(360, of: 400))
        #expect(Copy.limitAnnouncement(from: 348, to: 349, of: 400) == nil)
        #expect(Copy.limitAnnouncement(from: 349, to: 350, of: 400) == "50 characters left.")
        #expect(Copy.limitAnnouncement(from: 350, to: 351, of: 400) == nil)
        #expect(Copy.limitAnnouncement(from: 351, to: 380, of: 400) == "20 characters left.")
        #expect(Copy.limitAnnouncement(from: 380, to: 400, of: 400) == "Character limit reached.")
        // A paste over every mark says one thing; deleting says nothing.
        #expect(Copy.limitAnnouncement(from: 0, to: 400, of: 400) == "Character limit reached.")
        #expect(Copy.limitAnnouncement(from: 400, to: 10, of: 400) == nil)
    }

    @Test("A title that ends its own sentence gets no second full stop")
    func unfinished() {
        #expect(Copy.unfinished(7, title: "Homework should be optional.")
                == "You didn't finish Daily Debate #7: “Homework should be optional.”")
        #expect(Copy.unfinished(7, title: "Is it fair") == "You didn't finish Daily Debate #7: “Is it fair”.")
        #expect(Copy.unfinished(7, title: nil) == "You didn't finish Daily Debate #7.")
    }

    @Test("Each reason not to play has its own title, and only the ones that can pass offer Try again")
    func notes() {
        func blocked(_ failure: DailyDebateFailure?, _ today: DailyDebateToday? = nil) -> DebateNote {
            .blocked(message: "server words", failure: failure, today: today)
        }
        #expect(blocked(.resting(message: "rest", streakSafe: true)).title == "Daily Debate is resting")
        #expect(blocked(.resting(message: "rest", streakSafe: true)).words == "rest")
        #expect(blocked(.dailyLimit(message: "full")).title == "Full for today")
        #expect(blocked(nil, Fixture.today(canStart: false)).title == "Come back tomorrow")
        #expect(blocked(nil, Fixture.today(canStart: false)).clock == "Next debate in")
        #expect(blocked(nil, nil).title == "server words")
        #expect(!blocked(.disabled).canRetry)
        // Midnight passed on the picker: Try again brings the new topic.
        #expect(blocked(.notLive(todayNumber: 15)).canRetry)
        #expect(!blocked(.dailyLimit(message: "full")).canRetry)

        func failed(_ failure: DailyDebateFailure?, _ today: DailyDebateToday? = nil) -> DebateNote {
            .failed(message: "server words", failure: failure, today: today)
        }
        #expect(failed(.transport(.offline)).title == "You're offline")
        #expect(failed(.transport(.server(status: 500))).title == "Couldn't load today's debate")
        #expect(failed(.restarting(retryAfter: 1)).title == "Mercurius is restarting")
        #expect(failed(.restarting(retryAfter: 1)).retriesItself)
        #expect(!failed(.transport(.offline)).retriesItself)
        #expect(failed(.transport(.offline)).canRetry)
    }

    @Test("An earlier debate left open can be finished while today's can't be played")
    func finishWhileResting() async throws {
        let api = FakeDebating()
        let open = DailyDebateOpenAttempt(puzzleNumber: 13, title: "Old.", side: .against, tiles: [.green], nextRound: 2)
        await api.script(today: [.success(Fixture.today(open: open, canStart: false, available: false, reason: "resting",
                                                        message: "rest"))],
                         start: [.success(.init(attempt: Fixture.attempt(side: .against, tiles: [.green]),
                                                puzzle: Fixture.puzzle, resumed: true, closedPuzzles: []))])
        let center = Fixture.center(api)
        await center.activate(true)
        #expect(DebateNote.blocked(message: "rest", failure: nil, today: center.today).finish == 13)
        let game = center.makeGame(.today)
        await game.load()
        await game.finishOpenAttempt()
        let starts = await api.sentStarts
        #expect(starts.count == 1)
        #expect(starts.first?.number == 13)
        #expect(starts.first?.side == .against)
        #expect(game.stage == .debating)
    }

    @Test("A start that failed can be sent again from the same screen, one request a press")
    func startAgain() async throws {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today())],
                         start: [.failure(.transport(.connectionLost)),
                                 .success(.init(attempt: Fixture.attempt(), puzzle: Fixture.puzzle, resumed: false,
                                                closedPuzzles: []))])
        let center = Fixture.center(api)
        await center.activate(true)
        let game = center.makeGame(.today)
        await game.load()
        #expect(await api.sentStarts.isEmpty, "picking and loading send no start")
        await game.choose(.for)
        #expect(game.failure == .transport(.connectionLost))
        #expect(game.puzzle != nil, "the topic is still there to pick from")
        #expect(game.mayHaveStarted, "the server may have the side already, so it can't change")
        #expect(Copy.startError(game.failure, fallback: "") == "Couldn't reach Mars. Check your connection and try again.")
        await game.choose(.for)
        #expect(await api.sentStarts.count == 2)
        #expect(await api.todayCalls == 1)
        #expect(game.failure == nil)
        #expect(!game.mayHaveStarted)
        #expect(game.stage == .debating)
    }

    @Test("A start that never left the phone leaves the side open")
    func startOffline() async throws {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today())], start: [.failure(.transport(.offline))])
        let center = Fixture.center(api)
        await center.activate(true)
        let game = center.makeGame(.today)
        await game.load()
        await game.choose(.for)
        #expect(game.stage != .pickSide)
        #expect(!game.mayHaveStarted)
    }

    @Test("The line under the title says which debate a rematch goes back to")
    func introLine() {
        let rematch = DailyDebatePuzzle(number: 68, topicId: "t", title: "T.", teaser: "", rematch: true, rematchOf: 8,
                                        opening: .init(for: "f", against: "a"))
        #expect(Copy.introLine(rematch) == "Rematch of #8")
        #expect(Copy.introLine(Fixture.puzzle) == "Five rounds against Mars.")
        #expect(Copy.introLine(nil) == "One topic a day. Five rounds against Mars.")
    }

    @Test("A busy server says to wait, not to send again")
    func busy() {
        let busy = DailyDebateFailure.busy(retryAfter: 60)
        #expect(Copy.roundError(busy, fallback: busy.userMessage) == "Mars is busy right now. Try again in a minute.")
    }

    @Test("The halves stand side by side from 900 points; words keep to a column on an iPad")
    func page() {
        #expect(!FaceOffPage(width: 899, height: 800).isWide)
        #expect(FaceOffPage(width: 900, height: 800).isWide)
        #expect(FaceOffPage(width: 320, height: 500).margin == 16)
        #expect(FaceOffPage(width: 820, height: 1100).margin == 90)
        #expect(FaceOffPage(width: 1400, height: 900).margin == 124)
    }

    @Test("The share image is the website's 1080 by 1350, whatever the score")
    func shareImageSize() throws {
        for score in [0, 73, 100] {
            let png = try #require(DailyDebateShareCard(number: 7, tiles: [.green, .yellow, .gray, .green, .green],
                                                        score: score, streak: 0).pngData())
            // Width and height, from the PNG's own header.
            #expect(Array(png[16..<24]) == [0, 0, 0x04, 0x38, 0, 0, 0x05, 0x46])
        }
    }

    #if os(macOS)
    @Test("VoiceOver hears that a send failed, once each time, and each round's verdict")
    func spoken() async {
        let api = FakeDebating()
        await api.script(today: [.success(Fixture.today(attempt: Fixture.attempt()))],
                         round: [.failure(.busy(retryAfter: 60)), .failure(.busy(retryAfter: 60)),
                                 .success(Fixture.scored(round: 1, tile: .green, tilesSoFar: [])),
                                 .failure(.roundLimit(message: "No more today."))])
        await api.setRoundDelay(.milliseconds(120))
        let center = Fixture.center(api)
        await center.activate(true)
        let game = center.makeGame(.today)
        await game.load()
        game.autoResends = 0

        var said: [String] = []
        let page = DebatePlay(model: game, page: FaceOffPage(width: 700, height: 800), isKeyboardUp: false,
                              hasJustStarted: false, onSeeResult: {}, onReport: { _, _ in },
                              say: { said.append(String($0.characters)) })
        // The real screen, in a window that is never shown.
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 700, height: 800), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: page)
        defer { window.close() }
        func settle() async {
            for _ in 0..<30 {
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await settle()
        for line in ["Mars is busy right now. Try again in a minute.", "Mars is busy right now. Try again in a minute.",
                     "Round 1 of 5: green, strong. Reason 1", "No more today."] {
            said = []
            game.draft = "Because it is fair."
            await game.send()
            await settle()
            #expect(said.filter { $0 == line }.count == 1, "\(said)")
        }
    }
    #endif
}
