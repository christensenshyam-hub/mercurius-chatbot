import Foundation

/// Wire-format chat message. The role matches the server's contract:
/// `"user"` | `"assistant"`. Represented as a `String` in JSON rather than
/// an enum so unknown roles from the server don't fail decoding.
public struct ChatMessageDTO: Codable, Sendable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

/// The finished reply, as the stream's `complete` frame carries it.
public struct ChatResponse: Sendable, Equatable {
    public let reply: String
    public let mode: String
    public let streak: Int?
    /// Set by the server's curriculum path when the student demonstrated
    /// proficiency this turn (the stripped `[LESSON_COMPLETE]` marker). nil from
    /// older servers / non-curriculum turns → treated as "not complete".
    public let lessonComplete: Bool?
    /// `complete.safety` (`SafetyNotice`): the same kind as the turn's
    /// `safety` frame. Nil for nothing special and from an older server.
    public let safety: SafetyNotice.Kind?

    public init(
        reply: String,
        mode: String,
        streak: Int? = nil,
        lessonComplete: Bool? = nil,
        safety: SafetyNotice.Kind? = nil
    ) {
        self.reply = reply
        self.mode = mode
        self.streak = streak
        self.lessonComplete = lessonComplete
        self.safety = safety
    }
}

/// Events emitted by the SSE stream.
///
/// Mirrors the server's payload shape:
/// - `delta`: incremental text chunk
/// - `complete`: final reply with mode/streak/lessonComplete
/// - `error`: either a refusal (carries a `ServerRefusalCode`) or a
///   recoverable error reported mid-stream
/// - `status`: what the server is doing before any text comes
public enum ChatStreamEvent: Sendable, Equatable {
    /// A text chunk to append to the assistant message in progress.
    case delta(text: String)

    /// The server says what it is doing while no text is streaming.
    /// `ReplyStatus.checking`: a homework or writing reply is held back
    /// whole and checked before it is sent (it arrives in one piece).
    /// Purely informational: the reply still comes as `delta` + `complete`.
    case status(ReplyStatus)

    /// The stream finished and the server sent the final reply.
    case complete(ChatResponse)

    /// The server declined this turn before answering — quota, spend cap,
    /// paused, busy, restarting or the per-minute limit. `code` is a `ServerRefusalCode` raw value;
    /// `message` is the server's own student-facing copy; `retryAfter` is
    /// seconds until it is worth trying again, when the server says; `scope`
    /// is whose allowance it was, if the frame says (today's server leaves it
    /// out of the SSE frame). No more events will follow. `serverRefusal`
    /// turns it into copy and a Retry rule.
    case refusal(code: String, message: String, retryAfter: TimeInterval?, scope: String? = nil)

    /// The server reported an error. No more events will follow.
    case streamError(message: String)

    /// Spec R2: the answer text is complete (`answer_done`). Everything after
    /// it is the answer's card; the composer is usable again.
    case answerDone(AnswerDoneEvent)

    /// Spec R2: the answer's "Merc asks" card, or why there is none.
    case coach(CoachEvent)

    /// Spec R2: where a card reply moved the same card.
    case coachState(CoachStateEvent)

    /// Spec R2: the server refused a card reply without changing the
    /// exchange (`CoachRejectionCode`). No more events will follow.
    case coachRejected(code: String, message: String)

    /// `safety_v1`: what the server found in this turn (`SafetyNotice`).
    /// Comes before `coach` and `complete`.
    case safety(SafetyNotice)

    /// The refusal behind a `.refusal` event: its copy and Retry rule.
    public var serverRefusal: ServerRefusal? {
        guard case .refusal(let code, let message, let retryAfter, let scope) = self else { return nil }
        return ServerRefusal(code: code, message: message, retryAfter: retryAfter, scope: scope)
    }
}

/// A `status` frame's state. Unknown states are dropped at the parse
/// boundary, so a newer server's states never reach the UI.
public enum ReplyStatus: String, Sendable, Equatable {
    /// The reply is held back for the answer guard (`lib/holdBack.js`).
    case checking
}

/// Internal JSON shape of a single SSE payload. We decode it to this
/// first, then normalize into `ChatStreamEvent` at the parse boundary.
struct SSEPayload: Decodable {
    let type: String
    let text: String?
    // Fields below are only present on `complete`. The server also echoes
    // `sessionId` and web-widget-only flags; nothing reads them, so they are
    // left undeclared and skipped by the decoder.
    let reply: String?
    let mode: String?
    /// Only present on `status`.
    let state: String?
    let streak: Int?
    let lessonComplete: Bool?
    /// `SafetyNotice.Kind`, read leniently: a bad one never loses the reply.
    @LenientText var safety: String?
    // Only present on `error`. `code` and `retryAfterSec` arrive on refusal
    // frames; plain mid-stream errors carry just `error` (or a code outside
    // `ServerRefusalCode`).
    let error: String?
    let code: String?
    @LenientSeconds var retryAfterSec: TimeInterval?
    /// Whose allowance a refusal is about. Not in today's frame; read so a
    /// server that adds it is understood.
    let scope: String?
}

/// `retryAfterSec` however the server spells it: a number, a numeric string,
/// or nothing. A strict `Double` would make an otherwise-valid refusal frame
/// or error body undecodable over a quoted `"60"`, and the student would see
/// a generic decoding error instead of the server's own copy.
@propertyWrapper
struct LenientSeconds: Decodable, Equatable {
    var wrappedValue: TimeInterval?

    init(wrappedValue: TimeInterval?) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = Self.seconds(in: container)
    }

    private static func seconds(in container: SingleValueDecodingContainer) -> TimeInterval? {
        if let number = try? container.decode(Double.self), number.isFinite {
            return number
        }
        if let text = try? container.decode(String.self),
           let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite {
            return number
        }
        return nil
    }
}

extension KeyedDecodingContainer {
    /// Synthesized `Decodable` calls `decode`, not `decodeIfPresent`, for a
    /// wrapped property — an absent or `null` key must still yield nil.
    func decode(_ type: LenientSeconds.Type, forKey key: Key) throws -> LenientSeconds {
        try decodeIfPresent(type, forKey: key) ?? LenientSeconds(wrappedValue: nil)
    }
}
