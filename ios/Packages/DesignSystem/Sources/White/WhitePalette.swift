import SwiftUI

/// The white look's raw colour values (iPhone and iPad), each with its value
/// under Increase Contrast. `docs/white-ui/PLAN.md` §2.3 is the source, and
/// `WhiteContrastTests` holds every pair of text and surface to 4.5:1 (7:1
/// under Increase Contrast).
///
/// No `#if os(iOS)`: the package tests run on the Mac and read these. No Mac
/// view draws them. Views use `BrandColor`, never this.
///
/// A few Increase Contrast values are darker than the kit's: on the kit's own
/// quiet fill (#E4E4EA) its Mars, Luna, Mina, correct and error colours stay
/// under 7:1.
enum WhitePalette {
    typealias Shade = NightPalette.Shade

    /// A colour, and what it becomes under Increase Contrast.
    struct Pair: Equatable, Sendable {
        let normal: Shade
        let increased: Shade

        init(_ normal: Shade, _ increased: Shade) {
            self.normal = normal
            self.increased = increased
        }

        init(_ normal: UInt32, _ increased: UInt32) { self.init(Shade(normal), Shade(increased)) }

        /// The same in both.
        init(_ hex: UInt32) { self.init(hex, hex) }

        func shade(increasedContrast: Bool) -> Shade { increasedContrast ? increased : normal }
    }

    /// A value for each character.
    struct Hosted<Value> {
        let merc, mars, luna, mina, sol: Value

        init(merc: Value, mars: Value, luna: Value, mina: Value, sol: Value) {
            (self.merc, self.mars, self.luna, self.mina, self.sol) = (merc, mars, luna, mina, sol)
        }

        /// The same for everyone.
        init(all value: Value) { self.init(merc: value, mars: value, luna: value, mina: value, sol: value) }

        subscript(host: CastMember) -> Value {
            switch host {
            case .merc: return merc
            case .mars: return mars
            case .luna: return luna
            case .mina: return mina
            case .sol: return sol
            }
        }
    }

    // MARK: Surfaces and lines, the same for every host

    /// The page and the cards on it.
    static let page = Pair(0xFFFFFF)
    /// Tracks, chips, code blocks, empty tiles, disabled buttons.
    static let quiet = Pair(0xF1F1F4, 0xE4E4EA)
    /// Black at 12% on white, drawn opaque: a card's edge, 1.3:1. Never the
    /// only sign of something to tap.
    static let hairline = Pair(0xE0E0E0, 0x8F8F8F)
    /// The edge of a control on white: 3.23:1. On a soft or quiet fill it is
    /// under 3:1, so controls sit on white.
    static let controlEdge = Pair(0x8F8F8F, 0x555555)

    // MARK: Text, the same for every host

    static let ink = Pair(0x000000)
    static let ink2 = Pair(0x555555, 0x333333)
    static let label = Pair(0x666666, 0x333333)
    static let placeholder = Pair(0x6B6B6B, 0x444444)

    // MARK: Right, wrong, rewards

    static let success = Pair(0x127A43, 0x0A552D)
    static let successSoft = Pair(0xDDF5E6)
    static let errorText = Pair(0xB91C1C, 0x911A1A)
    static let error = Pair(0xDC2626, 0xB91C1C)
    static let errorSoft = Pair(0xFDECEC)
    static let reward = Pair(0x8A5200, 0x633A00)

    // MARK: The learning path, Merc's in every host

    /// A finished stop, and the path walked so far. White on it is 2.18:1, so
    /// its check is the pressed violet.
    static let pathDone = Pair(0xB9A3F7)
    /// The disc's lip: 3:1 on the page, which the fill isn't.
    static let pathDoneLip = Pair(0x9B80EA, 0x6D3BE8)

    // MARK: The host's

    static let accentText = Hosted(merc: Pair(0x6D3BE8, 0x4F22BD), mars: Pair(0xCF1F43, 0x94102B),
                                   luna: Pair(0x4F63CC, 0x324294), mina: Pair(0x067A74, 0x04534D),
                                   sol: Pair(0x8A5200, 0x633A00))
    /// The main button. Sol's is his yellow, which is 1.55:1 on white: a fill
    /// only, always with `buttonEdge` round it.
    static let accent = Hosted(merc: accentText.merc, mars: accentText.mars, luna: accentText.luna,
                               mina: accentText.mina, sol: Pair(0xFFC83D))
    static let accentPressed = Hosted(merc: Pair(0x4F22BD, 0x3B1894), mars: Pair(0xA3122F, 0x7D0C23),
                                      luna: Pair(0x36479F, 0x28367C), mina: Pair(0x04554F, 0x033F3B),
                                      sol: Pair(0xF0B52A))
    static let onAccent = Hosted(merc: Pair(0xFFFFFF), mars: Pair(0xFFFFFF), luna: Pair(0xFFFFFF),
                                 mina: Pair(0xFFFFFF), sol: Pair(0x2E1C00))
    static let accentSoft = Hosted(merc: Pair(0xF1ECFE), mars: Pair(0xFDECEE), luna: Pair(0xEDF1FF),
                                   mina: Pair(0xE3F6F3), sol: Pair(0xFFF3D1))
    static let buttonEdge = Hosted(merc: clear, mars: clear, luna: clear, mina: clear, sol: accentText.sol)

