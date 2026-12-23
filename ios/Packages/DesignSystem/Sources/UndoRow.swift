import SwiftUI

/// "Saved topics cleared. Undo": what stands in for a control whose action
/// was just done, for as long as it can be taken back.
public struct UndoRow: View {
    private let message: String
    private let action: () -> Void

    public init(_ message: String, action: @escaping () -> Void) {
        self.message = message
        self.action = action
    }

    public var body: some View {
        HStack(spacing: BrandSpacing.sm) {
            Text(message)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: BrandSpacing.sm)
            Button(action: action) {
                Text("Undo")
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            // Borderless: in a Form row a plain button would take the whole row.
            .buttonStyle(.borderless)
        }
        .accessibilityElement(children: .contain)
    }
}
