import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// FakeChatClient and FakeModeClient live in ChatViewModelTests.swift /
// ChatViewModelModeTests.swift (same test target).

/// A wall clock a test moves by hand. The store stamps records with the
/// real time, so "a week later" is the model's clock moved forward.
@MainActor
private final class TestWallClock {
    var date = Date()
    func advance(days: Double) { date = date.addingTimeInterval(days * 86_400) }
}

@MainActor
private func seedExchange(in store: InMemoryChatStore, mode: ChatMode, question: String = "Is AI ever wrong?") -> UUID {
    let id = store.createConversation(mode: mode)
    let t0 = Date()
    store.append(StoredMessage(id: UUID(), role: "user", content: question, createdAt: t0), to: id)
    store.append(StoredMessage(id: UUID(), role: "assistant", content: "Often. What makes you ask?",
                               createdAt: t0.addingTimeInterval(1)), to: id)
    return id
}

@MainActor
private func makeModel(store: InMemoryChatStore, clock: TestWallClock,
                       modeClient: FakeModeClient = FakeModeClient()) -> ChatViewModel {
    ChatViewModel(
        chatClient: FakeChatClient(),
        modeClient: modeClient,
        sessionIdProvider: { "sid" },
        store: store,
        now: { clock.date }
    )
}

@Suite("ChatViewModel resume window (fresh chat after a week)")
@MainActor
struct ChatResumeWindowTests {

    @Test("The window is a week")
    func windowIsAWeek() {
        #expect(ChatViewModel.resumeWindow == 7 * 86_400)
    }

    @Test("A thread last used 8 days ago opens a fresh chat in its mode; the old one stays in History")
    func staleThreadStartsFresh() {
        let store = InMemoryChatStore()
        let old = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        clock.advance(days: 8)

        let vm = makeModel(store: store, clock: clock)

        #expect(vm.messages.isEmpty)
        #expect(vm.currentMode == .debate)
        #expect(vm.conversationId != nil)
        #expect(vm.conversationId != old)
        #expect(vm.phase == .idle)
        let listed = store.listConversations().map(\.id)
        #expect(listed.contains(old))
        #expect(store.loadConversation(conversationId: old)?.messages.count == 2)
        let fresh = vm.conversationId.flatMap { store.loadConversation(conversationId: $0) }
        #expect(fresh?.mode == ChatMode.debate.rawValue)
    }

    @Test("A stale thread ending on the student's turn isn't flagged as interrupted")
    func staleTrailingUserTurnNotInterrupted() {
        let store = InMemoryChatStore()
        let old = seedExchange(in: store, mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "And then?",
                                   createdAt: Date().addingTimeInterval(2)), to: old)
        let clock = TestWallClock()
        clock.advance(days: 9)

        let vm = makeModel(store: store, clock: clock)

