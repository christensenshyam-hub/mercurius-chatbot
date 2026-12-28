import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Regression tests for the chat bugs fixed together (B01, B02, B03, B05/B12,
// B07). Each test reproduces what the student saw.

// MARK: - Helpers

@MainActor
private func settle(_ model: ChatViewModel, timeout: Duration = .seconds(10)) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        switch model.phase {
        case .idle, .failed: return
        case .sending, .streaming: try? await Task.sleep(for: .milliseconds(10))
        }
    }
    Issue.record("Timeout waiting for the model to settle (phase: \(model.phase))")
}

@MainActor
private func poll(_ label: String, timeout: Duration = .seconds(10), _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timeout waiting for: \(label)")
}

private func reply(_ text: String = "ok", mode: String = "socratic") -> ChatStreamEvent {
    .complete(ChatResponse(reply: text, mode: mode))
}

/// A mode client whose `changeMode` waits until the test releases it, so a
/// switch can be held open (slow school Wi-Fi).
private final class GatedModeClient: ModeChanging, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<APIClient.ModeChange, Error>?
    private var _calls: [ChatMode] = []
    var calls: [ChatMode] { lock.withLock { _calls } }

    func changeMode(to mode: ChatMode, sessionId: String) async throws -> APIClient.ModeChange {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                _calls.append(mode)
                self.continuation = continuation
            }
        }
    }

    func release(mode: String) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            let pending: CheckedContinuation<APIClient.ModeChange, Error>? = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            if let pending {
                pending.resume(returning: APIClient.ModeChange(mode: mode, unlocked: false))
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("GatedModeClient.release: no mode call to release")
    }
}

/// One fake server session: it holds a mode the way the real one does (in
/// its database, outliving the app), takes POST /api/mode, and answers every
/// chat turn in whatever mode it holds at that moment.
private final class FakeServerSession: ModeChanging, ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var _mode: ChatMode
    private var _modeAtEachTurn: [ChatMode] = []
    private var _modeCalls: [ChatMode] = []
    /// The next mode change reaches the server and applies, but its answer
    /// is lost on the way back (a timeout on slow school Wi-Fi).
    private var _loseNextModeAnswer = false

    init(mode: ChatMode) { _mode = mode }

    func loseNextModeAnswer() { lock.withLock { _loseNextModeAnswer = true } }

    var mode: ChatMode {
        get { lock.withLock { _mode } }
        set { lock.withLock { _mode = newValue } }
    }
    var modeAtEachTurn: [ChatMode] { lock.withLock { _modeAtEachTurn } }
    var modeCalls: [ChatMode] { lock.withLock { _modeCalls } }

    func changeMode(to mode: ChatMode, sessionId: String) async throws -> APIClient.ModeChange {
        let lost = lock.withLock {
            _modeCalls.append(mode)
            _mode = mode
            defer { _loseNextModeAnswer = false }
            return _loseNextModeAnswer
        }
        if lost { throw URLError(.timedOut) }
        return APIClient.ModeChange(mode: mode.rawValue, unlocked: false)
    }

    func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let mode = lock.withLock {
            _modeAtEachTurn.append(_mode)
            return _mode
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.complete(ChatResponse(reply: "A \(mode.rawValue) reply.", mode: mode.rawValue)))
            continuation.finish()
        }
    }
}

private struct InstantPreparer: ImagePreparing {
    func prepare(imageData: Data, fileName: String?) throws -> APIClient.ImageUploadInput {
        APIClient.ImageUploadInput(contentType: "image/jpeg", base64Data: "QUJD", fileName: nil)
    }
}

private final class HeldPreparer: ImagePreparing, @unchecked Sendable {
    let gate = DispatchSemaphore(value: 0)
    func prepare(imageData: Data, fileName: String?) throws -> APIClient.ImageUploadInput {
        gate.wait()
        return APIClient.ImageUploadInput(contentType: "image/jpeg", base64Data: "QUJD", fileName: nil)
    }
}

