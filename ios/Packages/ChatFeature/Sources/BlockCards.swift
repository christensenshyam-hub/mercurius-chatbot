import SwiftUI
import DesignSystem

/// blocks_v1 native cards (Presentation P4): the lesson bubble renders
/// [KEY]/[EX] as branded cards and [Q] as a tappable multiple-choice check.
/// Styles sit in the `calloutCard` family (tinted rounded cards) and the
/// option rows lift `UnitTestView.optionRow`'s letter/tint/feedback pattern.

/// One-sentence takeaway card — "KEY IDEA" eyebrow + lightbulb.
struct KeyIdeaCard: View {
    let text: String
    let bodySize: CGFloat
    let font: Font
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        card
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Key idea: \(InlineMarkdown.spoken(text))")
    }

    @ViewBuilder private var card: some View {
        #if os(iOS)
        if look == .white {
            WhiteBlockCard(title: "KEY IDEA", systemImage: "lightbulb.fill", ink: BrandColor.accentText,
                           text: text, bodySize: bodySize, font: font.weight(.medium))
                .quietCard()
        } else {
            classicCard
        }
        #else
        classicCard
        #endif
    }

    private var classicCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: bodySize * 0.7, weight: .semibold))
                Text("KEY IDEA")
                    .font(.system(size: 11, weight: .heavy, design: .playful))
                    .tracking(1.2)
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
        .background(BrandColor.accentWash(0.08),
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
    }
}

#if os(iOS)
/// What the two cards hold on white; each brings its own fill. The glyph and
/// the title say which card it is, not the fill alone.
private struct WhiteBlockCard: View {
    let title: String
    let systemImage: String
    let ink: Color
    let text: String
    let bodySize: CGFloat
    let font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                Text(title)
            }
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(ink)
            .accessibilityHidden(true)
            Text(InlineMarkdown.attributed(text))
                .font(font)
                .lineSpacing(bodySize * ReplyMarkdownStyling.lineSpacingEm)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
    }
}
#endif

