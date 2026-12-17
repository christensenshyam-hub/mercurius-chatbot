import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Retention audit, findings 12 and 18, as the student sees them: the waiting
// line moves on while a reply is slow, and Retry counts down, in the rows the
// list actually draws. The first version drew both from an explicit
// `TimelineView` inside the row; that schedule draws its first entry at once
// and never fires its last, so "Still thinking…" (6 s) and "Taking a little
// longer than usual…" (15 s) never appeared on the simulator, though every
// pure timing test passed. The model owns both now, and these tests drive it
// on a manual clock and check the rows built from it change with it.

/// A clock the test moves by hand: the model's sleeps (`sleepUntil`) wait
/// until `advance` passes their deadline.
private final class ManualSleepClock: @unchecked Sendable {
    private let lock = NSLock()
    private let origin = ContinuousClock.now
    private var elapsed: Duration = .zero
    private var waiters: [(deadline: ContinuousClock.Instant, continuation: CheckedContinuation<Void, Never>)] = []

    /// Where this clock has been moved to: the model's `timerNow`.
    var now: ContinuousClock.Instant { lock.lock(); defer { lock.unlock() }; return origin.advanced(by: elapsed) }

    var pending: Int { lock.lock(); defer { lock.unlock() }; return waiters.count }

    /// Seconds after this clock's origin each pending sleep ends.
    var pendingDeadlines: [Double] {
        lock.lock(); defer { lock.unlock() }
        return waiters.map { origin.duration(to: $0.deadline) }.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 }
    }

    func sleep(until deadline: ContinuousClock.Instant) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if deadline <= origin.advanced(by: elapsed) {
                lock.unlock()
                continuation.resume()
                return
            }
            waiters.append((deadline, continuation))
            lock.unlock()
        }
    }

    func advance(by seconds: Double) {
        lock.lock()
        elapsed += .seconds(seconds)
        let now = origin.advanced(by: elapsed)
        let due = waiters.filter { $0.deadline <= now }
        waiters.removeAll { $0.deadline <= now }
        lock.unlock()
        due.forEach { $0.continuation.resume() }
    }

    /// Ends every sleep still pending, so no task is left suspended.
    func finish() { advance(by: 1_000_000) }
}

/// A stream the test feeds by hand: nothing arrives until it says so.
private final class HeldChatClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [AsyncThrowingStream<ChatStreamEvent, Error>.Continuation] = []

    /// How many requests have opened a stream so far.
    var streams: Int { lock.lock(); defer { lock.unlock() }; return continuations.count }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            lock.lock()
            continuations.append(continuation)
            lock.unlock()
        }
    }

    func send(_ event: ChatStreamEvent) {
        lock.lock(); let current = continuations.last; lock.unlock()
        current?.yield(event)
    }

    func finish() {
        lock.lock(); let current = continuations.last; lock.unlock()
        current?.finish()
    }
}

