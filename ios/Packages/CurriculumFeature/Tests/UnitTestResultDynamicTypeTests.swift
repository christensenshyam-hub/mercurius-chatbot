import Testing
import SwiftUI
@testable import CurriculumFeature

@Suite("Unit check result at accessibility text sizes")
@MainActor
struct UnitTestResultDynamicTypeTests {

    @Test("The header eyebrow: the full form at standard sizes, a short one at accessibility sizes")
    func headerEyebrow() {
        #expect(UnitTestView.headerEyebrow(unitNumber: "01", at: .large) == "UNIT 01 · UNIT TEST")
        #expect(UnitTestView.headerEyebrow(unitNumber: "01", at: .xxxLarge) == "UNIT 01 · UNIT TEST")
        for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
            #expect(UnitTestView.headerEyebrow(unitNumber: "01", at: size) == "UNIT 1 CHECK", "\(size)")
        }
        #expect(UnitTestView.headerEyebrow(unitNumber: "08", at: .accessibility5) == "UNIT 8 CHECK")
        // Shorter than the form that truncated beside Done.
        #expect(UnitTestView.headerEyebrow(unitNumber: "01", at: .accessibility5).count
                < UnitTestView.headerEyebrow(unitNumber: "01", at: .large).count)
    }

    @Test("The fixed header stops growing at an accessibility size, short of AX5")
    func headerCap() {
        #expect(UnitTestView.headerSizeCap.isAccessibilitySize)
        #expect(UnitTestView.headerSizeCap < .accessibility5)
    }

    @Test("Score rows stack label over value at every accessibility size, and only there")
    func stackedRows() {
        for size in DynamicTypeSize.allCases {
            #expect(UnitTestView.stacksResultRows(at: size) == size.isAccessibilitySize, "\(size)")
        }
    }
}
