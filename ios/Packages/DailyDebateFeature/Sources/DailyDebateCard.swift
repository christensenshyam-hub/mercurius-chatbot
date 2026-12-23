import Foundation
import NetworkingKit

/// Which debate a Play / Resume / Finish tap opens.
public enum DailyDebateTarget: Hashable, Identifiable, Sendable {
    /// Today's puzzle (new, in progress, or finished: its result). With an
    /// earlier debate left unfinished, the game offers "Finish #N" first
    /// (starting today's closes that one for good, API.md §3.3).
    case today
    /// Today's puzzle, picked over finishing an earlier one (the card's
    /// "Play #N", next to its "Finish #N"): no second Finish-first step.
    case todayOverEarlier
    /// An earlier puzzle this session left unfinished ("Finish #N").
    case earlier(puzzleNumber: Int, side: DailyDebateSide)

    public var id: String {
        switch self {
        case .today: "today"
        case .todayOverEarlier: "today-over-earlier"
        case .earlier(let number, _): "earlier-\(number)"
        }
    }
}

/// What the Home card (and the Curriculum header's entry) shows. A pure
/// function of the server's last answer, the device's cached copy and the
/// load state, so every state is unit-tested.
public struct DailyDebateCard: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// The switch is off, the launch day hasn't come, or the app has
        /// never seen the feature on: no card, no entry.
        case hidden
        /// The first load, with a cached copy that said "on".
        case loading
        /// #N, its teaser, Play.
        case unplayed(number: Int, teaser: String, rematch: Bool)
        /// An earlier unfinished debate first ("Finish #N"), then today's.
        case finishEarlier(DailyDebateOpenAttempt, todayNumber: Int?)
        /// Today's, started: the tiles so far, Resume.
        case inProgress(number: Int, tiles: [DailyDebateTile])
        /// Today's, done: tiles, score, countdown.
        case played(number: Int, tiles: [DailyDebateTile], score: Int, streak: Int)
        /// Kill switch, spend cap or the debate's budget: the server's copy.
        case resting(message: String)
        /// A deploy: back in a moment.
        case restarting
        /// Nothing to do today (a later puzzle was already started here).
        case comeBackTomorrow(number: Int)
        /// `/today` failed and there's nothing current to show.
        case failed
    }

    public let content: Content
    /// The last refresh failed for lack of a connection: the card shows the
    /// cached state with Play off.
    public let isOffline: Bool

    public init(content: Content, isOffline: Bool = false) {
        self.content = content
        self.isOffline = isOffline
    }

    public static let hidden = DailyDebateCard(content: .hidden)

    public var isVisible: Bool { content != .hidden }

    /// Play, Resume and Finish need the server.
    public var canPlay: Bool { !isOffline }

    /// The card for `live` (this process's last `/today`), else `cached`
    /// (the device's last copy), given how the last load went.
    public static func resolve(live: DailyDebateToday?, cached: DailyDebateToday?,
                               loading: Bool, failure: DailyDebateFailure?) -> DailyDebateCard {
        guard let source = live ?? cached else {
            // Never seen the feature on: stay hidden, whatever happened. A
            // dark feature must never show an error card.
            return .hidden
        }
        guard source.enabled, source.reason != "not_started" else { return .hidden }
        let offline = failure?.isOffline ?? false
        if live == nil {
            // Only the cached copy: it stands in while loading and offline.
            if loading { return DailyDebateCard(content: .loading) }
            if let failure, !failure.isOffline {
                if failure == .disabled { return .hidden }
                return DailyDebateCard(content: .failed)
            }
        }
        if failure == .disabled { return .hidden }
        return DailyDebateCard(content: content(for: source), isOffline: offline)
    }

    static func content(for today: DailyDebateToday) -> Content {
        let number = today.puzzle?.number
        if let attempt = today.attempt, attempt.puzzleNumber == number {
            switch attempt.status {
            case .complete:
                return .played(number: attempt.puzzleNumber, tiles: attempt.tiles, score: attempt.score ?? 0,
                               streak: today.stats?.currentStreak ?? 0)
            case .inProgress:
                return .inProgress(number: attempt.puzzleNumber, tiles: attempt.tiles)
            case .closed:
                return .comeBackTomorrow(number: attempt.puzzleNumber)
            }
        }
        if !today.available {
            if today.reason == "restarting" { return .restarting }
            return .resting(message: today.message ?? DailyDebateCopy.restingFallback)
        }
        if let open = today.openAttempt {
            return .finishEarlier(open, todayNumber: today.canStart ? number : nil)
        }
        if let puzzle = today.puzzle, today.canStart {
            return .unplayed(number: puzzle.number, teaser: puzzle.teaser, rematch: puzzle.rematch)
        }
        if let number { return .comeBackTomorrow(number: number) }
        return .hidden
    }
}