private final class CountingUploader: ImageUploading, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.withLock { _count } }
    func uploadImage(_ input: APIClient.ImageUploadInput, sessionId: String) async throws -> APIClient.ImageUploadResponse {
        lock.withLock { _count += 1 }
        return APIClient.ImageUploadResponse(id: "img_1", url: "/api/images/img_1", contentType: "image/jpeg",
                                             fileName: nil, size: 3, createdAt: "2026-12-16T00:00:00.000Z")
    }
}

@MainActor
private func waitForAttachment(_ model: ChatViewModel) async {
    await poll("photo prepared") { !model.isPreparingAttachment }
}

// MARK: - B01: Explain more replays the previous reply whole

@Suite("Explain more replays Merc's long reply whole (B01)")
@MainActor
struct ExplainMoreLongReplyTests {

    @Test("Explain more, and Retry of a failed one, send the previous reply uncut")
    func longReplyGoesOutWhole() async {
        let client = FakeChatClient()
        // ~5,400 UTF-16 units: an earlier Explain more's deep reply.
        let long = String(repeating: "Tokens are pieces of text. ", count: 200)
        #expect(long.utf16.count > ChatViewModel.latestTurnCharacterLimit)
        client.outcome = .events([reply(long)])
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "s" })
        model.draft = "What is a token?"
        model.send()
        await settle(model)

        client.outcome = .failure(APIError.offline)
        model.explainMore()
        await settle(model)
        let failed = client.receivedMessages.last ?? []
        #expect(failed.map(\.role) == ["user", "assistant", "user"])
        #expect(failed.dropFirst().first?.content.utf16.count == long.utf16.count, "the reply went out cut")
        #expect(failed.last?.content.hasPrefix("Explain more") == true)

        client.outcome = .events([reply("Deeper.")])
        model.retry()
        await settle(model)
        let retried = client.receivedMessages.last ?? []
        #expect(retried.map(\.role) == ["user", "assistant", "user"])
        #expect(retried.dropFirst().first?.content.utf16.count == long.utf16.count, "the retried reply went out cut")
    }

    @Test("A normal send still holds the student's own latest turn to what the server reads")
    func latestStudentTurnStillClamped() async {
        let client = FakeChatClient()
        client.outcome = .events([reply()])
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "s" })
        model.draft = String(repeating: "a", count: 3_000)
        model.send()
        await settle(model)
        #expect(client.receivedMessages.last?.last?.content.utf16.count == ChatViewModel.latestTurnCharacterLimit)
    }
}

// MARK: - B02: nothing is sent while a mode switch is in flight

@Suite("No reply starts while a mode switch is in flight (B02)")
@MainActor
struct SendDuringModeSwitchTests {

    @Test("Send and a quick reply wait for the switch; the draft is kept for the new mode")
    func sendRefusedDuringSwitch() async {
        let chat = FakeChatClient()
        chat.outcome = .events([reply("Resolved: it is.", mode: "debate")])
        let modes = GatedModeClient()
        let model = ChatViewModel(chatClient: chat, modeClient: modes, sessionIdProvider: { "s" })

        let switching = Task { await model.switchMode(to: .debate) }
        await poll("switch in flight") { model.modeSwitchInFlight == .debate }

        model.draft = "Is AI art real art?"
        model.send()
        model.sendQuickReply("I picked B) Yes")
        try? await Task.sleep(for: .milliseconds(50))

        #expect(model.messages.isEmpty, "the question was added to the thread being left")
        #expect(chat.receivedMessages.isEmpty, "a reply was requested mid-switch")
        #expect(model.draft == "Is AI art real art?")
        #expect(model.phase == .idle)

        await modes.release(mode: "debate")
        #expect(await switching.value)
        #expect(model.currentMode == .debate)

        model.send()
        await settle(model)
        #expect(model.messages.first?.content == "Is AI art real art?")
        #expect(model.messages.count == 2)
        #expect(chat.receivedMessages.count == 1)
    }

