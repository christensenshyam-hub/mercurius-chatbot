import Foundation

// Spec R2 "Merc asks" wire types (docs/spec-r2/DESIGN.md §3–§5,
// docs/spec-r2/API.md). Everything here is optional on the wire: a server
// without coaching never sends these frames, and a client that never
// declares `coach_v1` never receives them. The answer text never depends on
// any of it — a missing, late or malformed card leaves the answer as it is.

/// How an ordinary (server mode `socratic`) thread teaches.
///
/// - `answerFirst`: the answer and a short reason first, then one "Merc
///   asks" reasoning question (the Spec R2 default for new chats).
/// - `guideFirst`: today's question-first Socratic tutoring ("Guide me
///   first"). Threads saved before Spec R2 read as this.
public enum TutoringStyle: String, Sendable, Codable, CaseIterable, Equatable {
    case answerFirst = "answer_first"
    case guideFirst = "guide_first"

    /// What the app calls it, on every surface.
    public var displayName: String {
        switch self {
        case .answerFirst: return "Answer first"
        case .guideFirst: return "Guide me first"
        }
    }
}

/// An explicit request for direct help from the card's secondary actions.
/// Sent for one turn only; it never changes the thread's style.
public enum CoachDirective: String, Sendable, Codable, Equatable {
    case showSteps = "show_steps"
    case explainSimply = "explain_simply"
    case justAnswer = "just_answer"
    /// The app's "Explain more": asked-for depth, no card (server routes it
    /// direct, without the one-line brevity of `just_answer`).
    case explainMore = "explain_more"
}

/// One tappable choice on a card. "I'm not sure" is never one of these: the
/// client adds it (`CoachChoice.unsureId`).
public struct CoachChoice: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }

    /// The choice id the client sends for its own "I'm not sure".
    public static let unsureId = "unsure"
}

/// What kind of response a card invites.
public enum CoachCardKind: String, Codable, Equatable, Sendable {
    /// Two to four tappable choices (plus the client's "I'm not sure").
    case singleChoice = "single_choice"
    /// A short typed reply.
    case shortText = "short_text"
    /// Two interpretations to pick between, with reasoning typed or tapped.
    case twoInterpretations = "two_interpretations"
}

/// The skill a coached answer was about (spec §9 skill payload). Kept for the
/// study bank (Pass 3); never shown as a grade.
public struct CoachSkill: Codable, Equatable, Hashable, Sendable {
    public let subject: String
    public let topic: String
    public let skill: String
    public let objective: String

    public init(subject: String, topic: String, skill: String, objective: String) {
        self.subject = subject
        self.topic = topic
        self.skill = skill
        self.objective = objective
    }
}

/// What a card's question asks for (`card.itemType`).
public enum CoachItemType: String, Codable, Equatable, Sendable, CaseIterable {
    case numeric
    case procedural
    case concept
    case aiLiteracy = "ai_literacy"
}

/// The card itself, as a `coach` frame with `status: open` carries it.
public struct CoachCardPayload: Codable, Equatable, Sendable {
    public let cardId: String
    public let turn: Int
    public let kind: CoachCardKind
    public let prompt: String
    public let choices: [CoachChoice]
    /// Nil from an older server, on a card saved before, and for a type this
    /// app doesn't know.
    public let itemType: CoachItemType?

    public init(cardId: String, turn: Int, kind: CoachCardKind, prompt: String, choices: [CoachChoice],
                itemType: CoachItemType? = nil) {
        self.cardId = cardId
        self.turn = turn
        self.kind = kind
        self.prompt = prompt
        self.choices = choices
        self.itemType = itemType
    }
}

extension CoachItemType {
    /// "Show steps" is only for a question that has steps.
    public var offersSteps: Bool { self == .numeric || self == .procedural }
}

/// `coach_state.pick`: what one tap was. "I'm not sure" is never a wrong
/// answer.
public struct CoachPick: Codable, Equatable, Sendable {
    public enum Result: String, Codable, Equatable, Sendable {
        case correct
        case incorrect
        case unsure
    }

    public let choiceId: String
    public let result: Result

    public init(choiceId: String, result: Result) {
        self.choiceId = choiceId
        self.result = result
    }
}

