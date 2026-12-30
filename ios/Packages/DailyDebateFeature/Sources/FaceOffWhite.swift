import SwiftUI
import DesignSystem

// The white look of Daily Debate (iPhone and iPad): one centred column on a
// white page, in Mars's colours. The dark face-off (`FaceOff`, the planes) is
// the Mac's, the share picture's and the night look's.

// MARK: - Colours

/// What the shared pieces draw with, in either look. The dark ones are
/// `FaceOff`'s own, so the Mac and the night look draw what they always did.
struct FaceOffColors {
    let ink: Color
    let inkBody: Color
    /// Quieter words, and smaller labels still.
    let ink2: Color
    let ink3: Color
    let marsInk2: Color
    /// The bar beside a notice, on Mars's half and elsewhere; a small icon.
    let marsWarm: Color
    let accent: Color
    let gold: Color
    let line: Color
    /// An empty track.
    let track: Color

    static func night(increasedContrast: Bool) -> FaceOffColors {
        FaceOffColors(ink: FaceOff.ink, inkBody: FaceOff.inkBody, ink2: FaceOff.ink2, ink3: FaceOff.ink3,
                      marsInk2: FaceOff.marsInk2, marsWarm: FaceOff.marsWarm, accent: FaceOff.periwinkle,
                      gold: FaceOff.gold, line: FaceOff.line(increasedContrast), track: FaceOff.tileEmpty)
    }

    /// `BrandColor`'s, which know Increase Contrast by themselves.
    static let white = FaceOffColors(
        ink: BrandColor.text, inkBody: BrandColor.text, ink2: BrandColor.textSecondary, ink3: BrandColor.label,
        marsInk2: BrandColor.textSecondary, marsWarm: BrandColor.accentText, accent: BrandColor.accentText,
        gold: BrandColor.rewardInk(.gold), line: BrandColor.border, track: BrandColor.surfaceElevated)
}

// MARK: - Sizes

/// The white page's sizes. `page` is the room without the keyboard, at most
/// 688 wide.
enum WhiteFaceOff {
    static let margin: CGFloat = 24
    static let column: CGFloat = 688
    /// Buttons and choices don't stretch across an iPad.
    static let control: CGFloat = 420

    static func page(_ page: FaceOffPage) -> FaceOffPage {
        FaceOffPage(width: min(page.width, column), height: page.height)
    }

    /// A tile on the board. Small when Mars has only his head there: the
    /// keyboard is up, or the page is small.
    static func boardTile(_ page: FaceOffPage, standsOnFloor: Bool) -> CGFloat {
        guard standsOnFloor else { return 34 }
        return page.height < 650 ? 44 : min(58, (page.width - 2 * margin - 4 * tileGap) / 5)
    }

    static let tileGap: CGFloat = 9
    static let resultTile: CGFloat = 50

    /// How tall Mars stands: as big as the words under him allow.
    static func pickMars(_ page: FaceOffPage) -> CGFloat { min(max(page.height - 520, 96), 230) }
    static func resultMars(_ page: FaceOffPage) -> CGFloat { min(max(page.height - 540, 104), 220) }
    static func noteMars(_ page: FaceOffPage) -> CGFloat { page.height < 650 ? 96 : 150 }
    static func roundMars(_ page: FaceOffPage) -> CGFloat { page.width >= 600 ? 150 : 112 }

    /// The widest a line of the student's is.
    static func bubble(_ page: FaceOffPage) -> CGFloat { min(300, page.width * 0.78) }
}

/// The score's first look, in seconds: once, and a tap ends it.
struct DebateReveal: Equatable {
    /// The first tile turns over, and each next one after it.
    let tiles: Double
    let tileStep: Double
    /// The number counts up.
    let count: Double
    let countLength: Double
    let cheers: Double
    let didWell: Double
    let tryTomorrow: Double
    let end: Double

    func tile(_ index: Int) -> Double { tiles + tileStep * Double(index) }

    static let classic = DebateReveal(tiles: 0.15, tileStep: 0.18, count: 1.15, countLength: 0.8, cheers: 1.95,
                                      didWell: 2.05, tryTomorrow: 2.15, end: 2.65)
    static let white = DebateReveal(tiles: 0.7, tileStep: 0.08, count: 0.5, countLength: 0.9, cheers: 1.4,
                                    didWell: 1.15, tryTomorrow: 1.25, end: 2.1)
}

