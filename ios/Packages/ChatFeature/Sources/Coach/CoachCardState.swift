import Foundation
import NetworkingKit

/// One answer's "Merc asks" card and where its coaching sequence stands
/// (Spec R2 §5.3–§5.5, docs/spec-r2/DESIGN.md §5). Pure value type: every
/// transition is a method here and unit-tested (`CoachCardStateTests`); the
/// view model only decides WHEN to call them.
///
/// The card belongs to the answer above it. A conversation has at most one
/// active sequence (`ChatViewModel.activeCoachMessageId`); every other card
/// is readable but inert until the student explicitly reactivates it.
public struct CoachCardState: Equatable, Sendable, Codable {
    public enum Status: String, Equatable, Sendable, Codable {
        /// The answer is done; its card is on its way. Nothing blocks.
        case pending
        /// Live: a tap or a typed reply answers it.
        case open
        /// The student's reply is on its way. A second tap is ignored.
        case awaitingReply
        /// The exchange closed with a short synthesis.
        case finished
        /// The exchange closed with a worked explanation.
        case explained
        /// The student asked something new while it was live.
        case released
        /// The student tapped "Move on".
        case dismissed
        /// It arrived after the student had already moved on: shown
        /// collapsed, live again only through an explicit tap.
        case inactive
        /// A card was expected but is missing or malformed.
        case unavailable
    }

    /// A reply the student sent (or is sending) on the current turn. Its id
    /// is reused when the same reply is retried, so the server can dedupe it.
    public struct Submission: Equatable, Sendable, Codable {
        public let id: String
        public let turn: Int
        public let choiceId: String?
        public let text: String?
    }

    public private(set) var status: Status
    /// Nil while pending or unavailable.
    public private(set) var card: CoachCardPayload?
    /// The server-signed state sent back with a reply.
    public private(set) var token: String?
    /// Replies the server accepted on this card.
    public private(set) var replies: Int
    public private(set) var submission: Submission?
    public private(set) var skill: CoachSkill?
    public private(set) var bankEligible: Bool
    /// The skill a finished exchange offers to practice (Pass 2).
    public private(set) var practiceOffer: CoachSkill?
    public private(set) var unavailableReason: String?
    /// With `unavailable`: what "Retry question" sends back.
    public private(set) var retryToken: String?

    init(status: Status, card: CoachCardPayload? = nil, token: String? = nil, replies: Int = 0,
         submission: Submission? = nil, skill: CoachSkill? = nil, bankEligible: Bool = false,
         practiceOffer: CoachSkill? = nil, unavailableReason: String? = nil, retryToken: String? = nil) {
        self.status = status
        self.card = card
        self.token = token
        self.replies = replies
        self.submission = submission
        self.skill = skill
        self.bankEligible = bankEligible
        self.practiceOffer = practiceOffer
        self.unavailableReason = unavailableReason
        self.retryToken = retryToken
    }

    /// The answer is done and a card is expected.
    public static let pending = CoachCardState(status: .pending)

    // MARK: - Reading

    /// Pending, open or awaiting a reply: the card still has something
    /// going on, so the thread's own follow-up chips stay out of its way.
    public var isLive: Bool {
        status == .pending || status == .open || status == .awaitingReply
    }

    /// Shown collapsed, one tap from live again.
    public var isSetAside: Bool {
        (status == .released || status == .dismissed || status == .inactive) && card != nil && token != nil
    }

    /// The exchange is over (finished or explained).
    public var isClosed: Bool { status == .finished || status == .explained }

    /// The choice the student picked on the current turn, while its reply
    /// is on its way.
    public var pendingChoiceId: String? {
        status == .awaitingReply ? submission?.choiceId : nil
    }

    // MARK: - Transitions

