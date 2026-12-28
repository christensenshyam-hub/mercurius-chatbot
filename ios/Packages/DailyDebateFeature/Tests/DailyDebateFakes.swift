import Foundation
import NetworkingKit
import PersistenceKit
@testable import DailyDebateFeature

/// A scripted `DailyDebating`: each call takes the next scripted answer for
/// its route and records what was sent.
actor FakeDebating: DailyDebating {
    var todays: [Result<DailyDebateToday, DailyDebateFailure>] = []
    var starts: [Result<DailyDebateStartResult, DailyDebateFailure>] = []
    var rounds: [Result<DailyDebateRoundOutcome, DailyDebateFailure>] = []
    private(set) var sentRounds: [(round: Int, argument: String)] = []
    private(set) var sentStarts: [(number: Int, side: DailyDebateSide)] = []
    /// The session id each start and round carried, in order.
    private(set) var startSessionIds: [String] = []
    private(set) var roundSessionIds: [String] = []
    private(set) var todayCalls = 0
    private(set) var tallies: [DailyDebateTallyEvent] = []
    private(set) var zones: [String] = []
    /// How long each `/today` takes (to overlap two loads).
    var todayDelay: Duration?

    /// How long each round takes (to erase while one is on its way).
    var roundDelay: Duration?

    func setTodayDelay(_ delay: Duration?) { todayDelay = delay }
    func setRoundDelay(_ delay: Duration?) { roundDelay = delay }

    func script(today: [Result<DailyDebateToday, DailyDebateFailure>] = [],
                start: [Result<DailyDebateStartResult, DailyDebateFailure>] = [],
                round: [Result<DailyDebateRoundOutcome, DailyDebateFailure>] = []) {
        todays += today
        starts += start
        rounds += round
    }

    func dailyDebateToday(sessionId: String?, timeZone: String) async throws -> DailyDebateToday {
        todayCalls += 1
        zones.append(timeZone)
        if let todayDelay { try? await Task.sleep(for: todayDelay) }
        guard !todays.isEmpty else { throw DailyDebateFailure.transport(.offline) }
        return try todays.removeFirst().get()
    }

    func startDailyDebate(sessionId: String, puzzleNumber: Int, side: DailyDebateSide,
                          timeZone: String) async throws -> DailyDebateStartResult {
        sentStarts.append((puzzleNumber, side))
        startSessionIds.append(sessionId)
        guard !starts.isEmpty else { throw DailyDebateFailure.transport(.offline) }
        return try starts.removeFirst().get()
    }

    func submitDailyDebateRound(sessionId: String, puzzleNumber: Int, round: Int, argument: String,
                                timeZone: String) async throws -> DailyDebateRoundOutcome {
        sentRounds.append((round, argument))
        roundSessionIds.append(sessionId)
        if let roundDelay { try? await Task.sleep(for: roundDelay) }
        guard !rounds.isEmpty else { throw DailyDebateFailure.transport(.offline) }
        return try rounds.removeFirst().get()
    }

    func tallyDailyDebate(_ event: DailyDebateTallyEvent, timeZone: String) async {
        tallies.append(event)
    }
}

/// Records every report, and fails with `failure` when it is set.
actor FakeReporting: Reporting {
    struct Sent: Equatable {
        let content: String
        let reason: ReportReason
        let userMessage: String?
        let context: ReportContext
        let sessionId: String
    }
    private(set) var sent: [Sent] = []
    var failure: APIError?

    init(failure: APIError? = nil) { self.failure = failure }

    func reportResponse(content: String, reason: ReportReason, userMessage: String?, context: ReportContext,
                        sessionId: String) async throws {
        if let failure { throw failure }
        sent.append(Sent(content: content, reason: reason, userMessage: userMessage, context: context,
                         sessionId: sessionId))
    }
}

