import Foundation
import Testing
@testable import DesignSystem

/// White look (iPhone and iPad): the card puts Sol's colour on the soft fill
/// of whoever hosts the chat, a pairing `WhiteContrastTests` leaves out
/// because it keeps each host to their own colours.
@Suite("Merc's question card on white")
struct WhiteCoachCardTests {
    @Test("Sol's name reads on each host's card", arguments: [CastMember.merc, .mars, .luna], [false, true])
    func solsName(host: CastMember, increasedContrast: Bool) {
        let name = CastMember.sol.nameToken.shade(look: .white, theme: .merc, helper: host, increasedContrast: increasedContrast)
        let card = BrandToken.accentWash(0.08).shade(look: .white, theme: .merc, helper: host, increasedContrast: increasedContrast)
        #expect(card.alpha == 1)
        let ratio = Self.contrast(name.hex, card.hex)
        #expect(ratio >= (increasedContrast ? 7 : 4.5), "\(ratio):1")
    }

    /// Every pairing of the card, its rows and the composer. `least`: 4.5 for
    /// words, 3 for an edge; Increase Contrast asks 7 of words.
    @Test("What the card and its answers are drawn in reads on what is behind it",
          arguments: [CastMember.merc, .mars, .luna], [false, true])
    func pairings(host: CastMember, increasedContrast: Bool) {
        func shade(_ token: BrandToken) -> NightPalette.Shade {
            token.shade(look: .white, theme: .merc, helper: host, increasedContrast: increasedContrast)
        }
        let words: Double = increasedContrast ? 7 : 4.5
        let pairs: [(what: String, ink: BrandToken, fill: BrandToken, least: Double)] = [
            ("Sol's name on the page", CastMember.sol.nameToken, .surface, words),
            ("Correct on its row", .successText, .successSoft, words),
            ("a picked letter", .accentText, .accentSoft, words),
            ("Your answer, on a picked row", .textSecondary, .accentSoft, words),
            ("Your answer, on the right row", .textSecondary, .successSoft, words),
            ("an open letter", .textSecondary, .surface, words),
            ("the arrow of a Send that is off", .textSecondary, .surfaceElevated, words),
            ("the arrow of Send", .onAccent, .accent, words),
            ("an open row's edge", .controlEdge, .surface, 3),
            ("a picked row's edge", .accentText, .surface, 3),
            ("the right row's edge", .success, .surface, 3)
        ]
        for pair in pairs {
            let ink = shade(pair.ink), fill = shade(pair.fill)
            #expect(ink.alpha == 1 && fill.alpha == 1, "\(pair.what)")
            let ratio = Self.contrast(ink.hex, fill.hex)
            #expect(ratio >= pair.least, "\(pair.what): \(ratio):1")
        }
    }

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let c = Double((hex >> shift) & 0xFF) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