/// `coach_state.resolution`: how a card ended, sent only once it is over
/// (docs/r2-fixes/CONTRACT-PASS2-3.md section 1).
public struct CoachResolution: Codable, Equatable, Sendable {
    public enum Resolver: String, Codable, Equatable, Sendable {
        case student
        /// Merc's help gave it away: "Merc explained this one".
        case merc
    }

    public enum Outcome: String, Codable, Equatable, Sendable {
        case correct
        case explained
    }

    /// One question's right option and the sentence that says why.
    public struct Answer: Codable, Equatable, Sendable {
        public let correctChoiceId: String
        public let correctLabel: String
        public let why: String

        public init(correctChoiceId: String, correctLabel: String, why: String) {
            self.correctChoiceId = correctChoiceId
            self.correctLabel = correctLabel
            self.why = why
        }
    }

    public let by: Resolver
    public let outcome: Outcome
    /// The question that was on screen when the card ended.
    public let answer: Answer
    /// Code worked `why` out itself. Anything else is "AI-written, not checked".
    public let checked: Bool
    /// Right at the first question, with no help.
    public let firstTry: Bool
    /// The first question's own answer, when the card ended on its second.
    public let first: Answer?

    public init(by: Resolver, outcome: Outcome, answer: Answer, checked: Bool = false, firstTry: Bool = false,
                first: Answer? = nil) {
        self.by = by
        self.outcome = outcome
        self.answer = answer
        self.checked = checked
        self.firstTry = firstTry
        self.first = first
    }
}

/// `{type:'answer_done', requestId, messageId}`: the answer text is complete.
/// The composer is fully usable from here; the card may still be on its way.
public struct AnswerDoneEvent: Equatable, Sendable {
    public let requestId: String?
    public let messageId: String?

    public init(requestId: String?, messageId: String?) {
        self.requestId = requestId
        self.messageId = messageId
    }
}

/// `{type:'coach', v:1, …}`: the answer's "Merc asks" card, or why there is
/// none.
public struct CoachEvent: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// A valid card.
        case open(CoachCardPayload)
        /// No card: none fits (a clarification, a greeting…), or it couldn't
        /// be written (`reason: dropped`). Nothing to show or say, and nothing
        /// to retry.
        case none
        /// Older servers: a card was expected but is missing, malformed or
        /// unsafe. The answer stays; a current request may offer "Retry
        /// question".
        case unavailable(reason: String)
    }

    public let requestId: String?
    public let messageId: String?
    public let status: Status
    public let skill: CoachSkill?
    /// Whether the server judged this answer eligible for the study bank.
    public let bankEligible: Bool
    /// The server-signed card state, sent back with a reply.
    public let token: String?
    /// With `unavailable`: the server-signed question and answer that
    /// "Retry question" sends back (`POST /api/coach/retry`).
    public let retryToken: String?
    /// With `none`: why, when the server says. Only "dropped" today (a card
    /// was due and couldn't be written).
    public let reason: String?

    public init(requestId: String?, messageId: String?, status: Status, skill: CoachSkill? = nil,
                bankEligible: Bool = false, token: String? = nil, retryToken: String? = nil, reason: String? = nil) {
        self.requestId = requestId
        self.messageId = messageId
        self.status = status
        self.skill = skill
        self.bankEligible = bankEligible
        self.token = token
        self.retryToken = retryToken
        self.reason = reason
    }
}

