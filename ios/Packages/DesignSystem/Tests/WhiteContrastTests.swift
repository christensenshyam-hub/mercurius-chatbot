import Foundation
import Testing
@testable import DesignSystem

/// WCAG 2.x contrast for the white look (iPhone and iPad), from the table the
/// iPhone draws (`BrandToken`), so it is checked on the Mac's test host. The
/// same model and minimums as `BrandContrastTests`, which holds the night look.
@Suite("The white look's contrast")
struct WhiteContrastTests {
    typealias Shade = BrandContrastTests.Shade
    typealias Pair = (name: String, over: BrandToken, under: BrandToken, minimum: Double)

    struct Case: CustomTestStringConvertible, Sendable {
        let host: CastMember
        let increasedContrast: Bool
        var testDescription: String { host.rawValue + (increasedContrast ? ", Increase Contrast" : "") }

        func raw(_ token: BrandToken) -> NightPalette.Shade {
            token.shade(look: .white, theme: .merc, helper: host, increasedContrast: increasedContrast)
        }

        func shade(_ token: BrandToken) -> Shade { Shade(raw(token).hex) }

        func contrast(_ over: BrandToken, _ under: BrandToken) -> Double {
            BrandContrastTests.contrast(shade(over), shade(under))
        }
    }

    static let cases = CastMember.allCases.flatMap { host in
        [false, true].map { Case(host: host, increasedContrast: $0) }
    }

    /// 4.5:1, and 7:1 under Increase Contrast: large text too.
    static func textMinimum(_ c: Case) -> Double {
        c.increasedContrast ? BrandContrastTests.minimumHC : BrandContrastTests.minimum
    }

    static let surfaces: [(String, BrandToken)] = [
        ("the page", .background), ("a card", .surface), ("the quiet fill", .surfaceElevated),
        ("the host's soft fill", .accentSoft), ("the student's bubble", .userBubbleTop),
        ("the foot of the bubble", .userBubbleBottom),
        ("the correct panel", .successSoft), ("the error panel", .errorSoft),
    ]

    static let textTokens: [(String, BrandToken)] = [
        ("text", .text), ("second text", .textSecondary), ("the student's words", .userBubbleText),
        ("a label", .label), ("a placeholder", .placeholder),
        ("the accent's text", .accentText), ("the correct text", .successText), ("the error text", .errorText),
        ("the streak", .streakInk), ("XP", .goldInk), ("XP, deep", .deepGoldInk),
    ]

    // MARK: Text

    @Test("Every text token reads at 4.5:1 (7:1 under Increase Contrast) on every white surface", arguments: cases)
    func textOnSurfaces(_ c: Case) {
        for (textName, text) in Self.textTokens {
            for (surfaceName, surface) in Self.surfaces {
                let ratio = c.contrast(text, surface)
                #expect(ratio >= Self.textMinimum(c), "\(textName) on \(surfaceName) is \(BrandContrastTests.ratio(ratio)):1")
            }
        }
    }

    @Test("A button's label reads on it, at rest, pressed and disabled", arguments: cases)
    func buttonLabels(_ c: Case) {
        for (name, label, fill) in [("at rest", BrandToken.onAccent, BrandToken.accent),
                                    ("pressed", .onAccent, .accentDark),
                                    ("disabled", .textSecondary, .surfaceElevated)] {
            let ratio = c.contrast(label, fill)
            #expect(ratio >= Self.textMinimum(c), "\(name) is \(BrandContrastTests.ratio(ratio)):1")
        }
        // The correct button's label is white whoever is the host.
        let correct = BrandContrastTests.contrast(Shade(0xFFFFFF), c.shade(.success))
        #expect(correct >= Self.textMinimum(c), "white on the correct button is \(BrandContrastTests.ratio(correct)):1")
        for stop in BrandToken.gradient {
            #expect(c.raw(stop) == c.raw(.accent), "the gradient is flat on white")
        }
    }

