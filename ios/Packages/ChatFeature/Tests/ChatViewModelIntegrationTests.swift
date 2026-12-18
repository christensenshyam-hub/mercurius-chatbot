import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// MARK: - Controllable chat client
//
// The existing `FakeChatClient` (in ChatViewModelTests.swift) yields all
// events in a tight Task loop, so by the time the consumer observes state
// the stream has already completed. That's fine for final-state assertions
// but wrong for **intermediate** ones: "does the assistant bubble grow
// incrementally?", "does phase transition .sending → .streaming on the
// first delta?", "does cancel() interrupt an in-flight stream?".
//
// `ControllableChatClient` gives tests explicit control over when each
// event arrives. The test emits one event, polls until the view model
// observes it, emits the next, and so on.

/// A ChatStreaming stub whose event stream is driven event-by-event from
/// the test.
///
/// All control methods (`emit`, `finish`, `fail`) are `async` because a
/// freshly-spawned streaming task hasn't yet subscribed to the stream at
/// the moment `send()` returns. Each control method internally polls for
/// the continuation to exist before acting — otherwise yielded events
/// would be silently dropped.
final class ControllableChatClient: ChatStreaming, @unchecked Sendable {

    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation?
    private(set) var callCount: Int = 0
    /// The wire history of every request, in order.
    private(set) var receivedMessages: [[ChatMessageDTO]] = []

    func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        lock.lock()
        callCount += 1
        receivedMessages.append(messages)
        lock.unlock()
        return AsyncThrowingStream { continuation in
            self.lock.lock()
            self.continuation = continuation
            self.lock.unlock()
        }
    }

    private func readyContinuation(
        timeout: Duration = .seconds(10)
    ) async -> AsyncThrowingStream<ChatStreamEvent, Error>.Continuation? {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            lock.lock()
            if let cont = continuation {
                lock.unlock()
                return cont
            }
            lock.unlock()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    /// Emit a single event to the current stream.
    func emit(_ event: ChatStreamEvent) async {
        guard let cont = await readyContinuation() else {
            Issue.record("ControllableChatClient.emit: continuation never became ready")
            return
        }
        cont.yield(event)
        // Yield so the consuming for-await loop can pick up the event
        // before the test's next assertion runs.
        await Task.yield()
    }

    /// Close the stream cleanly (no terminal event).
    func finish() async {
        guard let cont = await readyContinuation() else {
            Issue.record("ControllableChatClient.finish: continuation never became ready")
            return
        }
        lock.lock()
        continuation = nil
        lock.unlock()
        cont.finish()
        await Task.yield()
    }

    /// Close the stream with an error (transport-level failure, not a
    /// `streamError` event).
    func fail(with error: Error) async {
        guard let cont = await readyContinuation() else {
            Issue.record("ControllableChatClient.fail: continuation never became ready")
            return
        }
        lock.lock()
        continuation = nil
        lock.unlock()
        cont.finish(throwing: error)
        await Task.yield()
    }
}

// MARK: - Test helpers

@MainActor
private func makeModel(
    chat: ControllableChatClient,
    mode: FakeModeClient = FakeModeClient(),
    sessionId: String = "test-session"
) -> ChatViewModel {
    ChatViewModel(
        chatClient: chat,
        modeClient: mode,
        sessionIdProvider: { sessionId }
    )
}

/// Poll until `condition()` holds, or `Issue.record` on timeout.
/// Lets tests wait for the view model to pick up events without sleeping
/// for a fixed interval on every call (flaky under load).
@MainActor
private func waitFor(
    _ label: String,
    timeout: Duration = .seconds(10),
    condition: @escaping () -> Bool
) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timeout waiting for: \(label)")
}

private func sampleComplete(
    reply: String = "Hi there!",
    mode: String = "socratic",
    lessonComplete: Bool? = nil
) -> ChatStreamEvent {
    .complete(
        ChatResponse(
            reply: reply,
            mode: mode,
            streak: 1,
            lessonComplete: lessonComplete
        )
    )
}

// MARK: - Streaming lifecycle

@Suite("ChatViewModel streaming lifecycle")
@MainActor
struct StreamingLifecycleTests {

    @Test("Phase transitions: idle → sending → streaming → idle")
    func phaseTransitions() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        #expect(model.phase == .idle)