/// Concrete-example card — "EXAMPLE" eyebrow on an elevated surface.
struct ExampleCard: View {
    let text: String
    let bodySize: CGFloat
    let font: Font
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        card
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Example: \(InlineMarkdown.spoken(text))")
    }

    @ViewBuilder private var card: some View {
        #if os(iOS)
        if look == .white {
            WhiteBlockCard(title: "EXAMPLE", systemImage: "sparkles", ink: BrandColor.textSecondary,
                           text: text, bodySize: bodySize, font: font)
                .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous))
        } else {
            classicCard
        }
        #else
        classicCard
        #endif
    }

    private var classicCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: bodySize * 0.7, weight: .semibold))
                Text("EXAMPLE")
                    .font(.system(size: 11, weight: .heavy, design: .playful))
                    .tracking(1.2)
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
    @Environment(\.brandLook) private var look

    private var effectivePick: Int? { localPick ?? answeredIndex }
    private var graded: Bool { effectivePick != nil }

    /// On white the question and its answers stand on the page, as in "Merc
    /// asks".
    private var isWhite: Bool { look == .white }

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
                    .foregroundStyle(isWhite ? BrandColor.text : BrandColor.accentText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isWhite ? BrandSpacing.xs : 0)
            ForEach(Array(quiz.options.enumerated()), id: \.offset) { index, option in
                optionRow(index: index, option: option)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, isWhite ? 0 : 13)
        .padding(.horizontal, isWhite ? 0 : 14)
        .background(isWhite ? .clear : BrandColor.accentWash(0.10),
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
    /// was right and what became of the pick (AUD-23).
    static func optionAccessibility(index: Int, option: String, pick: Int?,
                                    answerIndex: Int?) -> (label: String, value: String?) {
        let label = "Option \(ChatAnnouncement.letter(index)): \(InlineMarkdown.spoken(option))"
        guard let pick else { return (label, nil) }
        let isAnswer = answerIndex == index
        let isPick = pick == index
        switch (isAnswer, isPick) {
        case (true, true):   return (label, "Correct answer, your answer")
        case (true, false):  return (label, "Correct answer")
        case (false, true):  return (label, "Your answer, incorrect")
        case (false, false): return (label, nil)
        }
    }

    /// The option letter is text, so it takes a text token in the row's
    /// grading hue (AUD-21).
    private func letterColor(isAnswer: Bool, isPick: Bool) -> Color {
        let open = isWhite ? BrandColor.textSecondary : BrandColor.accentText
        guard graded else { return open }
        if isAnswer { return BrandColor.successText }
        if isPick { return BrandColor.errorText }
        return open
    }

    /// ✓ on the answer, ✗ on a wrong pick. Every row lays out its mark from
    /// the start and only fades it in on grading: inserting it then narrowed
    /// the option text, which rewrapped mid-animation with overlapping glyphs
    /// while the lesson auto-scrolled. VoiceOver gets the grade from
    /// `optionAccessibility`.
    private func gradeMark(isAnswer: Bool, isPick: Bool) -> some View {
        Image(systemName: isAnswer ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(isWhite ? .body : .caption)
            .foregroundStyle(isAnswer ? BrandColor.successText : BrandColor.errorText)
            .opacity(graded && (isAnswer || isPick) ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func optionRow(index: Int, option: String) -> some View {
        let isPick = effectivePick == index
        let isAnswer = quiz.answerIndex == index

        let bg: Color
        let stroke: Color
        if graded {
            if isAnswer { bg = BrandColor.successWash(0.15); stroke = BrandColor.success }
            else if isPick { bg = BrandColor.errorWash(0.15); stroke = BrandColor.error }
            else { bg = BrandColor.surface; stroke = BrandColor.border }
        } else {
            // An unanswered check on an older reply can't be tapped.
            bg = BrandColor.surface; stroke = isWhite && !isEnabled ? BrandColor.border : BrandColor.controlEdge
        }
        let isMarked = graded && (isAnswer || isPick)

        let spoken = Self.optionAccessibility(index: index, option: option, pick: effectivePick,
                                              answerIndex: quiz.answerIndex)
        return Button {
            guard isEnabled, localPick == nil, answeredIndex == nil else { return }
            localPick = index
            AccessibilityNotification.Announcement(ChatAnnouncement.quizPick(index: index, quiz: quiz)).post()
            onSelect(index)
        } label: {
            HStack(alignment: isWhite ? .firstTextBaseline : .top, spacing: isWhite ? BrandSpacing.md : BrandSpacing.sm) {
                Text(String(UnicodeScalar(65 + index)!))
                    .font(isWhite ? .system(size: bodySize, weight: .medium)
                          : .system(size: bodySize * 0.8, weight: .bold, design: .playful))
                    .foregroundStyle(letterColor(isAnswer: isAnswer, isPick: isPick))
                Text(InlineMarkdown.attributed(option))
                    .font(.system(size: isWhite ? bodySize : bodySize * 0.85))
                    .foregroundStyle(isWhite && !isEnabled && !graded ? BrandColor.textSecondary : BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                gradeMark(isAnswer: isAnswer, isPick: isPick)
            }
            .padding(.vertical, isWhite ? 13 : 10)
            .padding(.horizontal, isWhite ? BrandSpacing.lg : BrandSpacing.sm)
            // 44 pt rows, tappable edge to edge: one tap grades and sends, so
            // a near miss on a 37 pt row picked the neighbour (AUD-46).
            .frame(maxWidth: .infinity, minHeight: isWhite ? 48 : 44, alignment: .leading)
            .modifier(OptionRowSurface(fill: bg, stroke: stroke, isMarked: isMarked))
            .contentShape(Rectangle())
            // Mac: the pointer says which option a click would pick.
            .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: isEnabled && !graded)
        }
        .pressStyle(on: look)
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

private struct OptionRowSurface: ViewModifier {
    let fill: Color
    let stroke: Color
    /// The right answer, or a wrong pick: a heavier edge on white.
    let isMarked: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
            content
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(stroke, lineWidth: isMarked ? 1.5 : 1))
        } else {
            content
                .background(fill)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.sm)
                        .stroke(stroke, lineWidth: 1)
                )
        }
    }
}
