import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

/// Spec R2 §5.3–§5.5: the "Merc asks" card's transitions, pure.
@Suite("Coach card state")
struct CoachCardStateTests {
    static let card = CoachCardPayload(
        cardId: "c17", turn: 0, kind: .singleChoice,
        prompt: "If you added another 3 mol of hydrogen without adding oxygen, what would happen to the amount of water?",
        choices: [CoachChoice(id: "a", label: "Increase"), CoachChoice(id: "b", label: "Stay the same"),
                  CoachChoice(id: "c", label: "Decrease")])

    static func openEvent(_ card: CoachCardPayload = card, token: String = "t0") -> CoachEvent {
        CoachEvent(requestId: "r1", messageId: "m17", status: .open(card), bankEligible: true, token: token)
    }

    static func openState() -> CoachCardState {
        CoachCardState.pending.receiving(openEvent(), isCurrent: true)!
    }

    @Test("A current card opens; a late one lands inactive; a released pending one lands inactive")
    func arrival() {
        #expect(Self.openState().status == .open)
        #expect(CoachCardState.pending.receiving(Self.openEvent(), isCurrent: false)?.status == .inactive)
        var released = CoachCardState.pending
        released.release()
        #expect(released.status == .released)
        #expect(released.receiving(Self.openEvent(), isCurrent: true)?.status == .inactive)
    }

    @Test("status none leaves no card; unavailable keeps the reason; duplicates change nothing")
    func noneUnavailableDuplicate() {
        let none = CoachEvent(requestId: nil, messageId: nil, status: .none)
        #expect(CoachCardState.pending.receiving(none, isCurrent: true) == nil)
        let missing = CoachEvent(requestId: nil, messageId: nil, status: .unavailable(reason: "missing"))
        let unavailable = CoachCardState.pending.receiving(missing, isCurrent: true)
        #expect(unavailable?.status == .unavailable)
        #expect(unavailable?.unavailableReason == "missing")
        let open = Self.openState()
        #expect(open.receiving(Self.openEvent(), isCurrent: true) == open)
        #expect(open.receiving(none, isCurrent: true) == open)
        #expect(open.receiving(missing, isCurrent: true) == open)
    }

    @Test("A reply goes once: a second tap while awaiting does nothing")
    func replyOnce() {
        var state = Self.openState()
        let first = state.beginReply(serverMessageId: "m17", choiceId: "a", text: nil, submissionId: "s1")
        #expect(first?.choiceId == "a")
        #expect(first?.turn == 0)
        #expect(first?.token == "t0")
        #expect(state.status == .awaitingReply)
        #expect(state.pendingChoiceId == "a")
        #expect(state.beginReply(serverMessageId: "m17", choiceId: "b", text: nil, submissionId: "s2") == nil)
    }

    @Test("Unknown choices, empty text, both or neither are refused; unsure is always allowed")
    func replyValidation() {
        var state = Self.openState()
        #expect(state.beginReply(serverMessageId: "m", choiceId: "z", text: nil, submissionId: "s") == nil)
        #expect(state.beginReply(serverMessageId: "m", choiceId: nil, text: "  ", submissionId: "s") == nil)
        #expect(state.beginReply(serverMessageId: "m", choiceId: "a", text: "x", submissionId: "s") == nil)
        #expect(state.beginReply(serverMessageId: "m", choiceId: nil, text: nil, submissionId: "s") == nil)
        #expect(state.status == .open)
        let unsure = state.beginReply(serverMessageId: "m", choiceId: CoachChoice.unsureId, text: nil, submissionId: "s")
        #expect(unsure?.choiceId == "unsure")
    }

    @Test("Typed replies are trimmed and capped at the server's limit")
    func typedCap() {
        var state = Self.openState()
        let long = String(repeating: "o", count: 600)
        let reply = state.beginReply(serverMessageId: "m", choiceId: nil, text: "  " + long, submissionId: "s")
        #expect(reply?.text?.count == CoachReplyPayload.textLimit)
    }

