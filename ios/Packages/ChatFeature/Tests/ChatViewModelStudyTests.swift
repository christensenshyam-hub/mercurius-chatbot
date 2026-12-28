import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

/// What the chat told the study bank.
@MainActor
final class FakeStudyTopics: StudyTopicSaving {
    var savesTopics: Bool
    var offersInvitation: Bool
    private(set) var encounters: [(CoachSkill, UUID?, UUID)] = []
    private(set) var saved: [CoachSkill] = []
    var refusesSaves = false
    private(set) var forgottenConversations: [UUID] = []
    private(set) var forgottenConversationMessages: [Set<UUID>] = []
    private(set) var forgottenMessages: [UUID] = []
    private(set) var accepted = 0
    private(set) var declined = 0

    init(saves: Bool = false, offers: Bool = false) {
        savesTopics = saves
        offersInvitation = offers
    }

    func acceptSaving() {
        accepted += 1
        savesTopics = true
        offersInvitation = false
    }

    func declineSaving() {
        declined += 1
        offersInvitation = false
    }

    func recordEncounter(skill: CoachSkill, conversationId: UUID?, messageId: UUID) {
        encounters.append((skill, conversationId, messageId))
    }

    func isSaved(skill: CoachSkill, messageId: UUID) -> Bool { saved.contains(skill) }

    func saveForReview(skill: CoachSkill, conversationId: UUID?, messageId: UUID) -> Bool {
        guard !refusesSaves else { return false }
        saved.append(skill)
        return true
    }

    func forgetSources(conversationId: UUID, messageIds: Set<UUID>) {
        forgottenConversations.append(conversationId)
        forgottenConversationMessages.append(messageIds)
    }
    func invalidateDerived(messageId: UUID) { forgottenMessages.append(messageId) }

    func practiceResults(for launch: PracticeLaunch) -> any PracticeResultRecording { TransientPracticeResults() }
}

private let chainRule = CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                                   objective: "Differentiate a composite function.")

@MainActor
private func waitFor(_ condition: @MainActor () -> Bool, _ what: String) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@MainActor
private func studyModel(_ client: CoachStreamClient, study: FakeStudyTopics, store: ChatStore? = nil) -> ChatViewModel {
    let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(), sessionIdProvider: { "session-study" },
                              store: store)
    model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
    model.configureStudy(study)
    return model
}

/// One answer-first question whose card carries a skill (`bankEligible`
/// as given).
@MainActor
private func ask(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, eligible: Bool = true,
                 skill: CoachSkill? = chainRule) async {
    model.draft = "Differentiate sin(x²)."
    model.send()
    await waitFor({ client.callCount == index + 1 }, "request \(index)")
    let rid = client.options[index].requestId
    await client.emit(.delta(text: "2x cos(x²)"), on: index)
    await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m\(index)")), on: index)
    await client.emit(.coach(CoachEvent(
        requestId: rid, messageId: "m\(index)",
        status: .open(CoachCardPayload(cardId: "c\(index)", turn: 0, kind: .singleChoice,
                                       prompt: "If the inside were x³, what factor comes out?",
                                       choices: [CoachChoice(id: "a", label: "3x²"), CoachChoice(id: "b", label: "3x")])),
        skill: skill, bankEligible: eligible, token: "tok\(index)")), on: index)
    await client.emit(.complete(ChatResponse(reply: "2x cos(x²)", mode: "socratic", streak: 1)), on: index)
    await client.finish(index)
    await waitFor({ model.messages.last?.coach?.status == .open }, "card open")
    await waitFor({ model.cardStreamCount == 0 }, "stream done")
}

/// The student taps a choice and the server accepts it (or, with no
/// `status`, the reply fails). The request is number `index`.
@MainActor
private func reply(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, card: UUID,
                   status: CoachStateEvent.Status? = .finished) async {
    #expect(model.answerCard(messageId: card, choiceId: "a"))
    await waitFor({ client.callCount == index + 1 }, "reply request")
    if let status {
        await client.emit(.coachState(CoachStateEvent(requestId: client.options[index].requestId, messageId: "m0",
                                                      cardId: "c0", turn: 1, status: status,
                                                      practiceOffer: chainRule, token: nil)), on: index)
    }
    await client.emit(.complete(ChatResponse(reply: "Exactly.", mode: "socratic", streak: 1)), on: index)
    await client.finish(index)
    await waitFor({ model.phase == .idle && model.cardStreamCount == 0 }, "reply done")
}

/// Spec R2 Pass 3 (spec §6): what the chat hands the study bank, and what it
/// never does.
@Suite("ChatViewModel: study bank hooks")
@MainActor
struct ChatViewModelStudyTests {

