import DesignSystem
import Foundation
import NetworkingKit
import OSLog
import SwiftUI

// How the chat and practice tell Merc what is really going on
// (docs/r2-fixes/MOTION.md): two readings of the same state in, `MercEvent`s
// out. Pure, so the rules are unit-tested; the views only send the result.

/// The chat's pipeline, as far as Merc is concerned.
struct MercChatSnapshot: Equatable {
    var threadId: UUID?
    var phase: ChatViewModel.Phase = .idle
    /// The latest message when it is Merc's, and how much of it has arrived.
    var replyId: UUID?
    var textCount = 0
    var turnId: UUID?
    /// The latest turn is a tapped option: its card shows it, no bubble does.
    var isTap = false
    /// The thread has a help card, or is closed: Merc keeps still in it.
    var isQuiet = false
    /// The latest reply's card is on the page.
    var hasCard = false
    /// The commit line stands in the reply's place.
    var isCommitting = false

    init() {}

    init(messages: [ChatMessage], phase: ChatViewModel.Phase, isClosed: Bool = false, isCommitting: Bool = false) {
        self.isCommitting = isCommitting
        threadId = messages.first?.id
        self.phase = phase
        if let last = messages.last, last.role == .assistant {
            replyId = last.id
            textCount = last.content.utf8.count
            hasCard = last.coach?.status == .open
        }
        let turn = messages.last { $0.role == .user }
        turnId = turn?.id
        // The tap this reply answers, not one further up: "Explain more" after
        // it has no turn of its own.
        isTap = turn?.coachReply?.choiceId != nil && messages.suffix(2).contains { $0.id == turn?.id }
        isQuiet = Self.isQuiet(messages) || isClosed
    }

    static func isQuiet(_ messages: [ChatMessage]) -> Bool { messages.contains(where: \.needsSupport) }

    /// Another thread took this one's place (New chat, History, a mode).
    func isAnotherThread(than old: MercChatSnapshot) -> Bool { old.threadId != nil && old.threadId != threadId }

    private var isInFlight: Bool { phase == .sending || phase == .streaming }

    /// What happened between `old` and this. The card's own events come from
    /// the list, which knows whether it is in view (`cardEvents`).
    func events(since old: MercChatSnapshot) -> [MercEvent] {
        // Nothing moves on a safety turn, nor in its thread afterwards.
        guard !isQuiet else { return old.isQuiet || !old.isInFlight ? [] : [.streamEnded] }
        var events: [MercEvent] = []
        if isInFlight, replyId != old.replyId {
            // A tap answers on the card. Retry asks again: nothing new left the
            // composer. "Explain more" has no turn of its own, and is a send.
            let isRetry = turnId == old.turnId && old.phase != .idle
            if !isTap, !isRetry { events.append(.messageSent) }
            if textCount == 0, !isCommitting { events.append(.firstTokenWait) }
        }
        if isCommitting, !old.isCommitting || replyId != old.replyId { events.append(.commitPromptShown) }
        if old.isCommitting, !isCommitting {
            events.append(.committed)
            // Tapped before a word had come.
            if isInFlight, replyId == old.replyId, textCount == 0 { events.append(.firstTokenWait) }
        }
        // The words after a tap are on the card, not in a reply he leans over:
        // he goes on thinking until the result is in.
        if phase == .streaming, !isTap, textCount > 0, textCount != old.textCount || old.phase != .streaming || replyId != old.replyId {
            events.append(.streaming(tick: textCount))
        }
        // They do untie the knot a failed try left.
        if phase == .streaming, isTap, textCount > 0, old.textCount == 0 || replyId != old.replyId { events.append(.errorCleared) }
        if !isInFlight, old.isInFlight {
            // The knot belongs to Try again; Stop is not an error.
            if case .failed(let reason, true) = phase, reason != ChatViewModel.stoppedReason {
                events.append(.errorShown)
            } else {
                events.append(.streamEnded)
            }
        }
        return events
    }

