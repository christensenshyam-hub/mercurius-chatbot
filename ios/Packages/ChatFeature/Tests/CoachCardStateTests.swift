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

    @Test("Copy: heading, I'm not sure, More help, options, folded label, first-run lines")
    func copy() {
        #expect(MercAsksCard.heading == "Merc asks")
        #expect(MercAsksCard.unsureLabel == "I'm not sure")
        #expect(MercAsksCard.moreHelpLabel == "More help")
        #expect(MercAsksCard.optionLabel(index: 0, label: "It would **increase**") == "A, It would increase")
        #expect(MercAsksCard.foldedLabel(prompt: "Why?") == "Merc asked: Why?")
        #expect(CoachCardFace.Ending.byMerc.note == "Merc explained this one")
        #expect(EmptyChatView.answerFirstTitle == "What are you working on?")
        #expect(EmptyChatView.answerFirstSubtitle
            == "Type a question or snap a photo. I'll give you the answer, then ask one quick question about how it works.")
        #expect(CoachReplyLabel.replyingCopy == "Replying to Merc's question")
        #expect(CoachReplyLabel.sendAsNewCopy == "Send as new question")
    }
}

@Suite("Ask composer and mode menu (Spec R2)")
struct AskComposerAndModeMenuTests {
    @Test("Camera: hidden without one, explains when denied, ready otherwise")
    func cameraAvailability() {
        #expect(CameraAvailability.resolve(hasCamera: false, permission: .authorized) == .unavailable)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .denied) == .denied)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .restricted) == .denied)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .notDetermined) == .available)
        #expect(CameraAvailability.resolve(hasCamera: true, permission: .authorized) == .available)
    }

    @Test("Modes: coaching on → Answer first, Guide me first, Debate, Discussion; off → no Answer first")
    func choices() {
        #expect(ModeSelectorView.choices(coach: true).map(\.title) == ["Answer first", "Guide me first", "Debate", "Discussion"])
        #expect(ModeSelectorView.choices(coach: false).map(\.title) == ["Guide me first", "Debate", "Discussion"])
        // New chat starts Debate and Discussion: the title offers the two
        // ways to be tutored, and names the debate that is open.
        #expect(ModeSelectorView.offered(coach: true, selection: .answerFirst, newChatStartsModes: true) == [.answerFirst, .guideFirst])
        #expect(ModeSelectorView.offered(coach: true, selection: .debate, newChatStartsModes: true) == [.answerFirst, .guideFirst, .debate])
        #expect(ModeSelectorView.offered(coach: true, selection: .debate, newChatStartsModes: false).count == 4)
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: true, coach: true) == .answerFirst)
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: false, coach: true) == .guideFirst)
        #expect(ModeSelectorView.selected(mode: .socratic, answersFirst: true, coach: false) == .guideFirst)
        #expect(ModeSelectorView.selected(mode: .debate, answersFirst: true, coach: true) == .debate)
        #expect(ModeSelectorView.Choice.answerFirst.mode == .socratic)
        #expect(ModeSelectorView.Choice.guideFirst.mode == .socratic)
        #expect(ModeSelectorView.menuTitle(for: .guideFirst) == "Mode: Guide me first")
    }

    @Test("Answer-first empty chat offers one no-photo example; other modes keep theirs")
    func prompts() {
        #expect(ModePromptProvider.prompts(for: .socratic, answersFirst: true).count == 1)
        #expect(ModePromptProvider.prompts(for: .socratic, answersFirst: false) == ModePromptProvider.socraticPrompts)
        #expect(ModePromptProvider.prompts(for: .debate, answersFirst: true) == ModePromptProvider.debatePrompts)
    }


    @Test("Guide me first explains itself in words of its own")
    func guideMeFirstDescription() {
        let description = ModeDescription.guideMeFirst
        #expect(description.title == "Guide me first")
        #expect(description.mode == .socratic)
        #expect(description.purpose.contains("holds the answer back"))
    }
}

// MARK: - R2 fixes pass 2

@Suite("Coach card: two steps, marks and labels (R2 fixes pass 2)")
struct CoachCardPassTwoTests {
    /// The options labelled right.
    private static func marked(_ face: CoachCardFace) -> [String] { face.choices.filter(\.isCorrect).map(\.id) }

