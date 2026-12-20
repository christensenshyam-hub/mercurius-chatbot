import SwiftUI
import DesignSystem

/// Spec R2 §5.5: the lightweight reply-context label over the composer when
/// a short draft reads as an answer to the open "Merc asks" card. One tap
/// flips it: the draft goes as a new question instead (or back). Never
/// shown for a photo, a question or a long message.
struct CoachReplyLabel: View {
    /// The draft will answer the card (else it goes as a new question).
    let isReply: Bool
    let onToggle: () -> Void

    static let replyingCopy = "Replying to Merc's question"
    static let sendAsNewCopy = "Send as new question"
    static let newQuestionCopy = "Sending as a new question"
    static let replyInsteadCopy = "Answer Merc instead"

    var body: some View {
        HStack(spacing: BrandSpacing.sm) {
            Image(systemName: isReply ? "arrowshape.turn.up.left" : "plus.bubble")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
            Text(isReply ? Self.replyingCopy : Self.newQuestionCopy)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(isReply ? Self.sendAsNewCopy : Self.replyInsteadCopy, action: onToggle)
                .buttonStyle(.plain)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .frame(minHeight: 44)
                .accessibilityHint(isReply
                    ? "Your message will be asked as a new question"
                    : "Your message will answer Merc's question")
        }
        .padding(.horizontal, BrandSpacing.lg)
        .background(BrandColor.background)
        .accessibilityElement(children: .contain)
    }
}
