import Foundation

// Help inside an open card (docs/r2-fixes/CONTRACT-PASS2-3.md section 1).
// It posts no message and saves no bubble: the text belongs to the card.

/// What the student asked for.
public enum CoachHelpKind: String, Codable, Equatable, Sendable, CaseIterable {
    case showSteps = "show_steps"
    case explainSimply = "explain_simply"
    case explainMore = "explain_more"
}

/// The help, and where it left the card: open on the same question with a
/// new token, or closed because the help gave the answer away.
public struct CoachHelpReply: Equatable, Sendable {
    public let text: String
    public let checked: Bool
    public let resolved: Bool
    public let state: CoachStateEvent

    public init(text: String, checked: Bool = false, resolved: Bool, state: CoachStateEvent) {
        self.text = text
        self.checked = checked
        self.resolved = resolved
        self.state = state
    }
}

/// Why there is no help. Limits, no connection and crisis support are
/// `APIError`s, as on every route.
public enum CoachHelpError: Error, Equatable, Sendable {
    /// A server from before this route (404, 405).
    case unsupported
    /// This question has no steps to show.
    case notForThisCard
    /// The server doesn't take this card any more: which refusal, and its
    /// words for the student.
    case cardOver(CoachRejectionCode?, message: String?)
    /// Merc couldn't write it this time.
    case failed(message: String?)

    static func map(statusCode: Int, data: Data) -> CoachHelpError? {
        struct Body: Decodable {
            let error: String?
            let message: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        switch statusCode {
        case 404, 405: return .unsupported
        case 400 where body?.error == "not_for_this_card": return .notForThisCard
        case 409: return .cardOver(body?.error.flatMap(CoachRejectionCode.init(rawValue:)), message: body?.message)
        case 422, 502, 504: return .failed(message: body?.message)
        default: return nil
        }
    }
}

public protocol CoachHelping: Sendable {
    func coachHelp(sessionId: String, requestId: String, card: OpenCardPayload,
                   kind: CoachHelpKind) async throws -> CoachHelpReply
}

extension APIClient: CoachHelping {
    struct CoachHelpBody: Encodable, Equatable {
        let sessionId: String
        let requestId: String
        let coach: OpenCardPayload
        let kind: CoachHelpKind
    }

    struct RawCoachHelp: Decodable {
        let text: String?
        let checked: CoachFrames.Tolerant<Bool>?
        let resolved: CoachFrames.Tolerant<Bool>?
        let state: CoachFrames.Raw?

        private enum CodingKeys: String, CodingKey {
            case text, checked, resolved
            case state = "coach_state"
        }
    }

    public func coachHelp(sessionId: String, requestId: String, card: OpenCardPayload,
                          kind: CoachHelpKind) async throws -> CoachHelpReply {
        let raw: RawCoachHelp = try await send(
            method: "POST", path: "/api/coach/help",
            body: CoachHelpBody(sessionId: sessionId, requestId: requestId, coach: card, kind: kind), long: true,
            mapError: { CoachHelpError.map(statusCode: $0, data: $1) })
        guard let reply = Self.coachHelpReply(raw) else { throw CoachHelpError.failed(message: nil) }
        return reply
    }

    /// Nil without words, or without a state that says where the card is.
    static func coachHelpReply(_ raw: RawCoachHelp) -> CoachHelpReply? {
        let text = raw.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, let state = raw.state.flatMap({ CoachFrames.coachState($0) }) else { return nil }
        return CoachHelpReply(text: text, checked: raw.checked?.value ?? false,
                              resolved: raw.resolved?.value ?? (state.status != .open), state: state)
    }
}
