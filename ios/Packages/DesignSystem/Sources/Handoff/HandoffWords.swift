import Foundation

/// Everything that is said or read in one handoff. The kit's SPEC.md, section
/// 6, is the source of the lines; a mode's name is the app's own.
///
/// Not in `ModeDescription`: the website is built from that file.
public struct HandoffWords: Equatable, Sendable {
    /// What the one who leaves says. Nil: nobody leaves.
    public var said: String?
    /// The large word, the name of the mode or of what the helper does.
    public var title: String
    /// What the one who arrives says.
    public var line: String
    /// The way on. Nil: the scene goes on by itself.
    public var button: String?

    public init(said: String?, title: String, line: String, button: String?) {
        self.said = said
        self.title = title
        self.line = line
        self.button = button
    }

    public static let skip = "Skip"

    static let aboutMars = "You want someone to argue with? That's Mars."
    static let aboutMarsFromLuna = "Want someone to push back? That's Mars."
    static let aboutLuna = "Want to talk it through? Luna is good at that."
    static let aboutLunaFromMars = "Done arguing? Luna will talk it through with you."
    static let aboutMerc = "Want to work something out? Merc is good at that."
    static let aboutMina = "Let's ask Mina. She asks who says so."

    static let merc = "Get the answer. Understand the why."
    static let mercGuiding = "One question at a time. You find the answer."

    static func mars(from host: CastMember) -> HandoffWords {
        .init(said: host == .luna ? aboutMarsFromLuna : aboutMars, title: "Debate",
              line: "Pick a side. I'll take the other.", button: "Start debating")
    }

    static func luna(from host: CastMember) -> HandoffWords {
        .init(said: host == .mars ? aboutLunaFromMars : aboutLuna, title: "Discussion",
              line: "Let's think out loud. No lecture.", button: "Start talking")
    }

    static func merc(mode: String, isGuided: Bool) -> HandoffWords {
        .init(said: aboutMerc, title: mode, line: isGuided ? mercGuiding : merc, button: "Start")
    }

    static let mina = HandoffWords(said: aboutMina, title: "Evidence", line: "Who says so? How do they know?", button: nil)
    static let sol = HandoffWords(said: nil, title: "Hint", line: "One nudge. You do the rest.", button: nil)

    /// What VoiceOver says instead of the scene: "Debate, with Mars", and the
    /// first time the line too.
    func spoken(with host: CastMember, isFirst: Bool) -> String {
        let name = "\(title), with \(host.name)"
        return isFirst ? "\(name). \(line)" : name
    }
}