        model.draft = "Hello"
        model.send()
        // After send() returns the task hasn't necessarily run yet, but
        // the synchronous state update must already be .sending.
        #expect(model.phase == .sending)
        #expect(model.messages.count == 2)  // user + placeholder

        // First delta transitions sending → streaming.
        await client.emit(.delta(text: "Hi"))
        await waitFor("phase == .streaming") { model.phase == .streaming }

        // Complete ends the stream; phase returns to idle.
        await client.emit(sampleComplete(reply: "Hi there!"))
        await waitFor("phase == .idle") { model.phase == .idle }
    }

    @Test("Assistant content grows incrementally as deltas arrive")
    func incrementalContent() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        // Placeholder starts empty.
        await waitFor("placeholder exists") {
            model.messages.last?.role == .assistant
        }
        #expect(model.messages.last?.content == "")

        await client.emit(.delta(text: "Hel"))
        await waitFor("delta 1 observed") { model.messages.last?.content == "Hel" }

        await client.emit(.delta(text: "lo, "))
        await waitFor("delta 2 observed") { model.messages.last?.content == "Hello, " }

        await client.emit(.delta(text: "world!"))
        await waitFor("delta 3 observed") { model.messages.last?.content == "Hello, world!" }

        await client.emit(sampleComplete(reply: "Hello, world!"))
        await waitFor("stream finalized") { model.phase == .idle }
    }

    @Test("Server reply overrides concatenated deltas on finalize")
    func serverReplyWinsOverDeltas() async {
        // Servers sometimes drop a token during streaming. The contract:
        // on `.complete`, use the full reply rather than the concatenated
        // deltas so users see the authoritative content.
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        await client.emit(.delta(text: "Hel"))
        await client.emit(.delta(text: "lo"))   // deltas add up to "Hello"
        await client.emit(sampleComplete(reply: "Hello, world!"))  // server has more

        await waitFor("phase == .idle") { model.phase == .idle }
        #expect(model.messages.last?.content == "Hello, world!")
    }

    @Test("A reply cut off mid-stream (deltas, no .complete) fails retryably and is not saved")
    func streamClosedWithoutCompleteKeepsDeltaContent() async {
        // The server always ends a finished reply with `.complete`, so a
        // stream that closes after some deltas without one was cut off. The
        // half-sentence stays visible on a failed bubble with Retry — it is
        // never saved as a finished reply.
        let store = InMemoryChatStore()
        let client = ControllableChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "test-session" }, store: store)
        model.draft = "Hi"
        model.send()

        await client.emit(.delta(text: "Partial"))
        await client.emit(.delta(text: " response"))
        await waitFor("deltas rendered") {
            model.messages.last?.content == "Partial response"
        }

        await client.finish()
        await waitFor("failed after close") {
            if case .failed = model.phase { return true }
            return false
        }
        let reason = "The connection dropped. Try again."
        #expect(model.phase == .failed(reason: reason, isRetryable: true))
        #expect(model.messages.last?.content == "Partial response",
                "the streamed text stays on the failed bubble")
        #expect(model.messages.last?.status == .failed(reason: reason))

        // Only the student's turn was saved; the cut-off reply was not.
        let convoId = try? #require(store.latestConversationId())
        let saved = convoId.map { store.loadMessages(conversationId: $0) } ?? []
        #expect(saved.map(\.role) == ["user"])
        #expect(saved.map(\.content) == ["Hi"])
    }

    @Test("Retry after a cut-off reply replays the same turn and completes normally")
    func retryAfterCutOffReplyCompletes() async {
        let store = InMemoryChatStore()
        let client = ControllableChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "test-session" }, store: store)
        model.draft = "Hi"
        model.send()

        await client.emit(.delta(text: "Partial"))
        await waitFor("delta rendered") { model.messages.last?.content == "Partial" }
        await client.finish()
        await waitFor("failed after close") {
            if case .failed = model.phase { return true }
            return false
        }

        model.retry()
        await waitFor("second stream starts") { client.callCount == 2 }
        #expect(client.receivedMessages.last == client.receivedMessages.first,
                "Retry sends the same request again")

        await client.emit(.delta(text: "Full"))
        await client.emit(sampleComplete(reply: "Full answer."))
        await waitFor("retry completes") { model.phase == .idle }

        #expect(model.messages.map(\.role) == [.user, .assistant],
                "the failed bubble is replaced, not stacked")
        #expect(model.messages.last?.content == "Full answer.")
        #expect(model.messages.last?.status == .idle)
        let convoId = try? #require(store.latestConversationId())
        let saved = convoId.map { store.loadMessages(conversationId: $0) } ?? []
        #expect(saved.map(\.content) == ["Hi", "Full answer."],
                "only the finished reply is saved")
    }

    @Test("Moving on after a cut-off reply (no .complete) keeps it as an interrupted, saved turn")
    func movingOnAfterCutOffReplyKeepsItInterrupted() async {
        let store = InMemoryChatStore()
        let client = ControllableChatClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "test-session" }, store: store)
        model.draft = "Hi"
        model.send()

        await client.emit(.delta(text: "Partial"))
        await waitFor("delta rendered") { model.messages.last?.content == "Partial" }
        await client.finish()
        await waitFor("failed after close") {
            if case .failed = model.phase { return true }
            return false
        }

        model.draft = "Go on"
        model.send()
        await waitFor("second stream starts") { client.callCount == 2 }

        #expect(model.messages.map(\.role) == [.user, .assistant, .user, .assistant])
        #expect(model.messages[1].status == .interrupted)
        #expect(model.messages[1].content == "Partial")
        #expect(client.receivedMessages.last?.map(\.content) == ["Hi", "Partial", "Go on"],
                "the cut-off text goes on the wire as Merc's turn")
        let convoId = try? #require(store.latestConversationId())
        let saved = convoId.map { store.loadMessages(conversationId: $0) } ?? []
        #expect(saved.map(\.content) == ["Hi", "Partial", "Go on"],
                "the cut-off turn is saved once the student moves on")

        await client.emit(sampleComplete(reply: "Sure."))
        await waitFor("settled") { model.phase == .idle }
    }

    @Test("Stream closes with no deltas and no complete → retryable error")
    func streamClosedWithNoContentIsRetryableError() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        await client.finish()
        await waitFor("phase becomes .failed") {
            if case .failed = model.phase { return true }
            return false
        }
        guard case .failed(_, let isRetryable) = model.phase else {
            Issue.record("Expected .failed phase")
            return
        }
        #expect(isRetryable, "Connection drops should be retryable")
    }
}

