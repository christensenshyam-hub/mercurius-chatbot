import Testing
import SwiftUI
@testable import ChatFeature

/// The KEY IDEA / EXAMPLE eyebrows scale with Dynamic Type, under a cap.
@Suite("Block card eyebrow")
struct BlockCardEyebrowTests {
    @Test("The default size is the old fixed 11 pt, with its 1.2 tracking")
    func defaultUnchanged() {
        #expect(BlockCardEyebrow.baseSize == 11)
        #expect(BlockCardEyebrow.size(scaled: 11) == 11)
        #expect(BlockCardEyebrow.tracking(forSize: 11) == 1.2)
    }

    @Test("Grows with Dynamic Type up to the cap, then stops")
    func scalesThenCaps() {
        // .caption2 at xxxLarge is about 17 pt: drawn as scaled.
        #expect(BlockCardEyebrow.size(scaled: 17) == 17)
        // .caption2 at AX5 is about 40 pt: held at the cap.
        #expect(BlockCardEyebrow.size(scaled: 40) == BlockCardEyebrow.maxSize)
        #expect(BlockCardEyebrow.maxSize == 2 * BlockCardEyebrow.baseSize)
        // Smaller settings still shrink it.
        #expect(BlockCardEyebrow.size(scaled: 9) == 9)
    }

    @Test("Tracking keeps its proportion to the size")
    func trackingProportional() {
        #expect(abs(BlockCardEyebrow.tracking(forSize: 22) - 2.4) < 0.0001)
        #expect(BlockCardEyebrow.tracking(forSize: 5.5) == 0.6)
    }

    @Test("The glyph beside it is unchanged at the default size and capped at AX sizes")
    func iconSize() {
        // 17 pt body → the old 0.7 × body glyph.
        #expect(abs(BlockCardEyebrow.iconSize(bodySize: 17) - 11.9) < 0.0001)
        // AX5 body (~53 pt) would draw a 37 pt bulb beside a 22 pt label.
        #expect(BlockCardEyebrow.iconSize(bodySize: 53) == BlockCardEyebrow.maxSize + 2)
    }
}
