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

        #expect(ReplyWait.thinking.accessibilityLabel == "Merc is thinking")
        #expect(ReplyWait.stillThinking.accessibilityLabel == "Merc is still thinking")
        #expect(ReplyWait.takingLonger.accessibilityLabel == "Merc is taking a little longer than usual")

        // A quick reply says nothing until it lands; each move is said once.
        #expect(ReplyWait.thinking.announcement == nil)
        #expect(ReplyWait.stillThinking.announcement == "Merc is still thinking.")
        #expect(ReplyWait.takingLonger.announcement == "Merc is taking a little longer than usual.")
        for wait in ReplyWait.allCases {
            #expect(!wait.text.isEmpty && !wait.accessibilityLabel.contains("…"))
        }
    }

    @Test("The line redraws at the two moves still ahead, never every second")
    func changes() {
        let start = Date(timeIntervalSinceReferenceDate: 5_000)
        #expect(ReplyWait.changes(since: start, after: start)
                == [start.addingTimeInterval(6), start.addingTimeInterval(15)])
        #expect(ReplyWait.changes(since: start, after: start.addingTimeInterval(7))
                == [start.addingTimeInterval(15)])
        #expect(ReplyWait.changes(since: start, after: start.addingTimeInterval(15)).isEmpty)
    }

    @Test("A streaming row's VoiceOver label follows the waiting line until the first word")
    func rowLabel() {
        let start = Date(timeIntervalSinceReferenceDate: 7_000)
        let empty = ChatMessage(role: .assistant, content: "", createdAt: start, status: .streaming)
        let label = { (seconds: TimeInterval) in
            ReplyWait.streamingRowLabel(for: empty, now: start.addingTimeInterval(seconds), replying: "Mercurius is replying")
        }
        #expect(label(0) == "Merc is thinking")
        #expect(label(7) == "Merc is still thinking")
        #expect(label(20) == "Merc is taking a little longer than usual")
        // Once words arrive, the row's own "replying" label, at any wait.
        var started = empty
        started.content = "Good question"
        #expect(ReplyWait.streamingRowLabel(for: started, now: start.addingTimeInterval(20),
                                            replying: "Merc is replying") == "Merc is replying")
    }

    @Test("Only an empty reply placeholder's row redraws at the line's moves")
    func rowChanges() {
        let start = Date(timeIntervalSinceReferenceDate: 9_000)
        let empty = ChatMessage(role: .assistant, content: "", createdAt: start, status: .streaming)
        #expect(ReplyWait.rowChanges(for: empty, after: start)
                == [start.addingTimeInterval(6), start.addingTimeInterval(15)])
        var started = empty
        started.content = "Hi"
        #expect(ReplyWait.rowChanges(for: started, after: start).isEmpty)
        let settled = ChatMessage(role: .assistant, content: "", createdAt: start, status: .idle)
        #expect(ReplyWait.rowChanges(for: settled, after: start).isEmpty)
        let failed = ChatMessage(role: .assistant, content: "", createdAt: start, status: .failed(reason: "x"))
        #expect(ReplyWait.rowChanges(for: failed, after: start).isEmpty)
        let student = ChatMessage(role: .user, content: "", createdAt: start, status: .streaming)
        #expect(ReplyWait.rowChanges(for: student, after: start).isEmpty)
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
        #expect(ReplyWait(since: placeholder.createdAt, now: Date()) == .thinking)
        try await settle(model)
    }
}
