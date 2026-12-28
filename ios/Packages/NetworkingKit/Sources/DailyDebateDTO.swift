import Foundation

// The wire shapes of Daily Debate (`/api/daily-debate/*`), exactly as
// docs/daily-debate/API.md describes them. The server is the truth for the
// puzzle number, the tiles, the score and the streak: the app only shows them.

/// One round's tile. Fixed colours everywhere (`DebateTilePalette`).
public enum DailyDebateTile: String, Codable, Sendable, CaseIterable {
    case green
    case yellow
    case gray
}

/// The side of the motion the student argues. Mars argues the other one.
public enum DailyDebateSide: String, Codable, Sendable, CaseIterable {
    case `for`
    case against

    public var other: DailyDebateSide { self == .for ? .against : .for }
}

/// Which surface a request comes from (`X-Client` / body `client`).
public enum DailyDebateClient: String, Codable, Sendable {
    case ios
    case mac
    case web

    /// The app this binary is.
    public static var current: DailyDebateClient {
        #if os(macOS)
        .mac
        #else
        .ios
        #endif
    }
}

/// The anonymous daily totals (`POST /api/daily-debate/tally`).
public enum DailyDebateTallyEvent: String, Codable, Sendable {
    case viewed
    case shared
    case notificationOptedIn = "notification_opted_in"
}

/// Today's (or a resumed) topic.
public struct DailyDebatePuzzle: Codable, Equatable, Sendable {
    public struct Opening: Codable, Equatable, Sendable {
        public let `for`: String
        public let against: String

        public init(for forSide: String, against: String) {
            self.for = forSide
            self.against = against
        }
    }

    public let number: Int
    public let topicId: String
    public let title: String
    public let teaser: String
    /// Past the last scheduled topic: label it "Rematch".
    public let rematch: Bool
    public let rematchOf: Int?
    /// Keyed by MARS's side (`mercSide` on the wire).
    public let opening: Opening

    public init(number: Int, topicId: String, title: String, teaser: String,
                rematch: Bool = false, rematchOf: Int? = nil, opening: Opening) {
        self.number = number
        self.topicId = topicId
        self.title = title
        self.teaser = teaser
        self.rematch = rematch
        self.rematchOf = rematchOf
        self.opening = opening
    }

    /// Mars's round-0 message once the student picked `studentSide`.
    public func opener(studentSide: DailyDebateSide) -> String {
        studentSide.other == .for ? opening.for : opening.against
    }
}

/// One finished round of an attempt.
public struct DailyDebateRound: Codable, Equatable, Sendable, Identifiable {
    public let round: Int
    public let argument: String
    public let rebuttal: String
    public let tile: DailyDebateTile
    public let reason: String
    public let fallback: Bool
    /// "privacy" when the student typed personal details.
    public let notice: String?
    /// Fixed copy for `notice`, shown verbatim under the tile.
    public let noticeMessage: String?

    public var id: Int { round }

    public init(round: Int, argument: String, rebuttal: String, tile: DailyDebateTile, reason: String,
                fallback: Bool = false, notice: String? = nil, noticeMessage: String? = nil) {
        self.round = round
        self.argument = argument
        self.rebuttal = rebuttal
        self.tile = tile
        self.reason = reason
        self.fallback = fallback
        self.notice = notice
        self.noticeMessage = noticeMessage
    }
}

public enum DailyDebateStatus: String, Codable, Sendable {
    /// `nextRound` 1-5.
    case inProgress = "in_progress"
    /// Score, well done and try tomorrow are set.
    case complete
    /// Left unfinished, then a later puzzle was started.
    case closed
}

/// A session's attempt at one puzzle, with the transcript the server still
/// holds.
public struct DailyDebateAttempt: Codable, Equatable, Sendable {
    public let puzzleNumber: Int
    public let topicId: String?
    public let side: DailyDebateSide
    public let mercSide: DailyDebateSide
    public var status: DailyDebateStatus
    public var tiles: [DailyDebateTile]
    public var nextRound: Int?
    public var score: Int?
    public var wellDone: String?
    public var tryTomorrow: String?
    public var rounds: [DailyDebateRound]

