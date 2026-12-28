import Testing
import CoreGraphics
import Foundation
import NetworkingKit
@testable import ChatFeature
import PersistenceKit

// R2 fixes section 6 item 2: the iPhone's Ask chat.

/// A list 540 pt tall over a thread `thread` pt tall.
private func layout(offset: CGFloat = 0, thread: CGFloat, room: CGFloat = 0, viewport: CGFloat = 540) -> MessageListGeometry {
    MessageListGeometry(contentMinY: -offset, contentHeight: thread + room, viewportHeight: viewport)
}

private func policy(offset: CGFloat = 0, thread: CGFloat, room: CGFloat = 0, sent: Bool = true, viewport: CGFloat = 540) -> AskScrollPolicy {
    var policy = AskScrollPolicy()
    if sent { _ = policy.sent() }
    _ = policy.geometryChanged(layout(offset: offset, thread: thread, room: room, viewport: viewport), roomBelow: room)
    return policy
}

private func lead(_ top: CGFloat, height: CGFloat = 170) -> CGRect { CGRect(x: 0, y: top, width: 361, height: height) }

@Suite("AskScrollPolicy (R2 fixes section 6)")
struct AskScrollPolicyTests {
    @Test("A send puts the message at the top; the stream moves nothing")
    func sendAnchors() {
        var policy = AskScrollPolicy()
        #expect(policy.sent() == .showTurn(animated: true))
        // The reply grows into the room under it: the height stays.
        for thread in stride(from: CGFloat(100), through: 540, by: 110) {
            let moved = policy.geometryChanged(layout(thread: thread, room: 540 - thread), roomBelow: 540 - thread)
            #expect(!moved)
        }
        // And past the reading area.
        let moved = policy.geometryChanged(layout(thread: 900), roomBelow: 0)
        #expect(!moved)
        #expect(policy.news == nil)
    }

    @Test("A card whose first option is in view scrolls nothing; one below the fold is revealed")
    func cardArrives() {
        var policy = policy(thread: 500, room: 40)
        #expect(policy.cardChanged(.lead, frame: lead(300)) == .none)
        #expect(policy.cardChanged(.lead, frame: lead(420)) == .reveal(.lead, fromTop: false))
        // Taller than the reading area (the largest text): from its top.
        #expect(policy.cardChanged(.lead, frame: lead(420, height: 700)) == .reveal(.lead, fromTop: true))
        #expect(policy.news == nil)
    }

    @Test("White: a card that comes cut off at its last row moves up to show it, never pushing the reply's first line off")
    func wholeCard() {
        // `CGRect` of the open card: a 540 pt list, its last row under the fold.
        let whole = lead(230, height: 332)
        var short = policy(thread: 540)
        _ = short.geometryChanged(MessageListGeometry(contentHeight: 580, viewportHeight: 540, latestMessageMinY: 90), roomBelow: 0)
        #expect(short.cardChanged(.lead, frame: lead(230), whole: whole) == .reveal(.whole, fromTop: false))
        #expect(short.cardChanged(.lead, frame: lead(230), whole: lead(180, height: 332)) == .none, "all of it shows")
        #expect(short.cardChanged(.lead, frame: lead(230)) == .none, "at night nothing says how tall it is")

        var long = policy(thread: 700)
        _ = long.geometryChanged(MessageListGeometry(contentHeight: 760, viewportHeight: 540, latestMessageMinY: 30), roomBelow: 0)
        #expect(long.cardChanged(.lead, frame: lead(230), whole: whole) == .none, "the reply is still being read")
        #expect(long.cardChanged(.lead, frame: lead(420), whole: lead(420, height: 332)) == .reveal(.lead, fromTop: false))
        #expect(long.news == nil)
    }

