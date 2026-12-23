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
        isTap = turn?.coachReply?.choiceId != nil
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
        if phase == .streaming, textCount > 0, textCount != old.textCount || old.phase != .streaming || replyId != old.replyId {
            events.append(.streaming(tick: textCount))
        }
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
    static func cardEvents(from old: [UUID: CoachCardState], to new: [UUID: CoachCardState],
                           revealed: UUID? = nil, isOnScreen: (UUID) -> Bool) -> [MercEvent] {
        new.compactMap { id, card in
            if old[id] == nil, id == revealed, card.status == .open { return .cardReady(onScreen: isOnScreen(id)) }
            guard let before = old[id], before != card, !card.isInvalidated else { return nil }
            if card.isClosed {
                guard !before.isClosed, card.resolution?.by != .merc else { return nil }
                if card.resolution?.firstTry == true { return .firstTryCorrect }
                return lastResult(card) == .incorrect ? .wrongAnswer : nil
            }
            guard card.status == .open, let turn = card.card?.turn else { return nil }
            guard let turnBefore = before.card?.turn else { return .cardReady(onScreen: isOnScreen(id)) }
            guard turn > turnBefore else { return nil }
            switch lastResult(card) {
            case .unsure?: return .notSure
            case .incorrect?: return .wrongAnswer
            case .correct?, nil: return nil
            }
        }
    }

    private static func lastResult(_ card: CoachCardState) -> CoachPick.Result? {
        card.picks?.max { $0.step < $1.step }?.result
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
            if result.outcome == .correct, result.eligible { events.append(.firstTryCorrect) }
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
/// It is as tall as the face: Merc reaches up out of it into the margin.
struct MercSlot<Resting: View>: View {
    let merc: MercMotion
    /// `.home` (over the current reply) or `.besideCard` (in the card's head).
    let spot: MercSpot
    /// At home: whether there is a card he can stand in. Without one he is
    /// drawn here (`MercStageMap.stand`), whatever his place says.
    var hasCard = true
    /// At home, while the answer waits behind the commit line.
    var guards = false
    @ViewBuilder let resting: Resting

    var body: some View {
        resting
            .opacity(isHere ? 0 : 1)
            .frame(width: MercStageSize.width)
            .background {
                // He is taller than the face he stands in for. The mark says so
                // without making the card (or its VoiceOver frame) any taller.
                GeometryReader { face in
                    let mark = CGRect(x: 0, y: face.size.height - MercStageSize.height,
                                      width: MercStageSize.width, height: MercStageSize.height)
                    Color.clear.mercSpot(spot, in: mark)
                        .mercSpot(guards ? .panel : spot, in: mark)
                }
            }
            .accessibilityHidden(true)
    }

    private var isHere: Bool {
        let place = merc.state.place
        if place == spot || (guards && place == .panel) { return true }
        // Until he has landed there is no second one where he set off.
        if let play = merc.state.reaction, play.from == spot, play.to != spot { return true }
        if spot == .home, place == .besideCard { return !hasCard }
        // The Try again row left with the tap on it, before its knot is undone.
        return spot == .home && place == .retry && merc.state.phase.isPipeline
    }
}

/// Merc's size in a chat or a practice problem.
enum MercStageSize {
    static let height: CGFloat = 40
    static let width: CGFloat = 36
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
