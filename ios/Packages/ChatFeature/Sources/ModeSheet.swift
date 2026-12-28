import SwiftUI
import DesignSystem
import NetworkingKit

/// One way the chat can go, as the mode sheet lists it.
struct ModeSheetRow: Identifiable, Equatable {
    let choice: ModeSelectorView.Choice
    let line: String
    /// The full explanation, nil for Answer first, which has none.
    let explanation: ModeDescription?
    let isCurrent: Bool

    var id: ModeSelectorView.Choice { choice }
    var host: CastMember { choice.mode.host }

    static let title = "How should this chat go?"

    /// What the title offers here (`ModeSelectorView.offered`), in its order.
    static func rows(coach: Bool, selection: ModeSelectorView.Choice, newChatStartsModes: Bool) -> [ModeSheetRow] {
        ModeSelectorView.offered(coach: coach, selection: selection, newChatStartsModes: newChatStartsModes).map { choice in
            let explanation = explanation(of: choice, coach: coach)
            let line = switch choice {
            case .answerFirst: IdentityCopy.askDetail
            // Without coaching Merc never shows the answer, so not this line there.
            case .guideFirst where coach: IdentityCopy.guidedDetail
            case .guideFirst, .debate, .discussion: ModeDescription.description(for: choice.mode).purpose
            }
            return ModeSheetRow(choice: choice, line: line, explanation: explanation, isCurrent: choice == selection)
        }
    }

    static func explanation(of choice: ModeSelectorView.Choice, coach: Bool) -> ModeDescription? {
        switch choice {
        case .answerFirst: nil
        case .guideFirst: coach ? .guideMeFirst : .description(for: .socratic)
        case .debate, .discussion: .description(for: choice.mode)
        }
    }

    /// The info button's name. Not the mode's own: that is the row's.
    var infoLabel: String { "What it's for: \(choice.title)" }
}

#if os(iOS)
/// White look: the ways this chat can go, and who each one is with.
struct ModeSheet: View {
    let rows: [ModeSheetRow]
    /// A reply or a switch is on its way. Reading about a mode still works.
    let isOff: Bool
    let choose: (ModeSelectorView.Choice) -> Void
    let explain: (ModeDescription) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                Text(ModeSheetRow.title)
                    .brandType(.question)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, BrandSpacing.sm)
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        ModeSheetRowView(row: row, isOff: isOff, choose: { choose(row.choice) }, explain: explain)
                    }
                }
            }
            .padding(.horizontal, BrandSpacing.lg)
            .padding(.top, Self.top)
            .padding(.bottom, BrandSpacing.xl)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Clear of the handle: words that scroll up fade out under it.
        .overlay(alignment: .top) {
            LinearGradient(stops: [.init(color: BrandColor.surface, location: 0.6),
                                   .init(color: BrandColor.surface.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.top)
                .allowsHitTesting(false)
        }
        .background(BrandColor.surface.ignoresSafeArea())
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    /// Over the title.
    private static let top: CGFloat = 28

    private var detents: Set<PresentationDetent> {
        if dynamicTypeSize.isAccessibilitySize { return [.large] }
        return [contentHeight.map(PresentationDetent.height) ?? .medium, .large]
    }
}

/// A mode, who it is with, and its line. The row and its info button are two
/// buttons, so neither hides in the other.
struct ModeSheetRowView: View {
    let row: ModeSheetRow
    let isOff: Bool
    let choose: () -> Void
    let explain: (ModeDescription) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLargeText: Bool { dynamicTypeSize.isAccessibilitySize }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous) }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: choose) { label }
                .buttonStyle(BrandPressStyle())
                .disabled(isOff)
                .accessibilityLabel(row.choice.title)
                .accessibilityValue(row.line)
                .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
            VStack(spacing: BrandSpacing.xs) {
                if row.isCurrent, isLargeText {
                    Image(systemName: "checkmark")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(BrandColor.accentText)
                        .accessibilityHidden(true)
                }
                // 48, not 44: iOS draws the floating sheet a little smaller.
                info.frame(width: 48, height: 48)
            }
        }
        .background(row.isCurrent ? BrandColor.accentSoft : .clear, in: shape)
        .brandTheme(BrandTheme(row.host))
    }

    private var label: some View {
        HStack(spacing: BrandSpacing.lg) {
            if !isLargeText {
                figure
                    .frame(width: 48, height: 62, alignment: .bottom)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                name
                    .foregroundStyle(BrandColor.text)
                    .brandType(.button)
                Text(row.line)
                    .font(.subheadline)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, BrandSpacing.lg)
        .padding(.vertical, 14)
        .frame(minHeight: 44)
        .contentShape(shape)
    }

    /// The mark follows the name. At the largest sizes it fell to a line of its
    /// own, like a stray bullet, so there it is over the info button.
    private var name: Text {
        guard row.isCurrent, !isLargeText else { return Text(row.choice.title) }
        let mark = Text(Image(systemName: "checkmark")).fontWeight(.semibold).foregroundStyle(BrandColor.accentText)
        return Text("\(Text(row.choice.title))  \(mark)")
    }

    /// Nobody performs here: the one on the page has the stage.
    @ViewBuilder private var figure: some View {
        if row.host == .merc {
            MercMascot(.idle, size: MercSpec.artHeight(visible: 58), idleLife: false)
        } else {
            CastView(row.host, .ready, visible: 62, isResting: true)
        }
    }

    /// Answer first keeps the room, so every line wraps at the same width.
    @ViewBuilder private var info: some View {
        if let explanation = row.explanation {
            Button { explain(explanation) } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BrandPressStyle())
            .accessibilityLabel(row.infoLabel)
        } else {
            Color.clear.accessibilityHidden(true)
        }
    }
}
#endif
