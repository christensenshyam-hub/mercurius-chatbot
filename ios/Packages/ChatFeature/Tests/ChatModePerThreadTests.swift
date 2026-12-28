import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
import PersistenceKit

/// A relay session: it holds one mode, and says which.
private final class RelaySession: ModeChanging, @unchecked Sendable {
    private(set) var mode = ChatMode.socratic
    private(set) var changes: [ChatMode] = []
    var isDown = false

    func changeMode(to mode: ChatMode, sessionId: String) async throws -> APIClient.ModeChange {
        if isDown { throw APIError.offline }
        self.mode = mode
        changes.append(mode)
        return APIClient.ModeChange(mode: mode.rawValue, unlocked: false)
    }
}

private enum StoreKind: String, CaseIterable, Sendable { case memory, swiftData }

@MainActor
private func makeStore(_ kind: StoreKind) throws -> ChatStore {
    switch kind {
    case .memory: return InMemoryChatStore()
    case .swiftData: return try SwiftDataChatStore.inMemory()
    }
}

@MainActor
private func makeModel(_ store: ChatStore, relay: RelaySession, client: FakeChatClient = FakeChatClient(),
                       coach: Bool = true) -> ChatViewModel {
    let model = ChatViewModel(chatClient: client, modeClient: relay, sessionIdProvider: { "session-modes" }, store: store)
    model.configureCoach(isEnabled: { coach }, tutoringDefault: { .answerFirst })
    return model
}

@MainActor
private func choose(_ choice: ModeSelectorView.Choice, in model: ChatViewModel) async -> Bool {
    switch choice {
    case .answerFirst: return await model.setTutoring(.answerFirst)
    case .guideFirst: return await model.setTutoring(.guideFirst)
    case .debate, .discussion: return await model.switchMode(to: choice.mode)
    }
}

@MainActor
private func selected(in model: ChatViewModel) -> ModeSelectorView.Choice {
    ModeSelectorView.selected(mode: model.currentMode, answersFirst: model.answersFirst, coach: model.coachEnabled)
}

/// Save one exchange in the open thread, and show it.
@MainActor
private func exchange(_ question: String, _ answer: String, in store: ChatStore, _ model: ChatViewModel) async {
    let id = model.conversationId!
    store.append(StoredMessage(id: UUID(), role: "user", content: question, createdAt: Date()), to: id)
    store.append(StoredMessage(id: UUID(), role: "assistant", content: answer, createdAt: Date()), to: id)
    #expect(await model.openConversation(id: id))
}

/// A store that counts how often every chat's row is built.
@MainActor
private final class CountingStore: ChatStore {
    let base = InMemoryChatStore()
    var listings = 0
    func latestConversationId() -> UUID? { base.latestConversationId() }
    func latestConversationId(in mode: ChatMode) -> UUID? { base.latestConversationId(in: mode) }
    func latestConversationId(in mode: ChatMode, where matches: (String?, Int) -> Bool) -> UUID? {
        base.latestConversationId(in: mode, where: matches)
    }
    func loadConversation(conversationId: UUID) -> StoredConversation? { base.loadConversation(conversationId: conversationId) }
    func listConversations() -> [ConversationSummary] { listings += 1; return base.listConversations() }
    func createConversation(mode: ChatMode) -> UUID { base.createConversation(mode: mode) }
    func createCurriculumConversation() -> UUID { base.createCurriculumConversation() }
    func loadMessages(conversationId: UUID) -> [StoredMessage] { base.loadMessages(conversationId: conversationId) }
    func append(_ message: StoredMessage, to conversationId: UUID) { base.append(message, to: conversationId) }
    func removeMessage(id: UUID, from conversationId: UUID) { base.removeMessage(id: id, from: conversationId) }
    func delete(conversationId: UUID) { base.delete(conversationId: conversationId) }
    func deleteAll() { base.deleteAll() }
    func update(_ message: StoredMessage, in conversationId: UUID) { base.update(message, in: conversationId) }
    func setTutoring(_ tutoring: String?, for conversationId: UUID) { base.setTutoring(tutoring, for: conversationId) }
}

