#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import DesignSystem

/// The Mac app stays as it was before the iPhone went white
/// (docs/white-ui/PLAN.md). These are literal copies of what the Mac drew at
/// e88af178, dark and dark under Increase Contrast, in each theme. They are
/// written out rather than read from `NightPalette`, so a change to a shared
/// table shows here. If one fails, the Mac changed: fix the token, not the
/// number.
@Suite("The Mac's tokens are what they were", .serialized)
@MainActor
struct MacTokensUnchangedTests {
    /// 0xRRGGBBAA in dark, and in dark under Increase Contrast.
    struct Drawn: Equatable, CustomStringConvertible {
        let dark: UInt32
        let darkHC: UInt32

        init(_ dark: UInt32, _ darkHC: UInt32) {
            self.dark = dark
            self.darkHC = darkHC
        }

        var description: String { String(format: "%08X / %08X", dark, darkHC) }
    }

    struct Token {
        let name: String
        let color: () -> Color
        /// Merc's, Luna's, Mars's.
        let expected: [Drawn]

        /// Follows the theme. Opaque: 0xRRGGBB, dark then Increase Contrast.
        init(_ name: String, _ color: @escaping @autoclosure () -> Color,
             merc: (UInt32, UInt32), luna: (UInt32, UInt32), mars: (UInt32, UInt32)) {
            self.name = name
            self.color = color
            expected = [merc, luna, mars].map { Drawn($0.0 << 8 | 0xFF, $0.1 << 8 | 0xFF) }
        }

        /// The same in every theme.
        init(_ name: String, _ color: @escaping @autoclosure () -> Color, _ dark: UInt32, _ darkHC: UInt32) {
            self.init(name, color(), merc: (dark, darkHC), luna: (dark, darkHC), mars: (dark, darkHC))
        }

        /// The same in every theme and contrast.
        init(_ name: String, _ color: @escaping @autoclosure () -> Color, _ fixed: UInt32) {
            self.init(name, color(), fixed, fixed)
        }

        /// Translucent: 0xRRGGBBAA.
        init(_ name: String, _ color: @escaping @autoclosure () -> Color, alpha: [Drawn]) {
            self.name = name
            self.color = color
            expected = alpha.count == 1 ? [alpha[0], alpha[0], alpha[0]] : alpha
        }
    }

    /// Dark, on a Mac with Increase Contrast on. AppKit hands out plain dark
    /// for the high-contrast name while the setting is off, so this says so
    /// itself.
    private final class IncreasedContrastDark: NSAppearance {
        override func bestMatch(from appearances: [NSAppearance.Name]) -> NSAppearance.Name? {
            let own = NSAppearance.Name.accessibilityHighContrastDarkAqua
            return appearances.contains(own) ? own : .darkAqua
        }
    }

