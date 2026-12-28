import Testing
import Foundation
import NetworkingKit
@testable import DailyDebateFeature

@Suite("Daily Debate share")
struct DailyDebateShareTests {

    @Test("The brief's row, exactly")
    func exactText() {
        let text = DailyDebateShare.text(number: 14, tiles: [.green, .yellow, .green, .gray, .green], score: 73,
                                         streak: 6)
        #expect(text == "Mercurius Daily Debate #14\n🟩🟨🟩⬜🟩  73/100\n🔥 6 day streak\nhttps://trymercurius.com/get")
    }

    @Test("No streak line at 0; singular at 1")
    func streakLine() {
        let none = DailyDebateShare.text(number: 1, tiles: [.gray, .gray, .gray, .gray, .gray], score: 0, streak: 0)
        #expect(!none.contains("🔥"))
        #expect(none.split(separator: "\n").count == 3)
        let one = DailyDebateShare.text(number: 2, tiles: [.green, .green, .green, .green, .green], score: 100,
                                        streak: 1)
        #expect(one.contains("🔥 1 day streak"))
    }

    @Test("The link has no query string or anything identifying")
    func link() {
        #expect(DailyDebateShare.getURL.query == nil)
        #expect(DailyDebateShare.getURL.absoluteString == "https://trymercurius.com/get")
    }

    @Test("Never the side, the topic or anything the student wrote")
    @MainActor
    func neverLeaks() async {
        let api = FakeDebating()
        let center = Fixture.center(api)
        let tiles: [DailyDebateTile] = [.green, .yellow, .green, .gray, .green]
        var attempt = Fixture.attempt(side: .against, tiles: tiles, status: .complete, score: 73)
        attempt.rounds = attempt.rounds.map {
            DailyDebateRound(round: $0.round, argument: "MY SECRET ARGUMENT \($0.round)", rebuttal: "REBUTTAL",
                             tile: $0.tile, reason: "REASON")
        }
        await api.script(today: [.success(Fixture.today(attempt: attempt, canStart: false))])
        await center.activate(true)
        let model = center.makeGame(.today)
        await model.load()
        let text = try! #require(model.shareText)
        for forbidden in ["against", "Against", "For", " for ", Fixture.puzzle.title, Fixture.puzzle.teaser,
                          Fixture.puzzle.topicId, "SECRET", "REBUTTAL", "REASON", "MERC ARGUES"] {
            #expect(!text.contains(forbidden), "share text contains \(forbidden)")
        }
    }

    @Test("The share picture renders at 1080×1350")
    @MainActor
    func imageSize() throws {
        let card = DailyDebateShareCard(number: 14, tiles: [.green, .yellow, .green, .gray, .green], score: 73,
                                        streak: 6)
        let png = try #require(card.pngData())
        // PNG IHDR: width and height, big-endian, at bytes 16..<24.
        let bytes = [UInt8](png)
        let width = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }
        let height = bytes[20..<24].reduce(0) { $0 << 8 | Int($1) }
        #expect(width == 1080)
        #expect(height == 1350)
    }

    @Test("Countdown wording")
    func countdown() {
        #expect(DailyDebateCountdown.line(seconds: 20530) == "Next debate in 05:42:10")
        #expect(DailyDebateCountdown.line(seconds: nil) == "Next debate at midnight")
        #expect(DailyDebateCountdown.spoken(seconds: 20530) == "Next debate in 5 hours, 42 minutes")
        #expect(DailyDebateCountdown.spoken(seconds: 59) == "Next debate in 0 minutes")
        #expect(DailyDebateCountdown.clock(-5) == "00:00:00")
    }
}
