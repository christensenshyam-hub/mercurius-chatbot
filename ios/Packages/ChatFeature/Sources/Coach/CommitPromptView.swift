import SwiftUI
import DesignSystem

/// The commit line and its three buttons, in the reply's place in the
/// thread. State and rules are `CommitPrompt`'s; this only draws them, so it
/// can be moved without touching either.
struct CommitPromptView: View {
    let onChoose: (CommitPrompt.Choice) -> Void

    @Environment(\.brandLook) private var look
    private var isWhite: Bool { look == .white }

    var body: some View {
        VStack(alignment: .leading, spacing: isWhite ? BrandSpacing.md : BrandSpacing.sm) {
            Text(CommitPrompt.line)
                .font(isWhite ? BrandFont.body.weight(.medium) : BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("commit.line")
            // One row where the three fit, else one under the other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: BrandSpacing.sm) { buttons(wraps: false) }
                VStack(alignment: .leading, spacing: BrandSpacing.sm) { buttons(wraps: true) }
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func buttons(wraps: Bool) -> some View {
        ForEach(CommitPrompt.Choice.allCases, id: \.self) { choice in
            Button { onChoose(choice) } label: {
                Text(choice.title)
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                    .lineLimit(wraps ? nil : 1)
                    .fixedSize(horizontal: !wraps, vertical: true)
                    .padding(.vertical, BrandSpacing.sm)
                    .padding(.horizontal, isWhite ? 14 : BrandSpacing.md)
                    .frame(minHeight: 44)
                    .modifier(CommitChoiceSurface())
            }
            .pressStyle(on: look)
            .accessibilityHint("Shows Merc's answer")
            .accessibilityIdentifier("commit.\(choice.rawValue)")
        }
    }
}

private struct CommitChoiceSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            // Not a capsule: at the largest text the words take several lines.
            content.controlSurface(radius: 22, style: .circular).contentShape(RoundedRectangle(cornerRadius: 22))
        } else {
            content
                .overlay(Capsule().strokeBorder(BrandColor.accentEdge(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
    }
}

/// The line as a turn in the thread, under Merc's name as his reply will be.
struct CommitPromptRow: View {
    /// The chat's Merc: he stands in front of the answer, hands behind his back.
    var merc: MercMotion? = nil
    var keepsMercRoom = false
    let onChoose: (CommitPrompt.Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            MercLine(merc: merc, guards: true)
                .padding(.top, keepsMercRoom ? MercStageSize.overReply - BrandSpacing.sm : 0)
            CommitPromptView(onChoose: onChoose)
                .mercKeepsClear(when: merc != nil)
        }
        .padding(.horizontal, BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
