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

    @State private var reportFeedback: ReportFeedback?
    @Environment(\.brandLook) private var look

    private var isWhite: Bool { look == .white }

    /// Merc sits on the problem's card ("Your turn" is on).
    private let perches: Bool

    public init(model: PracticeSessionModel, perches: Bool = false, dismissAction: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.perches = perches
        self.dismissAction = dismissAction
    }

    public var body: some View {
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
        .onDisappear { model.leave() }
        .onReturnToApp { await model.returnedToForeground() }
        .announcing(model.arrival)
        .reportFeedbackAlert(reportFeedback)
    }

    // MARK: - Copy (pinned by tests)

    public static let title = "Practice"
    public static let eyebrow = "On your own"
    public static let intro = "A new problem on this skill. Answer it first; Merc checks it when you submit."
    public static func loadingCopy(skill: String) -> String { "Writing a new problem on \(skill)…" }
    public static let privacyNote = "The skill and your question go to Merc to write it."
    public static let submitLabel = "Check my answer"
    public static let correctVerdict = "Correct"
    public static let missVerdict = "Not quite"
    public static let explanationLabel = "See the worked explanation"
    public static let nextLabel = "Try another"
    public static let harderLabel = "Try a harder one"
    public static let reportLabel = ExplanationLabel.report
    public static let replacementLabel = "Get a replacement"
    public static let reportedNote = "Thanks. This problem won't count toward anything."
    public static let invalidatedNote = "Merc rechecked: this problem had a mistake in it. It won't count toward anything."
    public static let transientNote = "Results from this screen aren't saved."
    public static let saveFailedNote = "Merc checked your answer, but it didn't save on this device."
    public static let saveRetryLabel = "Try saving again"
    /// Only while the server checks the question on screen (`isBeingChecked`).
    public static let checkingCopy = "Merc is checking his work…"
    public static let thinkingCopy = "Merc is thinking…"
    public static let questionRetry = "Merc's question didn't load."

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Group {
                if isWhite {
                    Text(Self.eyebrow).font(BrandFont.caption.weight(.medium))
                } else {
                    Text(Self.eyebrow.uppercased())
                        .font(BrandFont.caption.weight(.heavy))
                        .tracking(1.1)
                }
            }
            .foregroundStyle(BrandColor.accentText)
            .accessibilityHidden(true)
            // On white the question is the largest thing on the page.
            Text(skillTitle)
                .font(isWhite ? BrandFont.bodyEmphasized : BrandFont.title)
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
                PracticeItemPanel(state: state, notice: model.notice, driver: model, perches: perches,
                              onReport: { report($0, explanation: true) })
                if model.saveFailed { UnsavedAnswerNote { model.retrySave() } }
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
                BrandButton("Try again", style: .primary) { Task { await model.retry() } }
                    .frame(maxWidth: 240)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, BrandSpacing.xl)
    }

    private func isInvalid(_ state: PracticeItemState) -> Bool {
        if case .invalid = state.stage { return true }
        return false
    }

    // MARK: - After submitting

    @ViewBuilder
    private func afterItem(_ state: PracticeItemState) -> some View {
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
            itemReportMenu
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
        .modifier(NoteSurface())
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
        // A report changes colour only (docs/white-ui/PLAN.md §2.5).
        .brandButtonShape(.classic)
    }

    @ViewBuilder
    private func footer(_ state: PracticeItemState) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            // An explanation on screen has it beside its label.
            if !state.reported, !state.showsExplanation { itemReportMenu }
            if !model.savesResults {
                Text(Self.transientNote)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The existing reporting path (`POST /api/report`, surface `practice`).
    private var itemReportMenu: some View {
        ReportProblemMenu(hint: "Tell us this problem looks wrong. It won't count, and you can get another.",
                          onReport: { report($0, explanation: false) })
            .disabled(model.current == nil)
    }

    private func report(_ reason: ReportReason, explanation: Bool) {
        Task { @MainActor in
            let outcome = await model.report(reason: reason, explanation: explanation)
            reportFeedback = ReportFeedback(outcome)
        }
    }

}

extension View {
    /// Run `action` when the app comes back from the background (not after a
    /// glance at Control Center, which leaves connections alone).
    public func onReturnToApp(_ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(ReturnToApp(action: action))
    }

    /// Say that a question is ready, once, leaving VoiceOver's focus where it is.
    public func announcing(_ arrival: PracticeArrival?) -> some View {
        onChange(of: arrival) { _, arrival in
            if let arrival { AccessibilityNotification.Announcement(arrival.text).post() }
        }
    }
}

private struct ReturnToApp: ViewModifier {
    let action: @MainActor () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasAway = false

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if phase == .background { wasAway = true }
            guard phase == .active, wasAway else { return }
            wasAway = false
            Task { await action() }
        }
    }
}

/// A checked answer the device couldn't save: said plainly, with another try
/// (Practice, and Study's sessions). Nothing else on the screen stops.
public struct UnsavedAnswerNote: View {
    let onRetry: () -> Void
    @Environment(\.brandLook) private var look

    public init(onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: look == .white ? BrandSpacing.sm : 0) {
            Label(PracticeView.saveFailedNote, systemImage: "exclamationmark.circle")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if look == .white {
                Button(action: onRetry) {
                    Text(PracticeView.saveRetryLabel)
                        .font(BrandFont.caption.weight(.semibold))
                        .foregroundStyle(BrandColor.accentText)
                        .padding(.vertical, BrandSpacing.sm)
                        .padding(.horizontal, BrandSpacing.lg)
                        .frame(minHeight: 44)
                        .controlSurface(radius: 22, style: .circular)
                }
                .buttonStyle(BrandPressStyle())
            } else {
                Button(PracticeView.saveRetryLabel, action: onRetry)
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                    .frame(minHeight: 44)
            }
        }
        .accessibilityElement(children: .contain)
        .modifier(NoteSurface())
    }
}

/// A note of the page's own: a hairline round it on white.
private struct NoteSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.padding(BrandSpacing.lg).frame(maxWidth: .infinity, alignment: .leading).hairlineCard()
        } else {
            content
        }
    }
}
