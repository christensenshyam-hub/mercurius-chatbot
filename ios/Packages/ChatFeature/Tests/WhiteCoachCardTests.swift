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