    public init(puzzleNumber: Int, topicId: String? = nil, side: DailyDebateSide,
                status: DailyDebateStatus = .inProgress, tiles: [DailyDebateTile] = [],
                nextRound: Int? = 1, score: Int? = nil, wellDone: String? = nil,
                tryTomorrow: String? = nil, rounds: [DailyDebateRound] = []) {
        self.puzzleNumber = puzzleNumber
        self.topicId = topicId
        self.side = side
        self.mercSide = side.other
        self.status = status
        self.tiles = tiles
        self.nextRound = nextRound
        self.score = score
        self.wellDone = wellDone
        self.tryTomorrow = tryTomorrow
        self.rounds = rounds
    }

    /// Fold a round's answer in: its transcript row (once) and the server's
    /// summary of the whole attempt.
    public mutating func apply(_ round: DailyDebateRound, summary: DailyDebateAttemptSummary) {
        if !rounds.contains(where: { $0.round == round.round }) {
            rounds.append(round)
            rounds.sort { $0.round < $1.round }
        }
        apply(summary)
    }

    /// Take the server's summary (tiles, status, score, coaching).
    public mutating func apply(_ summary: DailyDebateAttemptSummary) {
        status = summary.status
        tiles = summary.tiles
        nextRound = summary.nextRound
        score = summary.score
        wellDone = summary.wellDone
        tryTomorrow = summary.tryTomorrow
    }
}

/// The attempt summary a round answer (and `out_of_order` / `closed`) carries.
public struct DailyDebateAttemptSummary: Codable, Equatable, Sendable {
    public let puzzleNumber: Int
    public let status: DailyDebateStatus
    public let tiles: [DailyDebateTile]
    public let nextRound: Int?
    public let score: Int?
    public let wellDone: String?
    public let tryTomorrow: String?
    public let currentStreak: Int?
    public let bestStreak: Int?

    public init(puzzleNumber: Int, status: DailyDebateStatus, tiles: [DailyDebateTile], nextRound: Int?,
                score: Int? = nil, wellDone: String? = nil, tryTomorrow: String? = nil,
                currentStreak: Int? = nil, bestStreak: Int? = nil) {
        self.puzzleNumber = puzzleNumber
        self.status = status
        self.tiles = tiles
        self.nextRound = nextRound
        self.score = score
        self.wellDone = wellDone
        self.tryTomorrow = tryTomorrow
        self.currentStreak = currentStreak
        self.bestStreak = bestStreak
    }
}

/// An earlier puzzle this session left unfinished ("Finish #N").
public struct DailyDebateOpenAttempt: Codable, Equatable, Sendable {
    public let puzzleNumber: Int
    public let title: String?
    public let side: DailyDebateSide
    public let tiles: [DailyDebateTile]
    public let nextRound: Int

    public init(puzzleNumber: Int, title: String?, side: DailyDebateSide, tiles: [DailyDebateTile], nextRound: Int) {
        self.puzzleNumber = puzzleNumber
        self.title = title
        self.side = side
        self.tiles = tiles
        self.nextRound = nextRound
    }
}

/// Debate-only stats: its own streak, no XP.
public struct DailyDebateStats: Codable, Equatable, Sendable {
    public struct Distribution: Codable, Equatable, Sendable {
        public let green: Int
        public let yellow: Int
        public let gray: Int

        public init(green: Int, yellow: Int, gray: Int) {
            self.green = green
            self.yellow = yellow
            self.gray = gray
        }

        public func count(_ tile: DailyDebateTile) -> Int {
            switch tile {
            case .green: green
            case .yellow: yellow
            case .gray: gray
            }
        }

        public var total: Int { green + yellow + gray }
    }

    public let played: Int
    public let averageScore: Int?
    public let currentStreak: Int
    public let bestStreak: Int
    public let distribution: Distribution

    public init(played: Int, averageScore: Int?, currentStreak: Int, bestStreak: Int, distribution: Distribution) {
        self.played = played
        self.averageScore = averageScore
        self.currentStreak = currentStreak
        self.bestStreak = bestStreak
        self.distribution = distribution
    }

    public static let empty = DailyDebateStats(played: 0, averageScore: nil, currentStreak: 0, bestStreak: 0,
                                               distribution: .init(green: 0, yellow: 0, gray: 0))
}

/// `GET /api/daily-debate/today`.
public struct DailyDebateToday: Codable, Equatable, Sendable {
    public struct Limits: Codable, Equatable, Sendable {
        public let rounds: Int
        public let argumentMaxChars: Int

        public init(rounds: Int, argumentMaxChars: Int) {
            self.rounds = rounds
            self.argumentMaxChars = argumentMaxChars
        }
    }

