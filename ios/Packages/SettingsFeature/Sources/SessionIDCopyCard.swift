import SwiftUI
import UniformTypeIdentifiers
import DesignSystem
#if canImport(UIKit)
import UIKit
#endif

/// The end of the session ID with a button that copies all of it, for an
/// email to privacy@: the device-only reset sheet, and the under-13 stop
/// screen's note to a parent (AppFeature). Copying sends nothing.
public struct SessionIDCopyCard: View {
    let id: String
    let identifierPrefix: String

    @State private var copied = false

    /// Long enough to paste the ID into an email or a note afterwards; still
    /// local to this device (never Universal Clipboard).
    static let pasteboardLifetime: TimeInterval = 10 * 60

    /// - Parameter identifierPrefix: the accessibility identifiers are
    ///   `<prefix>.sessionId` and `<prefix>.copyId`.
    public init(id: String, identifierPrefix: String) {
        self.id = id
        self.identifierPrefix = identifierPrefix
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(SessionIDMask.shown(id))
                .font(BrandFont.mono)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(SessionIDMask.spoken(id))
                .accessibilityIdentifier("\(identifierPrefix).sessionId")

            Button(action: copy) {
                Label(copied ? "Copied" : "Copy ID",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(BrandFont.bodyEmphasized)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(BrandColor.accentText)
            .accessibilityHint("Copies the whole ID")
            .accessibilityIdentifier("\(identifierPrefix).copyId")
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface,
                    in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
        // On white the card is the page's colour. Clear at night and on the Mac.
        .overlay(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
            .strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
    }

    private func copy() {
#if canImport(UIKit)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: id]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(Self.pasteboardLifetime)]
        )
#elseif os(macOS)
        // The same care on the Mac: off Universal Clipboard, hidden from
        // clipboard history, wiped again after the same lifetime.
        MacPasteboard.copy(id, currentHostOnly: true, concealed: true, clearAfter: Self.pasteboardLifetime)
#endif
        copied = true
    }
}