    @Test("Retry and Explain more wait for the switch too")
    func retryAndExplainMoreRefusedDuringSwitch() async {
        let chat = FakeChatClient()
        chat.outcome = .events([reply("Tokens are pieces of text.")])
        let modes = GatedModeClient()
        let model = ChatViewModel(chatClient: chat, modeClient: modes, sessionIdProvider: { "s" })
        model.draft = "What is a token?"
        model.send()
        await settle(model)

        let switching = Task { await model.switchMode(to: .debate) }
        await poll("switch in flight") { model.modeSwitchInFlight == .debate }
        model.explainMore()
        #expect(model.phase == .idle)
        #expect(chat.receivedMessages.count == 1)
        await modes.release(mode: "debate")
        _ = await switching.value

        // A failed reply, then a switch held open: Retry waits for it.
        chat.outcome = .failure(APIError.offline)
        model.draft = "Is homework good?"
        model.send()
        await settle(model)
        let requestsBefore = chat.receivedMessages.count
        let back = Task { await model.switchMode(to: .socratic) }
        await poll("switch in flight") { model.modeSwitchInFlight == .socratic }
        model.retry()
        #expect(chat.receivedMessages.count == requestsBefore)
        if case .failed = model.phase {} else { Issue.record("Retry ran mid-switch: \(model.phase)") }
        await modes.release(mode: "socratic")
        _ = await back.value
    }
}

// MARK: - B03: a [Q] pick sends only the pick

@Suite("A quiz pick leaves the composer alone (B03)")
@MainActor
struct QuickReplyComposerTests {

    @Test("The typed draft and the staged photo stay; the pick goes alone")
    func pickKeepsDraftAndPhoto() async {
        let chat = FakeChatClient()
        chat.outcome = .events([reply("Nice.")])
        let uploader = CountingUploader()
        let model = ChatViewModel(chatClient: chat, modeClient: FakeModeClient(), sessionIdProvider: { "s" },
                                  imageUploader: uploader, preparer: InstantPreparer())
        model.attachImage(data: Data([1]))
        await waitForAttachment(model)
        #expect(model.pendingImage != nil)
        model.draft = "I think it's B because"

        model.sendQuickReply("I picked B) A chunk of text")
        await settle(model)

        #expect(model.draft == "I think it's B because")
        #expect(model.pendingImage != nil)
        #expect(uploader.count == 0)
        #expect(chat.receivedImageIds == [nil])
        let sent = model.messages.first(where: { $0.role == .user })
        #expect(sent?.content == "I picked B) A chunk of text")
        #expect(sent?.image == nil)
    }

    @Test("A pick still goes while a photo is being prepared, and the photo still arrives")
    func pickWhilePhotoPrepares() async {
        let chat = FakeChatClient()
        chat.outcome = .events([reply("Nice.")])
        let preparer = HeldPreparer()
        let model = ChatViewModel(chatClient: chat, modeClient: FakeModeClient(), sessionIdProvider: { "s" },
                                  imageUploader: CountingUploader(), preparer: preparer)
        model.attachImage(data: Data([1]))
        #expect(model.isPreparingAttachment)

        model.sendQuickReply("I picked A) Yes")
        await settle(model)
        #expect(chat.receivedMessages.count == 1)
        #expect(model.messages.first?.content == "I picked A) Yes")

        preparer.gate.signal()
        await waitForAttachment(model)
        #expect(model.pendingImage != nil)
    }
}

// MARK: - B07: the attachment goes with the thread

@Suite("Leaving a thread drops the attached photo (B07)")
@MainActor
struct AttachmentFollowsThreadTests {

    private func makeModel(store: ChatStore? = nil, preparer: ImagePreparing = InstantPreparer()) -> ChatViewModel {
        ChatViewModel(chatClient: FakeChatClient(), modeClient: FakeModeClient(), sessionIdProvider: { "s" },
                      store: store, imageUploader: CountingUploader(), preparer: preparer)
    }

    @Test("New Chat and Delete my data & start over clear the photo")
    func newChatAndStartOverClearPhoto() async {
        let model = makeModel(store: InMemoryChatStore())
        model.attachImage(data: Data([1]))
        await waitForAttachment(model)
        model.startNewConversation()
        #expect(model.pendingImage == nil)

        model.attachImage(data: Data([2]))
        await waitForAttachment(model)
        model.startOverForNewSession()
        #expect(model.pendingImage == nil)
        #expect(model.attachmentError == nil)
    }

