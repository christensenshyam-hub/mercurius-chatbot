import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// MARK: - A client with one stream per request

/// Records every request's options and keeps each request's stream open
/// until the test drives it, so a test can send a second question while
/// the first answer's card is still on its way.
final class CoachStreamClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [AsyncThrowingStream<ChatStreamEvent, Error>.Continuation] = []
    private(set) var options: [ChatRequestOptions] = []
    private(set) var histories: [[ChatMessageDTO]] = []

    var callCount: Int { lock.withLock { options.count } }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        streamChat(messages: messages, sessionId: sessionId, responseMode: responseMode, imageId: imageId,
                   options: .none)
    }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?, options: ChatRequestOptions) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        lock.withLock {
            self.options.append(options)
            histories.append(messages)
        }
        return AsyncThrowingStream { continuation in
            self.lock.withLock { self.continuations.append(continuation) }
        }
    }

    private func continuation(_ index: Int) async -> AsyncThrowingStream<ChatStreamEvent, Error>.Continuation? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if let cont = lock.withLock({ index < continuations.count ? continuations[index] : nil }) { return cont }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("stream \(index) never opened")
        return nil
    }

    func emit(_ event: ChatStreamEvent, on index: Int) async {
        await continuation(index)?.yield(event)
        await Task.yield()
    }

    func finish(_ index: Int) async {
        await continuation(index)?.finish()
        await Task.yield()
    }

    func fail(_ index: Int, _ error: Error) async {
        await continuation(index)?.finish(throwing: error)
        await Task.yield()
    }
}

final class StubCoachRetrier: CoachRetrying, @unchecked Sendable {
    var result: CoachEvent?
    private(set) var calls = 0
    private(set) var retryTokens: [String?] = []
    func retryCoachQuestion(sessionId: String, messageId: String, retryToken: String?, question: String,
                            answer: String) async throws -> CoachEvent? {
        calls += 1
        retryTokens.append(retryToken)
        return result
    }
}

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
private func makeModel(_ client: CoachStreamClient, store: ChatStore? = nil, coach: Bool = true,
                       tutoringDefault: TutoringStyle = .answerFirst,
                       achievements: AchievementStore? = nil,
                       retrier: CoachRetrying? = nil, helper: CoachHelping? = nil,
                       modeClient: FakeModeClient = FakeModeClient()) -> ChatViewModel {
    let model = ChatViewModel(chatClient: client, modeClient: modeClient,
                              sessionIdProvider: { "session-coach" }, store: store,
                              achievementStore: achievements)
    model.configureCoach(isEnabled: { coach }, tutoringDefault: { tutoringDefault }, retrier: retrier,
                         helper: helper)
    return model
}

private enum Frames {
    static func card(_ id: String = "c1", requestId: String?, messageId: String = "m1", turn: Int = 0,
                     prompt: String = "If the inside changed to x³, what factor would go in front of the cosine?",
                     token: String = "tok") -> ChatStreamEvent {
        .coach(CoachEvent(requestId: requestId, messageId: messageId,
                          status: .open(CoachCardPayload(cardId: id, turn: turn, kind: .singleChoice, prompt: prompt,
                                                         choices: [CoachChoice(id: "a", label: "3x²"),
                                                                   CoachChoice(id: "b", label: "3x"),
                                                                   CoachChoice(id: "c", label: "x³")])),
                          bankEligible: true, token: token))
    }

    static func done(_ requestId: String?, _ messageId: String = "m1") -> ChatStreamEvent {
        .answerDone(AnswerDoneEvent(requestId: requestId, messageId: messageId))
    }

    static func complete(_ reply: String) -> ChatStreamEvent {
        .complete(ChatResponse(reply: reply, mode: "socratic", streak: 4))
    }
}

/// Spec R2 Pass 1 acceptance (§3 row 1, §5.5): no tap starts coaching, and a
/// new question works at once — including while the previous card loads.
@Suite("ChatViewModel: answer first + Merc asks")
@MainActor
struct ChatViewModelCoachTests {

