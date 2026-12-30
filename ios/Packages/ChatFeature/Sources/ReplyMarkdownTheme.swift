import SwiftUI
import DesignSystem
import MarkdownUI

/// The ONE styling stack for tutor-reply markdown — used by both the lesson
/// bubble and the free-chat bubble so the two paths can't drift (they did
/// once: fenced code silently lost its mono face in one of them).
///
/// Covers every block the tutor actually emits: paragraphs (airy
/// rhythm), inline + fenced code (explicit mono — the variant-based fallback
/// is unreliable), bulleted/numbered lists (spaced rows
/// with accent markers — the "Duolingo rows" of the presentation redesign),
/// small headings (rounded ramp), and blockquotes (accent bar + tinted card).
struct ReplyMarkdownStyling: ViewModifier {
    /// The UNSCALED body size (17). MarkdownUI scales its theme's font size
    /// for Dynamic Type itself (`Markdown` wraps it in its own
    /// `@ScaledMetric(relativeTo: .body)`), so handing it an already-scaled
    /// size scaled the reply twice: ~1.35x too big at xxxLarge, ~1.65x at
    /// AX1 and ~3x at AX5, breaking words mid-word.
    let baseSize: CGFloat
    /// The Dynamic-Type-scaled body size, for the pieces drawn outside
    /// MarkdownUI's text (list markers), which use fixed-size fonts.
    let scaledSize: CGFloat
    /// Fenced-code background: `surfaceElevated` inside the white lesson card,
    /// plain `surface` on the flat free-chat bubble.
    let codeBlockBackground: Color

    @Environment(\.brandLook) private var look

    /// The reply's airy leading, in ems. The native blocks (key idea,
    /// example, check) apply it to their own Text so their rhythm matches.
    static let lineSpacingEm: CGFloat = 0.30

    func body(content: Content) -> some View {
        // The style nearest the words wins, so white's go on first.
        byLook(content)
            // Replies are model output. A `![](url)` in one must never become
            // a request to an arbitrary host, and a link only leaves the app
            // when `ReplyLinkPolicy` allows it — everything else is dropped.
            .markdownImageProvider(NoNetworkImageProvider())
            .markdownInlineImageProvider(NoNetworkInlineImageProvider())
            .environment(\.openURL, OpenURLAction { url in
                ReplyLinkPolicy.allows(url) ? .systemAction : .discarded
            })
            .markdownTextStyle {
                FontFamily(.system(.default))
                ForegroundColor(BrandColor.assistantBubbleText)
                FontSize(baseSize)
            }
            .markdownTextStyle(\.code) {
                FontFamily(.system(.monospaced))
                FontSize(.em(0.94))
            }
            // Airy reading rhythm: looser line
            // spacing and a fuller gap between paragraphs.
            .markdownBlockStyle(\.paragraph) { config in
                config.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(Self.lineSpacingEm))
                    .markdownMargin(top: .zero, bottom: .em(1.2))
            }
            .markdownBlockStyle(\.codeBlock) { config in
                config.label
                    // Re-apply the mono text style this block override
                    // otherwise drops (fenced code used to render in the
                    // body face — pre-existing bug).
                    .markdownTextStyle {
                        FontFamily(.system(.monospaced))
                        FontSize(.em(0.94))
                    }
                    .padding(BrandSpacing.md)
                    .background(codeBlockBackground, in: RoundedRectangle(cornerRadius: BrandRadius.md))
            }
            // Lists as spaced rows: each item breathes like a mini-paragraph
            // instead of a packed text column.
            .markdownBlockStyle(\.listItem) { config in
                config.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(Self.lineSpacingEm))
                    .markdownMargin(top: .em(0.35), bottom: .em(0.35))
            }
            .markdownBlockStyle(\.bulletedListMarker) { _ in
                Circle()
                    .fill(BrandColor.accent)
                    .frame(width: 6, height: 6)
                    .frame(minWidth: 14, alignment: .trailing)
                    // Optically align the dot with the first text line across
                    // Dynamic Type sizes: half the line height minus half the
                    // dot, biased up a touch for the rounded face.
                    .padding(.top, scaledSize * 0.42)
            }
            .markdownBlockStyle(\.numberedListMarker) { config in
                Text("\(config.itemNumber).")
                    .font(.system(size: scaledSize * 0.9, weight: .bold, design: .playful))
                    .foregroundStyle(BrandColor.accentText)
                    // The library keeps the column it measured first: after a
                    // change of text size "1." went onto two lines.
                    .fixedSize(horizontal: look == .white, vertical: false)
                    .frame(minWidth: 14, alignment: .trailing)
            }
            // Small headings in the rounded (gamified) ramp — replies only
            // ever use ##/### level headings, and only rarely.
            .markdownBlockStyle(\.heading2) { config in
                config.label
                    .markdownTextStyle {
                        FontFamily(.system(.playful))
                        FontWeight(.bold)
                        FontSize(.em(1.2))
                    }
                    .markdownMargin(top: .em(1.2), bottom: .em(0.5))
            }
            .markdownBlockStyle(\.heading3) { config in
                config.label
                    .markdownTextStyle {
                        FontFamily(.system(.playful))
                        FontWeight(.bold)
                        FontSize(.em(1.05))
                    }
                    .markdownMargin(top: .em(1.0), bottom: .em(0.4))
            }
            .markdownBlockStyle(\.blockquote) { config in
                HStack(alignment: .top, spacing: BrandSpacing.sm) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(BrandColor.accentEdge(0.55))
                        .frame(width: 3)
                    config.label
                        .markdownTextStyle { ForegroundColor(BrandColor.textSecondary) }
                        .padding(.vertical, BrandSpacing.xs)
                }
                .padding(.horizontal, BrandSpacing.sm)
                .background(
                    BrandColor.accentWash(0.06),
                    in: RoundedRectangle(cornerRadius: BrandRadius.sm, style: .continuous)
                )
                .markdownMargin(top: .em(0.4), bottom: .em(1.0))
            }
    }

    @ViewBuilder private func byLook(_ content: Content) -> some View {
        #if os(iOS)
        if look == .white { content.modifier(WhiteReplyMarkdownStyling()) } else { content }
        #else
        content
        #endif
    }
}

