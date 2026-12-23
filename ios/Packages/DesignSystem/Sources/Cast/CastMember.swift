import SwiftUI

/// The four characters. Merc is the face of Mercurius; the other three step
/// in for one kind of task each.
public enum CastMember: String, CaseIterable, Sendable {
    case merc, mina, mars, sol

    public var name: String {
        switch self {
        case .merc: return "Merc"
        case .mina: return "Mina"
        case .mars: return "Mars"
        case .sol: return "Sol"
        }
    }

    /// Beside a helper's name, so nobody has to learn the drawings.
    /// "Mina · Sources".
    public var label: String {
        switch self {
        case .merc: return name
        case .mina: return "\(name) · Sources"
        case .mars: return "\(name) · Debate"
        case .sol: return "\(name) · Hint"
        }
    }

    public var tint: Color {
        switch self {
        case .merc: return Color(hex: 0xB49BFF)
        case .mina: return Color(hex: 0x59E3C5)
        case .mars: return Color(hex: 0xFF9074)
        case .sol: return Color(hex: 0xFFE080)
        }
    }
}

/// The kind of task on the screen, as the feature that shows it already knows
/// it: a chat's mode, a lesson step, a game. Never read out of a message.
public enum CastTask: Sendable {
    case general
    /// The student's job is to check a claim or its source.
    case evidence
    /// The other side of an argument.
    case debate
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
        }
    }
}

/// What a helper is doing. Each is held until the next real event.
public enum CastCue: Sendable {
    /// Listening.
    case ready
    /// Their own gesture, once: Mina checks the source, Mars puts his point,
    /// Sol shows the hint.
    case act
    /// Waiting for an answer that is really on its way.
    case working
    /// Their words are arriving.
    case speaking
    /// After a miss.
    case kind
    /// The app has said that the answer is right.
    case pleased
}
