import SwiftUI
import DesignSystem
import NetworkingKit

/// First-time contextual explainer for a single chat mode. Presented
/// via `.sheet(item:)` from `ModeSelectorView` the first time a user
/// taps each mode; suppressed on subsequent taps by
/// `ModeDescriptionStore`.
///
/// Three beats, top to bottom: **purpose / when / example**. That's
/// the maximum a student should need to decide whether to try a
/// mode. Anything longer belongs in a help article.
///
/// The sheet confirms with a single primary CTA ("Got it") — no
/// "Don't show again" toggle. Tapping Got it IS the "don't show
/// again" (we mark-seen and never present again). An explicit
/// toggle would imply the alternative exists and isn't necessary
/// for a component this small.
struct ModeDescriptionSheet: View {
    let description: ModeDescription
    /// Opened from the mode sheet to read about a mode: "Got it" only closes
    /// it, and the mode's first time is still to come.
    var isRereading = false
    let onContinue: () -> Void

    @Environment(\.brandLook) private var look
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The explanation's own height, and what the bars over and under it take.
    @State private var contentHeight: CGFloat?
    @State private var barsHeight: CGFloat = 0

    private var performer: CastMember { description.mode.host }

    var body: some View {
        #if os(macOS)
        // Night Studio's sheet (SPEC.md §5.4); the same copy and actions.
        NightModeExplainer(description: description, acknowledge: acknowledge, close: dismiss.callAsFunction)
        #else
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                    HStack(alignment: .bottom, spacing: BrandSpacing.lg) {
                        header
                        Spacer(minLength: 0)
                        // Who they'll be talking to. Not where the text needs
                        // the width.
                        if performer != .merc, !dynamicTypeSize.isAccessibilitySize {
                            VStack(spacing: BrandSpacing.xs) {
                                CastView(performer, .act)
                                CastLabel(performer)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    body(label: "What it's for", text: description.purpose)
                    body(label: "When to use it", text: description.whenToUse)
                    exampleCard

                    if let footnote = description.footnote {
                        footnoteView(footnote)
                    }
                }
                .padding(.horizontal, BrandSpacing.xl)
                .padding(.top, BrandSpacing.lg)
                .padding(.bottom, BrandSpacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { contentHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { barsHeight = $0 }
            .background(BrandColor.background)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                BrandButton("Got it", style: .primary, action: acknowledge)
                    .padding(.horizontal, BrandSpacing.xl)
                    .padding(.vertical, BrandSpacing.md)
                    .background(BrandColor.background)
                    .modifier(FadesWhatPassesUnder())
                    .accessibilityHint(
                        isRereading ? "" : "Marks this explanation seen and continues into \(description.title) Mode"
                    )
            }
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: dismiss.callAsFunction)
                        .accessibilityLabel("Close")
                        .accessibilityHint("Closes this explanation without continuing")
                }
            }
        }
        // The tint colours the Close text (the Got it fill sets its own).
        .tint(BrandColor.accentText)
        .modifier(PerformersColors(performer: performer))
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        #endif
    }

    #if os(iOS)
    /// On white as tall as its words, so none is cut off at the button. At
    /// night `.medium` keeps it lightweight, and the student can pull it up.
    private var detents: Set<PresentationDetent> {
        guard look == .white else { return [.medium, .large] }
        if dynamicTypeSize.isAccessibilitySize { return [.large] }
        return [contentHeight.map { .height($0 + barsHeight) } ?? .medium, .large]
    }
    #endif

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(description.title)
                .brandType(.screenTitle, night: BrandFont.largeTitle)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("Mode")
                .modifier(SmallLabel(tracking: 1.5))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(description.title) Mode")
    }

    private func body(label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(look == .white ? label : label.uppercased())
                .modifier(SmallLabel(tracking: 1.2))

            Text(text)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var exampleCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(look == .white ? "Try" : "TRY")
                .modifier(SmallLabel(tracking: 1.2))

            exampleBox
        }
    }

    @ViewBuilder private var exampleBox: some View {
        #if os(iOS)
        if look == .white {
            exampleText
                .padding(.vertical, BrandSpacing.md)
                .padding(.horizontal, BrandSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .quietCard(radius: BrandRadius.answer)
        } else {
            barredExample
        }
        #else
        barredExample
        #endif
    }

    private var exampleText: some View {
        Text("“\(description.example)”")
            .font(BrandFont.body)
            .italic()
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var barredExample: some View {
        HStack(alignment: .top, spacing: BrandSpacing.sm) {
            Rectangle()
                .fill(BrandColor.accent)
                .frame(width: 3)
                .accessibilityHidden(true)

            exampleText
                .padding(.vertical, BrandSpacing.md)
                .padding(.trailing, BrandSpacing.md)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
    }

    private func footnoteView(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: look == .white ? BrandRadius.answer : BrandRadius.md, style: .continuous)
        return HStack(alignment: .top, spacing: BrandSpacing.sm) {
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)

            Text(text)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface)
        .clipShape(shape)
        // An edge on white only, where the card and the page are one colour.
        .overlay(shape.strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
    }

    // MARK: - Actions

    private func acknowledge() {
        if !isRereading { ModeDescriptionStore.markSeen(description.mode) }
        dismiss()
        onContinue()
    }
}

/// On white the sheet is the performer's, like the chat it leads to: no violet
/// button beside Mars.
private struct PerformersColors: ViewModifier {
    let performer: CastMember
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white { content.brandTheme(BrandTheme(performer)) } else { content }
    }
}

/// Where the words are longer than the sheet they fade out over the button, as
/// a chat's do over the composer.
private struct FadesWhatPassesUnder: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if look == .white {
                LinearGradient(colors: [BrandColor.background.opacity(0), BrandColor.background],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 14)
                    .offset(y: -14)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The words over a part. Spaced out at night; plain in the white look.
private struct SmallLabel: ViewModifier {
    /// The night look's.
    let tracking: CGFloat
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        content
            .brandType(.label, night: BrandFont.caption)
            .tracking(look == .white ? 0 : tracking)
            .foregroundStyle(BrandColor.label)
    }
}

// MARK: - Previews

#Preview("Guide me first") {
    Color.clear.sheet(isPresented: .constant(true)) {
        ModeDescriptionSheet(
            description: ModeDescription.description(for: .socratic),
            onContinue: { }
        )
    }
}

#Preview("Debate") {
    Color.clear.sheet(isPresented: .constant(true)) {
        ModeDescriptionSheet(
            description: ModeDescription.description(for: .debate),
            onContinue: { }
        )
    }
}