/// `{type:'coach_state', v:1, …}`: where a reply moved the SAME card. Never a
/// second card.
public struct CoachStateEvent: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        /// One more (simpler) question on the same card, `turn + 1`.
        case open
        /// The exchange closed with a short synthesis.
        case finished
        /// The exchange closed with a worked explanation.
        case explained
    }

    public let requestId: String?
    public let messageId: String?
    public let cardId: String
    public let turn: Int
    public let status: Status
    /// A new prompt for the next turn. Nil on `open`: the same question
    /// stays, answered in words (the follow-up reply above it says more).
    public let prompt: String?
    public let choices: [CoachChoice]?
    /// The next turn's kind when the server says (Pass 2); nil reads as
    /// "choices if there are any, else typed".
    public let kind: CoachCardKind?
    /// The skill a "Try one on your own" offer would practice (Pass 2).
    public let practiceOffer: CoachSkill?
    /// The student showed Merc's answer was wrong (spec §5.4): the card,
    /// its skill and anything derived from that answer no longer stand.
    /// Never a miss for the student.
    public let invalidated: Bool
    public let token: String?
    // R2 fixes pass 2; nil from an older server.
    /// 2: the card's second and last question.
    public let step: Int?
    /// The next question's type.
    public let itemType: CoachItemType?
    /// What the tap this state answers was.
    public let pick: CoachPick?
    /// Only once the card is over.
    public let resolution: CoachResolution?

    public init(requestId: String?, messageId: String?, cardId: String, turn: Int, status: Status,
                prompt: String? = nil, choices: [CoachChoice]? = nil, kind: CoachCardKind? = nil,
                practiceOffer: CoachSkill? = nil, invalidated: Bool = false, token: String? = nil,
                step: Int? = nil, itemType: CoachItemType? = nil, pick: CoachPick? = nil,
                resolution: CoachResolution? = nil) {
        self.requestId = requestId
        self.messageId = messageId
        self.cardId = cardId
        self.turn = turn
        self.status = status
        self.prompt = prompt
        self.choices = choices
        self.kind = kind
        self.practiceOffer = practiceOffer
        self.invalidated = invalidated
        self.token = token
        self.step = step
        self.itemType = itemType
        self.pick = pick
        self.resolution = resolution
    }
}

/// A card that is open while something else is asked: help inside it, or a
/// chat turn sent past it. The server closes it if its reply gives the
/// answer away.
public struct OpenCardPayload: Encodable, Equatable, Sendable {
    public let messageId: String
    public let cardId: String
    public let turn: Int
    public let token: String

    public init(messageId: String, cardId: String, turn: Int, token: String) {
        self.messageId = messageId
        self.cardId = cardId
        self.turn = turn
        self.token = token
    }
}

/// A reply to a card, sent as `ChatRequest.coach`. Exactly one of
/// `choiceId` / `text`.
public struct CoachReplyPayload: Encodable, Equatable, Sendable {
    public let messageId: String
    public let cardId: String
    public let turn: Int
    public let submissionId: String
    public let token: String
    public let choiceId: String?
    public let text: String?

    public init(messageId: String, cardId: String, turn: Int, submissionId: String, token: String,
                choiceId: String? = nil, text: String? = nil) {
        self.messageId = messageId
        self.cardId = cardId
        self.turn = turn
        self.submissionId = submissionId
        self.token = token
        self.choiceId = choiceId
        self.text = text
    }

    /// The server's cap on a typed reply.
    public static let textLimit = 500
}

/// What a chat request adds for coaching. `.none` sends exactly what a
/// build before Spec R2 sent.
public struct ChatRequestOptions: Equatable, Sendable {
    /// Client-minted id echoed on every frame of this request.
    public var requestId: String?
    /// Declare `coach_v1`: this build renders cards.
    public var coachCapable: Bool
    /// The thread's style (ordinary chat only).
    public var tutoring: TutoringStyle?
    /// One-turn direct help ("Show steps", "Explain simply").
    public var directive: CoachDirective?
    /// A reply to a card.
    public var coach: CoachReplyPayload?
    /// A card that was open when this was asked. Never with `coach`.
    public var openCard: OpenCardPayload?
    /// Declare `luna_v1` or `mars_v1`: the reply is shown as Luna's or Mars's.
    public var showsLuna = false
    public var showsMars = false

    public init(requestId: String? = nil, coachCapable: Bool = false, tutoring: TutoringStyle? = nil,
                directive: CoachDirective? = nil, coach: CoachReplyPayload? = nil,
                openCard: OpenCardPayload? = nil) {
        self.requestId = requestId
        self.coachCapable = coachCapable
        self.tutoring = tutoring
        self.directive = directive
        self.coach = coach
        self.openCard = openCard
    }

    public static let none = ChatRequestOptions()

    /// A fresh request id: a UUID, which matches the server's
    /// `^[A-Za-z0-9-]{8,64}$`.
    public static func newRequestId() -> String { UUID().uuidString }
}

