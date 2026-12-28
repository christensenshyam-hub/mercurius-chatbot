import Testing
import Foundation
@testable import NetworkingKit

/// Daily Debate's wire contract (docs/daily-debate/API.md): the bodies below
/// are the local mock server's real answers (trimmed), so a drift in the
/// server's shapes fails here.
@Suite("Daily Debate wire contract")
struct DailyDebateTests {

    static let todayNormal = #"""
    {"enabled":true,"webEnabled":false,"timeZone":"America/Chicago","zoneFallback":false,"day":"2026-12-18",
     "nextInSec":41087,"limits":{"rounds":5,"argumentMaxChars":400},"available":true,"reason":null,
     "streakSafe":null,"message":null,
     "puzzle":{"number":18,"topicId":"ai-tutor-vs-human","title":"An AI tutor is better than a human tutor for homework help.",
       "teaser":"Patient and always awake, or missing what a person notices?","rematch":false,"rematchOf":null,
       "opening":{"for":"MERC FOR","against":"MERC AGAINST"}},
     "attempt":null,"openAttempt":null,"canStart":true,
     "stats":{"played":0,"averageScore":null,"currentStreak":0,"bestStreak":0,"distribution":{"green":0,"yellow":0,"gray":0}}}
    """#

    static let todayComplete = #"""
    {"enabled":true,"webEnabled":true,"timeZone":"America/Chicago","zoneFallback":false,"day":"2026-12-18",
     "nextInSec":40943,"limits":{"rounds":5,"argumentMaxChars":400},"available":true,"reason":null,
     "streakSafe":null,"message":null,
     "puzzle":{"number":18,"topicId":"ai-tutor-vs-human","title":"T","teaser":"Q","rematch":false,"rematchOf":null,
       "opening":{"for":"F","against":"A"}},
     "attempt":{"puzzleNumber":18,"topicId":"ai-tutor-vs-human","side":"for","mercSide":"against","status":"complete",
       "tiles":["green","yellow","yellow","gray","green"],"nextRound":null,"score":64,
       "wellDone":"You kept answering my points instead of dodging them.",
       "tryTomorrow":"Tomorrow, back each claim with one everyday example.",
       "rounds":[{"round":1,"argument":"a","rebuttal":"r","tile":"green","reason":"why","fallback":false,"notice":null,"noticeMessage":null},
                 {"round":2,"argument":"b","rebuttal":"r","tile":"yellow","reason":"why","fallback":false,"notice":"privacy","noticeMessage":"Heads up"}]},
     "openAttempt":{"puzzleNumber":16,"title":"Older","side":"against","tiles":["gray"],"nextRound":2},
     "canStart":false,
     "stats":{"played":1,"averageScore":64,"currentStreak":1,"bestStreak":1,"distribution":{"green":2,"yellow":2,"gray":1}}}
    """#

    static let todayDisabled = #"""
    {"enabled":false,"webEnabled":false,"available":false,"reason":"disabled","puzzle":null,"attempt":null,
     "openAttempt":null,"canStart":false,"stats":null,"nextInSec":null}
    """#

    static let roundScored = #"""
    {"outcome":"scored","round":5,"argument":"It helps since it is patient","rebuttal":"Fair hit.","tile":"green",
     "reason":"You made a clear claim.","fallback":false,"notice":null,"noticeMessage":null,
     "attempt":{"puzzleNumber":18,"status":"complete","tiles":["green","yellow","yellow","gray","green"],"nextRound":null,
       "score":64,"wellDone":"W","tryTomorrow":"T","currentStreak":1,"bestStreak":1}}
    """#

    func decode<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test("/today decodes: normal, complete with an open earlier attempt, disabled")
    func todayShapes() throws {
        let normal: DailyDebateToday = try decode(Self.todayNormal)
        #expect(normal.enabled && normal.available && normal.canStart)
        #expect(normal.puzzle?.number == 18)
        #expect(normal.nextInSec == 41087)
        #expect(normal.argumentMaxChars == 400)
        #expect(normal.stats == .empty)
        // The opening is keyed by MERC's side.
        #expect(normal.puzzle?.opener(studentSide: .for) == "MERC AGAINST")
        #expect(normal.puzzle?.opener(studentSide: .against) == "MERC FOR")

        let complete: DailyDebateToday = try decode(Self.todayComplete)
        #expect(complete.attempt?.status == .complete)
        #expect(complete.attempt?.score == 64)
        #expect(complete.attempt?.tiles == [.green, .yellow, .yellow, .gray, .green])
        #expect(complete.attempt?.rounds[1].noticeMessage == "Heads up")
        #expect(complete.openAttempt?.puzzleNumber == 16)
        #expect(complete.openAttempt?.side == .against)
        #expect(complete.stats?.distribution.count(.yellow) == 2)

        let disabled: DailyDebateToday = try decode(Self.todayDisabled)
        #expect(!disabled.enabled)
        #expect(disabled.puzzle == nil)
    }

    @Test("A cached /today survives an encode-decode round trip")
    func todayRoundTrips() throws {
        let complete: DailyDebateToday = try decode(Self.todayComplete)
        let again = try JSONDecoder().decode(DailyDebateToday.self, from: JSONEncoder().encode(complete))
        #expect(again == complete)
    }

    @Test("Round answers: scored, crisis, under 13")
    func roundOutcomes() throws {
        let scored = try decode(Self.roundScored, as: DailyDebateRoundReply.self).outcome(requestedRound: 5)
        guard case .scored(let row, let summary) = scored else {
            Issue.record("expected scored")
            return
        }
        #expect(row.tile == .green)
        #expect(row.round == 5)
        #expect(summary.status == .complete)
        #expect(summary.currentStreak == 1)

        let crisis = try decode(#"{"outcome":"crisis","crisis":true,"message":"988","round":3}"#,
                                as: DailyDebateRoundReply.self).outcome(requestedRound: 3)
        #expect(crisis == .crisis(message: "988", round: 3))

        let under13 = try decode(#"{"outcome":"under13","notice":"under13","message":"13 and up","round":2}"#,
                                 as: DailyDebateRoundReply.self).outcome(requestedRound: 2)
        #expect(under13 == .under13(message: "13 and up", round: 2))

        #expect(throws: DailyDebateFailure.self) {
            try decode(#"{"outcome":"scored","round":1}"#, as: DailyDebateRoundReply.self).outcome(requestedRound: 1)
        }
    }

    @Test("A round folds into the attempt once, and the summary wins")
    func attemptApply() {
        var attempt = DailyDebateAttempt(puzzleNumber: 18, side: .for)
        let row = DailyDebateRound(round: 1, argument: "a", rebuttal: "r", tile: .green, reason: "why")
        let summary = DailyDebateAttemptSummary(puzzleNumber: 18, status: .inProgress, tiles: [.green], nextRound: 2)
        attempt.apply(row, summary: summary)
        attempt.apply(row, summary: summary)
        #expect(attempt.rounds.count == 1)
        #expect(attempt.tiles == [.green])
        #expect(attempt.nextRound == 2)
        #expect(attempt.mercSide == .against)
    }

    // MARK: - Failures

    func failure(_ status: Int, _ json: String) -> DailyDebateFailure {
        DailyDebateFailure.from(statusCode: status, data: Data(json.utf8))
    }

    @Test("Every refusal maps to its case, with the server's copy")
    func failureMapping() {
        #expect(failure(404, #"{"error":"disabled","message":"x"}"#) == .disabled)
        #expect(failure(404, #"{"error":"no_attempt"}"#) == .noAttempt)
        #expect(failure(403, #"{"error":"consent_required","message":"Agree"}"#) == .consentRequired)
        #expect(failure(409, #"{"error":"not_live","reason":"already_played_later","todayNumber":18,"nextInSec":5}"#)
                == .notLive(todayNumber: 18))
        let summary = DailyDebateAttemptSummary(puzzleNumber: 18, status: .inProgress, tiles: [.green], nextRound: 2)
        #expect(failure(409, #"{"error":"out_of_order","expectedRound":2,"attempt":{"puzzleNumber":18,"status":"in_progress","tiles":["green"],"nextRound":2,"score":null,"wellDone":null,"tryTomorrow":null,"currentStreak":null,"bestStreak":null}}"#)
                == .outOfOrder(expectedRound: 2, attempt: summary))
        #expect(failure(409, #"{"error":"in_flight","retryAfterSec":3}"#) == .inFlight(retryAfter: 3))
        #expect(failure(410, #"{"error":"closed","attempt":null}"#) == .closed(attempt: nil))
        #expect(failure(503, #"{"error":"resting","message":"Mars is resting.","streakSafe":true}"#)
                == .resting(message: "Mars is resting.", streakSafe: true))
        #expect(failure(503, #"{"error":"restarting","retryAfterSec":5}"#) == .restarting(retryAfter: 5))
        #expect(failure(503, #"{"error":"busy","retryAfterSec":"60"}"#) == .busy(retryAfter: 60))
        #expect(failure(429, #"{"error":"round_limit","message":"No more today."}"#) == .roundLimit(message: "No more today."))
        #expect(failure(429, #"{"error":"daily_limit","scope":"ip","message":"Network full."}"#)
                == .dailyLimit(message: "Network full."))
        #expect(failure(429, #"{"error":"rate_limited","retryAfterSec":7}"#) == .rateLimited(retryAfter: 7))
        #expect(failure(400, #"{"error":"invalid_request"}"#) == .invalidRequest)
        // Not ours: a bare 502, a filter's 403 page.
        #expect(failure(502, "<html>") == .transport(.server(status: 502)))
        #expect(failure(403, "<html>blocked</html>") == .transport(.unreachableOnThisNetwork))
    }

    @Test("Only transient failures resend by themselves; offline is offline")
    func failureBehaviour() {
        #expect(DailyDebateFailure.inFlight(retryAfter: 3).autoRetryWait == 3)
        #expect(DailyDebateFailure.restarting(retryAfter: 60).autoRetryWait == 6)
        #expect(DailyDebateFailure.transport(.timeout).autoRetryWait == 2)
        #expect(DailyDebateFailure.transport(.offline).autoRetryWait == nil)
        #expect(DailyDebateFailure.roundLimit(message: "x").autoRetryWait == nil)
        #expect(DailyDebateFailure.transport(.offline).isOffline)
        #expect(!DailyDebateFailure.transport(.timeout).isOffline)
        #expect(!DailyDebateFailure.resting(message: "m", streakSafe: true).isRetryable)
        #expect(DailyDebateFailure.resting(message: "Server copy", streakSafe: false).userMessage == "Server copy")
    }

    // MARK: - Requests

    @Test("/today sends the zone name, the client and the session id in headers, never the URL")
    func todayRequest() throws {
        let request = try APIClient.dailyDebateRequest(
            baseURL: URL(string: "http://localhost:4150")!, method: "GET", path: "/api/daily-debate/today",
            body: Optional<Empty>.none, sessionId: "abc123", timeZone: "America/Chicago", timeout: 30)
        #expect(request.url?.absoluteString == "http://localhost:4150/api/daily-debate/today")
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "X-Time-Zone") == "America/Chicago")
        #expect(request.value(forHTTPHeaderField: "X-Session-Id") == "abc123")
        #expect(request.value(forHTTPHeaderField: "X-Client") == DailyDebateClient.current.rawValue)
        // No date, no time, no Origin (the server reads any Origin as the web).
        #expect(request.value(forHTTPHeaderField: "Origin") == nil)
        #expect(request.value(forHTTPHeaderField: "Date") == nil)
    }

    @Test("POST bodies carry only what the contract allows")
    func postBody() throws {
        struct Body: Encodable { let sessionId: String; let puzzleNumber: Int; let side: DailyDebateSide; let client: DailyDebateClient }
        let request = try APIClient.dailyDebateRequest(
            baseURL: URL(string: "http://localhost:4150")!, method: "POST", path: "/api/daily-debate/start",
            body: Body(sessionId: "s", puzzleNumber: 18, side: .against, client: .ios), sessionId: nil,
            timeZone: "Asia/Kolkata", timeout: DailyDebateRules.roundTimeout)
        let json = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        #expect(Set(json?.keys ?? [:].keys) == ["sessionId", "puzzleNumber", "side", "client"])
        #expect(json?["side"] as? String == "against")
        #expect(request.value(forHTTPHeaderField: "X-Session-Id") == nil)
        #expect(request.timeoutInterval == 35)
    }

    @Test("A 2xx HTML page is a network that intercepts us; bad JSON is decoding")
    func decodeGuards() {
        #expect(throws: DailyDebateFailure.transport(.unreachableOnThisNetwork)) {
            let _: DailyDebateToday = try APIClient.decodeDailyDebate(statusCode: 200, intercepted: true, data: Data())
        }
        #expect(throws: DailyDebateFailure.disabled) {
            let _: DailyDebateToday = try APIClient.decodeDailyDebate(
                statusCode: 404, intercepted: false, data: Data(#"{"error":"disabled"}"#.utf8))
        }
    }
}
