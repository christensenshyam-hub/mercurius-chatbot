import Foundation
import NetworkingKit

/// Who Merc is, in his own few words: every line the founder may want to
/// change, in one file. YOURS TO EDIT (docs/r2-fixes/drafts/return.md says
/// where each one shows and what has to stay true).
///
/// Behind `R2Flag.identityCopy`; off, onboarding and the empty chat keep the
/// copy they had.
public enum IdentityCopy {
    /// Onboarding's second screen, and the empty chat that answers first.
    public static let line = "Get the answer. Check it. Prove you know it."
    /// Under it in onboarding. True for an answer-first chat and a guided one.
    public static let onboardingDetail =
        "Merc is an AI study tutor. Bring your homework, or a question about AI."
    /// Onboarding on an iPhone or iPad whose server has said answer first is
    /// off, so the chat after it is a guided one.
    public static let eitherLine = "Bring a question. Understand the answer."
    /// Under `line` in the empty chat.
    public static let askDetail = "You get the answer, then one quick question about how it works."

    /// Guide me first, and onboarding on the Mac, where every chat is guided.
    public static let guidedLine = "Guided, not given"
    public static let guidedDetail = "Merc helps you work it out before showing the answer."

    /// Before both details: with a camera button in the message box, and
    /// without one (the Mac, an iPad with no camera, answer first off).
    public static let snap = "Type a question or snap a photo."
    public static let attach = "Type a question or attach a photo."

    /// What an empty chat, or onboarding's second screen, opens with.
    public struct Lead: Equatable, Sendable {
        public let title: String
        public let detail: String
    }

    /// Nil: the chat keeps its own greeting (Debate and Discussion).
    public static func lead(mode: ChatMode, answersFirst: Bool, hasCamera: Bool) -> Lead? {
        guard mode == .socratic else { return nil }
        let start = hasCamera ? snap : attach
        return answersFirst ? Lead(title: line, detail: start + " " + askDetail)
            : Lead(title: guidedLine, detail: start + " " + guidedDetail)
    }

    /// Onboarding's second screen.
    /// - Parameters:
    ///   - canAnswerFirst: this platform has the "Merc asks" card (not the Mac).
    ///   - coaching: what the server last said about answer first. Nil on
    ///     every first run, because nothing is asked before the agreement;
    ///     the line then says what the app does with it on.
    public static func welcome(canAnswerFirst: Bool, coaching: Bool?) -> Lead {
        guard canAnswerFirst else { return Lead(title: guidedLine, detail: onboardingDetail) }
        return Lead(title: coaching == false ? eitherLine : line, detail: onboardingDetail)
    }
}
