import Testing
import SwiftUI
@testable import DesignSystem

/// The iPhone's look is the white one (docs/white-ui/PLAN.md); the Mac's is
/// Night Studio's dark. This host is the Mac, so the iPhone's side is read
/// through `look(onMac:argument:)`. `BrandLookTests` holds the switch itself.
@Suite("Each app's appearance")
struct BrandAppearanceTests {
    @Test("Every scene root applies the look's scheme: light on the iPhone, dark in its night look and on the Mac")
    func schemes() {
        #expect(BrandAppearance.look(onMac: false, argument: nil).colorScheme == .light)
        #expect(BrandAppearance.look(onMac: false, argument: "night").colorScheme == .dark)
        #expect(BrandAppearance.look(onMac: true, argument: nil).colorScheme == .dark)
        #if os(macOS)
        #expect(BrandAppearance.colorScheme == .dark)
        #endif
    }

    @Test("The iPhone's interface tint is the accent made for text, not the fill")
    func tintIsAccentText() {
        // The tab bar's selected item, back and toolbar buttons and text
        // buttons draw in it. The fill as text fails on the night canvas
        // (BrandContrastTests.accentFillFailsAsText), and on white where it is
        // Sol's yellow (WhiteContrastTests.solsYellow).
        #expect(BrandAppearance.tint == BrandColor.accentText)
        #expect(BrandAppearance.tint != BrandColor.accent)
    }
}