/// SSE error codes for a card reply the server refused without changing the
/// exchange (`lib/coach/followup.js` `admitReply`).
public enum CoachRejectionCode: String, Sendable, CaseIterable {
    case invalid = "coach_invalid"
    case staleTurn = "stale_turn"
    case staleToken = "stale_token"
    case closed = "coach_closed"
    case duplicateSubmission = "duplicate_submission"
}

// MARK: - Lenient frame decoding

/// The coach frames are decoded on their own, never as part of
/// `SSEPayload`: a field of an unexpected type there would throw and abort
/// the stream — hiding the answer over a bad card. Here any problem becomes
/// "no card" or "card unavailable".
enum CoachFrames {
    static let supportedVersion = 1
    static let maxPromptLength = 400
    static let maxLabelLength = 120

    struct Raw: Decodable {
        let v: Int?
        let requestId: String?
        let messageId: String?
        let status: String?
        let reason: String?
        let card: RawCard?
        // Pass 3: the study-bank payload. A bad skill or flag loses only the
        // save (nothing is kept from that answer), never the card itself.
        let skill: Tolerant<RawSkill>?
        let bankEligible: Tolerant<Bool>?
        let token: String?
        let retryToken: String?
        // coach_state
        let cardId: String?
        let turn: Int?
        let prompt: String?
        let choices: [RawChoice]?
        // Pass 2 optional fields: a value of the wrong type reads as absent,
        // never as a reason to lose the whole state (malformed metadata).
        let kind: Tolerant<String>?
        let practiceOffer: Tolerant<RawOffer>?
        let invalidated: Tolerant<Bool>?
        let step: Tolerant<Int>?
        let itemType: Tolerant<String>?
        let pick: Tolerant<RawPick>?
        let resolution: Tolerant<RawResolution>?
    }

    struct RawPick: Decodable {
        let choiceId: String?
        let result: String?
    }

    struct RawAnswer: Decodable {
        let correctChoiceId: String?
        let correctLabel: String?
        let why: String?
    }

    struct RawResolution: Decodable {
        let by: String?
        let outcome: String?
        let correctChoiceId: String?
        let correctLabel: String?
        let why: String?
        let checked: Tolerant<Bool>?
        let firstTry: Tolerant<Bool>?
        let first: Tolerant<RawAnswer>?
    }