#if os(iOS)
/// What the white look draws its own way in a reply: links, code, tables,
/// headings, quotes and rules. Text, paragraphs and lists stay
/// `ReplyMarkdownStyling`'s, and so do the rules for pictures and links.
private struct WhiteReplyMarkdownStyling: ViewModifier {
    func body(content: Content) -> some View {
        content
            // Underlined: colour alone would not say it is a link.
            .markdownTextStyle(\.link) {
                ForegroundColor(BrandColor.accentText)
                UnderlineStyle(.single)
            }
            .markdownTextStyle(\.code) {
                FontFamily(.system(.monospaced))
                FontSize(.em(0.94))
                BackgroundColor(BrandColor.surfaceElevated)
            }
            .markdownBlockStyle(\.codeBlock) { config in
                config.label
                    .markdownTextStyle {
                        FontFamily(.system(.monospaced))
                        FontSize(.em(0.94))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(BrandSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BrandColor.surfaceElevated,
                                in: RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous))
                    .markdownMargin(top: .zero, bottom: .em(1.2))
            }
            .markdownBlockStyle(\.table) { config in
                WhiteReplyTable { config.label }
                    .markdownTableBorderStyle(.init(color: BrandColor.border))
                    .markdownTableBackgroundStyle(.alternatingRows(Color.clear, .clear, header: BrandColor.surfaceElevated))
                    .markdownMargin(top: .zero, bottom: .em(1.2))
            }
            .markdownBlockStyle(\.tableCell) { config in
                config.label
                    .markdownTextStyle { if config.row == 0 { FontWeight(.semibold) } }
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.15))
                    .modifier(TableCellWidth())
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
            }
            .markdownBlockStyle(\.heading1) { $0.label.replyHeading(1.3, top: 1.2, bottom: 0.5) }
            .markdownBlockStyle(\.heading2) { $0.label.replyHeading(1.2, top: 1.2, bottom: 0.5) }
            .markdownBlockStyle(\.heading3) { $0.label.replyHeading(1.05, top: 1.0, bottom: 0.4) }
            .markdownBlockStyle(\.heading4) { $0.label.replyHeading(1.05, top: 1.0, bottom: 0.4) }
            .markdownBlockStyle(\.heading5) { $0.label.replyHeading(1.05, top: 1.0, bottom: 0.4) }
            .markdownBlockStyle(\.heading6) { $0.label.replyHeading(1.05, top: 1.0, bottom: 0.4) }
            .markdownBlockStyle(\.blockquote) { config in
                HStack(alignment: .top, spacing: BrandSpacing.sm) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(BrandColor.accent)
                        .frame(width: 3)
                    config.label
                        .markdownTextStyle { ForegroundColor(BrandColor.textSecondary) }
                }
                .padding(.vertical, BrandSpacing.xs)
                .padding(.horizontal, BrandSpacing.md)
                .background(BrandColor.accentSoft, in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
                .markdownMargin(top: .em(0.4), bottom: .em(1.0))
            }
            .markdownBlockStyle(\.thematicBreak) {
                Rectangle()
                    .fill(BrandColor.border)
                    .frame(height: 1)
                    .markdownMargin(top: .em(1.2), bottom: .em(1.2))
            }
    }
}

