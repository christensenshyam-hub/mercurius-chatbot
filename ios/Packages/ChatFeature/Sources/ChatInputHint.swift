import SwiftUI
import DesignSystem

/// One-time nudge at the foot of the empty chat's starter prompts
/// (inside its scroll content since AUD-50), pointing the user at where
/// to actually type their question. Mirrors the `ModeDescriptionSheet` pattern: shown once,
/// then suppressed forever via `@AppStorage`.
///
/// Why it exists: first-launch users land on EmptyChatView with four
/// starter prompts AND a text field. It's not always obvious that
/// typing in the field is a legitimate path — the prompt chips tend
/// to dominate the visual hierarchy. This hint makes the second
/// path explicit without requiring a full onboarding step.
///
/// Dismissal is implicit: if the user does anything — taps a starter
/// prompt, types a character, or taps the X — the hint goes away.
/// The `@AppStorage` flag on the calling view handles "goes away on
/// first send" automatically because `model.messages.isEmpty` flips
/// the moment a message exists.
struct ChatInputHint: View {
    let onDismiss: () -> Void

    /// Public key so the UI test harness can bypass the hint via
    /// `-hasSeenChatInputHint YES` in the launch-args argument domain
    /// — same pattern used for onboarding and mode descriptions.
    static let storageKey = "hasSeenChatInputHint"

    /// Whether the hint shows. It points at the starter prompts "above", and
    /// at accessibility text sizes those prompts are below Merc, off screen,
    /// while the hint itself takes a quarter of it — so there it stays
    /// hidden (AUD-48).
    static func isShown(chatIsEmpty: Bool, hasSeen: Bool, dynamicTypeSize: DynamicTypeSize) -> Bool {
        chatIsEmpty && !hasSeen && !dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        HStack(spacing: BrandSpacing.sm) {
            Image(systemName: "arrow.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)

            Text("Try a prompt above, or type your own below.")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: BrandSpacing.sm)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(width: 44, height: 44)   // AUD-46: was 32 pt
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss hint")
            .accessibilityHint("Hides this hint and doesn't show it again")
        }
        .padding(.horizontal, BrandSpacing.md)
        .padding(.vertical, BrandSpacing.xs)
        .modifier(ChatInputHintSurface())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hint: try a prompt above, or type your own below.")
    }
}

private struct ChatInputHintSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.quietCard(radius: BrandRadius.answer)
        } else {
            content
                .background(BrandColor.accentWash(0.08))
                // Thin dividers top and bottom — matches the feel of the
                // ModeSelectorView's separator without adding a heavyweight
                // card treatment.
                .overlay(
                    Rectangle()
                        .fill(BrandColor.accentEdge(0.25, isControl: false))
                        .frame(height: 0.5),
                    alignment: .top
                )
                .overlay(
                    Rectangle()
                        .fill(BrandColor.accentEdge(0.25, isControl: false))
                        .frame(height: 0.5),
                    alignment: .bottom
                )
        }
    }
}

#Preview("Light") {
    VStack {
        Spacer()
        ChatInputHint(onDismiss: { print("dismissed") })
    }
    .background(BrandColor.background)
    .preferredColorScheme(.light)
}

#Preview("Dark") {
    VStack {
        Spacer()
        ChatInputHint(onDismiss: { print("dismissed") })
    }
    .background(BrandColor.background)
    .preferredColorScheme(.dark)
}
