#if os(macOS)
import Testing
import Foundation
import NetworkingKit
@testable import DailyDebateFeature

/// The Mac's Today card (`DailyDebateTodayCardModel`) and keys
/// (`DailyDebateMacKeys`): the same states as the iPhone's card, the menu
/// item's target, Escape and the side picker.
@Suite("Daily Debate on the Mac")
@MainActor
struct DailyDebateMacTests {
    typealias Model = DailyDebateTodayCardModel

    func model(_ content: DailyDebateCard.Content, offline: Bool = false) -> Model? {
        Model(DailyDebateCard(content: content, isOffline: offline))
    }

    @Test("Hidden draws nothing and offers no menu target")
    func hidden() {
        #expect(Model(.hidden) == nil)
    }

    @Test("Unplayed: number, teaser, Play opens today's")
    func unplayed() throws {
        let card = try #require(model(.unplayed(number: 14, teaser: "Does a letter help?", rematch: false)))
        #expect(card.eyebrow == "Daily Debate #14")
        #expect(card.body == .teaser("Does a letter help?"))
        #expect(card.primary?.title == "Play")
        #expect(card.primary?.target == .today)
        #expect(card.primary?.help == "Open today's debate")
        #expect(card.primary?.isEnabled == true)
        #expect(card.secondary == nil)
        #expect(!card.offersRetry)
        #expect(card.opensWholeCard == nil)
        #expect(card.menuTarget == .today)

        let rematch = try #require(model(.unplayed(number: 15, teaser: "t", rematch: true)))
        #expect(rematch.eyebrow == "Daily Debate #15 · Rematch")
    }

    @Test("Offline: the card stays with Play off, and the menu item is off")
    func offline() throws {
        let card = try #require(model(.unplayed(number: 14, teaser: "t", rematch: false), offline: true))
        #expect(card.isOffline)
        #expect(card.primary?.isEnabled == false)
        #expect(card.menuTarget == nil)
    }

    @Test("Started: the tiles so far and Resume")
    func inProgress() throws {
        let card = try #require(model(.inProgress(number: 14, tiles: [.green, .gray])))
        #expect(card.body == .tiles([.green, .gray]))
        #expect(card.primary?.title == "Resume")
        #expect(card.menuTarget == .today)
    }

    @Test("An earlier debate open: Finish #N first, Play #M beside it")
    func finishEarlier() throws {
        let open = DailyDebateOpenAttempt(puzzleNumber: 13, title: "Old", side: .against, tiles: [.yellow], nextRound: 2)
        let card = try #require(model(.finishEarlier(open, todayNumber: 14)))
        #expect(card.eyebrow == "Daily Debate #13")
        #expect(card.body == .tiles([.yellow]))
        #expect(card.detail == "You left this one unfinished. Starting today's debate closes it.")
        #expect(card.primary?.title == "Finish #13")
        #expect(card.primary?.target == .earlier(puzzleNumber: 13, side: .against))
        #expect(card.secondary?.title == "Play #14")
        #expect(card.secondary?.target == .todayOverEarlier)
        #expect(card.menuTarget == .earlier(puzzleNumber: 13, side: .against))
        // Each tooltip says what its button opens: Finish #13 isn't today's.
        #expect(card.primary?.help == "Finish Daily Debate #13")
        #expect(card.secondary?.help == "Play Daily Debate #14 instead")

        let noToday = try #require(model(.finishEarlier(open, todayNumber: nil)))
        #expect(noToday.secondary == nil)
    }

    @Test("Played: tiles, score and the countdown; the whole card opens the result")
    func played() throws {
        let tiles: [DailyDebateTile] = [.green, .yellow, .green, .gray, .green]
        let card = try #require(model(.played(number: 14, tiles: tiles, score: 73, streak: 6)))
        #expect(card.body == .result(tiles: tiles, score: 73))
        #expect(card.showsCountdown)
        #expect(card.opensWholeCard == .today)
        #expect(card.primary == nil)
        #expect(card.menuTarget == .today)
    }

    @Test("Resting, a deploy, tomorrow and a failed load: a line, Try again where it helps, nothing to open")
    func lines() throws {
        let resting = try #require(model(.resting(message: "Mars is resting.")))
        #expect(resting.body == .line(symbol: "moon.zzz", text: "Mars is resting."))
        #expect(!resting.offersRetry)
        #expect(resting.menuTarget == nil)

        let restarting = try #require(model(.restarting))
        #expect(restarting.offersRetry)
        #expect(restarting.menuTarget == nil)

        let tomorrow = try #require(model(.comeBackTomorrow(number: 14)))
        #expect(tomorrow.eyebrow == "Daily Debate #14")
        #expect(tomorrow.menuTarget == nil)

        let failed = try #require(model(.failed))
        #expect(failed.offersRetry)
        #expect(failed.menuTarget == nil)
        // ⌘5 reloads where the card offers Try again, and only there.
        #expect(failed.menuReloads)
        #expect(restarting.menuReloads)
        #expect(!resting.menuReloads)
        #expect(!tomorrow.menuReloads)

        let loading = try #require(model(.loading))
        #expect(loading.body == .loading)
        #expect(loading.menuTarget == nil)
    }

    @Test("The center's menu target follows the server: nil while off or before consent")
    func centerMenuTarget() async {
        let api = FakeDebating()
        let center = Fixture.center(api)
        // Not active (no consent): hidden, no target.
        #expect(center.macMenuTarget == nil)

        await api.script(today: [.success(Fixture.today())])
        await center.activate(true)
        #expect(center.macMenuTarget == .today)

        // Switched off: hidden again.
        await api.script(today: [.success(.disabled)])
        await center.refresh()
        #expect(center.macMenuTarget == nil)
        #expect(!center.isVisible)
    }

    @Test("Escape leaves unless a round or a start is on its way")
    func escape() {
        #expect(DailyDebateMacKeys.escapeLeaves(isSending: false, isStarting: false))
        #expect(!DailyDebateMacKeys.escapeLeaves(isSending: true, isStarting: false))
        #expect(!DailyDebateMacKeys.escapeLeaves(isSending: false, isStarting: true))
    }

    @Test("Arrow keys move between For and Against; nothing is picked by the first key alone")
    func sideKeys() {
        #expect(DailyDebateMacKeys.movedSide(nil, by: 1) == .for)
        #expect(DailyDebateMacKeys.movedSide(nil, by: -1) == .against)
        #expect(DailyDebateMacKeys.movedSide(.for, by: 1) == .against)
        #expect(DailyDebateMacKeys.movedSide(.against, by: 1) == .against)
        #expect(DailyDebateMacKeys.movedSide(.against, by: -1) == .for)
        #expect(DailyDebateMacKeys.movedSide(.for, by: -1) == .for)
        #expect(DailyDebateMacKeys.movedSide(.for, by: 0) == .for)
    }

    @Test("Mac copy names the keys")
    func copy() {
        #expect(DailyDebateCopy.macDoneHelp(escapeLeaves: true).hasSuffix("(Esc)"))
        #expect(!DailyDebateCopy.macDoneHelp(escapeLeaves: false).contains("Esc"))
    }
}
#endif