    /// The `coach` frame arrived. `isCurrent`: its request is still the
    /// newest and nothing released the card meanwhile. Returns the new state,
    /// or nil when there is no card to keep (`status: none`, or a
    /// duplicate-free nothing).
    public func receiving(_ event: CoachEvent, isCurrent: Bool) -> CoachCardState? {
        switch event.status {
        case .none:
            // No card is part of the answer, not a failure.
            return status == .pending || status == .released ? nil : self
        case .unavailable(let reason):
            guard status == .pending || status == .released else { return self }
            return CoachCardState(status: .unavailable, unavailableReason: reason, retryToken: event.retryToken)
        case .open(let payload):
            // A repeated frame for a card already here changes nothing.
            if let card, card.cardId == payload.cardId { return self }
            guard status == .pending || status == .released || status == .unavailable else { return self }
            let live = isCurrent && status != .released
            return CoachCardState(status: live ? .open : .inactive, card: payload, token: event.token,
                                  skill: event.skill, bankEligible: event.bankEligible)
        }
    }

    /// Start a reply. Nil (nothing to send) unless the card is open and
    /// signed — so a second tap while one is on its way is a no-op.
    /// `serverMessageId` is the answer's id from the server.
    public mutating func beginReply(serverMessageId: String, choiceId: String?, text: String?,
                                    submissionId: String) -> CoachReplyPayload? {
        guard status == .open, let card, let token,
              (choiceId == nil) != (text == nil) else { return nil }
        if let choiceId, choiceId != CoachChoice.unsureId,
           !card.choices.contains(where: { $0.id == choiceId }) { return nil }
        let trimmed = text.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(CoachReplyPayload.textLimit)) }
        if let trimmed, trimmed.isEmpty { return nil }
        // The same reply retried on the same turn keeps its id.
        let id: String
        if let previous = submission, previous.turn == card.turn,
           previous.choiceId == choiceId, previous.text == trimmed {
            id = previous.id
        } else {
            id = submissionId
        }
        submission = Submission(id: id, turn: card.turn, choiceId: choiceId, text: trimmed)
        status = .awaitingReply
        return CoachReplyPayload(messageId: serverMessageId, cardId: card.cardId, turn: card.turn,
                                 submissionId: id, token: token, choiceId: choiceId, text: trimmed)
    }

    /// The reply never got an answer (network, refusal): the card is open
    /// again, keeping the submission so a retry reuses its id.
    public mutating func replyFailed() {
        guard status == .awaitingReply else { return }
        status = .open
    }

    /// The reply is going out again (Retry).
    public mutating func replyResent() {
        guard status == .open, submission != nil else { return }
        status = .awaitingReply
    }

    /// The server moved this card (`coach_state`). Stale or foreign states
    /// change nothing; the same turn never applies twice.
    public mutating func apply(_ event: CoachStateEvent) {
        guard let card, card.cardId == event.cardId, status == .awaitingReply || status == .open else { return }
        switch event.status {
        case .open:
            guard event.turn > card.turn else { return }
            // A new prompt brings its own choices (or none: typed). No new
            // prompt: the same question stays, answered in words now — the
            // follow-up reply above the card says what Merc wants next.
            let choices = event.prompt == nil ? [] : (event.choices ?? [])
            let kind: CoachCardKind = choices.isEmpty ? .shortText : .singleChoice
            self.card = CoachCardPayload(cardId: card.cardId, turn: event.turn, kind: kind,
                                         prompt: event.prompt ?? card.prompt, choices: choices)
            status = .open
        case .finished, .explained:
            guard event.turn >= card.turn else { return }
            status = event.status == .finished ? .finished : .explained
            practiceOffer = event.practiceOffer
        }
        if let token = event.token { self.token = token }
        replies += 1
        submission = nil
    }

    /// The reply's turn ended without the server moving the card (an older
    /// server, or a malformed outcome): the exchange is over, quietly.
    public mutating func replyEnded() {
        guard status == .awaitingReply else { return }
        status = .finished
        submission = nil
    }

    /// The server refused the reply without changing the exchange (stale
    /// turn, closed, duplicate): close the card rather than offer a reply
    /// that can't land.
    public mutating func replyRejected() {
        guard status == .awaitingReply || status == .open else { return }
        status = .finished
        submission = nil
    }

    /// The student asked a new question: the card stays readable, inert.
    /// A reply still on its way is released too (it can't be left looking
    /// "Sent" forever).
    public mutating func release() {
        switch status {
        case .pending, .open, .awaitingReply: status = .released
        default: break
        }
    }

    /// "Move on".
    public mutating func dismiss() {
        guard status == .open else { return }
        status = .dismissed
    }

    /// An explicit tap on a set-aside card makes it live again.
    public mutating func reactivate() {
        guard isSetAside else { return }
        status = .open
        submission = nil
    }

    /// The pending card's stream ended without its `coach` frame.
    public func endingWithoutCard(reason: String) -> CoachCardState? {
        switch status {
        case .pending: return CoachCardState(status: .unavailable, unavailableReason: reason)
        case .released: return nil
        default: return self
        }
    }

    /// The `complete` frame arrived: a card still pending will never come
    /// (an older server that sent `answer_done` but no `coach`).
    public func completing() -> CoachCardState? {
        switch status {
        case .pending: return nil
        case .released where card == nil: return nil
        default: return self
        }
    }

    /// How a saved card comes back after a relaunch: without rerunning
    /// anything. A reply that never landed is open again; a card that never
    /// came (or failed) leaves nothing.
    public func restored() -> CoachCardState? {
        switch status {
        case .pending, .unavailable: return nil
        case .awaitingReply:
            var copy = self
            copy.status = .open
            return copy
        case .released where card == nil: return nil
        default: return self
        }
    }
}

