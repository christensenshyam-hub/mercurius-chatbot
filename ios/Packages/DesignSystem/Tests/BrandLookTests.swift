import SwiftUI
import Testing
@testable import DesignSystem

/// The switch between the iPhone's two looks (`BrandAppearance`), and what the
/// night look and the Mac keep. What iOS itself resolves is checked in the app
/// (`BrandLookTraitTests`).
@Suite("The look switch")
struct BrandLookTests {
    @Test("The Mac is night, whatever the switch or the launch argument says")
    func mac() {
        for argument in [nil, "white", "night"] {
            #expect(BrandAppearance.look(onMac: true, argument: argument) == .night)
        }
    }

    @Test("The iPhone has the switch's look, or the launch argument's; a word that isn't a look counts as none")
    func iPhone() {
        #expect(BrandAppearance.look(onMac: false, argument: nil) == BrandAppearance.iPhoneLook)
        #expect(BrandAppearance.look(onMac: false, argument: "night") == .night)
        #expect(BrandAppearance.look(onMac: false, argument: "white") == .white)
        #expect(BrandAppearance.look(onMac: false, argument: "sepia") == BrandAppearance.iPhoneLook)
    }

    @Test("The system's own parts follow the look")
    func scheme() {
        #expect(BrandLook.white.colorScheme == .light && BrandLook.night.colorScheme == .dark)
        #expect(BrandAppearance.colorScheme == BrandAppearance.look.colorScheme)
    }

    /// The night look is the iPhone's look from before the white one.
    static let night: [(String, BrandToken, Themed<NightPalette.Quad>)] = [
        ("background", .background, NightTheme.canvasTop), ("surface", .surface, NightTheme.surface),
        ("surfaceElevated", .surfaceElevated, NightTheme.surfaceRaised), ("border", .border, NightTheme.border),
        ("controlEdge", .controlEdge, NightTheme.border), ("text", .text, NightTheme.ink),
        ("textSecondary", .textSecondary, NightTheme.ink2), ("label", .label, NightTheme.ink2),
        ("placeholder", .placeholder, NightTheme.ink3), ("accent", .accent, NightTheme.accent),
        ("accentLight", .accentLight, NightTheme.accentLight), ("accentDark", .accentDark, NightTheme.accentDark),
        ("accentText", .accentText, NightTheme.accentText), ("spark", .spark, NightTheme.spark),
        ("userBubbleTop", .userBubbleTop, NightTheme.userBubbleTop),
        ("userBubbleBottom", .userBubbleBottom, NightTheme.userBubbleBottom),
    ]

    @Test("At night every token is the theme's Night value, and a helper changes nothing", arguments: BrandTheme.allCases)
    func nightTokens(theme: BrandTheme) {
        for helper in [nil, CastMember.mina, .sol] {
            for (name, token, quad) in Self.night {
                #expect(token.shade(look: .night, theme: theme, helper: helper, increasedContrast: false) == quad[theme].dark, "\(name)")
                #expect(token.shade(look: .night, theme: theme, helper: helper, increasedContrast: true) == quad[theme].darkHC, "\(name)")
            }
        }
    }

    @Test("At night the colours with a meaning are the ones from before, in every theme", arguments: BrandTheme.allCases)
    func nightMeanings(theme: BrandTheme) {
        let expected: [(String, BrandToken, NightPalette.Shade)] = [
            ("success", .success, .init(0x22C55E)), ("error", .error, .init(0xEF4444)),
            ("successText", .successText, .init(0x6EE7A8)), ("errorText", .errorText, .init(0xFCA5A5)),
            ("userBubbleText", .userBubbleText, .init(0xFFFFFF)), ("onAccent", .onAccent, .init(0xFFFFFF)),
            ("streakInk", .streakInk, .init(0xFF7A1A)), ("goldInk", .goldInk, .init(0xF2B53C)),
            ("deepGoldInk", .deepGoldInk, .init(0xC98A16)),
            ("successWash", .successWash(0.15), .init(0x22C55E, alpha: 0.15)),
            ("errorWash", .errorWash(0.12), .init(0xEF4444, alpha: 0.12)),
        ]
        for (name, token, shade) in expected {
            #expect(token.shade(look: .night, theme: theme, helper: nil, increasedContrast: false) == shade, "\(name)")
        }
        let accent = NightTheme.accent[theme].dark.hex
        for token in [BrandToken.accentWash(0.35), .accentEdge(0.35, isControl: true), .accentEdge(0.35, isControl: false)] {
            #expect(token.shade(look: .night, theme: theme, helper: nil, increasedContrast: false) == .init(accent, alpha: 0.35))
        }
        #expect(BrandToken.accentButtonEdge.shade(look: .night, theme: theme, helper: .sol, increasedContrast: false).alpha == 0)
        #expect(BrandToken.gradient.map { $0.night[theme].dark } == NightTheme.gradient.map { $0[theme].dark })
    }

    @Test("On white a screen wears its host's colours, and a helper's while one is there")
    func hosts() {
        func accent(_ theme: BrandTheme, _ helper: CastMember?) -> UInt32 {
            BrandToken.accentText.shade(look: .white, theme: theme, helper: helper, increasedContrast: false).hex
        }
        #expect([BrandTheme.merc, .mars, .luna].map { accent($0, nil) } == [0x6D3BE8, 0xCF1F43, 0x4F63CC])
        #expect(accent(.merc, .mina) == 0x067A74 && accent(.merc, .sol) == 0x8A5200)
        #expect(accent(.mars, .merc) == 0x6D3BE8)
        #expect(BrandTheme.allCases.allSatisfy { BrandTheme($0.host) == $0 })
    }

    @Test("Every style of the white look's type has its own size, and titles stop growing above it")
    func type() {
        for type in BrandType.allCases {
            #expect(type.spec.largest > type.spec.size, "\(type)")
        }
        #expect(BrandType.allCases.map(\.spec.size) == [56, 34, 28, 22, 17, 17, 17, 14, 13])
    }

    #if os(macOS)
    @Test("On the Mac each new token is the colour that was drawn before it")
    func macTokens() {
        #expect(BrandAppearance.look == .night && BrandAppearance.colorScheme == .dark)
        #expect(BrandColor.label == BrandColor.textSecondary)
        #expect(BrandColor.controlEdge == BrandColor.border)
        #expect(BrandColor.onAccent == Color.white && BrandColor.userBubbleText == Color.white)
        for opacity in [0.08, 0.18, 0.4] {
            #expect(BrandColor.accentWash(opacity) == BrandColor.accent.opacity(opacity))
            #expect(BrandColor.accentEdge(opacity) == BrandColor.accent.opacity(opacity))
            #expect(BrandColor.accentEdge(opacity, isControl: false) == BrandColor.accent.opacity(opacity))
            #expect(BrandColor.successWash(opacity) == BrandColor.success.opacity(opacity))
            #expect(BrandColor.errorWash(opacity) == BrandColor.error.opacity(opacity))
        }
        #expect(BrandColor.rewardInk(.streak) == BrandColor.streakFlame)
        #expect(BrandColor.rewardInk(.gold) == BrandColor.xpGold)
        #expect(BrandColor.rewardInk(.deepGold) == BrandColor.xpGoldDeep)
    }

    @Test("On the Mac nothing a view asks for changes the look")
    func macEnvironment() {
        var values = EnvironmentValues()
        values.brandLook = .white
        values.brandHelper = .sol
        #expect(values.brandLook == .night)
        #expect(values.brandHost == .merc)
    }
    #endif
}
