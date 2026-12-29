import DesignSystem
import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit

// What the chat and practice tell Merc (docs/r2-fixes/MOTION.md). Every
// message here is invented.

private typealias Snapshot = MercChatSnapshot

@Suite("Merc follows the chat")
struct MercChatPipelineTests {
    private let turn = ChatMessage(role: .user, content: "How much water forms?")
    private let empty = ChatMessage(role: .assistant, content: "", status: .streaming)

    private func said(_ text: String, _ status: ChatMessage.Status = .streaming, support: Bool = false) -> ChatMessage {
        ChatMessage(id: empty.id, role: .assistant, content: text, status: status, needsSupport: support)
    }

    /// The events of a chat that goes through `steps`.
    private func events(_ steps: [Snapshot]) -> [[MercEvent]] {
        zip(steps, steps.dropFirst()).map { $1.events(since: $0) }
    }

    @Test("A send, its wait, its words, its end")
    func oneTurn() {
        let steps = [
            Snapshot(messages: [], phase: .idle),
            Snapshot(messages: [turn, empty], phase: .sending),
            Snapshot(messages: [turn, said("4")], phase: .streaming),
            Snapshot(messages: [turn, said("4 mol")], phase: .streaming),
            Snapshot(messages: [turn, said("4 mol", .idle)], phase: .idle),
        ]
        #expect(events(steps) == [[.messageSent, .firstTokenWait], [.streaming(tick: 1)], [.streaming(tick: 5)], [.streamEnded]])
    }

    @Test("Words that come with the first update aren't waited for")
    func atOnce() {
        let old = Snapshot(messages: [], phase: .idle)
        let new = Snapshot(messages: [turn, said("4")], phase: .streaming)
        #expect(new.events(since: old) == [.messageSent, .streaming(tick: 1)])
    }

    @Test("An error is one only when Try again is offered and the student didn't press Stop", arguments: [
        (ChatViewModel.Phase.failed(reason: "Something went wrong.", isRetryable: true), MercEvent.errorShown),
        (.failed(reason: ChatViewModel.stoppedReason, isRetryable: true), .streamEnded),
        (.failed(reason: "This chat is closed.", isRetryable: false), .streamEnded),
    ])
    func failures(phase: ChatViewModel.Phase, expected: MercEvent) {
        let old = Snapshot(messages: [turn, empty], phase: .sending)
        let new = Snapshot(messages: [turn, said("", .failed(reason: "x"))], phase: phase)
        #expect(new.events(since: old) == [expected])
    }