    @Test("Placeholders and labels are lighter than what is typed or said beside them")
    func quieterText() {
        for c in Self.cases where !c.increasedContrast {
            #expect(c.contrast(.placeholder, .surface) < c.contrast(.textSecondary, .surface))
            #expect(c.contrast(.label, .surface) < c.contrast(.textSecondary, .surface))
            #expect(c.contrast(.textSecondary, .surface) < c.contrast(.text, .surface))
        }
    }

    // MARK: Controls

    @Test("Controls, their edges and state marks reach 3:1", arguments: cases)
    func controls(_ c: Case) {
        // Sol's yellow needs his edge; everyone else's button is its own.
        let button: BrandToken = c.raw(.accentButtonEdge).alpha == 1 ? .accentButtonEdge : .accent
        let pairs: [(String, BrandToken, BrandToken)] = [
            ("a control's edge", .controlEdge, .background),
            ("a tinted control's edge", .accentEdge(0.4, isControl: true), .background),
            ("the main button", button, .background),
            ("the picked row's edge", .accentText, .background),
            ("the picked row's edge on its fill", .accentText, .accentSoft),
            ("the character's mark", .spark, .background),
            ("the correct button", .success, .background),
            ("the error's stroke", .error, .background),
            ("the error's stroke on its panel", .error, .errorSoft),
            ("the correct stroke on its panel", .success, .successSoft),
        ]
        for (name, over, under) in pairs {
            let ratio = c.contrast(over, under)
            #expect(ratio >= 3, "\(name) is \(BrandContrastTests.ratio(ratio)):1")
        }
        if c.increasedContrast {
            #expect(c.contrast(.border, .background) >= 3, "a card's hairline")
        }
    }

    @Test("A finished stop's check reads on its disc, and the disc's lip and Increase Contrast's edge on the page", arguments: [false, true])
    func finishedStop(increasedContrast: Bool) {
        // The path is Merc's, whoever the host is.
        let c = Case(host: .merc, increasedContrast: increasedContrast)
        let pairs: [(String, BrandToken, BrandToken)] = [
            ("the check", .accentDark, .pathDone), ("the lip", .pathDoneLip, .background),
            ("a locked stop's lock", .textSecondary, .surfaceElevated),
            ("a course begun, on its track", .accentText, .accentSoft),
        ]
        for (name, over, under) in pairs {
            let ratio = c.contrast(over, under)
            #expect(ratio >= 3, "\(name) is \(BrandContrastTests.ratio(ratio)):1")
        }
        let white = BrandContrastTests.contrast(Shade(0xFFFFFF), c.shade(.pathDone))
        #expect(white < 3, "why the check isn't white")
        for host in CastMember.allCases {
            let other = Case(host: host, increasedContrast: increasedContrast)
            #expect(other.raw(.pathDone) == c.raw(.pathDone) && other.raw(.pathDoneLip) == c.raw(.pathDoneLip))
        }
    }

    @Test("Only Sol's button needs an edge, and his yellow is never a mark")
    func solsYellow() {
        for c in Self.cases {
            #expect((c.raw(.accentButtonEdge).alpha == 1) == (c.host == .sol))
            #expect((c.contrast(.accent, .background) < 3) == (c.host == .sol))
        }
    }

    @Test("A control's grey edge belongs on white: on a soft or quiet fill it falls short, so controls don't sit there")
    func controlEdgesNeedWhite() {
        for c in Self.cases where !c.increasedContrast {
            #expect(c.contrast(.controlEdge, .surfaceElevated) < 3)
            #expect(c.contrast(.controlEdge, .accentSoft) < 3)
        }
    }