    @Test("A failed reply reopens the card and a retry of the same reply reuses its submission id")
    func retryReusesSubmission() {
        var state = Self.openState()
        _ = state.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s1")
        state.replyFailed()
        #expect(state.status == .open)
        let again = state.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s2")
        #expect(again?.submissionId == "s1")
        state.replyFailed()
        let different = state.beginReply(serverMessageId: "m", choiceId: "c", text: nil, submissionId: "s3")
        #expect(different?.submissionId == "s3")
    }

    @Test("coach_state open moves the SAME card to its next turn; stale or foreign states change nothing")
    func sameCardNextTurn() {
        var state = Self.openState()
        _ = state.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s1")
        let next = CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .open,
                                   prompt: "After the original reaction finishes, which reactant is missing?",
                                   choices: [CoachChoice(id: "a", label: "Hydrogen"), CoachChoice(id: "b", label: "Oxygen")],
                                   token: "t1")
        state.apply(next)
        #expect(state.status == .open)
        #expect(state.card?.cardId == "c17")
        #expect(state.card?.turn == 1)
        #expect(state.card?.choices.count == 2)
        #expect(state.token == "t1")
        #expect(state.replies == 1)
        // The same turn again, an older turn, another card: no change.
        let before = state
        state.apply(next)
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 0, status: .finished))
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "other", turn: 5, status: .finished))
        #expect(state == before)
    }

    @Test("A Pass 1 next turn keeps the same question, answered in words, with the new token")
    func samePromptNextTurn() {
        var state = Self.openState()
        _ = state.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s1")
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .open,
                                    token: "t1"))
        #expect(state.status == .open)
        #expect(state.card?.prompt == Self.card.prompt)
        #expect(state.card?.kind == .shortText)
        #expect(state.card?.turn == 1)
        #expect(state.token == "t1")
    }

    @Test("An unavailable card keeps its retry token")
    func unavailableKeepsRetryToken() {
        let event = CoachEvent(requestId: nil, messageId: nil, status: .unavailable(reason: "malformed"),
                               retryToken: "rt")
        #expect(CoachCardState.pending.receiving(event, isCurrent: true)?.retryToken == "rt")
    }

    @Test("A typed-only next turn becomes a short-text card")
    func shortTextNextTurn() {
        var state = Self.openState()
        _ = state.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s1")
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .open,
                                    prompt: "Which reactant is missing?"))
        #expect(state.card?.kind == .shortText)
        #expect(state.card?.choices.isEmpty == true)
    }

    @Test("Finished and explained close the card; a turn that never moved it closes quietly")
    func closing() {
        var finished = Self.openState()
        _ = finished.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s")
        finished.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 0, status: .finished))
        #expect(finished.status == .finished)
        #expect(finished.isClosed)

        var explained = Self.openState()
        _ = explained.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s")
        explained.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 2, status: .explained))
        #expect(explained.status == .explained)

        var quiet = Self.openState()
        _ = quiet.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s")
        quiet.replyEnded()
        #expect(quiet.status == .finished)

        var rejected = Self.openState()
        _ = rejected.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "s")
        rejected.replyRejected()
        #expect(rejected.status == .finished)
    }

    @Test("Move on and release fold the card; only an explicit reactivation opens it again")
    func foldAndReactivate() {
        var dismissed = Self.openState()
        dismissed.dismiss()
        #expect(dismissed.status == .dismissed)
        #expect(dismissed.isSetAside)
        dismissed.reactivate()
        #expect(dismissed.status == .open)

        var released = Self.openState()
        released.release()
        #expect(released.status == .released)
        released.reactivate()
        #expect(released.status == .open)

        // A reply still on its way is released too, never left "Sent".
        var sending = Self.openState()
        _ = sending.beginReply(serverMessageId: "m1", choiceId: "a", text: nil, submissionId: "s1")
        #expect(sending.status == .awaitingReply)
        sending.release()
        #expect(sending.status == .released)

        // Closed and pending cards can't be reactivated.
        var pending = CoachCardState.pending
        pending.reactivate()
        #expect(pending.status == .pending)
    }

    @Test("Live means pending, open or awaiting a reply")
    func liveness() {
        #expect(CoachCardState.pending.isLive)
        #expect(Self.openState().isLive)
        var released = Self.openState()
        released.release()
        #expect(!released.isLive)
    }

    @Test("Ending without a card: pending → unavailable, released → nothing; complete drops a pending card")
    func endings() {
        #expect(CoachCardState.pending.endingWithoutCard(reason: "missing")?.status == .unavailable)
        var released = CoachCardState.pending
        released.release()
        #expect(released.endingWithoutCard(reason: "missing") == nil)
        #expect(CoachCardState.pending.completing() == nil)
        #expect(Self.openState().completing() == Self.openState())
    }

    @Test("Restored after a relaunch: awaiting → open, pending/unavailable → nothing, others as they were")
    func restore() {
        var awaiting = Self.openState()
        _ = awaiting.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        #expect(awaiting.restored()?.status == .open)
        #expect(CoachCardState.pending.restored() == nil)
        #expect(CoachCardState.pending.endingWithoutCard(reason: "x")?.restored() == nil)
        var dismissed = Self.openState()
        dismissed.dismiss()
        #expect(dismissed.restored() == dismissed)
    }

    @Test("Message meta round-trips and an unknown version reads as none")
    func metaRoundTrip() throws {
        let meta = MessageMeta(serverMessageId: "m17", coach: Self.openState(), coachReply: nil)
        let data = try #require(meta.encoded())
        #expect(MessageMeta.decode(data) == meta)
        #expect(MessageMeta().encoded() == nil)
        let future = Data(#"{"v":2,"serverMessageId":"x"}"#.utf8)
        #expect(MessageMeta.decode(future) == nil)
        #expect(MessageMeta.decode(Data("not json".utf8)) == nil)
        #expect(MessageMeta.decode(nil) == nil)
    }
}

