import Foundation

/// Narrow protocol for Daily Debate (`/api/daily-debate/*`), like
/// `ModeChanging`: the game's models depend on this so tests inject a fake.
/// Every method throws `DailyDebateFailure`.
public protocol DailyDebating: Sendable {
    /// Today's puzzle, this session's attempt and stats. No model call;
    /// creates no session.
    func dailyDebateToday(sessionId: String?, timeZone: String) async throws -> DailyDebateToday
    /// Pick a side. Idempotent: an existing attempt comes back unchanged.
    func startDailyDebate(sessionId: String, puzzleNumber: Int, side: DailyDebateSide,
                          timeZone: String) async throws -> DailyDebateStartResult
    /// One argument → one tile, a reason, Merc's rebuttal. Safe to resend.
    func submitDailyDebateRound(sessionId: String, puzzleNumber: Int, round: Int, argument: String,
                                timeZone: String) async throws -> DailyDebateRoundOutcome
    /// An anonymous daily total. Fire and forget: never throws, never retried.
    func tallyDailyDebate(_ event: DailyDebateTallyEvent, timeZone: String) async
}

extension APIClient: DailyDebating {
    static let timeZoneHeader = "X-Time-Zone"
    static let clientHeader = "X-Client"

    public func dailyDebateToday(sessionId: String?, timeZone: String) async throws -> DailyDebateToday {
        let request = try dailyDebateRequest(method: "GET", path: "/api/daily-debate/today", body: Optional<Empty>.none,
                                             sessionId: sessionId, timeZone: timeZone)
        return try await performDailyDebate(request)
    }

    public func startDailyDebate(sessionId: String, puzzleNumber: Int, side: DailyDebateSide,
                                 timeZone: String) async throws -> DailyDebateStartResult {
        struct Body: Encodable {
            let sessionId: String
            let puzzleNumber: Int
            let side: DailyDebateSide
            let client: DailyDebateClient
        }
        let request = try dailyDebateRequest(
            method: "POST", path: "/api/daily-debate/start",
            body: Body(sessionId: sessionId, puzzleNumber: puzzleNumber, side: side, client: .current),
            sessionId: nil, timeZone: timeZone)
        return try await performDailyDebate(request)
    }

    public func submitDailyDebateRound(sessionId: String, puzzleNumber: Int, round: Int, argument: String,
                                       timeZone: String) async throws -> DailyDebateRoundOutcome {
        struct Body: Encodable {
            let sessionId: String
            let puzzleNumber: Int
            let round: Int
            let argument: String
            let client: DailyDebateClient
        }
        let request = try dailyDebateRequest(
            method: "POST", path: "/api/daily-debate/round",
            body: Body(sessionId: sessionId, puzzleNumber: puzzleNumber, round: round,
                       argument: argument, client: .current),
            sessionId: nil, timeZone: timeZone, timeout: DailyDebateRules.roundTimeout)
        let reply: DailyDebateRoundReply = try await performDailyDebate(request)
        return try reply.outcome(requestedRound: round)
    }

    public func tallyDailyDebate(_ event: DailyDebateTallyEvent, timeZone: String) async {
        struct Body: Encodable {
            let event: DailyDebateTallyEvent
            let client: DailyDebateClient
        }
        struct Reply: Decodable { let ok: Bool? }
        guard let request = try? dailyDebateRequest(
            method: "POST", path: "/api/daily-debate/tally",
            body: Body(event: event, client: .current), sessionId: nil, timeZone: timeZone)
        else { return }
        let _: Reply? = try? await performDailyDebate(request)
    }

    // MARK: - Requests

    /// A Daily Debate request: JSON, the device's time-zone NAME (never a
    /// date or time), which app is asking, and on `/today` the session id in
    /// its header (never the URL).
    func dailyDebateRequest<Body: Encodable>(
        method: String, path: String, body: Body?, sessionId: String?, timeZone: String,
        timeout: TimeInterval? = nil
    ) throws -> URLRequest {
        try Self.dailyDebateRequest(baseURL: environment.baseURL, method: method, path: path, body: body,
                                    sessionId: sessionId, timeZone: timeZone,
                                    timeout: timeout ?? environment.requestTimeout)
    }

    static func dailyDebateRequest<Body: Encodable>(
        baseURL: URL, method: String, path: String, body: Body?, sessionId: String?, timeZone: String,
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw DailyDebateFailure.invalidRequest
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        // A resend after a timeout must reach the server, not a cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "x-trace-id")
        request.setValue(timeZone, forHTTPHeaderField: timeZoneHeader)
        request.setValue(DailyDebateClient.current.rawValue, forHTTPHeaderField: clientHeader)
        if let sessionId {
            request.setValue(sessionId, forHTTPHeaderField: sessionIdHeader)
        }
        if let body {
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw DailyDebateFailure.invalidRequest
            }
        }
        return request
    }

    /// Send, then map: a 2xx decodes as `Response`; anything else becomes a
    /// `DailyDebateFailure` from the status and the server's machine code.
    /// Like every other request, none is sent without a current agreement or
    /// behind the under-13 stop (`requirePermission`).
    private func performDailyDebate<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        guard sessionIdentity.isPermitted else { throw DailyDebateFailure.transport(.cancelled) }
        let data: Data
        let response: URLResponse
        let metrics = TaskMetricsRecorder()
        do {
            (data, response) = try await urlSession.data(for: request, delegate: metrics)
        } catch let urlError as URLError {
            throw DailyDebateFailure.transport(
                Self.mapURLError(urlError, pathSatisfied: pathSatisfied(), phase: metrics.phase))
        } catch is CancellationError {
            throw DailyDebateFailure.transport(.cancelled)
        } catch {
            throw DailyDebateFailure.transport(.unknown(underlying: String(describing: error)))
        }
        guard let http = response as? HTTPURLResponse else {
            throw DailyDebateFailure.transport(.unknown(underlying: "Non-HTTP response"))
        }
        return try Self.decodeDailyDebate(statusCode: http.statusCode,
                                          intercepted: Self.isInterceptedPage(http, data: data), data: data)
    }

    static func decodeDailyDebate<Response: Decodable>(statusCode: Int, intercepted: Bool,
                                                       data: Data) throws -> Response {
        guard (200...299).contains(statusCode) else {
            throw DailyDebateFailure.from(statusCode: statusCode, data: data)
        }
        if intercepted { throw DailyDebateFailure.transport(.unreachableOnThisNetwork) }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw DailyDebateFailure.transport(.decoding(underlying: String(describing: error)))
        }
    }
}
