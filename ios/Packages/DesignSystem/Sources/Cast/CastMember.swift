import SwiftUI

/// The five characters. Merc is the face of Mercurius; the others step in for
/// one kind of task each.
public enum CastMember: String, CaseIterable, Sendable {
    case merc, mina, mars, sol, luna

    /// Shown beside each of them, and read by VoiceOver: the name alone.
    public var name: String {
        switch self {
        case .merc: return "Merc"
        case .mina: return "Mina"
        case .mars: return "Mars"
        case .sol: return "Sol"
        case .luna: return "Luna"
        }
    }

    /// Their colour on a dark page. Too pale for white: a name is
    /// `nameColor`.
    public var tint: Color { Color(hex: UInt(tintHex)) }

    private var tintHex: UInt32 {
        switch self {
        case .merc: return 0xB49BFF
        case .mina: return 0x59E3C5
        case .mars: return 0xFF9074
        case .sol: return 0xFFE080
        case .luna: return 0x9ED4FF
        }
    }

    /// Their name, or a mark of theirs, as text on the page or on their own
    /// soft fill, whoever hosts the screen. `tint` at night and on the Mac.
    public var nameColor: Color {
        #if os(iOS)
        Self.nameColors[self]
        #else
        tint
        #endif
    }

    /// The disc behind their face: their soft fill on white, `tint` at 18% at
    /// night and on the Mac.
    var discColor: Color {
        #if os(iOS)
        Self.discColors[self]
        #else
        tint.opacity(0.18)
        #endif
    }

    // Platform-neutral, so the tests on the Mac check what the iPhone draws.

    var nameToken: BrandToken { token(WhitePalette.accentText[self], night: 1) }
    var discToken: BrandToken { token(WhitePalette.accentSoft[self], night: 0.18) }

    private func token(_ white: WhitePalette.Pair, night opacity: Double) -> BrandToken {
        let shade = NightPalette.Shade(tintHex, alpha: opacity)
        let night = NightPalette.Quad(light: shade, dark: shade, lightHC: shade, darkHC: shade)
        return BrandToken(white, night: Themed(merc: night, luna: night, mars: night))
    }

    #if os(iOS)
    // Made once: two dynamic colours are never equal, so a new one in every
    // body would redraw its view for nothing.
    private static let nameColors = colors(\.nameToken)
    private static let discColors = colors(\.discToken)

    private static func colors(_ token: (CastMember) -> BrandToken) -> WhitePalette.Hosted<Color> {
        .init(merc: BrandColor.token(token(.merc)), mars: BrandColor.token(token(.mars)),
              luna: BrandColor.token(token(.luna)), mina: BrandColor.token(token(.mina)),
              sol: BrandColor.token(token(.sol)))
    }
    #endif
}

/// The kind of task on the screen, as the feature that shows it already knows
/// it: a chat's mode, a lesson step, a game. Never read out of a message.
public enum CastTask: Sendable {
    case general
    /// The student's job is to check a claim or its source.
    case evidence
    /// The other side of an argument.
    case debate
    /// An open question, talked through: a Discussion chat, never a lesson.
    case discussion
}

public extension CastMember {
    /// The one who performs. A hint the student asked for goes to Sol while it
    /// is the newest thing on the screen, and then back to whose task it is. A
    /// quiet screen (help lines, a closed chat) is always Merc's.
    static func performing(_ task: CastTask, showsHint: Bool = false, isQuiet: Bool = false) -> CastMember {
        if isQuiet { return .merc }
        if showsHint { return .sol }
        switch task {
        case .general: return .merc
        case .evidence: return .mina
        case .debate: return .mars
        case .discussion: return .luna
        }
    }
}

/// What a helper is doing. Each is held until the next real event.
public enum CastCue: Sendable, Hashable {
    /// Listening.
    case ready
    /// Their own gesture, once: Mina checks the source, Mars puts his point,
    /// Sol shows the hint, Luna says hello.
    case act
    /// Waiting for an answer that is really on its way.
    case working
    /// Their words are arriving.
    case speaking
    /// After a miss.
    case kind
    /// The app has said that the answer is right.
    case pleased
    /// Mars in Daily Debate. For anyone else it is `ready`.
    case debate(DebateBeat)
}

/// What Mars does in Daily Debate, as on the website (its `cast.js`). Every
/// one ends in a pose he can hold.
public enum DebateBeat: String, CaseIterable, Sendable {
    /// Over to the side the student didn't pick, in two hops; then his point.
    case cross
    /// His opening.
    case speaking
    /// The student is writing.
    case listening
    /// Turning an argument over, for as long as it takes.
    case working
    /// A tile landed: "you got me", "not so fast", "your turn". Never a frown.
    case green, yellow, gray
    /// The result, the same for every score.
    case finish
    /// Beside help lines: a quiet face, and nothing moves.
    case calm
}
