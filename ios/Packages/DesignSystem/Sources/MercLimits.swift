import SwiftUI

/// "What Merc can't do": its words and its card, shared by the first-run
/// screen, the card under the first answer, and Settings.
public enum MercLimits {
    public static let title = title(.merc)
    /// Under a first answer from Luna or Mars, their name; every other word is
    /// the same.
    public static func title(_ host: CastMember) -> String { "What \(host.name) can't do" }
    /// The rows, in order. Pinned by GateCopyTests.
    public static let rows: [(symbol: String, text: String)] = [
        ("exclamationmark.triangle",
         "It can be wrong. Check important claims against a real source."),
        ("hand.raised",
         "It isn't a counselor, doctor or lawyer."),
        ("lock",
         "Don't share your full name, address or anything private."),
        ("phone",
         "If you're in crisis, call or text 988, or text HOME to 741741."),
    ]
}

/// The rows, on a card. `onDone` nil: no button (Settings).
public struct MercLimitsCard: View {
    private let host: CastMember
    private let onDone: (() -> Void)?
    #if os(iOS)
    @Environment(\.brandLook) private var look
    @ScaledMetric(relativeTo: .body) private var whiteIcon: CGFloat = 24
    #endif

    /// The symbols grow with the words. At night their column doesn't.
    private var iconWidth: CGFloat {
        #if os(iOS)
        look == .white ? whiteIcon : 24
        #else
        24
        #endif
    }

    public init(host: CastMember = .merc, onDone: (() -> Void)? = nil) {
        self.host = host
        self.onDone = onDone
    }

    public var body: some View {
        card
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("merc.limits")
    }

    @ViewBuilder private var card: some View {
        #if os(iOS)
        if look == .white {
            words(heading: BrandFont.body.weight(.medium)).hairlineCard()
        } else {
            classicCard
        }
        #else
        classicCard
        #endif
    }

    private var classicCard: some View {
        words(heading: BrandFont.bodyEmphasized)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous).stroke(BrandColor.border, lineWidth: 1))
    }

    private func words(heading: Font) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(MercLimits.title(host))
                .font(heading)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(MercLimits.rows, id: \.symbol) { row in
                HStack(alignment: .top, spacing: BrandSpacing.sm) {
                    Image(systemName: row.symbol)
                        .foregroundStyle(BrandColor.accentText)
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                    Text(row.text)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(BrandFont.body)
            }
            if let onDone {
                Button(action: onDone) {
                    Text("Got it")
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.accentText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.limits.done")
            }
        }
        .padding(BrandSpacing.lg)
        .frame(maxWidth: 560, alignment: .leading)
    }
}
