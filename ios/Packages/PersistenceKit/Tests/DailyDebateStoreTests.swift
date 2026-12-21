import Testing
import Foundation
import NetworkingKit
@testable import PersistenceKit

@MainActor
@Suite("Daily Debate store")
struct DailyDebateStoreTests {
    func freshDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "test.dailyDebate.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    static let today = DailyDebateToday(
        enabled: true, nextInSec: 100, available: true,
        puzzle: DailyDebatePuzzle(number: 14, topicId: "t", title: "Title", teaser: "Teaser",
                                  opening: .init(for: "F", against: "A")),
        canStart: true, stats: .empty)

    @Test("The last answer survives a relaunch")
    func cachesToday() {
        let defaults = freshDefaults()
        let store = DailyDebateStore(defaults: defaults)
        store.save(Self.today)
        let again = DailyDebateStore(defaults: defaults)
        #expect(again.cachedToday == Self.today)
        #expect(again.cachedAt != nil)
    }

    @Test("An off answer clears the copy, so offline never shows a switched-off feature")
    func disabledClears() {
        let store = DailyDebateStore(defaults: freshDefaults())
        store.save(Self.today)
        store.save(.disabled)
        #expect(store.cachedToday == nil)
    }

    @Test("Under 13 mid-debate: the debate's drafts and transcript go, its tiles and other drafts stay")
    func forgetTranscript() {
        let defaults = freshDefaults()
        let store = DailyDebateStore(defaults: defaults)
        let attempt = DailyDebateAttempt(
            puzzleNumber: 14, side: .for, tiles: [.green, .yellow], nextRound: 3,
            rounds: [DailyDebateRound(round: 1, argument: "first", rebuttal: "r1", tile: .green, reason: "w1"),
                     DailyDebateRound(round: 2, argument: "second", rebuttal: "r2", tile: .yellow, reason: "w2")])
        var today = Self.today
        today.attempt = attempt
        store.save(today)
        store.setDraft("third", puzzle: 14, round: 3)
        store.setDraft("earlier debate", puzzle: 13, round: 4)

        store.forgetTranscript(puzzle: 14)

        let again = DailyDebateStore(defaults: defaults)
        #expect(again.cachedToday?.attempt?.rounds.isEmpty == true)
        #expect(again.cachedToday?.attempt?.tiles == [.green, .yellow])
        #expect(again.cachedToday?.attempt?.nextRound == 3)
        #expect(again.draft(puzzle: 14, round: 3).isEmpty)
        #expect(again.draft(puzzle: 13, round: 4) == "earlier debate")
    }

    @Test("Drafts are kept per puzzle and round, and old puzzles' drafts go")
    func drafts() {
        let defaults = freshDefaults()
        let store = DailyDebateStore(defaults: defaults)
        store.setDraft("round one", puzzle: 14, round: 1)
        store.setDraft("round two", puzzle: 14, round: 2)
        #expect(DailyDebateStore(defaults: defaults).draft(puzzle: 14, round: 1) == "round one")
        store.clearDraft(puzzle: 14, round: 1)
        #expect(store.draft(puzzle: 14, round: 1) == "")
        #expect(store.draft(puzzle: 14, round: 2) == "round two")
        store.setDraft("later", puzzle: 17, round: 1)
        #expect(store.draft(puzzle: 14, round: 2) == "")
        #expect(store.draft(puzzle: 17, round: 1) == "later")
    }

    @Test("Reset (Delete my data) forgets the copy and every draft")
    func reset() {
        let defaults = freshDefaults()
        let store = DailyDebateStore(defaults: defaults)
        store.save(Self.today)
        store.setDraft("text", puzzle: 14, round: 3)
        store.reset()
        #expect(store.cachedToday == nil)
        let again = DailyDebateStore(defaults: defaults)
        #expect(again.cachedToday == nil)
        #expect(again.draft(puzzle: 14, round: 3) == "")
        #expect(DailyDebateStore.Key.all.allSatisfy { defaults.object(forKey: $0) == nil })
    }
}