    /// What became of the cards. `isOnScreen`: whether a card that just came
    /// is in view (or will be, once the list has moved).
    /// `revealed`: the reply the commit tap just showed; its card is news then.
    /// The tap itself comes first, or the card would come to someone still
    /// standing in front of the answer. `events` says it too, from another
    /// view, and which of the two goes first depends on the iOS version; the
    /// second one changes nothing.
    /// `newest`: the last reply with a card, the only one he stands by.
    static func cardEvents(from old: [UUID: CoachCardState], to new: [UUID: CoachCardState],
                           revealed: UUID? = nil, newest: UUID? = nil, isOnScreen: (UUID) -> Bool) -> [MercEvent] {
        // Put away, without a result. First: another card may come in the
        // same update.
        let putAway = new.contains { id, card in
            guard let before = old[id], !before.isInvalidated, !before.isClosed else { return false }
            guard before.status == .open || before.status == .awaitingReply else { return false }
            return card.isInvalidated || card.status == .dismissed || card.status == .released || card.status == .inactive
        }
        return (putAway ? [.cardClosed] : []) + new.flatMap { id, card -> [MercEvent] in
            if old[id] == nil, id == revealed, card.status == .open { return [.committed, .cardReady(onScreen: isOnScreen(id))] }
            guard let before = old[id], before != card, !card.isInvalidated else { return [] }
            if card.isClosed {
                guard !before.isClosed else { return [] }
                // Over first, so he rests as someone who isn't waiting.
                guard card.resolution?.by != .merc else { return [.cardClosed] }
                if card.resolution?.firstTry == true { return [.cardClosed, .firstTryCorrect] }
                switch lastResult(card) {
                case .correct?: return [.cardClosed, .laterCorrect]
                case .incorrect?: return [.cardClosed, .wrongAnswer]
                case .unsure?, nil: return [.cardClosed]
                }
            }
            guard card.status == .open, let turn = card.card?.turn else { return [] }
            // Taken up again: they have just tapped it, so it is in view.
            if before.isSetAside, id == newest { return [.cardReady(onScreen: true)] }
            guard let turnBefore = before.card?.turn else { return [.cardReady(onScreen: isOnScreen(id))] }
            guard turn > turnBefore else { return [] }
            switch lastResult(card) {
            case .unsure?: return [.notSure]
            case .incorrect?: return [.wrongAnswer]
            case .correct?, nil: return []
            }
        }
    }

    private static func lastResult(_ card: CoachCardState) -> CoachPick.Result? {
        card.picks?.max { $0.step < $1.step }?.result
    }
}

extension ChatMode {
    /// Whose task a chat in this mode is.
    var castTask: CastTask {
        switch self {
        case .socratic: return .general
        case .debate: return .debate
        case .discussion: return .discussion
        }
    }

    /// Whose a new chat in this mode is.
    public var host: CastMember { .performing(castTask) }
}

/// Who stands on the chat's stage.
enum ChatCast {
    /// Beside a reply stands whoever said it: a debate from before there was a
    /// cast is still Merc's until the next reply.
    static func performer(in messages: [ChatMessage], task: CastTask, isQuiet: Bool) -> CastMember {
        let owner = CastMember.performing(task, showsHint: RequestedClue.shows(in: messages), isQuiet: isQuiet)
        guard !isQuiet, owner != .sol, let reply = messages.last(where: { $0.role == .assistant }) else { return owner }
        return reply.speaker
    }

    /// Whose name the chat's own words say ("… is an AI", the message box):
    /// Luna's in her Discussion, Mars's in his Debate, and Merc's everywhere
    /// else. A chat from before them keeps Merc's until its next reply.
    static func host(of task: CastTask, in messages: [ChatMessage], isQuiet: Bool) -> CastMember {
        let owner = CastMember.performing(task, isQuiet: isQuiet)
        guard owner != .merc else { return .merc }
        return messages.last { $0.role == .assistant }?.speaker ?? owner
    }
}

/// When the clue a student asked for ("I'm not sure") is the newest thing on
/// the page: Sol's moment, until the next answer.
enum RequestedClue {
    /// On the newest card, while it is open. The words are there: not while
    /// they are on their way.
    static func shows(in messages: [ChatMessage]) -> Bool {
        guard let card = messages.last(where: { $0.coach != nil })?.coach, card.status == .open, !card.isInvalidated,
              // "Explain simply" and "Show steps" are Merc's words.
              card.pendingChoiceId == nil, card.help == nil, let turn = card.card?.turn,
              let last = card.picks?.max(by: { $0.step < $1.step }) else { return false }
        // A typed answer since then moved the turn on.
        return last.result == .unsure && turn == last.step
    }