    @Test("White: help on the card keeps the question and the last row in view together, where both fit")
    func helpKeepsTheLastRow() {
        var policy = policy(thread: 900)
        _ = policy.geometryChanged(MessageListGeometry(contentHeight: 900, viewportHeight: 540, latestMessageMinY: 20), roomBelow: 0)
        policy.usedCard()
        let help = lead(400, height: 100)
        #expect(policy.cardChanged(.outcome, frame: help, whole: lead(120, height: 430)) == .reveal(.whole, fromTop: false))
        // Too tall for that: only the help, as before.
        #expect(policy.cardChanged(.outcome, frame: lead(500, height: 100), whole: lead(120, height: 530))
            == .reveal(.outcome, fromTop: false))
        // The next send is another turn: the reply comes first again.
        _ = policy.sent()
        #expect(policy.cardChanged(.lead, frame: lead(230), whole: lead(230, height: 332)) == .none)
    }

    @Test("White: the pill shows the whole question where it fits, and never moves a student who is away")
    func pillShowsTheWholeCard() {
        var asked = policy(offset: 300, thread: 1_400)
        asked.studentScrolling(true)
        asked.studentScrolling(false)
        #expect(asked.cardChanged(.lead, frame: lead(800), whole: lead(800, height: 332)) == .none)
        #expect(asked.news == .asked)
        #expect(asked.pillTapped(lead: lead(800), whole: lead(800, height: 332)) == .reveal(.whole, fromTop: false))
        var tall = asked
        tall.studentScrolling(true)
        tall.studentScrolling(false)
        _ = tall.cardChanged(.lead, frame: lead(800))
        #expect(tall.pillTapped(lead: lead(800), whole: lead(800, height: 530)) == .reveal(.lead, fromTop: false))
    }

    @Test("A student who scrolled away isn't moved: the pill says what arrived, until it is in view")
    func awayGetsAPill() {
        var policy = policy(offset: 300, thread: 1_400)
        policy.studentScrolling(true)
        policy.studentScrolling(false)
        #expect(policy.isAway)
        policy.replyFinished(top: 700)
        #expect(policy.news == .replied && policy.showsPill)
        let action = policy.cardChanged(.lead, frame: lead(800))
        #expect(action == .none)
        #expect(policy.news?.label == "Merc asked a question")
        policy.noteSeen(lead: lead(800), replyTop: 100)
        #expect(policy.news == .asked, "the question itself isn't in view yet")
        policy.noteSeen(lead: lead(200), replyTop: 100)
        #expect(!policy.showsPill)
    }

    @Test("No pill for a scroll alone, for a reply whose first line was seen, or for one read at its end")
    func noPillWithoutNews() {
        var reading = policy(offset: 100, thread: 1_400)
        reading.studentScrolling(true)
        reading.studentScrolling(false)
        #expect(!reading.showsPill)
        reading.replyFinished(top: -80)
        #expect(!reading.showsPill)
        var atEnd = policy(offset: 860, thread: 1_400)
        atEnd.studentScrolling(true)
        atEnd.studentScrolling(false)
        #expect(!atEnd.isAway)
    }

    @Test("The pill goes to the question, or back to the turn")
    func pillTap() {
        var asked = policy(offset: 300, thread: 1_400)
        asked.studentScrolling(true)
        asked.studentScrolling(false)
        _ = asked.cardChanged(.lead, frame: lead(800))
        #expect(asked.pillTapped(lead: lead(800)) == .reveal(.lead, fromTop: false))
        #expect(!asked.showsPill && !asked.isAway)

        var replied = policy(offset: 300, thread: 1_400)
        replied.studentScrolling(true)
        replied.studentScrolling(false)
        replied.replyFinished(top: 700)
        #expect(replied.pillTapped(lead: nil) == .showTurn(animated: true))
    }

    @Test("The keyboard: an end that was in view stays in view; when it goes the sent message is at the top again")
    func keyboard() {
        var policy = policy(offset: 200, thread: 640, room: 100)
        let up = policy.geometryChanged(layout(offset: 200, thread: 640, room: 0, viewport: 250), roomBelow: 0)
        #expect(up)
        #expect(policy.settle() == .keepEndInView)
        let down = policy.geometryChanged(layout(offset: 390, thread: 640, room: 100), roomBelow: 100)
        #expect(down)
        #expect(policy.settle() == .showTurn(animated: false))
    }

    @Test("Never left past the end")
    func pastTheEnd() {
        var policy = policy(offset: 500, thread: 900, sent: false)
        let shrank = policy.geometryChanged(layout(offset: 500, thread: 700), roomBelow: 0)
        #expect(shrank)
        #expect(policy.settle() == .scrollToEnd)
    }

    @Test("Help that comes before the reply stays in view while the reply grows, until the student scrolls")
    func supportStays() {
        var policy = policy(thread: 480, room: 60)
        policy.supportArrived()
        #expect(!policy.restsAtTurn)
        let fits = policy.supportMoved(to: CGRect(x: 0, y: 130, width: 361, height: 400))
        #expect(!fits, "all of it shows")
        let pushed = policy.supportMoved(to: CGRect(x: 0, y: 156, width: 361, height: 400))
        #expect(pushed)
        #expect(policy.supportPlace == .showSupport(fromTop: false))
        policy.studentScrolling(true)
        policy.studentScrolling(false)
        let again = policy.supportMoved(to: CGRect(x: 0, y: 500, width: 361, height: 400))
        #expect(!again, "the student has the list now")
        // It ends below what they are reading: the pill goes to the help.
        _ = policy.geometryChanged(layout(thread: 900), roomBelow: 0)
        policy.replyFinished(top: 60)
        #expect(policy.showsPill)
        #expect(policy.pillTapped(lead: nil) == .showSupport(fromTop: false))
        #expect(policy.holdsSupport)
    }

    @Test("The keyboard brings a held help card back, never the sent message; the next send lets it go")
    func supportAndKeyboard() {
        var policy = policy(offset: 300, thread: 760, viewport: 330)
        policy.supportArrived()
        _ = policy.supportMoved(to: CGRect(x: 0, y: 0, width: 361, height: 400))
        #expect(policy.supportPlace == .none, "taller than the list, and at its top")
        let up = policy.geometryChanged(layout(offset: 260, thread: 760, viewport: 200), roomBelow: 0)
        #expect(up)
        #expect(policy.settle() == .none, "still there")
        _ = policy.supportMoved(to: CGRect(x: 0, y: 40, width: 361, height: 400))
        #expect(policy.settle() == .showSupport(fromTop: true))
        _ = policy.sent()
        #expect(!policy.holdsSupport && policy.supportPlace == .none)
    }

    @Test("Typing an answer: the question that was in view comes back over the keyboard")
    func keyboardKeepsTheQuestion() {
        func typing(_ frame: CGRect, thread: CGFloat = 1_200, viewport: CGFloat = 240) -> AskScrollPolicy.Action {
            var policy = policy(offset: 100, thread: thread, viewport: 505)
            _ = policy.geometryChanged(layout(offset: 100, thread: thread, viewport: viewport), roomBelow: 0, lead: frame)
            return policy.settle(lead: frame)
        }
        #expect(typing(lead(335)) == .reveal(.lead, fromTop: false))
        #expect(typing(lead(200, height: 300)) == .reveal(.lead, fromTop: true), "taller than what is left")
        #expect(typing(lead(600)) != .reveal(.lead, fromTop: false), "it wasn't in view")
        // The end was in view too, and both don't fit: the question wins.
        #expect(typing(lead(200), thread: 600) == .reveal(.lead, fromTop: false))
        #expect(typing(lead(200), thread: 520) == .keepEndInView, "both fit")
    }

    @Test("Help asked for on the card comes into view, also after a scroll")
    func helpAfterAScroll() {
        var policy = policy(offset: 300, thread: 1_045)
        policy.studentScrolling(true)
        policy.studentScrolling(false)
        #expect(policy.isAway)
        policy.usedCard()
        #expect(policy.cardChanged(.outcome, frame: lead(480, height: 135)) == .reveal(.outcome, fromTop: false))
    }

    @Test("A question under a long answer is scrolled to; the pill is only for a student who scrolled away")
    func farQuestion() {
        var untouched = policy(thread: 1_400)
        #expect(untouched.cardChanged(.lead, frame: lead(700)) == .reveal(.lead, fromTop: false))
        #expect(!untouched.showsPill && !untouched.restsAtTurn)
        var away = policy(thread: 1_400)
        away.studentScrolling(true)
        away.studentScrolling(false)
        #expect(away.cardChanged(.lead, frame: lead(700)) == .none)
        #expect(away.showsPill && away.news == .asked)
        #expect(away.pillTapped(lead: lead(700)) == .reveal(.lead, fromTop: false))
    }
}

