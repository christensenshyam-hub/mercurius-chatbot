import Testing
import SwiftUI
@testable import ChatFeature
@testable import DesignSystem
import NetworkingKit

/// The chat title's pill and the mode sheet's rows, as the iPhone draws them.
@Suite("The mode pill and sheet in each look")
@MainActor
struct WhiteModeSheetTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let edge: UInt32 = 0x8F8F8F
    private static let mercSoft: UInt32 = 0xF1ECFE
    private static let marsSoft: UInt32 = 0xFDECEE

    private struct Offline: ChatStreaming, ModeChanging {
        func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                        imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
            AsyncThrowingStream { $0.finish() }
        }

        func changeMode(to mode: ChatMode, sessionId: String) async throws -> APIClient.ModeChange {
            APIClient.ModeChange(mode: mode.rawValue, unlocked: false)
        }
    }

    private func selector() -> ModeSelectorView {
        ModeSelectorView(model: ChatViewModel(chatClient: Offline(), modeClient: Offline(), sessionIdProvider: { "test" }))
    }

    private func row(_ choice: ModeSelectorView.Choice, selection: ModeSelectorView.Choice) throws -> some View {
        let row = try #require(ModeSheetRow.rows(coach: false, selection: selection, newChatStartsModes: false)
            .first { $0.choice == choice })
        return ModeSheetRowView(row: row, isOff: false, choose: {}, explain: { _ in })
    }

    @Test("The title is a pill 44 tall with an edge that shows it can be tapped")
    func pill() throws {
        let drawn = try Picture(selector(), look: .white, width: 240)
        #expect(drawn.height == 44)
        #expect(drawn.count(Self.edge) > 150)
        // Its top edge, and the page outside its round corner.
        let middle = drawn.width / 2
        #expect(drawn.isNear(Self.edge, middle, 0) && drawn.isNear(0xFFFFFF, middle, 2))
    }

    @Test("The current mode wears its host's soft fill, and only its host's")
    func currentRow() throws {
        let debate = try Picture(row(.debate, selection: .debate), look: .white, width: 361)
        #expect(debate.count(Self.marsSoft) > 10_000 && debate.count(Self.mercSoft) == 0)
        let guide = try Picture(row(.guideFirst, selection: .guideFirst), look: .white, width: 361)
        #expect(guide.count(Self.mercSoft) > 10_000 && guide.count(Self.marsSoft) == 0)
        // Mars's mark on it, not Merc's. Its strokes are thin, so larger.
        let mark = try Picture(row(.debate, selection: .debate), look: .white, width: 361, scale: 3)
        #expect(mark.count(0xCF1F43) > 40)
        #expect(mark.count(0x6D3BE8) == 0)
    }

    @Test("A mode that isn't current has no fill, and its row is easy to hit")
    func otherRow() throws {
        let drawn = try Picture(row(.debate, selection: .guideFirst), look: .white, width: 361)
        #expect(drawn.count(Self.marsSoft) < 50 && drawn.count(Self.mercSoft) < 50)
        #expect(drawn.height >= 88)
    }

    @Test("At the largest text a row grows and keeps its words")
    func largestText() throws {
        let normal = try Picture(row(.discussion, selection: .debate), look: .white, width: 343)
        let large = try Picture(row(.discussion, selection: .debate), look: .white, width: 343, textSize: .accessibility5)
        #expect(large.height > normal.height * 3)
    }

    @Test("At night the title draws no pill")
    func night() throws {
        let drawn = try Picture(selector(), look: .night, width: 240)
        #expect(drawn.count(Self.mercSoft) == 0 && drawn.count(Self.edge) < 30)
    }
}
