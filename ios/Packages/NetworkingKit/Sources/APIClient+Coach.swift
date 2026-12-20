import Foundation

/// `GET /api/coach/config`: whether the server has Spec R2 coaching on
/// (`COACH_ENABLED`). Extra fields (`practice`) are ignored here.
public struct CoachConfig: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let version: Int?

    public init(enabled: Bool, version: Int? = 1) {
        self.enabled = enabled
        self.version = version
    }

    /// Only `enabled` must read: a `version` of the wrong type is dropped on
    /// its own, so a rollback (`enabled: false`) is never lost to a bad
    /// extra field (tests/fixtures/spec-r2/wire/pass4-config-cases.json).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? nil
    }

    public static let off = CoachConfig(enabled: false, version: nil)
}

/// "Retry question": one more try at a missing or malformed card, for an
/// answer that is still the newest. Answer retry is the ordinary Retry.
public protocol CoachRetrying: Sendable {
    /// The card, or nil when the server still has none for this answer.
    /// `retryToken` (from the `unavailable` frame) is preferred; the
    /// question and answer are the fallback when there is none.
    func retryCoachQuestion(sessionId: String, messageId: String, retryToken: String?, question: String,
                            answer: String) async throws -> CoachEvent?
}

extension APIClient {
    /// The coaching switch. No session id: the answer is the same for everyone.
    public func coachConfig() async throws -> CoachConfig {
        try await send(method: "GET", path: "/api/coach/config", body: Optional<Empty>.none)
    }
}

extension APIClient: CoachRetrying {
    /// `POST /api/coach/retry` (`followUp`: dollars, no chat turn). Sends
    /// the signed `retryToken` when it has one, else the question and answer
    /// capped to the route's limits.
    public func retryCoachQuestion(sessionId: String, messageId: String, retryToken: String?,
                                   question: String, answer: String) async throws -> CoachEvent? {
        let raw: CoachFrames.Raw = try await send(
            method: "POST", path: "/api/coach/retry",
            body: Self.coachRetryBody(sessionId: sessionId, messageId: messageId, retryToken: retryToken,
                                      question: question, answer: answer))
        return CoachFrames.coachEvent(from: raw)
    }

    struct CoachRetryBody: Encodable, Equatable {
        let sessionId: String
        let messageId: String
        let retryToken: String?
        let question: String?
        let answer: String?
    }

    static func coachRetryBody(sessionId: String, messageId: String, retryToken: String?,
                               question: String, answer: String) -> CoachRetryBody {
        if let retryToken, !retryToken.isEmpty {
            return CoachRetryBody(sessionId: sessionId, messageId: messageId, retryToken: retryToken,
                                  question: nil, answer: nil)
        }
        return CoachRetryBody(sessionId: sessionId, messageId: messageId, retryToken: nil,
                              question: String(question.prefix(2_000)), answer: String(answer.prefix(4_000)))
    }
}
