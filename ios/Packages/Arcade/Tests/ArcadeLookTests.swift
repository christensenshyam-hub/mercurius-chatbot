import CoreGraphics
import Foundation
import Testing
@testable import Arcade

/// The white Arcade's own colours, pictures and measures, checked on the Mac's
/// test host. The colours are plain values, and so are the few of the app's
/// that are drawn on them (`BrandToken`'s white column).
@Suite("The white Arcade")
@MainActor
struct ArcadeLookTests {
    private func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double(hex >> shift & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("A game's name reads on its own colour, and on white its ink is an edge you can see", arguments: ArcadeGame.allCases)
    func names(_ game: ArcadeGame) {
        let look = game.look
        #expect(contrast(look.ink, look.background) >= 4.5)
        #expect(contrast(look.inkHC, look.background) >= 7)
        #expect(contrast(look.ink, 0xFFFFFF) >= 3)
        // Done's edge, between white and the game's colour.
        #expect(contrast(look.ink, look.background) >= 3)
    }

    @Test("So do the lesson card's title and second line", arguments: ArcadeGame.allCases)
    func otherText(_ game: ArcadeGame) {
        let background = game.look.background
        #expect(contrast(0x000000, background) >= 7)
        #expect(contrast(0x555555, background) >= 4.5)
        #expect(contrast(0x333333, background) >= 7)
    }

    @Test("Every game has its own colours, and the darker ink under Increase Contrast")
    func colours() {
        let looks: [ArcadeGame: ArcadeLook] = [
            .catchMerc: ArcadeLook(background: 0xFFF1CF, ink: 0x8A5200, inkHC: 0x764600),
            .promptBuilder: ArcadeLook(background: 0xDDF6F4, ink: 0x0B6E6A, inkHC: 0x095A57),
            .biasBuster: ArcadeLook(background: 0xFFE6DB, ink: 0xB0431A, inkHC: 0x853213),
            .tokenRush: ArcadeLook(background: 0xE6EDFF, ink: 0x3B56B8, inkHC: 0x31489B),
            .privacyPatrol: ArcadeLook(background: 0xDDF5EA, ink: 0x0B6B4C, inkHC: 0x095B40),
            .factDetective: ArcadeLook(background: 0xFBEBD8, ink: 0x8A4F12, inkHC: 0x74420F),
            .ethicsAdventure: ArcadeLook(background: 0xFDE3EF, ink: 0xA8286A, inkHC: 0x8B2157),
            .battleMerc: ArcadeLook(background: 0xEFE4FF, ink: 0x6A3BBD, inkHC: 0x5B32A2),
        ]
        #expect(looks.count == 8)
        for (game, look) in looks {
            #expect(game.look == look, "\(game)")
            #expect(game.look.backgroundColor == ArcadeLook.color(look.background))
            #expect(game.look.ink(increasedContrast: false) == ArcadeLook.color(look.ink))
            #expect(game.look.ink(increasedContrast: true) == ArcadeLook.color(look.inkHC))
            #expect(game.practiceArt?.background == ArcadeLook.color(look.background))
            #expect(game.practiceArt?.inkHC == ArcadeLook.color(look.inkHC))
        }
    }

    @Test("Every game's picture is in the bundle, whole, and both crops lie inside it", arguments: ArcadeGame.allCases)
    func pictures(_ game: ArcadeGame) throws {
        let picture = try #require(game.picture)
        #expect(CGSize(width: picture.width, height: picture.height) == ArcadeGame.pictureSize)
        let whole = CGRect(origin: .zero, size: ArcadeGame.pictureSize)
        #expect(whole.contains(game.cardCrop) && whole.contains(game.squareCrop))
        // The card's picture is 157 by 102, so nothing more is cut off there.
        #expect(abs(game.cardCrop.width / game.cardCrop.height - 157.0 / 102) < 0.01)
        #expect(game.squareCrop.width == game.squareCrop.height)
        #expect(game.practiceArt != nil)
    }

    @Test("The crops are the ones chosen by eye: no words cut in half")
    func crops() {
        func wide(_ y: CGFloat) -> CGRect { CGRect(x: 29, y: y, width: 482, height: 313) }
        func square(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) -> CGRect { CGRect(x: x, y: y, width: side, height: side) }
        let crops: [ArcadeGame: (card: CGRect, square: CGRect)] = [
            .catchMerc: (wide(291), square(10, 330, 320)),
            .promptBuilder: (wide(291), square(215, 338, 270)),
            .biasBuster: (wide(346), square(0, 310, 360)),
            .tokenRush: (wide(317), square(110, 312, 360)),
            .privacyPatrol: (wide(291), square(90, 280, 360)),
            .factDetective: (wide(261), square(0, 262, 360)),
            .ethicsAdventure: (wide(259), square(0, 200, 360)),
            .battleMerc: (CGRect(x: 49, y: 222, width: 442, height: 287), square(240, 226, 285)),
        ]
        #expect(crops.count == 8)
        for (game, crop) in crops { #expect(game.cardCrop == crop.card && game.squareCrop == crop.square, "\(game)") }
    }

    @Test("The lesson button's second line says the game is optional, and what it asks")
    func practiceLines() {
        let lines: [ArcadeGame: String] = [
            .catchMerc: "Optional practice. Spot the detail Merc made up.",
            .promptBuilder: "Optional practice. Build a clear request.",
            .biasBuster: "Optional practice. Dodge bias and catch fair claims.",
            .tokenRush: "Optional practice. Predict the next word.",
            .privacyPatrol: "Optional practice. Decide what to lock and what to post.",
            .factDetective: "Optional practice. Find the source that settles a claim.",
            .ethicsAdventure: "Optional practice. Decide how a voice clone gets used.",
            .battleMerc: "Optional practice. First to three wins the quiz.",
        ]
        #expect(lines.count == 8)
        for (game, line) in lines { #expect(game.practiceLine == line) }
    }

    // MARK: The frame

    struct Window: CustomTestStringConvertible, Sendable {
        let name: String, width: CGFloat, height: CGFloat, stage: CGFloat, showsLine: Bool
        var testDescription: String { name }
    }

    /// The safe area of each, and the stage that fits it.
    nonisolated static let windows = [
        Window(name: "iPhone SE", width: 375, height: 647, stage: 329, showsLine: false),
        Window(name: "iPhone mini", width: 375, height: 728, stage: 343, showsLine: true),
        Window(name: "iPhone, 390", width: 390, height: 763, stage: 358, showsLine: true),
        Window(name: "iPhone, 430", width: 430, height: 839, stage: 398, showsLine: true),
        Window(name: "iPad", width: 820, height: 1136, stage: 578, showsLine: true),
        Window(name: "iPad on its side", width: 1180, height: 776, stage: 376, showsLine: true),
        Window(name: "iPad mini on its side", width: 1133, height: 700, stage: 359, showsLine: false),
        Window(name: "iPad, a third of it", width: 320, height: 1136, stage: 308, showsLine: true),
    ]

    @Test("The stage is as large as its window lets it be", arguments: windows)
    func fits(_ window: Window) {
        let fit = ArcadeFrameLayout.fit(in: CGSize(width: window.width, height: window.height), header: 44, line: 20)
        #expect(fit.stage.width == window.stage)
        #expect(fit.showsLine == window.showsLine)
        // Under the name's row, with more room where there is a line below.
        #expect(fit.stage.minY == (window.showsLine ? CGFloat(63) : 53))
        // The page's Pause button, 62 of its 432 across.
        #expect(fit.stage.width * 62 / 432 >= 44)
    }

    @Test("Its height ends on a pixel, never short of 9:16")
    func pixels() {
        let fit = ArcadeFrameLayout.fit(in: CGSize(width: 390, height: 763), header: 44, line: 20, pixel: 1 / 3)
        #expect(fit.stage.width == 358)
        // 358 x 16 / 9 is 636.44.
        #expect(abs(fit.stage.height - (636 + 2.0 / 3)) < 0.001)
    }

    @Test("It is always 9:16, inside the window, and clear of the name and the line")
    func holds() {
        for width in stride(from: CGFloat(320), through: 1366, by: 61) {
            for height in stride(from: CGFloat(560), through: 1300, by: 37) {
                for (header, line) in [(CGFloat(44), CGFloat(20)), (52, 31)] {
                    let (stage, showsLine) = ArcadeFrameLayout.fit(in: CGSize(width: width, height: height), header: header, line: line)
                    let foot = showsLine ? stage.maxY + 16 + line : stage.maxY
                    #expect(abs(stage.height - stage.width * 16 / 9) <= 1 && stage.width > 200)
                    #expect(stage.minX >= 6 && stage.maxX <= width - 5 && stage.minY >= header + 9 && foot <= height)
                }
            }
        }
    }
}
