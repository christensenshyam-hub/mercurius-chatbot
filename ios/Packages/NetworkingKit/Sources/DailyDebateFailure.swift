import Foundation

/// Every way a Daily Debate request can fail, mapped from the server's status
/// and machine code (docs/daily-debate/API.md §3.5, §4, §5.4). The game
/// decides what to do from the case; the copy it shows is the server's
/// `message` where the server wrote one.
public enum DailyDebateFailure: Error, Equatable, Sendable {
    /// 404 `disabled`: the switch is off. Hide the feature.
    case disabled
    /// 404 `no_attempt`: no attempt for that number; `/start` first.
    case noAttempt
    /// 403 `consent_required` (web only; never expected from the app).
    case consentRequired
    /// 409 `not_live`: the number isn't today here, or a later one was
    /// already started. Refetch `/today`.
    case notLive(todayNumber: Int?)
    /// 409 `out_of_order`: resync from `attempt`.
    case outOfOrder(expectedRound: Int?, attempt: DailyDebateAttemptSummary?)
    /// 409 `in_flight`: that round is already being answered. Wait, resend.
    case inFlight(retryAfter: TimeInterval)
    /// 410 `closed`: a later puzzle started, so this one closed.
    case closed(attempt: DailyDebateAttemptSummary?)
    /// 503 `resting`: kill switch, a spend cap or the debate budget.
    /// `streakSafe` says whether today is streak-neutral for everyone.
    case resting(message: String, streakSafe: Bool)
    /// 503 `restarting`: a deploy. Resend after `retryAfter`.
    case restarting(retryAfter: TimeInterval)
    /// 503 `busy`: too many calls in flight. Resend after `retryAfter`.
    case busy(retryAfter: TimeInterval)
    /// 429 `round_limit`: this debate can't take more arguments today.
    case roundLimit(message: String)
    /// 429 `daily_limit`: a network allowance (debate bucket, new sessions).
    case dailyLimit(message: String)
    /// 429 `rate_limited`: the per-minute limiter.
    case rateLimited(retryAfter: TimeInterval?)
    /// 400: a bad body. Not the student's fault; never shown verbatim.
    case invalidRequest
    /// Anything below the route: offline, a timeout, a school filter, a 5xx.
    case transport(APIError)

    /// Used when an under-13 answer arrives without its copy, and for the
    /// game opened while the device's 7-day age block holds.
    public static let under13Fallback =
        "Mercurius is made for ages 13 and up, so it isn't the right app for you yet."

    /// The device has no connection (or this network blocks us).
    public var isOffline: Bool {
        switch self {
        case .transport(.offline), .transport(.unreachableOnThisNetwork): true
        default: false
        }
    }

    /// Resending the same request can succeed on its own after `autoRetryWait`
    /// (a timeout, a dropped connection, a double send, a deploy). Resends are
    /// safe: the server answers a finished round with its stored result.
    public var autoRetryWait: TimeInterval? {
        switch self {
        case .inFlight(let wait), .restarting(let wait): return min(max(wait, 1), 6)
        case .transport(.timeout), .transport(.connectionLost), .transport(.server): return 2
        default: return nil
        }
    }

    /// Whether a Retry button can help.
    public var isRetryable: Bool {
        switch self {
        case .disabled, .noAttempt, .consentRequired, .notLive, .closed, .resting, .roundLimit,
             .dailyLimit, .invalidRequest:
            return false
        case .outOfOrder, .inFlight, .restarting, .busy, .rateLimited:
            return true
        case .transport(let error):
            return error.isRetryable
        }
    }

