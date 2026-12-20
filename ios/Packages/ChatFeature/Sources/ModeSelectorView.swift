import SwiftUI
import DesignSystem
import NetworkingKit

/// The three Mercurius modes. A row of pills at standard text sizes; at
/// accessibility sizes a single "Mode: Socratic" menu, because three pills
/// side by side hyphenate or shrink to "So… De… Di…" (AUD-48). At standard
/// sizes the menu also stands in whenever the pills don't fit on one line
/// each (an SE at xxxLarge hyphenated "Discus-sion"). Tapping a
/// mode for the first time shows an explainer sheet; thereafter it switches
/// directly.
///
/// UI tests anchor on the "Debate" pill. At accessibility sizes it is an
/// item of the menu (`chat.modeMenu`), so it is reachable once the menu opens.
///
/// Spec R2: with coaching on, the ordinary chat shows as two pills, "Ask"
/// (answer first, the default) and "Guide me first" (today's Socratic
/// tutoring). Both are the server's `socratic` mode; tapping one flips the
/// current thread's style in place (`ChatViewModel.setTutoring`), with no
/// thread swap. Debate and Discussion are unchanged.
struct ModeSelectorView: View {
    @Bindable var model: ChatViewModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The description sheet presented the first time the user taps a
    /// mode. `nil` when no sheet is active. Set by `handleTap(...)`
    /// when the tapped mode hasn't been seen yet; cleared when the
    /// user acknowledges (or closes). `ModeDescription` is
    /// `Identifiable` so `.sheet(item:)` drives presentation directly
    /// off this binding without a separate `isPresented` flag.
    @State private var pendingDescription: ModeDescription?

    enum Layout: Equatable {
        case pills
        case menu
    }

    static func layout(for size: DynamicTypeSize) -> Layout {
        size.isAccessibilitySize ? .menu : .pills
    }

    /// The menu's visible title and VoiceOver label.
    static func menuTitle(for mode: ChatMode) -> String {
        "Mode: \(mode.displayName)"
    }

    static let menuIdentifier = "chat.modeMenu"

    /// One pill. `socratic` is the pre-Spec R2 pill, shown while coaching
    /// is off.
    enum Pill: Hashable, Identifiable {
        case ask, guideFirst, socratic, debate, discussion

        var id: Self { self }

        var title: String {
            switch self {
            case .ask: return "Ask"
            case .guideFirst: return "Guide me first"
            case .socratic: return ChatMode.socratic.displayName
            case .debate: return ChatMode.debate.displayName
            case .discussion: return ChatMode.discussion.displayName
            }
        }

        var mode: ChatMode {
            switch self {
            case .ask, .guideFirst, .socratic: return .socratic
            case .debate: return .debate
            case .discussion: return .discussion
            }
        }
    }

    static func pills(coach: Bool) -> [Pill] {
        coach ? [.ask, .guideFirst, .debate, .discussion] : [.socratic, .debate, .discussion]
    }

    static func selected(mode: ChatMode, answersFirst: Bool, coach: Bool) -> Pill {
        switch mode {
        case .socratic: return coach ? (answersFirst ? .ask : .guideFirst) : .socratic
        case .debate: return .debate
        case .discussion: return .discussion
        }
    }

    private var coach: Bool { model.coachEnabled }
    private var pills: [Pill] { Self.pills(coach: coach) }
    private var selectedPill: Pill {
        Self.selected(mode: model.currentMode, answersFirst: model.answersFirst, coach: coach)
    }

    /// The menu's title for a pill.
    static func menuTitle(forPill pill: Pill) -> String { "Mode: \(pill.title)" }

