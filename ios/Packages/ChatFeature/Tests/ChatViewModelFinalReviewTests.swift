import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Spec R2 final whole-branch review (PROGRESS.md "Final review (whole
// branch)"): regression tests for the chat's coaching findings. Each failed
// before its fix. Synthetic data only.

@MainActor
private func waitFor(_ condition: @MainActor () -> Bool, _ what: String = "condition") async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@MainActor
private func coachModel(_ client: CoachStreamClient, store: ChatStore? = nil, retrier: CoachRetrying? = nil,
                        study: StudyTopicSaving? = nil) -> ChatViewModel {
    let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                              sessionIdProvider: { "session-final" }, store: store)
    model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst }, retrier: retrier)
    model.configureStudy(study)
    return model
}

private let skill = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                               objective: "Find which reactant runs out first.")

private func cardFrame(_ id: String, requestId: String?, messageId: String, token: String = "tok") -> ChatStreamEvent {
    .coach(CoachEvent(requestId: requestId, messageId: messageId,
                      status: .open(CoachCardPayload(cardId: id, turn: 0, kind: .singleChoice,
                                                     prompt: "Which reactant runs out first?",
                                                     choices: [CoachChoice(id: "a", label: "Hydrogen"),
                                                               CoachChoice(id: "b", label: "Oxygen")])),
                      skill: skill, bankEligible: true, token: token))
}

private func doneFrame(_ requestId: String?, _ messageId: String) -> ChatStreamEvent {
    .answerDone(AnswerDoneEvent(requestId: requestId, messageId: messageId))
}

@Suite("Spec R2 final review: coaching in the chat")
@MainActor
struct ChatViewModelFinalReviewTests {

    /// Ask a question on stream `index`; its answer and card arrive and the stream ends.
    private func ask(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, card: String,
                     message: String) async {
        model.draft = "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
        model.send()
        await waitFor({ client.callCount == index + 1 }, "request \(index)")
        let rid = client.options[index].requestId
        await client.emit(.delta(text: "**4 mol H₂O**"), on: index)
        await client.emit(doneFrame(rid, message), on: index)
        await client.emit(cardFrame(card, requestId: rid, messageId: message, token: "tok-\(card)"), on: index)
        await client.emit(.complete(ChatResponse(reply: "**4 mol H₂O**", mode: "socratic", streak: 1)), on: index)
        await client.finish(index)
        await waitFor({ model.cardStreamCount == 0 && model.phase == .idle }, "stream \(index) done")
    }

