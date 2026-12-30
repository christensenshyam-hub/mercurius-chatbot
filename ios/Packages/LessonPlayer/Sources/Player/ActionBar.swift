import SwiftUI
import DesignSystem

/// The step's one primary action, pinned above the keyboard and inside the
/// safe area. Secondary actions (a hint, Edit, Cancel) sit beside it.
struct ActionBar: View {
    let model: LessonPlayerModel
    /// On white: it stands on the result's fill, which reaches the foot.
    var isOnDock = false
    @Environment(\.brandLook) private var look

    var body: some View {
        #if os(iOS)
        if look == .white { whiteBody } else { classicBody }
        #else
        classicBody
        #endif
    }

    private var classicBody: some View {
        buttons
            .padding(.horizontal, BrandSpacing.lg)
            .padding(.top, BrandSpacing.sm)
            .padding(.bottom, BrandSpacing.sm)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(BrandColor.background.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Divider().opacity(0.4) }
    }

    #if os(iOS)
    private var whiteBody: some View {
        buttons
            .tint(BrandColor.textSecondary)
            .frame(maxWidth: LessonColumn.width)
            .padding(.horizontal, LessonColumn.white.margin)
            .padding(.top, BrandSpacing.sm)
            .padding(.bottom, BrandSpacing.md)
            .frame(maxWidth: .infinity)
            .background { if !isOnDock { BrandColor.background.ignoresSafeArea(edges: .bottom) } }
            .overlay(alignment: .top) { if !isOnDock { BrandColor.border.frame(height: 1) } }
    }
    #endif

    private var buttons: some View {
        let plan = ActionPlan(machine: model.machine)
        return VStack(spacing: BrandSpacing.sm) {
            if let secondary = plan.secondary {
                Button(secondary.title) { model.send(secondary.action) }
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("player.secondary")
            }
            BrandButton(plan.primary.title, style: .primary, isEnabled: plan.primary.enabled) {
                if plan.primary.action == .leaveFinished {
                    model.send(.advance(from: model.step.id))
                } else if let action = plan.primary.playerAction {
                    model.send(action)
                }
            }
            // A new label replaces the old one without a cross-fade (both
            // titles half-drawn). The button keeps its identity, so VoiceOver
            // focus stays on it when "Check answer" becomes "Continue".
            .transaction { $0.animation = nil }
            // The button style animates its press, and the label swap rode
            // that animation as a cross-fade (both titles visible). The old
            // title now leaves in the frame the new one arrives.
            .contentTransition(.identity)
            .accessibilityIdentifier("player.primary")
            .overlay(alignment: .leading) {
                if plan.primary.busy { ProgressView().padding(.leading, BrandSpacing.lg).accessibilityHidden(true) }
            }
        }
    }
}

/// Which actions a step offers, worked out from the machine alone so it's
/// testable without a view.
struct ActionPlan: Equatable {
    enum Kind: Equatable { case check, `continue`, tryAgain, retry, finish, checking, leaveFinished }

    struct Primary: Equatable {
        let title: String
        let enabled: Bool
        let busy: Bool
        let action: Kind
        let playerAction: PlayerAction?
    }

    struct Secondary: Equatable {
        let title: String
        let action: PlayerAction
    }

    let primary: Primary
    let secondary: Secondary?

    init(machine: LessonMachine) {
        let step = machine.currentStep
        let record = machine.currentRecord
        let advance = PlayerAction.advance(from: step.id)
        switch step.kind {
        case .teach:
            primary = Primary(title: PlayerCopy.continue, enabled: true, busy: false, action: .continue, playerAction: advance)
            secondary = nil
        case .finish:
            primary = Primary(title: PlayerCopy.finish, enabled: true, busy: false, action: .leaveFinished, playerAction: advance)
            secondary = nil
        case .activity(let activity):
            switch record.phase {
            case .viewing:
                let isPractice: Bool = { if case .practice = activity.kind { return true }; return false }()
                primary = Primary(title: isPractice ? PlayerCopy.send : PlayerCopy.check, enabled: machine.canSubmit,
                                  busy: false, action: .check, playerAction: .submit)
                // "Show a hint" sits in the step, under the options, so the
                // pinned bar is one action tall at every text size.
                secondary = nil
            case .awaitingGrade:
                let isPractice: Bool = { if case .practice = activity.kind { return true }; return false }()
                primary = Primary(title: isPractice ? PlayerCopy.waitingForMerc : PlayerCopy.checking,
                                  enabled: false, busy: true, action: .checking, playerAction: nil)
                secondary = Secondary(title: PlayerCopy.cancel, action: .cancelEvaluation)
            case .feedback, .done:
                if machine.isCurrentStepResolved {
                    primary = Primary(title: PlayerCopy.continue, enabled: true, busy: false, action: .continue, playerAction: advance)
                    secondary = nil
                } else if case .ungraded? = record.lastSubmission?.status {
                    primary = Primary(title: PlayerCopy.retry, enabled: true, busy: false, action: .retry, playerAction: .retryEvaluation)
                    secondary = Secondary(title: PlayerCopy.editAnswer, action: .tryAgain)
                } else {
                    primary = Primary(title: activity.isDeterministic ? PlayerCopy.tryAgain : PlayerCopy.revise,
                                      enabled: true, busy: false, action: .tryAgain, playerAction: .tryAgain)
                    secondary = nil
                }
            }
        }
    }
}