    /// Calm, student-facing copy. The server's own words where it sent them.
    public var userMessage: String {
        switch self {
        case .disabled:
            return "Daily Debate isn't available right now."
        case .noAttempt, .outOfOrder:
            return "Your debate got out of step. Try again to pick up where you were."
        case .consentRequired:
            return "Agree to how Mercurius works first."
        case .notLive:
            return "That debate isn't open right now."
        case .closed:
            return "This debate closed when a later one started."
        case .resting(let message, _), .roundLimit(let message), .dailyLimit(let message):
            return message
        case .inFlight:
            return "Merc is still answering. Try again in a moment."
        case .restarting:
            return "Mercurius is restarting. Try again in a few seconds."
        case .busy:
            return "Merc is busy right now. Try again in a minute."
        case .rateLimited:
            return "Too many requests at once. Try again in a moment."
        case .invalidRequest:
            return "Something about that didn't go through. Try again."
        case .transport(.timeout):
            return "Merc took too long to answer. Try again: your argument is saved."
        case .transport(let error):
            return error.userFacingMessage
        }
    }

    // MARK: - Mapping

    /// The failure a non-2xx answer means. Bodies that aren't the debate's
    /// own refusals fall through to the app-wide mapping
    /// (`APIClient.validate`), so a school filter's page still reads as one.
    static func from(statusCode: Int, data: Data) -> DailyDebateFailure {
        let body = try? JSONDecoder().decode(Body.self, from: data)
        let code = body?.error ?? body?.code
        let message = body?.message.flatMap { $0.isEmpty ? nil : $0 }
        switch (statusCode, code) {
        case (404, "disabled"): return .disabled
        case (404, "no_attempt"): return .noAttempt
        case (403, "consent_required"): return .consentRequired
        case (409, "not_live"): return .notLive(todayNumber: body?.todayNumber)
        case (409, "out_of_order"): return .outOfOrder(expectedRound: body?.expectedRound, attempt: body?.attempt)
        case (409, "in_flight"): return .inFlight(retryAfter: body?.retryAfterSec ?? 3)
        case (410, "closed"): return .closed(attempt: body?.attempt)
        case (503, "resting"):
            return .resting(message: message ?? "Merc's resting, back soon.",
                            streakSafe: body?.streakSafe ?? false)
        case (503, "restarting"): return .restarting(retryAfter: body?.retryAfterSec ?? 5)
        case (503, "busy"): return .busy(retryAfter: body?.retryAfterSec ?? 60)
        case (429, "round_limit"):
            return .roundLimit(message: message
                ?? "This debate can't take any more arguments today. A new one starts tomorrow.")
        case (429, "daily_limit"):
            return .dailyLimit(message: message ?? "Today's Daily Debates on this network are used up.")
        case (429, _) where code != nil: return .rateLimited(retryAfter: body?.retryAfterSec)
        case (400, "invalid_session"), (400, "invalid_request"): return .invalidRequest
        default:
            do {
                try APIClient.validate(statusCode: statusCode, data: data)
                return .transport(.unknown(underlying: "HTTP \(statusCode)"))
            } catch let error as APIError {
                if case .invalidRequest = error { return .invalidRequest }
                return .transport(error)
            } catch {
                return .transport(.unknown(underlying: String(describing: error)))
            }
        }
    }

    private struct Body: Decodable {
        let error: String?
        let code: String?
        let message: String?
        let todayNumber: Int?
        let expectedRound: Int?
        let attempt: DailyDebateAttemptSummary?
        let streakSafe: Bool?
        @LenientSeconds var retryAfterSec: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case error, code, message, todayNumber, expectedRound, attempt, streakSafe, retryAfterSec
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            error = try? c.decodeIfPresent(String.self, forKey: .error)
            code = try? c.decodeIfPresent(String.self, forKey: .code)
            message = try? c.decodeIfPresent(String.self, forKey: .message)
            todayNumber = try? c.decodeIfPresent(Int.self, forKey: .todayNumber)
            expectedRound = try? c.decodeIfPresent(Int.self, forKey: .expectedRound)
            attempt = try? c.decodeIfPresent(DailyDebateAttemptSummary.self, forKey: .attempt)
            streakSafe = try? c.decodeIfPresent(Bool.self, forKey: .streakSafe)
            _retryAfterSec = (try? c.decodeIfPresent(LenientSeconds.self, forKey: .retryAfterSec))
                ?? LenientSeconds(wrappedValue: nil)
        }
    }
}
