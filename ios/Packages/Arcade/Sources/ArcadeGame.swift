import Foundation

/// The Arcade's eight games (docs/arcade.md). The raw value is the page's own
/// name for the game.
public enum ArcadeGame: String, CaseIterable, Identifiable, Sendable {
    case catchMerc = "catch-merc"
    case promptBuilder = "prompt-builder"
    case biasBuster = "bias-buster"
    case tokenRush = "token-rush"
    case privacyPatrol = "privacy-patrol"
    case factDetective = "fact-detective"
    case ethicsAdventure = "ethics-adventure"
    case battleMerc = "battle-merc"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .catchMerc: "Catch Merc"
        case .promptBuilder: "Prompt Builder"
        case .biasBuster: "Bias Buster"
        case .tokenRush: "Token Rush"
        case .privacyPatrol: "Privacy Patrol"
        case .factDetective: "Fact Detective"
        case .ethicsAdventure: "Ethics Adventure"
        case .battleMerc: "Battle Merc"
        }
    }

    /// The lesson that offers it, as optional practice: the one whose
    /// objective the game practises.
    public var lessonID: String {
        switch self {
        case .tokenRush: "u1_l1" // next-token prediction
        case .catchMerc: "u1_l3" // confident but unsupported claims
        case .battleMerc: "u1_l4" // a mixed review
        case .biasBuster: "u2_l1" // where bias enters
        case .promptBuilder: "u4_l1" // task, topic and rule
        case .ethicsAdventure: "u6_l3" // a cloned voice, and consent
        case .factDetective: "u7_l2" // checking a claim at its source
        case .privacyPatrol: "u7_l4" // what to keep private
        }
    }

    /// What the student does in it: under the game on white, and in the lesson
    /// button's second line.
    var line: String {
        switch self {
        case .catchMerc: "Spot the detail Merc made up."
        case .promptBuilder: "Build a clear request."
        case .biasBuster: "Dodge bias and catch fair claims."
        case .tokenRush: "Predict the next word."
        case .privacyPatrol: "Decide what to lock and what to post."
        case .factDetective: "Find the source that settles a claim."
        case .ethicsAdventure: "Decide how a voice clone gets used."
        case .battleMerc: "First to three wins the quiz."
        }
    }

    /// The lesson button's second line.
    public var practiceLine: String { "Optional practice. " + line }

    public static func forLesson(_ lessonID: String) -> ArcadeGame? {
        allCases.first { $0.lessonID == lessonID }
    }

    /// Whether a finished run's numbers are ones this game's rules can give.
    /// The page is only ever believed as far as this.
    func accepts(_ score: ArcadeScore) -> Bool {
        guard (0...score.max).contains(score.points) else { return false }
        switch self {
        case .catchMerc:
            guard let firstTry = score.firstTry, (0...3).contains(firstTry) else { return false }
            switch score.mode {
            case "sprint": return score.max == 45 && score.points == 30 + 5 * firstTry
            case "practice": return score.max == 30 && score.points == 30
            default: return false
            }
        case .promptBuilder, .biasBuster, .tokenRush, .privacyPatrol: return score.max == 40
        case .factDetective, .ethicsAdventure, .battleMerc: return score.max == 30
        }
    }
}

/// The page all eight games live in: one file, and all the web view may read.
enum ArcadePage {
    static var url: URL? { Bundle.module.url(forResource: "Mercurius-Arcade", withExtension: "html", subdirectory: "Page") }

    /// The page opened at a game, or at the menu.
    static func url(at game: ArcadeGame?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.fragment = game?.rawValue
        return parts.url
    }

    /// Only the page itself, at any game.
    static func isPage(_ candidate: URL?) -> Bool {
        guard let candidate, candidate.isFileURL, let url else { return false }
        return candidate.path == url.path
    }
}