// MARK: - Cancel behavior

@Suite("ChatViewModel cancel behavior")
@MainActor
struct CancelTests {

    @Test("cancel() during streaming marks the assistant bubble failed")
    func cancelDuringStreaming() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        await client.emit(.delta(text: "Starting"))
        await waitFor("first delta observed") {
            model.messages.last?.content == "Starting"
        }

        model.cancel()

        // cancel() synchronously sets phase to .failed.
        if case .failed(let reason, let retryable) = model.phase {
            #expect(reason == "Cancelled.")
            #expect(retryable)
        } else {
            Issue.record("Expected .failed after cancel(), got \(model.phase)")
        }
        // And the assistant bubble keeps whatever content was streamed,
        // but its status is failed.
        #expect(model.messages.last?.role == .assistant)
        if case .failed = model.messages.last?.status {
            // expected
        } else {
            Issue.record("Expected assistant status .failed after cancel()")
        }
    }

    @Test("cancel() while idle is harmless")
    func cancelWhileIdleDoesNothingBad() {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        // No crash, no spurious state change.
        model.cancel()
        // `cancel()` currently always sets phase to .failed even from
        // idle — document that by asserting it, so if we ever guard
        // against it (better UX), the test catches the change.
        if case .failed = model.phase {
            // current contract
        } else {
            Issue.record("Expected cancel() from idle to produce a .failed sentinel — if this test fails, the contract changed intentionally and should be updated.")
        }
    }
}

// MARK: - Edge cases

@Suite("ChatViewModel edge cases")
@MainActor
struct EdgeCaseTests {

    @Test("Second send() while streaming is ignored (no duplicate request)")
    func concurrentSendIgnored() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        model.draft = "First"
        model.send()
        #expect(model.phase == .sending)

        // Second send while the first is still in flight — the
        // synchronous phase guard in `send()` should short-circuit this.
        model.draft = "Second"
        model.send()

        // Verify synchronous guard worked: phase unchanged, and the
        // second draft never became a user message.
        #expect(model.phase == .sending)
        let userMessages = model.messages.filter { $0.role == .user }
        #expect(userMessages.count == 1)
        #expect(userMessages.first?.content == "First")

