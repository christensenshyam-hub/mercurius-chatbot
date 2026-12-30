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
    /// Whose menu the visit has: the page's own (the night look), or the app's.
    enum Menu { case page, native }
    /// What the student is at, when the menu is the app's.
    enum Place: Equatable { case menu, game(ArcadeGame) }

    /// Where the visit starts; nil is the menu.
    let start: ArcadeGame?
    let menu: Menu
    /// What the question games ask about, for the whole visit; nil leaves
    /// them their own questions.
    let sections: ArcadeSections?
    private(set) var load = Load.loading
    private(set) var isMuted: Bool
    private(set) var playsMusic: Bool
    private(set) var place: Place
    /// This visit's best XP per game, for the app's menu. No key: not finished.
    private(set) var best: [ArcadeGame: Int] = [:]
    /// The page has to be loaded before it can open anything.
    private(set) var needsLoad = true
    /// What the page says is open.
    private var game: ArcadeGame?
    /// The game the page was last told to open, by its address or by a call.
    @ObservationIgnored private var told: ArcadeGame?
    /// The game's picture is in its place, so its clock may start.
    @ObservationIgnored private var isClear = false
    @ObservationIgnored private var recorded: Set<String> = []

    init(start: ArcadeGame?, sections: ArcadeSections? = nil, menu: Menu = .page, isMuted: Bool, playsMusic: Bool) {
        self.start = start
        self.sections = sections
        self.menu = menu
        place = start.map(Place.game) ?? .menu
        self.isMuted = isMuted
        self.playsMusic = playsMusic
    }

    /// Runs before the page: its messages reach the app, and it is told the
    /// sound choices and the student's section.
    var startScript: String { menu == .native ? Self.hidesPageMenu + pageScript : pageScript }

    /// The page says it is opening its menu before it draws it, so this hides
    /// it in the same step and the student never sees a second one. With its
    /// background clear, the app's picture behind it shows instead. The line
    /// VoiceOver reads (`#live`) is under the stage, where the frame ends: this
    /// keeps it inside.
    private static let hidesPageMenu = """
        {const h=document.documentElement,s=document.createElement('style');
        s.textContent='html,body{background:transparent!important}html.app-menu main{visibility:hidden}#live{bottom:0}';h.append(s);
        window.addEventListener('mercurius-arcade',e=>{if(e.detail.type==='open')h.classList.toggle('app-menu',e.detail.game==='arcade')})}

        """

    private var pageScript: String {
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
            // Only after a game: the page also opens its menu when it loads.
            if game == nil, self.game != nil {
                place = .menu
                told = nil
            }
            self.game = game
        case .paused, .resumed:
            break
        case .sound(let muted, let music):
            isMuted = muted
            playsMusic = music
        case .completed(let result):
            guard result.game == game, result.game.accepts(result.score), recorded.insert(result.id).inserted else { return nil }
            best[result.game] = max(best[result.game] ?? 0, result.score.points)
            return result
        }
        return nil
    }

    /// The page is loading again from the start.
    func restart() {
        load = .loading
        game = nil
        told = nil
        needsLoad = true
    }

    /// A load begins, at the game this gives (nil is the page's menu). The
    /// app's menu keeps the student's place, so a page iOS reclaimed comes back
    /// at the game it was on.
    func beginLoad() -> ArcadeGame? {
        needsLoad = false
        guard menu == .native else { return start }
        told = chosen
        return told
    }

    /// The student's pick on the app's menu.
    func choose(_ game: ArcadeGame) {
        guard menu == .native, place == .menu else { return }
        place = .game(game)
        isClear = false
        if load == .failed { restart() }
    }

    /// The game the student is at is on screen and can be played.
    var isGameOpen: Bool { load == .ready && game != nil && game == chosen }

    /// Its picture has landed.
    func landed() {
        if menu == .native, chosen != nil { isClear = true }
    }

    /// The game the page has to be told to open, once: asked again after every
    /// message, so a page that was slow to load still gets there.
    func gameToOpen() -> ArcadeGame? {
        guard isClear, load == .ready, let chosen, told != chosen else { return nil }
        told = chosen
        return chosen
    }

    private var chosen: ArcadeGame? {
        if case .game(let game) = place { game } else { nil }
    }

    func fail() { load = .failed }

    /// The file arrived, but its script never opened anything.
    func giveUpIfStillLoading() {
        if load == .loading { fail() }
    }
}