@MainActor
private func eventually(_ what: Comment, _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Timed out waiting: \(what)")
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// The bubble the iPhone list draws for `message` (`MessageListView`): the
/// model's stage goes in through `ReplyWait.stage(for:pending:)`.
@MainActor
private func listBubble(_ message: ChatMessage, _ model: ChatViewModel, lessonStyle: Bool) -> MessageBubbleView {
    MessageBubbleView(message: message, lessonStyle: lessonStyle, showAvatar: !lessonStyle,
                      replyWait: ReplyWait.stage(for: message, pending: model.replyWait))
}

@Suite("Slow reply, live: the waiting line moves on in the row the list draws")
@MainActor
struct ReplyWaitLiveTests {

    @Test("A reply with no word yet says Still thinking at 6 s and Taking longer at 15 s, and its row redraws for each",
          arguments: [false, true])
    func waitingLineMovesOn(lessonStyle: Bool) async throws {
        let clock = ManualSleepClock()
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.sleepUntil = { await clock.sleep(until: $0) }
        model.timerNow = { clock.now }
        defer { clock.finish(); client.finish() }

        model.draft = "Why is the sky blue?"
        model.send()
        let placeholder = try #require(model.messages.last)
        let question = try #require(model.messages.first)
        #expect(ReplyWait.isAwaitingFirstWord(placeholder))
        #expect(model.replyWait == PendingReplyWait(messageID: placeholder.id, stage: .thinking))

        // One timer, for the first move, 6 s in.
        await eventually("the 6 s timer") { clock.pending == 1 }
        #expect(clock.pendingDeadlines.allSatisfy { abs($0 - 6) < 0.5 })

        let atStart = listBubble(placeholder, model, lessonStyle: lessonStyle)
        let questionAtStart = listBubble(question, model, lessonStyle: lessonStyle)
        #expect(atStart.replyWait.text == "Merc is thinking…")

        clock.advance(by: 5.9)
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.replyWait?.stage == .thinking, "not before 6 s")

        clock.advance(by: 0.2)
        await eventually("Still thinking at 6 s") { model.replyWait?.stage == .stillThinking }
        let at6 = listBubble(placeholder, model, lessonStyle: lessonStyle)
        #expect(at6.replyWait.text == "Still thinking…")
        // The list skips rows equal to last time: this one must not be.
        #expect(at6 != atStart)
        // Every other row is unchanged, so it is skipped.
        #expect(listBubble(question, model, lessonStyle: lessonStyle) == questionAtStart)

        await eventually("the 15 s timer") { clock.pending == 1 }
        clock.advance(by: 8.8)
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.replyWait?.stage == .stillThinking, "not before 15 s")
        clock.advance(by: 0.2)
        await eventually("Taking longer at 15 s") { model.replyWait?.stage == .takingLonger }
        let at15 = listBubble(placeholder, model, lessonStyle: lessonStyle)
        #expect(at15.replyWait.text == "Taking a little longer than usual…")
        #expect(at15 != at6)

        // That's the last move: no timer left ticking.
        try await Task.sleep(for: .milliseconds(20))
        #expect(clock.pending == 0)

        // The first word replaces the line; the settled row no longer
        // carries the wait.
        client.send(.delta(text: "Light scatters."))
        await eventually("the first word") { model.messages.last?.content.isEmpty == false }
        let replying = try #require(model.messages.last)
        #expect(listBubble(replying, model, lessonStyle: lessonStyle).replyWait == .thinking)
    }

    @Test("A reply whose first word comes quickly never moves the line on")
    func quickReplyStaysPut() async throws {
        let clock = ManualSleepClock()
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.sleepUntil = { await clock.sleep(until: $0) }
        model.timerNow = { clock.now }
        defer { clock.finish(); client.finish() }

        model.draft = "Hi"
        model.send()
        let placeholderID = try #require(model.messages.last?.id)
        await eventually("the request") { client.streams == 1 }
        client.send(.delta(text: "Hello"))
        await eventually("the first word") { model.messages.last?.content.isEmpty == false }

        clock.advance(by: 20)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.replyWait == PendingReplyWait(messageID: placeholderID, stage: .thinking))
        #expect(clock.pending == 0)
    }

    @Test("Retry starts the line again, and the old attempt's timer can't move it")
    func retryStartsAgain() async throws {
        let clock = ManualSleepClock()
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.sleepUntil = { await clock.sleep(until: $0) }
        model.timerNow = { clock.now }
        defer { clock.finish(); client.finish() }

        model.draft = "Hi"
        model.send()
        await eventually("the 6 s timer") { clock.pending == 1 }
        clock.advance(by: 6.1)
        await eventually("Still thinking") { model.replyWait?.stage == .stillThinking }
        await eventually("the request") { client.streams == 1 }
        client.send(.streamError(message: "upstream_timeout"))
        client.finish()
        await eventually("the failure") { if case .failed = model.phase { return true } else { return false } }

        model.retry()
        let second = try #require(model.messages.last)
        #expect(model.replyWait == PendingReplyWait(messageID: second.id, stage: .thinking))
        #expect(listBubble(second, model, lessonStyle: false).replyWait.text == "Merc is thinking…")
        await eventually("the new 6 s timer") { clock.pending >= 1 }
        clock.advance(by: 6.1)
        await eventually("the new attempt moves on") { model.replyWait?.stage == .stillThinking }
        #expect(model.replyWait?.messageID == second.id)
    }

    #if os(macOS)
    @Test("The Mac row redraws for each move too")
    func macRow() {
        let placeholder = ChatMessage(role: .assistant, content: "", status: .streaming)
        let rows = ReplyWait.allCases.map { wait in
            NightMessageRow(message: placeholder, style: .chat,
                            replyWait: ReplyWait.stage(for: placeholder,
                                                       pending: PendingReplyWait(messageID: placeholder.id, stage: wait)))
        }
        #expect(rows[0] != rows[1])
        #expect(rows[1] != rows[2])
        #expect(rows[2] != rows[3], "checking his work")
        #expect(rows.map(\.replyWait) == ReplyWait.allCases)
    }
    #endif
}

