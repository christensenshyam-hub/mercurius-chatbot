import SwiftUI
import DesignSystem

/// blocks_v1 native cards (Presentation P4): the lesson bubble renders
/// [KEY]/[EX] as branded cards and [Q] as a tappable multiple-choice check.
/// Styles sit in the `calloutCard` family (tinted rounded cards) and the
/// option rows lift `UnitTestView.optionRow`'s letter/tint/feedback pattern.

/// A card's small-caps eyebrow ("KEY IDEA", "EXAMPLE"). It scales with
/// Dynamic Type (relative to `.caption2`, from 11 pt) — at a fixed 11 pt it
/// stayed tiny beside a card body that grew to 40 pt and more — but only up
/// to `maxSize`: it labels the card, and at accessibility sizes a 40 pt
/// eyebrow would outshout the idea it labels and wrap "KEY IDEA" in two.
struct BlockCardEyebrow: View {
    let text: String

    /// The default-size eyebrow (Dynamic Type "Large").
    static let baseSize: CGFloat = 11
    /// The largest it draws: twice the default, well clear of the body.
    static let maxSize: CGFloat = 22
    /// Letter spacing at `baseSize`; it keeps that proportion as it grows.
    static let baseTracking: CGFloat = 1.2

    @ScaledMetric(relativeTo: .caption2) private var scaledSize: CGFloat = BlockCardEyebrow.baseSize

    /// The drawn size for a Dynamic-Type-scaled one: never past `maxSize`.
    static func size(scaled: CGFloat) -> CGFloat {
        min(scaled, maxSize)
    }

    /// Tracking for a drawn size, in proportion to the default's.
    static func tracking(forSize size: CGFloat) -> CGFloat {
        baseTracking * size / baseSize
    }

    /// The glyph beside the eyebrow (lightbulb, sparkles): 0.7 of the
    /// card's scaled body size, capped a touch above the eyebrow's own cap so
    /// the pair stays matched at accessibility sizes.
    static func iconSize(bodySize: CGFloat) -> CGFloat {
        min(bodySize * 0.7, maxSize + 2)
    }

    var body: some View {
        let size = Self.size(scaled: scaledSize)
        Text(text)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .tracking(Self.tracking(forSize: size))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// One-sentence takeaway card — "KEY IDEA" eyebrow + lightbulb.
struct KeyIdeaCard: View {
    let text: String
    let bodySize: CGFloat
    let font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: BlockCardEyebrow.iconSize(bodySize: bodySize), weight: .semibold))
                BlockCardEyebrow(text: "KEY IDEA")
            }
            .foregroundStyle(BrandColor.accentText)
            .accessibilityHidden(true)
            Text(InlineMarkdown.attributed(text))
                .font(font)
                .lineSpacing(bodySize * ReplyMarkdownStyling.lineSpacingEm)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .background(BrandColor.accent.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Key idea: \(InlineMarkdown.spoken(text))")
    }
}

/// Concrete-example card — "EXAMPLE" eyebrow on an elevated surface.
struct ExampleCard: View {
    let text: String
    let bodySize: CGFloat
    let font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: BlockCardEyebrow.iconSize(bodySize: bodySize), weight: .semibold))
                BlockCardEyebrow(text: "EXAMPLE")
            }
            .foregroundStyle(BrandColor.textSecondary)
            .accessibilityHidden(true)
            Text(InlineMarkdown.attributed(text))
                .font(font)
                .lineSpacing(bodySize * ReplyMarkdownStyling.lineSpacingEm)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .background(BrandColor.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .stroke(BrandColor.border, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Example: \(InlineMarkdown.spoken(text))")
    }
}

/// Tappable multiple-choice check. Tap → instant local grade (green/red +
/// haptic) → the host auto-sends "I picked B) …" as a normal user turn, so
/// the model reacts to the answer exactly like typed input.
struct CheckQuizCard: View {
    let quiz: QuizBlock
    let bodySize: CGFloat
    let stemFont: Font
    /// Whether taps are live (last assistant message, complete, phase idle).
    let isEnabled: Bool
    /// The student's prior pick for inert re-renders (recovered from the
    /// following user message's "I picked X)" prefix), nil if unanswered.
    let answeredIndex: Int?
    /// Fires with the picked index after local grading renders.
    let onSelect: (Int) -> Void

    @State private var localPick: Int?
    /// Off in the Basics safety lessons: a wrong pick doesn't show the answer.
    @Environment(\.quizRevealsAnswerOnWrongPick) private var revealsAnswer