    @Test("composer F1: a card still open after Merc's follow-up is the active one after a reopen")
    func openCardAfterFollowUpSurvivesReopen() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = coachModel(client, store: store)
        await ask(model, client, index: 0, card: "c1", message: "m1")
        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await waitFor({ client.callCount == 2 }, "reply")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "Not quite. Which one is used up first?"), on: 1)
        await client.emit(doneFrame(rid, "m2"), on: 1)
        await client.emit(.coachState(CoachStateEvent(requestId: rid, messageId: "m2", cardId: "c1", turn: 1,
                                                      status: .open, token: "tok-c1-1")), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Not quite. Which one is used up first?", mode: "socratic",
                                                 streak: 1)), on: 1)
        await client.finish(1)
        await waitFor({ model.cardStreamCount == 0 && model.phase == .idle }, "reply done")
        #expect(model.messages.last?.coach == nil, "the follow-up is the last assistant message")

        let reopened = coachModel(CoachStreamClient(), store: store)
        #expect(reopened.messages.first { $0.id == cardMessage }?.coach?.status == .open)
        #expect(reopened.activeCoachMessageId == cardMessage)
        #expect(reopened.canAnswerCard(cardMessage))
    }

    @Test("composer F1: of two open cards on load, the newest is active and the older one is set aside")
    func twoOpenCardsOnLoad() async {
        let store = InMemoryChatStore()
        let convo = store.createConversation(mode: .socratic)
        func open(_ id: String) -> Data? {
            var card = CoachCardState.pending
            card = card.receiving(CoachEvent(requestId: nil, messageId: "m-\(id)",
                                             status: .open(CoachCardPayload(cardId: id, turn: 0, kind: .singleChoice,
                                                                            prompt: "Which one?",
                                                                            choices: [CoachChoice(id: "a", label: "A"),
                                                                                      CoachChoice(id: "b", label: "B")])),
                                             token: "tok-\(id)"), isCurrent: true)!
            return MessageMeta(serverMessageId: "m-\(id)", coach: card).encoded()
        }
        let older = UUID(), newer = UUID()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Q1", createdAt: t), to: convo)
        store.append(StoredMessage(id: older, role: "assistant", content: "A1", createdAt: t.addingTimeInterval(1),
                                   meta: open("c1")), to: convo)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Q2", createdAt: t.addingTimeInterval(2)), to: convo)
        store.append(StoredMessage(id: newer, role: "assistant", content: "A2", createdAt: t.addingTimeInterval(3),
                                   meta: open("c2")), to: convo)
        let model = coachModel(CoachStreamClient(), store: store)
        #expect(model.activeCoachMessageId == newer)
        #expect(model.messages.first { $0.id == older }?.coach?.isSetAside == true)
        model.reactivateCard(messageId: older)
        #expect(model.activeCoachMessageId == older)
        #expect(model.canAnswerCard(older))
    }

    @Test("composer F3: a card set aside while its reply was answered still takes the next turn's token")
    func releasedCardTakesCoachState() async {
        let client = CoachStreamClient()
        let model = coachModel(client)
        await ask(model, client, index: 0, card: "c1", message: "m1")
        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await waitFor({ client.callCount == 2 }, "reply")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "Not quite. What runs out?"), on: 1)
        await client.emit(doneFrame(rid, "m2"), on: 1)
        await waitFor({ model.phase == .idle }, "reply answer done")
        // A new question before the reply's coach_state lands.
        model.draft = "What is a mole?"
        model.send()
        await waitFor({ client.callCount == 3 }, "new question")
        #expect(model.messages.first { $0.id == cardMessage }?.coach?.status == .released)
        await client.emit(.coachState(CoachStateEvent(requestId: rid, messageId: "m2", cardId: "c1", turn: 1,
                                                      status: .open, token: "tok-c1-1")), on: 1)
        await client.finish(1)
        await waitFor({ model.messages.first { $0.id == cardMessage }?.coach?.token == "tok-c1-1" }, "token advanced")
        let card = model.messages.first { $0.id == cardMessage }?.coach
        #expect(card?.status == .released)
        #expect(card?.card?.turn == 1)
        // Finish the new question, then come back to the card: it answers turn 1.
        let rid3 = client.options[2].requestId
        await client.emit(.delta(text: "A mole is 6.022×10²³ particles."), on: 2)
        await client.emit(.complete(ChatResponse(reply: "A mole is 6.022×10²³ particles.", mode: "socratic", streak: 1)),
                          on: 2)
        await client.finish(2)
        _ = rid3
        await waitFor({ model.phase == .idle && model.cardStreamCount == 0 }, "idle")
        model.reactivateCard(messageId: cardMessage)
        // Turn 1 kept the question and is answered in words (no new prompt).
        #expect(model.answerCard(messageId: cardMessage, text: "hydrogen"))
        await waitFor({ client.callCount == 4 }, "reply to turn 1")
        guard client.callCount == 4 else { return }
        #expect(client.options[3].coach?.turn == 1)
        #expect(client.options[3].coach?.token == "tok-c1-1")
    }

    @Test("composer F4: a card reply whose stream drops after answer_done is open again, same submission")
    func replyDropAfterAnswerDone() async {
        let client = CoachStreamClient()
        let model = coachModel(client)
        await ask(model, client, index: 0, card: "c1", message: "m1")
        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await waitFor({ client.callCount == 2 }, "reply")
        let first = client.options[1].coach?.submissionId
        await client.emit(.delta(text: "Not quite. What runs out?"), on: 1)
        await client.emit(doneFrame(client.options[1].requestId, "m2"), on: 1)
        await client.fail(1, APIError.connectionLost)
        await waitFor({ model.cardStreamCount == 0 }, "stream ended")
        let card = model.messages.first { $0.id == cardMessage }?.coach
        #expect(card?.status == .open, "never shown Done")
        #expect(model.messages.last?.content == "Not quite. What runs out?")
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await waitFor({ client.callCount == 3 }, "resend")
        #expect(client.options[2].coach?.submissionId == first)
    }

    @Test("composer F5: Retry question takes focus from a reactivated card without leaving it dead")
    func retryReleasesActiveCard() async {
        let client = CoachStreamClient()
        let retrier = StubCoachRetrier()
        let model = coachModel(client, retrier: retrier)
        await ask(model, client, index: 0, card: "c1", message: "m1")
        let z = model.messages.last!.id
        // A second question whose card comes back unavailable, with a retry token.
        model.draft = "What is a mole?"
        model.send()
        await waitFor({ client.callCount == 2 }, "second")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "A mole is a count."), on: 1)
        await client.emit(doneFrame(rid, "m2"), on: 1)
        await client.emit(.coach(CoachEvent(requestId: rid, messageId: "m2", status: .unavailable(reason: "missing"),
                                            retryToken: "retry-1")), on: 1)
        await client.finish(1)
        let second = model.messages.last!.id
        await waitFor({ model.messages.last?.coach?.status == .unavailable && model.cardStreamCount == 0 }, "unavailable")
        model.reactivateCard(messageId: z)
        #expect(model.activeCoachMessageId == z)
        retrier.result = CoachEvent(requestId: nil, messageId: "m2",
                                    status: .open(CoachCardPayload(cardId: "c2", turn: 0, kind: .singleChoice,
                                                                   prompt: "How many particles?",
                                                                   choices: [CoachChoice(id: "a", label: "6.022×10²³"),
                                                                             CoachChoice(id: "b", label: "100")])),
                                    token: "tok-c2")
        #expect(model.canRetryCardQuestion(second))
        await model.retryCardQuestion(messageId: second)
        #expect(model.activeCoachMessageId == second)
        #expect(model.messages.first { $0.id == z }?.coach?.isSetAside == true, "the older card folds, one tap from live")
    }

    @Test("composer F7: a card reactivated while another question's card loads keeps focus")
    func reactivationKeepsFocus() async {
        let client = CoachStreamClient()
        let model = coachModel(client)
        await ask(model, client, index: 0, card: "c1", message: "m1")
        let z = model.messages.last!.id
        model.draft = "What is a mole?"
        model.send()
        await waitFor({ client.callCount == 2 }, "second")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "A mole is a count."), on: 1)
        await client.emit(doneFrame(rid, "m2"), on: 1)
        await waitFor({ model.phase == .idle }, "second answer done")
        let b = model.messages.last!.id
        model.reactivateCard(messageId: z)
        #expect(model.activeCoachMessageId == z)
        await client.emit(cardFrame("c2", requestId: rid, messageId: "m2"), on: 1)
        await waitFor({ model.messages.first { $0.id == b }?.coach?.card != nil }, "B's card")
        #expect(model.messages.first { $0.id == b }?.coach?.status == .inactive)
        #expect(model.activeCoachMessageId == z)
        #expect(model.messages.first { $0.id == z }?.coach?.status == .open)
    }

    @Test("data-safety F2: a card that arrives after New chat is saved in its own thread; unanswered, it saves no study topic")
    func lateCardAfterNewChat() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true)
        let model = coachModel(client, store: store, study: study)
        model.draft = "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
        model.send()
        await waitFor({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**4 mol H₂O**"), on: 0)
        await client.emit(doneFrame(rid, "m1"), on: 0)
        await waitFor({ model.phase == .idle }, "answer done")
        let chemistryThread = model.conversationId!
        let answerId = model.messages.last!.id
        model.startNewConversation()
        #expect(model.conversationId != chemistryThread)
        await client.emit(cardFrame("c1", requestId: rid, messageId: "m1"), on: 0)
        await client.finish(0)
        await waitFor({ model.cardStreamCount == 0 }, "card stream done")

        let saved = store.loadMessages(conversationId: chemistryThread).first { $0.id == answerId }
        let card = MessageMeta.decode(saved?.meta)?.coach
        #expect(card?.card?.cardId == "c1")
        #expect(card?.status == .inactive)
        // R2 fixes pass 1: this expected an encounter for the arrival alone.
        #expect(study.encounters.isEmpty)
        // Reopened from History, the card is there (folded, one tap from live).
        #expect(await model.openConversation(id: chemistryThread))
        #expect(model.messages.first { $0.id == answerId }?.coach?.isSetAside == true)
    }

    @Test("spec-conformance F2: Practice this on a photographed question sends Merc's answer as the source")
    func photoPracticeSource() async {
        let store = InMemoryChatStore()
        let convo = store.createConversation(mode: .socratic)
        var card = CoachCardState.pending
        card = card.receiving(CoachEvent(requestId: nil, messageId: "m1",
                                         status: .open(CoachCardPayload(cardId: "c1", turn: 0, kind: .singleChoice,
                                                                        prompt: "Which runs out?",
                                                                        choices: [CoachChoice(id: "a", label: "H₂"),
                                                                                  CoachChoice(id: "b", label: "O₂")])),
                                         skill: skill, token: "tok"), isCurrent: true)!
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let answerId = UUID()
        store.append(StoredMessage(id: UUID(), role: "user", content: ChatViewModel.photoOnlyContent, createdAt: t),
                     to: convo)
        store.append(StoredMessage(id: answerId, role: "assistant",
                                   content: "**4 mol H₂O**\n\nWith 5 mol H₂ and 2 mol O₂, oxygen runs out first.",
                                   createdAt: t.addingTimeInterval(1),
                                   meta: MessageMeta(serverMessageId: "m1", coach: card).encoded()), to: convo)
        let model = coachModel(CoachStreamClient(), store: store)
        let launch = model.practiceLaunch(for: answerId)
        #expect(launch != nil)
        #expect(launch?.sourceQuestion?.contains("5 mol H₂ and 2 mol O₂") == true)
        #expect(launch?.sourceQuestion?.contains(ChatViewModel.photoOnlyContent) == false)
    }
}