    /// Under a practice miss.
    static func shows(in state: PracticeItemState) -> Bool {
        guard let feedback = state.feedback, feedback.isOpen, feedback.question != nil, feedback.pendingReply == nil,
              !state.feedbackInFlight else { return false }
        return feedback.isClue
    }
}

/// The same for one practice item.
enum MercPracticeEvents {
    static func events(from old: PracticeItemState, to new: PracticeItemState) -> [MercEvent] {
        var events: [MercEvent] = []
        if new.isBeingChecked != old.isBeingChecked {
            // Whether it passed comes with the grade, not here.
            events.append(new.isBeingChecked ? .auditStarted : .auditEnded)
        }
        guard new.item.itemId == old.item.itemId, !new.isExcluded else { return events }
        if old.result == nil, let result = new.result {
            // `eligible`: the server counts it as a first try, unaided.
            if result.outcome == .correct { events.append(result.eligible ? .firstTryCorrect : .laterCorrect) }
            if result.outcome == .incorrect { events.append(.wrongAnswer) }
        }
        if showsChecked(new), !showsChecked(old) { events.append(.auditPassed) }
        return events
    }

    /// "Checked" is on the page.
    static func showsChecked(_ state: PracticeItemState) -> Bool {
        guard let result = state.result, !state.reported else { return false }
        if result.outcome == .correct { return result.checked && state.resultExplanation != nil }
        return state.explanationShown && state.workedExplanation != nil && state.isExplanationChecked
    }
}

/// One of Merc's places on the page. Clear while he stands there (the stage
/// draws him, `mercStage`), else the small still face that was always there.
/// It is as tall as the face: Merc reaches up out of it, into room the layout
/// always keeps there (`MercStageSize`).
struct MercSlot<Resting: View>: View {
    let merc: MercMotion
    /// `.home` (over the current reply) or `.besideCard` (in the card's head).
    let spot: MercSpot
    /// At home: whether there is a card he can stand in. Without one he is
    /// drawn here (`MercStageMap.stand`), whatever his place says.
    var hasCard = true
    /// At home, while the answer waits behind the commit line.
    var guards = false
    /// Whose reply it is: on white the others are taller than Merc.
    var speaker = CastMember.merc
    @ViewBuilder let resting: Resting

    @Environment(\.brandLook) private var look
    /// White: this near the top of the list there is no room for him, so his
    /// face is here instead of a figure as small as it.
    @State private var isCramped = false

    private var size: CGSize { spot == .besideCard ? MercStageSize.card : MercStageSize.home(speaker, isWhite: look == .white) }
    /// White: one size beside a reply, whatever he does there.
    private var fit: MercFit { MercStageSize.fit(spot, isWhite: look == .white) }

    var body: some View {
        resting
            .opacity(isHere && !isCramped ? 0 : 1)
            // He settles into the badge he leaves, at its size and place, so
            // the name is never alone; when he comes it is gone at once.
            .animation(isHere ? nil : .easeOut(duration: 0.14).delay(0.05), value: isHere)
            .frame(width: size.width)
            .background {
                // He is taller than the face he stands in for. The mark says so
                // without making the card (or its VoiceOver frame) any taller.
                GeometryReader { face in
                    let mark = CGRect(x: 0, y: face.size.height - size.height, width: size.width, height: size.height)
                    Color.clear.mercSpot(spot, in: mark, fit: fit)
                        .mercSpot(guards ? .panel : spot, in: mark, fit: fit)
                        .mercYields(guards ? [spot, .panel] : [spot], when: isCramped)
                }
            }
            .onGeometryChange(for: Bool.self) { [isWhite = look == .white] face in
                isWhite && face.frame(in: .named(messageListSpace)).maxY < MercStageSize.least
            } action: { isCramped = $0 }
            .accessibilityHidden(true)
    }

    private var isHere: Bool {
        let place = merc.state.place
        if place == spot || (guards && place == .panel) { return true }
        if spot == .home, place == .besideCard { return !hasCard }
        // The Try again row left with the tap on it, before its knot is undone.
        return spot == .home && place == .retry && merc.state.phase.isPipeline
    }
}

