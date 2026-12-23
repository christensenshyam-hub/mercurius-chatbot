import SwiftUI

/// "Achievement unlocked", as a row in the content it was earned in. It takes
/// its own space: it never covers a toolbar or the text under it.
public struct EarnedRow: View {
    private let title: String
    private let symbol: String

    public init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: BrandSpacing.md) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(BrandColor.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Achievement unlocked")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                Text(title)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
            }
            Spacer(minLength: 0)
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(BrandColor.border, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Achievement unlocked: \(title)")
    }
}
