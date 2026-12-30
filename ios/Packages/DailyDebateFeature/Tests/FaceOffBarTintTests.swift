import Foundation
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

    @Test("On white it is Mars's red, and it reads on the bar", arguments: [false, true])
    func whiteTint(increasedContrast: Bool) {
        func shade(_ token: BrandToken) -> UInt32 {
            token.shade(look: .white, theme: .mars, helper: nil, increasedContrast: increasedContrast).hex
        }
        if !increasedContrast { #expect(shade(.accentText) == 0xCF1F43) }
        #expect(DebateContrast.ratio(shade(.accentText), shade(.background)) >= 4.5)
    }
}

@Suite("The debate's colours at night")
struct FaceOffNightColourTests {
    @Test("Each is the dark face-off's own, also under Increase Contrast", arguments: [false, true])
    func night(increasedContrast: Bool) {
        let c = FaceOffColors.night(increasedContrast: increasedContrast)
        let all = [(c.ink, FaceOff.ink), (c.inkBody, FaceOff.inkBody), (c.ink2, FaceOff.ink2), (c.ink3, FaceOff.ink3),
                   (c.marsInk2, FaceOff.marsInk2), (c.marsWarm, FaceOff.marsWarm), (c.accent, FaceOff.periwinkle),
                   (c.gold, FaceOff.gold), (c.line, FaceOff.line(increasedContrast)), (c.track, FaceOff.tileEmpty)]
        #expect(all.count == Mirror(reflecting: c).children.count)
        for (index, pair) in all.enumerated() { #expect(pair.0 == pair.1, "\(index)") }
    }
}

/// WCAG's contrast of two colours.
enum DebateContrast {
    static func ratio(_ one: UInt32, _ other: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func linear(_ value: UInt32) -> Double {
                let c = Double(value & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(hex >> 16) + 0.7152 * linear(hex >> 8) + 0.0722 * linear(hex)
        }
        let (a, b) = (luminance(one), luminance(other))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