    /// `color` as drawn in `appearance`, as 0xRRGGBBAA in sRGB.
    static func drawn(_ color: Color, in appearance: NSAppearance?) throws -> UInt32 {
        let nsColor = NSColor(color)
        var hex: UInt32?
        try #require(appearance).performAsCurrentDrawingAppearance {
            guard let srgb = nsColor.usingColorSpace(.sRGB) else { return }
            hex = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
                .reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
        }
        return try #require(hex)
    }

    /// A Mac with Increase Contrast on draws the second value in both.
    static func drawn(_ color: Color) throws -> Drawn {
        Drawn(try drawn(color, in: NSAppearance(named: .darkAqua)),
              try drawn(color, in: IncreasedContrastDark(appearanceNamed: .darkAqua, bundle: nil)))
    }

    static func check(_ tokens: [Token], sourceLocation: SourceLocation = #_sourceLocation) throws {
        final class Screen {}
        let screen = ObjectIdentifier(Screen.self)
        let isIncreased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        defer { FrontBrandTheme.shared.change { $0.hide(screen) } }
        for (index, theme) in [BrandTheme.merc, .luna, .mars].enumerated() {
            FrontBrandTheme.shared.change { $0.show(theme, by: screen) }
            for token in tokens {
                var was = token.expected[index]
                if isIncreased { was = Drawn(was.darkHC, was.darkHC) }
                let now = try drawn(token.color())
                #expect(now == was, "\(token.name), \(theme)", sourceLocation: sourceLocation)
            }
        }
    }

    // MARK: Colours

    @Test("BrandColor")
    func brandColor() throws {
        try Self.check([
            Token("background", BrandColor.background,
                  merc: (0x0B0E2E, 0x05071A), luna: (0x041536, 0x020B1F), mars: (0x42162A, 0x1F0A14)),
            Token("surface", BrandColor.surface,
                  merc: (0x121641, 0x0E1238), luna: (0x061C46, 0x041536), mars: (0x4A1930, 0x2B0D1B)),
            Token("surfaceElevated", BrandColor.surfaceElevated,
                  merc: (0x1A1F52, 0x161B4A), luna: (0x082256, 0x061C46), mars: (0x4F1B32, 0x3A1325)),
            Token("text", BrandColor.text,
                  merc: (0xF1F2FF, 0xFFFFFF), luna: (0xF0F7FF, 0xFFFFFF), mars: (0xFFF4F0, 0xFFFFFF)),
            Token("textSecondary", BrandColor.textSecondary,
                  merc: (0xB7BDE2, 0xDDE0F7), luna: (0xB9D2F2, 0xDCE9FA), mars: (0xE8CBCB, 0xF7E3E0)),
            Token("placeholder", BrandColor.placeholder,
                  merc: (0x959DCB, 0xC3C8EA), luna: (0x93B0DA, 0xC2D6F0), mars: (0xCFA9AC, 0xEBCFCB)),
            Token("accentText", BrandColor.accentText,
                  merc: (0xA5B4FC, 0xC7D2FE), luna: (0x9ED4FF, 0xCDE8FF), mars: (0xFFB596, 0xFFD3BF)),
            Token("border", BrandColor.border,
                  merc: (0x2E3258, 0x6E7188), luna: (0x24375C, 0x687386), mars: (0x603549, 0x806E76)),
            Token("accent", BrandColor.accent,
                  merc: (0x6366F1, 0x6366F1), luna: (0x5266CF, 0x5266CF), mars: (0xC75218, 0xC75218)),
            Token("accentLight", BrandColor.accentLight,
                  merc: (0x8B5CF6, 0x8B5CF6), luna: (0x2370AE, 0x2370AE), mars: (0xB15F27, 0xB15F27)),
            Token("accentDark", BrandColor.accentDark,
                  merc: (0x4C51BF, 0x4C51BF), luna: (0x2D369F, 0x2D369F), mars: (0x903920, 0x903920)),
            Token("spark", BrandColor.spark,
                  merc: (0x6366F1, 0x6366F1), luna: (0xFFE079, 0xFFE079), mars: (0xFF7F50, 0xFF7F50)),
            Token("userBubble", BrandColor.userBubble,
                  merc: (0x6063F0, 0x6063F0), luna: (0x5266CF, 0x5266CF), mars: (0xC75218, 0xC75218)),
            Token("userBubbleTop", BrandColor.userBubbleTop,
                  merc: (0x6063F0, 0x6063F0), luna: (0x5266CF, 0x5266CF), mars: (0xC75218, 0xC75218)),
            Token("userBubbleBottom", BrandColor.userBubbleBottom,
                  merc: (0x8455F0, 0x8455F0), luna: (0x2370AE, 0x2370AE), mars: (0xB15F27, 0xB15F27)),
            Token("userBubbleText", BrandColor.userBubbleText, 0xFFFFFF),
            Token("assistantBubble", BrandColor.assistantBubble,
                  merc: (0x1A1F52, 0x161B4A), luna: (0x082256, 0x061C46), mars: (0x4F1B32, 0x3A1325)),
            Token("assistantBubbleText", BrandColor.assistantBubbleText,
                  merc: (0xF1F2FF, 0xFFFFFF), luna: (0xF0F7FF, 0xFFFFFF), mars: (0xFFF4F0, 0xFFFFFF)),
            Token("error", BrandColor.error, 0xF87171),
            Token("errorText", BrandColor.errorText, 0xFCA5A5, 0xFECACA),
            Token("success", BrandColor.success, 0x34D399),
            Token("successText", BrandColor.successText, 0x6EE7A8, 0xA7F3D0),
            Token("mercViolet", BrandColor.mercViolet, 0x7C3AED),
            Token("xpGold", BrandColor.xpGold, 0xF2B53C),
            Token("xpGoldDeep", BrandColor.xpGoldDeep, 0xC98A16),
            Token("streakFlame", BrandColor.streakFlame, 0xFF7A1A),
        ])
    }

    @Test("Night")
    func night() throws {
        try Self.check([
            Token("canvasTop", Night.canvasTop,
                  merc: (0x0B0E2E, 0x05071A), luna: (0x041536, 0x020B1F), mars: (0x42162A, 0x1F0A14)),
            Token("canvasBottom", Night.canvasBottom,
                  merc: (0x05071A, 0x05071A), luna: (0x020B1F, 0x020B1F), mars: (0x2B0D1B, 0x1F0A14)),
            Token("surface", Night.surface,
                  merc: (0x121641, 0x0E1238), luna: (0x061C46, 0x041536), mars: (0x4A1930, 0x2B0D1B)),
            Token("surfaceRaised", Night.surfaceRaised,
                  merc: (0x1A1F52, 0x161B4A), luna: (0x082256, 0x061C46), mars: (0x4F1B32, 0x3A1325)),
            Token("sidebar", Night.sidebar,
                  merc: (0x0A0D29, 0x05071A), luna: (0x031130, 0x020B1F), mars: (0x3A1325, 0x1F0A14)),
            Token("border", Night.border,
                  merc: (0x2E3258, 0x6E7188), luna: (0x24375C, 0x687386), mars: (0x603549, 0x806E76)),
            Token("hairline", Night.hairline, alpha: [Drawn(0xFFFFFF1F, 0xFFFFFF66)]),
            Token("ink", Night.ink,
                  merc: (0xF1F2FF, 0xFFFFFF), luna: (0xF0F7FF, 0xFFFFFF), mars: (0xFFF4F0, 0xFFFFFF)),
            Token("ink2", Night.ink2,
                  merc: (0xB7BDE2, 0xDDE0F7), luna: (0xB9D2F2, 0xDCE9FA), mars: (0xE8CBCB, 0xF7E3E0)),
            Token("ink3", Night.ink3,
                  merc: (0x959DCB, 0xC3C8EA), luna: (0x93B0DA, 0xC2D6F0), mars: (0xCFA9AC, 0xEBCFCB)),
            Token("accentText", Night.accentText,
                  merc: (0xA5B4FC, 0xC7D2FE), luna: (0x9ED4FF, 0xCDE8FF), mars: (0xFFB596, 0xFFD3BF)),
            Token("focusRing", Night.focusRing,
                  merc: (0xA5B4FC, 0xC7D2FE), luna: (0x9ED4FF, 0xCDE8FF), mars: (0xFFB596, 0xFFD3BF)),
            Token("successText", Night.successText, 0x6EE7A8, 0xA7F3D0),
            Token("errorText", Night.errorText, 0xFCA5A5, 0xFECACA),
            Token("accent", Night.accent,
                  merc: (0x6366F1, 0x6366F1), luna: (0x5266CF, 0x5266CF), mars: (0xC75218, 0xC75218)),
            Token("violet", Night.violet,
                  merc: (0x8B5CF6, 0x8B5CF6), luna: (0x2370AE, 0x2370AE), mars: (0xB15F27, 0xB15F27)),
            Token("lumen", Night.lumen,
                  merc: (0x9EA4FF, 0xC7D2FE), luna: (0x9ED4FF, 0xCDE8FF), mars: (0xFFB596, 0xFFD3BF)),
            Token("success", Night.success, 0x34D399),
            Token("error", Night.error, 0xF87171),
            Token("prominent", Night.prominent,
                  merc: (0x4338CA, 0x3730A3), luna: (0x404EB7, 0x2D369F), mars: (0xA8441C, 0x903920)),
            Token("prominentHover", Night.prominentHover,
                  merc: (0x4F46E5, 0x312E81), luna: (0x5266CF, 0x404EB7), mars: (0xB84B1A, 0xA8441C)),
            Token("prominentPressed", Night.prominentPressed,
                  merc: (0x3730A3, 0x312E81), luna: (0x2D369F, 0x2D369F), mars: (0x903920, 0x903920)),
            Token("fieldStroke", Night.fieldStroke,
                  alpha: [Drawn(0xA5B4FC9E, 0xC7D2FEFF), Drawn(0x9ED4FF9E, 0xCDE8FFFF), Drawn(0xFFB5969E, 0xFFD3BFFF)]),
            Token("heroLamp", Night.heroLamp, alpha: [Drawn(0xB9B7FF38, 0xB9B7FF00)]),
            Token("heroSecondary", Night.heroSecondary, alpha: [Drawn(0xFFFFFFEB, 0xFFFFFFFF)]),
            Token("shadowInk", Night.shadowInk, alpha: [Drawn(0x1B1F4B12, 0x1B1F4B12)]),
            Token("heroShadow", Night.heroShadow, alpha: [Drawn(0x4338CA2E, 0x4338CA2E)]),
        ])
        #expect(Night.heroStops.count == 3)
        try Self.check([
            Token("hero 1", Night.heroStops[0], 0x2B2486, 0x1E1B4B),
            Token("hero 2", Night.heroStops[1], 0x3B2A92, 0x2E1065),
            Token("hero 3", Night.heroStops[2], 0x4E2A8E, 0x3B0764),
        ])
    }

    @Test("Help looks the same in every mode")
    func help() throws {
        try Self.check([
            Token("text", HelpColor.text, 0xF1F2FF, 0xFFFFFF),
            Token("textSecondary", HelpColor.textSecondary, 0xB7BDE2, 0xDDE0F7),
            Token("surface", HelpColor.surface, 0x121641, 0x0E1238),
            Token("border", HelpColor.border, 0x2E3258, 0x6E7188),
            Token("accentText", HelpColor.accentText, 0xA5B4FC, 0xC7D2FE),
        ])
    }

    @Test("Daily Debate's tiles")
    func tiles() throws {
        try Self.check([
            Token("green", DebateTilePalette.fill(.green), 0x22C55E),
            Token("yellow", DebateTilePalette.fill(.yellow), 0xF2B53C),
            Token("gray", DebateTilePalette.fill(.gray), 0x8A8FA8),
            Token("green's edge", DebateTilePalette.edge(.green), 0x15803D),
            Token("yellow's edge", DebateTilePalette.edge(.yellow), 0xA16207),
            Token("gray's edge", DebateTilePalette.edge(.gray), 0x5B6078),
            Token("the glyph", DebateTilePalette.ink, 0x0A1130),
        ])
    }

    @Test("The empty tile's edge is drawn in the border colour")
    func emptyTile() throws {
        // Dashes three points long, so look at all of it for its strongest mark.
        let picture = try Self.picture(DebateTileView(nil, size: 40), width: 40, height: 40)
        #expect(picture.contains([0x2E, 0x32, 0x58, 0xFF]) || Self.isIncreased && picture.contains([0x6E, 0x71, 0x88, 0xFF]))
    }

    @Test("The characters' own colours")
    func cast() throws {
        try Self.check([
            Token("merc", CastMember.merc.tint, 0xB49BFF),
            Token("mina", CastMember.mina.tint, 0x59E3C5),
            Token("mars", CastMember.mars.tint, 0xFF9074),
            Token("sol", CastMember.sol.tint, 0xFFE080),
            Token("luna", CastMember.luna.tint, 0x9ED4FF),
        ])
    }

    /// Lesson 1.1's card and the Mac's map of meaning.
    @Test("The night-sky card")
    func nightSkyCard() throws {
        let card = NightSkyCard(increasedContrast: false), strong = NightSkyCard(increasedContrast: true)
        let solid = NightSkyCard(increasedContrast: false, reduceTransparency: true)
        try Self.check([
            Token("surface", card.surface, 0x121641), Token("surface, strong", strong.surface, 0x0E1238),
            Token("raised", card.raised, 0x1A1F52), Token("raised, strong", strong.raised, 0x161B4A),
            Token("hairline", card.hairline, alpha: [Drawn(0xFFFFFF1F, 0xFFFFFF1F)]),
            Token("hairline, strong", strong.hairline, alpha: [Drawn(0xFFFFFF66, 0xFFFFFF66)]),
            Token("hairline, solid", solid.hairline, 0x2E3258),
            Token("edge", card.edge, alpha: [Drawn(0x9EA4FF59, 0x9EA4FF59)]),
            Token("edge, strong", strong.edge, alpha: [Drawn(0xFFFFFF66, 0xFFFFFF66)]),
            Token("edge, solid", solid.edge, 0x434884),
            Token("ink", card.ink, 0xF1F2FF), Token("ink, strong", strong.ink, 0xFFFFFF),
            Token("ink2", card.ink2, 0xB7BDE2), Token("ink2, strong", strong.ink2, 0xDDE0F7),
            Token("ink3", card.ink3, 0x959DCB), Token("ink3, strong", strong.ink3, 0xC3C8EA),
            Token("accentText", card.accentText, 0xA5B4FC), Token("accentText, strong", strong.accentText, 0xC7D2FE),
            Token("lumen", card.lumen, 0x9EA4FF), Token("lumen, strong", strong.lumen, 0xC7D2FE),
            Token("prominent", card.prominent, 0x4338CA), Token("prominent, strong", strong.prominent, 0x3730A3),
            Token("accent", card.accent, 0x6366F1), Token("violet", card.violet, 0x8B5CF6),
            Token("skyTop", card.skyTop, 0x0D1035), Token("skyTop, strong", strong.skyTop, 0x05071A),
            Token("skyBottom", card.skyBottom, 0x070923), Token("skyBottom, strong", strong.skyBottom, 0x05071A),
            Token("skyInk", card.skyInk, 0xFFFFFF),
            Token("skyInk2", card.skyInk2, alpha: [Drawn(0xFFFFFFBD, 0xFFFFFFBD)]),
            Token("skyInk2, strong", strong.skyInk2, 0xDDE0F7),
            Token("skyLink", card.skyLink, 0xC7CBFF), Token("skyLink, strong", strong.skyLink, 0xFFFFFF),
            Token("bank 1", card.bankStops[0], 0x4338CA), Token("bank 2", card.bankStops[1], 0x5B32D6),
        ])
        #expect([card.glowAlpha(lit: true), card.glowAlpha(lit: false), strong.glowAlpha(lit: true)] == [0.42, 0.16, 0])
    }

    @Test("The brand gradient, left to right and corner to corner")
    func gradient() throws {
        let stops: [[UInt32]] = [[0x3D5AFF, 0x7C3AED, 0xB53BE8], [0x2D369F, 0x5266CF, 0x2370AE], [0xA8441C, 0xC75218, 0xB15F27]]
        final class Screen {}
        let screen = ObjectIdentifier(Screen.self)
        defer { FrontBrandTheme.shared.change { $0.hide(screen) } }
        for (theme, stops) in zip([BrandTheme.merc, .luna, .mars], stops) {
            FrontBrandTheme.shared.change { $0.show(theme, by: screen) }
            #expect(try Night.gradientStops.map { try Self.drawn($0) } == stops.map { Drawn($0 << 8 | 0xFF, $0 << 8 | 0xFF) })
            let bar = try Self.picture(BrandGradient.mercHorizontal, width: 201, height: 3)
            let square = try Self.picture(BrandGradient.merc, width: 101, height: 101)
            for (index, stop) in stops.enumerated() {
                let was = [16, 8, 0].map { Int(stop >> $0 & 0xFF) }
                #expect(Self.isNear(bar[index * 100 + 201], was), "\(theme), the bar's stop \(index)")
                #expect(Self.isNear(square[index * 50 * 102], was), "\(theme), the square's stop \(index)")
            }
        }
    }

    // MARK: Tints and light

    @Test("Night's tints, pools and glows")
    func tints() {
        #expect([Night.Tint.selected(dark: true), Night.Tint.student(dark: true), Night.Tint.studentEdge(dark: true),
                 Night.Tint.keyWash(dark: true), Night.Tint.answer, Night.Tint.hover, Night.Tint.well]
                == [0.20, 0.24, 0.30, 0.16, 0.14, 0.06, 0.14])
        #expect(NightPalette.Tint.chip(dark: true) == 0.16)
        #expect(NightPalette.chromeTint == 0.92)
        #expect([NightPalette.poolAccentAlpha(.dark), NightPalette.poolAccentAlpha(.darkHC)] == [0.24, 0])
        #expect([NightPalette.poolVioletAlpha(.dark), NightPalette.poolVioletAlpha(.darkHC)] == [0.16, 0])
    }

    @Test("The Mac still casts its card shadows")
    func shadows() {
        let all: [Elevation] = [.card, .node, .raised]
        #expect(all.map(\.color) == [Color.black.opacity(0.08), .black.opacity(0.12), .black.opacity(0.16)])
        #expect(all.map(\.radius) == [12, 8, 16])
        #expect(all.map(\.offset) == [CGSize(width: 0, height: 4), CGSize(width: 0, height: 3), CGSize(width: 0, height: 6)])
    }

    @Test("The Mac is dark, tinted in the accent text")
    func appearance() throws {
        #expect(BrandAppearance.colorScheme == .dark)
        try Self.check([Token("tint", BrandAppearance.tint,
                              merc: (0xA5B4FC, 0xC7D2FE), luna: (0x9ED4FF, 0xCDE8FF), mars: (0xFFB596, 0xFFD3BF))])
    }

    // MARK: Type and shape

    @Test("The Mac's type sizes and faces")
    func type() {
        #expect([MacTypeRamp.largeTitle, MacTypeRamp.title, MacTypeRamp.title3, MacTypeRamp.subheading, MacTypeRamp.body,
                 MacTypeRamp.caption] == [28, 22, 18, 16, 15, 12])
        #expect(BrandFont.largeTitle == .system(size: 28, weight: .bold))
        #expect(BrandFont.title == .system(size: 22, weight: .bold))
        #expect(BrandFont.subheading == .system(size: 16, weight: .semibold))
        #expect(BrandFont.body == .system(size: 15, weight: .regular))
        #expect(BrandFont.bodyEmphasized == .system(size: 15, weight: .semibold))
        #expect(BrandFont.caption == .system(size: 12, weight: .regular))
        #expect(BrandFont.mono == .system(size: 12, weight: .regular, design: .monospaced))
        #expect(BrandFont.roundedLargeTitle == .system(size: 28, weight: .bold, design: .rounded))
        #expect(BrandFont.roundedTitle == .system(size: 22, weight: .bold, design: .rounded))
        #expect(BrandFont.roundedTitle3 == .system(size: 18, weight: .bold, design: .rounded))
        #expect(BrandFont.roundedHeadline == .system(size: 16, weight: .semibold, design: .rounded))
        #expect(BrandFont.roundedBody == .system(size: 15, weight: .regular, design: .rounded))
        #expect(BrandFont.roundedBodyEmphasized == .system(size: 15, weight: .semibold, design: .rounded))
        #expect(BrandFont.roundedCaption == .system(size: 12, weight: .semibold, design: .rounded))
        // `==` on two fonts can tell sizes, weights and designs apart.
        #expect(BrandFont.body != .system(size: 15, weight: .medium))
        #expect(BrandFont.roundedBody != BrandFont.body)
    }

    @Test("Night's type roles")
    func nightType() {
        let was: [(NightType.Role, CGFloat, CGFloat, CGFloat, Font)] = [
            (.display, 30, -0.75, 0, .custom("Lexend-SemiBold", fixedSize: 30)),
            (.title, 24, -0.5, 0, .custom("Lexend-SemiBold", fixedSize: 24)),
            (.title2, 19, -0.3, 2, .custom("Lexend-SemiBold", fixedSize: 19)),
            (.headline, 15, 0, 0, .custom("Lexend-SemiBold", fixedSize: 15)),
            (.body, 15, 0, 5, .system(size: 15)),
            (.callout, 14, 0, 3, .system(size: 14)),
            (.calloutStrong, 14, 0, 0, .custom("Lexend-SemiBold", fixedSize: 14)),
            (.caption, 12, 0, 0, .system(size: 12)),
            (.eyebrow, 12, 1.2, 0, .custom("Lexend-SemiBold", fixedSize: 12)),
            (.keep, 18, 0, 4, .system(size: 18, weight: .medium, design: .serif)),
            (.machine, 14, 0, 0, .system(size: 14, weight: .medium, design: .monospaced)),
        ]
        #expect(was.count == NightType.Role.allCases.count)
        for (role, size, tracking, lineSpacing, font) in was {
            #expect([role.size, role.tracking, role.lineSpacing] == [size, tracking, lineSpacing], "\(role)")
            #expect(role.font == font, "\(role)")
        }
    }

    @Test("Spacing, corners and columns")
    func shape() {
        #expect([BrandSpacing.xxs, BrandSpacing.xs, BrandSpacing.sm, BrandSpacing.md, BrandSpacing.lg, BrandSpacing.xl,
                 BrandSpacing.xxl, BrandSpacing.xxxl] == [2, 4, 8, 12, 16, 24, 32, 48])
        #expect([BrandRadius.sm, BrandRadius.md, BrandRadius.lg, BrandRadius.xl, BrandRadius.pill] == [6, 10, 16, 22, 999])
        #expect([Night.Radius.hero, Night.Radius.card, Night.Radius.row, Night.Radius.chip] == [24, 18, 12, 8])
        #expect([Night.Space.gutterWide, Night.Space.gutter, Night.Space.section, Night.Space.card, Night.Space.hero,
                 Night.Space.rowHorizontal, Night.Space.rowVertical] == [32, 24, 24, 20, 24, 14, 10])
        #expect([MacLayout.readableWidth, MacLayout.gateWidth, MacLayout.replyMeasure, MacLayout.pathWidth]
                == [620, 600, 580, 560])
    }

    // MARK: Pictures

    private static var isIncreased: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// `view` at 1 px a point in sRGB, dark, as [r, g, b, a] per pixel, top
    /// row first.
    private static func picture(_ view: some View, width: Int, height: Int) throws -> [[Int]] {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(width), height: CGFloat(height))
            .environment(\.colorScheme, .dark))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<width * height).map { pixel in (0..<4).map { Int(bytes[pixel * 4 + $0]) } }
    }

    private static func isNear(_ pixel: [Int], _ was: [Int]) -> Bool {
        zip(pixel, was).allSatisfy { abs($0 - $1) <= 3 }
    }
}
#endif
