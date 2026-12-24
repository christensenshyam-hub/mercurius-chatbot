import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Retention audit, finding 12: a slow first word moves the waiting line on.

@Suite("ReplyWait: the waiting line moves on for a slow first word")
struct ReplyWaitTests {

    @Test("Stages by seconds waited", arguments: [
        (0.0, ReplyWait.thinking), (5.9, .thinking), (6.0, .stillThinking),
        (14.9, .stillThinking), (15.0, .takingLonger), (300.0, .takingLonger), (-3.0, .thinking),
    ])
    func stages(elapsed: Double, expected: ReplyWait) {
        #expect(ReplyWait(elapsed: elapsed) == expected)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        #expect(ReplyWait(since: start, now: start.addingTimeInterval(elapsed)) == expected)
    }

    @Test("The copy: visible line, VoiceOver label, and what is announced on each move")
    func copy() {
        #expect(ReplyWait.thinking.text == "Merc is thinking…")
        #expect(ReplyWait.stillThinking.text == "Still thinking…")
        #expect(ReplyWait.takingLonger.text == "Taking a little longer than usual…")
        #expect(ReplyWait.writing.text == "Merc is writing…")

        #expect(ReplyWait.thinking.accessibilityLabel == "Merc is thinking")
        #expect(ReplyWait.line(ReplyWait.thinking.text, about: .mars) == "Mars is thinking…")
        #expect(ReplyWait.line(ReplyWait.thinking.text, about: .merc) == "Merc is thinking…")
        #expect(ReplyWait.line(ReplyWait.stillThinking.text, about: .mars) == "Still thinking…")
        #expect(ReplyWait.stillThinking.accessibilityLabel == "Merc is still thinking")
        #expect(ReplyWait.takingLonger.accessibilityLabel == "Merc is taking a little longer than usual")
        #expect(ReplyWait.writing.accessibilityLabel == "Merc is writing")

        // A quick reply says nothing until it lands; each move is said once.
        #expect(ReplyWait.thinking.announcement == nil)
        #expect(ReplyWait.stillThinking.announcement == "Merc is still thinking.")
        #expect(ReplyWait.takingLonger.announcement == "Merc is taking a little longer than usual.")
        #expect(ReplyWait.writing.announcement == "Merc is writing.")
        // No audit runs in the chat, so nothing here may say one does.
        for wait in ReplyWait.allCases { #expect(!wait.text.localizedCaseInsensitiveContains("check")) }
        // Writing comes last, so moving to it from any thinking line is said.
        for wait in ReplyWait.timed { #expect(ReplyWait.writing > wait) }
        for wait in ReplyWait.allCases {
            #expect(!wait.text.isEmpty && !wait.accessibilityLabel.contains("…"))
        }
    }

    @Test("Each stage starts at its moment in the wait")
    func startsAfter() {
        #expect(ReplyWait.timed.map(\.startsAfter) == [0, 6, 15])
        #expect(!ReplyWait.timed.contains(.writing), "the server sets writing, not the clock")
        for wait in ReplyWait.timed {
            #expect(ReplyWait(elapsed: wait.startsAfter) == wait)
        }
    }

    @Test("A streaming row's VoiceOver label follows the waiting line until the first word")
    func rowLabel() {
        let empty = ChatMessage(role: .assistant, content: "", status: .streaming)
        let label = { (wait: ReplyWait) in
            ReplyWait.streamingRowLabel(for: empty, wait: wait, replying: "Mercurius is replying")
        }
        #expect(label(.thinking) == "Merc is thinking")
        #expect(label(.stillThinking) == "Merc is still thinking")
        #expect(label(.takingLonger) == "Merc is taking a little longer than usual")
        #expect(ReplyWait.streamingRowLabel(for: empty, wait: .thinking, replying: "", by: .mars) == "Mars is thinking")
        // The Mac doesn't say who else could be there.
        var debate = empty
        debate.helper = .mars
        #expect(ReplyWait.streamingRowLabel(for: debate, wait: .thinking, replying: "") == "Merc is thinking")
        // Once words arrive, the row's own "replying" label, at any wait.
        var started = empty
        started.content = "Good question"
        #expect(ReplyWait.streamingRowLabel(for: started, wait: .takingLonger,
                                            replying: "Merc is replying") == "Merc is replying")
        // Mars is thinking, then Mars is replying: one reply, one speaker.
        #expect(ReplyWait.streamingRowLabel(for: started, wait: .thinking, replying: "Mercurius is replying", by: .mars)
                == "Mars is replying")
        #expect(ReplyWait.line("Merc's reply didn't arrive.", about: .mars) == "Mars's reply didn't arrive.")
    }

    @Test("Only the waiting placeholder's row is given the model's stage")
    func rowStage() {
        let empty = ChatMessage(role: .assistant, content: "", status: .streaming)
        let pending = PendingReplyWait(messageID: empty.id, stage: .takingLonger)
        #expect(ReplyWait.stage(for: empty, pending: pending) == .takingLonger)
        #expect(ReplyWait.stage(for: empty, pending: nil) == .thinking)
        // Another placeholder (an earlier attempt) keeps the first stage.
        let other = ChatMessage(role: .assistant, content: "", status: .streaming)
        #expect(ReplyWait.stage(for: other, pending: pending) == .thinking)
        // Once words arrive, or the reply settles or fails, the row no
        // longer changes with the wait.
        var started = empty
        started.content = "Hi"
        #expect(ReplyWait.stage(for: started, pending: pending) == .thinking)
        var settled = empty
        settled.status = .idle
        #expect(ReplyWait.stage(for: settled, pending: pending) == .thinking)
        var failed = empty
        failed.status = .failed(reason: "x")
        #expect(ReplyWait.stage(for: failed, pending: pending) == .thinking)
    }
}

@Suite("ChatViewModel: each attempt waits afresh")
@MainActor
struct ReplyWaitAttemptTests {

    private func settle(_ model: ChatViewModel) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            switch model.phase {
            case .idle, .failed: return
            case .sending, .streaming: try await Task.sleep(for: .milliseconds(10))
            }
        }
        Issue.record("Model never settled: \(model.phase)")
    }

    @Test("Each attempt's waiting line starts again: Retry makes a new placeholder")
    func retryRestartsTheWait() async throws {
        let client = FakeChatClient()
        client.outcome = .failure(APIError.timeout)
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.draft = "Hello"
        model.send()
        try await settle(model)
        client.outcome = .events([])
        let failedAt = try #require(model.messages.last?.createdAt)
        try await Task.sleep(for: .milliseconds(20))
        let retriedAt = Date()
        model.retry()
        let placeholder = try #require(model.messages.last)
        #expect(placeholder.status == .streaming)
        #expect(placeholder.createdAt >= retriedAt)
        #expect(placeholder.createdAt > failedAt)
        #expect(model.replyWait == PendingReplyWait(messageID: placeholder.id, stage: .thinking))
        try await settle(model)
    }
}