    /// An optional field whose bad value is dropped on its own.
    struct Tolerant<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Value.self)
        }
    }

    struct RawCard: Decodable {
        let cardId: String?
        let turn: Int?
        let kind: String?
        let prompt: String?
        let choices: [RawChoice]?
        let itemType: Tolerant<String>?
    }

    struct RawChoice: Decodable {
        let id: String?
        let label: String?
    }

    struct RawSkill: Decodable {
        let subject: String?
        let topic: String?
        let skill: String?
        let objective: String?
    }

    /// `practiceOffer`: `{skill: {…}}`, or the skill's fields directly.
    struct RawOffer: Decodable {
        let nested: RawSkill?
        let flat: RawSkill

        private enum CodingKeys: String, CodingKey { case skill, subject, topic, objective }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            nested = try? container.decodeIfPresent(RawSkill.self, forKey: .skill)
            flat = RawSkill(subject: try? container.decodeIfPresent(String.self, forKey: .subject),
                            topic: try? container.decodeIfPresent(String.self, forKey: .topic),
                            skill: try? container.decodeIfPresent(String.self, forKey: .skill),
                            objective: try? container.decodeIfPresent(String.self, forKey: .objective))
        }
    }

    private struct RawIds: Decodable {
        let requestId: String?
        let messageId: String?
    }

    static func answerDone(_ data: Data) -> ChatStreamEvent {
        let ids = try? JSONDecoder().decode(RawIds.self, from: data)
        return .answerDone(AnswerDoneEvent(requestId: ids?.requestId, messageId: ids?.messageId))
    }

    /// A `coach` frame. Nil (ignored) when its version or kind is one this
    /// build doesn't know; `.unavailable(malformed)` when it claims a card
    /// but the card can't be shown.
    static func coach(_ data: Data) -> ChatStreamEvent? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else {
            let ids = try? JSONDecoder().decode(RawIds.self, from: data)
            return .coach(CoachEvent(requestId: ids?.requestId, messageId: ids?.messageId,
                                     status: .unavailable(reason: "malformed")))
        }
        return coach(raw)
    }

    /// A decoded `coach` object (a frame, or the retry route's body).
    static func coach(_ raw: Raw) -> ChatStreamEvent? {
        guard raw.v == supportedVersion else { return nil }
        let skill = raw.skill?.value.flatMap(Self.skill)
        func event(_ status: CoachEvent.Status) -> ChatStreamEvent {
            .coach(CoachEvent(requestId: raw.requestId, messageId: raw.messageId, status: status,
                              skill: skill, bankEligible: raw.bankEligible?.value ?? false, token: raw.token,
                              retryToken: raw.retryToken, reason: status == .none ? raw.reason : nil))
        }
        switch raw.status {
        case "open":
            guard let card = raw.card else { return event(.unavailable(reason: "malformed")) }
            if let kind = card.kind, CoachCardKind(rawValue: kind) == nil { return nil }
            // No token, no way to reply: as good as no card.
            guard let payload = Self.card(card), raw.token?.isEmpty == false else {
                return event(.unavailable(reason: "malformed"))
            }
            return event(.open(payload))
        case "none":
            return event(.none)
        case "unavailable":
            return event(.unavailable(reason: raw.reason ?? "missing"))
        default:
            return nil
        }
    }

    /// A `coach_state` frame. Nil when it can't be trusted to move the card:
    /// the turn then simply ends and the client closes the card itself.
    static func coachState(_ data: Data) -> ChatStreamEvent? {
        (try? JSONDecoder().decode(Raw.self, from: data)).flatMap(coachState).map { .coachState($0) }
    }

    /// A decoded `coach_state` object (a frame, or the help route's body).
    static func coachState(_ raw: Raw) -> CoachStateEvent? {
        guard raw.v == supportedVersion,
              let cardId = raw.cardId, !cardId.isEmpty,
              let turn = raw.turn, turn >= 0,
              let status = raw.status.flatMap(CoachStateEvent.Status.init(rawValue:)) else { return nil }
        var prompt: String?
        var choices: [CoachChoice]?
        var kind: CoachCardKind?
        if status == .open {
            // Pass 1 servers keep the same question (no prompt); a new one
            // must be valid to replace it.
            if let rawPrompt = raw.prompt {
                let text = clean(rawPrompt)
                guard !text.isEmpty, text.count <= maxPromptLength else { return nil }
                prompt = text
            }
            if let rawChoices = raw.choices, !rawChoices.isEmpty {
                guard prompt != nil, let valid = Self.choices(rawChoices) else { return nil }
                choices = valid
            }
            // A kind this build knows, that fits the choices it came with;
            // an unknown kind is left to the choices (never a broken turn).
            if let rawKind = raw.kind?.value.flatMap(CoachCardKind.init(rawValue:)) {
                switch rawKind {
                case .singleChoice: kind = (choices?.count ?? 0) >= 2 ? rawKind : nil
                case .twoInterpretations: kind = choices?.count == 2 ? rawKind : nil
                case .shortText: kind = choices == nil ? rawKind : nil
                }
            }
            // An open next turn the student can't answer is no turn at all.
            guard raw.token?.isEmpty == false else { return nil }
        }
        // A practice offer only closes an exchange; an open turn has none,
        // and neither does an answer Merc got wrong.
        let invalidated = status != .open && raw.invalidated?.value == true
        let offer = status == .open || invalidated ? nil : raw.practiceOffer?.value.flatMap(Self.practiceOffer)
        return CoachStateEvent(
            requestId: raw.requestId, messageId: raw.messageId, cardId: cardId, turn: turn,
            status: status, prompt: prompt, choices: choices, kind: kind,
            practiceOffer: offer, invalidated: invalidated, token: raw.token,
            step: raw.step?.value.flatMap { $0 > 0 ? $0 : nil },
            itemType: status == .open ? raw.itemType?.value.flatMap(CoachItemType.init(rawValue:)) : nil,
            pick: raw.pick?.value.flatMap(Self.pick),
            resolution: status == .open || invalidated ? nil : raw.resolution?.value.flatMap(Self.resolution))
    }

    private static func pick(_ raw: RawPick) -> CoachPick? {
        guard let choiceId = raw.choiceId, !choiceId.isEmpty,
              let result = raw.result.flatMap(CoachPick.Result.init(rawValue:)) else { return nil }
        return CoachPick(choiceId: choiceId, result: result)
    }

    /// Nil unless it says who ended the card, how, and which option was right.
    private static func resolution(_ raw: RawResolution) -> CoachResolution? {
        guard let by = raw.by.flatMap(CoachResolution.Resolver.init(rawValue:)),
              let outcome = raw.outcome.flatMap(CoachResolution.Outcome.init(rawValue:)),
              let answer = answer(RawAnswer(correctChoiceId: raw.correctChoiceId, correctLabel: raw.correctLabel,
                                            why: raw.why)) else { return nil }
        return CoachResolution(by: by, outcome: outcome, answer: answer, checked: raw.checked?.value ?? false,
                               firstTry: raw.firstTry?.value ?? false, first: raw.first?.value.flatMap(Self.answer))
    }

    private static func answer(_ raw: RawAnswer) -> CoachResolution.Answer? {
        guard let id = raw.correctChoiceId, !id.isEmpty, let label = raw.correctLabel.map(clean), !label.isEmpty
        else { return nil }
        return CoachResolution.Answer(correctChoiceId: id, correctLabel: label, why: raw.why.map(clean) ?? "")
    }

    /// A `coach` object as a `CoachEvent` (`POST /api/coach/retry`).
    static func coachEvent(from raw: Raw) -> CoachEvent? {
        guard case .coach(let event)? = coach(raw) else { return nil }
        return event
    }

    private static func card(_ raw: RawCard) -> CoachCardPayload? {
        guard let cardId = raw.cardId, !cardId.isEmpty,
              let kind = raw.kind.flatMap(CoachCardKind.init(rawValue:)),
              let prompt = raw.prompt.map(clean), !prompt.isEmpty, prompt.count <= maxPromptLength else { return nil }
        let turn = raw.turn ?? 0
        guard turn >= 0 else { return nil }
        let rawChoices = raw.choices ?? []
        let choices: [CoachChoice]
        switch kind {
        case .singleChoice:
            guard (2...4).contains(rawChoices.count), let valid = Self.choices(rawChoices) else { return nil }
            choices = valid
        case .twoInterpretations:
            guard rawChoices.count == 2, let valid = Self.choices(rawChoices) else { return nil }
            choices = valid
        case .shortText:
            guard rawChoices.isEmpty || Self.choices(rawChoices) != nil else { return nil }
            choices = []
        }
        return CoachCardPayload(cardId: cardId, turn: turn, kind: kind, prompt: prompt, choices: choices,
                                itemType: raw.itemType?.value.flatMap(CoachItemType.init(rawValue:)))
    }

    /// Ids unique and never the client's own "unsure"; labels present,
    /// short and distinct.
    private static func choices(_ raw: [RawChoice]) -> [CoachChoice]? {
        var ids = Set<String>()
        var labels = Set<String>()
        var out: [CoachChoice] = []
        for choice in raw {
            guard let id = choice.id, !id.isEmpty, id != CoachChoice.unsureId,
                  let label = choice.label.map(clean), !label.isEmpty, label.count <= maxLabelLength,
                  ids.insert(id).inserted, labels.insert(label.lowercased()).inserted else { return nil }
            out.append(CoachChoice(id: id, label: label))
        }
        return out.count >= 2 ? out : nil
    }

    /// `{skill: {subject, topic, skill, objective}}` or the same fields
    /// flat on the offer.
    private static func practiceOffer(_ raw: RawOffer) -> CoachSkill? {
        raw.nested.flatMap(skill) ?? skill(raw.flat)
    }

    static func skill(_ raw: RawSkill) -> CoachSkill? {
        guard let subject = raw.subject.map(clean), !subject.isEmpty,
              let topic = raw.topic.map(clean), let skill = raw.skill.map(clean),
              let objective = raw.objective.map(clean) else { return nil }
        return CoachSkill(subject: subject, topic: topic, skill: skill, objective: objective)
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
