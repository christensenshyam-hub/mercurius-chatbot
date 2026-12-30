import Foundation
import Testing
@testable import DesignSystem

/// Every theme (`BrandTheme`) as the Mac and the iPhone's night look draw it:
/// dark, and dark under Increase Contrast. (Each host on white is
/// `WhiteContrastTests`'.) The same model and minimums as `BrandContrastTests`
/// and `NightContrastTests`, which hold Merc's own values.
@Suite("Every mascot theme's contrast at night")
struct BrandThemeContrastTests {
    typealias Variant = NightPalette.Variant
    typealias Shade = BrandContrastTests.Shade
    typealias Pair = (name: String, over: Shade, under: Shade, minimum: Double)

    struct Case: CustomTestStringConvertible, Sendable {
        let theme: BrandTheme
        let variant: Variant
        var testDescription: String { "\(theme), \(variant)" }

        func shade(_ token: Themed<NightPalette.Quad>) -> Shade { shade(token[theme]) }
        func shade(_ quad: NightPalette.Quad) -> Shade { Shade(quad.shade(variant).hex) }
        /// `token` with its own alpha, over `base`.
        func shade(_ token: Themed<NightPalette.Quad>, over base: Shade) -> Shade {
            shade(token).over(base, alpha: token[theme].shade(variant).alpha)
        }
    }

    static let cases = BrandTheme.allCases.flatMap { theme in
        [Variant.dark, .darkHC].map { Case(theme: theme, variant: $0) }
    }

    static let white = Shade(0xFFFFFF)

    /// The page and card colours, and the Mac's canvas under its two pools
    /// of light at their brightest.
    static func surfaces(_ c: Case) -> [(String, Shade)] {
        let top = c.shade(NightTheme.canvasTop), bottom = c.shade(NightTheme.canvasBottom)
        return [
            ("the page", top), ("the page's foot", bottom),
            ("a card", c.shade(NightTheme.surface)), ("a raised card", c.shade(NightTheme.surfaceRaised)),
            ("the sidebar", c.shade(NightTheme.sidebar)),
            ("the first pool", c.shade(NightTheme.accent).over(top, alpha: NightPalette.poolAccentAlpha(c.variant))),
            ("the second pool", c.shade(NightTheme.accentLight).over(bottom, alpha: NightPalette.poolVioletAlpha(c.variant))),
        ]
    }

    /// Text on what isn't a plain surface.
    static func text(_ c: Case) -> [Pair] {
        let page = c.shade(NightTheme.canvasTop), card = c.shade(NightTheme.surface), raised = c.shade(NightTheme.surfaceRaised)
        let ink = c.shade(NightTheme.ink), ink2 = c.shade(NightTheme.ink2), ink3 = c.shade(NightTheme.ink3)
        let accentText = c.shade(NightTheme.accentText), accent = c.shade(NightTheme.accent), lumen = c.shade(NightTheme.lumen)
        let pool = surfaces(c)[5].1
        let right = c.shade(NightPalette.success), wrong = c.shade(NightPalette.error)
        let rightText = c.shade(NightPalette.successText), wrongText = c.shade(NightPalette.errorText)
        var pairs: [(String, Shade, Shade)] = [
            ("accent text on a tinted card", accentText, accent.over(card, alpha: 0.12)),
            ("the hint's arrow", accentText, accent.over(page, alpha: 0.08)),
            ("the hint's line", ink2, accent.over(page, alpha: 0.08)),
            ("the picked answer", ink, accent.over(raised, alpha: 0.20)),
            ("the right answer", ink, Shade(BrandPalette.success).over(raised, alpha: 0.18)),
            ("the right mark", rightText, Shade(BrandPalette.success).over(raised, alpha: 0.18)),
            ("the wrong answer", ink, Shade(BrandPalette.error).over(raised, alpha: 0.15)),
            ("the wrong mark", wrongText, Shade(BrandPalette.error).over(raised, alpha: 0.15)),
            ("the Mac's right row", rightText, right.over(card, alpha: NightPalette.Tint.answer)),
            ("the Mac's wrong row", wrongText, wrong.over(card, alpha: NightPalette.Tint.answer)),
            ("the student's turn on the Mac", ink, accent.over(pool, alpha: NightPalette.Tint.student(dark: true))),
            ("text on the key wash", ink, lumen.over(card, alpha: NightPalette.Tint.keyWash(dark: true))),
            ("a caption on the key wash", ink3, lumen.over(card, alpha: NightPalette.Tint.keyWash(dark: true))),
            ("a chip", accentText, lumen.over(card, alpha: NightPalette.Tint.chip(dark: true))),
            ("a hovered row", ink, lumen.over(card, alpha: NightPalette.Tint.hover)),
            // Floating chrome without glass, over a line of ink at worst.
            ("a placeholder on the Mac's chrome", ink3, card.over(ink, alpha: NightPalette.chromeTint)),
            ("a mode on the Mac's chrome", ink2, card.over(ink, alpha: NightPalette.chromeTint)),
            ("the mode menu of a narrow Mac window", accentText, card.over(ink, alpha: NightPalette.chromeTint)),
            ("white on the prominent fill", white, c.shade(NightTheme.prominent)),
            ("white on the prominent fill, hovered", white, c.shade(NightTheme.prominentHover)),
            ("white on the prominent fill, pressed", white, c.shade(NightTheme.prominentPressed)),
            ("white on a pressed button", white, c.shade(NightTheme.accentDark)),
        ]
        // The student's own bubble, all the way down its gradient.
        let top = c.shade(NightTheme.userBubbleTop), bottom = c.shade(NightTheme.userBubbleBottom)
        for step in 0...10 {
            pairs.append(("the student's bubble at \(step * 10)%", white, bottom.over(top, alpha: Double(step) / 10)))
        }
        return pairs.map { (name: $0.0, over: $0.1, under: $0.2, minimum: 4.5) }
    }

