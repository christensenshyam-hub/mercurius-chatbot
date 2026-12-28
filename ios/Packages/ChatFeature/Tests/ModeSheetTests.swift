import Testing
import DesignSystem
import NetworkingKit
@testable import ChatFeature

/// What the white look's mode sheet lists: the title menu's modes, each with
/// who it is with, a line the app already had, and its explanation.
@Suite("Mode sheet rows")
struct ModeSheetTests {
    private typealias Choice = ModeSelectorView.Choice

    private static let askLine = "You get the answer, then one quick question about how it works."
    private static let guideLine = "Merc helps you work it out before showing the answer."
    private static let guideLineWithoutCoaching = "Mercurius asks questions back instead of handing you the answer."
    private static let debateLine = "Mars argues back. You take a side, he pushes the other."
    private static let discussionLine =
        "Luna treats you as an intellectual peer — exploring ideas together, not teaching you."

    struct Case: CustomTestStringConvertible {
        let name: String
        let coach: Bool
        let selection: ModeSelectorView.Choice
        let newChatStartsModes: Bool
        let choices: [ModeSelectorView.Choice]
        let lines: [String]
        let hosts: [CastMember]
        var testDescription: String { name }
    }

    static let cases = [
        Case(name: "coaching on", coach: true, selection: .answerFirst, newChatStartsModes: true,
             choices: [.answerFirst, .guideFirst], lines: [askLine, guideLine], hosts: [.merc, .merc]),
        Case(name: "coaching off", coach: false, selection: .guideFirst, newChatStartsModes: false,
             choices: [.guideFirst, .debate, .discussion],
             lines: [guideLineWithoutCoaching, debateLine, discussionLine], hosts: [.merc, .mars, .luna]),
        Case(name: "New chat only opens a chat", coach: true, selection: .guideFirst, newChatStartsModes: false,
             choices: [.answerFirst, .guideFirst, .debate, .discussion],
             lines: [askLine, guideLine, debateLine, discussionLine], hosts: [.merc, .merc, .mars, .luna]),
        Case(name: "an open Debate", coach: true, selection: .debate, newChatStartsModes: true,
             choices: [.answerFirst, .guideFirst, .debate],
             lines: [askLine, guideLine, debateLine], hosts: [.merc, .merc, .mars]),
        Case(name: "an open Discussion", coach: true, selection: .discussion, newChatStartsModes: true,
             choices: [.answerFirst, .guideFirst, .discussion],
             lines: [askLine, guideLine, discussionLine], hosts: [.merc, .merc, .luna]),
    ]

    @Test("Each chat lists its own modes, with their lines and hosts", arguments: cases)
    func rows(_ chat: Case) {
        let rows = ModeSheetRow.rows(coach: chat.coach, selection: chat.selection, newChatStartsModes: chat.newChatStartsModes)
        #expect(rows.map(\.choice) == chat.choices)
        #expect(rows.map(\.line) == chat.lines)
        #expect(rows.map(\.host) == chat.hosts)
        #expect(rows.filter(\.isCurrent).map(\.choice) == [chat.selection])
        // Only Answer first has nothing to read, as in the menu.
        for row in rows {
            #expect((row.explanation == nil) == (row.choice == .answerFirst), "\(row.choice.title)")
            if let explanation = row.explanation { #expect(explanation.mode == row.choice.mode) }
        }
    }

    @Test("Guide me first explains itself as the chat it opens")
    func guideMeFirst() {
        #expect(ModeSheetRow.explanation(of: .guideFirst, coach: true) == .guideMeFirst)
        #expect(ModeSheetRow.explanation(of: .guideFirst, coach: false) == .description(for: .socratic))
    }

    @Test("The sheet's words, and an info button that isn't named like the row")
    func words() throws {
        #expect(ModeSheetRow.title == "How should this chat go?")
        let debate = try #require(ModeSheetRow.rows(coach: false, selection: .guideFirst, newChatStartsModes: false)
            .first { $0.choice == .debate })
        #expect(debate.infoLabel == "What it's for: Debate")
    }
}
