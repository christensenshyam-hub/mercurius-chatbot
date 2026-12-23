import Foundation
import os

/// The single entry point for every request to the Mercurius backend.
///
/// Responsibilities:
/// - Construct requests with correct headers (tracing, JSON, session).
/// - Enforce timeouts.
/// - Translate `URLSession`/HTTP responses into `APIError` cases.
/// - Decode and validate response bodies.
///
/// Immutable, `Sendable`, safe to share across tasks.
public final class APIClient: Sendable {
    let environment: APIEnvironment
    let urlSession: URLSession
    /// The session for requests the server may work on longer than
    /// `requestTimeout` with nothing sent meanwhile (`send(long: true)`):
    /// idle timeout `environment.longRequestTimeout`, whole-request cap
    /// twice that. A per-request `timeoutInterval` on `urlSession` would
    /// leave it unclear whether the session's 30 s / 60 s limits win.
    let longRequestSession: URLSession
    /// The one session every chat stream runs on, so a turn reuses the last
    /// turn's connection (TCP + TLS) instead of opening its own. Its
    /// delegate routes each stream's callbacks (`SSEStreamRouter`).
    let streamSession: URLSession
    let streamRouter: SSEStreamRouter
    /// Practice job streams, with their own shorter limits
    /// (`environment.practiceJobIdleTimeout`); the chat's stay as they are.
    let practiceJobSession: URLSession
    let practiceJobRouter: SSEStreamRouter
    let sessionIdentity: SessionIdentity
    private let under13Handler = OSAllocatedUnfairLock<(@MainActor @Sendable (Bool) -> Void)?>(initialState: nil)
    /// Whether the device's network path is up (`NetworkPathMonitor`); nil
    /// until known. Injectable so tests don't depend on the host's network.
    let pathSatisfied: @Sendable () -> Bool?

    public convenience init(
        environment: APIEnvironment = .production,
        sessionIdentity: SessionIdentity = SessionIdentity(),
        sessionConfiguration: URLSessionConfiguration = .default
    ) {
        self.init(
            environment: environment,
            sessionIdentity: sessionIdentity,
            sessionConfiguration: sessionConfiguration,
            pathSatisfied: { NetworkPathMonitor.shared.isSatisfied }
        )
    }

