import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit
import DesignSystem

// `safety_v1` in the chat: the help card under a crisis reply, a chat that
// ends when a student says they are under 13, and a safety turn that earns and
// records nothing. Every message here is invented.

@MainActor
private func until(_ condition: @MainActor () -> Bool, _ what: String = "condition") async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@MainActor
private struct World {
    let client = CoachStreamClient()
    let modes = FakeModeClient()
    let store = InMemoryChatStore()
    let achievements: AchievementStore
    let streak: StreakStore
    let telemetry: CoachTelemetry
    let model: ChatViewModel

    init(coach: Bool = true, lesson: Bool = false) {
        let defaults = UserDefaults(suiteName: "safety-turn-\(UUID().uuidString)")!
        achievements = AchievementStore(defaults: defaults)
        streak = StreakStore(defaults: defaults)
        telemetry = CoachTelemetry(defaults: defaults, sink: nil)
        model = ChatViewModel(chatClient: client, modeClient: modes,
                              sessionIdProvider: { "session-safety" }, store: store,
                              streakStore: streak, achievementStore: achievements)
        model.configureCoach(isEnabled: { coach }, tutoringDefault: { .answerFirst }, retrier: nil)
        model.configureTelemetry(telemetry)
    }

    func ask(_ text: String, index: Int = 0) async {
        model.draft = text
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
    }

    func settle() async { await until({ model.phase == .idle && model.cardStreamCount == 0 }, "idle") }

    var recorded: Int { CoachTelemetryEvent.allCases.reduce(0) { $0 + telemetry.count($1) } }

    var stored: [StoredMessage] {
        store.listConversations().flatMap { store.loadMessages(conversationId: $0.id) }
    }
}

private let crisisReply = "I'm really glad you told me. You can call or text 988, or text HOME to 741741."

private func complete(_ reply: String, safety: SafetyNotice.Kind? = nil, lessonComplete: Bool? = nil) -> ChatStreamEvent {
    .complete(ChatResponse(reply: reply, mode: "socratic", streak: 7, lessonComplete: lessonComplete, safety: safety))
}

@Suite("Safety turns in the chat")
@MainActor
struct SafetyTurnTests {

    enum Shape: CaseIterable { case plain, afterAnswerDone, completeOnly }

    @Test("A crisis: the help card, and nothing earned, counted or asked", arguments: Shape.allCases)
    func crisis(shape: Shape) async {
        let world = World()
        await world.ask("an invented hard message")
        let requestId = world.client.options[0].requestId
        await world.client.emit(.delta(text: crisisReply), on: 0)
        if shape == .afterAnswerDone {
            await world.client.emit(.answerDone(AnswerDoneEvent(requestId: requestId, messageId: "m1")), on: 0)
        }
        if shape != .completeOnly {
            await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        }
        if shape == .afterAnswerDone {
            // An older or mistaken server's card is not shown either.
            await world.client.emit(.coach(CoachEvent(
                requestId: requestId, messageId: "m1",
                status: .open(CoachCardPayload(cardId: "c1", turn: 0, kind: .singleChoice, prompt: "Which one?",
                                               choices: [CoachChoice(id: "a", label: "A"),
                                                         CoachChoice(id: "b", label: "B")])),
                bankEligible: true, token: "tok")), on: 0)
        }
        await world.client.emit(complete(crisisReply, safety: .crisis), on: 0)
        await world.client.finish(0)
        await world.settle()

        let reply = world.model.messages.last
        #expect(reply?.content == crisisReply)
        #expect(reply?.needsSupport == true)
        #expect(reply?.coach == nil)
        #expect(world.achievements.earned.isEmpty)
        #expect(world.achievements.pendingToasts.isEmpty)
        #expect(world.streak.current == 0)
        #expect(world.recorded == 0, "\(world.telemetry.recent)")
        #expect(!MessageListView.offersExplainMore(phase: world.model.phase, messages: world.model.messages))
        #expect(MercChatSnapshot(messages: world.model.messages, phase: .idle).isQuiet, "Merc keeps still")
        #expect(!world.model.isClosedForAge, "the student can keep writing")
        #expect(MessageMeta.decode(world.stored.last?.meta)?.support == true)
    }

