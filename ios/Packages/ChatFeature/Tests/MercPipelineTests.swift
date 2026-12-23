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
        #expect(Snapshot(messages: [turn, answer, pick, next], phase: .sending).events(since: old) == [.firstTokenWait])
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
                == [.cardReady(onScreen: true)])
        #expect(Snapshot.cardEvents(from: [:], to: [id: CoachCardStateTests.openState()]) { _ in true }.isEmpty)
    }
}

@Suite("Merc follows the cards")
struct MercCardPipelineTests {
    private let id = UUID()

    private func events(_ old: CoachCardState?, _ new: CoachCardState, onScreen: Bool = true) -> [MercEvent] {
        Snapshot.cardEvents(from: old.map { [id: $0] } ?? [:], to: [id: new]) { _ in onScreen }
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

    @Test("Only a first try is celebrated, and never what Merc explained")
    func endings() {
        let open = CoachCardStateTests.openState()
        #expect(events(open, answered("b", .correct, status: .finished, resolution: resolution(firstTry: true))) == [.firstTryCorrect])
        #expect(events(open, answered("b", .correct, status: .finished, resolution: resolution(firstTry: false))).isEmpty)
        #expect(events(open, answered("a", .incorrect, status: .explained, resolution: resolution(firstTry: false))) == [.wrongAnswer])
        #expect(events(open, answered("a", .incorrect, status: .explained, resolution: resolution(by: .merc, firstTry: false))).isEmpty)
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

    @Test("The lens is out only while the relay checks, and its end is no verdict")
    func audit() {
        var checking = item()
        checking.setBeingChecked(true)
        #expect(MercPracticeEvents.events(from: item(), to: checking) == [.auditStarted])
        #expect(MercPracticeEvents.events(from: checking, to: item()) == [.auditEnded])
    }

    @Test("A right first answer flares, a miss tilts, an ungraded one does neither")
    func grades() {
        #expect(MercPracticeEvents.events(from: item(), to: graded(.correct)) == [.firstTryCorrect])
        #expect(MercPracticeEvents.events(from: item(), to: graded(.correct, eligible: false)).isEmpty)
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