    init(
        environment: APIEnvironment,
        sessionIdentity: SessionIdentity,
        sessionConfiguration: URLSessionConfiguration,
        pathSatisfied: @escaping @Sendable () -> Bool?
    ) {
        self.environment = environment
        self.sessionIdentity = sessionIdentity
        self.pathSatisfied = pathSatisfied

        let config = sessionConfiguration
        config.timeoutIntervalForRequest = environment.requestTimeout
        config.timeoutIntervalForResource = environment.requestTimeout * 2
        config.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: config)
        let longConfig = (config.copy() as? URLSessionConfiguration) ?? config
        longConfig.timeoutIntervalForRequest = environment.longRequestTimeout
        longConfig.timeoutIntervalForResource = environment.longRequestTimeout * 2
        self.longRequestSession = URLSession(configuration: longConfig)
        let router = SSEStreamRouter()
        self.streamRouter = router
        self.streamSession = URLSession(
            configuration: Self.streamingConfiguration(
                streamingTimeout: environment.streamingTimeout,
                protocolClasses: config.protocolClasses,
                proxy: config.connectionProxyDictionary
            ),
            delegate: router,
            delegateQueue: nil
        )
        let jobRouter = SSEStreamRouter()
        self.practiceJobRouter = jobRouter
        self.practiceJobSession = URLSession(
            configuration: Self.streamingConfiguration(
                streamingTimeout: environment.practiceJobIdleTimeout,
                wholeStream: environment.practiceJobIdleTimeout * 5,
                protocolClasses: config.protocolClasses,
                proxy: config.connectionProxyDictionary
            ),
            delegate: jobRouter,
            delegateQueue: nil
        )
        // Start watching the path now, so the first failure already knows
        // whether the device is online.
        NetworkPathMonitor.shared.start()
    }

    deinit {
        // A session keeps its delegate until it is invalidated. Streams still
        // running finish first.
        streamSession.finishTasksAndInvalidate()
        practiceJobSession.finishTasksAndInvalidate()
    }

    /// The streaming session's configuration: each stream's idle timeout
    /// (`streamingTimeout`, 60 s in production) and a whole-reply cap of four
    /// times that (240 s). The server lets a stream run up to 150 s; the cap
    /// must stay comfortably above that or a long, legitimate reply is cut
    /// off as `.timeout`. `wholeStream` sets another cap (practice jobs).
    static func streamingConfiguration(
        streamingTimeout: TimeInterval,
        wholeStream: TimeInterval? = nil,
        protocolClasses: [AnyClass]?,
        proxy: [AnyHashable: Any]?
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = streamingTimeout
        config.timeoutIntervalForResource = wholeStream ?? streamingTimeout * 4
        config.waitsForConnectivity = false
        // Disable response caching — SSE responses should never be cached,
        // and cache lookups can delay delivery.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Carry over any custom URLProtocol classes from the main session
        // configuration. This is how the test suite plumbs a
        // `StubURLProtocol` into the streaming path — set it once on the
        // APIClient's init and it reaches the streaming session too.
        if let protocolClasses, !protocolClasses.isEmpty {
            config.protocolClasses = protocolClasses + (config.protocolClasses ?? [])
        }
        if let proxy { config.connectionProxyDictionary = proxy }
        return config
    }

    // MARK: - Permission to send

    /// Thrown before a request is built while `sessionIdentity` isn't
    /// permitted: nothing reaches the server without a current agreement, or
    /// behind the under-13 stop. `.cancelled`, so no screen shows an error.
    func requirePermission() throws {
        guard sessionIdentity.isPermitted else { throw APIError.cancelled }
    }

    /// Told once, on the main actor, when a chat reply's `safety` says the
    /// student is under 13. Whichever chat it was (a lesson, a sheet, one the
    /// student already left): by the time this runs, `sessionIdentity`
    /// refuses IDs and requests.
    public func onStatedUnder13(_ handler: @escaping @MainActor @Sendable (_ needsSupport: Bool) -> Void) {
        under13Handler.withLock { $0 = handler }
    }

    /// Called where the frame is read, before the chat sees it: nothing can
    /// slip out between the two.
    func noteUnder13(in event: ChatStreamEvent?) {
        switch event {
        case .safety(let found)?: noteUnder13(found)
        case .complete(let response)?:
            if let kind = response.safety { noteUnder13(SafetyNotice(kind: kind)) }
        default: return
        }
    }

    /// The same said outside chat, in a practice topic or a typed answer:
    /// `{error: "under_13"}`, or the crisis answer with `under13: true`.
    private func noteUnder13(inError data: Data) {
        guard let body = Self.errorBody(from: data) else { return }
        if body.isCrisis {
            noteUnder13(SafetyNotice(kind: .crisis, under13: body.under13))
        } else if body.error == SafetyNotice.Kind.under13.rawValue {
            noteUnder13(SafetyNotice(kind: .under13))
        }
    }

    private func noteUnder13(_ notice: SafetyNotice) {
        guard notice.saysUnder13 else { return }
        sessionIdentity.forbid()
        guard let handler = under13Handler.withLock({ $0 }) else { return }
        Task { @MainActor in handler(notice.needsSupport) }
    }

    /// Cancel every request in flight on this client (the under-13 stop said
    /// in chat: a reply, a card or a practice set still on its way).
    public func cancelAllRequests() {
        for session in [urlSession, longRequestSession, streamSession, practiceJobSession] {
            session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        }
    }

    // Convenience accessors used by `APIClient+Chat`.
    var environmentBaseURL: URL { environment.baseURL }
    var streamingTimeout: TimeInterval { environment.streamingTimeout }

    // MARK: - Health

    /// Pings the backend's health endpoint. Returns `true` only if the
    /// backend reports `status: "ok"`.
    public func checkHealth() async -> Bool {
        do {
            let response: HealthResponse = try await send(
                method: "GET",
                path: "/api/health",
                body: Optional<Empty>.none
            )
            return response.status == "ok"
        } catch {
            return false
        }
    }

    // MARK: - Generic request

    /// Send a JSON request and decode the JSON response.
    ///
    /// `Body: Encodable` — pass `Optional<Empty>.none` for GET.
    /// `Response: Decodable` — the expected body shape.
    func send<Body: Encodable, Response: Decodable>(
        method: String,
        path: String,
        body: Body?,
        headers: [String: String] = [:],
        long: Bool = false,
        mapError: (@Sendable (_ statusCode: Int, _ data: Data) -> Error?)? = nil
    ) async throws -> Response {
        var request = try buildRequest(method: method, path: path)
        // A route the server may legitimately spend longer on than
        // `requestTimeout` (practice items: two model calls, up to 45 s)
        // runs on `longRequestSession`.
        if long { request.timeoutInterval = environment.longRequestTimeout }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        if let body {
            do {
                let encoder = JSONEncoder()
                request.httpBody = try encoder.encode(body)
            } catch {
                throw APIError.invalidRequest(reason: "Failed to encode body")
            }
        }

        return try await perform(request: request, session: long ? longRequestSession : urlSession, mapError: mapError)
    }

    // MARK: - Session id header

    /// The header that carries the session id on reads and erasures
    /// (`/api/session`, `/api/progress`, `/api/progression/me`). Never put
    /// the id in a URL: a path or query string can end up in an edge or
    /// proxy access log next to the caller's IP (retention audit
    /// 2026-12-16, finding 16). The server still takes the old URL forms
    /// from shipped builds.
    static let sessionIdHeader = "X-Session-Id"

    static func sessionHeaders(_ sessionId: String) -> [String: String] {
        [sessionIdHeader: sessionId]
    }

    // MARK: - Request construction

    private func buildRequest(method: String, path: String) throws -> URLRequest {
        try requirePermission()
        guard let url = URL(string: path, relativeTo: environment.baseURL)?.absoluteURL else {
            throw APIError.invalidRequest(reason: "Invalid URL: \(path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = environment.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "x-trace-id")

        return request
    }

    // MARK: - Perform

    private func perform<Response: Decodable>(
        request: URLRequest,
        session: URLSession,
        mapError: (@Sendable (Int, Data) -> Error?)? = nil
    ) async throws -> Response {
        let data: Data
        let response: URLResponse
        // How far the request got, so a timeout can tell a network that
        // never let us connect from a server that's slow to answer.
        let metrics = TaskMetricsRecorder()

        do {
            (data, response) = try await session.data(for: request, delegate: metrics)
        } catch let urlError as URLError {
            throw Self.mapURLError(urlError, pathSatisfied: pathSatisfied(), phase: metrics.phase)
        } catch is CancellationError {
            throw APIError.cancelled
        } catch {
            throw APIError.unknown(underlying: String(describing: error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.unknown(underlying: "Non-HTTP response")
        }

        // A route's own refusal codes (e.g. practice's 422 `cannot_generate`),
        // read before the shared mapping, which keeps only the status. A
        // crisis body still outranks everything (`validate`).
        if !(200...299).contains(http.statusCode) { noteUnder13(inError: data) }
        try Self.validate(statusCode: http.statusCode, data: data, mapError: mapError)
        if Self.isInterceptedPage(http, data: data) {
            throw APIError.unreachableOnThisNetwork
        }

        do {
            let decoder = JSONDecoder()
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.decoding(underlying: String(describing: error))
        }
    }

    // MARK: - Response validation
    //
    // `validate` and `mapURLError` are `public static` so sibling
    // networking layers in other packages can share the same status-code
    // → `APIError` mapping. Keeps error UX consistent across every
    // network call in the app.

    /// `validate` with a route's own refusals first.
    static func validate(statusCode: Int, data: Data, mapError: ((Int, Data) -> Error?)?) throws {
        if let mapError, !(200...299).contains(statusCode), errorBody(from: data)?.isCrisis != true,
           let mapped = mapError(statusCode, data) {
            throw mapped
        }
        try validate(statusCode: statusCode, data: data)
    }

    public static func validate(statusCode: Int, data: Data) throws {
        if (200...299).contains(statusCode) { return }
        // A crisis hand-off outranks the status: whatever the code, a body
        // that says the student may be in crisis is support, not an error.
        if let body = errorBody(from: data), body.isCrisis {
            throw APIError.crisisSupport(message: body.humanMessage ?? Self.crisisFallbackMessage)
        }
        switch statusCode {
        case 400:
            let body = errorBody(from: data)
            // server.js generateFromHistory: too little conversation for a
            // quiz. The student's next step is to chat more, not to resend.
            if body?.error == "insufficient_history" {
                throw APIError.conversationTooShort
            }
            throw APIError.invalidRequest(reason: body?.message)
        case 401, 403:
            // No student-facing route answers 401/403, and ours always carry
            // a machine code. A bare one is a school filter or proxy page.
            let body = errorBody(from: data)
            guard body?.error != nil || body?.code != nil else {
                throw APIError.unreachableOnThisNetwork
            }
            throw APIError.unauthorized
        case 413:
            // express's JSON body cap. Non-retryable — a retry re-sends the
            // same oversized payload.
            throw APIError.messageTooLong
        case 429:
            // `daily_limit` is the day's allowance, not the per-minute limiter:
            // it carries copy the student should read and must not be retried.
            let body = errorBody(from: data)
            if body?.error == ServerRefusalCode.dailyLimit.rawValue {
                throw APIError.quotaExceeded(
                    message: body?.humanMessage ?? Self.quotaFallbackMessage,
                    retryAfter: body?.retryAfterSec,
                    scope: body?.scope
                )
            }
            throw APIError.rateLimited(retryAfter: body?.retryAfterSec)
        case 503:
            // A refusal (spend cap, paused, busy, restarting) or any 503 the
            // server bothered to explain. Bare/HTML 503s from the proxy fall
            // through to the generic server error.
            if let body = errorBody(from: data) {
                let code = body.error ?? body.code
                let message = body.humanMessage
                if ServerRefusalCode.isRefusal(code) || message != nil {
                    throw APIError.serviceUnavailable(
                        code: code ?? "service_unavailable",
                        message: message ?? Self.unavailableFallbackMessage,
                        retryAfter: body.retryAfterSec
                    )
                }
            }
            throw APIError.server(status: statusCode)
        case 500...599:
            throw APIError.server(status: statusCode)
        default:
            throw APIError.unknown(underlying: "HTTP \(statusCode)")
        }
    }

    private static func errorBody(from data: Data) -> ErrorBody? {
        try? JSONDecoder().decode(ErrorBody.self, from: data)
    }

    // Used only when a refusal arrives without its human copy — the server
    // always sends one, so these are belt-and-braces.
    private static let quotaFallbackMessage =
        "You've reached today's usage limit. Mercurius will be ready again tomorrow."
    private static let unavailableFallbackMessage =
        "Mercurius is temporarily unavailable. Please try again soon."
    /// The server's CRISIS_COPY resources, for a crisis body that somehow
    /// arrives without its copy.
    static let crisisFallbackMessage = """
        You deserve real support right now.

        Call or text 988 — the Suicide & Crisis Lifeline (US, 24/7).
        Text HOME to 741741 — Crisis Text Line.

        If you might be in immediate danger, call 911. Please tell a trusted adult too, like a parent or school counselor.
        """

    /// A 2xx that isn't ours: an HTML page (a school filter's block page,
    /// a captive portal's sign-in, the end of a filter's redirect) where our
    /// JSON should be. Our API never answers a 2xx with HTML, and JSON never
    /// starts with `<`.
    static func isInterceptedPage(_ response: HTTPURLResponse, data: Data) -> Bool {
        guard (200...299).contains(response.statusCode) else { return false }
        let mime = response.mimeType?.lowercased()
        if mime == "text/html" || mime == "application/xhtml+xml" { return true }
        let firstByte = data.first { !Self.leadingSkippable.contains($0) }
        return firstByte == UInt8(ascii: "<")
    }

    /// Whitespace and the UTF-8 byte-order mark.
    private static let leadingSkippable: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF]

    /// `pathSatisfied` is the device's network path when the error arrived
    /// (`NetworkPathMonitor`); nil when unknown. A satisfied path turns the
    /// "can't reach the host" family into `.unreachableOnThisNetwork`: the
    /// phone is online, so "You're offline" would be wrong — the likely
    /// cause is a network (a school filter) that blocks or intercepts us.
    ///
    /// `phase` is how far the request got (`ConnectionPhase`). It splits a
    /// timeout (AUD-32): one that never connected is the network (or the
    /// device offline); one that connected but got no headers stays
    /// `.timeout`, since that can be a real server stall; one after the
    /// response started is a dropped connection.
    public static func mapURLError(
        _ error: URLError,
        pathSatisfied: Bool? = nil,
        phase: ConnectionPhase = .unknown
    ) -> APIError {
        if pathSatisfied == true, blockedOnNetworkCodes.contains(error.code) {
            return .unreachableOnThisNetwork
        }
        if error.code == .timedOut {
            switch (phase, pathSatisfied) {
            case (.connecting, true?): return .unreachableOnThisNetwork
            case (.connecting, false?): return .offline
            case (.receivingResponse, _): return .connectionLost
            default: return .timeout
            }
        }
        switch error.code {
        case .networkConnectionLost:
            return .connectionLost
        // The shapes a dead connection actually produces — no route, DNS
        // down, roaming off — not only the reachability verdict. Anything
        // here reads as "check your connection" to the student, and is
        // worth a retry.
        case .notConnectedToInternet, .dataNotAllowed,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff:
            return .offline
        case .timedOut:
            return .timeout
        case .cancelled:
            return .cancelled
        default:
            return .unknown(underlying: error.localizedDescription)
        }
    }

    /// Host, DNS and TLS failures: on a working path, the network is
    /// refusing or intercepting the connection to us.
    private static let blockedOnNetworkCodes: Set<URLError.Code> = [
        .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
        .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
    ]
}

// MARK: - Supporting types

struct Empty: Codable {}

/// The server's JSON error envelope. `error` is the machine code on every
/// route; `code` is accepted too because the SSE refusal frame spells it that
/// way. `message` and `reply` carry the same human copy — `reply` is the
/// legacy field older routes still populate.
struct ErrorBody: Decodable {
    let error: String?
    let code: String?
    let message: String?
    let scope: String?
    @LenientSeconds var retryAfterSec: TimeInterval?
    let reply: String?
    /// The server's crisis signal (`"crisis": true` on a helper route's
    /// crisis answer).
    @LenientFlag var crisis: Bool
    /// The student also said they are under 13.
    @LenientFlag var under13: Bool

    /// Whether this body is a crisis hand-off rather than an error.
    var isCrisis: Bool {
        crisis || error == "crisis" || code == "crisis"
    }

    /// The human copy, whichever field the route used.
    var humanMessage: String? {
        [message, reply]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

/// Shape of the /api/health response.
struct HealthResponse: Decodable {
    let status: String
    let timestamp: String?
}
