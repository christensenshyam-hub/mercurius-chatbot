import SwiftUI

/// "What Merc can't do": its words and its card, shared by the first-run
/// screen, the card under the first answer, and Settings.
public enum MercLimits {
    public static let title = "What Merc can't do"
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
    private let onDone: (() -> Void)?

    public init(onDone: (() -> Void)? = nil) { self.onDone = onDone }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(MercLimits.title)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(MercLimits.rows, id: \.symbol) { row in
                HStack(alignment: .top, spacing: BrandSpacing.sm) {
                    Image(systemName: row.symbol)
                        .foregroundStyle(BrandColor.accentText)
                        .frame(width: 24)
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
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous).stroke(BrandColor.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("merc.limits")
    }
}