@Suite("CardArrival and CoachCardCover")
struct CardArrivalTests {
    private let id = UUID()
    private func card(turn: Int = 0) -> CoachCardPayload {
        CoachCardPayload(cardId: "c", turn: turn, kind: .singleChoice, prompt: "Which?",
                         choices: [CoachChoice(id: "a", label: "One"), CoachChoice(id: "b", label: "Two")])
    }
    private func arrival(_ old: CoachCardState?, _ new: CoachCardState) -> MercAsksCard.Part? {
        CardArrival(from: old.map { [id: $0] } ?? [:], to: [id: new])?.part
    }
    private func answered(_ status: CoachStateEvent.Status, turn: Int, resolution: CoachResolution? = nil,
                          pick: CoachPick, prompt: String? = nil) -> CoachStateEvent {
        CoachStateEvent(requestId: nil, messageId: nil, cardId: "c", turn: turn, status: status, prompt: prompt,
                        choices: prompt == nil ? nil : card().choices, token: "t\(turn)", pick: pick, resolution: resolution)
    }

    @Test("A question, a second question and an ending are news; a card that came with its thread isn't")
    func parts() {
        let open = CoachCardState(status: .open, card: card(), token: "t")
        #expect(arrival(.pending, open) == .lead)
        #expect(arrival(nil, open) == nil)
        var sent = open
        _ = sent.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        #expect(arrival(open, sent) == nil)
        var second = sent
        second.apply(answered(.open, turn: 1, pick: CoachPick(choiceId: "a", result: .incorrect), prompt: "Smaller?"), reply: "No.")
        #expect(arrival(sent, second) == .lead)
        var over = sent
        over.replyEnded()
        #expect(arrival(sent, over) == .outcome)
    }

