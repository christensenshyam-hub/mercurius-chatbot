import CoreGraphics
import Foundation
import Testing
@testable import ChatFeature
@testable import DesignSystem
@testable import NetworkingKit
import PersistenceKit

/// Answers a change of mode when the test says so.
private final class HeldServer: ModeChanging, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<APIClient.ModeChange, Error>] = []
    private var asked: [ChatMode] = []
    var asks: [ChatMode] { lock.withLock { asked } }

    func changeMode(to mode: ChatMode, sessionId: String) async throws -> APIClient.ModeChange {
        try await withCheckedThrowingContinuation { answer in
            lock.withLock {
                asked.append(mode)
                waiting.append(answer)
            }
        }
    }

    func answer(works: Bool = true) async {
        for _ in 0..<2_000 {
            let (next, mode) = lock.withLock { (waiting.isEmpty ? nil : waiting.removeFirst(), asked.last) }
            if let next, let mode {
                if works { next.resume(returning: .init(mode: mode.rawValue, unlocked: false)) } else { next.resume(throwing: APIError.offline) }
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("nobody asked for a mode")
    }
}

/// Streams what the test says, while the test holds it open.
private final class LiveClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var open: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation?

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode, imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { reply in lock.withLock { open = reply } }
    }

    func says(_ event: ChatStreamEvent) async {
        for _ in 0..<2_000 {
            if let reply = lock.withLock({ open }) { reply.yield(event); return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("nobody asked for a reply")
    }
}

@MainActor
private final class Chat {
    let server = HeldServer()
    let replies = LiveClient()
    let store = InMemoryChatStore()
    let defaults: UserDefaults
    let model: ChatViewModel
    let handoff: HandoffController
    private(set) var said: [String] = []

    init(met: [CastMember] = [], white: Bool = true, voiceOver: Bool = false, reduceMotion: Bool = false, hugeText: Bool = false) {
        defaults = UserDefaults(suiteName: "handoff-\(UUID().uuidString)")!
        for host in met { ModeDescriptionStore.markMet(host, defaults: defaults) }
        model = ChatViewModel(chatClient: replies, modeClient: server, sessionIdProvider: { "session-handoff" }, store: store)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
        var say: (String) -> Void = { _ in }
        handoff = HandoffController(defaults: defaults) { say($0) }
        say = { [weak self] in self?.said.append($0) }
        handoff.surroundings = .init(isWhite: white, voiceOver: voiceOver, reduceMotion: reduceMotion, hasHugeText: hugeText)
        stand(.merc)
    }

    static func seat(_ member: CastMember) -> CGRect { CGRect(x: 20, y: member == .merc ? 100 : 160, width: 60, height: 70) }
    func stand(_ member: CastMember) { handoff.standing = .init(member: member, seat: Self.seat(member)) }

    @discardableResult
    func pick(_ choice: ModeSelectorView.Choice) -> Task<Bool, Never>? {
        handoff.change(model, to: ModeSelectorView.goal(choice, coach: true), title: choice.title)
    }

    func start(_ mode: ChatMode, title: String = "Debate") -> Task<Bool, Never>? {
        handoff.change(model, to: .init(mode: mode, isNewChat: true), title: title)
    }

    /// Picked, answered, and everything the scene does with it over.
    func go(_ choice: ModeSelectorView.Choice) async {
        let change = pick(choice)
        draw(0.1)
        await server.answer()
        _ = await change?.value
        handoff.run?.finish(.played)
        stand(choice.mode.host)
    }

    /// The scene's view draws this moment.
    func draw(_ time: Double, covers: Bool = false) {
        handoff.run?.note(HandoffMoment(time, ready: nil), covers: covers)
        handoff.settle()
        handoff.covered()
    }

    /// A question is on its way, and the reply to it turns out to be help
    /// lines when the test says so.
    func ask(_ words: String) async {
        model.draft = words
        model.send()
        // The server is told whose chat it is first.
        await server.answer()
        for _ in 0..<2_000 where model.messages.count < 2 { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func getsHelpLines() async {
        await replies.says(.safety(SafetyNotice(kind: .crisis)))
        await replies.says(.delta(text: "You can call or text 988."))
        for _ in 0..<2_000 where !model.isQuiet || model.displayedMessages.last?.content.contains("988") != true { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func hasMet(_ host: CastMember) -> Bool { ModeDescriptionStore.hasMet(host, defaults: defaults) }

    /// A thread that ended in help lines, in `mode`.
    func addQuietThread(in mode: ChatMode) {
        let id = store.createConversation(mode: mode)
        store.append(StoredMessage(id: UUID(), role: "user", content: "I feel scared", createdAt: Date()), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "I'm glad you told me.", createdAt: Date(),
                                   meta: MessageMeta(support: true).encoded()), to: id)
    }
}

@Suite("Who hands over the chat")
@MainActor
struct HandoffControllerTests {
    @Test("The first Debate is asked for with the tap, and Mars comes in beside it")
    func first() async throws {
        let chat = Chat(), change = try #require(chat.pick(.debate))
        let run = try #require(chat.handoff.run)
        #expect(run.script == .toMars(from: .merc, .full))
        #expect(chat.handoff.cover === run && chat.handoff.overMessages == nil)
        #expect(chat.handoff.seats == HandoffSeats(from: Chat.seat(.merc)))
        chat.draw(0.1)
        #expect(!chat.hasMet(.mars), "the server hasn't said yes")

        await chat.server.answer()
        #expect(await change.value)
        #expect(chat.server.asks == [.debate] && chat.model.currentMode == .debate)
        #expect(chat.hasMet(.mars), "seen from here on, not at the end: the app may be closed now")
        #expect(run.isPlaying, "the scene goes on")
        #expect(chat.handoff.page?.mode == .socratic, "the old page until it is covered")

        chat.draw(0.5, covers: true)
        #expect(chat.handoff.page == nil && !chat.handoff.givesWay)
        chat.stand(.mars)
        #expect(chat.handoff.seats == HandoffSeats(from: Chat.seat(.merc), to: Chat.seat(.mars)))
        run.start()
        #expect(chat.handoff.givesWay, "the header and the message box slide in")
        run.finish(.played)
        #expect(chat.handoff.run == nil && !chat.handoff.givesWay && chat.handoff.seats == HandoffSeats())
    }

    @Test("After that it is short, over the messages alone, and nobody lands before the page is there")
    func short() async throws {
        let chat = Chat(met: [.mars]), change = try #require(chat.pick(.debate)), run = try #require(chat.handoff.run)
        #expect(run.script.kind == .short && chat.handoff.overMessages === run && chat.handoff.cover == nil)
        chat.draw(0.3, covers: true)
        #expect(!run.isPageReady)
        await chat.server.answer()
        _ = await change.value
        chat.stand(.mars)
        #expect(run.isPageReady && chat.handoff.seats.to == Chat.seat(.mars))
    }

    @Test("Where they have no place on the page the scene goes on without one")
    func noSeat() async throws {
        let chat = Chat(met: [.mars]), change = try #require(chat.pick(.debate)), run = try #require(chat.handoff.run)
        chat.draw(0.3, covers: true)
        await chat.server.answer()
        _ = await change.value
        chat.handoff.standing = nil
        for _ in 0..<400 where !run.isPageReady { try await Task.sleep(for: .milliseconds(5)) }
        #expect(run.isPageReady && chat.handoff.seats.to == nil)
    }

    @Test("A change that fails ends the scene at once, in the old chat, and counts for nothing",
          arguments: [[], [CastMember.mars]])
    func fails(met: [CastMember]) async throws {
        let chat = Chat(met: met), change = try #require(chat.pick(.debate)), run = try #require(chat.handoff.run)
        chat.draw(0.5, covers: true)
        await chat.server.answer(works: false)
        #expect(await change.value == false)
        #expect(run.end == .failed && chat.handoff.run == nil && chat.handoff.page == nil)
        #expect(chat.model.currentMode == .socratic && chat.model.modeSwitchError != nil)
        #expect(chat.hasMet(.mars) == met.contains(.mars))
    }

    @Test("Skipped before the server answered: the old page is back, and the switch still lands")
    func skipped() async throws {
        let chat = Chat(), change = try #require(chat.pick(.debate))
        chat.draw(0.3)
        chat.handoff.run?.finish(.skipped)
        #expect(chat.handoff.run == nil && chat.handoff.page == nil && !chat.hasMet(.mars))
        await chat.server.answer()
        #expect(await change.value)
        #expect(chat.model.currentMode == .debate && chat.handoff.run == nil)
        #expect(chat.hasMet(.mars), "they saw him coming")
    }

    @Test("A scene that never drew a picture wasn't seen")
    func neverDrawn() async throws {
        let chat = Chat(), change = try #require(chat.pick(.debate))
        chat.handoff.interrupt()
        await chat.server.answer()
        #expect(await change.value)
        #expect(!chat.hasMet(.mars))
    }

    @Test("Two quick taps are one change; a pick during a scene ends it and begins its own")
    func again() async throws {
        let chat = Chat(met: [.mars, .luna, .merc]), change = try #require(chat.pick(.debate)), first = try #require(chat.handoff.run)
        #expect(chat.pick(.debate) == nil && chat.pick(.discussion) == nil && chat.handoff.run === first)
        chat.draw(0.1)
        await chat.server.answer()
        _ = await change.value
        chat.draw(0.3, covers: true)
        chat.stand(.mars)

        let next = try #require(chat.pick(.discussion)), second = try #require(chat.handoff.run)
        #expect(first.end == .interrupted && second !== first && second.script == .toLuna(from: .mars, .short))
        #expect(chat.handoff.seats.from == Chat.seat(.mars))
        await chat.server.answer()
        _ = await next.value
        #expect(chat.server.asks == [.debate, .discussion] && chat.model.currentMode == .discussion)
    }

    @Test("Back to Merc: once in full, in the chosen mode's name")
    func backToMerc() async throws {
        let chat = Chat(met: [.mars])
        await chat.go(.debate)
        let goal = ModeSelectorView.goal(.guideFirst, coach: true)
        #expect(chat.handoff.introduces(goal, from: chat.model), "no sheet: he says it himself")
        let change = try #require(chat.pick(.guideFirst)), run = try #require(chat.handoff.run)
        #expect(run.script == .toMerc(from: .mars, mode: "Guide me first", isGuided: true, .full))
        chat.draw(0.1)
        await chat.server.answer()
        _ = await change.value
        #expect(chat.hasMet(.merc) && ModeDescriptionStore.hasSeen(.socratic, defaults: chat.defaults))
        #expect(!chat.model.answersFirst)
    }

    @Test("Back to Answer first says nothing about guiding, so its explanation is still to come")
    func answerFirst() async throws {
        let chat = Chat(met: [.mars])
        await chat.go(.debate)
        #expect(chat.pick(.answerFirst) != nil)
        #expect(chat.handoff.run?.script == .toMerc(from: .mars, mode: "Answer first", isGuided: false, .full))
        chat.draw(0.1)
        await chat.server.answer()
        for _ in 0..<400 where !chat.hasMet(.merc) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(chat.hasMet(.merc) && !ModeDescriptionStore.hasSeen(.socratic, defaults: chat.defaults))
    }

    @Test("New chat plays it too, into an empty chat")
    func newChat() async throws {
        let chat = Chat(met: [.mars])
        // Whatever the latest debate holds isn't opened.
        chat.addQuietThread(in: .debate)
        let change = try #require(chat.start(.debate))
        #expect(chat.handoff.run?.script.kind == .short)
        await chat.server.answer()
        #expect(await change.value)
        #expect(chat.model.currentMode == .debate && chat.model.messages.isEmpty)
    }

    @Test("Inside one host's chat, and in a new chat with the same host, nobody comes or goes")
    func sameHost() async throws {
        let chat = Chat()
        #expect(!chat.handoff.introduces(ModeSelectorView.goal(.guideFirst, coach: true), from: chat.model))
        _ = await chat.pick(.guideFirst)?.value
        #expect(chat.handoff.run == nil && !chat.model.answersFirst)
        _ = await chat.start(.socratic, title: "Answer first")?.value
        #expect(chat.handoff.run == nil && chat.server.asks.isEmpty && !chat.hasMet(.merc))
    }

    @Test("Nothing plays into a chat with help lines, or out of one", arguments: [false, true])
    func quiet(voiceOver: Bool) async throws {
        let into = Chat(voiceOver: voiceOver)
        into.addQuietThread(in: .debate)
        let change = try #require(into.pick(.debate))
        #expect(into.handoff.run == nil && into.handoff.page == nil)
        await into.server.answer()
        #expect(await change.value)
        #expect(into.model.isQuiet && !into.hasMet(.mars) && into.said.isEmpty)

        let away = try #require(into.pick(.discussion))
        #expect(into.handoff.run == nil)
        await into.server.answer()
        #expect(await away.value)
        #expect(into.model.currentMode == .discussion && !into.hasMet(.luna) && into.said.isEmpty)
    }

    @Test("VoiceOver hears one sentence once the chat has changed, then the title has the focus")
    func voiceOver() async throws {
        let chat = Chat(voiceOver: true), change = try #require(chat.pick(.debate))
        #expect(chat.handoff.run == nil && chat.said.isEmpty)
        await chat.server.answer()
        _ = await change.value
        #expect(chat.said == ["Debate, with Mars. Pick a side. I'll take the other."] && chat.handoff.arrivals == 1)
        chat.stand(.mars)
        let back = try #require(chat.pick(.discussion))
        await chat.server.answer(works: false)
        _ = await back.value
        #expect(chat.said.count == 1 && chat.handoff.arrivals == 1, "a change that failed says nothing here: the alert does")
    }

    @Test("Reduce Motion: the still page once, then only a crossfade, when the new page is there")
    func reduceMotion() async throws {
        let first = Chat(reduceMotion: true)
        _ = first.pick(.debate)
        #expect(first.handoff.run?.script.kind == .still && first.handoff.cover != nil)
        await first.server.answer()

        let later = Chat(met: [.mars], reduceMotion: true), change = try #require(later.pick(.debate))
        #expect(later.handoff.run == nil && later.handoff.crossfades == 0)
        #expect(later.model.currentMode == .socratic && later.handoff.page == nil, "the old page itself, not a copy of it")
        await later.server.answer()
        _ = await change.value
        #expect(later.handoff.page == nil && later.handoff.crossfades == 1)

        let failing = Chat(met: [.mars], reduceMotion: true), wrong = try #require(failing.pick(.debate))
        await failing.server.answer(works: false)
        _ = await wrong.value
        #expect(failing.handoff.page == nil && failing.handoff.crossfades == 0)
    }

    @Test("Help lines that come while the server hasn't answered are on the page at once, and stay", arguments: [false, true], [true, false])
    func helpMeanwhile(reduceMotion: Bool, isNewChat: Bool) async throws {
        let chat = Chat(met: [.mars], reduceMotion: reduceMotion), handoff = chat.handoff
        await chat.ask("I feel scared")
        let thread = chat.model.conversationId, change = try #require(isNewChat ? chat.start(.debate) : chat.pick(.debate))
        chat.draw(0.1)
        await chat.getsHelpLines()
        // The chat's view does this (`FollowsHandoff`).
        if chat.model.isQuiet { handoff.interrupt() }
        #expect(handoff.run == nil && handoff.page == nil, "the page is the live one")
        #expect(chat.model.displayedMessages.last?.content.contains("988") == true)

        await chat.server.answer()
        #expect(await change.value == false)
        #expect(chat.model.conversationId == thread && chat.model.currentMode == .socratic && chat.model.isQuiet, "the switch doesn't take them away")
        #expect(chat.model.modeSwitchError == nil && chat.model.modeSwitchInFlight == nil && handoff.crossfades == 0)
        #expect(chat.model.theme(look: .white) == .merc)
        // The server goes back to this chat's mode too.
        await chat.server.answer()
        #expect(chat.server.asks.last == .socratic)

        // Picked again, now that they are there, it is what the student wants.
        let again = try #require(chat.pick(.debate))
        await chat.server.answer()
        #expect(await again.value)
        #expect(chat.model.currentMode == .debate && !chat.model.isQuiet)
    }

    @Test("Everywhere else a switch goes on as it did")
    func helpInTheNightLook() async throws {
        let chat = Chat(white: false)
        await chat.ask("I feel scared")
        let change = Task { await chat.model.switchMode(to: .debate) }
        await chat.getsHelpLines()
        await chat.server.answer()
        #expect(await change.value)
        #expect(chat.model.currentMode == .debate)
    }

    @Test("A chat that turned out to hold help lines ends the scene, and nobody has been met")
    func quietAfterAll() async throws {
        let chat = Chat(), change = try #require(chat.pick(.debate)), run = try #require(chat.handoff.run)
        chat.draw(0.5, covers: true)
        // From another window, since the tap.
        chat.addQuietThread(in: .debate)
        await chat.server.answer()
        #expect(await change.value)
        #expect(chat.model.isQuiet && run.end == .interrupted && chat.handoff.run == nil && !chat.hasMet(.mars))
        chat.handoff.settle()
        #expect(!chat.hasMet(.mars) && chat.handoff.page == nil)
    }

    @Test("What was typed or attached before New chat is gone with the old chat; what came after it is for the new one")
    func draft() async throws {
        let before = Chat(met: [.mars])
        before.model.draft = "half a thought"
        let first = try #require(before.start(.debate))
        await before.server.answer()
        #expect(await first.value)
        #expect(before.model.draft.isEmpty)

        let after = Chat(met: [.mars])
        after.model.draft = "half a thought"
        let second = try #require(after.start(.debate))
        for _ in 0..<400 where after.server.asks.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        after.model.draft = "Homework should be banned"
        after.model.attachImage(data: Data([1, 2, 3]))
        for _ in 0..<400 where after.model.isPreparingAttachment { try await Task.sleep(for: .milliseconds(5)) }
        let error = after.model.attachmentError
        await after.server.answer()
        #expect(await second.value)
        #expect(after.model.draft == "Homework should be banned" && after.model.messages.isEmpty && after.model.currentMode == .debate)
        #expect(error != nil && after.model.attachmentError == error, "it says why there is no photo")

        // A switch that fails leaves the old chat's words where they are.
        let failing = Chat(met: [.mars]), third = try #require(failing.start(.debate))
        failing.model.draft = "still mine"
        await failing.server.answer(works: false)
        #expect(await third.value == false)
        #expect(failing.model.draft == "still mine")
    }

    @Test("Start before the server has answered keeps the scene until the new page is there")
    func startsEarly() async throws {
        let chat = Chat(), change = try #require(chat.pick(.debate)), run = try #require(chat.handoff.run)
        chat.draw(0.5, covers: true)
        run.start()
        #expect(run.isPlaying && !chat.handoff.givesWay, "nothing of Merc's old chat")
        await chat.server.answer()
        _ = await change.value
        chat.stand(.mars)
        #expect(run.isPageReady && chat.handoff.givesWay)

        let failing = Chat(), wrong = try #require(failing.pick(.debate)), held = try #require(failing.handoff.run)
        failing.draw(0.5, covers: true)
        held.start()
        await failing.server.answer(works: false)
        _ = await wrong.value
        #expect(held.end == .failed && failing.handoff.run == nil)
    }

    @Test("For a moment after Skip its place takes a second tap; after Start, or a short scene, it doesn't")
    func secondTap() async throws {
        let chat = Chat()
        _ = chat.pick(.debate)
        chat.draw(0.3)
        chat.handoff.run?.finish(.skipped)
        #expect(chat.handoff.wasJustSkipped)
        for _ in 0..<400 where chat.handoff.wasJustSkipped { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!chat.handoff.wasJustSkipped)

        for end in [HandoffRun.End.played, .interrupted, .failed] {
            let other = Chat()
            _ = other.pick(.debate)
            other.handoff.run?.finish(end)
            #expect(!other.handoff.wasJustSkipped)
        }
    }

    @Test("Text too large for the scene gets the still page")
    func hugeText() {
        let chat = Chat(hugeText: true)
        _ = chat.pick(.debate)
        #expect(chat.handoff.run?.script.kind == .still)
    }

    @Test("Reduce Motion or VoiceOver turned on, or the night look, ends a scene that is running")
    func changedMind() {
        for change in [{ $0.reduceMotion = true }, { $0.voiceOver = true }, { $0.isWhite = false }] as [(inout HandoffController.Surroundings) -> Void] {
            let chat = Chat()
            _ = chat.pick(.debate)
            let run = chat.handoff.run
            change(&chat.handoff.surroundings)
            #expect(run?.end == .interrupted && chat.handoff.run == nil)
        }
    }

    @Test("The night look has no handoffs")
    func night() async throws {
        let chat = Chat(white: false)
        #expect(!chat.handoff.introduces(.init(mode: .debate), from: chat.model))
        let change = try #require(chat.pick(.debate))
        #expect(chat.handoff.run == nil && chat.handoff.page == nil)
        await chat.server.answer()
        _ = await change.value
        #expect(!chat.hasMet(.mars))
    }

    @Test("Whoever read the explanation of Debate has met Mars; the others have keys of their own")
    func keys() {
        let chat = Chat()
        ModeDescriptionStore.markSeen(.debate, defaults: chat.defaults)
        #expect(chat.hasMet(.mars) && !chat.hasMet(.luna))
        #expect(Set(CastMember.allCases.map { ModeDescriptionStore.storageKey(for: $0) }).count == CastMember.allCases.count)
        chat.defaults.set(true, forKey: ModeDescriptionStore.globalBypassKey)
        #expect(CastMember.allCases.allSatisfy(chat.hasMet))
    }
}

@Suite("The app reopens the thread that was open")
@MainActor
struct OpenThreadTests {
    private func model(_ store: ChatStore, remembers: Bool = true) -> ChatViewModel {
        let model = ChatViewModel(chatClient: FakeChatClient(), modeClient: FakeModeClient(), sessionIdProvider: { "session-open" },
                                  store: store, remembersOpenThread: remembers)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
        return model
    }

    private func thread(_ mode: ChatMode, _ text: String, in store: ChatStore) -> UUID {
        let id = store.createConversation(mode: mode)
        store.append(StoredMessage(id: UUID(), role: "user", content: text, createdAt: Date()), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "Go on.", createdAt: Date()), to: id)
        return id
    }

    @Test("An old debate opened again, and not written in, is what comes back; its date stays")
    func reopens() async throws {
        let store = InMemoryChatStore(), debate = thread(.debate, "Homework helps", in: store)
        let ask = thread(.socratic, "Why does ice float?", in: store), before = store.loadConversation(conversationId: debate)?.updatedAt
        let first = model(store)
        #expect(first.conversationId == ask)
        #expect(await first.openConversation(id: debate))

        let again = model(store)
        #expect(again.conversationId == debate && again.currentMode == .debate && again.messages.count == 2)
        #expect(store.loadConversation(conversationId: debate)?.updatedAt == before)
        #expect(model(store, remembers: false).conversationId == ask, "the Mac, and a lesson, open the latest")
        #expect(store.openConversationId == debate, "and don't change it")
    }

    @Test("Deleting that chat, or everything, forgets it")
    func forgets() async throws {
        let store = InMemoryChatStore(), debate = thread(.debate, "Homework helps", in: store), ask = thread(.socratic, "Ice?", in: store)
        let first = model(store)
        _ = await first.openConversation(id: debate)
        store.delete(conversationId: debate)
        #expect(store.openConversationId == nil && model(store).conversationId == ask)
        store.deleteAll()
        #expect(store.openConversationId == nil)
        first.startOverForNewSession()
        #expect(store.openConversationId == first.conversationId && first.currentMode == .socratic)
    }

    @Test("A mode this build doesn't know isn't opened, whoever remembered it")
    func gone() {
        let store = InMemoryChatStore(), ask = thread(.socratic, "Ice?", in: store)
        store.openConversationId = store.createCurriculumConversation()
        #expect(model(store).conversationId == ask)
        store.openConversationId = UUID()
        #expect(model(store).conversationId == ask)
    }
}
