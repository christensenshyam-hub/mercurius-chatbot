import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Retention audit, finding 18: the per-minute limit holds Retry, counting
// down, until it can work.

@Suite("RetryCountdown: Retry while the per-minute limit lasts")
struct RetryCountdownTests {

    @Test("Seconds left round up, and nothing is left once the moment passes")
    func secondsLeft() {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        #expect(RetryCountdown.secondsLeft(until: nil, now: now) == nil)
        #expect(RetryCountdown.secondsLeft(until: now.addingTimeInterval(41.2), now: now) == 42)
        #expect(RetryCountdown.secondsLeft(until: now.addingTimeInterval(42), now: now) == 42)
        #expect(RetryCountdown.secondsLeft(until: now.addingTimeInterval(0.1), now: now) == 1)
        #expect(RetryCountdown.secondsLeft(until: now, now: now) == nil)
        #expect(RetryCountdown.secondsLeft(until: now.addingTimeInterval(-1), now: now) == nil)
    }

    @Test("The button's title and what VoiceOver adds while it waits")
    func copy() {
        #expect(RetryCountdown.title(secondsLeft: nil) == "Retry")
        #expect(RetryCountdown.title(secondsLeft: 42) == "Retry in 42s")
        #expect(RetryCountdown.accessibilityValue(secondsLeft: nil) == "")
        #expect(RetryCountdown.accessibilityValue(secondsLeft: 42) == "Available in 42 seconds")
        #expect(RetryCountdown.accessibilityValue(secondsLeft: 1) == "Available in 1 second")
    }

    @Test("The countdown: the rounded-up seconds at once, then one step a second, then Retry")
    func steps() {
        let short = RetryCountdown.steps(wait: 2.4)
        #expect(short.initial == 3)
        #expect(short.changes.map(\.secondsLeft) == [2, 1, nil])
        let afters = short.changes.map(\.after)
        #expect(zip(afters, [0.4, 1.4, 2.4]).allSatisfy { abs($0 - $1) < 1e-9 })
        let whole = RetryCountdown.steps(wait: 42)
        #expect(whole.initial == 42)
        #expect(whole.changes.count == 42)
        #expect(whole.changes.first?.secondsLeft == 41)
        #expect(whole.changes.first?.after == 1)
        #expect(whole.changes.last?.after == 42)
        #expect(whole.changes.last?.secondsLeft == .some(nil))
        // At each step the number shown is the one for that moment.
        for step in whole.changes {
            #expect(step.secondsLeft == RetryCountdown.secondsLeft(until: Date(timeIntervalSinceReferenceDate: 42),
                                                                  now: Date(timeIntervalSinceReferenceDate: step.after)))
        }
        #expect(RetryCountdown.steps(wait: 0).initial == nil)
        #expect(RetryCountdown.steps(wait: 0).changes.isEmpty)
        #expect(RetryCountdown.steps(wait: -1).initial == nil)
    }

    @Test("What VoiceOver hears when Retry is back")
    func readyAnnouncement() {
        #expect(RetryCountdown.readyAnnouncement == "You can retry now.")
    }
}

// MARK: - ChatViewModel

/// Counts its calls; every call plays the next outcome (the last repeats).
private final class ScriptedChatClient: ChatStreaming, @unchecked Sendable {
    enum Outcome {
        case events([ChatStreamEvent])
        case failure(Error)
    }