    private static let whyOne = "Oxygen is used up first."
    private static let whyTwo = "Each mole of O₂ makes 2 mol of water."

    private static func tapped(_ choice: String, on state: CoachCardState = CoachCardStateTests.openState()) -> CoachCardState {
        var state = state
        _ = state.beginReply(serverMessageId: "m17", choiceId: choice, text: nil, submissionId: UUID().uuidString)
        return state
    }

    private static func stepTwo(_ choice: String, _ result: CoachPick.Result, turn: Int = 1) -> CoachStateEvent {
        CoachStateEvent(requestId: nil, messageId: "m17", cardId: "c17", turn: turn, status: .open,
                        prompt: "How much water does 1 mol of O₂ make?",
                        choices: [CoachChoice(id: "a", label: "1 mol"), CoachChoice(id: "b", label: "2 mol")],
                        token: "t\(turn)", step: 2, itemType: .numeric, pick: CoachPick(choiceId: choice, result: result))
    }

    private static func end(_ status: CoachStateEvent.Status, _ choice: String, _ result: CoachPick.Result, turn: Int,
                            checked: Bool = false, first: String? = nil) -> CoachStateEvent {
        let answer = CoachResolution.Answer(correctChoiceId: "b", correctLabel: "2 mol", why: first == nil ? whyOne : whyTwo)
        let one = first.map { CoachResolution.Answer(correctChoiceId: "b", correctLabel: "Stay the same", why: $0) }
        let resolution = CoachResolution(by: .student, outcome: status == .finished ? .correct : .explained, answer: answer,
                                         checked: checked, first: one)
        return CoachStateEvent(requestId: nil, messageId: "m17", cardId: "c17", turn: turn, status: status, token: "t\(turn)",
                               pick: CoachPick(choiceId: choice, result: result), resolution: resolution)
    }

    @Test("Right at once: the pick and the right option are marked, one why, no feedback line")
    func rightAtOnce() {
        var state = Self.tapped("b")
        #expect(CoachCardFace(state).choices.map(\.isPicked) == [false, true, false])
        #expect(CoachCardFace(state).isSending && Self.marked(CoachCardFace(state)).isEmpty)
        state.apply(Self.end(.finished, "b", .correct, turn: 1), reply: Self.whyOne)
        let face = CoachCardFace(state)
        #expect(face.choices.map(\.isPicked) == [false, true, false])
        #expect(face.choices.map(\.isCorrect) == [false, true, false])
        #expect(face.why == Self.whyOne && face.first == nil && face.feedback == nil && face.ending == .done)
        #expect(face.says(Self.whyOne) && !face.says("Something else.") && !face.says(""))
    }

    @Test("A miss: the feedback line, then the step-two question; a second miss explains; never a third")
    func twoSteps() {
        var state = Self.tapped("a")
        state.apply(Self.stepTwo("a", .incorrect), reply: "That needs oxygen left over.")
        var face = CoachCardFace(state)
        #expect(state.status == .open && state.currentStep == 2)
        #expect(face.feedback == "That needs oxygen left over." && face.prompt == "How much water does 1 mol of O₂ make?")
        #expect(face.firstPick == "Increase", "the line is about an option that is gone")
        #expect(Self.marked(face).isEmpty, "nothing is given away while it is open")
        #expect(face.offersSteps && !face.isChecked)

        var third = Self.tapped("a", on: state)
        third.apply(Self.stepTwo("a", .incorrect, turn: 2), reply: "Another line.")
        #expect(third.status == .finished && third.card?.turn == 1, "two questions, never three")

        state = Self.tapped("a", on: state)
        state.apply(Self.end(.explained, "a", .incorrect, turn: 2, first: Self.whyOne),
                    reply: Self.whyTwo + "\n\n" + Self.whyOne)
        face = CoachCardFace(state)
        #expect(face.why == Self.whyTwo && face.feedback == nil && face.ending == .explained)
        #expect(face.first == .init(prompt: CoachCardStateTests.card.prompt, answer: "Stay the same", why: Self.whyOne, pick: "Increase"))
        #expect(face.says(Self.whyTwo + "\n\n" + Self.whyOne), "the bubble would only repeat it")
        #expect(state.picks?.map(\.step) == [1, 2])
    }