    @Test("A photo still being prepared never lands in the new thread")
    func preparingPhotoAbandoned() async {
        let preparer = HeldPreparer()
        let model = makeModel(store: InMemoryChatStore(), preparer: preparer)
        model.attachImage(data: Data([1]))
        model.startOverForNewSession()
        #expect(!model.isPreparingAttachment)
        preparer.gate.signal()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.pendingImage == nil)
        #expect(!model.isPreparingAttachment)
    }

    @Test("Opening another thread from History clears the photo")
    func openConversationClearsPhoto() async {
        let store = InMemoryChatStore()
        let other = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Older question", createdAt: .now), to: other)
        let model = makeModel(store: store)
        model.startNewConversation()
        model.attachImage(data: Data([1]))
        await waitForAttachment(model)

        #expect(await model.openConversation(id: other))
        #expect(model.pendingImage == nil)
    }
}

// MARK: - B05 / B12: the server's mode matches the thread before a turn

@Suite("The server session is in the thread's mode before the first turn (B05, B12)")
@MainActor
struct ServerModeAlignmentTests {

    /// An older Debate thread and a newer Socratic one: relaunch lands on Socratic.
    private func seededStore() -> InMemoryChatStore {
        let store = InMemoryChatStore()
        let debate = store.createConversation(mode: .debate)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Is homework good?",
                                   createdAt: .now.addingTimeInterval(-120)), to: debate)
        Thread.sleep(forTimeInterval: 0.01)
        let socratic = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: .now), to: socratic)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "hello", createdAt: .now), to: socratic)
        return store
    }

    private func makeModel(_ server: FakeServerSession, store: ChatStore) -> ChatViewModel {
        ChatViewModel(chatClient: server, modeClient: server, sessionIdProvider: { "s" }, store: store)
    }

    @Test("Peek at Debate, go Home, come back and ask: the reply is Socratic")
    func peekThenHome() async {
        let store = seededStore()
        let server = FakeServerSession(mode: .socratic)
        let first = makeModel(server, store: store)
        #expect(first.currentMode == .socratic)
        #expect(await first.switchMode(to: .debate))
        #expect(server.mode == .debate)

        // Home unmounts the shell; coming back builds a new view model.
        let second = makeModel(server, store: store)
        #expect(second.currentMode == .socratic)
        second.draft = "What is a token?"
        second.send()
        await settle(second)

        #expect(server.modeAtEachTurn == [.socratic], "the first turn went out in the server's stale mode")
        #expect(second.messages.last?.content == "A socratic reply.")
    }

    @Test("Relaunch after leaving the server in another mode: the first reply is in the thread's mode")
    func relaunch() async {
        let store = seededStore()
        // An earlier run of the app left the session in Debate.
        let server = FakeServerSession(mode: .debate)
        let model = makeModel(server, store: store)
        #expect(model.currentMode == .socratic)
        model.draft = "What is a token?"
        model.send()
        await settle(model)
        #expect(server.modeAtEachTurn == [.socratic])

        // Known now: the next turn makes no second mode call.
        model.draft = "And a word?"
        model.send()
        await settle(model)
        #expect(server.modeAtEachTurn == [.socratic, .socratic])
        #expect(server.modeCalls == [.socratic])
    }

    @Test("Two chat models on one session: each turn goes out in its own thread's mode")
    func sharedSession() async {
        let store = seededStore()
        let server = FakeServerSession(mode: .socratic)
        let modes = ServerSessionModes()
        let debate = ChatViewModel(chatClient: server, modeClient: server, sessionIdProvider: { "s" },
                                   store: store, serverModes: modes)
        #expect(await debate.switchMode(to: .debate))
        let socratic = ChatViewModel(chatClient: server, modeClient: server, sessionIdProvider: { "s" },
                                     store: InMemoryChatStore(), serverModes: modes)
        socratic.draft = "What is a token?"
        socratic.send()
        await settle(socratic)
        debate.draft = "Homework should be banned."
        debate.send()
        await settle(debate)
        #expect(server.modeAtEachTurn == [.socratic, .debate])
    }

    @Test("A mode change whose answer is lost: the next turn re-syncs instead of trusting the old mode")
    func lostModeAnswer() async {
        let store = seededStore()
        let server = FakeServerSession(mode: .socratic)
        let model = makeModel(server, store: store)
        model.draft = "What is a token?"
        model.send()
        await settle(model)
        #expect(server.modeAtEachTurn == [.socratic])

        // The Debate switch lands on the server, but the app never hears back.
        server.loseNextModeAnswer()
        #expect(await model.switchMode(to: .debate) == false)
        #expect(model.currentMode == .socratic)
        #expect(server.mode == .debate)

        model.draft = "And a word?"
        model.send()
        await settle(model)
        #expect(server.modeAtEachTurn.last == .socratic, "the turn went out in the mode the server was left in")
    }

    @Test("A lesson makes no mode call")
    func lessonSkipsModeSync() async {
        let server = FakeServerSession(mode: .debate)
        let model = ChatViewModel(chatClient: server, modeClient: server, sessionIdProvider: { "s" },
                                  store: seededStore(), hydrateOnInit: false)
        model.onLessonComplete = {}
        model.beginLessonConversation(starter: "[CURRICULUM: Unit 1, Lesson 1] Teach me.")
        await settle(model)
        #expect(server.modeCalls.isEmpty)
        #expect(server.modeAtEachTurn.count == 1)
    }
}

