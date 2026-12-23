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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.sm) {
                state
                Spacer(minLength: 0)
                flip
            }
            VStack(alignment: .leading, spacing: 0) {
                state
                flip
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Over the composer, which must stay in reach with the keyboard up.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, BrandSpacing.lg)
        .background(BrandColor.background)
        .accessibilityElement(children: .contain)
    }

    private var state: some View {
        Label(isReply ? Self.replyingCopy : Self.newQuestionCopy,
              systemImage: isReply ? "arrowshape.turn.up.left" : "plus.bubble")
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isReply ? Self.replyingCopy : Self.newQuestionCopy)
    }

    private var flip: some View {
        Button(action: onToggle) {
            Text(isReply ? Self.sendAsNewCopy : Self.replyInsteadCopy)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .tapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityHint(isReply
            ? "Your message will be asked as a new question"
            : "Your message will answer Merc's question")
    }
}
