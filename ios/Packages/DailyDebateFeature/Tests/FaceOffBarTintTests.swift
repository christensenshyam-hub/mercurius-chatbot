import SwiftUI
import Testing
@testable import DailyDebateFeature
@testable import DesignSystem

/// The stats sheet's bar gets a fixed colour in the white app, so it has to
/// stay the one the night look draws there.
@Suite("The debate's bar tint")
struct FaceOffBarTintTests {
    @Test("It is Mars's night accent text, also under Increase Contrast", arguments: [false, true])
    func barTint(increasedContrast: Bool) {
        let night = BrandToken.accentText.shade(look: .night, theme: .mars, helper: nil,
                                                increasedContrast: increasedContrast)
        #expect(FaceOff.barTint(increasedContrast) == FaceOff.hex(night.hex))
    }
}