        #expect(vm.messages.isEmpty)
        #expect(vm.phase == .idle)
    }

    @Test("A thread last used 2 days ago is picked up where it left off")
    func recentThreadResumes() {
        let store = InMemoryChatStore()
        let recent = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        clock.advance(days: 2)

        let vm = makeModel(store: store, clock: clock)

        #expect(vm.conversationId == recent)
        #expect(vm.messages.count == 2)
        #expect(vm.currentMode == .debate)
    }

    @Test("A stale thread without a full exchange is reopened, not replaced")
    func staleWithoutExchangeReopens() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "hello?", createdAt: Date()), to: id)
        let clock = TestWallClock()
        clock.advance(days: 30)

        let vm = makeModel(store: store, clock: clock)

        #expect(vm.conversationId == id)
        #expect(vm.messages.count == 1)
    }

    @Test("Returning twice while stale reuses the empty chat instead of adding another")
    func launchingTwiceReusesEmptyRecord() {
        let store = InMemoryChatStore()
        let old = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        clock.advance(days: 8)

        let first = makeModel(store: store, clock: clock)
        let countAfterFirst = store.listConversations().count
        let second = makeModel(store: store, clock: clock)

        #expect(second.conversationId == first.conversationId)
        #expect(second.conversationId != old)
        #expect(second.currentMode == .debate)
        #expect(store.listConversations().count == countAfterFirst)
        #expect(countAfterFirst == 2)
    }

    @Test("Switching to a mode whose latest thread is stale shows an empty chat")
    func switchModeToStaleThreadStartsFresh() async {
        let store = InMemoryChatStore()
        let oldDebate = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        clock.advance(days: 10)
        let modeClient = FakeModeClient()
        let vm = makeModel(store: store, clock: clock, modeClient: modeClient)
        // Launch already started fresh in Debate; move to Socratic first.
        modeClient.outcome = .success(APIClient.ModeChange(mode: "socratic", unlocked: false))
        _ = await vm.switchMode(to: .socratic)
        #expect(vm.currentMode == .socratic)

        modeClient.outcome = .success(APIClient.ModeChange(mode: "debate", unlocked: false))
        let ok = await vm.switchMode(to: .debate)

        #expect(ok)
        #expect(vm.currentMode == .debate)
        #expect(vm.messages.isEmpty)
        #expect(vm.conversationId != oldDebate)
        #expect(store.listConversations().map(\.id).contains(oldDebate))
    }

    @Test("Switching to a mode whose latest thread has gone stale while open starts fresh")
    func switchModeAfterThreadAgesStartsFresh() async {
        let store = InMemoryChatStore()
        let debate = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        let modeClient = FakeModeClient()
        let vm = makeModel(store: store, clock: clock, modeClient: modeClient)
        #expect(vm.conversationId == debate)   // recent: resumed

        modeClient.outcome = .success(APIClient.ModeChange(mode: "socratic", unlocked: false))
        _ = await vm.switchMode(to: .socratic)
        clock.advance(days: 8)
        modeClient.outcome = .success(APIClient.ModeChange(mode: "debate", unlocked: false))
        _ = await vm.switchMode(to: .debate)

        #expect(vm.messages.isEmpty)
        #expect(vm.conversationId != debate)
    }

    @Test("Switching to a mode whose latest thread is recent resumes it")
    func switchModeToRecentThreadResumes() async {
        let store = InMemoryChatStore()
        let debate = seedExchange(in: store, mode: .debate)
        _ = seedExchange(in: store, mode: .socratic)
        let clock = TestWallClock()
        clock.advance(days: 1)
        let modeClient = FakeModeClient()
        let vm = makeModel(store: store, clock: clock, modeClient: modeClient)
        #expect(vm.currentMode == .socratic)

        modeClient.outcome = .success(APIClient.ModeChange(mode: "debate", unlocked: false))
        _ = await vm.switchMode(to: .debate)

        #expect(vm.conversationId == debate)
        #expect(vm.messages.count == 2)
    }

    @Test("Chat History still opens a stale thread, whatever its age")
    func openConversationLoadsStaleThread() async {
        let store = InMemoryChatStore()
        let old = seedExchange(in: store, mode: .socratic)
        let clock = TestWallClock()
        clock.advance(days: 60)
        let vm = makeModel(store: store, clock: clock)
        #expect(vm.conversationId != old)

        let opened = await vm.openConversation(id: old)

        #expect(opened)
        #expect(vm.conversationId == old)
        #expect(vm.messages.count == 2)
    }

    @Test("Tapping the active pill on a stale thread opened from History keeps it")
    func activePillKeepsOpenedStaleThread() async {
        let store = InMemoryChatStore()
        let old = seedExchange(in: store, mode: .debate)
        let clock = TestWallClock()
        clock.advance(days: 30)
        let modeClient = FakeModeClient()
        let vm = makeModel(store: store, clock: clock, modeClient: modeClient)
        // Launch opened fresh in Debate; move to Socratic, then reopen the old
        // Debate thread from History (the latest Debate one again once the
        // empty record is gone).
        modeClient.outcome = .success(APIClient.ModeChange(mode: "socratic", unlocked: false))
        _ = await vm.switchMode(to: .socratic)
        for summary in store.listConversations() where summary.id != old {
            if store.loadConversation(conversationId: summary.id)?.mode == ChatMode.debate.rawValue {
                store.delete(conversationId: summary.id)
            }
        }
        modeClient.outcome = .success(APIClient.ModeChange(mode: "debate", unlocked: false))
        #expect(await vm.openConversation(id: old))
        #expect(vm.currentMode == .debate)

        // The active pill: same mode, so the swap runs against the open thread.
        let ok = await vm.switchMode(to: .debate)

        #expect(ok)
        #expect(vm.conversationId == old)
        #expect(vm.messages.count == 2)
    }
}