        // Drive the stream to completion. `emit()` only returns once
        // the continuation is live — i.e. after streamChat() has been
        // called. That's the sync point we need to assert on callCount.
        await client.emit(sampleComplete(reply: "ok"))
        await waitFor("phase idle") { model.phase == .idle }

        #expect(
            client.callCount == 1,
            "Second send() must not trigger a second streamChat call"
        )
    }

    @Test("Send after a failed attempt removes the failed assistant bubble")
    func sendAfterFailureDropsFailedBubble() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        // First attempt fails.
        model.draft = "First"
        model.send()
        await client.fail(with: APIError.offline)
        await waitFor("first attempt fails") {
            if case .failed = model.phase { return true }
            return false
        }
        // We should have user + failed assistant bubble.
        #expect(model.messages.count == 2)
        if case .failed = model.messages.last?.status {
            // expected
        } else {
            Issue.record("Expected failed assistant after transport error")
        }

        // Second attempt: fresh send, should drop the failed assistant
        // and append a new user + placeholder pair.
        model.draft = "Second"
        model.send()

        // Now we expect: First (user), Second (user), placeholder (assistant)
        let roles = model.messages.map(\.role)
        #expect(roles == [.user, .user, .assistant],
                "Expected the failed assistant to be removed and a new pair appended")
        #expect(model.messages[1].content == "Second")

        // Cleanup
        await client.emit(sampleComplete(reply: "ok"))
        await waitFor("phase idle") { model.phase == .idle }
    }

    @Test("Retry after a transient failure fires a fresh stream")
    func retryFiresFreshStream() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        // First attempt: fail.
        model.draft = "Ping"
        model.send()
        await client.fail(with: APIError.timeout)
        await waitFor("first attempt fails") {
            if case .failed = model.phase { return true }
            return false
        }
        #expect(client.callCount == 1)

        // Retry: should call streamChat again with the preserved user
        // message "Ping".
        model.retry()
        await waitFor("second stream starts") { client.callCount == 2 }

        await client.emit(sampleComplete(reply: "Pong"))
        await waitFor("retry completes") { model.phase == .idle }
        #expect(model.messages.last?.content == "Pong")
    }
}

// MARK: - Server-driven state

@Suite("ChatViewModel server-driven state")
@MainActor
struct ServerDrivenStateTests {

    @Test("A reply in another mode than the thread's keeps the thread's mode and moves the server back")
    func sessionModeDriftRealigns() async {
        // A session minted by a Settings reset starts in Socratic, and a
        // reinstall keeps the Keychain id (and its server mode) but not the
        // threads — either way the reply's mode can disagree with the thread.
        let client = ControllableChatClient()
        let mode = FakeModeClient()
        let model = makeModel(chat: client, mode: mode)
        #expect(model.currentMode == .socratic)

        model.draft = "Is homework good?"
        model.send()
        await client.emit(sampleComplete(reply: "Resolved: homework should be banned.", mode: "debate"))

        await waitFor("server realigned") { mode.calls.count == 1 }
        #expect(model.phase == .idle)
        #expect(model.currentMode == .socratic, "the pill stays on the thread's mode")
        #expect(mode.calls.first?.mode == .socratic)
        #expect(mode.calls.first?.sessionId == "test-session")
    }

    @Test("A reply in the thread's own mode makes no mode call")
    func matchingModeNoRealign() async {
        let client = ControllableChatClient()
        let mode = FakeModeClient()
        let model = makeModel(chat: client, mode: mode)

        model.draft = "Hi"
        model.send()
        await client.emit(sampleComplete(reply: "Hello.", mode: "socratic"))

        await waitFor("phase idle") { model.phase == .idle }
        #expect(mode.calls.isEmpty)
    }

    @Test("Unknown mode string from server is ignored (no crash, no change)")
    func unknownModeIgnored() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        model.draft = "Hi"
        model.send()
        await client.emit(sampleComplete(reply: "ok", mode: "zen-master-mode"))

        await waitFor("phase idle") { model.phase == .idle }
        #expect(model.currentMode == .socratic, "Unknown modes mustn't silently unset the current one")
    }
}

// MARK: - startNewConversation

@Suite("ChatViewModel.startNewConversation")
@MainActor
struct StartNewConversationTests {