@Suite("Each chat keeps its own mode")
@MainActor
struct ChatModePerThreadTests {

    @Test("One chat in each mode: the right tag, a plain preview, and each reopens in its own mode",
          arguments: StoreKind.allCases)
    private func oneChatPerMode(_ kind: StoreKind) async throws {
        let store = try makeStore(kind)
        let relay = RelaySession()
        let model = makeModel(store, relay: relay)
        var threads: [ModeSelectorView.Choice: UUID] = [:]
        for choice in ModeSelectorView.choices(coach: true) {
            // An ordinary chat with messages flips in place, so the second
            // style starts from New chat.
            if choice == .guideFirst { model.startNewConversation() }
            #expect(await choose(choice, in: model))
            #expect(selected(in: model) == choice)
            await exchange("Why does \(choice.title) say N2 + 3H2?", "**Because** `x` has *two* sides: x^2.", in: store, model)
            threads[choice] = model.conversationId
        }
        #expect(Set(threads.values).count == 4)

        // Only the four: not the empty chats the mode switches passed through.
        let rows = model.archivedConversations()
        #expect(Set(rows.map(\.id)) == Set(threads.values))
        for (choice, id) in threads {
            let row = try #require(rows.first { $0.id == id })
            #expect(ChatHistoryView.label(for: row, coach: true) == choice.title)
            for mark in ["**", "`", "*", "x^2", "N2"] {
                #expect(!row.preview.contains(mark), "\(choice.title): \(row.preview)")
                #expect(!row.title.contains(mark), "\(choice.title): \(row.title)")
            }
        }

        // Relaunch, then open each from History, in an order that changes
        // the mode every time.
        let relaunched = makeModel(store, relay: relay)
        #expect(selected(in: relaunched) == .discussion)
        for choice: ModeSelectorView.Choice in [.answerFirst, .debate, .guideFirst, .discussion, .answerFirst] {
            #expect(await relaunched.openConversation(id: threads[choice]!))
            #expect(relaunched.conversationId == threads[choice])
            #expect(selected(in: relaunched) == choice)
            // The server follows in the background.
            for _ in 0..<200 where relay.mode != choice.mode { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(relay.mode == choice.mode)
        }
        // Opening changed no tags.
        for (choice, id) in threads {
            let row = try #require(store.listConversations().first { $0.id == id })
            #expect(ChatHistoryView.label(for: row, coach: true) == choice.title)
        }
    }

    @Test("New chat in a mode is always a new one, whatever is open", arguments: StoreKind.allCases)
    private func newChatInAMode(_ kind: StoreKind) async throws {
        let store = try makeStore(kind)
        let model = makeModel(store, relay: RelaySession())
        var seen: Set<UUID> = []
        for mode: ChatMode in [.debate, .debate, .socratic, .discussion, .debate, .socratic] {
            await model.startNewConversation(in: mode)
            #expect(model.currentMode == mode)
            #expect(model.messages.isEmpty)
            #expect(seen.insert(try #require(model.conversationId)).inserted, "an earlier chat was reused")
            await exchange("Should phones be in class?", "Some say so.", in: store, model)
        }
    }

    @Test("From Debate, a style opens the latest chat of that style and never re-tags another",
          arguments: StoreKind.allCases)
    private func stylesDontRetag(_ kind: StoreKind) async throws {
        let store = try makeStore(kind)
        let model = makeModel(store, relay: RelaySession())
        #expect(await model.setTutoring(.answerFirst))
        let answered = model.conversationId!
        await exchange("What is a mole?", "A count of particles.", in: store, model)
        _ = await model.switchMode(to: .debate)
        let debate = model.conversationId!

        // No guide-first chat yet: a new one.
        #expect(await model.setTutoring(.guideFirst))
        let guided = model.conversationId!
        #expect(guided != answered)
        #expect(guided != debate)
        #expect(model.messages.isEmpty)
        #expect(model.currentTutoring == .guideFirst)
        #expect(store.loadConversation(conversationId: answered)?.tutoring == "answer_first")
        #expect(store.loadConversation(conversationId: debate)?.tutoring == nil)

        // And back to the answered one.
        _ = await model.switchMode(to: .debate)
        #expect(await model.setTutoring(.answerFirst))
        #expect(model.conversationId == answered)
        #expect(model.messages.count == 2)
    }

    @Test("Finding the latest chat of a style builds no titles or previews")
    func styleLookupIsCheap() async {
        let store = CountingStore()
        let model = makeModel(store, relay: RelaySession())
        #expect(await model.setTutoring(.answerFirst))
        await exchange("What is a mole?", "A count of particles.", in: store, model)
        let answered = model.conversationId
        _ = await model.switchMode(to: .debate)
        #expect(await model.setTutoring(.answerFirst))
        #expect(model.conversationId == answered)
        #expect(store.listings == 0)
    }

    @Test("The style lookup reads style and message count, newest first", arguments: StoreKind.allCases)
    private func styleLookup(_ kind: StoreKind) async throws {
        let store = try makeStore(kind)
        let old = store.createConversation(mode: .socratic)
        store.setTutoring("answer_first", for: old)
        store.append(StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: Date()), to: old)
        try await Task.sleep(for: .milliseconds(5))
        let new = store.createConversation(mode: .socratic)
        _ = store.createConversation(mode: .debate)
        #expect(store.latestConversationId(in: .socratic) { _, _ in true } == new)
        #expect(store.latestConversationId(in: .socratic) { style, count in style == "answer_first" && count == 1 } == old)
        #expect(store.latestConversationId(in: .socratic) { _, count in count > 1 } == nil)
    }

