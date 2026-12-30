import SwiftUI
import ChatFeature
import DesignSystem
import NetworkingKit

/// A Quick review, a built test or topic practice (spec §7). Practice shows
/// each item's verdict (and, after a miss, one targeted question) before the
/// next; a test holds every answer until "Submit test", then reviews. The
/// results screen only reads what was recorded.
struct StudySessionView: View {
    @Bindable var model: StudySessionModel
    let onStartFollowUp: ([StudyPlanEntry], Bool) -> Void
    let onClose: () -> Void

    @State private var confirmLeave = false
    @Environment(\.brandLook) private var look

    private var isWhite: Bool { look == .white }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: isWhite ? 20 : BrandSpacing.lg) {
                    header
                    content
                }
                .padding(.horizontal, isWhite ? 20 : BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(PracticeScroll(model.current))
            .background(BrandColor.background)
            .navigationTitle(model.feedback ? "Practice" : StudyCopy.testModeLabel)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if model.leavingLosesWork { confirmLeave = true } else { close() }
                    }
                    .foregroundStyle(BrandColor.accentText)
                }
            }
        }
        .task { await model.start() }
        .onDisappear { model.leave() }
        .onReturnToApp { await model.returnedToForeground() }
        .announcing(model.arrival)
        .brandPrompts {
            $0.confirmationDialog(StudyCopy.leaveTitle, isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { close() }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text(model.losesCheckedAnswers ? StudyCopy.leaveUnsaved : StudyCopy.leaveTransient)
            }
        }
        #if os(iOS)
        // An answer in progress is never lost to a stray swipe.
        .interactiveDismissDisabled(true)
        #endif
    }

    private func close() {
        model.leave()
        if model.phase == .results { model.finish() }
        onClose()
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            // On white the question is the largest thing on the page.
            Text(model.session.title)
                .font(isWhite ? BrandFont.bodyEmphasized : BrandFont.title)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(model.feedback ? StudyCopy.practiceModeDetail : StudyCopy.testModeDetail)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.phase == .ready, !model.reviewing, model.expectedTotal > 0 {
                Text(StudyCopy.position(model.index, of: model.expectedTotal))
                    .font(isWhite ? .subheadline : BrandFont.caption.weight(.semibold))
                    .foregroundStyle(isWhite ? BrandColor.textSecondary : BrandColor.accentText)
                    .padding(.top, isWhite ? BrandSpacing.sm : 0)
                #if os(iOS)
                if isWhite, SessionSteps.shows(total: model.expectedTotal) {
                    SessionSegments(index: model.index, total: model.expectedTotal)
                        .padding(.top, BrandSpacing.xs)
                }
                #endif
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: BrandSpacing.md) {
                ProgressView().controlSize(.large)
                Text(StudyCopy.loading(count: model.entries.count))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                Text(PracticeView.privacyNote)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, BrandSpacing.xl)
            .accessibilityElement(children: .combine)
        case .failed(let reason, let retryable):
            VStack(spacing: BrandSpacing.md) {
                Text(reason)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if retryable {
                    BrandButton(StudyCopy.tryAgain, style: .primary) { Task { await model.retryLoad() } }
                        .frame(maxWidth: 240)
                }
                BrandButton("Close", style: .ghost, action: close)
                    .frame(maxWidth: 240)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BrandSpacing.xl)
        case .support:
            CrisisSupportView(closeTitle: "Close", onClose: close)
        case .ready:
            if let state = model.current {
                if model.shortfall > 0, model.index == 0 || model.isLastQuestion, !model.reviewing {
                    note(StudyCopy.shortSession(got: model.states.count, asked: model.entries.count),
                         systemImage: "info.circle")
                }
                PracticeItemPanel(state: state, notice: model.notice, driver: model,
                                  collectsOnly: !model.feedback && !model.reviewing, onReport: { report($0, explanation: true) })
                if model.saveFailed { UnsavedAnswerNote { model.retrySave() } }
                actions(for: state)
            }
        case .results:
            resultsView
        }
    }

    @ViewBuilder
    private func actions(for state: PracticeItemState) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if state.reported {
                note(PracticeView.reportedNote, systemImage: "flag")
                if case .failed(let reason)? = model.reportOutcome {
                    Text("The report didn't send: \(reason)")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
            } else if state.invalidatedByMerc {
                note(PracticeView.invalidatedNote, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            }
            if model.canReplace || model.replacing {
                BrandButton(PracticeView.replacementLabel, style: .secondary, isEnabled: !model.replacing) {
                    Task { await model.replaceCurrent() }
                }
                .overlay(alignment: .trailing) {
                    if model.replacing {
                        ProgressView().controlSize(.small).padding(.trailing, BrandSpacing.md)
                            .accessibilityLabel("Writing a replacement question")
                    }
                }
            }
            if model.reviewing {
                BrandButton(StudyCopy.backToResults, style: .primary) { model.backToResults() }
            } else if model.feedback {
                if model.isWaitingForNext {
                    loadingMoreRow
                } else if model.canAdvance {
                    stalledRow
                    BrandButton(model.isLastQuestion ? StudyCopy.seeResults : StudyCopy.nextQuestion,
                                style: .primary) { model.advance() }
                }
            } else {
                testNavigation
            }
            // An explanation on screen has it beside its label.
            if !state.reported, !state.showsExplanation {
                ReportProblemMenu(hint: "Tell us this question looks wrong. It won't count.", onReport: { report($0, explanation: false) })
            }
        }
        // A report changes colour only (docs/white-ui/PLAN.md §2.5).
        .brandButtonShape(state.reported ? .classic : .standard)
    }

    private var testNavigation: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                if model.index > 0 {
                    BrandButton(StudyCopy.previousQuestion, style: .secondary) { model.goBack() }
                }
                if model.index < model.states.count - 1 {
                    BrandButton(StudyCopy.nextQuestion, style: .secondary) { model.advance() }
                }
            }
            if model.isWaitingForNext {
                loadingMoreRow
            } else if model.index == model.states.count - 1 {
                Text(StudyCopy.unansweredWarning)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                stalledRow
                BrandButton(StudyCopy.submitTest, style: .primary, isEnabled: !model.submitting) {
                    Task { await model.submitTest() }
                }
                .overlay(alignment: .trailing) {
                    if model.submitting {
                        ProgressView().controlSize(.small).padding(.trailing, BrandSpacing.md)
                            .accessibilityLabel("Checking your answers")
                    }
                }
            }
        }
    }

    /// The student reached a question that isn't written yet: not an error,
    /// and not a dead end.
    private var loadingMoreRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: BrandSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(StudyCopy.loadingMore)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            smallButton(StudyCopy.stopWriting) { model.stopWriting() }
        }
    }

    /// The next questions stopped coming: what happened, and another try. The
    /// ones here still work.
    @ViewBuilder
    private var stalledRow: some View {
        if let stalled = model.stalled, !model.hasNext {
            VStack(alignment: .leading, spacing: isWhite ? BrandSpacing.sm : 0) {
                note(stalled.reason, systemImage: "exclamationmark.circle")
                if stalled.retryable {
                    smallButton(StudyCopy.tryAgain) { Task { await model.retryLoad() } }
                        .disabled(model.submitting)
                }
            }
        }
    }

    // MARK: - Results

    private var resultsView: some View {
        let results = model.results
        return VStack(alignment: .leading, spacing: BrandSpacing.md) {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(results.graded > 0 ? StudyCopy.score(correct: results.correct, of: results.graded)
                                        : StudyCopy.nothingGraded)
                    .fontWeight(isWhite ? .medium : nil)
                    .brandType(.lessonTitle, night: BrandFont.title)
                    .foregroundStyle(BrandColor.text)
                    .accessibilityAddTraits(.isHeader)
                if let key = results.keyMistake {
                    Text(key)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                } else if results.graded > 0 {
                    Text(StudyCopy.allCorrect)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.saveFailed { UnsavedAnswerNote { model.retrySave() } }
            if !model.feedback {
                ForEach(Array(model.states.enumerated()), id: \.element.item.itemId) { offset, state in
                    reviewRow(offset: offset, state: state)
                }
            }
            if !results.missedSkills.isEmpty {
                BrandButton(StudyCopy.retryMissed, style: .primary) {
                    model.finish()
                    onStartFollowUp(model.retryPlan, false)
                }
            } else if results.graded > 0 {
                BrandButton(StudyCopy.harder, style: .primary) {
                    model.finish()
                    onStartFollowUp(model.entries, true)
                }
            }
            BrandButton(StudyCopy.finish, style: .ghost) { close() }
        }
    }

    private func reviewRow(offset: Int, state: PracticeItemState) -> some View {
        let outcome = model.session.outcomes[state.item.itemId]
        let label: (String, String) = {
            if state.isExcluded { return ("Not counted", "flag") }
            guard let outcome else {
                return (state.answer == nil ? StudyCopy.notAnswered : StudyCopy.notGraded, "circle.dashed")
            }
            return outcome.correct ? ("Correct", "checkmark.circle") : ("Not quite", "arrow.uturn.backward.circle")
        }()
        return Button {
            Task { await model.openReview(offset) }
        } label: {
            StudyReviewRow(number: offset + 1, question: state.item.question, verdict: label.0, icon: label.1)
        }
        .rowPress(isWhite)
        .accessibilityLabel("Question \(offset + 1), \(label.0): \(InlineMarkdown.spoken(state.item.question))")
        .accessibilityHint("Opens this question to review it")
    }

    // MARK: - Pieces

    @ViewBuilder
    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        #if os(iOS)
        if isWhite { WhiteSmallButton(title: title, action: action) } else { classicSmallButton(title, action: action) }
        #else
        classicSmallButton(title, action: action)
        #endif
    }

    private func classicSmallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(BrandColor.accentText)
            .frame(minHeight: 44)
    }

    private func note(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func report(_ reason: ReportReason, explanation: Bool) {
        Task { await model.report(reason: reason, explanation: explanation) }
    }
}

/// One question in the "Review" list: its number, the question, how it went.
struct StudyReviewRow: View {
    let number: Int
    let question: String
    let verdict: String
    let icon: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The verdict beside the question; under it at accessibility sizes,
        // where a narrow column broke "Correct" in two.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: BrandSpacing.sm))
        layout {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Text("\(number).")
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                // Whole: a question cut short can lose the rest of a formula.
                Text(InlineMarkdown.attributed(question))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Label(verdict, systemImage: icon)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
        }
        .modifier(ReviewRowSurface())
    }
}

private struct ReviewRowSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content
                .padding(.vertical, BrandSpacing.md)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .controlSurface()
                .contentShape(Rectangle())
        } else {
            content
                .padding(BrandSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.controlEdge, lineWidth: 1))
                .contentShape(Rectangle())
        }
    }
}