    /// The selected tab as iOS 26.4 draws it on an iPhone 16 with the page
    /// behind the glass (measured from the simulator's screenshots; the system
    /// draws the highlight, and the label a shade deeper than the tint, so
    /// neither is a token). The path keeps the page there on purpose
    /// (`CurriculumView.tabBarGround`): over a unit's violet banner it was
    /// 4A04E1 on B792F2, 3.51:1.
    static let selectedTabs: [(String, label: UInt32, highlight: UInt32)] = [
        ("Merc", 0x6331DE, 0xEBEBEB), ("Merc, over the path", 0x6431DF, 0xECECEC),
        ("Mars", 0xC51539, 0xEBEBEB), ("Luna", 0x4559C2, 0xEBEBEB),
    ]

    @Test("The tab bar's selected label reads on its highlight")
    func selectedTabLabel() {
        for (name, label, highlight) in Self.selectedTabs {
            let ratio = BrandContrastTests.contrast(Shade(label), Shade(highlight))
            #expect(ratio >= 4.5, "\(name) is \(BrandContrastTests.ratio(ratio)):1")
        }
        // Under Increase Contrast.
        #expect(BrandContrastTests.contrast(Shade(0x330F8B), Shade(0xE6E6E6)) >= 7)
    }

    // MARK: Values

    @Test("The colours are the plan's")
    func values() {
        let shared: [(String, BrandToken, UInt32, UInt32)] = [
            ("background", .background, 0xFFFFFF, 0xFFFFFF), ("surface", .surface, 0xFFFFFF, 0xFFFFFF),
            ("surfaceElevated", .surfaceElevated, 0xF1F1F4, 0xE4E4EA),
            ("text", .text, 0x000000, 0x000000), ("textSecondary", .textSecondary, 0x555555, 0x333333),
            ("label", .label, 0x666666, 0x333333), ("placeholder", .placeholder, 0x6B6B6B, 0x444444),
            ("border", .border, 0xE0E0E0, 0x8F8F8F), ("controlEdge", .controlEdge, 0x8F8F8F, 0x555555),
            ("userBubbleText", .userBubbleText, 0x000000, 0x000000),
            ("success", .success, 0x127A43, 0x0A552D), ("successText", .successText, 0x127A43, 0x0A552D),
            ("successSoft", .successSoft, 0xDDF5E6, 0xDDF5E6),
            ("error", .error, 0xDC2626, 0xB91C1C), ("errorText", .errorText, 0xB91C1C, 0x911A1A),
            ("errorSoft", .errorSoft, 0xFDECEC, 0xFDECEC),
            ("streakInk", .streakInk, 0x8A5200, 0x633A00),
        ]
        for host in CastMember.allCases {
            for (name, token, normal, increased) in shared {
                Self.expect(token, host, normal, increased, name)
            }
        }
    }

    @Test("Each host's colours are the plan's")
    func hostValues() {
        let accents: [(CastMember, UInt32, UInt32)] = [
            (.merc, 0x6D3BE8, 0x4F22BD), (.mars, 0xCF1F43, 0x94102B), (.luna, 0x4F63CC, 0x324294), (.mina, 0x067A74, 0x04534D),
        ]
        for (host, normal, increased) in accents {
            for token in [BrandToken.accentText, .accent, .accentLight, .spark] {
                Self.expect(token, host, normal, increased, "accent")
            }
            Self.expect(.onAccent, host, 0xFFFFFF, 0xFFFFFF, "onAccent")
        }
        Self.expect(.accentText, .sol, 0x8A5200, 0x633A00, "accentText")
        Self.expect(.spark, .sol, 0x8A5200, 0x633A00, "spark")
        Self.expect(.accent, .sol, 0xFFC83D, 0xFFC83D, "accent")
        Self.expect(.onAccent, .sol, 0x2E1C00, 0x2E1C00, "onAccent")

        let pressed: [(CastMember, UInt32, UInt32)] = [
            (.merc, 0x4F22BD, 0x3B1894), (.mars, 0xA3122F, 0x7D0C23), (.luna, 0x36479F, 0x28367C),
            (.mina, 0x04554F, 0x033F3B), (.sol, 0xF0B52A, 0xF0B52A),
        ]
        for (host, normal, increased) in pressed { Self.expect(.accentDark, host, normal, increased, "accentDark") }

        let soft: [(CastMember, UInt32)] = [
            (.merc, 0xF1ECFE), (.mars, 0xFDECEE), (.luna, 0xEDF1FF), (.mina, 0xE3F6F3), (.sol, 0xFFF3D1),
        ]
        for (host, fill) in soft {
            for token in [BrandToken.accentSoft, .userBubbleTop, .userBubbleBottom] {
                Self.expect(token, host, fill, fill, "the soft fill")
            }
        }
    }