/// The room Merc has in a chat or a practice problem. How big he is there is
/// `MercSpec`'s; these are never less than his part needs, so he isn't
/// scaled down and nothing on the page has to move for him.
enum MercStageSize {
    /// Over a reply: he thinks at 56 points and holds the commit line at 60.
    static let home = CGSize(width: 36, height: MercSpec.size(.asking).target)
    /// White: Mina, Mars and Luna are taller and wider than Merc beside a reply
    /// (`MercSpec.besideReply`), and the name starts right of all they hold.
    private static let homeOfTall = CGSize(width: 52, height: 70)
    static func home(_ speaker: CastMember, isWhite: Bool) -> CGSize {
        isWhite && MercSpec.besideReply(speaker) > home.height ? homeOfTall : home
    }
    static func fit(_ spot: MercSpot, isWhite: Bool) -> MercFit { spot == .home && isWhite ? .steady : .part }
    /// In the head of a card: up to 62, when the answer is right.
    static let card = CGSize(width: 44, height: (MercSpec.size(.correct).target * 1.05).rounded(.up))
    /// Beside a practice verdict.
    static func verdict(isCorrect: Bool) -> CGSize {
        CGSize(width: 56, height: isCorrect ? card.height : (MercSpec.size(.asking).target * 1.05).rounded(.up))
    }

    /// The least he is drawn at: his smallest beside a reply.
    static let least: CGFloat = MercSpec.size(.writing).range.lowerBound

    /// The badge beside a message he isn't at.
    static let badge = MercSpec.size(.history)
    /// Kept free over a card: what he needs there less the card's own head.
    /// Every card has it, so none moves when he comes or goes.
    static let overCard: CGFloat = card.height - 30
    /// Kept free over a reply that has no bubble of the student's above it.
    /// Beside a bubble his side of the page is empty already.
    static let overReply: CGFloat = home.height - badge.target
    /// The same less the space every turn has over it already. It goes by who
    /// said the reply, so a turn keeps its height as it gets older.
    static func overReply(_ speaker: CastMember, isWhite: Bool) -> CGFloat {
        let place = home(speaker, isWhite: isWhite)
        return place == home ? overReply - BrandSpacing.sm : place.height - badge.target
    }
}

#if DEBUG
/// How long a reply takes to reach the page, from the send: its first word
/// and its card. Numbers only, in the device log (category `turnTiming`), for
/// `ios/scripts/measure-merc-motion.py`.
@MainActor
enum ChatTurnTiming {
    private static let log = Logger(subsystem: "com.mayoailiteracy.mercurius", category: "turnTiming")

    /// The chat got it from the relay: before SwiftUI has drawn anything.
    static func received(_ what: String, sentAt: Date?) {
        guard let sentAt else { return }
        log.notice("\(what, privacy: .public)_received_ms=\(Int(Date().timeIntervalSince(sentAt) * 1000), privacy: .public)")
    }

    /// Call it when the page changes. `sentAt`: when the reply's place was made.
    static func note(from old: MercChatSnapshot, to new: MercChatSnapshot, sentAt: Date?) {
        guard let sentAt, new.replyId != nil else { return }
        let ms = Int(Date().timeIntervalSince(sentAt) * 1000)
        let isSameReply = old.replyId == new.replyId
        // A reply can land whole between two looks at the page, and be over.
        if new.textCount > 0, isSameReply ? old.textCount == 0 : new.phase == .streaming {
            log.notice("first_token_ms=\(ms, privacy: .public)")
        }
        if new.hasCard, isSameReply, !old.hasCard { log.notice("card_ms=\(ms, privacy: .public)") }
    }

    /// `-MeasureSends 15`: that many questions, each in a new chat.
    static func run(_ model: ChatViewModel) async {
        guard let count = Int(UserDefaults.standard.string(forKey: "MeasureSends") ?? "") else { return }
        try? await Task.sleep(for: .seconds(3))
        for _ in 0..<count {
            model.startNewConversation()
            try? await Task.sleep(for: .milliseconds(700))
            model.draft = "If 5 mol H2 react with 2 mol O2, how much water forms?"
            model.send()
            for _ in 0..<200 where model.messages.last?.coach?.status != .open {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(1200))
        }
        log.notice("done=\(count, privacy: .public)")
    }
}
#endif
