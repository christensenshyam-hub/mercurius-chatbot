import Foundation

/// The line in an empty reply's bubble while Merc works on it, and what
/// VoiceOver hears. Pure, so the copy is unit-tested; the views draw it.
///
/// `checking` is a reply the server holds back whole to check it first (a
/// homework or writing turn: `ChatViewModel.checkingReplyId`, the stream's
/// `status` frame). It comes in one piece after a longer wait than usual, so
/// the student is told why instead of watching "thinking" run on.
enum ReplyStatusCopy {
    static let thinking = "Merc is thinking…"
    static let thinkingSpoken = "Merc is thinking"
    static let checking = "Merc is checking his work…"
    static let checkingSpoken = "Merc is checking his work"

    static func line(checking: Bool) -> String { checking ? Self.checking : thinking }
    static func spoken(checking: Bool) -> String { checking ? checkingSpoken : thinkingSpoken }

    /// Said once, when a reply starts being held back, wherever VoiceOver's
    /// focus is: the bubble's own label changes silently.
    static func announcement(from old: UUID?, to new: UUID?) -> String? {
        guard let new, new != old else { return nil }
        return checkingSpoken + "."
    }
}