    @Test("A question that waited behind the commit line is news when the tap shows it, once")
    func revealed() {
        let open = CoachCardState(status: .open, card: card(), token: "t")
        #expect(CardArrival(from: [:], to: [id: open], revealed: id)?.part == .lead)
        #expect(CardArrival(from: [id: open], to: [id: open], revealed: id) == nil)
        #expect(CardArrival(from: [:], to: [id: open], revealed: UUID()) == nil, "another reply's tap")
        #expect(CardArrival(from: [:], to: [id: .pending], revealed: id) == nil)
        #expect(CardArrival(from: [id: .pending], to: [id: open], revealed: id)?.part == .lead, "it came after the tap")
    }

    @Test("Achievement rows wait for the reply to end, and are never under a reply that brought help")
    @MainActor
    func earnedRows() {
        let waiting = [Achievement(id: "effort.ownAnswer.1", title: "Your own answer", detail: "You did it.", symbol: "pencil")]
        var reply = ChatMessage(role: .assistant, content: "4 mol")
        #expect(MessageListView.earnedRows(phase: .idle, latest: reply, waiting: waiting) == waiting)
        #expect(MessageListView.earnedRows(phase: .streaming, latest: reply, waiting: waiting).isEmpty)
        reply.needsSupport = true
        #expect(MessageListView.earnedRows(phase: .idle, latest: reply, waiting: waiting).isEmpty)
    }

    @Test("A tapped option and its reply are covered by the card that shows them; words and failures never are")
    func cover() {
        let ref = CoachReplyRef(cardId: "c", turn: 0, choiceId: "a")
        var state = CoachCardState(status: .open, card: card(), token: "t")
        _ = state.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        var answer = ChatMessage(role: .assistant, content: "4 mol")
        answer.coach = state
        var tap = ChatMessage(role: .user, content: "One")
        tap.coachReply = ref
        var reply = ChatMessage(role: .assistant, content: "", status: .streaming)
        func hidden(_ shows: Bool = true) -> Set<UUID> {
            CoachCardCover.hidden(in: [answer, tap, reply]) { _ in shows }
        }
        #expect(hidden() == [tap.id, reply.id])
        #expect(hidden(false).isEmpty, "a folded card shows nothing of it")
        reply.status = .failed(reason: "The connection dropped.")
        #expect(hidden().isEmpty)
        reply.status = .idle
        reply.content = "Not that one."
        state.apply(answered(.open, turn: 1, pick: CoachPick(choiceId: "a", result: .incorrect), prompt: "Smaller?"),
                    reply: "Not that one.")
        answer.coach = state
        #expect(hidden() == [tap.id, reply.id])
        reply.content = "Something else entirely."
        #expect(hidden().isEmpty, "the card doesn't say this")
        reply.content = "Not that one."
        reply.needsSupport = true
        #expect(hidden().isEmpty, "never hide a reply with the help card")
        reply.needsSupport = false
        tap.coachReply = CoachReplyRef(cardId: "c", turn: 0, choiceId: nil)
        #expect(hidden().isEmpty, "the student's own words stay")
    }

    @Test("VoiceOver: a tapped answer's result is announced once, by the card")
    func once() {
        let reply = ChatMessage(role: .assistant, content: "Not that one.")
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: reply, mayAskAgain: true,
                                                  cardSaysIt: true) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: reply) == "Merc replied.")
        var state = CoachCardState(status: .open, card: card(), token: "t")
        _ = state.beginReply(serverMessageId: "m", choiceId: "a", text: nil, submissionId: "s")
        var over = state
        over.replyEnded()
        #expect(ChatAnnouncement.quietEnd(from: [id: state], to: [id: over]) == "Merc replied.")
        #expect(ChatAnnouncement.quietEnd(from: [id: state], to: [id: state]) == nil)
    }
}
