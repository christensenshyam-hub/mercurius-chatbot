import CoreGraphics
import DesignSystem
import ImageIO
import SwiftUI

/// A game's own colours in the white Arcade: its page and card, and the name
/// on them. The only colours here that aren't `BrandColor`'s. Its name reads
/// at 4.5:1 on its background, and at 7:1 under Increase Contrast
/// (`ArcadeLookTests`).
struct ArcadeLook: Equatable, Sendable {
    let background: UInt32
    let ink: UInt32
    let inkHC: UInt32

    /// The page's own navy, behind a game that hasn't drawn yet.
    static let stage: UInt32 = 0x101733

    static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var backgroundColor: Color { Self.color(background) }
    func ink(increasedContrast: Bool) -> Color { Self.color(increasedContrast ? inkHC : ink) }
}

extension ArcadeGame {
    var look: ArcadeLook {
        switch self {
        case .catchMerc: ArcadeLook(background: 0xFFF1CF, ink: 0x8A5200, inkHC: 0x764600)
        case .promptBuilder: ArcadeLook(background: 0xDDF6F4, ink: 0x0B6E6A, inkHC: 0x095A57)
        case .biasBuster: ArcadeLook(background: 0xFFE6DB, ink: 0xB0431A, inkHC: 0x853213)
        case .tokenRush: ArcadeLook(background: 0xE6EDFF, ink: 0x3B56B8, inkHC: 0x31489B)
        case .privacyPatrol: ArcadeLook(background: 0xDDF5EA, ink: 0x0B6B4C, inkHC: 0x095B40)
        case .factDetective: ArcadeLook(background: 0xFBEBD8, ink: 0x8A4F12, inkHC: 0x74420F)
        case .ethicsAdventure: ArcadeLook(background: 0xFDE3EF, ink: 0xA8286A, inkHC: 0x8B2157)
        case .battleMerc: ArcadeLook(background: 0xEFE4FF, ink: 0x6A3BBD, inkHC: 0x5B32A2)
        }
    }

    // MARK: Its picture

    /// Every picture's size, in pixels: 9:16, as the page's stage.
    static let pictureSize = CGSize(width: 540, height: 960)

    /// What a menu card shows of it. Chosen picture by picture, so no words
    /// are cut in half.
    var cardCrop: CGRect {
        switch self {
        case .catchMerc, .promptBuilder, .privacyPatrol: Self.wide(y: 291)
        case .biasBuster: Self.wide(y: 346)
        case .tokenRush: Self.wide(y: 317)
        case .factDetective: Self.wide(y: 261)
        case .ethicsAdventure: Self.wide(y: 259)
        // Above "Your point!".
        case .battleMerc: CGRect(x: 49, y: 222, width: 442, height: 287)
        }
    }

    private static func wide(y: CGFloat) -> CGRect { CGRect(x: 29, y: y, width: 482, height: 313) }

    /// What a lesson's card shows, and a menu card at the largest text sizes.
    var squareCrop: CGRect {
        switch self {
        case .catchMerc: Self.square(10, 330, 320)
        case .promptBuilder: Self.square(215, 338, 270)
        case .biasBuster: Self.square(0, 310, 360)
        case .tokenRush: Self.square(110, 312, 360)
        case .privacyPatrol: Self.square(90, 280, 360)
        case .factDetective: Self.square(0, 262, 360)
        case .ethicsAdventure: Self.square(0, 200, 360)
        case .battleMerc: Self.square(240, 226, 285)
        }
    }

    private static func square(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: side, height: side)
    }

    /// From this package's `Thumbs`, read once.
    @MainActor var picture: CGImage? {
        if let kept = Self.pictures[self] { return kept }
        guard let url = Bundle.module.url(forResource: rawValue, withExtension: "jpg", subdirectory: "Thumbs"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        Self.pictures[self] = picture
        return picture
    }

    @MainActor private static var pictures: [ArcadeGame: CGImage] = [:]

    /// The game on its lesson's card.
    @MainActor public var practiceArt: PracticeGameArt? {
        guard let square = picture?.cropping(to: squareCrop) else { return nil }
        return PracticeGameArt(picture: Image(decorative: square, scale: 1), background: look.backgroundColor,
                               inkHC: look.ink(increasedContrast: true))
    }
}

/// A part of a game's picture, filling its frame. `crop` is in the picture's
/// own pixels.
struct ArcadePicture: View {
    let game: ArcadeGame
    var crop = CGRect(origin: .zero, size: ArcadeGame.pictureSize)

    var body: some View {
        GeometryReader { box in
            let scale = max(box.size.width / crop.width, box.size.height / crop.height)
            let whole = ArcadeGame.pictureSize
            if let picture = game.picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: whole.width * scale, height: whole.height * scale)
                    .position(x: box.size.width / 2 + (whole.width / 2 - crop.midX) * scale,
                              y: box.size.height / 2 + (whole.height / 2 - crop.midY) * scale)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
