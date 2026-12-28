import DesignSystem
import Foundation

/// Whether the help card came in under the thread's latest message: the list
/// announces that once.
struct SupportArrival: Equatable {
    let id: UUID?
    let needsSupport: Bool

    init(latest: ChatMessage?) {
        id = latest?.id
        needsSupport = latest?.needsSupport == true
    }

    /// The same message, now with help under it. Another message is another
    /// thread or a new turn, whose card (if any) arrives later.
    func isArrival(after old: SupportArrival) -> Bool {
        id == old.id && needsSupport && !old.needsSupport
    }
}

/// What VoiceOver hears when something happens off to the side of where the
/// student's focus is: a reply settling, a send failing, a [Q] pick graded.
/// Without these a blind student had to go looking for each (AUD-23). Pure,
/// so the copy is unit-tested; the views post it.
enum ChatAnnouncement {

    /// After the chat's phase changes. Only the end of a request speaks: a
    /// reply that arrived (with its question, if it asks one — that is what
    /// the student must act on) or one that didn't. A photo turn that came
    /// back to the composer unsent (`photoLimitNotice`) says why instead.
    /// `readsReply`: the student tapped the commit line to see this reply, so
    /// it is read out.
    /// `mayAskAgain`: a tapped answer was replied to, and the card's next
    /// question may still be on its way. `cardSaysIt`: the card is about to
    /// say what became of a tapped answer, so the reply isn't announced too.
    /// `speaker`: who the page shows beside the reply.
    static func afterPhaseChange(
        from old: ChatViewModel.Phase,
        to new: ChatViewModel.Phase,
        latest: ChatMessage?,
        photoLimitNotice: String? = nil,
        readsReply: Bool = false,
        mayAskAgain: Bool = false,
        cardSaysIt: Bool = false,
        speaker: CastMember = .merc
    ) -> String? {
        let wasReplying = old == .sending || old == .streaming
        guard wasReplying else { return nil }
        switch new {
        case .idle:
            if let photoLimitNotice { return photoLimitNotice }
            // The help card has its own line (`SupportArrival`).
            guard let latest, latest.role == .assistant, !latest.needsSupport,
                  !latest.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if readsReply { return "\(speaker.name)'s answer. \(InlineMarkdown.spokenBlocks(BlockParser.plainText(latest.content)))" }
            if let question = question(in: latest.content) {
                return "\(speaker.name) replied. Question: \(InlineMarkdown.spoken(question))"
            }
            if cardSaysIt { return nil }
            if mayAskAgain { return "\(speaker.name) replied. \(MercAsksCard.pendingCopy)" }
            return "\(speaker.name) replied."
        case .failed(let reason, _):
            return "\(speaker.name)'s reply didn't arrive. \(reason)"
        case .sending, .streaming:
            return nil
        }
    }

    /// After a "Merc asks" card changed: what became of the student's answer,
    /// the question that took its place, how the card ended, or the help that
    /// came into it. Nil when nothing new is on it, or the reply already
    /// said it (an older server's, or one that takes the question back).
    /// `saysHeld` is false while the reply's own failure is announced.
    static func cardChange(from old: CoachCardState, to new: CoachCardState, saysHeld: Bool = true) -> String? {
        guard !new.isInvalidated else { return nil }
        let face = CoachCardFace(new)
        var lines: [String?] = []
        func verdict() {
            let missed = new.picks?.last?.result == .incorrect
            if missed, face.feedback?.hasPrefix("Not quite") != true { lines.append("Not quite") }
            lines.append(face.feedback)
        }
        if let ending = face.ending, !old.isClosed {
            switch ending {
            case .closed: lines = ["Merc's question is closed", face.notice]
            case .byMerc: lines = [ending.note, face.help?.text]
            case .done: if new.resolution != nil { lines = ["Correct"] }
            case .explained: verdict()
            }
            if ending != .done, let answer = new.resolution?.answer { lines.append("The answer is \(answer.correctLabel)") }
            lines.append(face.why)
            if let first = face.first { lines += ["\(CoachCardFace.firstQuestionLabel): the answer was \(first.answer)", first.why] }
        } else if new.status == .open, let turn = new.card?.turn, let before = old.card, turn > before.turn {
            // Set aside, or the same question again: the reply says it all.
            guard new.card?.prompt != before.prompt else { return nil }
            verdict()
            lines.append("New question: \(face.prompt)")
        } else if face.isHeld, old.heldChoiceId == nil {
            if saysHeld { lines = [MercAsksCard.heldCopy, MercAsksCard.resendLabel] }
        } else if new.help != old.help {
            lines = [face.help?.text]
        }
        return sentences(lines)
    }

    /// The same for every card of the thread that was already in it.
    static func cardChanges(from old: [UUID: CoachCardState], to new: [UUID: CoachCardState],
                            saysHeld: Bool = true) -> String? {
        let lines = new.compactMap { id, card in
            old[id].flatMap { $0 == card ? nil : cardChange(from: $0, to: card, saysHeld: saysHeld) }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// A tapped answer's card closed with nothing to say (an older server):
    /// then the reply is what happened.
    static func quietEnd(from old: [UUID: CoachCardState], to new: [UUID: CoachCardState]) -> String? {
        old.contains { $0.value.pendingChoiceId != nil && new[$0.key]?.isClosed == true } ? "Merc replied." : nil
    }

    /// Help inside a card is on its way, or isn't coming. (Support speaks for
    /// itself, and help that came is a change of the card.)
    static func helpChange(from old: [UUID: CoachHelpProgress], to new: [UUID: CoachHelpProgress]) -> String? {
        for (id, progress) in new where old[id] != progress {
            switch progress {
            case .loading(let kind): return MercAsksCard.loadingHelpCopy(kind)
            case .failed(_, let message): return message
            case .support: continue
            }
        }
        return nil
    }

    private static func sentences(_ lines: [String?]) -> String? {
        let spoken = lines.compactMap { $0 }.map { InlineMarkdown.spoken($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.last.map { ".!?…".contains($0) } == true ? $0 : $0 + "." }
        return spoken.isEmpty ? nil : spoken.joined(separator: " ")
    }

    /// After a [Q] option is picked and graded on the device.
    static func quizPick(index: Int, quiz: QuizBlock) -> String {
        guard let answer = quiz.answerIndex, quiz.options.indices.contains(answer) else {
            return "Answer sent."
        }
        if index == answer { return "Correct." }
        return "Not quite. The answer is \(letter(answer)): \(InlineMarkdown.spoken(quiz.options[answer]))."
    }

    /// The reply's check question or [Q] stem, the last one if several.
    static func question(in reply: String) -> String? {
        var found: String?
        for block in BlockParser.parse(reply) {
            switch block {
            case .check(let text) where !text.isEmpty: found = text
            case .quiz(let quiz) where !quiz.stem.isEmpty: found = quiz.stem
            default: break
            }
        }
        return found
    }

    static func letter(_ index: Int) -> String {
        guard (0..<26).contains(index), let scalar = UnicodeScalar(65 + index) else { return "?" }
        return String(scalar)
    }
}