    @Test("Retry waits again but sends nothing; Explain more is a send")
    func retryAndExplainMore() {
        let next = ChatMessage(role: .assistant, content: "", status: .streaming)
        let failed = Snapshot(messages: [turn, said("", .failed(reason: "x"))], phase: .failed(reason: "x", isRetryable: true))
        #expect(Snapshot(messages: [turn, next], phase: .sending).events(since: failed) == [.firstTokenWait])
        let done = Snapshot(messages: [turn, said("4 mol", .idle)], phase: .idle)
        #expect(Snapshot(messages: [turn, said("4 mol", .idle), next], phase: .sending).events(since: done)
                == [.messageSent, .firstTokenWait])
    }

    @Test("A tapped option waits on the card: nothing left the composer")
    func tap() {
        let answer = said("4 mol", .idle)
        let pick = ChatMessage(role: .user, content: "A", coachReply: CoachReplyRef(cardId: "c", turn: 0, choiceId: "a"))
        let next = ChatMessage(role: .assistant, content: "", status: .streaming)
        let old = Snapshot(messages: [turn, answer], phase: .idle)
        let waiting = Snapshot(messages: [turn, answer, pick, next], phase: .sending)
        #expect(waiting.events(since: old) == [.firstTokenWait])
        // The words are the card's: he goes on thinking until it has a result.
        let words = ChatMessage(id: next.id, role: .assistant, content: "Right", status: .streaming)
        let answered = Snapshot(messages: [turn, answer, pick, words], phase: .streaming)
        // (`errorCleared` does nothing unless he is in a knot.)
        #expect(answered.events(since: waiting) == [.errorCleared])
        let more = Snapshot(messages: [turn, answer, pick, ChatMessage(id: next.id, role: .assistant, content: "Right.", status: .streaming)], phase: .streaming)
        #expect(more.events(since: answered) == [])
    }

    @Test("A tap that failed and is tried again: the first word undoes the knot")
    func tapRetried() {
        let answer = said("4 mol", .idle)
        let pick = ChatMessage(role: .user, content: "A", coachReply: CoachReplyRef(cardId: "c", turn: 0, choiceId: "a"))
        let next = ChatMessage(role: .assistant, content: "", status: .streaming)
        let failed = Snapshot(messages: [turn, answer, pick], phase: .failed(reason: "No connection", isRetryable: true))
        let again = Snapshot(messages: [turn, answer, pick, next], phase: .sending)
        let words = ChatMessage(id: next.id, role: .assistant, content: "Right", status: .streaming)
        #expect(again.events(since: failed) == [.firstTokenWait])
        #expect(Snapshot(messages: [turn, answer, pick, words], phase: .streaming).events(since: again) == [.errorCleared])
    }

    @Test("Explain more, after a card answered with a tap, is a reply of its own")
    func explainMoreAfterATap() {
        let answer = said("4 mol", .idle), reply = said("Right.", .idle)
        let pick = ChatMessage(role: .user, content: "A", coachReply: CoachReplyRef(cardId: "c", turn: 0, choiceId: "a"))
        let next = ChatMessage(role: .assistant, content: "", status: .streaming)
        let old = Snapshot(messages: [turn, answer, pick, reply], phase: .idle)
        let sent = Snapshot(messages: [turn, answer, pick, reply, next], phase: .sending)
        #expect(sent.events(since: old) == [.messageSent, .firstTokenWait])
        let words = ChatMessage(id: next.id, role: .assistant, content: "In more depth", status: .streaming)
        #expect(Snapshot(messages: [turn, answer, pick, reply, words], phase: .streaming).events(since: sent) == [.streaming(tick: 13)])
    }

    @Test("A safety turn stops him, and nothing moves him in that thread again")
    func safety() {
        let sent = Snapshot(messages: [turn, empty], phase: .sending)
        let early = Snapshot(messages: [turn, said("", support: true)], phase: .sending)
        let words = Snapshot(messages: [turn, said("I'm glad", support: true)], phase: .streaming)
        let end = Snapshot(messages: [turn, said("I'm glad", .idle, support: true)], phase: .idle)
        let later = ChatMessage(role: .user, content: "ok")
        let next = ChatMessage(role: .assistant, content: "", status: .streaming)
        let after = Snapshot(messages: [turn, said("I'm glad", .idle, support: true), later, next], phase: .sending)
        #expect(events([sent, early, words, end, after]) == [[.streamEnded], [], [], []])
        #expect(Snapshot(messages: [turn, empty], phase: .idle, isClosed: true).isQuiet)
    }

    @Test("Opening another thread is not a send")
    func anotherThread() {
        let old = Snapshot(messages: [turn, said("4 mol", .idle)], phase: .idle)
        let other = Snapshot(messages: [ChatMessage(role: .user, content: "Hi"),
                                        ChatMessage(role: .assistant, content: "Hello")], phase: .idle)
        #expect(other.isAnotherThread(than: old))
        #expect(other.events(since: Snapshot()).isEmpty)
        #expect(!old.isAnotherThread(than: Snapshot()))
    }

    @Test("He stands in front of the answer until the commit tap, whenever that comes")
    func commit() {
        let turn = ChatMessage(role: .user, content: "Hi")
        let reply = ChatMessage(role: .assistant, content: "", status: .streaming)
        func shot(_ text: String, _ phase: ChatViewModel.Phase, committing: Bool) -> Snapshot {
            var message = reply
            message.content = text
            message.status = phase == .idle ? .idle : .streaming
            return Snapshot(messages: [turn, message], phase: phase, isCommitting: committing)
        }
        let behind = shot("", .sending, committing: true)
        #expect(behind.events(since: Snapshot()) == [.messageSent, .commitPromptShown])
        #expect(behind.events(since: behind).isEmpty)
        #expect(shot("", .sending, committing: false).events(since: behind) == [.committed, .firstTokenWait])
        #expect(shot("4 mol", .streaming, committing: false).events(since: behind) == [.committed, .streaming(tick: 5)])
        #expect(shot("4 mol", .idle, committing: false).events(since: behind) == [.committed, .streamEnded])
        // What came with the answer behind the line is news at the tap.
        let id = UUID()
        #expect(Snapshot.cardEvents(from: [:], to: [id: CoachCardStateTests.openState()], revealed: id) { _ in true }
                == [.committed, .cardReady(onScreen: true)])
        #expect(Snapshot.cardEvents(from: [:], to: [id: CoachCardStateTests.openState()]) { _ in true }.isEmpty)
    }
}