enum Fixture {
    static let puzzle = DailyDebatePuzzle(
        number: 14, topicId: "grades-replaced-feedback",
        title: "Letter grades should be replaced with written feedback.",
        teaser: "Does a letter tell you how to improve, or just how you did?",
        opening: .init(for: "MERC ARGUES FOR", against: "MERC ARGUES AGAINST"))

    static let stats = DailyDebateStats(played: 6, averageScore: 71, currentStreak: 6, bestStreak: 9,
                                        distribution: .init(green: 17, yellow: 9, gray: 4))

    static func today(attempt: DailyDebateAttempt? = nil, open: DailyDebateOpenAttempt? = nil,
                      canStart: Bool = true, available: Bool = true, reason: String? = nil,
                      message: String? = nil, enabled: Bool = true,
                      nextInSec: Int = 3600) -> DailyDebateToday {
        DailyDebateToday(enabled: enabled, timeZone: "America/Chicago", day: "2027-01-24", nextInSec: nextInSec,
                         limits: .init(rounds: 5, argumentMaxChars: 400), available: available, reason: reason,
                         message: message, puzzle: enabled ? puzzle : nil, attempt: attempt, openAttempt: open,
                         canStart: canStart, stats: stats)
    }

    static func attempt(side: DailyDebateSide = .for, tiles: [DailyDebateTile] = [],
                        status: DailyDebateStatus = .inProgress, score: Int? = nil) -> DailyDebateAttempt {
        let rounds = tiles.enumerated().map {
            DailyDebateRound(round: $0.offset + 1, argument: "arg \($0.offset + 1)", rebuttal: "reb", tile: $0.element,
                             reason: "reason")
        }
        return DailyDebateAttempt(puzzleNumber: 14, topicId: puzzle.topicId, side: side, status: status, tiles: tiles,
                                  nextRound: status == .inProgress ? tiles.count + 1 : nil, score: score,
                                  wellDone: status == .complete ? "well" : nil,
                                  tryTomorrow: status == .complete ? "try" : nil, rounds: rounds)
    }

    static func scored(round: Int, tile: DailyDebateTile, tilesSoFar: [DailyDebateTile],
                       argument: String = "arg") -> DailyDebateRoundOutcome {
        let tiles = tilesSoFar + [tile]
        let complete = tiles.count == 5
        return .scored(
            round: DailyDebateRound(round: round, argument: argument, rebuttal: "Merc says \(round)", tile: tile,
                                    reason: "Reason \(round)"),
            attempt: DailyDebateAttemptSummary(puzzleNumber: 14, status: complete ? .complete : .inProgress,
                                               tiles: tiles, nextRound: complete ? nil : tiles.count + 1,
                                               score: complete ? 73 : nil, wellDone: complete ? "W" : nil,
                                               tryTomorrow: complete ? "T" : nil,
                                               currentStreak: complete ? 7 : nil, bestStreak: complete ? 9 : nil))
    }

    @MainActor
    static func store() -> DailyDebateStore {
        let suite = "test.dailyDebateFeature.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return DailyDebateStore(defaults: defaults)
    }

    @MainActor
    static func center(_ api: FakeDebating, store: DailyDebateStore? = nil, reporting: Reporting? = nil,
                       ageBlock: FakeAgeBlock? = nil,
                       mayCount: @escaping @MainActor () -> Bool = { true }) -> DailyDebateCenter {
        DailyDebateCenter(api: api, reporting: reporting, store: store ?? Self.store(), sessionId: { "session-under-test" },
                          timeZone: { "America/Chicago" }, ageBlock: ageBlock?.block ?? .none, mayCount: mayCount)
    }
}

/// The app's under-13 stop, in memory.
@MainActor
final class FakeAgeBlock {
    var active: Bool
    private(set) var records = 0

    init(active: Bool = false) { self.active = active }

    var block: DailyDebateAgeBlock {
        DailyDebateAgeBlock(isActive: { self.active }, record: { self.active = true; self.records += 1 })
    }
}