    /// Off: hide every entry point.
    public let enabled: Bool
    public let timeZone: String?
    public let day: String?
    /// Seconds to the player's next local midnight, from the server's clock.
    public let nextInSec: Int?
    public let limits: Limits?
    public let available: Bool
    /// `disabled`, `not_started`, `resting`, `restarting`, or nil.
    public let reason: String?
    /// While resting: whether today is streak-neutral for everyone.
    public let streakSafe: Bool?
    /// While resting: the copy to show.
    public let message: String?
    public let puzzle: DailyDebatePuzzle?
    public var attempt: DailyDebateAttempt?
    public let openAttempt: DailyDebateOpenAttempt?
    public let canStart: Bool
    public let stats: DailyDebateStats?

    public init(enabled: Bool, timeZone: String? = nil, day: String? = nil, nextInSec: Int? = nil,
                limits: Limits? = nil, available: Bool, reason: String? = nil, streakSafe: Bool? = nil,
                message: String? = nil, puzzle: DailyDebatePuzzle? = nil, attempt: DailyDebateAttempt? = nil,
                openAttempt: DailyDebateOpenAttempt? = nil, canStart: Bool = false, stats: DailyDebateStats? = nil) {
        self.enabled = enabled
        self.timeZone = timeZone
        self.day = day
        self.nextInSec = nextInSec
        self.limits = limits
        self.available = available
        self.reason = reason
        self.streakSafe = streakSafe
        self.message = message
        self.puzzle = puzzle
        self.attempt = attempt
        self.openAttempt = openAttempt
        self.canStart = canStart
        self.stats = stats
    }

    public static let disabled = DailyDebateToday(enabled: false, available: false, reason: "disabled")

    /// The server's argument cap (400).
    public var argumentMaxChars: Int { limits?.argumentMaxChars ?? DailyDebateRules.argumentMaxChars }
}

/// The fixed rules the client mirrors for its own input checks. The server
/// enforces them again.
public enum DailyDebateRules {
    public static let rounds = 5
    public static let argumentMaxChars = 400
    /// A round can take ~25 s on the server (two 12 s tries).
    public static let roundTimeout: TimeInterval = 35
}

/// `POST /api/daily-debate/start`.
public struct DailyDebateStartResult: Codable, Equatable, Sendable {
    public let attempt: DailyDebateAttempt
    public let puzzle: DailyDebatePuzzle?
    public let resumed: Bool
    /// Earlier unfinished attempts this start closed.
    public let closedPuzzles: [Int]

    public init(attempt: DailyDebateAttempt, puzzle: DailyDebatePuzzle?, resumed: Bool, closedPuzzles: [Int] = []) {
        self.attempt = attempt
        self.puzzle = puzzle
        self.resumed = resumed
        self.closedPuzzles = closedPuzzles
    }
}

/// What `POST /api/daily-debate/round` answered.
public enum DailyDebateRoundOutcome: Equatable, Sendable {
    /// A tile, a reason and Mars's rebuttal (maybe the fixed fallback).
    case scored(round: DailyDebateRound, attempt: DailyDebateAttemptSummary)
    /// Read as a crisis: nothing stored, the round not used.
    case crisis(message: String, round: Int)
    /// The student said they're under 13: the round not used.
    case under13(message: String, round: Int)
}

/// The round route's 200 body, before it becomes a `DailyDebateRoundOutcome`.
struct DailyDebateRoundReply: Decodable {
    let outcome: String?
    let crisis: Bool?
    let message: String?
    let round: Int?
    let argument: String?
    let rebuttal: String?
    let tile: DailyDebateTile?
    let reason: String?
    let fallback: Bool?
    let notice: String?
    let noticeMessage: String?
    let attempt: DailyDebateAttemptSummary?

    func outcome(requestedRound: Int) throws -> DailyDebateRoundOutcome {
        if crisis == true || outcome == "crisis" {
            return .crisis(message: message ?? APIClient.crisisFallbackMessage, round: round ?? requestedRound)
        }
        if outcome == "under13" || notice == "under13" {
            return .under13(message: message ?? DailyDebateFailure.under13Fallback, round: round ?? requestedRound)
        }
        guard let round, let rebuttal, let tile, let reason, let attempt else {
            throw DailyDebateFailure.transport(.decoding(underlying: "round answer missing fields"))
        }
        let row = DailyDebateRound(round: round, argument: argument ?? "", rebuttal: rebuttal, tile: tile,
                                   reason: reason, fallback: fallback ?? false, notice: notice,
                                   noticeMessage: noticeMessage)
        return .scored(round: row, attempt: attempt)
    }
}
