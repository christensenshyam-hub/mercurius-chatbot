import ImageIO
import SwiftUI

public extension View {
    /// Luna's moonlit lake behind her in an empty Discussion (LunaKit), with
    /// this view's bottom edge where she stands. `width`: the room there is.
    /// `isWholePage`: the picture meets the page's own sides, as in the
    /// design; anywhere else they fade into the page.
    func standsAtLunaLake(width: CGFloat, isWholePage: Bool) -> some View {
        let shown = min(width, LunaLake.maxWidth)
        return background(alignment: .bottom) {
            LunaLake(width: shown, fadesSides: !isWholePage).offset(y: LunaLake.height(shown) * (1 - LunaLake.ground))
        }
    }
}

/// The picture as it was painted, faded into the page.
public struct LunaLake: View {
    let width: CGFloat
    let fadesSides: Bool

    /// The widest iPhone's page.
    public static let maxWidth: CGFloat = 440
    /// Where she stands, down from the top.
    static let ground: CGFloat = 0.7
    static func height(_ width: CGFloat) -> CGFloat { width * 1230 / 1404 }
    /// From where she stands to the near shore: words start below it.
    public static func shore(_ width: CGFloat) -> CGFloat { height(width) * (0.92 - ground) }

    public var body: some View {
        if let picture = Self.picture {
            Image(decorative: picture, scale: 3)
                .resizable()
                .frame(width: width, height: Self.height(width))
                .mask { if fadesSides { Self.sides } else { Color.black } }
                .mask { Self.fade }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private static let fade = LinearGradient(
        stops: [.init(color: .clear, location: 0.13), .init(color: .black, location: 0.32),
                .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
        startPoint: .top, endPoint: .bottom)

    /// Slow at both ends, so no edge shows.
    private static let sides: LinearGradient = {
        let ramp: [(CGFloat, Double)] = [(0, 0), (0.08, 0.1), (0.17, 0.5), (0.26, 0.9), (0.34, 1)]
        let stops = ramp + ramp.reversed().map { (1 - $0.0, $0.1) }
        return LinearGradient(stops: stops.map { .init(color: .black.opacity($0.1), location: $0.0) },
                              startPoint: .leading, endPoint: .trailing)
    }()

    /// 1404 × 1230 px, from DesignSystem's resources.
    static let picture: CGImage? = {
        guard let url = Bundle.module.url(forResource: "LunaLake", withExtension: "png", subdirectory: "CastArt"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()
}