/// A table as wide as the reply, its words wrapping in their cells. One with
/// too many columns for that (at the largest text three are) would break its
/// words in the middle, so it scrolls sideways instead.
private struct WhiteReplyTable<Table: View>: View {
    @ViewBuilder let table: Table
    /// The narrowest a column of long text gets before the table scrolls.
    @ScaledMetric(relativeTo: .body) private var narrowest: CGFloat = 90

    var body: some View {
        ViewThatFits(in: .horizontal) {
            table
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.tableColumnIdeal, narrowest)
            ScrollView(.horizontal) {
                table
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.tableColumnIdeal, min(narrowest * 1.8, 280))
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }
}

private struct TableColumnIdealKey: EnvironmentKey {
    static let defaultValue: CGFloat = 90
}

private extension EnvironmentValues {
    /// How wide a cell with a lot of text asks to be.
    var tableColumnIdeal: CGFloat {
        get { self[TableColumnIdealKey.self] }
        set { self[TableColumnIdealKey.self] = newValue }
    }
}

private struct TableCellWidth: ViewModifier {
    @Environment(\.tableColumnIdeal) private var ideal

    func body(content: Content) -> some View {
        IdealWidth(limit: ideal) { content }
    }
}

/// Its content, whose ideal width is never over `limit`. Given a width, it
/// takes it.
private struct IdealWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        guard proposal.width == nil else { return content.sizeThatFits(proposal) }
        let ideal = content.sizeThatFits(.unspecified)
        return ideal.width <= limit ? ideal : content.sizeThatFits(.init(width: limit, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}

private extension View {
    /// Sizes and margins in ems.
    func replyHeading(_ size: CGFloat, top: CGFloat, bottom: CGFloat) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .markdownTextStyle {
                FontFamily(.system(.default))
                FontWeight(.semibold)
                FontSize(.em(size))
            }
            .markdownMargin(top: .em(top), bottom: .em(bottom))
    }
}
#endif

/// Block images (`![alt](url)` on their own line) render nothing.
private struct NoNetworkImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        EmptyView()
    }
}

/// Inline images never load. MarkdownUI treats a throwing provider as "no
/// image for that source" and still renders the surrounding text.
private struct NoNetworkInlineImageProvider: InlineImageProvider {
    struct Blocked: Error {}

    func image(with url: URL, label: String) async throws -> Image {
        throw Blocked()
    }
}

extension View {
    /// Apply the shared tutor-reply markdown styling. See `ReplyMarkdownStyling`.
    /// - Parameters:
    ///   - baseSize: the unscaled body size; MarkdownUI applies Dynamic Type.
    ///   - scaledSize: the same size already scaled, for the list markers.
    func replyMarkdownStyling(
        baseSize: CGFloat,
        scaledSize: CGFloat,
        codeBlockBackground: Color
    ) -> some View {
        modifier(ReplyMarkdownStyling(baseSize: baseSize, scaledSize: scaledSize,
                                      codeBlockBackground: codeBlockBackground))
    }
}

