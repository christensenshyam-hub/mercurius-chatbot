import SwiftUI
import DesignSystem
import NetworkingKit

/// The chat header's title: this chat's mode, and what changes it. On white
/// that is a pill with a sheet (`ModeSheet`); in the night look, a menu.
/// Choosing a mode for the first time shows an explainer sheet; after that
/// it switches directly. On white Mars and Luna come in instead of the sheet
/// (`HandoffController`), which can still be read from the mode sheet.
///
/// "Answer first" and "Guide me first" are both the server's `socratic`
/// mode: choosing one flips an ordinary thread's style in place
/// (`ChatViewModel.setTutoring`). Debate and Discussion open their own
/// thread. With coaching off an ordinary chat always guides first, so
/// "Answer first" isn't offered.
struct ModeSelectorView: View {
    @Bindable var model: ChatViewModel
    var newChatStartsModes = false
    /// One of this view's sheets is up: the page behind it keeps still.
    var isExplaining: Binding<Bool> = .constant(false)
    /// Each change closes them (`ChatView.dismissSheetsToken`).
    var dismissSheetsToken = 0
    /// White iPhone: who hands over when the mode changes.
    var handoff: HandoffController?

    #if os(iOS)
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    /// What is up over the chat. One at a time: iOS closes the modes before
    /// it opens an explanation, because their ids differ.
    private enum Route: Identifiable {
        case modes
        /// The first time a mode is chosen; or read again from the modes,
        /// which changes nothing.
        case explanation(ModeDescription, isRereading: Bool)

        var id: String {
            switch self {
            case .modes: "modes"
            case .explanation(let description, let isRereading):
                (isRereading ? "reread-" : "explain-") + description.mode.rawValue
            }
        }
    }

    @State private var sheet: Route?
    /// From when a sheet shows until it has finished closing.
    @State private var isSheetUp = false
    /// The modes come back when the explanation read from them closes.
    @State private var returnsToModes = false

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

    /// What the title menu offers. With `newChatStartsModes` the two ways to
    /// be tutored, and the open Debate or Discussion itself; New chat starts
    /// those (`NewChatMenu`).
    static func offered(coach: Bool, selection: Choice, newChatStartsModes: Bool) -> [Choice] {
        choices(coach: coach).filter { !newChatStartsModes || $0.mode == .socratic || $0 == selection }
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

    /// What the title says: the chat's mode, or for a moment the one being
    /// left (`HandoffController.page`).
    private var shownSelection: Choice {
        guard let page = handoff?.page else { return selection }
        return Self.selected(mode: page.mode, answersFirst: page.answersFirst, coach: coach)
    }

    private var isSwitching: Bool { model.modeSwitchInFlight != nil }

    var body: some View {
        title
            // No switching mid-reply or mid-switch: Debate and Discussion open
            // another thread, which would abandon the answer.
            .disabled(isSwitching || isReplying)
            // The title sits between the header's buttons, so it stops growing
            // at AX1; a long press shows it large.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityShowsLargeContentViewer {
                Text(shownSelection.title)
            }
            .accessibilityLabel(Self.menuTitle(for: shownSelection))
            .accessibilityHint("Shows the ways to chat")
            .accessibilityIdentifier(Self.menuIdentifier)
            .brandPrompts {
                $0.alert(
                    "Couldn't switch modes",
                    isPresented: Binding(
                        // A closing sheet would swallow it.
                        get: { model.modeSwitchError != nil && !isSheetUp },
                        set: { if !$0 { model.clearModeSwitchError() } }
                    )
                ) {
                    Button("OK", role: .cancel) { model.clearModeSwitchError() }
                } message: {
                    Text(model.modeSwitchError ?? "")
                }
            }
            .onChange(of: sheet != nil) { _, shows in isExplaining.wrappedValue = shows }
            .onChange(of: dismissSheetsToken) {
                returnsToModes = false
                sheet = nil
            }
            .sheet(item: $sheet, onDismiss: sheetClosed) { route in
                content(of: route).onAppear { isSheetUp = true }
            }
    }

    @ViewBuilder private var title: some View {
        #if os(iOS)
        if look == .white { modePill } else { modeMenu }
        #else
        modeMenu
        #endif
    }

    @ViewBuilder private func content(of route: Route) -> some View {
        switch route {
        case .modes:
            #if os(iOS)
            ModeSheet(
                rows: ModeSheetRow.rows(coach: coach, selection: selection, newChatStartsModes: newChatStartsModes),
                isOff: isSwitching || isReplying,
                choose: choose,
                explain: { description in
                    returnsToModes = true
                    sheet = .explanation(description, isRereading: true)
                }
            )
            #endif
        case .explanation(let description, let isRereading):
            ModeDescriptionSheet(description: description, isRereading: isRereading) {
                // Runs once the sheet is acknowledged and the mode is
                // marked seen.
                if !isRereading { continueInto(Self.choice(for: description.mode)) }
            }
        }
    }

    /// Also runs between two sheets, when the next one is already set.
    private func sheetClosed() {
        if sheet == nil, returnsToModes {
            returnsToModes = false
            sheet = .modes
        }
        isSheetUp = sheet != nil
    }