@Suite("Spec R2 final review: card state and presentation")
struct CoachCardFinalReviewTests {
    private func openCard() -> CoachCardState {
        CoachCardState.pending.receiving(CoachEvent(requestId: nil, messageId: "m1",
                                                    status: .open(CoachCardPayload(cardId: "c1", turn: 0,
                                                                                   kind: .singleChoice,
                                                                                   prompt: "Which runs out?",
                                                                                   choices: [CoachChoice(id: "a", label: "H₂"),
                                                                                             CoachChoice(id: "b", label: "O₂")])),
                                                    token: "tok"), isCurrent: true)!
    }

    @Test("composer F3: apply() moves a released card's turn and token; it stays set aside")
    func applyOnReleased() {
        var card = openCard()
        _ = card.beginReply(serverMessageId: "m1", choiceId: "b", text: nil, submissionId: "s1")
        card.release()
        card.apply(CoachStateEvent(requestId: nil, messageId: "m2", cardId: "c1", turn: 1, status: .open, token: "tok-1"))
        #expect(card.status == .released)
        #expect(card.token == "tok-1")
        #expect(card.card?.turn == 1)
        #expect(card.isSetAside)
    }

    @Test("data-safety F1: coaching off draws every saved card read-only")
    func readOnlyPresentation() {
        let open = openCard()
        #expect(MercAsksPresentation.make(card: open, isActive: true, canInteract: true, canRetry: false,
                                          readOnly: true).style == .readOnly)
        var released = open
        released.release()
        #expect(MercAsksPresentation.make(card: released, isActive: false, canInteract: true, canRetry: false,
                                          readOnly: true).style == .readOnly)
        var finished = open
        finished.apply(CoachStateEvent(requestId: nil, messageId: "m2", cardId: "c1", turn: 1, status: .finished))
        #expect(MercAsksPresentation.make(card: finished, isActive: false, canInteract: true, canRetry: false,
                                          readOnly: true).style == .closed)
        #expect(MercAsksPresentation.make(card: .pending, isActive: true, canInteract: true, canRetry: false,
                                          readOnly: true).style == .hidden)
        #expect(CoachCardActions.readOnlyActions.readOnly)
        #expect(CoachCardActions.readOnlyActions.practiceThis == nil)
        #expect(CoachCardActions.readOnlyActions.saveForReview == nil)
    }
}

