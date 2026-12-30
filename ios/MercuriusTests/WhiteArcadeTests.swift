import DesignSystem
import SwiftUI
import Testing
import UIKit
import WebKit
@testable import Arcade

/// The parts of the white Arcade as the iPhone draws them. `ArcadeLookTests`
/// has the colours themselves and the frame's size; a scrolling menu and a web
/// view can't be drawn here.
@Suite("The white Arcade's parts")
@MainActor
struct WhiteArcadeTests {
    private typealias Picture = WhiteComponentTests.Picture

    private func card(_ game: ArcadeGame, best: Int? = nil, isPictureAway: Bool = false, width: CGFloat = 171,
                      textSize: DynamicTypeSize = .large) throws -> Picture {
        try Picture(ArcadeCard(game: game, best: best, isPictureAway: isPictureAway), look: .white, width: width, textSize: textSize)
    }

    // MARK: The menu's cards

    @Test("A card is its game's colour round its picture, with its name in the game's ink", arguments: ArcadeGame.allCases)
    func cards(_ game: ArcadeGame) throws {
        let drawn = try card(game)
        let fill = game.look.background
        // The kit's 171 by 154, with SF in place of Inter.
        #expect((150...158).contains(drawn.height), "\(drawn.height)")
        // Left of the picture, between it and the name, and under the name.
        #expect(drawn.isNear(fill, 3, 60) && drawn.isNear(fill, 85, 113) && drawn.isNear(fill, 85, drawn.height - 5))
        #expect(!drawn.isNear(fill, 85, 60), "no picture")
        #expect(drawn.isNear(0xFFFFFF, 0, 0), "a round corner")
        let words = (112..<drawn.height).reduce(0) { sum, y in sum + (0..<drawn.width).count { drawn.isNear(game.look.ink, $0, y) } }
        #expect(words > 60, "\(words)")
    }

    @Test("The best XP of the visit is on the picture in green on white, and only when there is one")
    func best() throws {
        for game in [ArcadeGame.catchMerc, .tokenRush] {
            let plain = try card(game), played = try card(game, best: 40), none = try card(game, best: 0)
            #expect(plain.height == played.height)
            // 7 in from the picture's top right corner, 14 from the card's.
            #expect(played.isNear(0xFFFFFF, 145, 17) && !plain.isNear(0xFFFFFF, 145, 17))
            #expect(played.count(0x127A43) > plain.count(0x127A43) + 30)
            #expect(none.isNear(0xFFFFFF, 145, 17), "a run with no XP is still a run")
        }
    }

    @Test("While its picture is away the card keeps its place and its name")
    func away() throws {
        let away = try card(.biasBuster, isPictureAway: true)
        #expect(away.isNear(ArcadeGame.biasBuster.look.background, 85, 60))
        #expect(try away.height == card(.biasBuster).height && away.count(ArcadeGame.biasBuster.look.ink) > 60)
    }

    @Test("At the largest text sizes the picture is small, beside the name")
    func largeText() throws {
        let drawn = try card(.ethicsAdventure, best: 30, width: 350, textSize: .accessibility3)
        let fill = ArcadeGame.ethicsAdventure.look.background
        #expect(drawn.height >= 110)
        #expect(!drawn.isNear(fill, 55, drawn.height / 2) && drawn.isNear(fill, 110, drawn.height / 2))
        #expect(drawn.isNear(fill, 345, drawn.height / 2))
        #expect(drawn.count(ArcadeGame.ethicsAdventure.look.ink) > 300 && drawn.count(0x127A43) > 60)
    }