@Suite("Merc follows the cards")
struct MercCardPipelineTests {
    private let id = UUID()

    private func events(_ old: CoachCardState?, _ new: CoachCardState, onScreen: Bool = true) -> [MercEvent] {
        Snapshot.cardEvents(from: old.map { [id: $0] } ?? [:], to: [id: new]) { _ in onScreen }
    }

    @Test("A question taken up again is asked again, if it is the newest")
    func takenUpAgain() {
        let open = CoachCardStateTests.openState()
        var away = open
        away.dismiss()
        #expect(away.isSetAside)
        #expect(Snapshot.cardEvents(from: [id: away], to: [id: open], newest: id) { _ in false } == [.cardReady(onScreen: true)])
        #expect(Snapshot.cardEvents(from: [id: away], to: [id: open], newest: UUID()) { _ in false } == [])
    }

    /// The open card after `choice` came back as `result`.
    private func answered(_ choice: String, _ result: CoachPick.Result, status: CoachStateEvent.Status,
                          resolution: CoachResolution? = nil) -> CoachCardState {
        var card = CoachCardStateTests.openState()
        _ = card.beginReply(serverMessageId: "m17", choiceId: choice, text: nil, submissionId: "s1")
        card.apply(CoachStateEvent(requestId: "r2", messageId: "m17", cardId: "c17", turn: 1, status: status,
                                   prompt: status == .open ? "How many moles does one make?" : nil,
                                   choices: status == .open ? CoachCardStateTests.card.choices : nil,
                                   token: "t1", step: status == .open ? 2 : nil,
                                   pick: CoachPick(choiceId: choice, result: result), resolution: resolution), reply: "Hm.")
        return card
    }

    private func resolution(by: CoachResolution.Resolver = .student, firstTry: Bool) -> CoachResolution {
        CoachResolution(by: by, outcome: firstTry ? .correct : .explained,
                        answer: .init(correctChoiceId: "b", correctLabel: "Stay the same", why: "Oxygen runs out."),
                        firstTry: firstTry)
    }

    @Test("A card that comes is delivered; one that was there already, or came late, is not")
    func arrival() {
        let open = CoachCardStateTests.openState()
        #expect(events(.pending, open) == [.cardReady(onScreen: true)])
        #expect(events(.pending, open, onScreen: false) == [.cardReady(onScreen: false)])
        #expect(events(nil, open).isEmpty)
        #expect(events(open, open).isEmpty)
        let late = CoachCardState.pending.receiving(CoachCardStateTests.openEvent(), isCurrent: false)!
        #expect(events(.pending, late).isEmpty)
    }

    @Test("A miss tilts his head; not being sure is not a miss")
    func secondQuestion() {
        let open = CoachCardStateTests.openState()
        #expect(events(open, answered("a", .incorrect, status: .open)) == [.wrongAnswer])
        #expect(events(open, answered("unsure", .unsure, status: .open)) == [.notSure])
    }

