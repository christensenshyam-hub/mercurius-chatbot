import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

/// Records reports; a server from before the card surface refuses that one.
private final class CardReporter: Reporting, @unchecked Sendable {
    var knowsCards = true
    var error: Error?
    private(set) var tried: [ReportContext] = []
    private(set) var taken: [(content: String, reason: ReportReason, userMessage: String?, context: ReportContext)] = []

    func reportResponse(content: String, reason: ReportReason, userMessage: String?, context: ReportContext,
                        sessionId: String) async throws {
        tried.append(context)
        if let error { throw error }
        if context.surface == "card", !knowsCards { throw APIError.invalidRequest(reason: nil) }
        taken.append((content, reason, userMessage, context))
    }
}

@Suite("Reporting a Merc asks card")
@MainActor
struct CardReportTests {

    private func model(_ reporter: CardReporter) -> (ChatViewModel, UUID) {
        let store = InMemoryChatStore()
        let convo = store.createConversation(mode: .socratic)
        let card = CoachCardState(status: .open, card: CoachCardPayload(
            cardId: "card-0001", turn: 0, kind: .singleChoice, prompt: "Which rule comes first?",
            choices: [CoachChoice(id: "a", label: "Chain rule"), CoachChoice(id: "b", label: "Product rule")]))
        let question = ChatMessage(role: .user, content: "Differentiate sin(x²).")
        let answer = ChatMessage(role: .assistant, content: "2x cos(x²).", serverMessageId: "m1", coach: card)
        for message in [question, answer] {
            store.append(StoredMessage(id: message.id, role: message.role.rawValue, content: message.content,
                                       createdAt: message.createdAt, meta: message.storedMeta), to: convo)
        }
        let model = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-report" }, store: store, reporting: reporter)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst }, retrier: nil)
        return (model, answer.id)
    }

    @Test("The question and its choices, on the card surface with the card's id")
    func card() async throws {
        let reporter = CardReporter()
        let (model, id) = model(reporter)
        #expect(await model.reportCard(messageId: id, reason: .wrong) == .sent)
        let report = try #require(reporter.taken.first)
        #expect(report.content == "Merc asks: Which rule comes first?\nA) Chain rule\nB) Product rule")
        #expect(report.userMessage == "Differentiate sin(x²).")
        #expect(report.context.surface == "card")
        #expect(report.context.cardId == "card-0001")
        #expect(report.context.itemId == nil)
        #expect(model.lastReportOutcome == .sent)
    }

    @Test("An older server: the same report again, as a chat one without the new key")
    func olderServer() async {
        let reporter = CardReporter()
        reporter.knowsCards = false
        let (model, id) = model(reporter)
        #expect(await model.reportCard(messageId: id, reason: .harmful) == .sent)
        #expect(reporter.tried.map(\.surface) == ["card", "chat"])
        #expect(reporter.taken.first?.context.cardId == nil)
        #expect(reporter.taken.first?.reason == .harmful)
    }

    @Test("Offline: one try, and the student is told")
    func offline() async {
        let reporter = CardReporter()
        reporter.error = APIError.offline
        let (model, id) = model(reporter)
        let outcome = await model.reportCard(messageId: id, reason: .other)
        if case .failed = outcome {} else { Issue.record("Expected .failed, got \(outcome)") }
        #expect(reporter.tried.count == 1)
    }

    @Test("The wire: only the keys the server knows, none of them null")
    func wire() throws {
        let data = try JSONEncoder().encode(ReportContext(surface: ReportContext.cardSurface, mode: "socratic",
                                                          cardId: "card-0001"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(json == ["surface": "card", "mode": "socratic", "cardId": "card-0001"])
    }

    @Test("The AI label says it plainly")
    func aiLabel() {
        #expect(AILabel.copy(.merc) == "Merc is an AI")
    }
}