    @Test("A picture fills its frame with the part it is given, and no other", arguments: ArcadeGame.allCases)
    func crops(_ game: ArcadeGame) throws {
        for crop in [game.cardCrop, game.squareCrop] {
            let part = try Picture(#require(game.picture?.cropping(to: crop)))
            let drawn = try Picture(ArcadePicture(game: game, crop: crop).frame(width: crop.width, height: crop.height),
                                    look: .white, width: crop.width)
            #expect(drawn.width == part.width && drawn.height == part.height)
            var off = 0, looked = 0
            for x in stride(from: 4, to: part.width - 4, by: 9) {
                for y in stride(from: 4, to: part.height - 4, by: 9) {
                    looked += 1
                    if abs(drawn.luminance(x, y) - part.luminance(x, y)) > 30 { off += 1 }
                }
            }
            #expect(off * 50 < looked, "\(off) of \(looked)")
        }
    }

    // MARK: VoiceOver

    /// Everything VoiceOver can stop at under `root`, and the web views it can
    /// go into.
    private func stops(under root: NSObject, depth: Int = 0) -> [NSObject] {
        if root is WKWebView { return [root] }
        if root.isAccessibilityElement { return [root] }
        guard depth < 60, !root.accessibilityElementsHidden else { return [] }
        let children = root.accessibilityElements?.compactMap { $0 as? NSObject } ?? (root as? UIView)?.subviews ?? []
        return children.flatMap { stops(under: $0, depth: depth + 1) }
    }

    @Test("In a game VoiceOver reaches the page itself, with nothing nameless over it")
    func reachesThePage() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = UIHostingController(rootView: WhiteArcade(startingAt: .privacyPatrol, sections: nil, doneLabel: "Done.",
                                                                              onFinish: { _ in }, onDone: {}))
        window.isHidden = false
        defer { window.isHidden = true }
        var found: [NSObject] = []
        for _ in 0..<80 where !found.contains(where: { $0 is WKWebView }) {
            try await Task.sleep(for: .milliseconds(100))
            window.layoutIfNeeded()
            found = stops(under: window)
        }
        let names = found.map { $0 is WKWebView ? "the page" : $0.accessibilityLabel ?? "" }
        #expect(names == ["Done.", "Privacy Patrol", "the page", "Decide what to lock and what to post."])
    }

    // MARK: Done

    @Test("Done is a white pill 44 tall with an edge that shows on what is behind it")
    func done() throws {
        for (edge, hex) in [(Color?.none, UInt32(0x8F8F8F)), (ArcadeLook.color(0x8A5200), 0x8A5200)] {
            let drawn = try Picture(ArcadeDoneLabel(edge: edge).fixedSize(), look: .white, width: 120, scale: 2)
            #expect(drawn.height == 88)
            #expect(drawn.isNear(hex, 120, 0) && drawn.isNear(0xFFFFFF, 120, 12))
        }
        let largest = try Picture(ArcadeDoneLabel(edge: nil).fixedSize(), look: .white, width: 200, textSize: .accessibility1)
        #expect(largest.height >= 44)
    }

    // MARK: The lesson's card

    private func lessonCard(_ game: ArcadeGame, hasArt: Bool, look: BrandLook, style: PracticeGameButton.Style = .card,
                            textSize: DynamicTypeSize = .large) throws -> Picture {
        let offer = PracticeGameOffer(title: "Play \(game.title)", detail: game.practiceLine, art: hasArt ? game.practiceArt : nil) {}
        return try Picture(PracticeGameButton(offer, style: style), look: look, width: 342, textSize: textSize)
    }

    @Test("A lesson's game has its own colour and picture on its card", arguments: ArcadeGame.allCases)
    func lessonCards(_ game: ArcadeGame) throws {
        let drawn = try lessonCard(game, hasArt: true, look: .white)
        let fill = game.look.background, middle = drawn.height / 2
        #expect(drawn.height >= 96)
        #expect(drawn.isNear(fill, 171, 3) && drawn.isNear(fill, 6, middle) && drawn.isNear(fill, 335, middle))
        #expect(!drawn.isNear(fill, 50, middle), "no picture")
        // No edge, no controller, black words.
        #expect(drawn.isNear(fill, 171, 0) && drawn.count(0x000000) > 60)
    }

    @Test("At the largest text sizes the words have the card to themselves")
    func largeLessonCard() throws {
        let drawn = try lessonCard(.catchMerc, hasArt: true, look: .white, textSize: .accessibility3)
        let merc = (0..<drawn.height).contains { y in !drawn.isNear(0xFFF1CF, 12, y) && y > 24 && y < drawn.height - 24 }
        #expect(!merc && drawn.height > 150)
    }

    @Test("Without a picture, in the slim row and at night the button has no game colour")
    func plainButton() throws {
        let plain = try lessonCard(.biasBuster, hasArt: false, look: .white)
        #expect(plain.isNear(0x8F8F8F, 171, 0) && plain.count(0xFFF3D1) > 1500 && plain.count(0xFFE6DB) < 40)
        #expect(try lessonCard(.biasBuster, hasArt: true, look: .white, style: .row)
            == lessonCard(.biasBuster, hasArt: false, look: .white, style: .row))
        for style in [PracticeGameButton.Style.card, .row] {
            let withArt = try lessonCard(.biasBuster, hasArt: true, look: .night, style: style)
            #expect(try withArt == lessonCard(.biasBuster, hasArt: false, look: .night, style: style))
            #expect(withArt.count(0xFFE6DB) < 40)
        }
    }
}