    /// Controls and their edges, and large text: 3:1.
    static func controls(_ c: Case) -> [Pair] {
        let page = c.shade(NightTheme.canvasTop), card = c.shade(NightTheme.surface), raised = c.shade(NightTheme.surfaceRaised)
        let accent = c.shade(NightTheme.accent), ring = c.shade(NightTheme.accentText)
        var pairs: [(String, Shade, Shade)] = [("a button's label", white, accent)]
        for (index, stop) in NightTheme.gradient.enumerated() {
            pairs.append(("a gradient button's label, stop \(index + 1)", white, c.shade(stop)))
        }
        for (name, surface) in [("the page", page), ("a card", card), ("a raised card", raised)] {
            pairs.append(("an icon, edge or button on \(name)", accent, surface))
            pairs.append(("the focus ring on \(name)", ring, surface))
            pairs.append(("the character's mark on \(name)", c.shade(NightTheme.spark), surface))
            pairs.append(("a text field's edge on \(name)", c.shade(NightTheme.fieldStroke, over: surface), surface))
            for kind in DebateTileKind.allCases {
                pairs.append(("the \(kind) tile on \(name)", Shade(DebateTilePalette.fillHex(kind)), surface))
            }
            pairs.append(("right, on \(name)", Shade(BrandPalette.success), surface))
            pairs.append(("wrong, on \(name)", Shade(BrandPalette.error), surface))
            // The XP gold and the streak's flame (RewardTokens.swift).
            pairs.append(("XP on \(name)", Shade(0xF2B53C), surface))
            pairs.append(("the streak on \(name)", Shade(0xFF7A1A), surface))
        }
        if c.variant.isIncreasedContrast {
            pairs.append(("a card's edge", c.shade(NightTheme.border), card))
            pairs.append(("a card's edge against the page", c.shade(NightTheme.border), page))
        }
        return pairs.map { (name: $0.0, over: $0.1, under: $0.2, minimum: 3) }
    }