    @Test("An ordinary question declares coach_v1, answer_first and a request id")
    func optionsOnASend() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == 1 }, "request")
        let options = client.options[0]
        #expect(options.coachCapable)
        #expect(options.tutoring == .answerFirst)
        #expect(options.requestId != nil)
        #expect(options.coach == nil)
        #expect(options.directive == nil)
    }

    @Test("Coaching off: the request is exactly the pre-Spec R2 one")
    func coachOff() async {
        let client = CoachStreamClient()
        let model = makeModel(client, coach: false)
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == 1 }, "request")
        #expect(!client.options[0].coachCapable)
        #expect(client.options[0].tutoring == nil)
        #expect(!model.coachEnabled)
    }

    @Test("answer_done frees the composer while the card is still coming; the card then opens under the answer")
    func answerDoneFreesComposer() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**Answer**  2x cos(x²)"), on: 0)
        await client.emit(Frames.done(rid), on: 0)
        await until({ model.phase == .idle }, "idle after answer_done")
        let answer = model.messages.last!
        #expect(answer.content == "**Answer**  2x cos(x²)")
        #expect(answer.status == .idle)
        #expect(answer.coach?.status == .pending)
        #expect(answer.serverMessageId == "m1")

        await client.emit(Frames.card(requestId: rid), on: 0)
        await until({ model.messages.last?.coach?.status == .open }, "card open")
        #expect(model.activeCoachMessageId == answer.id)
        await client.emit(Frames.complete("**Answer**  2x cos(x²)"), on: 0)
        await client.finish(0)
        await until({ model.messages.last?.coach?.status == .open }, "card stays open")
    }

    @Test("A new question goes at once while the previous card loads; the late card lands inactive and never takes focus")
    func newQuestionWhileCardLoads() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        model.draft = "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
        model.send()
        await until({ client.callCount == 1 }, "first request")
        let first = client.options[0].requestId
        await client.emit(.delta(text: "**Answer**  4 mol H₂O"), on: 0)
        await client.emit(Frames.done(first, "m17"), on: 0)
        await until({ model.phase == .idle }, "first answer done")
        let chemistry = model.messages.last!.id

        // The student asks the next problem without touching the card.
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == 2 }, "second request admitted")
        let second = client.options[1].requestId
        #expect(second != first)

        // The first card arrives late, mid second answer.
        await client.emit(.delta(text: "**Answer**  2x cos(x²)"), on: 1)
        await client.emit(Frames.card("c17", requestId: first, messageId: "m17"), on: 0)
        await until({ model.messages.first { $0.id == chemistry }?.coach?.status == .inactive }, "late card inactive")
        #expect(model.activeCoachMessageId == nil)
        #expect(model.phase == .streaming)
        await client.emit(Frames.complete("**Answer**  4 mol H₂O"), on: 0)
        await client.finish(0)

        // The second answer gets its own card, which is the active one.
        await client.emit(Frames.done(second, "m18"), on: 1)
        await client.emit(Frames.card("c18", requestId: second, messageId: "m18"), on: 1)
        let calculus = model.messages.last!.id
        await until({ model.activeCoachMessageId == calculus }, "second card active")
        #expect(model.messages.first { $0.id == chemistry }?.content == "**Answer**  4 mol H₂O")
        #expect(model.messages.first { $0.id == chemistry }?.coach?.card?.cardId == "c17")
        #expect(model.messages.last?.coach?.card?.cardId == "c18")
    }

    @Test("Sending a new question releases the open card (still readable)")
    func newQuestionReleasesCard() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        let firstAnswer = model.messages.last!.id
        model.draft = "Next: balance Fe + O₂ → Fe₂O₃"
        model.send()
        await until({ client.callCount == 2 }, "second request")
        let released = model.messages.first { $0.id == firstAnswer }?.coach
        #expect(released?.status == .released)
        #expect(released?.card?.prompt.isEmpty == false)
        #expect(model.activeCoachMessageId == nil)
    }

    @Test("Duplicate card frames change nothing")
    func duplicateFrames() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        let before = model.messages
        await client.emit(Frames.card("c1", requestId: client.options[0].requestId), on: 0)
        await client.emit(Frames.card("c1", requestId: client.options[0].requestId), on: 0)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.messages == before)
    }

    @Test("A card that fails after the answer never touches the answer or the phase")
    func cardFailureKeepsAnswer() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        model.draft = "Why does ice float?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        await client.emit(.delta(text: "Ice is less dense than liquid water."), on: 0)
        await client.emit(Frames.done(client.options[0].requestId), on: 0)
        await until({ model.phase == .idle }, "answer done")
        await client.emit(.streamError(message: "upstream exploded"), on: 0)
        await until({ model.messages.last?.coach?.status == .unavailable }, "card unavailable")
        #expect(model.phase == .idle)
        #expect(model.messages.last?.content == "Ice is less dense than liquid water.")
        #expect(model.messages.last?.status == .idle)
    }

    @Test("A stream that ends after the answer without a card marks it unavailable; 'Retry question' fetches it")
    func retryQuestion() async {
        let client = CoachStreamClient()
        let retrier = StubCoachRetrier()
        let model = makeModel(client, retrier: retrier)
        model.draft = "Why does ice float?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        await client.emit(.delta(text: "Ice is less dense."), on: 0)
        await client.emit(Frames.done(client.options[0].requestId), on: 0)
        await client.emit(.coach(CoachEvent(requestId: client.options[0].requestId, messageId: "m1",
                                            status: .unavailable(reason: "malformed"), retryToken: "rt")), on: 0)
        await client.finish(0)
        let id = model.messages.last!.id
        await until({ model.messages.last?.coach?.status == .unavailable }, "unavailable")
        #expect(model.canRetryCardQuestion(id))
        if case .coach(let event) = Frames.card("c9", requestId: nil) { retrier.result = event }
        await model.retryCardQuestion(messageId: id)
        #expect(retrier.calls == 1)
        #expect(retrier.retryTokens == ["rt"])
        #expect(model.messages.last?.coach?.status == .open)
        #expect(model.activeCoachMessageId == id)
    }

    @Test("A card for an answer that expected none (a directive, a reply) is dropped")
    func strayCardDropped() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        #expect(model.requestDirectHelp(.showSteps))
        await until({ client.callCount == 2 }, "directive request")
        #expect(client.options[1].directive == .showSteps)
        #expect(model.messages[model.messages.count - 2].content == "Show me the steps.")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "Step 1…"), on: 1)
        await client.emit(Frames.done(rid, "m2"), on: 1)
        await client.emit(Frames.card("c2", requestId: rid, messageId: "m2"), on: 1)
        await client.emit(Frames.complete("Step 1…"), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle }, "idle")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.messages.last?.coach == nil)
        // The card above is untouched by the directive.
        #expect(model.messages[1].coach?.status == .open)
    }

    @Test("A tapped choice goes once, as a visible card reply bound to the card, and earns nothing")
    func cardReply() async {
        let client = CoachStreamClient()
        let defaults = UserDefaults(suiteName: "coach-reply-\(UUID().uuidString)")!
        let achievements = AchievementStore(defaults: defaults)
        let model = makeModel(client, achievements: achievements)
        await answer(model, client, index: 0, card: "c1")
        // Earned by the question itself.
        #expect(achievements.has(AchievementCatalog.firstConversation))
        let cardMessage = model.messages.last!.id
        // From here nothing may be earned: a card reply earns nothing.
        achievements.reset()

        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        #expect(!model.answerCard(messageId: cardMessage, choiceId: "a"))   // a second tap: nothing
        await until({ client.callCount == 2 }, "reply request")
        let reply = client.options[1].coach
        #expect(reply != nil)
        #expect(reply?.cardId == "c1")
        #expect(reply?.choiceId == "b")
        #expect(reply?.turn == 0)
        #expect(reply?.messageId == "m1")
        #expect(reply?.token == "tok")
        #expect(client.options[1].coachCapable)
        let student = model.messages[model.messages.count - 2]
        #expect(student.content == "3x")
        #expect(student.isCoachReply)
        #expect(model.messages.first { $0.id == cardMessage }?.coach?.status == .awaitingReply)
        #expect(achievements.earnedCount == 0)

        // The same card moves to its next turn; never a second card.
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "You brought the 3 down."), on: 1)
        await client.emit(Frames.done(rid, "m2"), on: 1)
        await client.emit(.coachState(CoachStateEvent(
            requestId: rid, messageId: "m2", cardId: "c1", turn: 1, status: .open,
            prompt: "When you differentiate a power, what happens to its exponent?", token: "tok2")), on: 1)
        await client.emit(Frames.card("c-extra", requestId: rid, messageId: "m2"), on: 1)
        await client.emit(Frames.complete("You brought the 3 down."), on: 1)
        await client.finish(1)
        await until({ model.messages.first { $0.id == cardMessage }?.coach?.card?.turn == 1 }, "next turn")
        let card = model.messages.first { $0.id == cardMessage }?.coach
        #expect(card?.status == .open)
        #expect(card?.card?.cardId == "c1")
        #expect(model.messages.last?.coach == nil)
        #expect(model.activeCoachMessageId == cardMessage)
    }

    @Test("A card reply never updates the streak")
    func cardReplySkipsStreak() async {
        let client = CoachStreamClient()
        let defaults = UserDefaults(suiteName: "coach-streak-\(UUID().uuidString)")!
        let streak = StreakStore(defaults: defaults)
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "s" }, streakStore: streak)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
        await answer(model, client, index: 0, card: "c1", streak: 4)
        #expect(streak.current == 4)
        #expect(model.answerCard(messageId: model.messages.last!.id, choiceId: "unsure"))
        await until({ client.callCount == 2 }, "reply")
        #expect(model.messages[model.messages.count - 2].content == ChatViewModel.unsureReply)
        await client.emit(.delta(text: "Here's a clue."), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Here's a clue.", mode: "socratic", streak: 9)), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle }, "idle")
        #expect(streak.current == 4)
        // The reply's turn ended without a coach_state: closed quietly.
        #expect(model.messages[1].coach?.status == .finished)
    }

    @Test("A refused reply closes the card and says so; no Retry")
    func rejectedReply() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        #expect(model.answerCard(messageId: model.messages.last!.id, choiceId: "a"))
        await until({ client.callCount == 2 }, "reply")
        await client.emit(.coachRejected(code: "stale_turn", message: "old"), on: 1)
        await until({ if case .failed = model.phase { return true } else { return false } }, "failed")
        #expect(model.phase == .failed(reason: "old", isRetryable: false))
        #expect(ChatViewModel.coachRejectionCopy(" ").hasPrefix("Merc has moved on"))
        #expect(model.messages[1].coach?.status == .finished)
    }

    @Test("Move on folds the card with no request; Answer reactivates it")
    func moveOnAndBack() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        let id = model.messages.last!.id
        model.dismissCard(messageId: id)
        #expect(model.messages.last?.coach?.status == .dismissed)
        #expect(model.activeCoachMessageId == nil)
        #expect(client.callCount == 1)
        model.reactivateCard(messageId: id)
        #expect(model.messages.last?.coach?.status == .open)
        #expect(model.activeCoachMessageId == id)
        #expect(client.callCount == 1)
    }

    @Test("A short composer draft answers the open card under the label; flipping it sends a new question")
    func composerReplyBinding() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        let id = model.messages.last!.id
        model.draft = "Differentiate cos(3x²)"
        #expect(model.composerReplyTarget == nil)
        model.draft = "3x²"
        #expect(model.composerReplyTarget == id)
        model.sendDraftAsNewQuestion = true
        #expect(model.composerReplyTarget == nil)
        #expect(model.composerReplyCandidate == id)
        model.sendDraftAsNewQuestion = false
        model.send()
        await until({ client.callCount == 2 }, "reply")
        #expect(client.options[1].coach?.text == "3x²")
        #expect(model.draft.isEmpty)
    }

    @Test("A photo is always a new question, never a card reply")
    func photoIsNewQuestion() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        model.draft = "oxygen"
        #expect(model.composerReplyTarget != nil)
        model.attachImage(data: Data([0xFF, 0xD8]))
        #expect(model.composerReplyTarget == nil)
    }

    @Test("Explain more on an answer-first thread is direct help: no card")
    func explainMoreIsDirect() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        model.dismissCard(messageId: model.messages.last!.id)
        model.explainMore()
        await until({ client.callCount == 2 }, "explain more")
        #expect(client.options[1].directive == .explainMore)
    }

    // MARK: - Tutoring style per thread

    @Test("New threads take the default; Settings' explicit choice wins; flipping is in place and saved")
    func tutoringPerThread() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        #expect(model.currentTutoring == .answerFirst)
        #expect(model.answersFirst)
        let thread = model.conversationId
        #expect(await model.setTutoring(.guideFirst))
        #expect(model.conversationId == thread)
        #expect(model.currentTutoring == .guideFirst)
        #expect(store.loadConversation(conversationId: thread!)?.tutoring == "guide_first")

        let guided = makeModel(CoachStreamClient(), store: InMemoryChatStore(), tutoringDefault: .guideFirst)
        #expect(guided.currentTutoring == .guideFirst)
    }

    @Test("A thread saved before Spec R2 keeps question-first until the student flips it")
    func legacyThreadKeepsGuideFirst() async {
        let store = InMemoryChatStore()
        let convo = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: Date()), to: convo)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "What do you think?", createdAt: Date()),
                     to: convo)
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        #expect(model.conversationId == convo)
        #expect(model.currentTutoring == .guideFirst)
        model.draft = "Solve 2x = 6"
        model.send()
        await until({ client.callCount == 1 }, "request")
        #expect(client.options[0].tutoring == .guideFirst)
        #expect(store.loadConversation(conversationId: convo)?.tutoring == nil)
    }

    @Test("An empty new thread records the style its first question was asked in")
    func firstSendRecordsStyle() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        model.draft = "Why does ice float?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        #expect(store.loadConversation(conversationId: model.conversationId!)?.tutoring == "answer_first")
    }

    @Test("Debate never declares coach_v1")
    func debateStaysLegacy() async {
        let client = CoachStreamClient()
        let modes = FakeModeClient()
        modes.outcome = .success(APIClient.ModeChange(mode: "debate", unlocked: false))
        let model = makeModel(client, modeClient: modes)
        #expect(await model.switchMode(to: .debate))
        #expect(model.currentMode == .debate)
        model.draft = "AI will replace teachers."
        model.send()
        await until({ client.callCount == 1 }, "request")
        #expect(!client.options[0].coachCapable)
        #expect(client.options[0].tutoring == nil)
    }

    // MARK: - Persistence and resume

    @Test("A card is saved with its answer and comes back on reopen without any request")
    func cardSurvivesReopen() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        await answer(model, client, index: 0, card: "c1")
        #expect(model.answerCard(messageId: model.messages.last!.id, choiceId: "a"))
        await until({ client.callCount == 2 }, "reply")

        // Relaunch mid-reply: the reply never landed.
        let reopened = makeModel(CoachStreamClient(), store: store)
        let card = reopened.messages.first { $0.role == .assistant }?.coach
        #expect(card?.status == .open)
        #expect(card?.card?.cardId == "c1")
        #expect(reopened.messages.first { $0.role == .assistant }?.serverMessageId == "m1")
        #expect(reopened.messages.first { $0.isCoachReply }?.coachReply?.cardId == "c1")
    }

    @Test("Retry after a relaunch re-sends a cut-off card reply as that reply, same submission")
    func retryInterruptedReply() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        await answer(model, client, index: 0, card: "c1")
        #expect(model.answerCard(messageId: model.messages.last!.id, choiceId: "b"))
        await until({ client.callCount == 2 }, "reply")
        let firstSubmission = client.options[1].coach?.submissionId

        let relaunchClient = CoachStreamClient()
        let reopened = makeModel(relaunchClient, store: store)
        #expect(reopened.phase == .failed(reason: "Merc's reply was interrupted.", isRetryable: true))
        reopened.retry()
        await until({ relaunchClient.callCount == 1 }, "retry")
        let resent = relaunchClient.options[0].coach
        #expect(resent?.cardId == "c1")
        #expect(resent?.choiceId == "b")
        #expect(resent?.submissionId == firstSubmission)
        #expect(reopened.messages.first { $0.role == .assistant }?.coach?.status == .awaitingReply)
    }

    @Test("Stop during a card reply: the card takes a reply again, and Retry re-sends it, same submission")
    func stopDuringCardReply() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        await answer(model, client, index: 0, card: "c1")
        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await until({ client.callCount == 2 }, "reply")
        let first = client.options[1].coach?.submissionId
        await client.emit(.delta(text: "You brought"), on: 1)
        model.cancel()
        let card = model.messages.first { $0.id == cardMessage }?.coach
        #expect(card?.status == .open)
        #expect(card?.pendingChoiceId == nil)
        model.retry()
        await until({ client.callCount == 3 }, "retry")
        #expect(client.options[2].coach?.submissionId == first)
        #expect(client.options[2].coach?.choiceId == "b")
        #expect(model.messages.first { $0.id == cardMessage }?.coach?.status == .awaitingReply)
    }

    @Test("The final text differs from the streamed answer only by trailing blank lines: no content change once the card is there")
    func completeKeepsContentWhenOnlyWhitespaceDiffers() async {
        let client = CoachStreamClient()
        let model = makeModel(client)
        model.draft = "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**4 mol H₂O**\n\nOxygen runs out first.\n\n"), on: 0)
        await client.emit(Frames.done(rid), on: 0)
        let id = model.messages.last!.id
        // answer_done: the answer is over, so its trailing blank lines go
        // now, before the card is there.
        await until({ model.phase == .idle }, "answer done")
        #expect(model.messages.last?.content == "**4 mol H₂O**\n\nOxygen runs out first.")
        await client.emit(Frames.card("c1", requestId: rid), on: 0)
        await until({ model.messages.last?.coach?.status == .open }, "card")
        let withCard = model.messages.last
        await client.emit(Frames.complete("**4 mol H₂O**\n\nOxygen runs out first."), on: 0)
        await client.finish(0)
        await until({ model.cardStreamCount == 0 }, "stream done")
        #expect(model.messages.last?.id == id)
        #expect(model.messages.last?.content == withCard?.content)
        // A real difference is still applied.
        #expect(ChatViewModel.trailingTrimmed("a b \n\n\t") == "a b")
    }

    @Test("Retry question needs the server's retryToken: without one there is no Retry")
    func noRetryWithoutToken() async {
        let client = CoachStreamClient()
        let retrier = StubCoachRetrier()
        let model = makeModel(client, retrier: retrier)
        model.draft = "Why does ice float?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        await client.emit(.delta(text: "Ice is less dense."), on: 0)
        await client.emit(Frames.done(client.options[0].requestId), on: 0)
        // The stream drops before the card frame: no token was ever sent.
        await client.finish(0)
        let id = model.messages.last!.id
        await until({ model.messages.last?.coach?.status == .unavailable }, "unavailable")
        #expect(!model.canRetryCardQuestion(id))
        await model.retryCardQuestion(messageId: id)
        #expect(retrier.calls == 0)
        #expect(model.messages.last?.content == "Ice is less dense.")
    }

    @Test("Only the latest answer's open card is active after a reopen")
    func activeAfterReopen() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        await answer(model, client, index: 0, card: "c1")
        let reopened = makeModel(CoachStreamClient(), store: store)
        #expect(reopened.activeCoachMessageId == reopened.messages.last?.id)
    }

    // MARK: - Helpers

    /// Ask a question on stream `index` and let its answer and card arrive.
    private func answer(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, card: String,
                        streak: Int = 4) async {
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
        let rid = client.options[index].requestId
        await client.emit(.delta(text: "**Answer**  2x cos(x²)"), on: index)
        await client.emit(Frames.done(rid), on: index)
        await client.emit(Frames.card(card, requestId: rid), on: index)
        await client.emit(.complete(ChatResponse(reply: "**Answer**  2x cos(x²)", mode: "socratic", streak: streak)),
                          on: index)
        await client.finish(index)
        await until({ model.messages.last?.coach?.status == .open }, "card \(card) open")
        await until({ model.phase == .idle }, "idle")
        // The card arrives before `complete`: wait until the stream has
        // processed it too (its streak, its final text), or a test races it.
        await until({ model.cardStreamCount == 0 }, "stream \(index) done")
    }
}