/// Which card a student turn answered (`MessageMeta.coachReply`). Marks the
/// turn as a card reply: it never counts toward achievements, streak badges,
/// the Deep Diver count or the Quiz-me chip.
public struct CoachReplyRef: Equatable, Sendable, Codable {
    public let cardId: String
    public let turn: Int
    public let choiceId: String?

    public init(cardId: String, turn: Int, choiceId: String?) {
        self.cardId = cardId
        self.turn = turn
        self.choiceId = choiceId
    }
}

/// What a message stores besides its text (`StoredMessage.meta`), as
/// versioned JSON. A version this build doesn't know reads as no meta, so a
/// newer build's data never breaks an older one.
struct MessageMeta: Equatable, Codable {
    static let version = 1

    var v: Int = MessageMeta.version
    var serverMessageId: String?
    var coach: CoachCardState?
    var coachReply: CoachReplyRef?

    var isEmpty: Bool { serverMessageId == nil && coach == nil && coachReply == nil }

    static func decode(_ data: Data?) -> MessageMeta? {
        guard let data, let meta = try? JSONDecoder().decode(MessageMeta.self, from: data),
              meta.v == version else { return nil }
        return meta
    }

    func encoded() -> Data? {
        isEmpty ? nil : try? JSONEncoder().encode(self)
    }
}

/// Whether a short composer message reads as an answer to the open card
/// rather than a new question (Spec R2 §5.5). Deliberately conservative: it
/// only ever puts the "Replying to Merc's question" label up, which the
/// student can flip with one tap, and the server never marks an unclear
/// reply wrong.
enum CoachReplyClassifier {
    static let maxLength = 40

    private static let questionStarts: [String] = [
        "what", "how", "why", "when", "where", "who", "which", "solve", "find", "calculate",
        "compute", "explain", "define", "can ", "could", "would", "should", "is ", "are ",
        "does", "do ", "help", "differentiate", "integrate", "simplify", "evaluate", "write",
        "tell", "show", "give", "factor", "graph", "convert", "new question", "next",
    ]

    static func looksLikeReply(_ draft: String) -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maxLength, !text.contains("\n"),
              !text.hasSuffix("?"), !text.contains("=") else { return false }
        let lower = text.lowercased()
        // "Just show me the steps", "let me figure it out", "thanks": the
        // server routes these itself (direct help, guided, no card), so they
        // go as a new turn, never as the card's answer (spec §5.6).
        guard !CoachIntent.isTurnOfItsOwn(text) else { return false }
        return !questionStarts.contains { lower.hasPrefix($0) }
    }
}
