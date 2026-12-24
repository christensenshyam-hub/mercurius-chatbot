import SwiftUI
import DesignSystem

/// What an empty Ask chat says about where the student is, with one button
/// for it (R2 fixes, section 9 item 4: what Home used to say). The host
/// decides it; nil where there is nothing to say.
public struct AskNextStep {
    public let line: String
    /// Nil: the message box is the next step.
    public let actionTitle: String?
    public let actionHint: String
    public let action: @MainActor () -> Void

    public init(line: String, actionTitle: String?, actionHint: String = "", action: @escaping @MainActor () -> Void) {
        self.line = line
        self.actionTitle = actionTitle
        self.actionHint = actionHint
        self.action = action
    }
}

struct AskNextStepView: View {
    let step: AskNextStep

    var body: some View {
        VStack(spacing: BrandSpacing.sm) {
            Text(step.line)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("ask.nextLine")
            if let title = step.actionTitle {
                BrandButton(title, style: .primary, action: step.action)
                    .accessibilityHint(step.actionHint)
                    .accessibilityIdentifier("ask.nextStep")
            }
        }
    }
}