// MARK: - A thread opens at once, whatever the server's mode call does

@Suite("Opening a chat doesn't wait for the server")
@MainActor
struct OpenConversationWithoutWaitingTests {

    private func thread(_ mode: ChatMode, _ text: String, in store: ChatStore) -> UUID {
        let id = store.createConversation(mode: mode)
        store.append(StoredMessage(id: UUID(), role: "user", content: text, createdAt: .now), to: id)
        return id
    }

    @Test("With the mode call stalled, each pick shows at once with no alert, and the next turn waits for the last mode")
    func stalledModeCall() async {
        let store = InMemoryChatStore()
        let debate = thread(.debate, "Homework helps.", in: store)
        let discussion = thread(.discussion, "Is art useful?", in: store)
        let modes = GatedModeClient()
        let chat = FakeChatClient()
        chat.outcome = .events([reply("Go on.", mode: "discussion")])
        let model = ChatViewModel(chatClient: chat, modeClient: modes, sessionIdProvider: { "s" }, store: store)
        model.startOverForNewSession()
        #expect(model.currentMode == .socratic)

        #expect(await model.openConversation(id: debate))
        #expect(model.messages.first?.content == "Homework helps.")
        #expect(model.currentMode == .debate)
        await poll("the debate call") { modes.calls == [.debate] }

        #expect(await model.openConversation(id: discussion))
        #expect(model.messages.first?.content == "Is art useful?")
        #expect(model.currentMode == .discussion)
        #expect(model.modeSwitchError == nil)

        model.draft = "Yes."
        model.send()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(chat.receivedMessages.isEmpty, "the turn went out before the server was in the thread's mode")
        await modes.release(mode: "debate")
        await modes.release(mode: "discussion")
        await settle(model)
        #expect(modes.calls == [.debate, .discussion])
        #expect(chat.receivedMessages.count == 1)
        #expect(model.currentMode == .discussion)
    }

    @Test("Picks passed over while the first call was stalled are never sent")
    func skipsModesInBetween() async {
        let store = InMemoryChatStore()
        let debate = thread(.debate, "One", in: store)
        let discussion = thread(.discussion, "Two", in: store)
        let modes = GatedModeClient()
        let model = ChatViewModel(chatClient: FakeChatClient(), modeClient: modes, sessionIdProvider: { "s" }, store: store)
        model.startOverForNewSession()
        for id in [debate, discussion, debate] { #expect(await model.openConversation(id: id)) }
        await modes.release(mode: "debate")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(modes.calls == [.debate])
        #expect(model.conversationId == debate)
    }
}