private let rateLimitCopy = "You're moving fast! Take a moment to think about what we've discussed so far. You can send again in 3 seconds."

@Suite("Retry countdown, live: the model counts down and the footer draws it")
@MainActor
struct RetryCountdownLiveTests {

    @Test("A per-minute refusal counts Retry down a second at a time, then gives it back")
    func countsDown() async throws {
        let clock = ManualSleepClock()
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.sleepUntil = { await clock.sleep(until: $0) }
        model.timerNow = { clock.now }
        defer { clock.finish(); client.finish() }

        model.draft = "Hello"
        model.send()
        await eventually("the request") { client.streams == 1 }
        client.send(.refusal(code: "rate_limited", message: rateLimitCopy, retryAfter: 3))
        client.finish()
        await eventually("the refusal") { if case .failed = model.phase { return true } else { return false } }

        #expect(model.retrySecondsLeft == 3)
        #expect(RetryCountdown.title(secondsLeft: model.retrySecondsLeft) == "Retry in 3s")
        model.retry()
        #expect(model.messages.last?.status != .streaming, "too soon: Retry does nothing")

        // Half a second into the hold, nothing has changed yet.
        clock.advance(by: 0.5)
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.retrySecondsLeft == 3)

        var shown: [Int?] = [model.retrySecondsLeft]
        for _ in 0..<3 {
            let before = model.retrySecondsLeft
            clock.advance(by: 1.0)
            await eventually("the next second") { model.retrySecondsLeft != before }
            shown.append(model.retrySecondsLeft)
        }
        #expect(shown == [3, 2, 1, nil])
        #expect(model.retryAvailableAt == nil)
        #expect(RetryCountdown.title(secondsLeft: model.retrySecondsLeft) == "Retry")

        // And Retry works again.
        model.retry()
        #expect(model.messages.last?.status == .streaming)
    }

    @Test("A failure Retry can't help shows no countdown")
    func noCountdownWithoutHold() async throws {
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.draft = "Hello"
        model.send()
        await eventually("the request") { client.streams == 1 }
        client.send(.streamError(message: "upstream_timeout"))
        client.finish()
        await eventually("the failure") { if case .failed = model.phase { return true } else { return false } }
        #expect(model.retrySecondsLeft == nil)
    }
}

// Retention audit 2026-12-16, finding 1: a homework or writing reply the
// server holds back to check streams nothing for seconds. The server says so
// first (a `status` frame, `.status(.checking)`), and the waiting line moves
// to "Merc is checking his work…" — a stage of the same model-driven wait,
// so the row redraws for it — until the first word replaces it. VoiceOver
// hears it once (`ReplyWait.checking.announcement`, said on the move up).

@Suite("Held-back reply, live: the waiting line says Merc is checking his work")
@MainActor
struct HeldReplyLiveTests {