    #if os(iOS)
    /// White: who the chat is with, and its mode. A button with a visible
    /// edge, so it says it can be tapped.
    private var modePill: some View {
        let showsFace = !dynamicTypeSize.isAccessibilitySize
        let ink = isSwitching || isReplying ? BrandColor.textSecondary : BrandColor.text
        return Button { sheet = .modes } label: {
            HStack(spacing: BrandSpacing.sm) {
                if showsFace { CastBadge(handoff?.page?.host ?? model.host, size: 32) }
                Text(shownSelection.title)
                    .brandType(.button)
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if isSwitching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down")
                        .font(BrandFont.caption.weight(.semibold))
                        .foregroundStyle(ink)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, showsFace ? 6 : 14)
            .padding(.trailing, 14)
            .frame(minHeight: 44)
            .controlSurface(radius: 22, style: .circular)
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(BrandPressStyle())
    }
    #endif

    /// The modes are a picker inside the menu, so VoiceOver and the menu's
    /// checkmark both say which is on.
    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: Binding(get: { selection }, set: { choose($0) })) {
                ForEach(Self.offered(coach: coach, selection: selection, newChatStartsModes: newChatStartsModes)) { choice in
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
        guard choice != selection else {
            sheet = nil
            return
        }
        switch choice {
        case .answerFirst:
            // The default: no explainer.
            sheet = nil
            continueInto(.answerFirst)
        case .guideFirst, .debate, .discussion:
            if let description = ModeSheetRow.explanation(of: choice, coach: coach) { explain(description, then: choice) }
        }
    }

    /// The explainer the first time, straight to the mode after that. The
    /// request doesn't wait for the sheet to close.
    private func explain(_ description: ModeDescription, then choice: Choice) {
        if ModeDescriptionStore.hasSeen(description.mode)
            || handoff?.introduces(Self.goal(choice, coach: coach), from: model) == true {
            sheet = nil
            continueInto(choice)
        } else {
            sheet = .explanation(description, isRereading: false)
        }
    }

    /// The one a mode's explanation leads to.
    private static func choice(for mode: ChatMode) -> Choice { selected(mode: mode, answersFirst: false, coach: false) }

    /// Between "Answer first" and "Guide me first" only the thread's style
    /// changes (`ChatViewModel.setTutoring`), which there is with coaching on.
    static func goal(_ choice: Choice, coach: Bool) -> HandoffController.Goal {
        let style: TutoringStyle? = switch choice {
        case .answerFirst: .answerFirst
        case .guideFirst where coach: .guideFirst
        case .guideFirst, .debate, .discussion: nil
        }
        return .init(mode: choice.mode, style: style)
    }

    private func continueInto(_ choice: Choice) {
        let goal = Self.goal(choice, coach: coach)
        // The same host goes on: nobody comes or goes.
        if let handoff, goal.mode != model.currentMode {
            handoff.change(model, to: goal, title: choice.title)
        } else {
            Task {
                if let style = goal.style { await model.setTutoring(style) } else { await model.switchMode(to: goal.mode) }
            }
        }
    }
}

/// New chat, with a choice of what to start (R2 fixes, section 9 item 4). The
/// first Debate or Discussion shows its explainer, as in the title menu, or
/// on white whoever has it comes in.
struct NewChatMenu: View {
    let model: ChatViewModel
    /// The explainer is up: the page behind it keeps still.
    var isExplaining: Binding<Bool> = .constant(false)
    /// Each change closes the explainer (`ChatView.dismissSheetsToken`).
    var dismissSheetsToken = 0
    var handoff: HandoffController?

    @Environment(\.brandLook) private var look
    @State private var pendingDescription: ModeDescription?

    static let title = "New chat"
    static let question = "Ask a question"

    var body: some View {
        Menu {
            Button(Self.question, systemImage: "text.bubble") { start(.socratic) }
            ForEach([ChatMode.debate, .discussion], id: \.self) { mode in
                Button(mode.displayName, systemImage: mode == .debate ? "arrow.left.arrow.right" : "bubble.left.and.bubble.right") {
                    if ModeDescriptionStore.hasSeen(mode) || handoff?.introduces(goal(mode), from: model) == true {
                        start(mode)
                    } else {
                        pendingDescription = .description(for: mode)
                    }
                }
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(look == .white ? BrandColor.text : BrandColor.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(model.modeSwitchInFlight != nil)
        .accessibilityLabel(Self.title)
        .accessibilityShowsLargeContentViewer { Label(Self.title, systemImage: "square.and.pencil") }
        .onChange(of: pendingDescription != nil) { _, shows in isExplaining.wrappedValue = shows }
        .onChange(of: dismissSheetsToken) { pendingDescription = nil }
        .sheet(item: $pendingDescription) { description in
            ModeDescriptionSheet(description: description) { start(description.mode) }
        }
    }

    private func goal(_ mode: ChatMode) -> HandoffController.Goal { .init(mode: mode, isNewChat: true) }

    private func start(_ mode: ChatMode) {
        if let handoff, mode != model.currentMode {
            let answersFirst = model.coachEnabled && model.newChatTutoring == .answerFirst
            let choice = ModeSelectorView.selected(mode: mode, answersFirst: answersFirst, coach: model.coachEnabled)
            handoff.change(model, to: goal(mode), title: choice.title)
        } else {
            handoff?.interrupt()
            Task { await model.startNewConversation(in: mode) }
        }
    }
}
