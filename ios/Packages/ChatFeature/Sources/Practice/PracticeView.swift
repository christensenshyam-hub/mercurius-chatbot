import SwiftUI
import DesignSystem
import NetworkingKit

/// "Practice this" / "Try one on your own" (Spec R2 Pass 2): one fresh,
/// independent item on a skill, shown the moment it is written. The student
/// answers first; the solution stays hidden until they submit (it is not on
/// the device before then). A miss gets a brief verdict and one targeted
/// question; the worked explanation is one tap away; "Try another" and
/// "Done" are always there. Nothing has to be finished: Done closes it at
/// any point.
public struct PracticeView: View {
    @State private var model: PracticeSessionModel
    private let dismissAction: () -> Void

    @State private var feedbackTyped = ""
    @State private var reportFeedback: ReportFeedback?
    @FocusState private var answerFocused: Bool

    public init(model: PracticeSessionModel, dismissAction: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.dismissAction = dismissAction
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                    header
                    content
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BrandColor.background)
            .navigationTitle(Self.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: dismissAction)
                        .fontWeight(.semibold)
                        .foregroundStyle(BrandColor.accentText)
                }
            }
        }
        .task { await model.start() }
        // A draft belongs to its item's question: "Try another" starts empty.
        .onChange(of: model.current?.item.itemId) { _, _ in feedbackTyped = "" }
        .reportFeedbackAlert(reportFeedback)
    }

    // MARK: - Copy (pinned by tests)

    static let title = "Practice"
    static let eyebrow = "On your own"
    static let intro = "A new problem on this skill. Answer it first; Merc checks it when you submit."
    static func loadingCopy(skill: String) -> String { "Writing a new problem on \(skill)…" }
    static let privacyNote = "The skill and your question go to Merc to write it."
    static let submitLabel = "Check my answer"
    static let correctVerdict = "Correct"
    static let missVerdict = "Not quite"
    static let explanationLabel = "See the worked explanation"
    static let nextLabel = "Try another"
    static let harderLabel = "Try a harder one"
    static let reportLabel = "Report a problem"
    static let replacementLabel = "Get a replacement"
    static let reportedNote = "Thanks. This problem won't count toward anything."
    static let invalidatedNote = "Merc rechecked: this problem had a mistake in it. It won't count toward anything."
    static let transientNote = "Results from this screen aren't saved."
    static let thinkingCopy = "Merc is thinking…"
    static let questionRetry = "Merc's question didn't load."

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(Self.eyebrow.uppercased())
                .font(BrandFont.caption.weight(.heavy))
                .tracking(1.1)
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
            Text(skillTitle)
                .font(BrandFont.title)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Practice on your own: \(skillTitle)")
            Text(Self.intro)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var skillTitle: String {
        let skill = model.launch.skill
        let name = skill.skill.isEmpty ? skill.topic : skill.skill
        return name.isEmpty ? skill.subject : "\(skill.subject) · \(name)"
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            loadingView
        case .failed(let reason, let retryable):
            failureView(reason: reason, retryable: retryable)
        case .support:
            CrisisSupportView(closeTitle: "Close", onClose: dismissAction)
        case .ready:
            if let state = model.current {
                itemCard(state)
                afterItem(state)
            }
        }
    }

    private var loadingView: some View {
        VStack(spacing: BrandSpacing.md) {
            ProgressView().controlSize(.large)
            Text(Self.loadingCopy(skill: model.launch.skill.skill.isEmpty
                                  ? model.launch.skill.subject : model.launch.skill.skill))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
            Text(Self.privacyNote)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, BrandSpacing.xl)
        .accessibilityElement(children: .combine)
    }

    private func failureView(reason: String, retryable: Bool) -> some View {
        VStack(spacing: BrandSpacing.md) {
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 36))
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
            Text(reason)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if retryable {
                BrandButton("Try again", style: .primary) { Task { await model.next() } }
                    .frame(maxWidth: 240)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, BrandSpacing.xl)
    }

    // MARK: - The item

    private func itemCard(_ state: PracticeItemState) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(InlineMarkdown.attributed(state.item.question))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(InlineMarkdown.spoken(state.item.question))

            switch state.item.responseType {
            case .singleChoice:
                ForEach(Array(state.item.choices.enumerated()), id: \.element.id) { index, choice in
                    choiceRow(state, index: index, choice: choice)
                }
            case .numeric:
                numericField(state)
            }

            if let unclear = unclearMessage(state) {
                Label(unclear, systemImage: "questionmark.circle")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = model.notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if state.acceptsAnswer || state.stage == .grading {
                BrandButton(Self.submitLabel, style: .primary,
                            isEnabled: state.canSubmit) {
                    answerFocused = false
                    Task { await model.submit() }
                }
                .overlay(alignment: .trailing) {
                    if state.stage == .grading {
                        ProgressView().controlSize(.small).padding(.trailing, BrandSpacing.md)
                            .accessibilityLabel("Checking your answer")
                    }
                }
            }
        }
        .padding(BrandSpacing.lg)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg)
                .stroke(BrandColor.border, lineWidth: 1)
        )
    }

    private func unclearMessage(_ state: PracticeItemState) -> String? {
        switch state.stage {
        case .unclear(let message), .invalid(let message): return message
        default: return nil
        }
    }

    private func isInvalid(_ state: PracticeItemState) -> Bool {
        if case .invalid = state.stage { return true }
        return false
    }

    /// The `CheckQuizCard` row layout. Before grading a pick is marked with
    /// a word and a glyph; after it, only the student's own pick is marked
    /// (with its verdict in words) — the key appears only in the worked
    /// explanation, when asked for.
    private func choiceRow(_ state: PracticeItemState, index: Int, choice: CoachChoice) -> some View {
        let picked = state.selectedChoiceId == choice.id
        let graded = state.result
        let enabled = state.acceptsAnswer && state.stage != .grading
        let mark: (String, String)? = {
            guard picked else { return nil }
            switch graded?.outcome {
            case .correct?: return ("Your answer, correct", "checkmark.circle.fill")
            case .incorrect?: return ("Your answer, not correct", "xmark.circle")
            default: return ("Selected", "largecircle.fill.circle")
            }
        }()
        return Button {
            model.select(choiceId: choice.id)
        } label: {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Text(ChatAnnouncement.letter(index))
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.attributed(choice.label))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let mark {
                    Image(systemName: mark.1)
                        .foregroundStyle(picked ? BrandColor.accentText : BrandColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, BrandSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(BrandColor.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.sm)
                    .stroke(picked ? BrandColor.accent : BrandColor.border, lineWidth: picked ? 2 : 1)
            )
            .contentShape(Rectangle())
            .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("\(ChatAnnouncement.letter(index)), \(InlineMarkdown.spoken(choice.label))")
        .accessibilityValue(mark?.0 ?? "")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func numericField(_ state: PracticeItemState) -> some View {
        HStack(spacing: BrandSpacing.sm) {
            TextField(text: Binding(get: { model.current?.typedAnswer ?? "" },
                                    set: { model.setTypedAnswer($0) }),
                      prompt: Text("Your answer").foregroundStyle(BrandColor.textSecondary)) {
                Text("Your answer")
            }
            .textFieldStyle(.plain)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            .focused($answerFocused)
            .submitLabel(.done)
            .onSubmit { Task { await model.submit() } }
            .disabled(!state.acceptsAnswer || state.stage == .grading)
            .padding(.vertical, 10)
            .padding(.horizontal, BrandSpacing.sm)
            .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.sm)
                    .stroke(answerFocused ? BrandColor.accent : BrandColor.border, lineWidth: 1)
            )
            .accessibilityLabel(state.item.unit.map { "Your answer, in \($0)" } ?? "Your answer")
            if let unit = state.item.unit {
                Text(unit)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - After submitting

    @ViewBuilder
    private func afterItem(_ state: PracticeItemState) -> some View {
        if let result = state.result {
            verdictCard(state, result: result)
        }
        if state.reported {
            reportedCard
        } else if state.invalidatedByMerc {
            invalidatedCard
        } else if state.result != nil {
            nextActions(state)
        } else if isInvalid(state) {
            VStack(spacing: BrandSpacing.sm) {
                BrandButton(Self.replacementLabel, style: .primary) { Task { await model.next() } }
                BrandButton("Done", style: .ghost, action: dismissAction)
            }
        }
        if state.result != nil || state.reported || isInvalid(state) {
            footer(state)
        } else {
            reportMenu
        }
    }

    private func verdictCard(_ state: PracticeItemState, result: PracticeGradeResult) -> some View {
        let correct = result.outcome == .correct
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Label(correct ? Self.correctVerdict : Self.missVerdict,
                  systemImage: correct ? "checkmark.seal.fill" : "arrow.uturn.backward.circle")
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(correct ? BrandColor.successText : BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            if correct {
                // Spec §7: for correct reasoning, briefly reinforce and move
                // on. No new question follows a correct item.
                if let explanation = result.explanation {
                    Text(InlineMarkdown.attributed(explanation))
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                if let slip = PracticeItemState.slipNote(reason: result.reason) {
                    Text(slip)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                feedbackPanel(state)
                explanationBlock(state)
            }
        }
        .padding(BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: BrandRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg)
                .strokeBorder(BrandColor.accent.opacity(0.35), lineWidth: 1)
        )
    }

    /// The one targeted question after a miss, and its short exchange.
    @ViewBuilder
    private func feedbackPanel(_ state: PracticeItemState) -> some View {
        if let feedback = state.feedback {
            if let verdict = feedback.verdict {
                Text(InlineMarkdown.attributed(verdict))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(feedback.exchange.enumerated()), id: \.offset) { _, line in
                Text(InlineMarkdown.attributed(line.fromStudent ? "You: \(line.text)" : line.text))
                    .font(BrandFont.caption)
                    .foregroundStyle(line.fromStudent ? BrandColor.textSecondary : BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let question = feedback.question, feedback.isOpen {
                feedbackQuestion(state, feedback: feedback, question: question)
            }
        }
        if state.feedbackInFlight {
            HStack(spacing: BrandSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(Self.thinkingCopy)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        } else if state.feedbackFailed, state.feedback == nil {
            HStack(spacing: BrandSpacing.sm) {
                Text(Self.questionRetry)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if state.canRetryFeedback {
                    chip("Retry", systemImage: "arrow.clockwise") { Task { await model.requestFeedback() } }
                }
            }
        }
    }

    private func feedbackQuestion(_ state: PracticeItemState, feedback: PracticeItemState.Feedback,
                                  question: String) -> some View {
        let interactive = feedback.pendingReply == nil && !state.feedbackInFlight
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                MercMascot(.idle, size: 20, presentation: .bust, emphasis: .badge, idleLife: false)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text(MercAsksCard.heading.uppercased())
                    .font(BrandFont.caption.weight(.heavy))
                    .tracking(1.1)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
            }
            Text(InlineMarkdown.attributed(question))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Merc asks: \(InlineMarkdown.spoken(question))")
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(feedback.choices.enumerated()), id: \.element.id) { index, choice in
                Button {
                    Task { await model.answerFeedback(.choice(choice.id)) }
                } label: {
                    HStack(alignment: .top, spacing: BrandSpacing.sm) {
                        Text(ChatAnnouncement.letter(index))
                            .font(BrandFont.bodyEmphasized)
                            .foregroundStyle(BrandColor.accentText)
                            .accessibilityHidden(true)
                        Text(InlineMarkdown.attributed(choice.label))
                            .font(BrandFont.body)
                            .foregroundStyle(BrandColor.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, BrandSpacing.sm)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(BrandColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.border, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!interactive)
                .accessibilityLabel("\(ChatAnnouncement.letter(index)), \(InlineMarkdown.spoken(choice.label))")
                .accessibilityHint(interactive ? "Double-tap to answer Merc's question with this" : "")
            }
            HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
                TextField(text: $feedbackTyped,
                          prompt: Text(MercAsksCard.fieldPrompt).foregroundStyle(BrandColor.textSecondary),
                          axis: .vertical) {
                    Text(MercAsksCard.fieldPrompt)
                }
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .padding(.vertical, 8)
                .padding(.horizontal, BrandSpacing.sm)
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.border, lineWidth: 1))
                .disabled(!interactive)
                .accessibilityLabel("Your answer to Merc's question")
                .onChange(of: feedbackTyped) { _, new in
                    if new.utf16.count > CoachReplyPayload.textLimit {
                        feedbackTyped = new.cappedUTF16(CoachReplyPayload.textLimit)
                    }
                }
                Button {
                    let text = feedbackTyped
                    feedbackTyped = ""
                    Task {
                        // Preserve the draft (spec §5.5): a reply that comes
                        // back (failed, stale) is put back in the field,
                        // unless the student has typed something new since.
                        let taken = await model.answerFeedback(.text(text))
                        if !taken, feedbackTyped.isEmpty { feedbackTyped = text }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .resizable()
                        .frame(width: 30, height: 30)
                        .foregroundStyle(interactive && !feedbackTyped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? BrandColor.accent : BrandColor.textSecondary.opacity(0.5))
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(!interactive || feedbackTyped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send answer to Merc")
            }
            Button {
                Task { await model.answerFeedback(.choice(CoachChoice.unsureId)) }
            } label: {
                Label(MercAsksCard.unsureLabel, systemImage: "questionmark.circle")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!interactive)
            .accessibilityHint(interactive ? "Tells Merc you'd like a clue" : "")
        }
    }

    /// The worked explanation, on request (opened automatically when the
    /// exchange ended in one).
    @ViewBuilder
    private func explanationBlock(_ state: PracticeItemState) -> some View {
        if state.explanationShown, let explanation = state.workedExplanation {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Label("Worked explanation", systemImage: "lightbulb")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                if let solution = state.result?.solution {
                    Text("Answer: \(solution)")
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(InlineMarkdown.attributed(explanation))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.md))
        } else if state.canShowExplanation {
            chip(Self.explanationLabel, systemImage: "lightbulb") { model.showExplanation() }
        }
    }

    /// Advance at once: no new item comes on its own.
    private func nextActions(_ state: PracticeItemState) -> some View {
        let correct = state.result?.outcome == .correct
        return VStack(spacing: BrandSpacing.sm) {
            if correct {
                BrandButton(Self.harderLabel, style: .primary) { Task { await model.next(harder: true) } }
                BrandButton(Self.nextLabel, style: .secondary) { Task { await model.next() } }
            } else {
                BrandButton(Self.nextLabel, style: .primary) { Task { await model.next() } }
            }
            BrandButton("Done", style: .ghost, action: dismissAction)
        }
    }

    private var invalidatedCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Label(Self.invalidatedNote, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            BrandButton(Self.replacementLabel, style: .primary) { Task { await model.next() } }
            BrandButton("Done", style: .ghost, action: dismissAction)
        }
    }

    private var reportedCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Label(Self.reportedNote, systemImage: "flag")
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if case .failed(let reason)? = model.reportOutcome {
                Text("The report didn't send: \(reason)")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            BrandButton(Self.replacementLabel, style: .primary) { Task { await model.next() } }
            BrandButton("Done", style: .ghost, action: dismissAction)
        }
    }

    @ViewBuilder
    private func footer(_ state: PracticeItemState) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            if !state.reported { reportMenu }
            if !model.savesResults {
                Text(Self.transientNote)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The existing reporting path (`POST /api/report`, surface `practice`).
    private var reportMenu: some View {
        Menu {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(reason.title) {
                    Task { @MainActor in
                        let outcome = await model.report(reason: reason)
                        reportFeedback = ReportFeedback(outcome)
                    }
                }
            }
        } label: {
            Label(Self.reportLabel, systemImage: "flag")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .frame(minHeight: 44)
        }
        .disabled(model.current == nil)
        .accessibilityHint("Tell us this problem looks wrong. It won't count, and you can get another.")
    }

    private func chip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(BrandFont.caption)
                .lineLimit(1...3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .padding(.horizontal, BrandSpacing.sm)
                .foregroundStyle(BrandColor.accentText)
                .overlay(Capsule().strokeBorder(BrandColor.accent.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityLabel(title)
    }
}