// MARK: - R2 fixes pass 2: help inside the card, and openCard

/// Help that waits until the test answers it.
private final class StubCoachHelper: CoachHelping, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<CoachHelpReply, Error>?
    private var asked: [(id: String, card: OpenCardPayload, kind: CoachHelpKind)] = []

    var calls: [(id: String, card: OpenCardPayload, kind: CoachHelpKind)] { lock.withLock { asked } }

    func coachHelp(sessionId: String, requestId: String, card: OpenCardPayload,
                   kind: CoachHelpKind) async throws -> CoachHelpReply {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                asked.append((requestId, card, kind))
                waiting = continuation
            }
        }
    }

    @MainActor
    func answer(_ result: Result<CoachHelpReply, Error>) async {
        await until({ self.lock.withLock { self.waiting != nil } }, "a help request")
        let continuation = lock.withLock { () -> CheckedContinuation<CoachHelpReply, Error>? in
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume(with: result)
    }
}

private func helped(_ status: CoachStateEvent.Status, turn: Int, token: String) -> CoachHelpReply {
    let answer = CoachResolution.Answer(correctChoiceId: "a", correctLabel: "3x²", why: "The inside's derivative goes in front.")
    let resolution = CoachResolution(by: .merc, outcome: .explained, answer: answer)
    return CoachHelpReply(text: "The inside changes too.", resolved: status != .open,
                          state: CoachStateEvent(requestId: nil, messageId: "m1", cardId: "c1", turn: turn, status: status,
                                                 token: token, resolution: status == .open ? nil : resolution))
}

