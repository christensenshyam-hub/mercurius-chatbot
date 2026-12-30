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

/// The white page's sizes and times (iPhone and iPad).
@Suite("Daily Debate's white page")
struct FaceOffWhiteTests {
    @Test("The score's first look keeps its order in both looks, and is shorter on white")
    func reveals() {
        let classic = DebateReveal.classic, white = DebateReveal.white
        // What the Mac and the night look have always done.
        for index in 0..<5 {
            let was: Double = 0.15 + 0.18 * Double(index)
            #expect(classic.tile(index) == was)
        }
        let others = [classic.count, classic.countLength, classic.cheers, classic.didWell, classic.tryTomorrow, classic.end]
        #expect(others == [1.15, 0.8, 1.95, 2.05, 2.15, 2.65])
        for times in [classic, white] {
            #expect(times.didWell < times.tryTomorrow)
            let last = [times.tile(4) + TileTurn.length, times.count + times.countLength, times.cheers, times.tryTomorrow + 0.3]
            #expect(last.allSatisfy { $0 < times.end }, "\(last)")
            // He cheers once the number has stopped.
            let counted: Double = times.count + times.countLength
            #expect(counted <= times.cheers + 0.001)
        }
        #expect(white.end < classic.end && white.end <= 2.1)
        #expect(ScoreStars.end < white.end)
    }

    @Test("A tile turns over once, shows its colour from halfway, and ends flat at its own size")
    func tileTurn() {
        let start = TileTurn(at: 0), end = TileTurn(at: TileTurn.length)
        #expect(start.angle == 0 && !start.showsTile && start.scale == 1)
        #expect(end.angle == 0 && end.showsTile && abs(end.scale - 1) < 0.001)
        #expect(!TileTurn(at: 0.14).showsTile && TileTurn(at: 0.16).showsTile)
        let turns = stride(from: 0, through: TileTurn.length, by: 0.01).map(TileTurn.init(at:))
        #expect(turns.allSatisfy { abs($0.angle) <= 90.001 && $0.scale >= 1 && $0.scale <= 1.1401 })
        #expect(turns.contains { $0.scale > 1.13 })
        // Before and after its time it is still.
        #expect(TileTurn(at: -1) == start && TileTurn(at: 9).angle == 0)
    }

    @Test("Twenty stars fly once and are gone")
    func stars() {
        func up(_ time: Double) -> [ScoreStars.Star] { (0..<ScoreStars.count).compactMap { ScoreStars.star($0, at: time) } }
        #expect(up(0.5).isEmpty && up(ScoreStars.end + 0.001).isEmpty)
        #expect(up(1).count == 20)
        #expect(up(1).filter(\.isGold).count == 10)
        for star in stride(from: 0.55, to: 1.65, by: 0.05).flatMap(up) {
            #expect(abs(star.x) < 190 && abs(star.y) < 140 && (0...1).contains(star.opacity))
        }
    }

    /// An iPhone SE's, a 6.1 inch and a 6.9 inch phone's and an iPad's page.
    private static let pages = [(375, 603), (390, 707), (430, 780), (820, 1100)]
        .map { FaceOffPage(width: $0.0, height: $0.1) }

    @Test("The page is one column on every size, never the two halves")
    func column() {
        for room in Self.pages + [FaceOffPage(width: 1366, height: 940)] {
            let page = WhiteFaceOff.page(room)
            #expect(page.width == min(room.width, 688) && page.height == room.height && !page.isWide)
        }
    }

    @Test("Five tiles fit the board, and shrink when only Mars's head stands there")
    func tiles() {
        let pages = Self.pages.map(WhiteFaceOff.page)
        #expect(pages.map { WhiteFaceOff.boardTile($0, standsOnFloor: true) } == [44, 58, 58, 58])
        for page in pages {
            let room = page.width - 2 * WhiteFaceOff.margin
            for tile in [WhiteFaceOff.boardTile(page, standsOnFloor: true), WhiteFaceOff.resultTile] {
                let row: CGFloat = 5 * tile + 4 * WhiteFaceOff.tileGap
                #expect(row <= room)
            }
            #expect(WhiteFaceOff.boardTile(page, standsOnFloor: false) == 34)
            // His head and a gap of 12 beside them.
            let withHead: CGFloat = 54 + 12 + 5 * 34 + 4 * WhiteFaceOff.tileGap
            #expect(withHead <= room)
        }
    }

    @Test("Mars is as tall as the words under him allow")
    func mars() {
        let pages = Self.pages.map(WhiteFaceOff.page)
        #expect(pages.map(WhiteFaceOff.pickMars) == [96, 187, 230, 230])
        #expect(pages.map(WhiteFaceOff.resultMars) == [104, 167, 220, 220])
        #expect(pages.map(WhiteFaceOff.noteMars) == [96, 150, 150, 150])
        #expect(pages.map(WhiteFaceOff.roundMars) == [112, 112, 112, 150])
    }
}