    var body: some View {
        Group {
            switch Self.layout(for: dynamicTypeSize) {
            case .pills:
                // The pills only where every label fits on one line.
                ViewThatFits(in: .horizontal) {
                    pillRow
                    modeMenu
                }
            case .menu: modeMenu
            }
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.vertical, BrandSpacing.sm)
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
                // Acknowledge handler: fires after the sheet dismisses
                // and the mode is marked seen — proceed into the mode.
                continueIntoMode(description)
            }
        }
    }

    /// Three fixed modes — no scroll. Each pill takes an equal share of
    /// the row so the trio reads evenly spaced across the top. The row's
    /// ideal width is three times the widest pill, so `ViewThatFits` falls
    /// back to the menu exactly when an equal share would wrap a label.
    @ViewBuilder
    private var pillRow: some View {
        if coach {
            // Four pills with "Guide me first" among them: equal columns
            // first, then each at its own width, then the menu.
            ViewThatFits(in: .horizontal) {
                EqualWidthHStack(spacing: BrandSpacing.sm) {
                    ForEach(pills) { pill in
                        pillButton(pill).frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: BrandSpacing.xs) {
                    ForEach(pills) { pill in pillButton(pill) }
                }
            }
        } else {
            EqualWidthHStack(spacing: BrandSpacing.sm) {
                ForEach(pills) { pill in
                    pillButton(pill)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// One control in place of the pills. The modes are a picker inside the
    /// menu, so VoiceOver and the menu's checkmark both say which is on.
    private var modeMenu: some View {
        let isSwitching = model.modeSwitchInFlight != nil
        return Menu {
            Picker("Mode", selection: Binding(
                get: { selectedPill },
                set: { handleTap(pill: $0) }
            )) {
                ForEach(pills) { pill in
                    Text(pill.title).tag(pill)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: BrandSpacing.sm) {
                Text(Self.menuTitle(forPill: selectedPill))
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSwitching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(BrandFont.caption.weight(.semibold))
                        .foregroundStyle(BrandColor.accentText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, BrandSpacing.sm)
            .padding(.horizontal, BrandSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(BrandColor.surface,
                        in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(BrandColor.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        // Same rule as the pills: no switching mid-reply or mid-switch.
        .disabled(isSwitching || isReplying)
        // Chrome above the reading area: it stops growing at AX3, where
        // "Mode: Socratic" still fits one line on an SE (at AX5 it took two
        // lines and 180 pt). A long press shows it large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(Self.menuTitle(forPill: selectedPill))
        .accessibilityHint(coach ? "Shows the ways Merc can chat" : "Shows the three chat modes")
        .accessibilityIdentifier(Self.menuIdentifier)
    }

    // MARK: - Pieces

    /// Whether a reply is currently being produced (sending or streaming).
    private var isReplying: Bool {
        switch model.phase {
        case .sending, .streaming: return true
        case .idle, .failed: return false
        }
    }

    private func pillButton(_ pill: Pill) -> some View {
        let isActive = pill == selectedPill
        let isPending = model.modeSwitchInFlight == pill.mode && !isActive

        return Button {
            handleTap(pill: pill)
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Text(pill.title)
                    .font(BrandFont.caption)
                    .fontWeight(isActive ? .semibold : .regular)
                    .lineLimit(1)
                if isPending {
                    ProgressView().controlSize(.mini)
                }
            }
            .foregroundStyle(labelColor(isActive: isActive))
            .padding(.vertical, 8)
            .padding(.horizontal, BrandSpacing.md)
            // Fill the equal-width column so the capsule itself stretches.
            .frame(maxWidth: .infinity)
            .background(background(isActive: isActive))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        isActive ? Color.clear : BrandColor.border,
                        lineWidth: 1
                    )
            )
            .opacity(1)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        // Disabled while a switch is in flight AND while a reply is being
        // produced — switching workspaces mid-stream would abandon the
        // answer (switchMode also cancels defensively, but the pill
        // shouldn't invite it).
        .disabled((model.modeSwitchInFlight != nil && !isPending) || isReplying)
        .accessibilityLabel(accessibilityLabel(title: pill.title, isActive: isActive))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private func background(isActive: Bool) -> some View {
        if isActive {
            LinearGradient(
                colors: [BrandColor.userBubbleTop, BrandColor.userBubbleBottom],
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            BrandColor.surface
        }
    }

    private func labelColor(isActive: Bool) -> Color {
        if isActive { return .white }
        return BrandColor.text
    }

    private func accessibilityLabel(title: String, isActive: Bool) -> String {
        var label = title
        if isActive { label += ", selected" }
        return label
    }

    // MARK: - Actions

    /// Tap flow per mode, first time vs. subsequent:
    ///
    /// - **First tap**: show the description sheet; `continueIntoMode(_:)`
    ///   runs after dismiss and performs the mode switch.
    /// - **Subsequent tap**: switch directly (no sheet).
    private func handleTap(pill: Pill) {
        switch pill {
        case .ask:
            // Ask is the default: no explainer.
            Task { await model.setTutoring(.answerFirst) }
        case .guideFirst:
            if !ModeDescriptionStore.hasSeen(.socratic) {
                pendingDescription = .guideMeFirst
                return
            }
            Task { await model.setTutoring(.guideFirst) }
        case .socratic, .debate, .discussion:
            handleTap(mode: pill.mode)
        }
    }

    private func handleTap(mode: ChatMode) {
        if !ModeDescriptionStore.hasSeen(mode) {
            pendingDescription = ModeDescription.description(for: mode)
            return
        }
        Task { await model.switchMode(to: mode) }
    }

    /// Run after the description sheet is acknowledged. `markSeen`
    /// already happened inside the sheet's Got-it action, so this
    /// just performs the post-sheet side effect — select the mode.
    private func continueIntoMode(_ description: ModeDescription) {
        if description == .guideMeFirst {
            Task { await model.setTutoring(.guideFirst) }
            return
        }
        Task { await model.switchMode(to: description.mode) }
    }
}


/// Children side by side in equal columns. Its ideal width is what the row
/// needs for every child to have its own ideal width: the widest child
/// times the count, plus the spacing. Offered more, the columns share it
/// equally.
struct EqualWidthHStack: Layout {
    var spacing: CGFloat

    static func neededWidth(idealWidths: [CGFloat], spacing: CGFloat) -> CGFloat {
        guard let widest = idealWidths.max() else { return 0 }
        return widest * CGFloat(idealWidths.count) + spacing * CGFloat(idealWidths.count - 1)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let needed = Self.neededWidth(idealWidths: subviews.map { $0.sizeThatFits(.unspecified).width },
                                      spacing: spacing)
        let width = max(proposal.width ?? needed, needed)
        let column = columnWidth(total: width, count: subviews.count)
        let height = subviews
            .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
            .max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let column = columnWidth(total: bounds.width, count: subviews.count)
        var x = bounds.minX
        for subview in subviews {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: column, height: bounds.height))
            x += column + spacing
        }
    }

    private func columnWidth(total: CGFloat, count: Int) -> CGFloat {
        max(0, (total - spacing * CGFloat(count - 1)) / CGFloat(count))
    }
}
