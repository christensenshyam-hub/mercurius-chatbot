import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Spec R2 Pass 2 (§3 row 2, §5.4, §9 "Adaptive Socratic follow-up"): a
// correct answer, a misconception and "I don't know" lead to different next
// steps on the SAME card; the exchange ends with a takeaway or a practice
// action, never a second card; and one exchange is enough to start practice.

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
private final class CoachGate {
    var on = true
}

private let chemistry = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                   objective: "Find product yield from the starting amounts of two reactants.")

@MainActor
private func makeAdaptiveModel(_ client: CoachStreamClient, coach: Bool = true,
                               achievements: AchievementStore? = nil) -> ChatViewModel {
    let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                              sessionIdProvider: { "session-adaptive" }, achievementStore: achievements)
    model.configureCoach(isEnabled: { coach }, tutoringDefault: { .answerFirst })
    return model
}

@Suite("Merc asks: adaptive follow-up and practice offer (Pass 2)")
@MainActor
struct CoachAdaptiveTests {

    /// Ask the chemistry question and let its answer and card arrive.
    private func ask(_ model: ChatViewModel, _ client: CoachStreamClient, skill: CoachSkill? = chemistry) async -> UUID {
        model.draft = "2 mol H2 and 2 mol O2: how much water?"
        model.send()
        await waitFor({ client.callCount == 1 }, "question request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**2 mol H₂O.** Hydrogen runs out first."), on: 0)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m1")), on: 0)
        await client.emit(.coach(CoachEvent(
            requestId: rid, messageId: "m1",
            status: .open(CoachCardPayload(cardId: "c1", turn: 0, kind: .singleChoice,
                                           prompt: "Add 3 mol more hydrogen, oxygen fixed: the water yield…",
                                           choices: [CoachChoice(id: "a", label: "Increases"),
                                                     CoachChoice(id: "b", label: "Stays the same"),
                                                     CoachChoice(id: "c", label: "Decreases")])),
            skill: skill, bankEligible: skill != nil, token: "tok0")), on: 0)
        await client.emit(.complete(ChatResponse(reply: "**2 mol H₂O.** Hydrogen runs out first.",
                                                 mode: "socratic", streak: 3)), on: 0)
        await client.finish(0)
        await waitFor({ model.messages.last?.coach?.status == .open }, "card open")
        await waitFor({ model.cardStreamCount == 0 && model.phase == .idle }, "stream done")
        return model.messages.last!.id
    }

    /// Reply on stream `index` and let the server move the card.
    private func followUp(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, text: String,
                          state: CoachStateEvent.Status, turn: Int, prompt: String? = nil,
                          choices: [CoachChoice]? = nil, offer: CoachSkill? = nil, token: String? = nil,
                          strayCard: Bool = true) async {
        await waitFor({ client.callCount == index + 1 }, "reply request \(index)")
        let rid = client.options[index].requestId
        let mid = "m\(index + 1)"
        await client.emit(.delta(text: text), on: index)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: mid)), on: index)
        await client.emit(.coachState(CoachStateEvent(
            requestId: rid, messageId: "m1", cardId: "c1", turn: turn, status: state, prompt: prompt,
            choices: choices, practiceOffer: offer, token: token)), on: index)
        if strayCard {
            // A model slip the client must ignore: never a second card.
            await client.emit(.coach(CoachEvent(
                requestId: rid, messageId: mid,
                status: .open(CoachCardPayload(cardId: "c-stray", turn: 0, kind: .singleChoice, prompt: "Another?",
                                               choices: [CoachChoice(id: "a", label: "x"),
                                                         CoachChoice(id: "b", label: "y")])),
                skill: chemistry, token: "stray")), on: index)
        }
        await client.emit(.complete(ChatResponse(reply: text, mode: "socratic", streak: 3)), on: index)
        await client.finish(index)
        await waitFor({ model.phase == .idle && model.cardStreamCount == 0 }, "reply \(index) done")
    }

    private func card(_ model: ChatViewModel, _ id: UUID) -> CoachCardState? {
        model.messages.first { $0.id == id }?.coach
    }

    @Test("Correct with reasoning: one synthesis, the card closes, 'Try one on your own' is offered")
    func correctFinishesWithPracticeOffer() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await followUp(model, client, index: 1, text: "Right: oxygen was already the leftover reactant.",
                       state: .finished, turn: 1, offer: chemistry)
        let closed = card(model, id)
        #expect(closed?.status == .finished)
        #expect(closed?.practiceOffer == chemistry)
        #expect(model.activeCoachMessageId == nil)
        // No second card anywhere in the thread.
        #expect(model.messages.filter { $0.coach != nil }.count == 1)
        let launch = model.practiceLaunch(for: id)
        #expect(launch?.source == .tryOnYourOwn)
        #expect(launch?.skill == chemistry)
        #expect(launch?.sourceQuestion == "2 mol H2 and 2 mol O2: how much water?")
    }

    @Test("A misconception: the same card asks a smaller question with fewer choices, at turn 1")
    func misconceptionContinuesOnTheSameCard() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, choiceId: "a"))
        let smaller = [CoachChoice(id: "a", label: "Hydrogen"), CoachChoice(id: "b", label: "Oxygen")]
        await followUp(model, client, index: 1, text: "More hydrogen would help only if hydrogen ran out first.",
                       state: .open, turn: 1, prompt: "Which reactant runs out first now?", choices: smaller,
                       token: "tok1")
        let next = card(model, id)
        #expect(next?.status == .open)
        #expect(next?.card?.cardId == "c1")
        #expect(next?.card?.turn == 1)
        #expect(next?.card?.prompt == "Which reactant runs out first now?")
        #expect(next?.card?.choices == smaller)
        #expect(next?.practiceOffer == nil)
        #expect(model.activeCoachMessageId == id)
        #expect(model.messages.filter { $0.coach != nil }.count == 1)
        // The next reply carries the new turn and token.
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await waitFor({ client.callCount == 3 }, "second reply")
        #expect(client.options[2].coach?.turn == 1)
        #expect(client.options[2].coach?.token == "tok1")
        #expect(client.options[2].coach?.cardId == "c1")
    }

    @Test("'I don't know': unsure goes as its own choice and gets a clue, not a grade")
    func unsureGetsAClue() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, choiceId: CoachChoice.unsureId))
        await waitFor({ client.callCount == 2 }, "reply")
        #expect(client.options[1].coach?.choiceId == "unsure")
        await followUp(model, client, index: 1, text: "Clue: compare 2 mol H₂ with the 4 mol it would need.",
                       state: .open, turn: 1, prompt: "Is there enough hydrogen for all the oxygen?",
                       choices: [CoachChoice(id: "a", label: "Yes"), CoachChoice(id: "b", label: "No")],
                       token: "tok1")
        #expect(card(model, id)?.status == .open)
        #expect(card(model, id)?.card?.choices.count == 2)
    }

    @Test("Three replies differ: correct closes, a miss continues, a second miss is explained")
    func outcomesAreDistinct() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, choiceId: "c"))
        await followUp(model, client, index: 1, text: "Decreases would mean adding a reactant removes product.",
                       state: .open, turn: 1, prompt: "Which reactant limits the yield?",
                       choices: [CoachChoice(id: "a", label: "Hydrogen"), CoachChoice(id: "b", label: "Oxygen")],
                       token: "tok1")
        #expect(card(model, id)?.status == .open)
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await followUp(model, client, index: 2, text: "Worked: 2 mol H₂ needs 1 mol O₂…", state: .explained,
                       turn: 2, offer: chemistry)
        let explained = card(model, id)
        #expect(explained?.status == .explained)
        #expect(explained?.isClosed == true)
        #expect(explained?.replies == 2)
        // A closed card takes no more replies.
        #expect(!model.answerCard(messageId: id, choiceId: "a"))
        #expect(model.practiceLaunch(for: id)?.source == .tryOnYourOwn)
    }

    @Test("A closed exchange without an offer offers no practice; a malformed close stays quiet")
    func noOfferNoPractice() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await followUp(model, client, index: 1, text: "Yes.", state: .finished, turn: 1)
        #expect(card(model, id)?.status == .finished)
        #expect(model.practiceLaunch(for: id) == nil)
    }

    @Test("'Practice this' on a live card: one exchange is enough, nothing is sent, the card is untouched")
    func practiceThisFromALiveCard() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        let before = card(model, id)
        let launch = model.practiceLaunch(for: id)
        #expect(launch?.source == .practiceThis)
        #expect(launch?.skill == chemistry)
        #expect(launch?.sourceQuestion == "2 mol H2 and 2 mol O2: how much water?")
        #expect(client.callCount == 1)
        #expect(card(model, id) == before)
        #expect(model.activeCoachMessageId == id)
    }

    @Test("No practice without a skill, with coaching off, or from a folded card")
    func practiceNeedsASkill() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client, skill: nil)
        #expect(model.practiceLaunch(for: id) == nil)

        let other = CoachStreamClient()
        let folded = makeAdaptiveModel(other)
        let cardId = await ask(folded, other)
        folded.dismissCard(messageId: cardId)
        #expect(folded.practiceLaunch(for: cardId) == nil)

        let gate = CoachGate()
        let gatedClient = CoachStreamClient()
        let gated = ChatViewModel(chatClient: gatedClient, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "s" })
        gated.configureCoach(isEnabled: { gate.on }, tutoringDefault: { .answerFirst })
        let gatedId = await ask(gated, gatedClient)
        #expect(gated.practiceLaunch(for: gatedId) != nil)
        gate.on = false
        #expect(gated.practiceLaunch(for: gatedId) == nil)
    }

    @Test("A card reply earns no achievement, even when it closes the exchange")
    func closingReplyEarnsNothing() async {
        let client = CoachStreamClient()
        let defaults = UserDefaults(suiteName: "adaptive-ach-\(UUID().uuidString)")!
        let achievements = AchievementStore(defaults: defaults)
        let model = makeAdaptiveModel(client, achievements: achievements)
        let id = await ask(model, client)
        achievements.reset()
        #expect(model.answerCard(messageId: id, choiceId: "b"))
        await followUp(model, client, index: 1, text: "Right.", state: .finished, turn: 1, offer: chemistry)
        #expect(achievements.earnedCount == 0)
    }

    @Test("Once replied to, the card is drawn under Merc's newest finished follow-up")
    func placementFollowsTheExchange() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(CoachCardPlacement.hosts(in: model.messages) == [id: id])

        #expect(model.answerCard(messageId: id, choiceId: "a"))
        await waitFor({ client.callCount == 2 }, "reply")
        // While the follow-up is on its way, the card stays where it was.
        #expect(CoachCardPlacement.hosts(in: model.messages) == [id: id])
        await followUp(model, client, index: 1, text: "Only if hydrogen ran out first.", state: .open, turn: 1,
                       prompt: "Which runs out first?",
                       choices: [CoachChoice(id: "a", label: "Hydrogen"), CoachChoice(id: "b", label: "Oxygen")],
                       token: "tok1")
        let followUpId = model.messages.last!.id
        #expect(model.messages.last?.role == .assistant)
        #expect(CoachCardPlacement.hosts(in: model.messages) == [followUpId: id])
        // The Explain more footer stays away while the moved card is live.
        #expect(!MessageListView.offersExplainMore(phase: .idle, messages: model.messages))
    }

    @Test("Placement is pure: a failed or empty follow-up never takes the card")
    func placementSkipsUnfinishedFollowUps() {
        let skillCard = CoachCardState(status: .open,
                                       card: CoachCardPayload(cardId: "c9", turn: 1, kind: .shortText,
                                                              prompt: "Why?", choices: []),
                                       token: "t", skill: chemistry)
        let answer = ChatMessage(role: .assistant, content: "Answer", coach: skillCard)
        let reply = ChatMessage(role: .user, content: "because", coachReply: CoachReplyRef(cardId: "c9", turn: 0,
                                                                                          choiceId: nil))
        let failed = ChatMessage(role: .assistant, content: "", status: .failed(reason: "x"))
        #expect(CoachCardPlacement.hosts(in: [answer, reply, failed]) == [answer.id: answer.id])
        let done = ChatMessage(role: .assistant, content: "Good thinking.")
        #expect(CoachCardPlacement.hosts(in: [answer, reply, done]) == [done.id: answer.id])
        // A reply to an unknown card moves nothing.
        let stray = ChatMessage(role: .user, content: "x", coachReply: CoachReplyRef(cardId: "zz", turn: 0,
                                                                                    choiceId: nil))
        #expect(CoachCardPlacement.hosts(in: [answer, stray, done]) == [answer.id: answer.id])
    }

    @Test("Review fix: a pending or unavailable card (no card payload yet) is still drawn under its answer")
    func placementHostsPendingAndUnavailable() {
        let pending = ChatMessage(role: .assistant, content: "4 mol H2O", coach: .pending)
        #expect(CoachCardPlacement.hosts(in: [pending]) == [pending.id: pending.id])
        let unavailable = CoachCardState(status: .unavailable, unavailableReason: "malformed", retryToken: "rt")
        let missing = ChatMessage(role: .assistant, content: "2x cos(x^2)", coach: unavailable)
        #expect(CoachCardPlacement.hosts(in: [missing]) == [missing.id: missing.id])
        #expect(MercAsksPresentation.make(card: unavailable, isActive: true, canInteract: true, canRetry: true).style == .retry)
        #expect(MercAsksPresentation.make(card: .pending, isActive: true, canInteract: true, canRetry: false).style == .pending)
        // A plain reply with no coach state hosts nothing.
        let plain = ChatMessage(role: .assistant, content: "Hello")
        #expect(CoachCardPlacement.hosts(in: [plain, pending]) == [pending.id: pending.id])
    }

    @Test("practiceSkill: live cards offer their own skill, closed ones only the server's offer")
    func practiceSkillRules() {
        let payload = CoachCardPayload(cardId: "c", turn: 0, kind: .shortText, prompt: "Why?", choices: [])
        #expect(CoachCardState(status: .open, card: payload, token: "t", skill: chemistry).practiceSkill == chemistry)
        #expect(CoachCardState(status: .finished, card: payload, token: "t", skill: chemistry).practiceSkill == nil)
        #expect(CoachCardState(status: .finished, card: payload, token: "t", skill: chemistry,
                               practiceOffer: chemistry).practiceSkill == chemistry)
        #expect(CoachCardState(status: .dismissed, card: payload, token: "t", skill: chemistry).practiceSkill == nil)
        #expect(CoachCardState(status: .inactive, card: payload, token: "t", skill: chemistry).practiceSkill == nil)
        #expect(CoachCardState.pending.practiceSkill == nil)
    }

    @Test("coach_state 'open' with a kind: two interpretations keep their kind")
    func continueKeepsKind() {
        let payload = CoachCardPayload(cardId: "c", turn: 0, kind: .singleChoice, prompt: "Which?",
                                       choices: [CoachChoice(id: "a", label: "x"), CoachChoice(id: "b", label: "y")])
        var state = CoachCardState(status: .awaitingReply, card: payload, token: "t")
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c", turn: 1, status: .open,
                                    prompt: "Which reading fits the evidence?",
                                    choices: [CoachChoice(id: "a", label: "Ambition"),
                                              CoachChoice(id: "b", label: "Loneliness")],
                                    kind: .twoInterpretations, token: "t2"))
        #expect(state.card?.kind == .twoInterpretations)
        #expect(state.status == .open)
    }

    @Test("Merc was wrong: the card is dropped, its skill and any practice offer with it")
    func mercWasWrongInvalidates() async {
        let client = CoachStreamClient()
        let model = makeAdaptiveModel(client)
        let id = await ask(model, client)
        #expect(model.answerCard(messageId: id, text: "Wait, 2 mol O2 makes 4 mol water, not 2"))
        await waitFor({ client.callCount == 2 }, "reply")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "You're right, I made an error: it's 2 mol H₂O only if…"), on: 1)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m2")), on: 1)
        await client.emit(.coachState(CoachStateEvent(
            requestId: rid, messageId: "m1", cardId: "c1", turn: 1, status: .finished,
            practiceOffer: chemistry, invalidated: true, token: "t")), on: 1)
        await client.emit(.complete(ChatResponse(reply: "You're right.", mode: "socratic", streak: 3)), on: 1)
        await client.finish(1)
        await waitFor({ model.phase == .idle && model.cardStreamCount == 0 }, "done")
        let closed = card(model, id)
        #expect(closed?.status == .finished)
        #expect(closed?.isInvalidated == true)
        #expect(closed?.skill == nil)
        #expect(closed?.bankEligible == false)
        #expect(closed?.practiceOffer == nil)
        #expect(model.practiceLaunch(for: id) == nil)
        // Dropped from the thread: not drawn at all.
        #expect(MercAsksPresentation.make(card: closed!, isActive: false, canInteract: true, canRetry: false).style
                == .hidden)
    }

    @Test("A closed card's offer and invalidation survive a relaunch; a Pass 1 card decodes unchanged")
    func metaRoundTrip() throws {
        let payload = CoachCardPayload(cardId: "c", turn: 1, kind: .shortText, prompt: "Why?", choices: [])
        var card = CoachCardState(status: .awaitingReply, card: payload, token: "t", skill: chemistry)
        card.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c", turn: 2, status: .explained,
                                   practiceOffer: chemistry, token: "t2"))
        let meta = MessageMeta(serverMessageId: "m1", coach: card)
        let back = MessageMeta.decode(meta.encoded())
        #expect(back?.coach == card)
        #expect(back?.coach?.restored()?.practiceSkill == chemistry)

        // Written by the Pass 1 build: no `invalidated` key.
        let pass1 = #"{"v":1,"serverMessageId":"m1","coach":{"status":"finished","replies":1,"bankEligible":true,"card":{"cardId":"c","turn":1,"kind":"short_text","prompt":"Why?","choices":[]},"token":"t"}}"#
        let old = try #require(MessageMeta.decode(Data(pass1.utf8)))
        #expect(old.coach?.status == .finished)
        #expect(old.coach?.isInvalidated == false)
        #expect(old.coach?.practiceSkill == nil)
    }

    @Test("Copy for the practice chips is pinned")
    func chipCopy() {
        #expect(MercAsksCard.practiceThisLabel == "Practice this")
        #expect(MercAsksCard.tryOnYourOwnLabel == "Try one on your own")
    }
}