    private func start(_ draft: String = "what is 3x+5 = 20") async throws
        -> (ChatViewModel, HeldChatClient, ManualSleepClock, ChatMessage) {
        let clock = ManualSleepClock()
        let client = HeldChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "sess" })
        model.sleepUntil = { await clock.sleep(until: $0) }
        model.timerNow = { clock.now }
        model.draft = draft
        model.send()
        let placeholder = try #require(model.messages.last)
        await eventually("the request") { client.streams == 1 }
        await eventually("the 6 s timer") { clock.pending == 1 }
        return (model, client, clock, placeholder)
    }

    @Test("A status frame moves the waiting row to checking, the row redraws, and the first word replaces it",
          arguments: [false, true])
    func checkingUntilText(lessonStyle: Bool) async throws {
        let (model, client, clock, placeholder) = try await start()
        defer { clock.finish(); client.finish() }
        let question = try #require(model.messages.first)
        let atStart = listBubble(placeholder, model, lessonStyle: lessonStyle)
        let questionAtStart = listBubble(question, model, lessonStyle: lessonStyle)
        #expect(atStart.replyWait == .thinking)

        client.send(.status(.checking))
        await eventually("checking") { model.replyWait?.stage == .checking }
        #expect(model.replyWait?.messageID == placeholder.id)
        #expect(model.phase == .sending, "still waiting for words")
        let checking = listBubble(placeholder, model, lessonStyle: lessonStyle)
        #expect(checking.replyWait.text == "Merc is checking his work…")
        // The list skips rows equal to last time: this one must not be.
        #expect(checking != atStart)
        #expect(listBubble(question, model, lessonStyle: lessonStyle) == questionAtStart)

        // The clock no longer moves it on: a held reply is slow by design.
        clock.advance(by: 20)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.replyWait?.stage == .checking)

        client.send(.delta(text: "What could you do to both sides first?"))
        await eventually("the first word") { model.messages.last?.content.isEmpty == false }
        let replying = try #require(model.messages.last)
        #expect(listBubble(replying, model, lessonStyle: lessonStyle).replyWait == .thinking,
                "the words replace the line")
        client.send(.complete(ChatResponse(reply: "What could you do to both sides first?", mode: "socratic", streak: 1)))
        client.finish()
        await eventually("the reply lands") { model.phase == .idle }
    }

    @Test("Checking replaces a thinking line that has already moved on, and stays")
    func checkingAfterStillThinking() async throws {
        let (model, client, clock, placeholder) = try await start()
        defer { clock.finish(); client.finish() }
        clock.advance(by: 6.1)
        await eventually("Still thinking") { model.replyWait?.stage == .stillThinking }
        let at6 = listBubble(placeholder, model, lessonStyle: false)

        client.send(.status(.checking))
        await eventually("checking") { model.replyWait?.stage == .checking }
        let checking = listBubble(placeholder, model, lessonStyle: false)
        #expect(checking != at6)
        #expect(checking.replyWait > at6.replyWait, "a move up, so VoiceOver hears it")

        clock.advance(by: 10)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.replyWait?.stage == .checking, "15 s does not override checking")
    }

    @Test("A status after text has started is ignored: the words already show")
    func statusAfterTextIgnored() async throws {
        let (model, client, clock, _) = try await start()
        defer { clock.finish(); client.finish() }
        client.send(.delta(text: "What could "))
        await eventually("streaming") { model.phase == .streaming }
        client.send(.status(.checking))
        client.send(.delta(text: "you do first?"))
        await eventually("the rest") { model.messages.last?.content == "What could you do first?" }
        #expect(model.replyWait?.stage == .thinking)
    }

    @Test("A held reply that fails stops drawing checking; Retry starts at thinking")
    func failedWhileHeld() async throws {
        let (model, client, clock, _) = try await start()
        defer { clock.finish(); client.finish() }
        client.send(.status(.checking))
        await eventually("checking") { model.replyWait?.stage == .checking }
        client.send(.streamError(message: "upstream_timeout"))
        client.finish()
        await eventually("the failure") { if case .failed = model.phase { return true } else { return false } }
        let failed = try #require(model.messages.last)
        #expect(ReplyWait.stage(for: failed, pending: model.replyWait) == .thinking)

        model.retry()
        let second = try #require(model.messages.last)
        #expect(model.replyWait == PendingReplyWait(messageID: second.id, stage: .thinking))
        #expect(listBubble(second, model, lessonStyle: false).replyWait.text == "Merc is thinking…")
    }

    @Test("The checking copy makes no promise it can't keep")
    func honestCopy() {
        for line in [ReplyWait.checking.text, ReplyWait.checking.accessibilityLabel, ReplyWait.checking.announcement ?? ""] {
            for banned in HonestCopy.banned {
                #expect(line.range(of: banned, options: [.regularExpression, .caseInsensitive]) == nil, "\(line) / \(banned)")
            }
        }
    }
}