@Suite("Coach reply classifier")
struct CoachReplyClassifierTests {
    @Test("Short answers read as replies", arguments: ["oxygen", "3x", "It stays the same", "subtract one", "B"])
    func replies(_ text: String) {
        #expect(CoachReplyClassifier.looksLikeReply(text))
    }

    @Test("Questions, problems and long messages read as new questions", arguments: [
        "What is the derivative of cos(3x²)?",
        "Solve 3(x − 2) = 12",
        "differentiate tan x",
        "how do I balance this",
        "x + 2 = 5",
        "Can you help with my essay",
        "Explain photosynthesis",
        "This is a much longer message that goes well past forty characters in total",
        "two\nlines",
        "",
    ])
    func newQuestions(_ text: String) {
        #expect(!CoachReplyClassifier.looksLikeReply(text))
    }
}

@Suite("Merc asks presentation")
struct MercAsksPresentationTests {
    private func style(_ state: CoachCardState, active: Bool = true, interact: Bool = true,
                       retry: Bool = false) -> MercAsksPresentation.Style {
        MercAsksPresentation.make(card: state, isActive: active, canInteract: interact, canRetry: retry).style
    }

    @Test("Each status draws the right thing; only the active card is interactive")
    func styles() {
        let open = CoachCardStateTests.openState()
        #expect(style(.pending) == .pending)
        #expect(style(open) == .full(interactive: true))
        #expect(style(open, active: false) == .full(interactive: false))
        #expect(style(open, interact: false) == .full(interactive: false))
        var awaiting = open
        _ = awaiting.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        #expect(style(awaiting) == .full(interactive: false))
        var dismissed = open
        dismissed.dismiss()
        #expect(style(dismissed) == .folded)
        var released = CoachCardState.pending
        released.release()
        #expect(style(released) == .hidden)
        let unavailable = CoachCardState.pending.endingWithoutCard(reason: "missing")!
        #expect(style(unavailable) == .hidden)
        #expect(style(unavailable, retry: true) == .retry)
        var finished = open
        _ = finished.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        finished.replyEnded()
        #expect(style(finished) == .closed)
    }

