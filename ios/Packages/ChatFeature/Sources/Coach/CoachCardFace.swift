import Foundation
import NetworkingKit

/// Everything a "Merc asks" card shows, worked out once from its saved state,
/// so a view only draws it (R2 fixes section 4 item 4; pass 4 restyles the
/// views and leaves this alone).
struct CoachCardFace: Equatable {
    struct Choice: Equatable, Identifiable {
        let id: String
        let label: String
        /// The student's choice on this question.
        let isPicked: Bool
        /// The right option. Only once the card is over and the server said.
        let isCorrect: Bool
    }

    /// How the card ended.
    enum Ending: Equatable {
        case done
        /// The student's choices ended in Merc's explanation.
        case explained
        /// Merc's help gave the answer away.
        case byMerc
        /// Nobody answered it: the server doesn't take it any more.
        case closed

        var note: String {
            switch self {
            case .done: return "Done"
            case .explained: return "Explained"
            case .byMerc: return "Merc explained this one"
            case .closed: return "Closed"
            }
        }
        var symbol: String { self == .closed ? "minus.circle" : "checkmark.seal" }
    }

    /// The first question's answer, on a card that ended on its second.
    struct First: Equatable {
        /// Nil on a card saved before the app kept it.
        let prompt: String?
        let answer: String
        let why: String
        /// The student's option, in its own words.
        var pick: String?
    }

    let prompt: String
    let choices: [Choice]
    /// "I'm not sure" on this question: kept apart from every choice.
    let isUnsure: Bool
    /// The choice (or "I'm not sure") is on its way.
    let isSending: Bool
    /// It went out, Merc didn't finish, and it can only go out again.
    let isHeld: Bool
    let takesText: Bool
    /// What Merc said about the last choice.
    let feedback: String?
    /// While the smaller question is open: the option `feedback` is about.
    let firstPick: String?
    let help: CoachCardState.Help?
    /// Why the right option is right, once the card is over.
    let why: String?
    let first: First?
    /// The right answer when it is not one of `choices` (a question answered
    /// in words).
    let correctAnswer: String?
    let ending: Ending?
    /// Why the card closed with nothing answered.
    let notice: String?
    /// Every explanation on the card was checked by code.
    let isChecked: Bool
    let offersSteps: Bool

    init(_ state: CoachCardState) {
        let card = state.card
        let resolution = state.isClosed && !state.isInvalidated ? state.resolution : nil
        let picked = state.isClosed
            ? state.picks?.first { $0.step == state.currentStep }?.choiceId
            : state.pendingChoiceId ?? state.heldChoiceId
        prompt = card?.prompt ?? ""
        choices = (card?.choices ?? []).map {
            Choice(id: $0.id, label: $0.label, isPicked: $0.id == picked,
                   isCorrect: $0.id == resolution?.answer.correctChoiceId)
        }
        correctAnswer = resolution.flatMap { end in
            card?.choices.contains { $0.id == end.answer.correctChoiceId } == true ? nil : end.answer.correctLabel
        }
        isUnsure = picked == CoachChoice.unsureId
        isSending = state.status == .awaitingReply
        isHeld = state.heldChoiceId != nil
        takesText = card.map { $0.kind != .singleChoice } ?? false
        feedback = state.feedback
        firstPick = state.isClosed ? nil : state.firstPick
        let reason = resolution.flatMap { $0.answer.why.isEmpty ? nil : $0.answer.why }
        why = reason
        first = resolution?.first.map { First(prompt: state.firstPrompt, answer: $0.correctLabel, why: $0.why,
                                                 pick: state.firstPick) }
        help = state.help.flatMap { $0.text == reason ? nil : $0 }
        ending = Self.ending(of: state, resolution: resolution)
        notice = state.notice
        isChecked = feedback == nil && (reason == nil || resolution?.checked == true) && help?.checked != false
            && (help != nil || reason != nil)
        offersSteps = card?.itemType?.offersSteps ?? false
    }

    private static func ending(of state: CoachCardState, resolution: CoachResolution?) -> Ending? {
        switch state.status {
        case .finished: return state.refused == true ? .closed : .done
        case .explained:
            // Without a resolution (an older server) Merc's reply explained it.
            return resolution?.by == .student ? .explained : .byMerc
        default: return nil
        }
    }

    var isResolved: Bool { ending != nil }

    /// The card holds something Merc wrote about the answer.
    var hasExplanation: Bool { feedback != nil || help != nil || why != nil || first != nil }

    static let firstQuestionLabel = "The first question"

    /// What a report of the card carries.
    var reportText: String {
        let question = (["Merc asks: \(prompt)"] + choices.enumerated().map { index, choice in
            "\(ChatAnnouncement.letter(index))) \(choice.label)"
        }).joined(separator: "\n")
        var parts = [question] + [feedback, help?.text, why].compactMap { $0 }
        if let first {
            parts += [[Self.firstQuestionLabel, first.prompt].compactMap { $0 }.joined(separator: ": "),
                      "Correct: \(first.answer)", first.why]
        }
        return parts.joined(separator: "\n\n")
    }

    /// The card already says every line of `text` (Merc's follow-up to a tap,
    /// right above it), so the bubble would only repeat it.
    func says(_ text: String) -> Bool {
        let lines = Self.paragraphs(text)
        let shown = Set(Self.paragraphs(feedback ?? "") + [why, first?.why].compactMap { $0 })
        return !lines.isEmpty && lines.allSatisfy(shown.contains)
    }

    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// Help inside a card while it isn't there yet (nothing of it is saved).
public enum CoachHelpProgress: Equatable, Sendable {
    case loading(CoachHelpKind)
    case failed(CoachHelpKind, message: String)
    /// The server read something the student wrote as a crisis.
    case support
}
