import Testing
import Foundation
@testable import DesignSystem

/// WCAG 2.x contrast for Daily Debate's three fixed tile colours
/// (`DebateTilePalette`), next to `NightContrastTests` and
/// `BrandContrastTests`. A tile is a UI component (1.4.11: 3:1 against what
/// it sits on); its glyph is held to the text minimum (4.5:1) on its fill.
///
/// The fills sit on the iPhone's dark surfaces and the Mac's dark ones; on
/// the Mac's light surfaces the fills are pale, so each tile's edge carries
/// the 3:1 there. The share image draws the tiles on its own dark panel
/// (`shareCardPanelHex`).
@Suite("Daily Debate tile contrast")
struct DebateTileContrastTests {
    typealias Variant = NightPalette.Variant

    static func luminance(_ hex: UInt32) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(Double((hex >> 16) & 0xFF) / 255)
        let g = linear(Double((hex >> 8) & 0xFF) / 255)
        let b = linear(Double(hex & 0xFF) / 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let hi = max(luminance(a), luminance(b))
        let lo = min(luminance(a), luminance(b))
        return (hi + 0.05) / (lo + 0.05)
    }

    static let surfaces: [(String, NightPalette.Quad)] = [
        ("canvasTop", NightPalette.canvasTop),
        ("surface", NightPalette.surface),
        ("surfaceRaised", NightPalette.surfaceRaised),
    ]

    static let darkVariants: [Variant] = [.dark, .darkHC]
    static let lightVariants: [Variant] = [.light, .lightHC]

    /// The share image's page behind the tiles (the website's night).
    static let shareCardPanelHex: UInt32 = 0x0A1130

    @Test("The fills are the planned fixed colours")
    func fixedColours() {
        #expect(DebateTilePalette.greenHex == 0x22C55E)
        #expect(DebateTilePalette.greenHex == BrandPalette.success)
        // The same gold as BrandColor.xpGold (RewardTokens.swift).
        #expect(DebateTilePalette.yellowHex == 0xF2B53C)
        #expect(Set(DebateTileKind.allCases.map(DebateTilePalette.fillHex)).count == 3)
    }

    @Test("Every fill reads at 3:1 on every dark surface", arguments: DebateTileKind.allCases)
    func fillOnDarkSurfaces(kind: DebateTileKind) {
        for variant in Self.darkVariants {
            for (name, quad) in Self.surfaces {
                let ratio = Self.contrast(DebateTilePalette.fillHex(kind), quad.shade(variant).hex)
                #expect(ratio >= 3.0, "\(kind) on \(name) (\(variant)): \(ratio)")
            }
        }
        #expect(Self.contrast(DebateTilePalette.fillHex(kind), Self.shareCardPanelHex) >= 3.0)
    }

    @Test("Every edge reads at 3:1 on every light surface", arguments: DebateTileKind.allCases)
    func edgeOnLightSurfaces(kind: DebateTileKind) {
        for variant in Self.lightVariants {
            for (name, quad) in Self.surfaces {
                let ratio = Self.contrast(DebateTilePalette.edgeHex(kind), quad.shade(variant).hex)
                #expect(ratio >= 3.0, "\(kind) edge on \(name) (\(variant)): \(ratio)")
            }
        }
    }

    @Test("On the white look's page and on Mars's soft card, each tile's edge, the open round's and an empty slot's dashes read at 3:1",
          arguments: [false, true])
    func edgesOnWhite(increasedContrast: Bool) {
        func shade(_ token: BrandToken) -> UInt32 {
            token.shade(look: .white, theme: .mars, helper: nil, increasedContrast: increasedContrast).hex
        }
        #expect(increasedContrast || (shade(.background) == 0xFFFFFF && shade(.accentSoft) == 0xFDECEE))
        for page in [shade(.background), shade(.accentSoft)] {
            for kind in DebateTileKind.allCases {
                #expect(Self.contrast(DebateTilePalette.edgeHex(kind), page) >= 3, "\(kind)")
            }
            #expect(Self.contrast(shade(.accentText), page) >= 3, "the open round")
            #expect(Self.contrast(shade(DebateTilePalette.emptyEdge(.white)), page) >= 3, "an empty slot")
        }
        // The open round's edge also has its own grey fill inside it.
        #expect(Self.contrast(shade(.accentText), shade(.surfaceElevated)) >= 3)
    }

    @Test("The glyph reads at 4.5:1 on its fill", arguments: DebateTileKind.allCases)
    func glyphOnFill(kind: DebateTileKind) {
        let ratio = Self.contrast(DebateTilePalette.inkHex, DebateTilePalette.fillHex(kind))
        #expect(ratio >= 4.5, "glyph on \(kind): \(ratio)")
    }

    @Test("Colour is never the only signal: each tile has its own glyph, name and square")
    func distinctNonColourCues() {
        let kinds = DebateTileKind.allCases
        #expect(Set(kinds.map(DebateTilePalette.symbol)).count == kinds.count)
        #expect(Set(kinds.map(DebateTilePalette.spokenName)).count == kinds.count)
        #expect(kinds.map(DebateTilePalette.emoji) == ["🟩", "🟨", "⬜"])
    }

    @Test("A row reads as one line for VoiceOver")
    func spokenRow() {
        #expect(DebateTileRow.spokenRow([]) == "No rounds played yet")
        #expect(DebateTileRow.spokenRow([.green, .gray])
                == "Round 1 green, strong. Round 2 gray, didn't count. 3 rounds to go")
        #expect(DebateTileRow.spokenRow([.yellow, .yellow, .yellow, .yellow])
                .hasSuffix("1 round to go"))
        #expect(!DebateTileRow.spokenRow([.green, .green, .green, .green, .green]).contains("to go"))
    }
}
