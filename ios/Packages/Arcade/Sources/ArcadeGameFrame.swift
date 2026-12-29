import CoreGraphics
import DesignSystem
import SwiftUI

/// Where the 9:16 stage goes in a game's page: as large as it can be with the
/// name above it and, where there is room, its line underneath.
enum ArcadeFrameLayout {
    /// Between the safe area's top and the name's row.
    static let top: CGFloat = 1

    /// `size` is the safe area; `header` and `line` are the heights of the
    /// name's row and of the line, in the student's text size. `pixel` is one
    /// pixel, in points.
    static func fit(in size: CGSize, header: CGFloat, line: CGFloat, pixel: CGFloat = 1) -> (stage: CGRect, showsLine: Bool) {
        let isNarrow = size.width < 340
        func height(_ rest: CGFloat) -> CGFloat { (size.height - top - header - rest) * 9 / 16 }
        // The page's Pause is 62 of its 432 across, and has to keep 44 points.
        let room = size.width - (isNarrow ? 12 : 32), high = height(18 + 16 + line + 8)
        let showsLine = min(room, high) >= 340 || room <= high
        let width = max(0, (showsLine ? min(room, high) : min(size.width - (isNarrow ? 12 : 24), height(8 + 8))).rounded(.down))
        let tall = (width * 16 / 9 / pixel).rounded(.up) * pixel
        return (CGRect(x: ((size.width - width) / 2 / pixel).rounded() * pixel, y: top + header + (showsLine ? 18 : 8),
                       width: width, height: tall), showsLine)
    }
}

#if os(iOS)

/// What VoiceOver is sent to as the menu and a game change places.
enum ArcadeFocus: Hashable {
    case card(ArcadeGame)
    case name
}

/// What the stage shows: the game's picture, with one of the others over it.
enum ArcadeShowing { case picture, spinner, game, failure }

/// One game's page: its name, the 9:16 stage and its line, on its own colour.
/// The stage is the game's picture, with the live game (`live`) over it once
/// that has something to show.
///
/// `growth` runs from 0, where the picture is still on its card, to 1. The
/// live game has its last size from the start: it lays itself out by its own
/// width, so only the picture ever changes size.
struct ArcadeGameFrame<Live: View>: View {
    let game: ArcadeGame
    let showing: ArcadeShowing
    let stage: CGRect
    let showsLine: Bool
    let header: CGFloat
    /// How wide the name's row and the line are, in the middle.
    let column: CGFloat
    let growth: Double
    /// The card's picture; nil starts a little under the stage's own size.
    let card: CGRect?
    let cardCrop: CGRect
    /// Without it the stage is its plain navy.
    let hasPicture: Bool
    /// The name and the line.
    let hasWords: Bool
    let focus: AccessibilityFocusState<ArcadeFocus?>.Binding
    let retry: () -> Void
    @ViewBuilder let live: Live

    @ScaledMetric(relativeTo: .title2) private var nameSize: CGFloat = 24
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .top) {
            game.look.backgroundColor.ignoresSafeArea().opacity(min(max(growth, 0), 1))
                .accessibilityHidden(true)
            name
            ArcadeZoom(growth: growth, card: card, cardCrop: cardCrop, stage: stage, base: base) { crop in
                // Over the base and not beside it: the live game's size
                // must not become the picture's.
                base
                    .overlay { ArcadePicture(game: game, crop: crop).opacity(hasPicture ? 1 : 0) }
                    .overlay {
                        live
                            .frame(width: stage.width, height: stage.height)
                            .opacity(showing == .game ? 1 : 0)
                            .animation(showing == .game ? .easeOut(duration: 0.14) : nil, value: showing)
                            .accessibilityHidden(showing != .game)
                    }
                    .overlay {
                        if showing == .spinner { spinner }
                        if showing == .failure { failure }
                    }
            }
            if showsLine {
                Text(game.line)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, BrandSpacing.sm)
                    .frame(width: column)
                    .offset(y: stage.maxY + 16)
                    .opacity(hasWords ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Under everything on the stage, and along its round edge.
    private var base: Color { showing == .failure ? BrandColor.surface : ArcadeLook.color(ArcadeLook.stage) }
    private var ink: Color { game.look.ink(increasedContrast: contrast == .increased) }

    private var name: some View {
        Text(game.title)
            .font(.system(size: nameSize, weight: .semibold))
            .tracking(nameSize * -0.03)
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(showsLine ? "" : game.line)
            .accessibilityFocused(focus, equals: .name)
            .padding(.leading, 6)
            // Done's.
            .padding(.trailing, 104)
            .frame(width: column, height: header, alignment: .leading)
            .offset(y: ArcadeFrameLayout.top)
            .opacity(hasWords ? 1 : 0)
    }

    private var spinner: some View {
        ProgressView()
            .tint(.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.55), in: Circle())
    }

    private var failure: some View {
        VStack(spacing: BrandSpacing.md) {
            Text("The Arcade didn’t load.")
                .font(BrandFont.subheading)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
            BrandButton("Try again", action: retry).frame(width: 200)
        }
        .padding(BrandSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BrandColor.surface)
    }
}

/// The picture on its way between a card and the stage, drawn from `growth`
/// alone.
private struct ArcadeZoom<Content: View>: View, Animatable {
    var growth: Double
    let card: CGRect?
    let cardCrop: CGRect
    let stage: CGRect
    let base: Color
    /// Given the part of the picture that shows.
    @ViewBuilder let content: (CGRect) -> Content

    nonisolated var animatableData: Double {
        get { growth }
        set { growth = newValue }
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ share: Double) -> CGFloat { a + (b - a) * share }

    private static func mix(_ a: CGRect, _ b: CGRect, _ share: Double) -> CGRect {
        CGRect(x: mix(a.minX, b.minX, share), y: mix(a.minY, b.minY, share),
               width: mix(a.width, b.width, share), height: mix(a.height, b.height, share))
    }

    var body: some View {
        // The spring carries it a little past its place, but not past the
        // whole picture.
        let share = min(max(growth, 0), 1)
        let start = card ?? stage.insetBy(dx: stage.width * 0.04, dy: stage.height * 0.04)
        let rect = Self.mix(start, stage, growth)
        let shape = RoundedRectangle(cornerRadius: Self.mix(ArcadeCard.pictureRadius, 30, share), style: .continuous)
        ZStack {
            // On a plain shape behind it: under a game it would be drawn
            // again for every frame.
            shape.fill(base)
                .shadow(color: ArcadeLook.color(0x140A3C).opacity(0.22 * share), radius: 20, y: 18)
            content(Self.mix(cardCrop, CGRect(origin: .zero, size: ArcadeGame.pictureSize), share))
                .frame(width: rect.width, height: rect.height)
                .clipShape(shape)
        }
        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
        .position(x: rect.midX, y: rect.midY)
    }
}
#endif
