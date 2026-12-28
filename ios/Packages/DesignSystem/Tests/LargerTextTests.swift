import SwiftUI
import Testing
@testable import DesignSystem

/// How far `largerText` raises each setting. What it draws is measured on iOS
/// (`LargerTextScaleTests`): the Mac has no Dynamic Type.
@Suite("LargerText")
struct LargerTextTests {

    @Test("The default setting goes up one or two sizes")
    func defaultSize() {
        #expect(LargerTextSize.size(for: .large, steps: 1) == .xLarge)
        #expect(LargerTextSize.size(for: .large, steps: 2) == .xxLarge)
    }

    @Test("Nothing gets smaller, and no ordinary size passes xxxLarge")
    func limits() {
        for size in DynamicTypeSize.allCases where !size.isAccessibilitySize {
            for steps in 1...2 {
                let new = LargerTextSize.size(for: size, steps: steps)
                #expect(new >= size)
                #expect(new <= .xxxLarge)
            }
        }
    }

    @Test("A student's accessibility size is left alone")
    func accessibilitySizes() {
        for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
            #expect(LargerTextSize.size(for: size, steps: 1) == size)
            #expect(LargerTextSize.size(for: size, steps: 2) == size)
        }
    }
}