    @Test("I'm not sure is kept apart from a wrong answer, whatever the server says about it")
    func unsure() {
        var state = Self.tapped(CoachChoice.unsureId)
        #expect(CoachCardFace(state).isUnsure)
        state.apply(Self.stepTwo(CoachChoice.unsureId, .unsure), reply: "That's okay.")
        #expect(state.picks?.map(\.result) == [.unsure])
        #expect(CoachCardFace(state).firstPick == MercAsksCard.unsureLabel)
        // An older server: no pick in the frame.
        var older = Self.tapped(CoachChoice.unsureId)
        older.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .finished))
        #expect(older.picks?.map(\.result) == [.unsure])
        var missed = Self.tapped("a")
        missed.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .finished))
        #expect(missed.picks?.map(\.result) == [nil], "an older server doesn't say")
    }

    @Test("Checked only when everything the card says was checked")
    func checked() {
        var state = Self.tapped("b")
        state.apply(Self.end(.finished, "b", .correct, turn: 1, checked: true), reply: Self.whyOne)
        #expect(CoachCardFace(state).isChecked)
        var withLine = Self.tapped("a")
        withLine.apply(Self.end(.explained, "a", .incorrect, turn: 1, checked: true), reply: "Not quite.\n\n" + Self.whyOne)
        #expect(CoachCardFace(withLine).feedback == "Not quite." && !CoachCardFace(withLine).isChecked)
        #expect(ExplanationLabel.text(checked: true) == "Checked")
        #expect(ExplanationLabel.text(checked: false) == "AI-written, not checked")
        #expect(ExplanationLabel.report == "Report a problem")
    }

    @Test("An older relay: no marks, no why, the endings it always had")
    func olderRelay() {
        for (status, ending) in [(CoachStateEvent.Status.finished, CoachCardFace.Ending.done), (.explained, .byMerc)] {
            var state = Self.tapped("a")
            state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: status), reply: "Words.")
            let face = CoachCardFace(state)
            #expect(face.ending == ending && face.why == nil && !face.hasExplanation)
            #expect(Self.marked(face).isEmpty && !face.says("Words."))
        }
        #expect(!CoachCardFace(CoachCardStateTests.openState()).offersSteps)
    }

    @Test("A card saved before pass 2 reads back; one saved now keeps its marks and labels")
    func saved() throws {
        let old = #"{"status":"finished","replies":1,"bankEligible":true}"#
        let card = try JSONDecoder().decode(CoachCardState.self, from: Data(old.utf8))
        #expect(card.status == .finished && card.picks == nil && card.resolution == nil && card.currentStep == 1)
        var state = Self.tapped("b")
        state.apply(Self.end(.finished, "b", .correct, turn: 1, checked: true), reply: Self.whyOne)
        let back = try JSONDecoder().decode(CoachCardState.self, from: JSONEncoder().encode(state))
        #expect(back == state && CoachCardFace(back).isChecked)
    }

    @Test("Merc took the answer back: the card says nothing more about it")
    func invalidated() {
        var state = Self.tapped("b")
        state.apply(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .finished, invalidated: true,
                                    pick: CoachPick(choiceId: "b", result: .correct)), reply: "I had that wrong.")
        let face = CoachCardFace(state)
        #expect(!face.hasExplanation && Self.marked(face).isEmpty)
    }

    @Test("Missed first, right second: the first question's answer is still shown, saved and reported")
    func firstQuestionAnswer() throws {
        var state = Self.tapped("a")
        state.apply(Self.stepTwo("a", .incorrect), reply: "That needs oxygen left over.")
        #expect(CoachCardFace(state).first == nil, "still open: nothing given away")
        state = Self.tapped("b", on: state)
        state.apply(Self.end(.finished, "b", .correct, turn: 2, first: Self.whyOne), reply: Self.whyTwo)
        let back = try JSONDecoder().decode(CoachCardState.self, from: JSONEncoder().encode(state))
        let face = CoachCardFace(back)
        #expect(face.ending == .done && face.why == Self.whyTwo && Self.marked(face) == ["b"])
        #expect(face.first == .init(prompt: CoachCardStateTests.card.prompt, answer: "Stay the same", why: Self.whyOne, pick: "Increase"))
        for part in [CoachCardStateTests.card.prompt, "Correct: Stay the same", Self.whyOne, Self.whyTwo] {
            #expect(face.reportText.contains(part))
        }
    }

    @Test("A server that sends no step: the turn says it, so there is never a third question")
    func noStepNoThird() {
        func open(_ turn: Int, _ prompt: String?) -> CoachStateEvent {
            CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: turn, status: .open, prompt: prompt,
                            choices: [CoachChoice(id: "a", label: "A"), CoachChoice(id: "b", label: "B")], token: "t\(turn)")
        }
        var state = Self.tapped("a")
        #expect(state.currentStep == 1)
        state.apply(open(1, "Second?"))
        #expect(state.status == .open && state.currentStep == 2)
        state = Self.tapped("b", on: state)
        state.apply(open(2, "Third?"))
        #expect(state.status == .finished && state.card?.prompt == "Second?")
        #expect(state.picks?.map(\.step) == [1, 2] && state.picks?.map(\.choiceId) == ["a", "b"])
        var skipped = Self.tapped("a")
        skipped.apply(open(2, "Third?"))
        #expect(skipped.status == .finished, "a turn past the second is never a question")
    }

    @Test("A choice cut off after it went out is held: only it goes again, through folding and a relaunch")
    func held() throws {
        var state = Self.tapped("a")
        let id = state.submission?.id
        state.replyCutOff()
        #expect(state.status == .open && state.heldChoiceId == "a")
        #expect(CoachCardFace(state).choices.map(\.isPicked) == [true, false, false])
        #expect(state.beginReply(serverMessageId: "m", choiceId: "b", text: nil, submissionId: "x") == nil)
        #expect(state.beginReply(serverMessageId: "m", choiceId: nil, text: "b", submissionId: "x") == nil)
        #expect(state.openPayload(serverMessageId: "m") == nil, "its token is used")
        state.dismiss()
        state = try JSONDecoder().decode(CoachCardState.self, from: JSONEncoder().encode(state))
        state.reactivate()
        #expect(state.heldChoiceId == "a")
        #expect(state.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "x")?.submissionId == id)
        // The server says no this time: it still has the choice from before.
        state.replyFailed()
        #expect(state.heldChoiceId == "a")
        state.apply(Self.stepTwo("a", .incorrect), reply: "Line.")
        #expect(state.heldChoiceId == nil && state.held == nil)

        #expect(Self.tapped("b").restored()?.heldChoiceId == "b", "killed while it was on its way")
        var typed = CoachCardStateTests.openState()
        _ = typed.beginReply(serverMessageId: "m", choiceId: nil, text: "oxygen", submissionId: "s")
        typed.replyCutOff()
        #expect(typed.heldChoiceId == nil, "words can be written again")
        let style = MercAsksPresentation.make(card: Self.tapped("b").restored()!, isActive: true, canInteract: true, canRetry: false)
        #expect(style.style == .full(interactive: false))
    }

    @Test("A refused card is closed, not done; the wait for the next question shows once the tap was answered")
    func closedAndWaiting() {
        var state = Self.tapped("a")
        state.replyRejected(notice: "Not open any more.")
        #expect(CoachCardFace(state).ending == .closed && CoachCardFace(state).notice == "Not open any more.")
        #expect(CoachCardFace.Ending.closed.note == "Closed")
        func waits(_ card: CoachCardState, _ canInteract: Bool = true) -> Bool {
            MercAsksPresentation.make(card: card, isActive: true, canInteract: canInteract, canRetry: false).isWritingNext
        }
        #expect(waits(Self.tapped("a")) && !waits(Self.tapped("a"), false))
        var second = Self.tapped("a")
        second.apply(Self.stepTwo("a", .incorrect), reply: "Line.")
        #expect(!waits(second) && !waits(Self.tapped("a", on: second)), "no question follows the second")
    }

    /// Notation is read in its spoken form: "O 2", not a subscript.
    @Test("VoiceOver hears each step and ending of a card once")
    func spoken() {
        let sent = Self.tapped("a")
        var two = sent
        two.apply(Self.stepTwo("a", .incorrect), reply: "That needs oxygen left over.")
        #expect(ChatAnnouncement.cardChange(from: sent, to: two)
            == "Not quite. That needs oxygen left over. New question: How much water does 1 mol of O 2 make?")
        var line = sent
        line.apply(Self.stepTwo("a", .incorrect), reply: "Not quite: that needs oxygen left over.")
        #expect(ChatAnnouncement.cardChange(from: sent, to: line)?.hasPrefix("Not quite: that needs") == true)
        let sentTwo = Self.tapped("b", on: two)
        #expect(ChatAnnouncement.cardChange(from: two, to: sentTwo) == nil)
        var right = sentTwo
        right.apply(Self.end(.finished, "b", .correct, turn: 2, first: Self.whyOne), reply: Self.whyTwo)
        #expect(ChatAnnouncement.cardChange(from: sentTwo, to: right)
            == "Correct. Each mole of O 2 makes 2 mol of water. The first question: the answer was Stay the same. \(Self.whyOne)")
        var explained = sent
        explained.apply(Self.end(.explained, "a", .incorrect, turn: 1), reply: "That needs more.\n\n" + Self.whyOne)
        #expect(ChatAnnouncement.cardChange(from: sent, to: explained)
            == "Not quite. That needs more. The answer is 2 mol. \(Self.whyOne)")
        var held = sent
        held.replyCutOff()
        #expect(ChatAnnouncement.cardChange(from: sent, to: held) == "Merc didn't finish replying to your answer. Try again.")
        #expect(ChatAnnouncement.cardChange(from: sent, to: held, saysHeld: false) == nil)
        var closed = sent
        closed.replyRejected(notice: "Not open any more.")
        #expect(ChatAnnouncement.cardChange(from: sent, to: closed) == "Merc's question is closed. Not open any more.")
        let id = UUID()
        #expect(ChatAnnouncement.cardChanges(from: [id: sent], to: [id: closed]) != nil)
        #expect(ChatAnnouncement.cardChanges(from: [:], to: [id: closed]) == nil, "another thread opened")
    }

    @Test("VoiceOver hears help come, close the card, or fail")
    func spokenHelp() {
        let open = CoachCardStateTests.openState()
        func help(_ state: CoachStateEvent) -> CoachCardState {
            var card = open
            card.applyHelp(CoachHelpReply(text: "Think of pairs.", resolved: state.status != .open, state: state),
                           kind: .explainSimply, turn: 0)
            return card
        }
        let still = help(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 0, status: .open, token: "t"))
        #expect(ChatAnnouncement.cardChange(from: open, to: still) == "Think of pairs.")
        let answer = CoachResolution.Answer(correctChoiceId: "b", correctLabel: "Stay the same", why: Self.whyOne)
        let over = help(CoachStateEvent(requestId: nil, messageId: nil, cardId: "c17", turn: 1, status: .explained,
                                        resolution: CoachResolution(by: .merc, outcome: .explained, answer: answer)))
        #expect(ChatAnnouncement.cardChange(from: open, to: over)
            == "Merc explained this one. Think of pairs. The answer is Stay the same. \(Self.whyOne)")
        let id = UUID()
        #expect(ChatAnnouncement.helpChange(from: [id: .loading(.explainSimply)],
                                            to: [id: .failed(.explainSimply, message: "No luck.")]) == "No luck.")
        #expect(ChatAnnouncement.helpChange(from: [:], to: [id: .loading(.showSteps)]) == "Merc is writing the steps…")
        #expect(ChatAnnouncement.helpChange(from: [id: .loading(.showSteps)], to: [:]) == nil)
        #expect(ChatAnnouncement.helpChange(from: [:], to: [id: .support]) == nil, "support speaks for itself")
    }

    @Test("Guide me first keeps Merc's line above a new thread, and no other mode shows it")
    func introLine() {
        #expect(MessageListView.introLine == "Let’s sharpen this question together.")
        #expect(MessageListView.introLine(for: .socratic, answersFirst: false) == MessageListView.introLine)
        #expect(MessageListView.introLine(for: .socratic, answersFirst: true) == nil, "Ask answers")
        for mode in ChatMode.allCases where mode != .socratic {
            for answersFirst in [false, true] {
                #expect(MessageListView.introLine(for: mode, answersFirst: answersFirst) == nil, "\(mode)")
            }
        }
    }
}
