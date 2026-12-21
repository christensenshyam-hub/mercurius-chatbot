#if os(macOS)
import Foundation
import Testing
@testable import AppFeature
import ChatFeature
import CurriculumFeature
import EngagementFeature
import DailyDebateFeature
import NetworkingKit
import PersistenceKit
import SwiftUI

/// Daily Debate in the Mac window (PR E): the debate opens in the detail
/// column under Today's row, closes like a lesson, never opens behind the
/// gate or mid-erase, and View ▸ Daily Debate is there only while the server
/// says on.
@Suite("Mac Daily Debate")
@MainActor
struct MacDailyDebateTests {

    /// `/today` answers from a script; the other routes are never reached.
    actor StubDebating: DailyDebating {
        var answers: [DailyDebateToday]
        init(_ answers: [DailyDebateToday]) { self.answers = answers }

        func dailyDebateToday(sessionId: String?, timeZone: String) async throws -> DailyDebateToday {
            guard !answers.isEmpty else { throw DailyDebateFailure.transport(.offline) }
            return answers.removeFirst()
        }
        func startDailyDebate(sessionId: String, puzzleNumber: Int, side: DailyDebateSide,
                              timeZone: String) async throws -> DailyDebateStartResult {
            throw DailyDebateFailure.transport(.offline)
        }
        func submitDailyDebateRound(sessionId: String, puzzleNumber: Int, round: Int, argument: String,
                                    timeZone: String) async throws -> DailyDebateRoundOutcome {
            throw DailyDebateFailure.transport(.offline)
        }
        func tallyDailyDebate(_ event: DailyDebateTallyEvent, timeZone: String) async {}
    }

    static let puzzle = DailyDebatePuzzle(
        number: 14, topicId: "t", title: "Letter grades should go.", teaser: "Do letters help?",
        opening: .init(for: "F", against: "A"))

    static let on = DailyDebateToday(enabled: true, nextInSec: 3600, available: true, puzzle: puzzle,
                                     canStart: true)

