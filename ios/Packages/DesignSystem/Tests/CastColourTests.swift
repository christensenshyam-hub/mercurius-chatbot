import SwiftUI
import Testing
@testable import DesignSystem

/// The characters' names as text, and the disc behind their faces: each one's
/// own colours, whoever hosts the screen.
@Suite("The characters' colours")
struct CastColourTests {
    typealias Shade = BrandContrastTests.Shade

    /// Any theme or helper round them: they never change.
    private static func white(_ token: BrandToken, increased: Bool) -> Shade {
        Shade(token.shade(look: .white, theme: .mars, helper: .sol, increasedContrast: increased).hex)
    }

    @Test("On white a name reads at 4.5:1 (7:1 under Increase Contrast) on the page, the quiet fill and its own soft fill",
          arguments: CastMember.allCases)
    func names(member: CastMember) {
        for increased in [false, true] {
            let name = Self.white(member.nameToken, increased: increased)
            let minimum = increased ? BrandContrastTests.minimumHC : BrandContrastTests.minimum
            for surface in [BrandToken.background, .surface, .surfaceElevated, member.discToken] {
                let ratio = BrandContrastTests.contrast(name, Self.white(surface, increased: increased))
                #expect(ratio >= minimum, "\(member) is \(BrandContrastTests.ratio(ratio)):1")
            }
        }
    }

    @Test("At night a name reads at 4.5:1 on every surface", arguments: CastMember.allCases)
    func nightNames(member: CastMember) {
        for variant in BrandContrastTests.iPhoneVariants {
            let name = BrandContrastTests.shade(member.nameToken.night.mars, variant)
            for (surface, quad) in BrandContrastTests.surfaces {
                let ratio = BrandContrastTests.contrast(name, BrandContrastTests.shade(quad, variant))
                #expect(ratio >= BrandContrastTests.minimum, "\(member) on \(surface)")
            }
        }
    }

    @Test("At night the name is the tint, and the disc is the tint at 18%")
    func night() {
        let tints: [CastMember: UInt32] = [.merc: 0xB49BFF, .mina: 0x59E3C5, .mars: 0xFF9074, .sol: 0xFFE080, .luna: 0x9ED4FF]
        for member in CastMember.allCases {
            for theme in BrandTheme.allCases {
                for increased in [false, true] {
                    let name = member.nameToken.shade(look: .night, theme: theme, helper: nil, increasedContrast: increased)
                    let disc = member.discToken.shade(look: .night, theme: theme, helper: nil, increasedContrast: increased)
                    #expect(name.hex == tints[member] && name.alpha == 1)
                    #expect(disc.hex == tints[member] && disc.alpha == 0.18)
                }
            }
        }
    }

    #if os(macOS)
    @Test("The Mac draws the tint")
    func mac() {
        for member in CastMember.allCases {
            #expect(member.nameColor == member.tint)
            #expect(member.discColor == member.tint.opacity(0.18))
        }
    }
    #endif
}