    @Test("Only a first try is celebrated: a later one gets a nod, and what Merc explained nothing")
    func endings() {
        let open = CoachCardStateTests.openState()
        #expect(events(open, answered("b", .correct, status: .finished, resolution: resolution(firstTry: true))) == [.cardClosed, .firstTryCorrect])
        #expect(events(open, answered("b", .correct, status: .finished, resolution: resolution(firstTry: false))) == [.cardClosed, .laterCorrect])
        #expect(events(open, answered("a", .incorrect, status: .explained, resolution: resolution(firstTry: false))) == [.cardClosed, .wrongAnswer])
        #expect(events(open, answered("a", .incorrect, status: .explained, resolution: resolution(by: .merc, firstTry: false))) == [.cardClosed])
    }

    /// Sol's turn (`RequestedClue`): a structured pick, never the words.
    @Test("The clue belongs to \"I'm not sure\", from when it is on the page until the next answer")
    func requestedClue() {
        func shows(_ card: CoachCardState, after: [ChatMessage] = []) -> Bool {
            RequestedClue.shows(in: [ChatMessage(role: .user, content: "Q"), ChatMessage(role: .assistant, content: "A", coach: card)] + after)
        }
        let clue = answered("unsure", .unsure, status: .open)
        #expect(shows(clue))
        #expect(!shows(CoachCardStateTests.openState()))
        #expect(!shows(answered("a", .incorrect, status: .open)), "a miss is not a request")
        #expect(!shows(answered("unsure", .unsure, status: .explained)), "nothing left to look for")
        var asked = CoachCardStateTests.openState()
        _ = asked.beginReply(serverMessageId: "m17", choiceId: "unsure", text: nil, submissionId: "s1")
        #expect(!shows(asked), "not before it has come")
        var next = clue, away = clue, explained = clue
        explained.applyHelp(CoachHelpReply(text: "Think of pairs.", resolved: false, state: CoachStateEvent(
            requestId: "r3", messageId: "m17", cardId: "c17", turn: 1, status: .open, token: "t2", step: 2)), kind: .explainSimply, turn: 1)
        #expect(explained.help != nil && !shows(explained), "Merc is explaining")
        _ = next.beginReply(serverMessageId: "m17", choiceId: "b", text: nil, submissionId: "s2")
        away.dismiss()
        #expect(!shows(next) && !shows(away))
        // A newer card has the page.
        #expect(!shows(clue, after: [ChatMessage(role: .assistant, content: "B", coach: CoachCardStateTests.openState())]))
        #expect(!RequestedClue.shows(in: [ChatMessage(role: .user, content: "I'm not sure, give me a hint")]))
    }

    @Test("Who said a reply is stored with it, unless it was Merc, and never beside the help card")
    func speaker() {
        var reply = ChatMessage(role: .assistant, content: "The other side.")
        #expect(reply.speaker == .merc && reply.storedMeta == nil)
        reply.helper = .mars
        #expect(reply.speaker == .mars && MessageMeta.decode(reply.storedMeta)?.helper == "mars")
        reply.needsSupport = true
        #expect(reply.speaker == .merc && MessageMeta.decode(reply.storedMeta)?.helper == nil)
        #expect(MessageMeta.decode(Data(#"{"v":1,"support":true}"#.utf8))?.helper == nil, "stored before there was a cast")
    }

