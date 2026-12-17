import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

/// Retention audit 2026-12-16, finding 1: a homework or writing reply the
/// server holds back to check streams nothing for seconds. The server now
/// says so first (a `status` frame, `.status(.checking)`), and the reply's
/// empty bubble reads "Merc is checking his work…" until text arrives;
/// VoiceOver hears it once.

/// A `ChatStreaming` stub the test drives event by event, so the state
/// between events can be read.
private final class SteppedChatClient: ChatStreaming, @unchecked Sendable {
    private(set) var continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation?

    func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            self.continuation = continuation
        }
    }
}

@MainActor
private func waitFor(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(5)) async throws {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out waiting for the condition")
}

@MainActor
private func startTurn() async throws -> (ChatViewModel, SteppedChatClient) {
    let client = SteppedChatClient()
    let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "s" })
    model.draft = "what is 3x+5 = 20"
    model.send()
    try await waitFor { client.continuation != nil }
    return (model, client)
}

private let reply = ChatResponse(reply: "What could you do to both sides first?", mode: "socratic", streak: 1)

@Suite("A held-back reply says so")
@MainActor
struct HeldReplyStatusTests {

    @Test("The status frame marks the empty reply as being checked; the text clears it")
    func checkingUntilText() async throws {
        let (model, client) = try await startTurn()
        #expect(model.checkingReplyId == nil)
        client.continuation?.yield(.status(.checking))
        try await waitFor { model.checkingReplyId != nil }
        let replyId = try #require(model.messages.last?.id)
        #expect(model.checkingReplyId == replyId)
        #expect(model.phase == .sending, "still waiting for words")

        client.continuation?.yield(.delta(text: reply.reply))
        try await waitFor { model.checkingReplyId == nil }
        #expect(model.messages.last?.content == reply.reply)

        client.continuation?.yield(.complete(reply))
        client.continuation?.finish()
        try await waitFor { model.phase == .idle }
        #expect(model.checkingReplyId == nil)
    }

    @Test("A reply that ends or fails while held clears the status")
    func clearedWhenTheRequestEnds() async throws {
        let (model, client) = try await startTurn()
        client.continuation?.yield(.status(.checking))
        try await waitFor { model.checkingReplyId != nil }
        client.continuation?.finish(throwing: APIError.invalidModelOutput(reason: "cut"))
        try await waitFor { if case .failed = model.phase { return true }; return false }
        #expect(model.checkingReplyId == nil)

        let (complete, completeClient) = try await startTurn()
        completeClient.continuation?.yield(.status(.checking))
        try await waitFor { complete.checkingReplyId != nil }
        completeClient.continuation?.yield(.complete(reply))
        completeClient.continuation?.finish()
        try await waitFor { complete.phase == .idle }
        #expect(complete.checkingReplyId == nil)
    }

    @Test("A status after text has started is ignored: the words already show")
    func statusAfterTextIgnored() async throws {
        let (model, client) = try await startTurn()
        client.continuation?.yield(.delta(text: "What could "))
        try await waitFor { model.phase == .streaming }
        client.continuation?.yield(.status(.checking))
        client.continuation?.yield(.delta(text: "you do first?"))
        try await waitFor { model.messages.last?.content == "What could you do first?" }
        #expect(model.checkingReplyId == nil)
        client.continuation?.finish()
    }

    @Test("The bubble's line and VoiceOver's, thinking and checking")
    func copy() {
        #expect(ReplyStatusCopy.line(checking: false) == "Merc is thinking…")
        #expect(ReplyStatusCopy.line(checking: true) == "Merc is checking his work…")
        #expect(ReplyStatusCopy.spoken(checking: false) == "Merc is thinking")
        #expect(ReplyStatusCopy.spoken(checking: true) == "Merc is checking his work")
        for line in [ReplyStatusCopy.checking, ReplyStatusCopy.checkingSpoken] {
            for banned in HonestCopy.banned {
                #expect(line.range(of: banned, options: [.regularExpression, .caseInsensitive]) == nil, "\(line) / \(banned)")
            }
        }
    }

    @Test("VoiceOver hears it once, when a reply starts being held")
    func announcedOnce() {
        let id = UUID()
        #expect(ReplyStatusCopy.announcement(from: nil, to: id) == "Merc is checking his work.")
        #expect(ReplyStatusCopy.announcement(from: id, to: id) == nil)
        #expect(ReplyStatusCopy.announcement(from: id, to: nil) == nil)
        #expect(ReplyStatusCopy.announcement(from: nil, to: nil) == nil)
        #expect(ReplyStatusCopy.announcement(from: id, to: UUID()) != nil, "the next held reply")
    }

    @Test("A bubble being checked is not equal to the same bubble thinking")
    func bubbleRedraws() {
        let message = ChatMessage(role: .assistant, content: "", status: .streaming)
        #expect(MessageBubbleView(message: message) != MessageBubbleView(message: message, checkingWork: true))
        #expect(MessageBubbleView(message: message, checkingWork: true) == MessageBubbleView(message: message, checkingWork: true))
    }
}