/// A tile turning over on white: its number goes, it comes, then it swells
/// once. A pure function of the time since it began.
struct TileTurn: Equatable {
    static let flip = 0.3
    static let pop = 0.23
    static let length = flip + pop

    /// Degrees: 0 to 90 with the number still up, then -90 to 0 with the tile.
    let angle: Double
    let showsTile: Bool
    let scale: Double

    init(at time: Double) {
        let turned = min(max(time / Self.flip, 0), 1)
        let eased = turned * turned * (3 - 2 * turned)
        showsTile = eased >= 0.5
        angle = 180 * (showsTile ? eased - 1 : eased)
        let swell = min(max((time - Self.flip) / Self.pop, 0), 1)
        scale = 1 + 0.14 * sin(swell * .pi)
    }
}

/// Twenty small stars from behind the score, once. They mark the end of a
/// debate, so they are the same for every score.
struct ScoreStars {
    static let count = 20
    static let start = 0.55
    static let end = 1.65

    struct Star: Equatable {
        /// From the middle of the number.
        let x: Double
        let y: Double
        let size: Double
        let angle: Double
        let opacity: Double
        let isGold: Bool
    }

    /// Star `index`, `time` seconds after the score came up. Nil before and
    /// after its flight.
    static func star(_ index: Int, at time: Double) -> Star? {
        // Spread by the golden angle, so that no two fly together.
        let turn = Double(index) * 2.399963
        let delay = Double(index % 5) * 0.03
        let t = (time - start - delay) / (end - start - 0.12)
        guard t > 0, t < 1 else { return nil }
        let reach = 96 + 62 * Double((index * 7) % count) / Double(count)
        let out = 1 - pow(1 - t, 3)
        return Star(x: cos(turn) * reach * out * 1.15, y: sin(turn) * reach * out * 0.62 + 46 * t * t,
                    size: (index % 3 == 0 ? 7 : 5) * min(1, t * 8), angle: turn + t * 2.4,
                    opacity: min(1, (1 - t) * 2.6), isGold: index % 2 == 0)
    }
}

// MARK: - Pieces

extension View {
    /// `white` on white, `classic` at night and on the Mac.
    @ViewBuilder
    func byLook<White: View, Classic: View>(_ isWhite: Bool, white: (Self) -> White, classic: (Self) -> Classic) -> some View {
        #if os(iOS)
        if isWhite { white(self) } else { classic(self) }
        #else
        classic(self)
        #endif
    }

    /// Daily Debate in the look of the app: on white nothing, and at night
    /// the face-off's own dark: its colours, its status bar, its bar and its
    /// keyboard. A sheet takes its look from the window, so each one asks
    /// again. (The Mac's window is dark already.)
    @ViewBuilder
    func faceOffLook() -> some View {
        #if os(iOS)
        modifier(FaceOffLook())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct FaceOffLook: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content
        } else {
            content.brandLook(.night).preferredColorScheme(.dark)
        }
    }
}

extension View {
    /// The page's one column: centred on an iPad, where the page itself still
    /// scrolls from its edges.
    func whiteColumn() -> some View {
        frame(maxWidth: WhiteFaceOff.column).frame(maxWidth: .infinity)
    }

    /// Room for a control: a phone's width, or 420.
    func whiteControl() -> some View {
        frame(maxWidth: WhiteFaceOff.control).frame(maxWidth: .infinity)
    }

    /// A small heading over a title, in sentence case.
    func whiteEyebrow() -> some View {
        font(BrandFont.caption.weight(.semibold)).foregroundStyle(BrandColor.accentText)
    }

    func whiteSmall(_ weight: Font.Weight = .regular) -> some View {
        font(.subheadline.weight(weight))
    }
}

/// Mars standing on the page with his shadow under him.
struct WhiteMars: View {
    let beat: DebateBeat?
    /// How tall he is.
    let visible: CGFloat
    var isOver = false

    static let shade = Color(red: 58 / 255, green: 51 / 255, blue: 87 / 255)

