#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import DailyDebateFeature

/// Daily Debate on the Mac keeps the colours it had before the iPhone went
/// white (docs/white-ui/PLAN.md): literal copies from e88af178. If one
/// fails, the Mac changed: fix the palette, not the number.
@Suite("Daily Debate's Mac colours are what they were")
struct MacFaceOffColoursTests {
    /// 0xRRGGBB, in light and in dark: the same in both.
    private static func drawn(_ color: Color) throws -> Set<UInt32> {
        try Set([NSAppearance.Name.aqua, .darkAqua].map { name in
            var hex: UInt32?
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                guard let srgb = NSColor(color).usingColorSpace(.sRGB), srgb.alphaComponent == 1 else { return }
                hex = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
                    .reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
            }
            return try #require(hex)
        })
    }

    @Test("Every colour")
    func colours() throws {
        let was: [(String, Color, UInt32)] = [
            ("night", FaceOff.night, 0x0A1130),
            ("marsPlane", FaceOff.marsPlane, 0x42162A),
            ("youPlane", FaceOff.youPlane, 0x111C4C),
            ("seam", FaceOff.seam, 0xFF7F50),
            ("blue", FaceOff.blue, 0x3B63F5),
            ("bluePressed", FaceOff.bluePressed, 0x2546C9),
            ("ink", FaceOff.ink, 0xF5F7FF),
            ("inkBody", FaceOff.inkBody, 0xE7EBFA),
            ("ink2", FaceOff.ink2, 0xAEB8E0),
            ("ink3", FaceOff.ink3, 0x8F9BC7),
            ("periwinkle", FaceOff.periwinkle, 0x9DB2FF),
            ("gold", FaceOff.gold, 0xFFD27A),
            ("tileEmpty", FaceOff.tileEmpty, 0x121A42),
            ("lineStrong", FaceOff.lineStrong, 0x6874B8),
            ("marsInk2", FaceOff.marsInk2, 0xE8CBCB),
            ("marsInk3", FaceOff.marsInk3, 0xCFA9AC),
            ("marsWarm", FaceOff.marsWarm, 0xFFB596),
            ("line", FaceOff.line(false), 0x26316A),
            ("line under Increase Contrast", FaceOff.line(true), 0x6874B8),
            ("tileEdge", FaceOff.tileEdge(false), 0x243068),
            ("tileEdge under Increase Contrast", FaceOff.tileEdge(true), 0x6874B8),
        ]
        for (name, color, hex) in was {
            #expect(try Self.drawn(color) == [hex], "\(name)")
        }
    }
}
#endif
