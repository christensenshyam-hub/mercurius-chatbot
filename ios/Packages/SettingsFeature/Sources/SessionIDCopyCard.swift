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
            .tintedBordered(BrandColor.accentText, on: BrandColor.accentSoft)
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

extension View {
    /// A system `.bordered` button in `ink`. The system fills it with a share
    /// of its tint, and on white Mars's and Luna's words are under 4.5:1 on
    /// theirs: there the fill is `fill`, in the button's own shape. At night
    /// and on the Mac it is the system's.
    @ViewBuilder func tintedBordered(_ ink: Color, on fill: Color) -> some View {
        #if os(iOS)
        modifier(TintedBordered(ink: ink, fill: fill))
        #else
        buttonStyle(.bordered).tint(ink)
        #endif
    }
}

#if os(iOS)
private struct TintedBordered: ViewModifier {
    let ink: Color
    let fill: Color
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content
                .foregroundStyle(ink)
                .buttonStyle(.bordered)
                .tint(.clear)
                .background(fill, in: .buttonBorder)
                .overlay { ButtonBorderShape.automatic.strokeBorder(ink, lineWidth: 1).allowsHitTesting(false) }
        } else {
            content.buttonStyle(.bordered).tint(ink)
        }
    }
}
#endif