    @Test("Beside a reply stands whoever said it; an empty debate is Mars's; help lines are Merc's")
    func standing() {
        var his = ChatMessage(role: .assistant, content: "The other side."), student = ChatMessage(role: .user, content: "Q")
        his.helper = .mars
        student.helper = nil
        let old = ChatMessage(role: .assistant, content: "Before there was a cast.")
        func who(_ messages: [ChatMessage], _ task: CastTask = .debate, quiet: Bool = false) -> CastMember {
            ChatCast.performer(in: messages, task: task, isQuiet: quiet)
        }
        #expect(who([]) == .mars && who([], .general) == .merc)
        #expect(who([student, his]) == .mars && who([student, his, student]) == .mars)
        #expect(who([student, old]) == .merc)
        #expect(who([student, old, student, his]) == .mars)
        #expect(who([student, his], quiet: true) == .merc)
        #expect(who([student, ChatMessage(role: .assistant, content: "A", coach: answered("unsure", .unsure, status: .open))], .general) == .sol)
    }

    @Test("Mina has the lessons that are one evidence task, and no other")
    func lessons() {
        #expect(["u6_l5", "u7_l2", "b5_l1"].allSatisfy { LessonCast.performer(lessonId: $0) == .mina })
        #expect(["u1_l1", "u1_l3", "u6_l1", "b1_l1", ""].allSatisfy { LessonCast.performer(lessonId: $0) == .merc })
    }

    /// "Move on", the help card's Close, or a new question: he stops asking.
    @Test("A question put away is over")
    func putAway() {
        let open = CoachCardStateTests.openState()
        var dismissed = open, released = open
        dismissed.dismiss()
        released.release()
        #expect(dismissed != open && released != open)
        for away in [dismissed, released] {
            #expect(events(open, away) == [.cardClosed])
            #expect(events(away, away).isEmpty)
        }
    }
}

@Suite("Merc follows practice")
struct MercPracticePipelineTests {
    private func item(_ id: String = "i1") -> PracticeItemState {
        PracticeItemState(item: PracticeItem(
            itemToken: "sealed-\(id)", itemId: id, origin: "practice", responseType: .singleChoice, question: "How much?",
            choices: [CoachChoice(id: "a", label: "3 mol"), CoachChoice(id: "b", label: "4 mol")]))
    }

    private func graded(_ outcome: PracticeGradeResult.Outcome, eligible: Bool = true, checked: Bool = false) -> PracticeItemState {
        var state = item()
        state.selectedChoiceId = "b"
        _ = state.beginSubmit(newId: "s1")
        state.applyGrade(PracticeGradeResult(submissionId: "s1", itemId: "i1", outcome: outcome, explanation: "2 × 2 = 4.",
                                             eligible: eligible, checked: checked))
        return state
    }

    @Test("A clue is still Sol's when the reply to it doesn't get through")
    func practiceClueAfterAFailedReply() {
        func question(_ turn: Int) -> PracticeFeedback {
            PracticeFeedback(verdict: nil, question: "How much H₂?", workedExplanation: nil, token: "f", status: .open, turn: turn)
        }
        var state = graded(.incorrect)
        _ = state.beginFeedback(reply: nil)
        state.applyFeedback(question(1))
        #expect(!RequestedClue.shows(in: state))
        // "I'm not sure" that never arrived asked for nothing yet.
        _ = state.beginFeedback(reply: .choice(CoachChoice.unsureId))
        state.feedbackRequestFailed()
        #expect(!RequestedClue.shows(in: state))

        _ = state.beginFeedback(reply: .choice(CoachChoice.unsureId))
        state.applyFeedback(question(2))
        #expect(RequestedClue.shows(in: state))
        _ = state.beginFeedback(reply: .text("6"))
        #expect(!RequestedClue.shows(in: state))
        state.feedbackRequestFailed()
        #expect(RequestedClue.shows(in: state))
        _ = state.beginFeedback(reply: .text("6"))
        state.applyFeedback(question(3))
        #expect(!RequestedClue.shows(in: state))
    }

