import Foundation

/// Identifies which Mercurius backend the client talks to.
///
/// Keeps staging and production cleanly separable. The production URL is
/// hard-coded because it is a public, non-secret value. Staging is
/// configurable so contributors can run against a local server.
public struct APIEnvironment: Sendable {
    public let baseURL: URL
    public let requestTimeout: TimeInterval
    public let streamingTimeout: TimeInterval
    /// How long a request the server may legitimately work on for longer
    /// than `requestTimeout`, sending nothing meanwhile, is given (practice
    /// items: up to 45 s on the server, lib/practice/routes
    /// ITEMS_TOTAL_MS). Such requests run on their own URLSession
    /// (`APIClient.longRequestSession`) whose idle timeout is this and
    /// whose whole-request cap is twice this, so no shorter session-wide
    /// limit can cut them off first.
    public let longRequestTimeout: TimeInterval

    public init(baseURL: URL, requestTimeout: TimeInterval = 30, streamingTimeout: TimeInterval = 60,
                longRequestTimeout: TimeInterval = 55) {
        self.baseURL = baseURL
        self.requestTimeout = requestTimeout
        self.streamingTimeout = streamingTimeout
        self.longRequestTimeout = longRequestTimeout
    }

    /// Production deployment on Railway.
    public static let production = APIEnvironment(
        baseURL: URL(string: "https://mercurius-chatbot-production.up.railway.app")!
    )

    /// Local dev server.
    public static let local = APIEnvironment(
        baseURL: URL(string: "http://localhost:3000")!
    )
}