    private static let clear = Pair(Shade(0xFFFFFF, alpha: 0), Shade(0xFFFFFF, alpha: 0))

    // MARK: Floods

    /// A flood's colours, from the host's middle outwards.
    struct Flood: Equatable, Sendable {
        let center: UInt32
        let middle: UInt32
        let edge: UInt32
        let text: UInt32
        /// How far out, as a share of the radius, `text` reaches 4.5:1 and
        /// (large titles only) 3:1. `WhiteContrastTests` checks both.
        let textStart: Double
        let titleStart: Double
    }

    /// Where `Flood.middle` sits.
    static let floodMiddle = 0.39

    static let flood = Hosted(
        merc: Flood(center: 0xB9A8FF, middle: 0x7A4BF3, edge: 0x43199F, text: 0xFFFFFF, textStart: 0.36, titleStart: 0.18),
        mars: Flood(center: 0xFF9A5A, middle: 0xF2364A, edge: 0xA2134C, text: 0xFFFFFF, textStart: 0.56, titleStart: 0.26),
        luna: Flood(center: 0x8FB4FF, middle: 0x5A68E6, edge: 0x1E1C6B, text: 0xFFFFFF, textStart: 0.40, titleStart: 0.20),
        mina: Flood(center: 0x4FD9BE, middle: 0x0F9484, edge: 0x05565F, text: 0xFFFFFF, textStart: 0.56, titleStart: 0.32),
        sol: Flood(center: 0xFFF6B8, middle: 0xFFD24A, edge: 0xF7A02B, text: 0x2E1C00, textStart: 0, titleStart: 0))
}

extension WhitePalette.Hosted: Sendable where Value: Sendable {}

extension NightPalette.Shade {
    /// This value itself, whatever the look, the theme or Increase Contrast.
    var fixedColor: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

// MARK: - Tokens

/// One of the iPhone's `BrandColor` tokens: the white look's value for each
/// host, and today's Night value for each theme. Platform-neutral, so the
/// tests on the Mac check exactly what the iPhone draws.
struct BrandToken: Sendable {
    let white: WhitePalette.Hosted<WhitePalette.Pair>
    let night: Themed<NightPalette.Quad>

    init(_ white: WhitePalette.Hosted<WhitePalette.Pair>, night: Themed<NightPalette.Quad>) {
        self.white = white
        self.night = night
    }

    /// A token that is the same for every host on white.
    init(_ white: WhitePalette.Pair, night: Themed<NightPalette.Quad>) {
        self.init(.init(all: white), night: night)
    }

    /// `helper` counts on white only: at night Mina and Sol wear the theme's
    /// colours, as they always have.
    func shade(look: BrandLook, theme: BrandTheme, helper: CastMember?, increasedContrast: Bool) -> NightPalette.Shade {
        switch look {
        case .white:
            return white[helper ?? theme.host].shade(increasedContrast: increasedContrast)
        case .night:
            return night[theme].shade(BrandNight.iPhoneVariant(increasedContrast: increasedContrast))
        }
    }
}

extension BrandToken {
    private typealias White = WhitePalette

    static let background = BrandToken(White.page, night: NightTheme.canvasTop)
    static let surface = BrandToken(White.page, night: NightTheme.surface)
    static let surfaceElevated = BrandToken(White.quiet, night: NightTheme.surfaceRaised)
    static let border = BrandToken(White.hairline, night: NightTheme.border)
    static let controlEdge = BrandToken(White.controlEdge, night: NightTheme.border)

    static let text = BrandToken(White.ink, night: NightTheme.ink)
    static let textSecondary = BrandToken(White.ink2, night: NightTheme.ink2)
    static let label = BrandToken(White.label, night: NightTheme.ink2)
    static let placeholder = BrandToken(White.placeholder, night: NightTheme.ink3)

    static let accent = BrandToken(White.accent, night: NightTheme.accent)
    static let accentLight = BrandToken(White.accent, night: NightTheme.accentLight)
    static let accentDark = BrandToken(White.accentPressed, night: NightTheme.accentDark)
    static let accentText = BrandToken(White.accentText, night: NightTheme.accentText)
    /// `accentText` on white, so Sol's marks aren't his pale yellow.
    static let spark = BrandToken(White.accentText, night: NightTheme.spark)
    static let accentSoft = accentWash(0.12)
    static let onAccent = BrandToken(White.onAccent, night: same(0xFFFFFF))
    static let accentButtonEdge = BrandToken(White.buttonEdge, night: same(NightPalette.Shade(0xFFFFFF, alpha: 0)))

    static let pathDone = BrandToken(White.pathDone, night: NightTheme.accent)
    static let pathDoneLip = BrandToken(White.pathDoneLip, night: NightTheme.accentDark)