    @Test("Every text token reads at 4.5:1 (7:1 under Increase Contrast) on every surface", arguments: cases)
    func textOnSurfaces(_ c: Case) {
        let tokens: [(String, Shade)] = [
            ("text", c.shade(NightTheme.ink)), ("second text", c.shade(NightTheme.ink2)),
            ("captions", c.shade(NightTheme.ink3)), ("accent text", c.shade(NightTheme.accentText)),
            ("right", c.shade(NightPalette.successText)), ("wrong", c.shade(NightPalette.errorText)),
        ]
        for (name, token) in tokens {
            for (surfaceName, surface) in Self.surfaces(c) {
                let ratio = BrandContrastTests.contrast(token, surface)
                #expect(ratio >= (c.variant.isIncreasedContrast ? 7 : 4.5),
                        "\(name) on \(surfaceName) is \(BrandContrastTests.ratio(ratio)):1")
            }
        }
    }

    @Test("Text on tints and fills reads at 4.5:1, controls and their edges at 3:1", arguments: cases)
    func pairs(_ c: Case) {
        for pair in Self.text(c) + Self.controls(c) {
            let ratio = BrandContrastTests.contrast(pair.over, pair.under)
            #expect(ratio >= pair.minimum, "\(pair.name) is \(BrandContrastTests.ratio(ratio)):1")
        }
    }

    @Test("Each border is the hairline flattened over its card", arguments: cases)
    func borders(_ c: Case) {
        let card = c.shade(NightTheme.surface)
        let flat = c.shade(NightPalette.hairline).over(card, alpha: NightPalette.hairline.shade(c.variant).alpha)
        let border = c.shade(NightTheme.border)
        for (a, b) in [(flat.r, border.r), (flat.g, border.g), (flat.b, border.b)] {
            #expect(abs(a - b) * 255 < 1.6)
        }
    }

    // MARK: Which colours

    @Test("Merc's theme is Night, untouched but for the student's bubble, a shade deeper so white reads on it")
    func mercIsNight() {
        let tokens: [(Themed<NightPalette.Quad>, NightPalette.Quad)] = [
            (NightTheme.canvasTop, NightPalette.canvasTop), (NightTheme.canvasBottom, NightPalette.canvasBottom),
            (NightTheme.surface, NightPalette.surface), (NightTheme.surfaceRaised, NightPalette.surfaceRaised),
            (NightTheme.sidebar, NightPalette.sidebar), (NightTheme.border, NightPalette.border),
            (NightTheme.ink, NightPalette.ink), (NightTheme.ink2, NightPalette.ink2), (NightTheme.ink3, NightPalette.ink3),
            (NightTheme.accentText, NightPalette.accentText), (NightTheme.accent, NightPalette.accent),
            (NightTheme.accentLight, NightPalette.violet), (NightTheme.lumen, NightPalette.lumen),
            (NightTheme.prominent, NightPalette.prominent), (NightTheme.fieldStroke, NightPalette.fieldStroke),
        ]
        for (themed, night) in tokens { #expect(themed.merc == night) }
        #expect(NightTheme.gradient.map(\.merc.dark.hex) == [0x3D5AFF, 0x7C3AED, 0xB53BE8])
        // They were `accent` #6366F1 and `violet` #8B5CF6: 4.47 and 4.23:1.
        #expect(NightTheme.userBubbleTop.merc.dark.hex == 0x6063F0 && NightTheme.userBubbleBottom.merc.dark.hex == 0x8455F0)
    }

    @Test("Luna's and Mars's colours are the ones in their art and on the website")
    func sources() {
        #expect(NightTheme.accentText.luna.dark.hex == 0x9ED4FF)
        #expect(NightTheme.accentDark.luna.dark.hex == 0x2D369F)
        #expect(NightTheme.spark.luna.dark.hex == 0xFFE079)
        // The website's debate.css: --plane-mars, --seam, and the plane's text.
        #expect(NightTheme.canvasTop.mars.dark.hex == 0x42162A)
        #expect(NightTheme.spark.mars.dark.hex == 0xFF7F50)
        #expect(NightTheme.ink2.mars.dark.hex == 0xE8CBCB)
        #expect(NightTheme.ink3.mars.dark.hex == 0xCFA9AC)
        #expect(NightTheme.accentText.mars.dark.hex == 0xFFB596)
    }

    @Test("Only Luna and Mars have a theme of their own; whoever steps in for a turn wears Merc's")
    func themes() {
        #expect(CastMember.allCases.map(BrandTheme.init) == [.merc, .merc, .mars, .merc, .luna])
    }

    // MARK: Which screen

    @Test("The screen that came last is in front, and leaves nothing behind")
    func screens() {
        final class Screen {}
        let chat = Screen(), debate = Screen()
        var screens = BrandScreens()
        #expect(screens.front == .merc)
        screens.show(.luna, by: ObjectIdentifier(chat))
        screens.show(.mars, by: ObjectIdentifier(debate))
        #expect(screens.front == .mars)
        // The chat leaves the window only once the full screen is up.
        screens.hide(ObjectIdentifier(chat))
        #expect(screens.front == .mars)
        // And it is back before the full screen has gone.
        screens.show(.luna, by: ObjectIdentifier(chat))
        screens.hide(ObjectIdentifier(debate))
        #expect(screens.front == .luna)
        screens.show(.merc, by: ObjectIdentifier(chat))
        #expect(screens.front == .merc)
        screens.show(.mars, by: ObjectIdentifier(chat))
        screens.hide(ObjectIdentifier(chat))
        #expect(screens.front == .merc)
    }
}