    @Test("The page goes to a verdict, and to each of Merc's questions as it comes in")
    func whatComesIntoView() {
        #expect(PracticeScroll.asked(item()) == nil && PracticeScroll.page(nil) == nil)
        var missed = graded(.incorrect)
        #expect(PracticeScroll.page(missed) != PracticeScroll.page(item()) && PracticeScroll.asked(missed) == nil)
        func question(_ turn: Int, _ status: PracticeFeedback.Status = .open) -> PracticeFeedback {
            PracticeFeedback(verdict: "Not quite.", question: status == .open ? "How much H₂?" : nil, workedExplanation: nil, token: "f", status: status, turn: turn)
        }
        _ = missed.beginFeedback(reply: nil)
        missed.applyFeedback(question(1))
        let first = PracticeScroll.asked(missed)
        #expect(first != nil)
        _ = missed.beginFeedback(reply: .text("6"))
        missed.applyFeedback(question(2))
        #expect(PracticeScroll.asked(missed) != nil && PracticeScroll.asked(missed) != first)
        _ = missed.beginFeedback(reply: .text("4"))
        missed.applyFeedback(question(3, .finished))
        #expect(PracticeScroll.asked(missed) == nil)
        // What doesn't fit is read from its top.
        #expect(PracticeScroll.anchor(toTop: false, height: 300, page: 580) == nil)
        #expect(PracticeScroll.anchor(toTop: false, height: 700, page: 580) == .top)
        #expect(PracticeScroll.anchor(toTop: true, height: 300, page: 580) == .top)
    }

    @Test("A verdict that was there before doesn't move the page, and the student's hand comes first")
    @MainActor
    func whoMovesThePage() {
        let parts = PracticeParts()
        // Answered on the page.
        #expect(!parts.opens("i1", isGraded: false))
        #expect(parts.opens("i1", isGraded: true) && parts.follows == "i1" && !parts.studentMoved)
        // The page is redrawn: nothing new, but Merc's question may still come.
        #expect(!parts.opens("i1", isGraded: true) && parts.follows == "i1")
        // A test's problems, graded together and opened one by one after it.
        #expect(!parts.opens("i2", isGraded: true) && parts.follows == nil)
        #expect(!parts.opens("i1", isGraded: true) && parts.follows == nil)
        // A test handed in from its last problem opens at its first.
        #expect(!parts.opens("i3", isGraded: false))
        #expect(!parts.opens("i1", isGraded: true) && parts.follows == nil)
        // Moved before the answer went in: that is over.
        #expect(!parts.opens("i4", isGraded: false))
        parts.scrolls(true); parts.scrolls(false)
        #expect(parts.studentMoved)
        #expect(parts.opens("i4", isGraded: true) && !parts.studentMoved)
        // Still being moved as the verdict comes: theirs, also once it stops.
        #expect(!parts.opens("i5", isGraded: false))
        parts.scrolls(true)
        #expect(parts.opens("i5", isGraded: true) && parts.studentMoved)
        parts.scrolls(false)
        #expect(parts.studentMoved)
        // Until they send a reply.
        parts.follow("i5")
        #expect(!parts.studentMoved && parts.follows == "i5")
    }

    @Test("The lens is out only while the relay checks, and its end is no verdict")
    func audit() {
        var checking = item()
        checking.setBeingChecked(true)
        #expect(MercPracticeEvents.events(from: item(), to: checking) == [.auditStarted])
        #expect(MercPracticeEvents.events(from: checking, to: item()) == [.auditEnded])
    }

    @Test("A right first answer flares, a later one gets a nod, a miss tilts, an ungraded one does nothing")
    func grades() {
        #expect(MercPracticeEvents.events(from: item(), to: graded(.correct)) == [.firstTryCorrect])
        #expect(MercPracticeEvents.events(from: item(), to: graded(.correct, eligible: false)) == [.laterCorrect])
        #expect(MercPracticeEvents.events(from: item(), to: graded(.incorrect)) == [.wrongAnswer])
        #expect(MercPracticeEvents.events(from: item(), to: graded(.unclear(reason: nil, message: nil))).isEmpty)
    }