    @Test("A chat from before styles were saved counts as Guide me first")
    func olderThread() async {
        let store = InMemoryChatStore()
        let old = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: Date()), to: old)
        let debate = store.createConversation(mode: .debate)
        let model = makeModel(store, relay: RelaySession())
        // Opened by id: the two threads can share an update time.
        #expect(await model.openConversation(id: debate))
        #expect(model.currentMode == .debate)
        #expect(await model.setTutoring(.guideFirst))
        #expect(model.conversationId == old)
    }

    @Test("Switching style inside a chat stays in it, and its tag follows")
    func flipInPlace() async throws {
        let store = InMemoryChatStore()
        let model = makeModel(store, relay: RelaySession())
        #expect(await model.setTutoring(.answerFirst))
        await exchange("What is a mole?", "A count.", in: store, model)
        let id = model.conversationId!
        #expect(await model.setTutoring(.guideFirst))
        #expect(model.conversationId == id)
        let row = try #require(store.listConversations().first { $0.id == id })
        #expect(ChatHistoryView.label(for: row, coach: true) == "Guide me first")
    }

    @Test("Reopened with no connection, a chat is still in its own mode, and the next turn tells the server")
    func reopenOffline() async {
        let store = InMemoryChatStore()
        let relay = RelaySession()
        let client = FakeChatClient()
        let model = makeModel(store, relay: relay, client: client)
        _ = await model.switchMode(to: .debate)
        let debate = model.conversationId!
        await exchange("Homework helps.", "Does it?", in: store, model)
        #expect(await model.setTutoring(.answerFirst))
        #expect(relay.mode == .socratic)

        relay.isDown = true
        #expect(await model.openConversation(id: debate))
        #expect(model.currentMode == .debate)
        #expect(model.modeSwitchError == nil)

        relay.isDown = false
        model.draft = "Yes."
        model.send()
        for _ in 0..<200 where client.receivedMessages.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(client.receivedMessages.count == 1)
        #expect(relay.mode == .debate)
    }
}
