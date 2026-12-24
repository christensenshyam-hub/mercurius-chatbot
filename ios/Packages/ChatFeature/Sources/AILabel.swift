import SwiftUI
import DesignSystem

/// "Merc is an AI", always on screen in a chat, in a row of its own above the
/// message box so it never covers anything. DRAFT wording, kept here only.
struct AILabel: View {
    static let copy = "Merc is an AI"

    var body: some View {
        Text(Self.copy)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // Quiet at the largest sizes too: the words around it say more.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, BrandSpacing.xxs)
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("chat.aiLabel")
    }
}