#if os(macOS)
/// Night Studio's reading text on the Mac (SPEC.md §5.3.3): Merc's reply as
/// type on the page, not in a bubble. The system face at 15 on a line spacing
/// of 5, in `ink`; links in `accentText`; Lexend SemiBold for headings; lists with lumen markers; quotes on a
/// lumen bar; code in SF Mono on `surfaceRaised`; a thematic break as a
/// hairline. The same no-network image providers and link policy as every
/// reply.
struct NightReplyMarkdownStyling: ViewModifier {
    /// The text colour: `ink`, or `ink2` for an example's own text.
    var color: Color = Night.ink

    func body(content: Content) -> some View {
        content
            .markdownImageProvider(NoNetworkImageProvider())
            .markdownInlineImageProvider(NoNetworkInlineImageProvider())
            .environment(\.openURL, OpenURLAction { url in
                ReplyLinkPolicy.allows(url) ? .systemAction : .discarded
            })
            .markdownTextStyle {
                FontFamily(.system(.default))
                ForegroundColor(color)
                FontSize(NightType.Role.body.size)
            }
            .markdownTextStyle(\.strong) { FontWeight(.semibold) }
            .markdownTextStyle(\.link) { ForegroundColor(Night.accentText) }
            .markdownTextStyle(\.code) {
                FontFamily(.system(.monospaced))
                FontSize(.em(0.93))
                BackgroundColor(Night.surfaceRaised)
            }
            .markdownBlockStyle(\.paragraph) { config in
                config.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.33))
                    .markdownMargin(top: .zero, bottom: .em(0.95))
            }
            .markdownBlockStyle(\.codeBlock) { config in
                config.label
                    .markdownTextStyle {
                        FontFamily(.system(.monospaced))
                        FontSize(.em(0.93))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Night.surfaceRaised, in: RoundedRectangle(cornerRadius: Night.Radius.row, style: .continuous))
                    .markdownMargin(top: .zero, bottom: .em(0.95))
            }
            .markdownBlockStyle(\.listItem) { config in
                config.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.33))
                    .markdownMargin(top: .em(0.3), bottom: .em(0.3))
            }
            .markdownBlockStyle(\.bulletedListMarker) { _ in
                Circle()
                    .fill(Night.accent)
                    .frame(width: 6, height: 6)
                    .frame(minWidth: 16, alignment: .trailing)
                    .padding(.top, 8)
            }
            .markdownBlockStyle(\.numberedListMarker) { config in
                Text("\(config.itemNumber).")
                    .font(NightType.lexend(14, semibold: true))
                    .monospacedDigit()
                    .foregroundStyle(Night.accentText)
                    .frame(minWidth: 18, alignment: .trailing)
            }
            .markdownBlockStyle(\.heading2) { config in
                config.label
                    .markdownTextStyle { FontFamily(.custom("Lexend")); FontWeight(.semibold); FontSize(.em(1.2)) }
                    .markdownMargin(top: .em(1.1), bottom: .em(0.5))
            }
            .markdownBlockStyle(\.heading3) { config in
                config.label
                    .markdownTextStyle { FontFamily(.custom("Lexend")); FontWeight(.semibold); FontSize(.em(1.07)) }
                    .markdownMargin(top: .em(1.0), bottom: .em(0.4))
            }
            .markdownBlockStyle(\.blockquote) { config in
                HStack(alignment: .top, spacing: 12) {
                    Capsule()
                        .fill(Night.lumen.opacity(0.6))
                        .frame(width: 3)
                    config.label
                        .markdownTextStyle { ForegroundColor(Night.ink2) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .markdownMargin(top: .em(0.3), bottom: .em(0.95))
            }
            .markdownBlockStyle(\.thematicBreak) {
                Rectangle()
                    .fill(Night.hairline)
                    .frame(height: 1)
                    .markdownMargin(top: .em(0.6), bottom: .em(1.4))
            }
    }
}

extension View {
    /// Night's reading text for a reply's Markdown (Mac).
    func nightReplyMarkdown(color: Color = Night.ink) -> some View {
        modifier(NightReplyMarkdownStyling(color: color))
    }
}
#endif
