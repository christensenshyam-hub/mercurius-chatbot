#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import ChatFeature
@testable import DesignSystem

/// The Mac keeps the old look: whoever speaks, the name starts where it did.
/// `WhiteThreadTests` has the same on the iPhone, in both looks.
@Suite("The face and name over a reply, on the Mac")
@MainActor
struct MercLineTests {
    private func width(_ view: some View) -> CGFloat { NSHostingView(rootView: view.fixedSize()).fittingSize.width }

    @Test("Everybody's name starts right of Merc's own place", arguments: CastMember.allCases)
    func places(_ member: CastMember) {
        let name = Text(member.name).font(BrandFont.caption.weight(.semibold))
        #expect(abs(width(MercLine(speaker: member)) - width(name) - MercStageSize.home.width - BrandSpacing.sm) < 1.1)
    }
}
#endif