    @Test("Clears messages, draft, and returns phase to .idle")
    func clearsState() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        // Put the model into a non-idle state with messages.
        model.draft = "Hi"
        model.send()
        await client.emit(sampleComplete(reply: "Hello!"))
        await waitFor("first exchange done") { model.phase == .idle }
        #expect(model.messages.count == 2)
        model.draft = "drafting something"  // unsent draft
        #expect(model.phase == .idle)

        model.startNewConversation()

        #expect(model.messages.isEmpty)
        #expect(model.draft.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("Mode is preserved")
    func preservesPreferences() async {
        let client = ControllableChatClient()
        let mode = FakeModeClient()
        mode.outcome = .success(.init(mode: "debate", unlocked: false))
        let model = makeModel(chat: client, mode: mode)

        await model.switchMode(to: .debate)
        #expect(model.currentMode == .debate)

        model.startNewConversation()

        #expect(model.currentMode == .debate, "Mode should survive startNewConversation()")
    }

    @Test("Starting over under a new session id returns to Socratic, the new session's mode")
    func startOverResetsMode() async {
        let mode = FakeModeClient()
        mode.outcome = .success(.init(mode: "debate", unlocked: false))
        let store = InMemoryChatStore()
        let model = ChatViewModel(chatClient: ControllableChatClient(), modeClient: mode,
                                  sessionIdProvider: { "s" }, store: store)
        await model.switchMode(to: .debate)
        #expect(model.currentMode == .debate)

        store.deleteAll()
        model.startOverForNewSession()

        #expect(model.currentMode == .socratic)
        let id = try? #require(model.conversationId)
        #expect(id.flatMap { store.loadConversation(conversationId: $0)?.mode } == "socratic",
                "the fresh thread is filed under the mode its replies will come in")
    }

    @Test("Cancels an in-flight stream silently (no failure bubble)")
    func cancelsInFlightStream() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)

        model.draft = "Starting something"
        model.send()
        await client.emit(.delta(text: "Some"))
        await waitFor("first delta arrived") {
            model.messages.last?.content == "Some"
        }
        #expect(model.phase == .streaming)

        model.startNewConversation()

        // No "Cancelled." bubble should remain — unlike `cancel()`,
        // this is a clean slate, not a stop button.
        #expect(model.messages.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("With a store, creates a new conversation record")
    func createsNewConversation() async {
        let store = InMemoryChatStore()
        let client = ControllableChatClient()
        let model = ChatViewModel(
            chatClient: client,
            modeClient: FakeModeClient(),
            sessionIdProvider: { "sid" },
            store: store
        )

        // Send a message to persist something in the first conversation.
        model.draft = "first convo"
        model.send()
        await client.emit(sampleComplete(reply: "ok"))
        await waitFor("first exchange done") { model.phase == .idle }

        let firstConvoId = store.latestConversationId()
        #expect(firstConvoId != nil)
        #expect(store.loadMessages(conversationId: firstConvoId!).count == 2)

        model.startNewConversation()

        let secondConvoId = store.latestConversationId()
        #expect(secondConvoId != nil)
        #expect(secondConvoId != firstConvoId, "A new conversation should be created")
        #expect(store.loadMessages(conversationId: secondConvoId!).isEmpty)
        // First conversation is preserved in history.
        #expect(store.loadMessages(conversationId: firstConvoId!).count == 2)
    }

    @Test("Without a store, still clears state without crashing")
    func noStoreIsFine() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)  // no store

        model.draft = "Hi"
        model.send()
        await client.emit(sampleComplete(reply: "ok"))
        await waitFor("first exchange done") { model.phase == .idle }

        model.startNewConversation()
        #expect(model.messages.isEmpty)
        #expect(model.phase == .idle)
    }
}

// MARK: - SSE parser → ChatViewModel round-trip
//
// These tests wire the real `SSEParser` + `parseChatEvent` up to the real
// `ChatViewModel`, driven by raw SSE payload strings that match the server's
// wire format. They catch contract drift between the parser and the view
// model — e.g. a server adding a new required field to the `complete` event
// that breaks deserialization, or the view model no longer honoring `mode`.

/// Feed raw SSE payload strings through `parseChatEvent` and emit the
/// resulting events to a `ControllableChatClient`.
@MainActor
private func driveFromSSEPayloads(
    _ payloads: [String],
    into client: ControllableChatClient
) async throws {
    for payload in payloads {
        if let event = try parseChatEvent(from: payload) {
            await client.emit(event)
        }
    }
}

@Suite("SSE parser → ChatViewModel round-trip")
@MainActor
struct SSERoundTripTests {

