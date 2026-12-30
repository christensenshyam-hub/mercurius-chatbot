import SwiftUI
import DesignSystem
import NetworkingKit

/// Quiz sheet. Shows loading / error / a scrollable list of questions,
/// with a Submit button that reveals the score + per-question
/// explanations.
public struct QuizView: View {
    @State private var model: QuizViewModel
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var textSize
    /// White's letter circle and score, which grow with the text.
    @ScaledMetric(relativeTo: .body) private var letterCircle: CGFloat = 28
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 48
    private let dismissAction: () -> Void

    public init(
        model: QuizViewModel,
        dismissAction: @escaping () -> Void
    ) {
        _model = State(initialValue: model)
        self.dismissAction = dismissAction
    }

    public var body: some View {
        #if os(macOS)
        // Night Studio's quiz sheet: the same model, copy and crisis branch.
        NightQuizSheet(model: model, dismissAction: dismissAction)
        #else
        NavigationStack {
            Group {
                switch model.phase {
                case .loading:
                    loadingView
                case .ready(let quiz):
                    content(for: quiz)
                case .failed(let reason, let retryable):
                    failureView(reason: reason, retryable: retryable)
                case .support:
                    ScrollView {
                        CrisisSupportView(closeTitle: "Close", onClose: dismissAction)
                            .padding(.horizontal, BrandSpacing.lg)
                            .padding(.vertical, BrandSpacing.lg)
                    }
                }
            }
            // Some of these are only as wide as their words.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BrandColor.background)
            .navigationTitle("Quiz")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // Crisis support: no 'Quiz' title or toolbar Done over the hotlines; the
            // view's own Close is the way back, and the sheet still swipes down.
            .toolbar(model.phase == .support ? .hidden : .automatic, for: .navigationBar)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: dismissAction)
                        .fontWeight(.semibold)
                        .foregroundStyle(BrandColor.accentText)
                }
            }
        }
        .task { if case .loading = model.phase { await model.load() } }
        .reportFeedbackAlert(model.reportFeedback)
        #endif
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: BrandSpacing.lg) {
            Spacer()
            ProgressView().controlSize(.large)
            Text("Generating a quiz from our conversation…")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, BrandSpacing.xl)
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    private func failureView(reason: String, retryable: Bool) -> some View {
        VStack(spacing: BrandSpacing.lg) {
            Spacer()
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 40))
                .foregroundStyle(BrandColor.textSecondary)
            Text(reason)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, BrandSpacing.xl)
            if retryable {
                BrandButton("Try again", style: .primary) {
                    Task { await model.load() }
                }
                .frame(maxWidth: 220)
            }
            Spacer()
        }
    }

    @ViewBuilder private func content(for quiz: Quiz) -> some View {
        if look == .white { whiteContent(for: quiz) } else { classicContent(for: quiz) }
    }

    private func classicContent(for quiz: Quiz) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                Text(quiz.title)
                    .font(BrandFont.title)
                    .foregroundStyle(BrandColor.text)
                    .padding(.horizontal, BrandSpacing.lg)
                    .padding(.top, BrandSpacing.md)

                ForEach(Array(quiz.questions.enumerated()), id: \.element.id) { index, question in
                    questionCard(index: index, question: question)
                }

                if model.isSubmitted {
                    scoreBanner(quiz: quiz)
                } else {
                    submitButton(quiz: quiz)
                }

                Color.clear.frame(height: BrandSpacing.lg)
            }
        }
    }

    // MARK: - White

    /// The questions stand on the page, a line between them.
    private func whiteContent(for quiz: Quiz) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(quiz.title)
                    .font(BrandFont.title)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(Array(quiz.questions.enumerated()), id: \.element.id) { index, question in
                    if index > 0 {
                        Rectangle().fill(BrandColor.border).frame(height: 1).accessibilityHidden(true)
                    }
                    whiteQuestion(index: index, question: question)
                }

                if model.isSubmitted {
                    scoreBanner(quiz: quiz)
                } else {
                    submitButton(quiz: quiz)
                }
            }
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.top, BrandSpacing.md)
            .padding(.bottom, BrandSpacing.xxl)
        }
    }

    private func whiteQuestion(index: Int, question: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text("Q\(index + 1).")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                Text(question.q)
                    .font(Font.title3.weight(.medium))
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, BrandSpacing.sm)

            ForEach(Array(question.options.enumerated()), id: \.offset) { optionIndex, option in
                optionRow(
                    letter: QuizQuestion.letter(forIndex: optionIndex),
                    text: option,
                    question: question
                )
            }

            if model.isSubmitted {
                explanationRow(question: question)
                    .padding(.top, BrandSpacing.xs)
            }
        }
    }

    private func whiteOption(letter: String, text: String, selected: Bool, isCorrectOption: Bool) -> some View {
        let isAnswer = model.isSubmitted && isCorrectOption
        let isWrongPick = model.isSubmitted && selected && !isCorrectOption
        let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
        let (fill, edge): (Color, Color) = if isAnswer {
            (BrandColor.successSoft, BrandColor.success)
        } else if isWrongPick {
            (BrandColor.errorSoft, BrandColor.error)
        } else if selected {
            (BrandColor.accentSoft, BrandColor.accentText)
        } else {
            (BrandColor.surface, BrandColor.controlEdge)
        }
        // At accessibility sizes the letter stands over its answer, which
        // needs the row's whole width.
        let isStacked = textSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: BrandSpacing.md))
        return HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            layout {
                Text(letter)
                    .font(Font.subheadline.weight(.semibold))
                    .foregroundStyle(isAnswer ? .white : (selected ? BrandColor.onAccent : BrandColor.text))
                    .frame(width: letterCircle, height: letterCircle)
                    .background {
                        if isAnswer || selected {
                            Circle().fill(isAnswer ? BrandColor.successText : BrandColor.accent)
                        } else {
                            Circle().strokeBorder(BrandColor.controlEdge, lineWidth: 1)
                        }
                    }
                Text(strippedOptionText(text, letter: letter))
                    .brandType(.answer)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            mark(isUserCorrect: selected && isCorrectOption, isCorrectOption: isCorrectOption, isUserWrong: isWrongPick)
        }
        .padding(.vertical, BrandSpacing.md)
        .padding(.horizontal, BrandSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(fill, in: shape)
        .overlay(shape.strokeBorder(edge, lineWidth: isAnswer || selected ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    // MARK: - Pieces

    private func questionCard(index: Int, question: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.xs) {
                Text("Q\(index + 1).")
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                Text(question.q)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
            }

            ForEach(Array(question.options.enumerated()), id: \.offset) { optionIndex, option in
                optionRow(
                    letter: QuizQuestion.letter(forIndex: optionIndex),
                    text: option,
                    question: question
                )
            }

            if model.isSubmitted {
                explanationRow(question: question)
            }
        }
        .padding(BrandSpacing.lg)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg)
                .stroke(BrandColor.border, lineWidth: 1)
        )
        .padding(.horizontal, BrandSpacing.lg)
    }

    private func optionRow(letter: String, text: String, question: QuizQuestion) -> some View {
        let selected = model.selections[question.id] == letter
        let correctAnswer = question.answer
        let submitted = model.isSubmitted
        let isCorrectOption = letter == correctAnswer

        return Button {
            model.select(letter, for: question.id)
        } label: {
            if look == .white {
                whiteOption(letter: letter, text: text, selected: selected, isCorrectOption: isCorrectOption)
            } else {
                classicOption(letter: letter, text: text, selected: selected, isCorrectOption: isCorrectOption)
            }
        }
        .answerRowStyle(on: look)
        .disabled(submitted)
        .accessibilityLabel(accessibilityLabel(letter: letter, text: text, selected: selected, submitted: submitted, isCorrect: isCorrectOption))
    }

    private func classicOption(letter: String, text: String, selected: Bool, isCorrectOption: Bool) -> some View {
        let submitted = model.isSubmitted
        let isUserCorrect = selected && isCorrectOption
        let isUserWrong = selected && !isCorrectOption && submitted

        let background: Color = {
            if submitted && isCorrectOption { return BrandColor.successWash(0.18) }
            if isUserWrong { return BrandColor.errorWash(0.15) }
            if selected { return BrandColor.accentWash(0.18) }
            return BrandColor.surfaceElevated
        }()
        let borderColor: Color = {
            if submitted && isCorrectOption { return BrandColor.success }
            if isUserWrong { return BrandColor.error }
            if selected { return BrandColor.accent }
            return BrandColor.controlEdge
        }()

        return HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            Text(letter)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(submitted && isCorrectOption ? .white : (selected ? BrandColor.onAccent : BrandColor.text))
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(
                        submitted && isCorrectOption ? BrandColor.success :
                            (selected ? BrandColor.accent : Color.clear)
                    )
                )
            Text(strippedOptionText(text, letter: letter))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            mark(isUserCorrect: isUserCorrect, isCorrectOption: isCorrectOption, isUserWrong: isUserWrong)
        }
        .padding(.vertical, BrandSpacing.sm)
        .padding(.horizontal, BrandSpacing.md)
        .frame(minHeight: 44)
        .background(background)
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.md)
                .stroke(borderColor, lineWidth: submitted && isCorrectOption ? 1.5 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
    }

    /// The mark's slot is kept from the start and the mark appears in it on
    /// submit: inserting it then narrowed the option text, which rewrapped.
    private func mark(isUserCorrect: Bool, isCorrectOption: Bool, isUserWrong: Bool) -> some View {
        Image(systemName: "checkmark.circle.fill")
            .hidden()
            .overlay {
                if model.isSubmitted {
                    Image(systemName:
                        isUserCorrect ? "checkmark.circle.fill" :
                            (isCorrectOption ? "checkmark.circle" :
                                (isUserWrong ? "xmark.circle.fill" : "circle"))
                    )
                    .foregroundStyle(
                        isUserCorrect ? BrandColor.successText :
                            (isCorrectOption ? BrandColor.successText :
                                (isUserWrong ? BrandColor.errorText : BrandColor.textSecondary))
                    )
                }
            }
            .accessibilityHidden(true)
    }

    /// Server options sometimes include the letter prefix (e.g. "A) foo")
    /// and sometimes don't. Strip a redundant prefix so we render cleanly.
    private func strippedOptionText(_ text: String, letter: String) -> String {
        let prefixes = ["\(letter)) ", "\(letter). ", "\(letter): "]
        for p in prefixes where text.hasPrefix(p) {
            return String(text.dropFirst(p.count))
        }
        return text
    }

    private func accessibilityLabel(letter: String, text: String, selected: Bool, submitted: Bool, isCorrect: Bool) -> String {
        var parts: [String] = [letter, text]
        if selected { parts.append("selected") }
        if submitted && isCorrect { parts.append("correct answer") }
        return parts.joined(separator: ", ")
    }

    private func explanationRow(question: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
                Text(question.explanation)
                    .font(look == .white ? Font.subheadline : BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            QuizExplanationFooter(model: model, question: question)
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: look == .white ? BrandRadius.answer : BrandRadius.md))
    }

    private func submitButton(quiz: Quiz) -> some View {
        BrandButton(
            "Submit quiz",
            style: .primary,
            isEnabled: model.allAnswered(quiz: quiz)
        ) {
            model.submit()
        }
        .padding(.horizontal, look == .white ? 0 : BrandSpacing.lg)
    }

    private func scoreBanner(quiz: Quiz) -> some View {
        let score = model.score(quiz: quiz)
        let total = quiz.questions.count

        return VStack(spacing: BrandSpacing.sm) {
            Text("\(score) / \(total)")
                .font(look == .white ? .system(size: min(scoreSize, 72), weight: .medium) : BrandFont.largeTitle)
                .foregroundStyle(BrandColor.accentText)
                .accessibilityLabel("You scored \(score) out of \(total)")

            Text(scoreBlurb(correct: score, total: total))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, BrandSpacing.lg)

            BrandButton("New quiz", style: .secondary) {
                model.restart()
            }
            .frame(maxWidth: 220)
            .padding(.top, BrandSpacing.sm)
        }
        .padding(look == .white ? BrandSpacing.xl : BrandSpacing.lg)
        .frame(maxWidth: look == .white ? .infinity : nil)
        .background(
            LinearGradient(
                colors: look == .white ? [BrandColor.accentSoft, BrandColor.accentSoft]
                    : [BrandColor.accent.opacity(0.12), BrandColor.accentLight.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: look == .white ? 26 : BrandRadius.lg))
        .padding(.horizontal, look == .white ? 0 : BrandSpacing.lg)
    }

    private func scoreBlurb(correct: Int, total: Int) -> String {
        guard total > 0 else { return "" }
        let ratio = Double(correct) / Double(total)
        switch ratio {
        case 1.0: return "Perfect — you clearly got the material."
        case 0.75...:  return "Strong work. A couple to revisit."
        case 0.5...:   return "Halfway there. Worth going over the explanations."
        default:       return "That's on the hard side. Take another pass through the chat and try again."
        }
    }
}

/// Under a quiz explanation (iPhone and Mac): no code checks these.
struct QuizExplanationFooter: View {
    let model: QuizViewModel
    let question: QuizQuestion

    var body: some View {
        ExplanationFooter(checked: false, onReport: model.canReport(question) ? { reason in
            Task { await model.report(question, reason: reason) }
        } : nil)
    }
}
