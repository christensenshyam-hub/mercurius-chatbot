import CoreGraphics
import Foundation

/// How much of a handoff is played.
public enum HandoffKind: String, CaseIterable, Sendable {
    /// The whole scene, over the whole screen, once for each who arrives.
    case full
    /// Under a second, over the messages only, every time after that. Touches
    /// go through it.
    case short
    /// Reduce Motion, and text too large for the scene: its last page, faded
    /// in and out, with nothing moving.
    case still
}

/// Who hands over to whom, how much of it, and in which words.
public struct HandoffScript: Equatable, Sendable {
    public let from: CastMember
    public let to: CastMember
    public let kind: HandoffKind
    public let words: HandoffWords

    public static func toMars(from host: CastMember = .merc, _ kind: HandoffKind) -> Self {
        .init(from: host, to: .mars, kind: kind, words: .mars(from: host))
    }

    public static func toLuna(from host: CastMember = .merc, _ kind: HandoffKind) -> Self {
        .init(from: host, to: .luna, kind: kind, words: .luna(from: host))
    }

    /// `mode`: its name as the app shows it. `isGuided`: "Guide me first".
    public static func toMerc(from host: CastMember, mode: String, isGuided: Bool, _ kind: HandoffKind) -> Self {
        .init(from: host, to: .merc, kind: kind, words: .merc(mode: mode, isGuided: isGuided))
    }

    /// In a lesson.
    public static func toMina(from host: CastMember = .merc, _ kind: HandoffKind) -> Self {
        .init(from: host, to: .mina, kind: kind, words: .mina)
    }

    /// In a lesson, over a hint that is already on the page. Whoever hosts
    /// the step stays where they are.
    public static func toSol(beside host: CastMember = .merc, _ kind: HandoffKind) -> Self {
        .init(from: host, to: .sol, kind: kind, words: .sol)
    }

    /// The one sentence VoiceOver says instead of the scene.
    public func announcement(isFirst: Bool) -> String { words.spoken(with: to, isFirst: isFirst) }

    /// It stands on its last page until the student presses the button.
    var waits: Bool { words.button != nil && kind != .short }

    var scene: any HandoffScene.Type {
        switch to {
        case .merc: return ToMerc.self
        case .mars: return ToMars.self
        case .luna: return ToLuna.self
        case .mina: return ToMina.self
        case .sol: return ToSol.self
        }
    }

    var timing: HandoffTiming {
        switch kind {
        case .full: return scene.timing
        case .short: return HandoffTiming(hold: scene.shortLength, exit: 0)
        case .still:
            // In a lesson there is no button to wait for: it stays until it
            // has been read.
            return HandoffTiming(hold: words.button == nil ? HandoffStill.read : HandoffStill.fade, exit: HandoffStill.fade, button: 0)
        }
    }
}

/// Where the two of them stand on the page, outside the scene: the figure's
/// own box, soles on its lower edge, as tall as they are. Global coordinates,
/// like `FirstLightView`'s header.
///
/// The scene begins and ends on these exactly, so the page must not draw that
/// figure while it plays. Without one, whoever leaves comes up from below the
/// screen, and whoever arrives fades with the page.
public struct HandoffSeats: Equatable, Sendable {
    public var from: CGRect?
    public var to: CGRect?
    /// About where `to` will be, while the new page isn't there yet: a short
    /// scene's colour comes from here.
    public var expected: CGRect?

    public init(from: CGRect? = nil, to: CGRect? = nil, expected: CGRect? = nil) {
        self.from = from
        self.to = to
        self.expected = expected
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> HandoffSeats {
        HandoffSeats(from: from?.offsetBy(dx: dx, dy: dy), to: to?.offsetBy(dx: dx, dy: dy), expected: expected?.offsetBy(dx: dx, dy: dy))
    }
}

/// A scene's own beats, in seconds from the tap.
struct HandoffTiming: Equatable, Sendable {
    /// Everything is there. The scene stands here while the button waits, and
    /// goes on by itself where there is none.
    var hold: Double
    /// From the button to the last frame.
    var exit: Double
    /// The button can be pressed from here on.
    var button = Double.infinity
}

/// A moment of a scene: the time since the tap, and since the button was
/// pressed.
struct HandoffMoment: Equatable, Sendable {
    var time: Double
    var left: Double?
    /// When the new page was there under the scene. Nil: it isn't yet, and a
    /// short scene holds its colour over the old one.
    var ready: Double?

    init(_ time: Double, left: Double? = nil, ready: Double? = 0) {
        self.time = time
        self.left = left
        self.ready = ready
    }
}