    @Test("The seal goes on what passed, when it comes on the page")
    func seal() {
        #expect(MercPracticeEvents.events(from: item(), to: graded(.correct, checked: true)) == [.firstTryCorrect, .auditPassed])
        let missed = graded(.incorrect, checked: true)
        #expect(MercPracticeEvents.events(from: item(), to: missed) == [.wrongAnswer])
        var shown = missed
        shown.showExplanation()
        #expect(MercPracticeEvents.events(from: missed, to: shown) == [.auditPassed])
        var unchecked = graded(.incorrect)
        unchecked.showExplanation()
        #expect(MercPracticeEvents.events(from: graded(.incorrect), to: unchecked).isEmpty)
    }

    @Test("Another question, or going back to an answered one, is no event")
    func otherItem() {
        #expect(MercPracticeEvents.events(from: item("i0"), to: graded(.correct, checked: true)).isEmpty)
    }
}

@Suite("The room Merc has in a chat")
struct MercRoomTests {
    private func said(_ role: ChatMessage.Role) -> ChatMessage { ChatMessage(role: role, content: "Hi") }

    @Test("Every part fits its place whole: nothing on the page moves or shrinks for him")
    func rooms() {
        for role in [MercRole.thinking, .writing, .asking] { #expect(MercStageSize.home.height >= MercSpec.size(role).target) }
        #expect(MercStageSize.card.height >= MercSpec.size(.correct).target)
        #expect(MercStageSize.verdict(isCorrect: true).height >= MercSpec.size(.correct).target)
        #expect(MercStageSize.verdict(isCorrect: false).height >= MercSpec.size(.asking).target)
        #expect(MercStageSize.badge.range.contains(MercStageSize.badge.target))
    }

    @Test("On white everyone's place beside a reply holds them whole, and the room over it keeps them off the student's bubble")
    func whitePlaces() {
        for member in CastMember.allCases {
            let place = MercStageSize.home(member, isWhite: true), size = MercSpec.besideReply(member)
            #expect(place.height >= size)
            // The line is as tall as the face in it, and turns are 8 or more apart.
            let over = MercStageSize.overReply(member, isWhite: true) + MercStageSize.badge.range.lowerBound + 8
            #expect(over > size, "\(member)")
            // What he holds ends before his name: 8 further on.
            #expect(place.width / 2 + 8 > size * 0.45, "\(member)")
            // The least he is drawn at is less than he is.
            #expect(MercStageSize.least < size)
        }
        #expect(MercStageSize.least == 44)
    }

    @Test("In the old look, and on the Mac, every place and the room over it are what they were")
    func nightPlaces() {
        for member in CastMember.allCases {
            #expect(MercStageSize.home(member, isWhite: false) == CGSize(width: 36, height: 60))
            #expect(MercStageSize.overReply(member, isWhite: false) == 26)
            #expect(MercStageSize.fit(.home, isWhite: false) == .part, "his part sets his size")
        }
        // Merc's own place is the same in both.
        #expect(MercStageSize.home(.merc, isWhite: true) == MercStageSize.home(.merc, isWhite: false))
        #expect(MercStageSize.overReply(.merc, isWhite: true) == 26)
    }

    @Test("Only a reply with no bubble of the student's above it keeps room, and it keeps it for good")
    @MainActor
    func overReplies() {
        let thread = [said(.assistant), said(.user), said(.assistant), said(.assistant), said(.user), said(.assistant)]
        let rooms = MessageListView.repliesWithMercRoom(thread, covered: [])
        #expect(rooms == [thread[0].id, thread[3].id])
        // More of the thread changes nothing that is already on the page.
        let longer = thread + [said(.user), said(.assistant)]
        #expect(MessageListView.repliesWithMercRoom(longer, covered: []) == rooms)
    }

    @Test("On white every reply on the page keeps it, so he stands clear of the student's bubble")
    @MainActor
    func overEveryReply() {
        let thread = [said(.assistant), said(.user), said(.assistant), said(.user), said(.assistant)]
        let rooms = MessageListView.repliesWithMercRoom(thread, covered: [thread[4].id], all: true)
        #expect(rooms == [thread[0].id, thread[2].id])
    }
}