    private var effectivePick: Int? { localPick ?? answeredIndex }
    private var graded: Bool { effectivePick != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: bodySize * 0.9, weight: .semibold))
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.attributed(quiz.stem))
                    .font(stemFont)
                    .lineSpacing(bodySize * ReplyMarkdownStyling.lineSpacingEm)
                    .foregroundStyle(BrandColor.accentText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(quiz.options.enumerated()), id: \.offset) { index, option in
                optionRow(index: index, option: option)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .background(BrandColor.accent.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        // Right and wrong feel different, not just look different (AUD-23).
        .sensoryFeedback(trigger: localPick) { _, pick in
            guard let pick else { return nil }
            return pick == quiz.answerIndex ? .success : .error
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Question: \(InlineMarkdown.spoken(quiz.stem))")
    }

    /// How VoiceOver reads one option: "Option B: …", then once graded which
    /// was right and what became of the pick (AUD-23). Without
    /// `revealsAnswer`, an unpicked answer row says nothing after a wrong pick.
    static func optionAccessibility(index: Int, option: String, pick: Int?,
                                    answerIndex: Int?,
                                    revealsAnswer: Bool = true) -> (label: String, value: String?) {
        let label = "Option \(ChatAnnouncement.letter(index)): \(InlineMarkdown.spoken(option))"
        guard let pick else { return (label, nil) }
        let isAnswer = answerIndex == index
        let isPick = pick == index
        switch (isAnswer, isPick) {
        case (true, true):   return (label, "Correct answer, your answer")
        case (true, false):  return (label, revealsAnswer ? "Correct answer" : nil)
        case (false, true):  return (label, "Your answer, incorrect")
        case (false, false): return (label, nil)
        }
    }

    /// The option letter is text, so it takes a text token in the row's
    /// grading hue (AUD-21).
    private func letterColor(isAnswer: Bool, isPick: Bool) -> Color {
        guard graded else { return BrandColor.accentText }
        if isAnswer { return BrandColor.successText }
        if isPick { return BrandColor.errorText }
        return BrandColor.accentText
    }

    /// ✓ on the answer, ✗ on a wrong pick. Every row lays out its mark from
    /// the start and only fades it in on grading: inserting it then narrowed
    /// the option text, which rewrapped mid-animation with overlapping glyphs
    /// while the lesson auto-scrolled. VoiceOver gets the grade from
    /// `optionAccessibility`.
    private func gradeMark(isAnswer: Bool, isPick: Bool, marksAnswer: Bool) -> some View {
        Image(systemName: isAnswer ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.caption)
            .foregroundStyle(isAnswer ? BrandColor.successText : BrandColor.errorText)
            .opacity(graded && (marksAnswer || isPick) ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func optionRow(index: Int, option: String) -> some View {
        let isPick = effectivePick == index
        let isAnswer = quiz.answerIndex == index
        // The answer row turns green unless a wrong pick must not reveal it
        // (Basics safety lessons: Merc re-asks this same check).
        let marksAnswer = isAnswer && (revealsAnswer || effectivePick == index)

        let bg: Color
        let stroke: Color
        if graded {
            if marksAnswer { bg = BrandColor.success.opacity(0.15); stroke = BrandColor.success }
            else if isPick { bg = BrandColor.error.opacity(0.15); stroke = BrandColor.error }
            else { bg = BrandColor.surface; stroke = BrandColor.border }
        } else {
            bg = BrandColor.surface; stroke = BrandColor.border
        }

        let spoken = Self.optionAccessibility(index: index, option: option, pick: effectivePick,
                                              answerIndex: quiz.answerIndex, revealsAnswer: revealsAnswer)
        return Button {
            guard isEnabled, localPick == nil, answeredIndex == nil else { return }
            localPick = index
            AccessibilityNotification.Announcement(ChatAnnouncement.quizPick(index: index, quiz: quiz,
                                                                              revealsAnswer: revealsAnswer)).post()
            onSelect(index)
        } label: {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Text(String(UnicodeScalar(65 + index)!))
                    .font(.system(size: bodySize * 0.8, weight: .bold, design: .rounded))
                    .foregroundStyle(letterColor(isAnswer: marksAnswer, isPick: isPick))
                Text(InlineMarkdown.attributed(option))
                    .font(.system(size: bodySize * 0.85))
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                gradeMark(isAnswer: isAnswer, isPick: isPick, marksAnswer: marksAnswer)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, BrandSpacing.sm)
            // 44 pt rows, tappable edge to edge: one tap grades and sends, so
            // a near miss on a 37 pt row picked the neighbour (AUD-46).
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.sm)
                    .stroke(stroke, lineWidth: 1)
            )
            .contentShape(Rectangle())
            // Mac: the pointer says which option a click would pick.
            .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: isEnabled && !graded)
        }
        .buttonStyle(.plain)
        // A graded card is a result: no taps, but full colour (`.disabled`
        // faded the green and red review). An unanswered card on an older
        // reply stays visibly inert.
        .disabled(!isEnabled && !graded)
        .allowsHitTesting(isEnabled && !graded)
        .accessibilityRemoveTraits(graded ? .isButton : [])
        .accessibilityLabel(spoken.label)
        .accessibilityValue(spoken.value ?? "")
        .accessibilityAddTraits(effectivePick == index ? .isSelected : [])
        .accessibilityHint(isEnabled && !graded ? "Double-tap to pick this answer" : "")
    }
}