    @Test("Copy: heading, I'm not sure, Move on, folded label, first-run lines")
    func copy() {
        #expect(MercAsksCard.heading == "Merc asks")
        #expect(MercAsksCard.unsureLabel == "I'm not sure")
        #expect(MercAsksCard.moveOnLabel == "Move on")
        #expect(MercAsksCard.foldedLabel(prompt: "Why?") == "Merc asked: Why?")
        #expect(MercAsksCard.closedNote(.explained) == "Merc explained this one")
        #expect(EmptyChatView.answerFirstTitle == "What are you working on?")
        #expect(EmptyChatView.answerFirstSubtitle
            == "Type a question or snap a photo. I'll give you the answer, then ask one quick question about how it works.")
        #expect(CoachReplyLabel.replyingCopy == "Replying to Merc's question")
        #expect(CoachReplyLabel.sendAsNewCopy == "Send as new question")
    }
}

@Suite("Ask composer and mode pills (Spec R2)")
struct AskComposerAndPillsTests {
    @Test("Camera: hidden without one, explains when denied, ready otherwise")
    func cameraAvailability() {
        #expect(CameraAvailability.resolve(hasCamera: false, permission: .authorized) == .unavailable)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .denied) == .denied)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .restricted) == .denied)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .notDetermined) == .available)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .authorized) == .available)
    }

    @Test("Pills: coaching on → Ask, Guide me first, Debate, Discussion; off → today's three")
    func pills() {
        #expect(ModeSelectorView.pills(coach: true).map(\.title) == ["Ask", "Guide me first", "Debate", "Discussion"])
        #expect(ModeSelectorView.pills(coach: false).map(\.title) == ["Socratic", "Debate", "Discussion"])
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: true, coach: true) == .ask)
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: false, coach: true) == .guideFirst)
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: true, coach: false) == .socratic)
        #expect(ModeSelectorView.selected(mode: .debate, answersFirst: true, coach: true) == .debate)
        #expect(ModeSelectorView.Pill.ask.mode == .socratic)
        #expect(ModeSelectorView.Pill.guideFirst.mode == .socratic)
        #expect(ModeSelectorView.menuTitle(forPill: .guideFirst) == "Mode: Guide me first")
    }

    @Test("Answer-first empty chat offers one no-photo example; other modes keep theirs")
    func prompts() {
        #expect(ModePromptProvider.prompts(for: .socratic, answersFirst: true).count == 1)
        #expect(ModePromptProvider.prompts(for: .socratic, answersFirst: false) == ModePromptProvider.socraticPrompts)
        #expect(ModePromptProvider.prompts(for: .debate, answersFirst: true) == ModePromptProvider.debatePrompts)
    }

    @Test("History calls ordinary threads Ask while coaching is on, Socratic otherwise")
    func historyLabel() {
        #expect(ChatHistoryView.label(for: .socratic, ordinaryChatLabel: "Ask") == "Ask")
        #expect(ChatHistoryView.label(for: .socratic, ordinaryChatLabel: "Socratic") == "Socratic")
        #expect(ChatHistoryView.label(for: .debate, ordinaryChatLabel: "Ask") == "Debate")
    }

    @Test("Guide me first explains itself in words of its own")
    func guideMeFirstDescription() {
        let description = ModeDescription.guideMeFirst
        #expect(description.title == "Guide me first")
        #expect(description.mode == .socratic)
        #expect(description.purpose.contains("holds the answer back"))
    }
}
