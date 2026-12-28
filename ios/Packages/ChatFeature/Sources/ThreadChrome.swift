#if os(iOS)
import DesignSystem
import SwiftUI

/// White look: the drawing of the small buttons a chat's thread offers, so
/// "Explain more", "Quiz me", Retry and the jump pill can't drift apart. The
/// button round it brings the action, the label and the press.
struct ThreadPillLabel: View {
    private let title: String
    private let systemImage: String
    /// It can't be tapped yet (Retry counting down).
    private let isWaiting: Bool

    init(_ title: String, systemImage: String, isWaiting: Bool = false) {
        self.title = title
        self.systemImage = systemImage
        self.isWaiting = isWaiting
    }

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(BrandFont.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(isWaiting ? BrandColor.textSecondary : BrandColor.accentText)
            .padding(.vertical, BrandSpacing.sm)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            // Not a capsule: at the largest text the words take several lines.
            .background(isWaiting ? BrandColor.surfaceElevated : BrandColor.surface, in: Self.shape)
            .overlay { Self.shape.strokeBorder(isWaiting ? .clear : BrandColor.controlEdge, lineWidth: 1) }
            .tapTarget()
    }

    private static let shape = RoundedRectangle(cornerRadius: 18, style: .circular)
}
#endif