    @Test("Raw SSE payloads flow through parser into the view model")
    func endToEndDelivery() async throws {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hello"
        model.send()

        // Mirrors the server's wire format: two deltas and a complete.
        let payloads = [
            #"{"type":"delta","text":"Hi"}"#,
            #"{"type":"delta","text":" there!"}"#,
            #"""
            {"type":"complete","reply":"Hi there!","sessionId":"test-session","mode":"socratic","unlocked":false,"streak":1,"difficulty":1}
            """#,
        ]
        try await driveFromSSEPayloads(payloads, into: client)

        await waitFor("stream finalized") { model.phase == .idle }
        #expect(model.messages.last?.content == "Hi there!")
        #expect(model.messages.last?.role == .assistant)
        #expect(model.messages.last?.status == .idle)
    }

    @Test("`[DONE]` terminator between events is tolerated")
    func doneTerminatorNoOp() async throws {
        // The server sometimes appends `data: [DONE]` before closing. The
        // parser returns nil for that payload — the view model should
        // neither crash nor treat it as an error.
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        // `[DONE]` parses to nil; skipped silently. Then a real complete.
        if let ev = try parseChatEvent(from: "[DONE]") {
            Issue.record("[DONE] should parse to nil, got \(ev)")
        }
        let payloads = [
            #"{"type":"delta","text":"ok"}"#,
            #"""
            {"type":"complete","reply":"ok","sessionId":"test-session","mode":"socratic","unlocked":false,"streak":1,"difficulty":1}
            """#,
        ]
        try await driveFromSSEPayloads(payloads, into: client)

        await waitFor("phase idle") { model.phase == .idle }
        #expect(model.messages.last?.content == "ok")
    }

    @Test("A refusal frame flows through the parser as a non-retryable daily_limit failure, with its reset as a local time")
    func refusalFrameFlowsThroughParser() async throws {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        // 18:00 in New York (22:00Z); the frame's hour puts the reset at 7:00 PM.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let instant = ISO8601DateFormatter().date(from: "2026-10-18T22:00:00Z")!
        model.clock = LocalClock(now: { instant }, calendar: calendar, locale: Locale(identifier: "en_US"))
        model.draft = "Hi"
        model.send()

        // Exactly what `sendRefusal` writes on the SSE path, then [DONE].
        let payloads = [
            #"{"type":"error","code":"daily_limit","error":"You've used today's chat turns. Mercurius will be ready again tomorrow.","retryAfterSec":3600}"#,
            "[DONE]",
        ]
        try await driveFromSSEPayloads(payloads, into: client)

        await waitFor("phase becomes .failed") {
            if case .failed = model.phase { return true }
            return false
        }
        guard case .failed(let reason, let retryable) = model.phase else {
            Issue.record("Expected .failed, got \(model.phase)")
            return
        }
        #expect(reason.replacingOccurrences(of: "\u{202F}", with: " ")
            == "You've used today's chat turns. Try again after 7:00 PM.")
        #expect(!retryable)
    }

    @Test("A plain error frame (no refusal code) stays a retryable streamError")
    func plainErrorFrameStaysRetryable() async throws {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        model.draft = "Hi"
        model.send()

        try await driveFromSSEPayloads(
            [#"{"type":"error","code":"upstream_error","error":"Mercurius hit a snag. Try again in a moment."}"#],
            into: client
        )

        await waitFor("phase becomes .failed") {
            if case .failed = model.phase { return true }
            return false
        }
        #expect(model.phase == .failed(reason: "Mercurius hit a snag. Try again in a moment.", isRetryable: true))
    }
}

// MARK: - Lesson completion (marker fallback + flag + display sanitizing)

@Suite("ChatViewModel lesson completion")
@MainActor
struct LessonCompletionTests {

    @Test("Server `lessonComplete` flag fires completion (current backend)")
    func flagFiresCompletion() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }

        model.draft = "My answer"
        model.send()
        await client.emit(sampleComplete(reply: "Nice work.", lessonComplete: true))
        await waitFor("finalized") { model.phase == .idle }

        #expect(fired == 1)
        #expect(model.lessonCompletionEvents == 1)
    }

    @Test("A pass marker fires completion + is stripped (legacy backend, no flag)")
    func passMarkerFiresAndStrips() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }

        model.draft = "My answer"
        model.send()
        await client.emit(.delta(text: "Solid reasoning."))
        // Legacy/production: marker inline, NO lessonComplete flag.
        await client.emit(sampleComplete(reply: "Solid reasoning.\n\n[TEST_PASSED]"))
        await waitFor("finalized") { model.phase == .idle }

        #expect(fired == 1)
        #expect(model.lessonCompletionEvents == 1)
        // The control token must never survive into the visible transcript.
        #expect(model.messages.last?.content == "Solid reasoning.")
        #expect(model.messages.last?.content.contains("[TEST_PASSED]") == false)
    }

    @Test("A fail marker does NOT complete the lesson, and is stripped")
    func failMarkerDoesNotComplete() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }

        model.draft = "My answer"
        model.send()
        await client.emit(sampleComplete(reply: "Not yet — reconsider. [TEST_FAILED]"))
        await waitFor("finalized") { model.phase == .idle }

        #expect(fired == 0)
        #expect(model.lessonCompletionEvents == 0)
        #expect(model.messages.last?.content == "Not yet — reconsider.")
    }

    @Test("Non-lesson chat is never sanitized or treated as completion")
    func nonLessonUntouched() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)   // onLessonComplete stays nil → not a lesson
        model.draft = "Explain a literal token"
        model.send()
        await client.emit(sampleComplete(reply: "Use [TEST_PASSED] as a literal example."))
        await waitFor("finalized") { model.phase == .idle }

        #expect(model.lessonCompletionEvents == 0)
        #expect(model.messages.last?.content == "Use [TEST_PASSED] as a literal example.")
    }

    @Test("A pass token quoted mid-reply does NOT complete a lesson, and is scrubbed")
    func midReplyTokenDoesNotComplete() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }
        model.draft = "answer"
        model.send()
        // The model explains the markers — the token is NOT on its own line.
        await client.emit(sampleComplete(reply: "Never type [TEST_PASSED] yourself; the system handles it."))
        await waitFor("finalized") { model.phase == .idle }

        #expect(fired == 0)
        #expect(model.lessonCompletionEvents == 0)
        #expect(model.messages.last?.content.contains("[TEST_PASSED]") == false)
    }

    @Test("A marker-only reply substitutes a confirmation, never the raw token")
    func markerOnlyReplySubstitutes() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }
        model.draft = "answer"
        model.send()
        await client.emit(sampleComplete(reply: "[TEST_PASSED]"))
        await waitFor("finalized") { model.phase == .idle }

        #expect(fired == 1)
        #expect(model.messages.last?.content == "Lesson complete — nice work.")
        #expect(model.messages.last?.content.contains("[TEST_PASSED]") == false)
    }

    @Test("Completion still fires if the stream truncates after a pass marker (no .complete)")
    func truncatedStreamStillCompletes() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }
        model.draft = "answer"
        model.send()
        await client.emit(.delta(text: "Great work.\n"))
        await client.emit(.delta(text: "[TEST_PASSED]"))
        await client.finish()   // stream closes WITHOUT a .complete event
        await waitFor("finalized") { model.phase == .idle }

        // The pass marker proves the outcome: unlike any other cut-off
        // reply, this one finishes (no Retry) and the lesson completes.
        #expect(fired == 1)
        #expect(model.lessonCompletionEvents == 1)
        #expect(model.phase == .idle)
        #expect(model.messages.last?.status == .idle)
        #expect(model.messages.last?.content == "Great work.")
        #expect(model.messages.last?.content.contains("[TEST_PASSED]") == false)
    }

    @Test("A lesson reply cut off without a pass marker fails retryably and does not complete")
    func truncatedLessonStreamWithoutMarkerFails() async {
        let client = ControllableChatClient()
        let model = makeModel(chat: client)
        var fired = 0
        model.onLessonComplete = { fired += 1 }
        model.draft = "answer"
        model.send()
        await client.emit(.delta(text: "Good start, but"))
        await waitFor("delta rendered") { model.messages.last?.content == "Good start, but" }
        await client.finish()   // stream closes WITHOUT a .complete event
        await waitFor("failed") {
            if case .failed = model.phase { return true }
            return false
        }

        #expect(fired == 0)
        #expect(model.lessonCompletionEvents == 0)
        #expect(model.phase == .failed(reason: "The connection dropped. Try again.", isRetryable: true))
        #expect(model.messages.last?.content == "Good start, but")
    }
}
