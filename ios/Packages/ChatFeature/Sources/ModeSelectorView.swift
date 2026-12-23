import SwiftUI
import DesignSystem
import NetworkingKit

/// The chat header's title: this chat's mode, and the menu that changes it.
/// Choosing a mode for the first time shows an explainer sheet; after that
/// it switches directly.
///
/// "Answer first" and "Guide me first" are both the server's `socratic`
/// mode: choosing one flips an ordinary thread's style in place
/// (`ChatViewModel.setTutoring`). Debate and Discussion open their own
/// thread. With coaching off an ordinary chat always guides first, so
/// "Answer first" isn't offered.
struct ModeSelectorView: View {
    @Bindable var model: ChatViewModel

    /// The explainer shown the first time a mode is chosen; nil when none
    /// is up.
    @State private var pendingDescription: ModeDescription?

    static let menuIdentifier = "chat.modeMenu"

    /// One mode the menu offers.
    enum Choice: Hashable, Identifiable {
        case answerFirst, guideFirst, debate, discussion

        var id: Self { self }

        var title: String {
            switch self {
            case .answerFirst: return TutoringStyle.answerFirst.displayName
            case .guideFirst: return TutoringStyle.guideFirst.displayName
            case .debate: return ChatMode.debate.displayName
            case .discussion: return ChatMode.discussion.displayName
            }
        }

        var mode: ChatMode {
            switch self {
            case .answerFirst, .guideFirst: return .socratic
            case .debate: return .debate
            case .discussion: return .discussion
            }
        }
    }

    static func choices(coach: Bool) -> [Choice] {
        coach ? [.answerFirst, .guideFirst, .debate, .discussion] : [.guideFirst, .debate, .discussion]
    }

    static func selected(mode: ChatMode, answersFirst: Bool, coach: Bool) -> Choice {
        switch mode {
        case .socratic: return coach && answersFirst ? .answerFirst : .guideFirst
        case .debate: return .debate
        case .discussion: return .discussion
        }
    }

    /// The menu's VoiceOver label.
    static func menuTitle(for choice: Choice) -> String { "Mode: \(choice.title)" }

    private var coach: Bool { model.coachEnabled }
    private var selection: Choice {
        Self.selected(mode: model.currentMode, answersFirst: model.answersFirst, coach: coach)
    }

    var body: some View {
        modeMenu
            .alert(
                "Couldn't switch modes",
                isPresented: Binding(
                    get: { model.modeSwitchError != nil },
                    set: { if !$0 { model.clearModeSwitchError() } }
                )
            ) {
                Button("OK", role: .cancel) { model.clearModeSwitchError() }
            } message: {
                Text(model.modeSwitchError ?? "")
            }
            .sheet(item: $pendingDescription) { description in
                ModeDescriptionSheet(description: description) {
                    // Runs once the sheet is acknowledged and the mode is
                    // marked seen.
                    continueIntoMode(description)
                }
            }
    }

    /// The modes are a picker inside the menu, so VoiceOver and the menu's
    /// checkmark both say which is on.
    private var modeMenu: some View {
        let isSwitching = model.modeSwitchInFlight != nil
        return Menu {
            Picker("Mode", selection: Binding(get: { selection }, set: { choose($0) })) {
                ForEach(Self.choices(coach: coach)) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Text(selection.title)
                    .font(BrandFont.subheading)
                    .foregroundStyle(BrandColor.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if isSwitching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down")
                        .font(BrandFont.caption.weight(.semibold))
                        .foregroundStyle(BrandColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        // No switching mid-reply or mid-switch: Debate and Discussion open
        // another thread, which would abandon the answer.
        .disabled(isSwitching || isReplying)
        // The title sits between the header's buttons, so it stops growing
        // at AX1; a long press shows it large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityShowsLargeContentViewer {
            Text(selection.title)
        }
        .accessibilityLabel(Self.menuTitle(for: selection))
        .accessibilityHint("Shows the ways Merc can chat")
        .accessibilityIdentifier(Self.menuIdentifier)
    }

    /// Whether a reply is being produced (sending or streaming).
    private var isReplying: Bool {
        switch model.phase {
        case .sending, .streaming: return true
        case .idle, .failed: return false
        }
    }

    // MARK: - Actions

    private func choose(_ choice: Choice) {
        guard choice != selection else { return }
        switch choice {
        case .answerFirst:
            // The default: no explainer.
            Task { await model.setTutoring(.answerFirst) }
        case .guideFirst:
            let description = coach ? ModeDescription.guideMeFirst : .description(for: .socratic)
            explainThen(description)
        case .debate, .discussion:
            explainThen(.description(for: choice.mode))
        }
    }

    /// The explainer the first time, straight to the mode after that.
    private func explainThen(_ description: ModeDescription) {
        if ModeDescriptionStore.hasSeen(description.mode) {
            continueIntoMode(description)
        } else {
            pendingDescription = description
        }
    }

    private func continueIntoMode(_ description: ModeDescription) {
        Task {
            if description == .guideMeFirst {
                await model.setTutoring(.guideFirst)
            } else {
                await model.switchMode(to: description.mode)
            }
        }
    }
}