    // R2 fixes pass 1 (section 3 item 5): this used to save when the card
    // arrived. A question asked and a card shown are not an answer.
    @Test("Saving on: a card arriving saves nothing; the accepted answer to it saves its skill, once")
    func savesEligibleSkill() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        #expect(study.encounters.isEmpty, "asked and shown, not answered")
        await reply(model, client, index: 1, card: model.messages.last!.id)
        #expect(study.encounters.count == 1)
        #expect(study.encounters.first?.0 == chainRule)
        #expect(study.encounters.first?.1 == model.conversationId)
        #expect(study.encounters.first?.2 == model.messages.first { $0.coach != nil }?.id)
    }

    @Test("A reply the server never accepted, or a card set aside, saves nothing")
    func unansweredCardsSaveNothing() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        await reply(model, client, index: 1, card: model.messages.last!.id, status: nil)
        #expect(study.encounters.isEmpty)

        let client2 = CoachStreamClient()
        let model2 = studyModel(client2, study: study)
        await ask(model2, client2, index: 0)
        model2.dismissCard(messageId: model2.messages.last!.id)
        #expect(study.encounters.isEmpty)
    }

    @Test("Save for review the device refused: the chip stays, says so, and works the next time")
    func refusedSave() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        let id = model.messages.last!.id
        study.refusesSaves = true
        model.saveForReview(messageId: id)
        #expect(model.reviewSaveFailed == [id] && !model.isSavedForReview(id))
        study.refusesSaves = false
        model.saveForReview(messageId: id)
        #expect(model.reviewSaveFailed.isEmpty && study.saved == [chainRule])
    }

    @Test("Saving not chosen, or a card the server didn't mark eligible: nothing is saved")
    func nothingWithoutConsentOrEligibility() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        await reply(model, client, index: 1, card: model.messages.last!.id)
        #expect(study.encounters.isEmpty)

        let client2 = CoachStreamClient()
        let saving = FakeStudyTopics(saves: true)
        let model2 = studyModel(client2, study: saving)
        await ask(model2, client2, index: 0, eligible: false)
        #expect(model2.savableSkill(for: model2.messages.last!.id) == nil)
        await reply(model2, client2, index: 1, card: model2.messages.last!.id)
        #expect(saving.encounters.isEmpty)
    }

    @Test("A card reply is never an attempt: the bank hears of the topic, not of right or wrong")
    func cardReplyIsNotAnAttempt() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        let cardId = model.messages.last!.id
        #expect(model.answerCard(messageId: cardId, choiceId: "a"))
        await waitFor({ client.callCount == 2 }, "reply request")
        await client.emit(.coachState(CoachStateEvent(requestId: client.options[1].requestId, messageId: "m0",
                                                      cardId: "c0", turn: 1, status: .finished,
                                                      practiceOffer: chainRule, token: nil)), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Exactly.", mode: "socratic", streak: 1)), on: 1)
        await client.finish(1)
        await waitFor({ model.messages.first { $0.id == cardId }?.coach?.status == .finished }, "card finished")
        #expect(study.encounters.count == 1, "the topic, from the answer")
        #expect(study.saved.isEmpty)
    }

    @Test("The invitation says what practice sends: Merc's answer too, for a photo (`practiceSourceQuestion`)")
    func invitationCopy() {
        #expect(SaveTopicsInvitationCard.body.contains("your question is sent too (for a photo, Merc's answer to it as well)"))
        #expect(SaveTopicsInvitationCard.body.contains("earlier practice questions"))
    }

    // R2 fixes pass 1: accepting used to save the dismissed card's topic too.
    @Test("The invitation waits until the exchange is over, never under a live card; accepting saves no topic the student left unanswered")
    func invitation() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false, offers: true)
        let model = studyModel(client, study: study)
        #expect(!model.showsStudyInvitation)
        await ask(model, client, index: 0)
        #expect(!model.showsStudyInvitation, "the card is live: nothing covers or competes with it")
        model.dismissCard(messageId: model.messages.last!.id)
        #expect(model.showsStudyInvitation)
        model.acceptStudyInvitation()
        #expect(study.accepted == 1)
        #expect(study.encounters.isEmpty, "dismissed, not answered: its own Save for review is still there")
        #expect(!model.showsStudyInvitation)
    }

    @Test("Merc's own help closes the card: no invitation pushes it away, and no topic is saved")
    func explainedByMerc() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true, offers: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        let id = model.messages.last!.id
        #expect(model.requestDirectHelp(CoachDirective.showSteps))
        await waitFor({ client.callCount == 2 }, "the help")
        let answer = CoachResolution.Answer(correctChoiceId: "a", correctLabel: "3x²", why: "The inside's derivative.")
        await client.emit(.delta(text: "Steps."), on: 1)
        await client.emit(.coachState(CoachStateEvent(
            requestId: client.options[1].requestId, messageId: "m0", cardId: "c0", turn: 1, status: .explained, token: nil,
            resolution: CoachResolution(by: .merc, outcome: .explained, answer: answer))), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Steps.", mode: "socratic", streak: 1)), on: 1)
        await client.finish(1)
        await waitFor({ model.phase == .idle }, "idle")
        #expect(model.messages.first { $0.id == id }?.coach?.status == .explained)
        #expect(!model.showsStudyInvitation && study.encounters.isEmpty)
    }

    @Test("Accepting the invitation saves the card the student answered, and only that one")
    func invitationSavesAnswered() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false, offers: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        let answered = model.messages.last!.id
        await reply(model, client, index: 1, card: answered)
        await ask(model, client, index: 2)
        model.dismissCard(messageId: model.messages.last!.id)
        #expect(model.showsStudyInvitation && study.encounters.isEmpty)
        model.acceptStudyInvitation()
        #expect(study.encounters.map(\.2) == [answered])
    }

    @Test("A thread restored from History never brings the invitation, and accepting saves none of its old exchanges")
    func invitationSkipsRestoredThread() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let first = studyModel(client, study: FakeStudyTopics(saves: false, offers: false), store: store)
        await ask(first, client, index: 0)
        first.dismissCard(messageId: first.messages.last!.id)
        // A later run reopens the same thread.
        let study = FakeStudyTopics(saves: false, offers: true)
        let reopened = studyModel(CoachStreamClient(), study: study, store: store)
        #expect(reopened.messages.contains { $0.coach?.skill != nil }, "the old exchange is there")
        #expect(!reopened.showsStudyInvitation, "an old chat is not what the invitation is about")
        reopened.acceptStudyInvitation()
        #expect(study.encounters.isEmpty, "historical chats are never imported (spec §6)")
    }

    @Test("Not now: nothing saved, never shown again")
    func notNow() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false, offers: true)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        model.dismissCard(messageId: model.messages.last!.id)
        model.declineStudyInvitation()
        #expect(study.declined == 1)
        #expect(study.encounters.isEmpty)
        #expect(!model.showsStudyInvitation)
    }

    @Test("Save for review (the individual Save) saves the card's skill without the automatic choice")
    func individualSave() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: false)
        let model = studyModel(client, study: study)
        await ask(model, client, index: 0)
        let id = model.messages.last!.id
        #expect(!model.isSavedForReview(id))
        model.saveForReview(messageId: id)
        #expect(study.saved == [chainRule])
        #expect(model.isSavedForReview(id))
    }

    @Test("Deleting a chat forgets its sources; Merc was wrong forgets that answer's")
    func deletion() async {
        let client = CoachStreamClient()
        let study = FakeStudyTopics(saves: true)
        let store = InMemoryChatStore()
        let model = studyModel(client, study: study, store: store)
        await ask(model, client, index: 0)
        let answer = model.messages.last!.id
        #expect(model.answerCard(messageId: answer, text: "I think your factor is wrong"))
        await waitFor({ client.callCount == 2 }, "reply request")
        await client.emit(.coachState(CoachStateEvent(requestId: client.options[1].requestId, messageId: "m0",
                                                      cardId: "c0", turn: 1, status: .finished, invalidated: true,
                                                      token: nil)), on: 1)
        await client.finish(1)
        await waitFor({ study.forgottenMessages == [answer] }, "source forgotten")
        #expect(model.savableSkill(for: answer) == nil)
        let conversation = model.conversationId!
        let threadIds = Set(model.messages.map(\.id))
        model.deleteConversation(id: conversation)
        #expect(study.forgottenConversations == [conversation])
        #expect(study.forgottenConversationMessages.first?.isSuperset(of: threadIds) == true,
                "the thread's message ids go too (links a practice sheet saved)")
    }

    @Test("Practice this carries the answer's local id (cached items are linked to it)")
    func practiceLaunchCarriesSource() async {
        let client = CoachStreamClient()
        let model = studyModel(client, study: FakeStudyTopics())
        await ask(model, client, index: 0)
        let id = model.messages.last!.id
        #expect(model.practiceLaunch(for: id)?.sourceMessageId == id)
        #expect(model.practiceLaunch(for: id)?.sourceConversationId == model.conversationId,
                "the chat's id too, so deleting it removes the link")
    }
}