@Suite("ChatViewModel: help inside the card (R2 fixes pass 2)")
@MainActor
struct ChatViewModelCardHelpTests {
    private func open(_ helper: StubCoachHelper, store: ChatStore? = nil) async -> (ChatViewModel, CoachStreamClient, UUID) {
        let client = CoachStreamClient()
        let model = makeModel(client, store: store, helper: helper)
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "2x cos(x²)"), on: 0)
        await client.emit(Frames.done(rid), on: 0)
        await client.emit(Frames.card(requestId: rid), on: 0)
        await client.emit(Frames.complete("2x cos(x²)"), on: 0)
        await client.finish(0)
        await until({ model.phase == .idle && model.messages.last?.coach?.status == .open }, "the card")
        return (model, client, model.messages.last!.id)
    }

    @Test("Help comes into the card: no bubble, no chat turn, and the card stays answerable with its new token")
    func staysOpen() async {
        let helper = StubCoachHelper()
        let (model, client, id) = await open(helper)
        let count = model.messages.count
        #expect(model.requestCardHelp(messageId: id, kind: .explainSimply))
        #expect(model.cardHelp[id] == .loading(.explainSimply))
        #expect(!model.requestCardHelp(messageId: id, kind: .explainSimply), "one at a time")
        await helper.answer(.success(helped(.open, turn: 0, token: "tok-h")))
        await until({ model.cardHelp[id] == nil }, "the help")
        #expect(helper.calls[0].card == OpenCardPayload(messageId: "m1", cardId: "c1", turn: 0, token: "tok"))
        #expect(model.messages.count == count && client.callCount == 1)
        let card = model.messages.last?.coach
        #expect(card?.status == .open && card?.help?.text == "The inside changes too." && card?.help?.checked == false)
        #expect(model.answerCard(messageId: id, choiceId: "a"))
        await until({ client.callCount == 2 }, "the reply")
        #expect(client.options[1].coach?.token == "tok-h")
    }

    @Test("Help that gives the answer away closes the card as Merc's, never as the student's")
    func resolves() async {
        let helper = StubCoachHelper()
        let (model, _, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .explainMore)
        await helper.answer(.success(helped(.explained, turn: 1, token: "tok-1")))
        await until({ model.messages.last?.coach?.status == .explained }, "the card is over")
        let card = model.messages.last!.coach!
        #expect(CoachCardFace(card).ending == .byMerc)
        #expect(card.replies == 0 && card.picks == nil, "not an answer of the student's")
        #expect(!model.answerCard(messageId: id, choiceId: "a"))
    }

    @Test("Help that fails says why in the card, and the same help asked again keeps its request id")
    func failure() async {
        let helper = StubCoachHelper()
        let (model, _, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .explainSimply)
        await helper.answer(.failure(CoachHelpError.failed(message: nil)))
        await until({ model.cardHelp[id] == .failed(.explainSimply, message: ChatViewModel.helpFailedCopy) }, "the failure")
        #expect(model.messages.last?.coach?.status == .open)
        model.requestCardHelp(messageId: id, kind: .explainSimply)
        await until({ helper.calls.count == 2 }, "again")
        #expect(helper.calls[0].id == helper.calls[1].id)
        await helper.answer(.failure(APIError.crisisSupport(message: "x")))
        await until({ model.cardHelp[id] == .support }, "support")
        model.dismissCard(messageId: id)
        #expect(model.cardHelp[id] == nil)
    }

    @Test("Answering while help is on its way drops the help")
    func answeredMeanwhile() async {
        let helper = StubCoachHelper()
        let (model, client, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .explainSimply)
        await until({ helper.calls.count == 1 }, "asked")
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        #expect(model.cardHelp[id] == nil)
        await helper.answer(.success(helped(.open, turn: 0, token: "tok-h")))
        await until({ client.callCount == 2 }, "the reply")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.messages.first { $0.id == id }?.coach?.help == nil)
        #expect(client.options[1].coach?.token == "tok")
    }

    @Test("A server without the route: the same help as a chat turn, as before")
    func olderServer() async {
        let helper = StubCoachHelper()
        let (model, client, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .showSteps)
        await helper.answer(.failure(CoachHelpError.unsupported))
        await until({ client.callCount == 2 }, "the turn")
        #expect(client.options[1].directive == .showSteps)
        #expect(model.cardHelp[id] == nil)
    }

    @Test("A tap the server no longer takes says why, and the card reads Closed, not Done")
    func cardOver() async {
        let helper = StubCoachHelper()
        let (model, client, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .explainSimply)
        await helper.answer(.failure(CoachHelpError.cardOver(.closed, message: "That question is finished.")))
        await until({ model.messages.last?.coach?.status == .finished }, "closed")
        let face = CoachCardFace(model.messages.last!.coach!)
        #expect(face.ending == .closed && face.notice == "That question is finished.")
        #expect(client.callCount == 1 && model.cardHelp[id] == nil)
    }

    @Test("A card too old for help: it closes, and the help comes as a chat turn", arguments: [CoachRejectionCode.staleToken, .invalid])
    func cardTooOld(code: CoachRejectionCode) async {
        let helper = StubCoachHelper()
        let (model, client, id) = await open(helper)
        model.requestCardHelp(messageId: id, kind: .explainSimply)
        await helper.answer(.failure(CoachHelpError.cardOver(code, message: "Not open any more.")))
        await until({ client.callCount == 2 }, "the turn")
        #expect(client.options[1].directive == .explainSimply && client.options[1].openCard == nil)
        let face = CoachCardFace(model.messages.first { $0.id == id }!.coach!)
        #expect(face.ending == .closed && face.notice == nil)
    }

    // MARK: The stream ends between answer_done and coach_state

    /// Tap `a`, get Merc's line, then lose the stream.
    private func cutOff(store: ChatStore? = nil) async -> (ChatViewModel, CoachStreamClient, UUID) {
        let (model, client, id) = await open(StubCoachHelper(), store: store)
        #expect(model.answerCard(messageId: id, choiceId: "a"))
        await until({ client.callCount == 2 }, "the tap")
        await client.emit(.delta(text: "Not quite: that is the inside."), on: 1)
        await client.emit(Frames.done(client.options[1].requestId, "m2"), on: 1)
        await until({ model.phase == .idle }, "answer done")
        return (model, client, id)
    }

    private func state(_ model: ChatViewModel, _ id: UUID) -> CoachCardState? { model.messages.first { $0.id == id }?.coach }

    @Test("Dropped before coach_state: the choice is held, Try again sends the same one, and the second question arrives")
    func droppedBeforeState() async {
        let (model, client, id) = await cutOff()
        #expect(state(model, id)?.mayAskAgain == true)
        await client.fail(1, APIError.connectionLost)
        await until({ self.state(model, id)?.heldChoiceId == "a" }, "held")
        #expect(!model.canAnswerCard(id) && !model.answerCard(messageId: id, choiceId: "b"))
        #expect(!model.requestCardHelp(messageId: id, kind: .explainSimply))
        model.draft = "3x"
        #expect(model.composerReplyCandidate == nil, "typed words are a new question now")
        #expect(model.canResendCardReply(id))
        let count = model.messages.count
        #expect(model.resendCardReply(messageId: id))
        await until({ client.callCount == 3 }, "again")
        #expect(client.options[2].coach?.choiceId == "a")
        #expect(client.options[2].coach?.submissionId == client.options[1].coach?.submissionId)
        #expect(client.histories[2].last?.role == "user")
        #expect(model.messages.count == count, "no second bubble for either of them")
        let rid = client.options[2].requestId
        await client.emit(.delta(text: "Not quite: that is the inside."), on: 2)
        await client.emit(Frames.done(rid, "m2"), on: 2)
        await client.emit(.coachState(CoachStateEvent(
            requestId: rid, messageId: "m2", cardId: "c1", turn: 1, status: .open, prompt: "Second?",
            choices: [CoachChoice(id: "a", label: "x"), CoachChoice(id: "b", label: "y")], token: "tok2", step: 2,
            pick: CoachPick(choiceId: "a", result: .incorrect))), on: 2)
        await until({ self.state(model, id)?.card?.prompt == "Second?" }, "the second question")
        await client.finish(2)
        #expect(model.canAnswerCard(id))
    }

    @Test("The second question answered before the first reply's stream closes: its end leaves the new answer alone",
          arguments: [true, false])
    func answeredWhileClosing(completes: Bool) async {
        let (model, client, id) = await cutOff()
        await client.emit(.coachState(CoachStateEvent(
            requestId: client.options[1].requestId, messageId: "m2", cardId: "c1", turn: 1, status: .open,
            prompt: "Second?", choices: [CoachChoice(id: "a", label: "x"), CoachChoice(id: "b", label: "y")],
            token: "tok2", step: 2, pick: CoachPick(choiceId: "a", result: .incorrect))), on: 1)
        await until({ self.state(model, id)?.card?.turn == 1 }, "the second question")
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await until({ client.callCount == 3 }, "the second tap")
        if completes { await client.emit(Frames.complete("Not quite: that is the inside."), on: 1) }
        await client.finish(1)
        await until({ model.cardStreamCount == 0 }, "the first reply over")
        #expect(state(model, id)?.status == .awaitingReply)
        #expect(state(model, id)?.pendingChoiceId == "b")
    }

    @Test("Relaunched in that gap: the choice comes back held")
    func relaunchedBeforeState() async {
        let store = InMemoryChatStore()
        let (_, _, id) = await cutOff(store: store)
        let client = CoachStreamClient()
        let model = makeModel(client, store: store)
        #expect(state(model, id)?.heldChoiceId == "a" && model.canResendCardReply(id))
        let count = model.messages.count
        #expect(model.resendCardReply(messageId: id))
        await until({ client.callCount == 1 }, "again")
        #expect(client.options[0].coach?.choiceId == "a" && model.messages.count == count)
    }

    @Test("The first try is still being finished there: the choice stays held; any other refusal closes the card")
    func refusedAgain() async {
        for (code, held) in [("duplicate_submission", "a" as String?), ("stale_turn", nil)] {
            let (model, client, id) = await cutOff()
            await client.finish(1)
            await until({ model.canResendCardReply(id) }, "held")
            #expect(model.resendCardReply(messageId: id))
            await client.emit(.coachRejected(code: code, message: "No."), on: 2)
            await until({ model.phase == .failed(reason: "No.", isRetryable: false) }, "refused")
            #expect(state(model, id)?.heldChoiceId == held)
            #expect(CoachCardFace(state(model, id)!).ending == (held == nil ? .closed : nil))
            #expect(model.canResendCardReply(id) == (held != nil))
        }
    }

    @Test("A tap the server never got, or turned down, leaves every option open")
    func neverTaken() async {
        for error in [APIError.offline, .rateLimited(retryAfter: nil)] {
            let (model, client, id) = await open(StubCoachHelper())
            #expect(model.answerCard(messageId: id, choiceId: "a"))
            await until({ client.callCount == 2 }, "the tap")
            await client.fail(1, error)
            await until({ if case .failed = model.phase { return true }; return false }, "failed")
            #expect(state(model, id)?.heldChoiceId == nil && model.canAnswerCard(id))
        }
    }

    @Test("A folded card is still named by the turns after the first, and closes when one gives it away",
          arguments: [true, false])
    func foldedCardIsNamed(movedOn: Bool) async {
        let (model, client, id) = await open(StubCoachHelper())
        if movedOn { model.dismissCard(messageId: id) }
        for (index, text) in ["Differentiate cos(x²).", "So what was the answer to your question?"].enumerated() {
            model.draft = text
            model.send()
            await until({ client.callCount == index + 2 }, "turn")
            #expect(client.options[index + 1].openCard?.cardId == "c1")
            let rid = client.options[index + 1].requestId
            await client.emit(.delta(text: "Three x squared."), on: index + 1)
            await client.emit(Frames.done(rid, "m\(index + 2)"), on: index + 1)
            if index == 1 {
                await client.emit(.coachState(helped(.explained, turn: 1, token: "tok-1").state), on: index + 1)
            }
            await client.emit(Frames.complete("Three x squared."), on: index + 1)
            await client.finish(index + 1)
            await until({ model.phase == .idle && model.cardStreamCount == 0 }, "answered")
        }
        #expect(state(model, id).map { CoachCardFace($0).ending } == .byMerc)
    }

    @Test("A chip under the answer names the open card; the relay closing it shows as Merc's")
    func openCardOnAChip() async {
        let (model, client, id) = await open(StubCoachHelper())
        #expect(client.options[0].openCard == nil, "no card yet")
        #expect(model.requestDirectHelp(CoachDirective.explainSimply))
        await until({ client.callCount == 2 }, "the directive")
        #expect(client.options[1].openCard == OpenCardPayload(messageId: "m1", cardId: "c1", turn: 0, token: "tok"))
        #expect(client.options[1].coach == nil)
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "Three x squared goes in front."), on: 1)
        await client.emit(Frames.done(rid, "m2"), on: 1)
        await client.emit(.coachState(helped(.explained, turn: 1, token: "tok-1").state), on: 1)
        await client.emit(Frames.complete("Three x squared goes in front."), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle }, "idle")
        let card = model.messages.first { $0.id == id }?.coach
        #expect(card.map { CoachCardFace($0).ending } == .byMerc)
        #expect(model.messages.last?.content == "Three x squared goes in front.")
    }
}