// Simulator smoke check of d3085e1: a refused card reply came back after a
// relaunch with a plain Retry, which sent the choice text as a new question.
@Suite("Spec R2 final review: a refused card reply is never replayed as a question")
@MainActor
struct RefusedCardReplyRelaunchTests {

    private func askAndAnswer(_ model: ChatViewModel, _ client: CoachStreamClient) async -> UUID {
        model.draft = "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
        model.send()
        await waitFor({ client.callCount == 1 }, "question")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**4 mol H₂O**"), on: 0)
        await client.emit(doneFrame(rid, "m1"), on: 0)
        await client.emit(cardFrame("c1", requestId: rid, messageId: "m1", token: "tok-c1"), on: 0)
        await client.emit(.complete(ChatResponse(reply: "**4 mol H₂O**", mode: "socratic", streak: 1)), on: 0)
        await client.finish(0)
        await waitFor({ model.cardStreamCount == 0 && model.phase == .idle }, "answer done")
        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: "b"))
        await waitFor({ client.callCount == 2 }, "card reply")
        return cardMessage
    }

    @Test("refused, then relaunched: no Retry, and retry() sends nothing")
    func refusedReplyAfterRelaunch() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = coachModel(client, store: store)
        _ = await askAndAnswer(model, client)
        await client.emit(.coachRejected(code: "coach_stale", message: "That question isn't open any more."), on: 1)
        await client.finish(1)
        await waitFor({ if case .failed(_, false) = model.phase { return true }; return false }, "refused")

        let relaunchClient = CoachStreamClient()
        let reopened = coachModel(relaunchClient, store: store)
        #expect(reopened.messages.last?.isCoachReply == true, "the thread ends on the refused card reply")
        #expect(reopened.phase == .idle, "no Retry for a reply the server refused")
        reopened.retry()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(relaunchClient.callCount == 0, "nothing is resent as a new question")
    }

    @Test("killed while the card reply was in flight: Retry is offered and resends it as a card reply (control)")
    func interruptedReplyStillRetries() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let model = coachModel(client, store: store)
        _ = await askAndAnswer(model, client)
        // The app dies here: no reply, no refusal.

        let relaunchClient = CoachStreamClient()
        let reopened = coachModel(relaunchClient, store: store)
        #expect(reopened.phase == .failed(reason: "Merc's reply was interrupted.", isRetryable: true))
        reopened.retry()
        await waitFor({ relaunchClient.callCount == 1 }, "resend")
        #expect(relaunchClient.options[0].coach?.cardId == "c1", "it goes out as the same card reply")
    }
}
