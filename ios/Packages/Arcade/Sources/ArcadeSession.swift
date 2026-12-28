import Foundation
import Observation

/// What the page reports when a run ends.
public struct ArcadeScore: Equatable, Sendable {
    /// The Arcade's own XP, for this visit only. Never the account's.
    public let points: Int
    public let max: Int
    /// Catch Merc only: "sprint" or "practice", and first tries out of three.
    public let mode: String?
    public let firstTry: Int?
}

/// One finished run, checked against its game's rules. `id` is never reused,
/// so a host can record it once.
public struct ArcadeResult: Equatable, Identifiable, Sendable {
    public let id: String
    public let game: ArcadeGame
    public let score: ArcadeScore
}

/// A message from the page. Anything that isn't exactly one of these is
/// dropped.
enum ArcadeEvent: Equatable {
    /// A game, or the menu (nil).
    case opened(ArcadeGame?)
    case paused, resumed
    case sound(muted: Bool, music: Bool)
    case completed(ArcadeResult)

    init?(body: Any) {
        guard let body = body as? [String: Any], let type = body["type"] as? String else { return nil }
        let slug = body["game"] as? String
        switch type {
        case "open" where slug == "arcade":
            self = .opened(nil)
        case "open":
            guard let game = slug.flatMap(ArcadeGame.init) else { return nil }
            self = .opened(game)
        case "pause": self = .paused
        case "resume": self = .resumed
        case "sound":
            guard let muted = body["muted"] as? Bool, let music = body["music"] as? Bool else { return nil }
            self = .sound(muted: muted, music: music)
        case "complete":
            guard let game = slug.flatMap(ArcadeGame.init), let run = body["run"] as? String, !run.isEmpty,
                  let points = body["score"] as? Int, let max = body["max"] as? Int, max > 0 else { return nil }
            self = .completed(ArcadeResult(id: run, game: game, score: ArcadeScore(
                points: points, max: max, mode: body["mode"] as? String, firstTry: body["firstTry"] as? Int)))
        default: return nil
        }
    }
}

/// One visit to the Arcade: whether the page is up, the student's sound
/// choices and place in the curriculum, and which runs have already given a
/// result.
@MainActor
@Observable
final class ArcadeSession {
    enum Load: Equatable { case loading, ready, failed }

    /// Where the visit starts; nil is the menu.
    let start: ArcadeGame?
    /// What the question games ask about, for the whole visit; nil leaves
    /// them their own questions.
    let sections: ArcadeSections?
    private(set) var load = Load.loading
    private(set) var isMuted: Bool
    private(set) var playsMusic: Bool
    @ObservationIgnored private var game: ArcadeGame?
    @ObservationIgnored private var recorded: Set<String> = []

    init(start: ArcadeGame?, sections: ArcadeSections? = nil, isMuted: Bool, playsMusic: Bool) {
        self.start = start
        self.sections = sections
        self.isMuted = isMuted
        self.playsMusic = playsMusic
    }

    /// Runs before the page: its messages reach the app, and it is told the
    /// sound choices and the student's section.
    var startScript: String {
        """
        window.addEventListener('mercurius-arcade',e=>window.webkit.messageHandlers.arcade.postMessage(e.detail));
        window.arcadeStart={muted:\(isMuted),music:\(playsMusic)};
        \(sectionsScript)
        """
    }

    private var sectionsScript: String {
        guard let sections, let json = try? JSONEncoder().encode(sections) else { return "" }
        return "window.arcadeStart.sections=\(String(decoding: json, as: UTF8.self));"
    }

    /// The result, the one time a run finishes with a score its rules allow.
    func receive(_ event: ArcadeEvent) -> ArcadeResult? {
        switch event {
        case .opened(let game):
            load = .ready
            self.game = game
        case .paused, .resumed:
            break
        case .sound(let muted, let music):
            isMuted = muted
            playsMusic = music
        case .completed(let result):
            guard result.game == game, result.game.accepts(result.score), recorded.insert(result.id).inserted else { return nil }
            return result
        }
        return nil
    }

    /// The page is loading again from the start.
    func restart() {
        load = .loading
        game = nil
    }

    func fail() { load = .failed }

    /// The file arrived, but its script never opened anything.
    func giveUpIfStillLoading() {
        if load == .loading { fail() }
    }
}