    private static func expect(_ token: BrandToken, _ host: CastMember, _ normal: UInt32, _ increased: UInt32, _ name: String) {
        #expect(Case(host: host, increasedContrast: false).raw(token) == .init(normal), "\(name), \(host)")
        #expect(Case(host: host, increasedContrast: true).raw(token) == .init(increased), "\(name), \(host), Increase Contrast")
    }

    @Test("A tint is one solid fill on white, whatever opacity night gives it")
    func washes() {
        for c in Self.cases {
            for opacity in [0.06, 0.12, 0.35, 0.55] {
                #expect(c.raw(.accentWash(opacity)) == c.raw(.accentSoft))
                #expect(c.raw(.successWash(opacity)) == c.raw(.successSoft))
                #expect(c.raw(.errorWash(opacity)) == c.raw(.errorSoft))
                #expect(c.raw(.accentEdge(opacity, isControl: true)) == c.raw(.controlEdge))
                #expect(c.raw(.accentEdge(opacity, isControl: false)) == c.raw(.border))
            }
            #expect(c.raw(.accentSoft).alpha == 1)
        }
    }

    // MARK: Floods

    /// The flood's own colour at `distance` (0 the middle, 1 the edge), mixed
    /// in sRGB as SwiftUI draws it.
    static func floodShade(_ flood: WhitePalette.Flood, at distance: Double) -> Shade {
        let middle = WhitePalette.floodMiddle
        if distance < middle {
            return Shade(flood.middle).over(Shade(flood.center), alpha: distance / middle)
        }
        return Shade(flood.edge).over(Shade(flood.middle), alpha: (distance - middle) / (1 - middle))
    }

    @Test("A flood's words read from where they may start, all the way out", arguments: CastMember.allCases)
    func floods(host: CastMember) {
        let flood = WhitePalette.flood[host], text = Shade(flood.text)
        for step in 0...100 {
            let distance = Double(step) / 100
            let ratio = BrandContrastTests.contrast(text, Self.floodShade(flood, at: distance))
            if distance >= flood.textStart { #expect(ratio >= 4.5, "at \(step)%: \(BrandContrastTests.ratio(ratio)):1") }
            if distance >= flood.titleStart { #expect(ratio >= 3, "a title at \(step)%: \(BrandContrastTests.ratio(ratio)):1") }
        }
        // Under Increase Contrast the flood is its edge's colour, flat.
        #expect(BrandContrastTests.contrast(text, Shade(flood.edge)) >= 7)
        #expect(BrandFlood(host, increasedContrast: true).textStart == 0)
        #expect(BrandFlood(host, increasedContrast: false).textStart == CGFloat(flood.textStart))
    }

    // MARK: Daily Debate's tiles

    @Test("Each tile's edge carries it at 3:1 on white, the quiet fill and Mars's soft fill")
    func tiles() {
        for increased in [false, true] {
            let c = Case(host: .mars, increasedContrast: increased)
            for kind in DebateTileKind.allCases {
                for surface in [BrandToken.background, .surfaceElevated, .accentSoft] {
                    let edge = BrandContrastTests.contrast(Shade(DebateTilePalette.edgeHex(kind)), c.shade(surface))
                    #expect(edge >= 3, "\(kind): \(BrandContrastTests.ratio(edge)):1")
                }
            }
        }
    }
}