#if os(macOS)
import AppKit
import SwiftUI

/// The Mac's tokens as a real view draws them.
@Suite("The Mac's tokens follow the front screen", .serialized)
@MainActor
struct FrontBrandThemeTests {
    /// Reads its colours the four ways the app does: in a body, a modifier,
    /// a button style, and a child that has no input of its own.
    /// Beside them, each theme's own colour, to compare with in the same
    /// picture (a display's profile shifts them all alike).
    private struct Swatches: View {
        var body: some View {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    BrandColor.background
                    Color.clear.modifier(Fill())
                    Button("") {}.buttonStyle(Style())
                    Child()
                }
                ForEach(BrandTheme.allCases, id: \.self) { Night.color(NightTheme.canvasTop[$0]) }
            }
        }
        private struct Fill: ViewModifier { func body(content: Content) -> some View { content.background(BrandColor.background) } }
        private struct Style: ButtonStyle {
            func makeBody(configuration: Configuration) -> some View { BrandColor.background }
        }
        private struct Child: View { var body: some View { BrandColor.background } }
    }

    @Test("A mode change redraws every view that reads a token, there and back")
    func followsThereAndBack() async throws {
        final class Screen {}
        let screen = ObjectIdentifier(Screen.self)
        let host = NSHostingView(rootView: Swatches().frame(width: 40, height: 80).environment(\.colorScheme, .dark))
        host.frame = CGRect(x: 0, y: 0, width: 40, height: 80)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { FrontBrandTheme.shared.change { $0.hide(screen) } }

        for theme in [BrandTheme.merc, .luna, .mars, .luna, .merc] {
            FrontBrandTheme.shared.change { $0.show(theme, by: screen) }
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            func pixel(column: Int, row: Int) throws -> [Int] {
                let color = try #require(picture.colorAt(x: (2 * column + 1) * picture.pixelsWide / 8,
                                                         y: (2 * row + 1) * picture.pixelsHigh / 8))
                return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
            }
            let own = try BrandTheme.allCases.map { try pixel(column: $0.rawValue + 1, row: 0) }
            #expect(Set(own).count == 3)
            for row in 0..<4 {
                #expect(try pixel(column: 0, row: row) == own[theme.rawValue], "\(theme), row \(row)")
            }
        }
    }

    @Test("The help card is the same picture whoever has the chat")
    func helpCard() async throws {
        struct Mark: View { var body: some View { BrandColor.accentText } }
        final class Screen {}
        let screen = ObjectIdentifier(Screen.self)
        let host = NSHostingView(rootView: CrisisResourcesCard()
            .frame(width: 520, height: 700).background(.black)
            .overlay(alignment: .bottom) { Mark().frame(height: 20) }
            .environment(\.colorScheme, .dark))
        host.frame = CGRect(x: 0, y: 0, width: 520, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { FrontBrandTheme.shared.change { $0.hide(screen) } }

        var cards: [[Int]] = [], pages: Set<Int> = []
        for theme in BrandTheme.allCases {
            FrontBrandTheme.shared.change { $0.show(theme, by: screen) }
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            func pixel(_ x: Int, _ y: Int) throws -> Int {
                let color = try #require(picture.colorAt(x: x, y: y))
                return [color.redComponent, color.greenComponent, color.blueComponent].reduce(0) { $0 * 256 + Int(($1 * 255).rounded()) }
            }
            let foot = picture.pixelsHigh - 10 * picture.pixelsHigh / 700
            pages.insert(try pixel(picture.pixelsWide / 2, foot))
            var card: [Int] = []
            for y in stride(from: 0, to: picture.pixelsHigh * 660 / 700, by: 3) {
                for x in stride(from: 0, to: picture.pixelsWide, by: 5) { card.append(try pixel(x, y)) }
            }
            cards.append(card)
        }
        #expect(pages.count == 3, "the page beside it did change")
        #expect(cards[1] == cards[0] && cards[2] == cards[0])
        #expect(Set(cards[0]).count > 4, "and there is a card")
    }
}
#endif
