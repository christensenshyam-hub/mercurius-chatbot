import SwiftUI
import DesignSystem

/// The section banner that opens each unit on the learning path — the Duolingo
/// "checkpoint" divider. A gradient card with the unit number eyebrow, title,
/// and a lessons-completed count (plus a Mastered badge once the unit test is
/// passed). Uses the rounded type ramp for the playful, gamified feel. On
/// white it is plain type with no card.
struct UnitCheckpointHeader: View {
    let unit: Unit
    let completed: Int
    let total: Int
    let mastered: Bool
    /// The path's first unit, right under the page's header.
    var isFirst = false

    #if os(iOS)
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var textSize
    #endif

    var body: some View {
        drawing
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Unit \(unit.number): \(unit.title). \(completed) of \(total) lessons complete.\(mastered ? " Mastered." : "")")
            // VoiceOver's Headings rotor jumps unit to unit (AUD-49).
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var drawing: some View {
        #if os(iOS)
        if look == .white { whiteHeader } else { classicHeader }
        #else
        classicHeader
        #endif
    }

    #if os(iOS)
    /// No card on white: two lines of type on the page.
    private var whiteHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            // One under the other where a line can't hold all three.
            let line = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: BrandSpacing.sm))
            line {
                Text("UNIT \(unit.number)")
                Text("\(completed) / \(total) lessons")
                if mastered {
                    Spacer(minLength: 0)
                    Label("Mastered", systemImage: "rosette")
                        .foregroundStyle(BrandColor.successText)
                }
            }
            .brandType(.label)
            .foregroundStyle(BrandColor.label)

            Text(unit.title)
                .brandType(.question)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, isFirst ? BrandSpacing.md : BrandSpacing.xxl)
        .padding(.bottom, BrandSpacing.sm)
    }
    #endif

    private var classicHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("UNIT \(unit.number)")
                .font(.system(.caption, design: .rounded, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(BrandColor.onAccent.opacity(0.85))

            Text(unit.title)
                .font(BrandFont.roundedTitle)
                .foregroundStyle(BrandColor.onAccent)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: BrandSpacing.sm) {
                Text("\(completed) / \(total) lessons")
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.onAccent.opacity(0.9))
                if mastered {
                    Label("Mastered", systemImage: "rosette")
                        .font(BrandFont.roundedCaption)
                        .foregroundStyle(BrandColor.onAccent)
                        .padding(.horizontal, BrandSpacing.sm)
                        .padding(.vertical, 2)
                        .background(BrandColor.onAccent.opacity(0.22), in: Capsule())
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BrandSpacing.lg)
        .background(BrandGradient.merc, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .brandShadow(.card)
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.top, BrandSpacing.xl)
        .padding(.bottom, BrandSpacing.xs)
    }
}