    private let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())

    private func makeCenter(_ answers: [DailyDebateToday], ageBlock: DailyDebateAgeBlock = .none) -> DailyDebateCenter {
        DailyDebateCenter(api: StubDebating(answers), store: DailyDebateStore(defaults: freshDefaults("mac.debate")),
                          sessionId: { "s" }, timeZone: { "America/Chicago" }, ageBlock: ageBlock)
    }

    private func makeShell(center: DailyDebateCenter? = nil, gated: Bool = false) -> MacShellModel {
        let identity = SessionIdentity(keychain: InMemoryKeychain())
        let store = InMemoryChatStore()
        let shell = MacShellModel(
            progress: progress,
            lastActivityStore: LastActivityStore(defaults: freshDefaults("mac.debate.activity")),
            chatStore: store,
            dailyDebate: center,
            makeChatModel: {
                ChatViewModel(apiClient: APIClient(environment: .local, sessionIdentity: identity),
                              sessionIdentity: identity, store: store)
            }
        )
        shell.setGated(gated)
        return shell
    }

    private var lesson1: Lesson { MercuriusCurriculum.units[0].lessons[0] }

    @Test("The debate opens in the detail column under Today, closing an open lesson")
    func opensUnderToday() {
        let shell = makeShell()
        shell.openLesson(lesson1)
        shell.openDailyDebate(.today)
        #expect(shell.activeDebate == .today)
        #expect(shell.activeLesson == nil)
        #expect(shell.selection == .today)
    }

    @Test("Never behind the gate")
    func gated() {
        let shell = makeShell(gated: true)
        shell.openDailyDebate(.today)
        #expect(shell.activeDebate == nil)
        shell.openDailyDebateFromMenu()
        #expect(shell.activeDebate == nil)
    }

    @Test("Done, a sidebar row, a lesson, a check or the path closes it")
    func closes() {
        let shell = makeShell()
        shell.openDailyDebate(.today)
        shell.closeActivity()
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.show(.today)
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.show(.unit(MercuriusCurriculum.units[1].id))
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.openLesson(lesson1)
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.openUnitTest(MercuriusCurriculum.units[0])
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.showPath()
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.newChat()
        #expect(shell.activeDebate == nil)
    }

    @Test("Settings' Delete my data closes the debate before and after the erase; a gate that comes back too")
    func eraseCloses() {
        let shell = makeShell()
        shell.openDailyDebate(.earlier(puzzleNumber: 13, side: .for))
        shell.beforeSettingsErase()
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.afterSettingsReset()
        #expect(shell.activeDebate == nil)

        shell.openDailyDebate(.today)
        shell.setGated(true)
        #expect(shell.activeDebate == nil)
    }

    @Test("Settings' Delete my data stops a debate game still running before the server delete")
    func eraseStopsGame() {
        let center = makeCenter([Self.on])
        let shell = makeShell(center: center)
        shell.openDailyDebate(.today)
        // What the open DailyDebateView holds (its send may outlive the view).
        let game = center.makeGame(.today)
        #expect(!game.isStopped)
        shell.beforeSettingsErase()
        #expect(game.isStopped)
        #expect(shell.activeDebate == nil)
    }

    @Test("⌘5 reloads while the card offers Try again (a deploy), on Today")
    func menuReloads() async {
        let restarting = DailyDebateToday(enabled: true, nextInSec: 3600, available: false, reason: "restarting",
                                          puzzle: Self.puzzle, canStart: false)
        let center = makeCenter([restarting, Self.on])
        let shell = makeShell(center: center)
        await center.activate(true)
        #expect(shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == nil)
        #expect(shell.dailyDebateCommandReloads)
        #expect(shell.dailyDebateCommandEnabled)
        #expect(shell.dailyDebateCommandTitle == "Reload Daily Debate")

        shell.show(.unit(MercuriusCurriculum.units[1].id))
        shell.openDailyDebateFromMenu()
        #expect(shell.selection == .today)
        #expect(shell.activeDebate == nil)
        await center.refresh()   // waits for the reload the menu started
        #expect(shell.dailyDebateCommandTarget == .today)
        #expect(!shell.dailyDebateCommandReloads)
        #expect(shell.dailyDebateCommandTitle == "Daily Debate")
    }

    @Test("View ▸ Daily Debate is in the menu only while the server says on, and opens the card's action")
    func menuItem() async {
        // No center (tests, previews): no item.
        #expect(!makeShell().showsDailyDebateCommand)

        let center = makeCenter([Self.on, .disabled])
        let shell = makeShell(center: center)
        // Before consent the center is off: no item.
        #expect(!shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == nil)

        await center.activate(true)
        #expect(shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == .today)
        shell.openDailyDebateFromMenu()
        #expect(shell.activeDebate == .today)
        shell.closeActivity()

        // Switched off on the server: the item goes.
        await center.refresh()
        #expect(!shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == nil)
        shell.openDailyDebateFromMenu()
        #expect(shell.activeDebate == nil)
    }

    @Test("The 7-day under-13 block (D9) takes View ▸ Daily Debate out of the Mac's menu; ⌘5 opens nothing")
    func ageBlockHidesMenuItem() async {
        var blocked = false
        let center = makeCenter([Self.on, Self.on],
                                ageBlock: DailyDebateAgeBlock(isActive: { blocked }, record: { blocked = true }))
        let shell = makeShell(center: center)
        await center.activate(true)
        #expect(shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == .today)

        // The block holds (the gate's "12 or younger", or a round that came
        // back under13): no item, no reload, and ⌘5 opens nothing.
        blocked = true
        #expect(!shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == nil)
        #expect(!shell.dailyDebateCommandReloads)
        #expect(!shell.dailyDebateCommandEnabled)
        shell.openDailyDebateFromMenu()
        #expect(shell.activeDebate == nil)

        // Seven days on, the next foreground brings it back.
        blocked = false
        await center.foreground()
        #expect(shell.showsDailyDebateCommand)
        #expect(shell.dailyDebateCommandTarget == .today)
    }

    @Test("Help ▸ On a Mac lists ⌘5 for View ▸ Daily Debate (founder decision 13)")
    func helpListsDailyDebateKey() {
        let line = MacHelpView.shortcuts.first { $0.keys == "⌘5" }
        #expect(line?.action.contains("Daily Debate") == true)
        #expect(MacCommands.dailyDebateKey == KeyboardShortcut("5", modifiers: .command))
    }

    @Test("The Mac's Settings window resets the same Daily Debate the window shows; the menu reads it too")
    func settingsWiring() {
        let env = AppEnvironment(environment: .local, chatStore: InMemoryChatStore())
        let sheet = settingsSheet(env: env, shell: env.macShell, scheduler: NotificationScheduler(),
                                  onConsentWithdrawn: nil)
        // Delete my data runs `dailyDebate?.reset()` in the sheet's
        // `extraReset` (SettingsResetTests drives that path).
        #expect(sheet.dailyDebate === env.dailyDebate)
        #expect(env.macShell.dailyDebate === env.dailyDebate)
    }
}
#endif