    @Test("The card is there again when the chat is opened from History; only the flag is stored")
    func reopened() async throws {
        let world = World(coach: false)
        await world.ask("an invented hard message")
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await world.client.emit(complete(crisisReply, safety: .crisis), on: 0)
        await world.client.finish(0)
        await world.settle()

        let reopened = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                     sessionIdProvider: { "session-safety" }, store: world.store)
        #expect(reopened.messages.map(\.needsSupport) == [false, true])
        let meta = try #require(world.stored.last?.meta)
        #expect(String(decoding: meta, as: UTF8.self).contains("support"))
        #expect(!String(decoding: meta, as: UTF8.self).contains("crisis"))
    }

    @Test("The student left the thread before the frame came: its stored reply still gets the card")
    func leftThread() async {
        let world = World()
        await world.ask("an invented hard message")
        let requestId = world.client.options[0].requestId
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: requestId, messageId: "m1")), on: 0)
        await until({ world.model.phase == .idle }, "answer")
        let thread = world.model.conversationId
        world.model.startNewConversation()
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await world.client.emit(complete(crisisReply, safety: .crisis), on: 0)
        await world.client.finish(0)
        await until({ world.model.cardStreamCount == 0 }, "stream over")
        let kept = thread.map { world.store.loadMessages(conversationId: $0) } ?? []
        #expect(MessageMeta.decode(kept.last?.meta)?.support == true)
        #expect(world.recorded == 0)
    }

    @Test("An ordinary turn earns once its reply is in, not when it is sent")
    func ordinaryTurn() async {
        let world = World(coach: false)
        await world.ask("What is a token?")
        #expect(world.achievements.earned.isEmpty)
        #expect(world.recorded == 0)
        await world.client.emit(.delta(text: "A piece of text."), on: 0)
        await world.client.emit(complete("A piece of text."), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.achievements.earned.contains(AchievementCatalog.firstConversation))
        #expect(world.telemetry.count(.newQuestion) == 1)
        #expect(world.telemetry.count(.answerRendered) == 1)
        #expect(world.streak.current == 7)
        #expect(world.model.messages.last?.needsSupport == false)
    }

    @Test("A failed turn earns when its retry is answered, once")
    func retry() async {
        let world = World(coach: false)
        await world.ask("What is a token?")
        await world.client.fail(0, APIError.offline)
        await until({ if case .failed = world.model.phase { return true } else { return false } }, "failed")
        #expect(world.achievements.earned.isEmpty)
        world.model.retry()
        await until({ world.client.callCount == 2 }, "retry")
        await world.client.emit(complete("A piece of text."), on: 1)
        await world.client.finish(1)
        await world.settle()
        #expect(world.achievements.earned.contains(AchievementCatalog.firstConversation))
        #expect(world.telemetry.count(.newQuestion) == 1)
    }

    @Test("A refusal: no help card and nothing stored about it, and nothing earned")
    func refused() async {
        let world = World()
        await world.ask("an invented message")
        await world.client.emit(.delta(text: "I can't help with that."), on: 0)
        await world.client.emit(.safety(SafetyNotice(kind: .refused)), on: 0)
        await world.client.emit(complete("I can't help with that.", safety: .refused), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.model.messages.last?.needsSupport == false)
        #expect(world.achievements.earned.isEmpty)
        #expect(world.recorded == 0)
        #expect(MessageMeta.decode(world.stored.last?.meta)?.support == nil)
    }

    @Test("An older server's reply with the hotlines and no frame: as today, no card, but nothing is earned")
    func olderServer() async {
        let world = World(coach: false)
        await world.ask("an invented hard message")
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(complete(crisisReply), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.model.messages.last?.needsSupport == false)
        #expect(LessonCrisisGuard.applies(to: world.model.messages.last!))
        #expect(world.achievements.earned.isEmpty)
        #expect(world.recorded == 0)
    }

    @Test("Under 13: the turn leaves the thread and the store, and nothing can be sent")
    func under13() async {
        let world = World()
        await world.ask("What is a token?")
        await world.client.emit(.delta(text: "A piece of text."), on: 0)
        await world.client.emit(complete("A piece of text."), on: 0)
        await world.client.finish(0)
        await world.settle()
        let before = world.recorded

        await world.ask("I'm 11", index: 1)
        world.model.draft = "half a next message"
        await world.client.emit(.delta(text: "Mercurius is for ages 13 and up."), on: 1)
        await world.client.emit(.safety(SafetyNotice(kind: .under13)), on: 1)
        await until({ world.model.isClosedForAge }, "closed")

        #expect(world.model.messages.map(\.content) == ["What is a token?", "A piece of text."])
        #expect(world.stored.map(\.content) == ["What is a token?", "A piece of text."])
        #expect(world.model.draft.isEmpty)
        #expect(world.model.phase == .idle)
        #expect(world.recorded == before)
        world.model.draft = "hello?"
        world.model.send()
        world.model.explainMore()
        world.model.retry()
        world.model.sendQuickReply("I picked A) yes")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.client.callCount == 2)
    }

    // MARK: A crisis reply that is stopped or cut off

    private func reopen(_ world: World) -> ChatViewModel {
        ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                      sessionIdProvider: { "session-safety" }, store: world.store)
    }

    private func failed(_ world: World) async {
        await until({ if case .failed = world.model.phase { return true } else { return false } }, "failed")
    }

    @Test("Stop after the hotlines streamed, before the frame: the card, kept in the store and through Retry")
    func stopped() async {
        let world = World()
        await world.ask("an invented hard message")
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await until({ world.model.messages.last?.content == crisisReply }, "text")
        world.model.cancel()
        #expect(world.model.phase == .failed(reason: "Cancelled.", isRetryable: true))
        #expect(world.model.messages.map(\.needsSupport) == [false, true])
        #expect(world.model.messages.last?.content == crisisReply)
        let reopened = reopen(world)
        #expect(reopened.messages.map(\.needsSupport) == [false, true])
        #expect(reopened.messages.last?.content == crisisReply)

        world.model.retry()
        #expect(world.model.messages.map(\.needsSupport) == [false, true], "the card stays while Merc writes again")
        await until({ world.client.callCount == 2 }, "retry")
        #expect(world.client.histories[1].map(\.role) == ["user"])
        // The new reply's own words don't have to say it again.
        await world.client.emit(.delta(text: "I'm still here."), on: 1)
        await world.client.emit(complete("I'm still here."), on: 1)
        await world.client.finish(1)
        await world.settle()
        #expect(world.model.messages.last?.content == "I'm still here.")
        #expect(world.model.messages.last?.needsSupport == true)
        #expect(world.stored.map(\.content) == ["an invented hard message", "I'm still here."], "saved once")
        #expect(world.achievements.earned.isEmpty)
        #expect(world.streak.current == 0)
        #expect(world.recorded == 0, "\(world.telemetry.recent)")
    }

    @Test("The frame first, then Stop or a drop before any word: the card stays, with the help line", arguments: [true, false])
    func frameFirst(stop: Bool) async {
        let world = World()
        await world.ask("an invented hard message")
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await until({ world.model.messages.last?.needsSupport == true }, "card")
        #expect(reopen(world).messages.last?.needsSupport == true, "saved at once: the app may be closed now")
        if stop { world.model.cancel() } else { await world.client.fail(0, APIError.connectionLost) }
        await failed(world)
        #expect(world.model.messages.last?.content == CrisisCardCopy.line)
        #expect(reopen(world).messages.map(\.content) == ["an invented hard message", CrisisCardCopy.line])
        #expect(world.recorded == 0)
    }

    @Test("The frame first, then a whole reply: one saved reply, no question on its way")
    func frameFirstWhole() async {
        let world = World()
        await world.ask("an invented hard message")
        let requestId = world.client.options[0].requestId
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: requestId, messageId: "m1")), on: 0)
        await until({ world.model.phase == .idle }, "answer")
        #expect(world.model.messages.last?.coach == nil)
        await world.client.fail(0, APIError.connectionLost)
        await until({ world.model.cardStreamCount == 0 }, "stream over")
        #expect(world.model.messages.last?.coach == nil)
        #expect(world.model.messages.last?.needsSupport == true)
        #expect(world.stored.map(\.content) == ["an invented hard message", crisisReply])
        #expect(world.recorded == 0, "\(world.telemetry.recent)")
    }

    @Test("The connection drops after answer_done, before the frame: the card, no broken question, no event",
          arguments: [true, false])
    func dropAfterAnswerDone(leaves: Bool) async {
        let world = World()
        await world.ask("an invented hard message")
        let requestId = world.client.options[0].requestId
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: requestId, messageId: "m1")), on: 0)
        await until({ world.model.phase == .idle }, "answer")
        let thread = world.model.conversationId
        if leaves { world.model.startNewConversation() }
        await world.client.fail(0, APIError.connectionLost)
        await until({ world.model.cardStreamCount == 0 }, "stream over")
        if !leaves {
            #expect(world.model.messages.last?.needsSupport == true)
            #expect(world.model.messages.last?.coach == nil)
        }
        let kept = MessageMeta.decode(thread.flatMap { world.store.loadMessages(conversationId: $0).last }?.meta)
        #expect(kept?.support == true)
        #expect(kept?.coach == nil)
        #expect(world.achievements.earned.isEmpty)
        #expect(world.recorded == 0, "\(world.telemetry.recent)")
    }

    @Test("The frame, then a drop before complete: the card on reopen, and through a Retry that fails too")
    func dropAfterFrame() async {
        let world = World(coach: false)
        let words = "I'm really glad you told me."
        await world.ask("an invented hard message")
        await world.client.emit(.delta(text: words), on: 0)
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await world.client.fail(0, APIError.connectionLost)
        await failed(world)
        let reopened = reopen(world)
        #expect(reopened.messages.map(\.needsSupport) == [false, true])
        #expect(reopened.messages.last?.content == words)
        #expect(reopened.phase == .idle)

        world.model.retry()
        await until({ world.client.callCount == 2 }, "retry")
        await world.client.fail(1, APIError.offline)
        await failed(world)
        #expect(world.model.messages.last?.needsSupport == true)
        #expect(world.model.messages.last?.content == words, "its words come back")
        #expect(world.stored.map(\.content) == ["an invented hard message", words])
    }

    @Test("A stream that ends cleanly with no complete earns nothing: the hotlines may have been still to come")
    func cleanEndWithoutComplete() async {
        let world = World(coach: false)
        await world.ask("an invented hard message")
        await world.client.emit(.delta(text: "I'm really glad you told me."), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.model.messages.last?.content == "I'm really glad you told me.")
        #expect(world.achievements.earned.isEmpty)
        #expect(world.recorded == 0, "\(world.telemetry.recent)")
    }

    @Test("988 as a plain number: the turn earns, and the streak shows")
    func plainNumber() async {
        let world = World(coach: false)
        await world.ask("26 x 38")
        await world.client.emit(.delta(text: "26 x 38 = 988"), on: 0)
        await world.client.emit(complete("26 x 38 = 988"), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.model.messages.last?.needsSupport == false)
        #expect(world.achievements.earned.contains(AchievementCatalog.firstConversation))
        #expect(world.streak.current == 7)
        #expect(world.telemetry.count(.newQuestion) == 1)
        #expect(!LessonCrisisGuard.isHandoff("Text HOME to 741741."))
        #expect(LessonCrisisGuard.isHandoff(crisisReply))
    }

    @Test("Under 13, typed as a card reply: no stored text or metadata keeps the words", arguments: [false, true])
    func under13CardReply(leaves: Bool) async throws {
        let world = World()
        await world.ask("What is a mole?")
        let first = world.client.options[0].requestId
        await world.client.emit(.delta(text: "A count."), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: first, messageId: "m1")), on: 0)
        await world.client.emit(.coach(CoachEvent(
            requestId: first, messageId: "m1",
            status: .open(CoachCardPayload(cardId: "c1", turn: 0, kind: .shortText, prompt: "A count of what?",
                                           choices: [])),
            token: "tok")), on: 0)
        await world.client.emit(complete("A count."), on: 0)
        await world.client.finish(0)
        await world.settle()

        let card = try #require(world.model.messages.last?.id)
        #expect(world.model.answerCard(messageId: card, text: "im 11 years old"))
        await until({ world.client.callCount == 2 }, "card reply")
        let second = world.client.options[1].requestId
        await world.client.emit(.delta(text: "Thanks for telling me."), on: 1)
        if leaves {
            await world.client.emit(.answerDone(AnswerDoneEvent(requestId: second, messageId: "m2")), on: 1)
            await until({ world.model.phase == .idle }, "answer")
            world.model.startNewConversation()
        }
        await world.client.emit(.safety(SafetyNotice(kind: .under13)), on: 1)
        await until({ world.model.isClosedForAge }, "closed")

        #expect(world.stored.map(\.content) == ["What is a mole?", "A count."])
        let kept = world.stored.map { $0.content + String(decoding: $0.meta ?? Data(), as: UTF8.self) }.joined()
        #expect(!kept.contains("im 11"), "\(kept)")
        let state = MessageMeta.decode(world.stored.last?.meta)?.coach
        #expect(state?.submission == nil)
        #expect(state?.status == .finished)
    }

    enum Ending: CaseIterable { case stop, drop, error, whole, stopNoFrame, dropNoFrame }

    @Test("A crisis typed as a card reply: however the turn ends, the card is closed and keeps no words",
          arguments: Ending.allCases)
    func crisisCardReply(ending: Ending) async throws {
        let world = World()
        await world.ask("What is a mole?")
        let first = world.client.options[0].requestId
        await world.client.emit(.delta(text: "A count."), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: first, messageId: "m1")), on: 0)
        await world.client.emit(.coach(CoachEvent(
            requestId: first, messageId: "m1",
            status: .open(CoachCardPayload(cardId: "c1", turn: 0, kind: .shortText, prompt: "A count of what?",
                                           choices: [])),
            token: "tok")), on: 0)
        await world.client.emit(complete("A count."), on: 0)
        await world.client.finish(0)
        await world.settle()

        let card = try #require(world.model.messages.last?.id)
        #expect(world.model.answerCard(messageId: card, text: "an invented hard message"))
        await until({ world.client.callCount == 2 }, "card reply")
        if ending != .stopNoFrame, ending != .dropNoFrame {
            await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 1)
        }
        await world.client.emit(.delta(text: crisisReply), on: 1)
        await until({ world.model.messages.last?.content == crisisReply }, "text")
        switch ending {
        case .stop, .stopNoFrame:
            world.model.cancel()
        case .drop, .dropNoFrame:
            await world.client.fail(1, APIError.connectionLost)
            await failed(world)
        case .error:
            await world.client.emit(.streamError(message: "Mercurius hit a snag."), on: 1)
            await failed(world)
        case .whole:
            await world.client.emit(complete(crisisReply, safety: .crisis), on: 1)
            await world.client.finish(1)
            await world.settle()
        }

        func expectClosed(_ model: ChatViewModel) {
            let state = model.messages.first { $0.id == card }?.coach
            #expect(state?.status == .finished)
            #expect(state?.submission == nil)
            #expect(model.messages.last?.needsSupport == true)
        }
        expectClosed(world.model)
        #expect(world.model.activeCoachMessageId == nil)
        expectClosed(reopen(world))
        let kept = world.stored.compactMap(\.meta).map { String(decoding: $0, as: UTF8.self) }.joined()
        #expect(!kept.contains("hard message"), "\(kept)")
        guard ending != .whole else { return }
        world.model.retry()
        await until({ world.client.callCount == 3 }, "retry")
        expectClosed(world.model)
        #expect(world.model.activeCoachMessageId == nil)
    }

    @Test("The report flag: beside a finished or cut-off reply, never a streaming, failed-empty or student one")
    func reportFlag() {
        func offers(_ role: ChatMessage.Role, _ text: String, _ status: ChatMessage.Status) -> Bool {
            var message = ChatMessage(role: role, content: text)
            message.status = status
            return MessageBubbleView.offersReport(message)
        }
        #expect(offers(.assistant, "A count.", .idle))
        #expect(offers(.assistant, "A co", .interrupted))
        #expect(offers(.assistant, "A co", .failed(reason: "Cancelled.")))
        #expect(!offers(.assistant, "A co", .streaming))
        #expect(!offers(.assistant, " ", .failed(reason: "Cancelled.")))
        #expect(!offers(.user, "What is a mole?", .idle))
    }

    @Test("A lesson: a crisis reply finishes nothing, even with the pass marker")
    func lesson() async {
        let world = World(coach: false)
        var finished = 0
        world.model.onLessonComplete = { finished += 1 }
        _ = world.model.beginLessonConversation(starter: "Hello from Merc.", lessonId: "u1_l1")
        await until({ world.client.callCount == 1 }, "lesson opening")
        await world.client.emit(.delta(text: crisisReply), on: 0)
        await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await world.client.emit(complete(crisisReply, safety: .crisis, lessonComplete: true), on: 0)
        await world.client.finish(0)
        await world.settle()
        #expect(world.model.messages.last?.needsSupport == true)
        #expect(finished == 0)
        #expect(world.model.lessonCompletionEvents == 0)
        #expect(world.achievements.earned.isEmpty)
    }

    @Test("From a flagged reply on, a lesson thread is drawn plainly, and the index notices the flag")
    func guardedFromTheFlag() {
        let index = LessonCrisisIndex()
        var thread = [ChatMessage(role: .assistant, content: "Hello."),
                      ChatMessage(role: .user, content: "Hi."),
                      ChatMessage(role: .assistant, content: "Someone can help."),
                      ChatMessage(role: .assistant, content: "Back to it.")]
        #expect(index.guardedReplies(in: thread).isEmpty)
        thread[2].needsSupport = true
        #expect(index.guardedReplies(in: thread) == [thread[2].id, thread[3].id])
    }

    @Test("No practice chip and no quiz beside the help card")
    func noPromptBeside() {
        let line = "Glad you said it.\n\nTry asking me: \"What is a token?\""
        var message = ChatMessage(role: .assistant, content: line)
        #expect(PracticeLine.chip(messages: [message], isIdle: true, draft: "") != nil)
        message.needsSupport = true
        #expect(PracticeLine.chip(messages: [message], isIdle: true, draft: "") == nil)
    }

    @Test("VoiceOver: once, when the card comes in; not for a chat opened from History")
    func announcement() {
        var message = ChatMessage(role: .assistant, content: crisisReply)
        let before = SupportArrival(latest: message)
        message.needsSupport = true
        let after = SupportArrival(latest: message)
        #expect(after.isArrival(after: before))
        #expect(!after.isArrival(after: after))
        #expect(!after.isArrival(after: SupportArrival(latest: nil)), "opened from History")
        #expect(!SupportArrival(latest: ChatMessage(role: .user, content: "ok")).isArrival(after: after))
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: message) == nil)
    }
}


@Suite("Who answers in a debate")
@MainActor
struct DebateSpeakerTests {
    /// The ordinary send, not only Retry and Explain more.
    @Test("A sent message gets Mars's reply, on the page and in the store; a tutoring one Merc's")
    func sent() async throws {
        for mode in [ChatMode.debate, .socratic] {
            let world = World(coach: false)
            world.modes.outcome = .success(APIClient.ModeChange(mode: mode.rawValue, unlocked: false))
            if mode == .debate { await world.model.startNewConversation(in: .debate) }
            #expect(world.model.currentMode == mode)
            await world.ask("Schools should drop homework.")
            #expect(world.model.messages.last?.speaker == (mode == .debate ? .mars : .merc), "while he thinks")
            await world.client.emit(.complete(ChatResponse(reply: "Then what replaces the practice?", mode: mode.rawValue,
                                                            streak: 7, lessonComplete: nil, safety: nil)), on: 0)
            await world.client.finish(0)
            await world.settle()
            #expect(world.model.messages.last?.speaker == (mode == .debate ? .mars : .merc))
            #expect(MessageMeta.decode(world.stored.last?.meta)?.helper == (mode == .debate ? "mars" : nil))
        }
    }
}