    var body: some View {
        CastView(.mars, beat.map(CastCue.debate) ?? .ready, visible: visible, isOver: isOver)
            // At a new size he starts over: the page is measured only after
            // the first frame, and he would be seen growing into it.
            .id(visible)
            .background(alignment: .bottom) { floor }
            .padding(.bottom, visible * 0.05)
    }

    /// As under Merc (`MercGlow`): soft, and wider than he is.
    private var floor: some View {
        let width = visible * 0.6
        return RadialGradient(stops: [
            .init(color: Self.shade.opacity(0.26), location: 0),
            .init(color: Self.shade.opacity(0.17), location: 0.5),
            .init(color: Self.shade.opacity(0), location: 1),
        ], center: .center, startRadius: 0, endRadius: width / 2)
            .frame(width: width, height: width)
            .scaleEffect(y: 0.15)
            .frame(width: width, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// `FaceOffButtonStyle` on white: `BrandButton`'s pill, or on the under-13
/// stop (`.brandButtonShape(.classic)`) the capsule it had, in white's
/// colours.
struct WhiteFaceOffButton: View {
    let isPrimary: Bool
    let fills: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandButtonShape) private var buttonShape

    var body: some View {
        let isClassic = buttonShape == .classic
        // Half the usual height: at the largest sizes a capsule's ends would
        // cut into a title of three lines.
        let shape = RoundedRectangle(cornerRadius: isClassic ? 24 : BrandSize.mainButton / 2, style: .circular)
        configuration.label
            .font(.body.weight(isClassic ? .semibold : .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .padding(.horizontal, fills ? BrandSpacing.md : 28)
            .padding(.vertical, isClassic ? 10 : BrandSpacing.sm)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: isClassic ? 48 : BrandSize.mainButton)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(edge, lineWidth: isClassic ? 2 : 1))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: Motion.Duration.fast), value: configuration.isPressed)
    }

    private var ink: Color {
        guard isEnabled else { return BrandColor.textSecondary }
        return isPrimary ? BrandColor.onAccent : BrandColor.text
    }

    /// Off it is the quiet fill with grey words, not a faded button.
    private var fill: Color {
        guard isEnabled else { return BrandColor.surfaceElevated }
        if isPrimary { return configuration.isPressed ? BrandColor.accentDark : BrandColor.accent }
        return configuration.isPressed ? BrandColor.surfaceElevated : BrandColor.surface
    }

    private var edge: Color {
        guard isEnabled else { return .clear }
        return isPrimary ? BrandColor.accentButtonEdge : BrandColor.controlEdge
    }
}

/// A tile on its way over: the number's side, then the tile's.
struct TurningTile<Number: View, Tile: View>: View, Animatable {
    var time: Double
    /// Turned, whatever is still on its way (`Arrival`).
    let isOver: Bool
    let number: Number
    let tile: Tile

    nonisolated var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        let turn = TileTurn(at: isOver ? TileTurn.length : time)
        ZStack {
            if turn.showsTile { tile } else { number }
        }
        .rotation3DEffect(.degrees(turn.angle), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
        .scaleEffect(turn.scale)
    }
}

/// `ScoreStars` in one drawing, gone when they are.
struct ScoreStarsView: View {
    let began: Date

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSince(began)
            Canvas { context, size in
                for index in 0..<ScoreStars.count {
                    guard let star = ScoreStars.star(index, at: time) else { continue }
                    var star2 = context
                    star2.translateBy(x: size.width / 2 + star.x, y: size.height / 2 + star.y)
                    star2.rotate(by: .radians(star.angle))
                    star2.opacity = star.opacity
                    star2.fill(Self.shape(star.size), with: .color(star.isGold ? BrandColor.rewardInk(.gold) : BrandColor.accent))
                }
            }
        }
        .frame(width: 380, height: 280)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Four points, like the spark beside Merc.
    private static func shape(_ size: Double) -> Path {
        Path { path in
            for point in 0..<8 {
                let radius = point.isMultiple(of: 2) ? size : size * 0.38
                let angle = Double(point) * .pi / 4
                let at = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
                if point == 0 { path.move(to: at) } else { path.addLine(to: at) }
            }
            path.closeSubpath()
        }
    }
}
#endif
