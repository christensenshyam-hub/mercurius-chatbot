import Testing
import SwiftUI
@testable import DesignSystem

/// The iPad's centred reading column (`ReadingColumn`, `padReadingColumn()`).
@Suite("ReadingColumn")
@MainActor
struct ReadingColumnTests {
    @Test("Capped only on an iPad in a regular-width window")
    func capOnlyOnRegularPad() {
        #expect(ReadingColumn.maxWidth(isPad: true, isRegularWidth: true) == ReadingColumn.padWidth)
        // iPad Split View / Slide Over: the window is already narrow.
        #expect(ReadingColumn.maxWidth(isPad: true, isRegularWidth: false) == nil)
        // The largest iPhones are regular width in landscape: still no cap.
        #expect(ReadingColumn.maxWidth(isPad: false, isRegularWidth: true) == nil)
        #expect(ReadingColumn.maxWidth(isPad: false, isRegularWidth: false) == nil)
    }

    @Test("A custom width is honoured on a regular-width iPad")
    func customWidth() {
        #expect(ReadingColumn.maxWidth(isPad: true, isRegularWidth: true, width: 600) == 600)
        #expect(ReadingColumn.maxWidth(isPad: false, isRegularWidth: true, width: 600) == nil)
    }

    @Test("A comfortable reading width, wider than a phone's reply measure")
    func comfortableWidth() {
        #expect((680...720).contains(ReadingColumn.padWidth))
        // A 340 pt reply plus its bubble's padding and a student bubble's
        // 48 pt gutter still fit with room to spare.
        #expect(ReadingColumn.padWidth > 340 + 2 * BrandSpacing.lg + 48)
    }

    #if os(macOS)
    @Test("The Mac's view is unchanged (it has macReadableColumn)")
    func macUnchanged() {
        let wrapped = String(describing: type(of: Text("Hi").padReadingColumn()))
        #expect(wrapped == String(describing: Text.self), "\(wrapped)")
    }
    #endif
}