    static let userBubbleTop = BrandToken(White.accentSoft, night: NightTheme.userBubbleTop)
    static let userBubbleBottom = BrandToken(White.accentSoft, night: NightTheme.userBubbleBottom)
    static let userBubbleText = BrandToken(White.ink, night: same(0xFFFFFF))

    static let success = BrandToken(White.success, night: same(BrandPalette.success))
    static let successText = BrandToken(White.success, night: same(BrandNight.successText))
    static let successSoft = successWash(0.18)
    static let error = BrandToken(White.error, night: same(BrandPalette.error))
    static let errorText = BrandToken(White.errorText, night: same(BrandNight.errorText))
    static let errorSoft = errorWash(0.15)

    static let streakInk = BrandToken(White.reward, night: same(0xFF7A1A))
    static let goldInk = BrandToken(White.reward, night: same(0xF2B53C))
    static let deepGoldInk = BrandToken(White.reward, night: same(0xC98A16))

    /// The brand gradient's three stops: flat on white.
    static let gradient = NightTheme.gradient.map { BrandToken(White.accent, night: $0) }

    // Tints: the soft fill on white, the fill at `opacity` at night.

    static func accentWash(_ opacity: Double) -> BrandToken {
        BrandToken(White.accentSoft, night: NightTheme.accent.map { faded($0, opacity) })
    }

    static func successWash(_ opacity: Double) -> BrandToken {
        BrandToken(White.successSoft, night: same(BrandPalette.success).map { faded($0, opacity) })
    }

    static func errorWash(_ opacity: Double) -> BrandToken {
        BrandToken(White.errorSoft, night: same(BrandPalette.error).map { faded($0, opacity) })
    }

    static func accentEdge(_ opacity: Double, isControl: Bool) -> BrandToken {
        BrandToken(isControl ? White.controlEdge : White.hairline, night: NightTheme.accent.map { faded($0, opacity) })
    }

    // MARK: Night's side

    private static func same(_ quad: NightPalette.Quad) -> Themed<NightPalette.Quad> {
        Themed(merc: quad, luna: quad, mars: quad)
    }

    private static func same(_ shade: NightPalette.Shade) -> Themed<NightPalette.Quad> {
        same(NightPalette.Quad(light: shade, dark: shade, lightHC: shade, darkHC: shade))
    }

    private static func same(_ hex: UInt32) -> Themed<NightPalette.Quad> { same(NightPalette.Shade(hex)) }

    private static func faded(_ quad: NightPalette.Quad, _ opacity: Double) -> NightPalette.Quad {
        func fade(_ shade: NightPalette.Shade) -> NightPalette.Shade {
            NightPalette.Shade(shade.hex, alpha: shade.alpha * opacity)
        }
        return NightPalette.Quad(light: fade(quad.light), dark: fade(quad.dark),
                                 lightHC: fade(quad.lightHC), darkHC: fade(quad.darkHC))
    }
}

// MARK: - Floods

/// The colour that fills the screen when a character arrives: a radial
/// gradient from their middle, or one flat colour under Increase Contrast.
/// Fixed colours, the same in every look and theme.
///
///     let flood = BrandFlood(.mars, increasedContrast: contrast == .increased)
///     Circle().fill(flood.style(center: .center, radius: radius))
///     Text("Debate").foregroundStyle(flood.text)   // past flood.titleStart
public struct BrandFlood: Sendable {
    public let host: CastMember
    public let increasedContrast: Bool

    public init(_ host: CastMember, increasedContrast: Bool) {
        self.host = host
        self.increasedContrast = increasedContrast
    }

    private var colors: WhitePalette.Flood { WhitePalette.flood[host] }

    /// For a `Canvas`: `.radialGradient(flood.gradient, center:…)`.
    public var gradient: Gradient {
        let stops: [(UInt32, Double)] = increasedContrast
            ? [(colors.edge, 0), (colors.edge, 1)]
            : [(colors.center, 0), (colors.middle, WhitePalette.floodMiddle), (colors.edge, 1)]
        return Gradient(stops: stops.map { .init(color: NightPalette.Shade($0.0).fixedColor, location: $0.1) })
    }

    /// For a shape.
    public func style(center: UnitPoint, radius: CGFloat) -> RadialGradient {
        RadialGradient(gradient: gradient, center: center, startRadius: 0, endRadius: radius)
    }

    /// Words on the flood: white, or dark brown on Sol's gold.
    public var text: Color { NightPalette.Shade(colors.text).fixedColor }

    /// The flood's outer colour, flat: what is behind anything past the edge.
    public var edge: Color { NightPalette.Shade(colors.edge).fixedColor }

    /// How far from the middle, as a share of the radius, `text` may start:
    /// 4.5:1 from there outwards. Nearer than this it is too pale to read.
    public var textStart: CGFloat { increasedContrast ? 0 : CGFloat(colors.textStart) }

    /// The same for a large title (the 56 point one), at 3:1.
    public var titleStart: CGFloat { increasedContrast ? 0 : CGFloat(colors.titleStart) }
}