    private let lock = NSLock()
    private var outcomes: [Outcome]
    private var _calls = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }

    init(_ outcomes: [Outcome]) { self.outcomes = outcomes }

    func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        lock.lock()
        let outcome = outcomes.count > 1 ? outcomes.removeFirst() : outcomes[0]
        _calls += 1
        lock.unlock()
        return AsyncThrowingStream { continuation in
            Task {
                switch outcome {
                case .events(let events):
                    events.forEach { continuation.yield($0) }
                    continuation.finish()
                case .failure(let error):
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

@MainActor
private func makeModel(_ client: ScriptedChatClient) -> ChatViewModel {
    ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
}

@MainActor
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

private let rateLimitCopy = "You're moving fast! Take a moment to think about what we've discussed so far. You can send again in 42 seconds."
private let reply = ChatStreamEvent.complete(ChatResponse(reply: "Here.", mode: "socratic"))

@Suite("ChatViewModel: Retry waits out the per-minute limit")
@MainActor
struct ChatViewModelRetryHoldTests {

    private let instant = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var pinned: LocalClock { let at = instant; return LocalClock(now: { at }) }

    @Test("The stream's rate_limited refusal shows its copy, keeps Retry, and holds it for the wait")
    func refusalHoldsRetry() async throws {
        let client = ScriptedChatClient([.events([.refusal(code: "rate_limited", message: rateLimitCopy, retryAfter: 42)])])
        let model = makeModel(client)
        model.clock = pinned
        model.draft = "Hello"
        model.send()
        try await settle(model)

        #expect(model.phase == .failed(reason: rateLimitCopy, isRetryable: true))
        #expect(model.retryAvailableAt == instant.addingTimeInterval(42))

        // Too soon: Retry does nothing — no request, the failure stays.
        model.retry()
        #expect(client.calls == 1)
        #expect(model.phase == .failed(reason: rateLimitCopy, isRetryable: true))
    }

    @Test("A JSON 429 with retryAfterSec holds Retry the same way")
    func jsonRateLimitHoldsRetry() async throws {
        let client = ScriptedChatClient([.failure(APIError.rateLimited(retryAfter: 30))])
        let model = makeModel(client)
        model.clock = pinned
        model.draft = "Hello"
        model.send()
        try await settle(model)

        // The line names no duration: the countdown on Retry carries it.
        #expect(model.phase == .failed(reason: "Too many requests at once. Try again in a moment.", isRetryable: true))
        #expect(model.retryAvailableAt == instant.addingTimeInterval(30))
        model.retry()
        #expect(client.calls == 1)
    }

    @Test("When the wait ends Retry comes back on its own, and then sends")
    func holdReleasesItself() async throws {
        let client = ScriptedChatClient([
            .events([.refusal(code: "rate_limited", message: rateLimitCopy, retryAfter: 1)]),
            .events([reply]),
        ])
        let model = makeModel(client)
        model.draft = "Hello"
        model.send()
        try await settle(model)
        #expect(model.retryAvailableAt != nil)

        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while model.retryAvailableAt != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.retryAvailableAt == nil, "released without a tap")

        model.retry()
        try await settle(model)
        #expect(client.calls == 2)
        #expect(model.phase == .idle)
        #expect(model.messages.last?.content == "Here.")
    }

    @Test("Other failures leave Retry free at once", arguments: [
        ChatStreamEvent.refusal(code: "busy", message: "Mercurius is helping a lot of students right now. Try again in a minute.", retryAfter: 60),
        .refusal(code: "restarting", message: "Mercurius is restarting — try again in a few seconds.", retryAfter: 5),
        .refusal(code: "daily_limit", message: "This network has reached today's usage limit.", retryAfter: 3600, scope: "ip"),
        .streamError(message: "upstream_timeout"),
    ])
    func noHold(event: ChatStreamEvent) async throws {
        let client = ScriptedChatClient([.events([event])])
        let model = makeModel(client)
        model.clock = pinned
        model.draft = "Hello"
        model.send()
        try await settle(model)
        guard case .failed(_, true) = model.phase else {
            Issue.record("Expected a retryable failure, got \(model.phase)"); return
        }
        #expect(model.retryAvailableAt == nil)
    }

    @Test("A failure Retry can't help has no countdown either")
    func notRetryableHasNoHold() async throws {
        let client = ScriptedChatClient([.events([.refusal(code: "rate_limited", message: rateLimitCopy, retryAfter: 42)]),
                                         .events([.refusal(code: "spend_cap", message: "Resting.", retryAfter: 600)])])
        let model = makeModel(client)
        model.clock = pinned
        model.draft = "Hello"
        model.send()
        try await settle(model)
        #expect(model.retryAvailableAt != nil)

        // The next failure replaces the hold: a spend cap has no Retry.
        model.draft = "Again"
        model.send()
        try await settle(model)
        #expect(model.phase == .failed(reason: "Resting.", isRetryable: false))
        #expect(model.retryAvailableAt == nil)
    }
}
