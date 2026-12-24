import Foundation

// Spec R2 Pass 2 practice wire types (docs/spec-r2/DESIGN.md §6,
// docs/spec-r2/API.md "Practice"). One fresh, independent item on a skill
// ("Practice this", "Try one on your own"), graded by the server's
// deterministic code. The grading key, the explanation and the hint are
// sealed inside `itemToken`: nothing in these types can show a solution
// before the student submits, and nothing here is ever logged.

/// Practice (feedback after each item) or test (feedback withheld until the
/// whole test is submitted; Pass 3).
public enum PracticeMode: String, Codable, Sendable, Equatable {
    case practice
    case test
}

/// How hard the fresh item should be. "Try a harder one" asks `challenge`.
public enum PracticeLevel: String, Codable, Sendable, Equatable {
    case intro
    case standard
    case challenge
}

/// What kind of answer an item takes.
public enum PracticeResponseType: String, Codable, Sendable, Equatable {
    /// One of three or four choices.
    case singleChoice = "single_choice"
    /// A number, with the item's unit when it has one.
    case numeric
}

/// `POST /api/practice/items` body. No chat history is sent or read: one
/// skill is enough for one useful question (spec §7, no "chat too short").
public struct PracticeItemsRequest: Encodable, Equatable, Sendable {
    public struct Skill: Encodable, Equatable, Sendable {
        public let version: Int
        public let subject: String
        public let topic: String
        public let skill: String
        public let objective: String
    }

    public struct Source: Encodable, Equatable, Sendable {
        public let q: String
    }

    public let sessionId: String
    public let skill: Skill
    public let mode: PracticeMode
    public let count: Int
    public let avoid: [String]?
    public let source: Source?
    public let level: PracticeLevel?

    /// The server's caps (`lib/schemas.js` `PracticeItemsRequest`).
    public static let maxCount = 5
    public static let maxAvoid = 5
    public static let maxSourceLength = 600
    public static let maxAvoidLength = 300
    public static let maxSkillFieldLength = 120
    public static let maxObjectiveLength = 300

    public init(sessionId: String, skill: CoachSkill, mode: PracticeMode = .practice, count: Int = 1,
                avoid: [String] = [], sourceQuestion: String? = nil, level: PracticeLevel? = nil) {
        func cap(_ text: String, _ limit: Int) -> String {
            // The server counts UTF-16 code units, not characters.
            text.trimmingCharacters(in: .whitespacesAndNewlines).cappedUTF16(limit)
        }
        self.sessionId = sessionId
        self.skill = Skill(version: 1,
                           subject: cap(skill.subject, Self.maxSkillFieldLength),
                           topic: cap(skill.topic, Self.maxSkillFieldLength),
                           skill: cap(skill.skill, Self.maxSkillFieldLength),
                           objective: cap(skill.objective, Self.maxObjectiveLength))
        self.mode = mode
        self.count = min(max(count, 1), Self.maxCount)
        let stems = avoid.map { cap($0, Self.maxAvoidLength) }.filter { !$0.isEmpty }
        self.avoid = stems.isEmpty ? nil : Array(stems.suffix(Self.maxAvoid))
        let q = sourceQuestion.map { cap($0, Self.maxSourceLength) }
        self.source = (q?.isEmpty == false) ? Source(q: q!) : nil
        self.level = level
    }
}

/// One practice item as the server sends it: the question and its choices,
/// never its key. `itemToken` is opaque to the app.
public struct PracticeItem: Equatable, Sendable, Identifiable, Codable {
    public let itemToken: String
    public let itemId: String
    /// Server-sealed: `practice` or `test`. Only the server's grade decides
    /// whether an attempt is independent (`PracticeGradeResult.eligible`).
    public let origin: String
    public let responseType: PracticeResponseType
    public let question: String
    /// Single choice only: three or four, ids unique.
    public let choices: [CoachChoice]
    /// Numeric only: the unit the answer is expected in, if any.
    public let unit: String?

    public var id: String { itemId }

    public init(itemToken: String, itemId: String, origin: String, responseType: PracticeResponseType,
                question: String, choices: [CoachChoice] = [], unit: String? = nil) {
        self.itemToken = itemToken
        self.itemId = itemId
        self.origin = origin
        self.responseType = responseType
        self.question = question
        self.choices = choices
        self.unit = unit
    }
}

/// `POST /api/practice/items` response, already validated: items the app
/// can't show are dropped, never patched.
public struct PracticeItemsResponse: Equatable, Sendable {
    public let items: [PracticeItem]
    /// Fewer valid items than asked for.
    public let short: Bool

    public init(items: [PracticeItem], short: Bool) {
        self.items = items
        self.short = short
    }
}

/// A practice route's own refusal, read from its body (the shared status
/// mapping keeps only `HTTP 422`). `POST /api/practice/items` answers 422
/// `invalid_result` (nothing valid this time, `retryable: true`) or
/// `cannot_generate` (the model says the skill can't be made into a
/// checkable exercise: another topic, not another try), or 504 `timeout`
/// (the model took too long; the shared mapping would call it a server
/// error: "The server hit an error").
public enum PracticeError: Error, Equatable, Sendable {
    case invalidResult(message: String?)
    case cannotGenerate(message: String?)
    case timedOut(message: String?)
    /// This server has no practice jobs (404 or 405 when one is asked for).
    case jobsUnsupported
    /// The job is gone: over a day old, erased, or never this session's.
    case jobNotFound

    static let unavailableCopy = "Practice isn't available right now."

    private struct Body: Decodable {
        let error: String?
        let message: String?
    }

    /// Nil for anything else: the shared mapping (`APIClient.validate`) applies.
    static func map(statusCode: Int, data: Data) -> PracticeError? {
        guard statusCode == 422 || statusCode == 504,
              let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        let message = body.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let copy = message?.isEmpty == false ? message : nil
        switch (statusCode, body.error) {
        case (422, "invalid_result"): return .invalidResult(message: copy)
        case (422, "cannot_generate"): return .cannotGenerate(message: copy)
        case (504, "timeout"): return .timedOut(message: copy)
        default: return nil
        }
    }
}

/// What the student answered.
public enum PracticeAnswer: Equatable, Sendable, Codable, Hashable {
    case choice(String)
    case text(String)

    /// The server's cap on a typed numeric answer.
    public static let textLimit = 40

    private enum CodingKeys: String, CodingKey { case choiceId, text }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .choice(let id): try container.encode(id, forKey: .choiceId)
        case .text(let text): try container.encode(text, forKey: .text)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try container.decodeIfPresent(String.self, forKey: .choiceId) {
            self = .choice(id)
        } else {
            self = .text(try container.decode(String.self, forKey: .text))
        }
    }
}

/// One graded submission (`POST /api/practice/grade`).
public struct PracticeSubmission: Encodable, Equatable, Sendable {
    public let itemToken: String
    /// Client-minted; reused when the same answer is sent again (a network
    /// retry, a double tap) so the server can dedupe it.
    public let submissionId: String
    public let response: PracticeAnswer
    /// A hint or coaching on this item came before the answer.
    public let hintsSeen: Bool
    /// The solution was shown before the answer.
    public let revealed: Bool

    public init(itemToken: String, submissionId: String, response: PracticeAnswer, hintsSeen: Bool = false,
                revealed: Bool = false) {
        self.itemToken = itemToken
        self.submissionId = submissionId
        self.response = response
        self.hintsSeen = hintsSeen
        self.revealed = revealed
    }
}

/// The server's grade for one submission. Deterministic code, no model
/// call. `unclear` (a missing unit, a number it can't read) is never a
/// grade and never a miss: the student is asked again.
public struct PracticeGradeResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case correct
        case incorrect
        /// Not graded. `reason` is the server's code (`missing_unit`,
        /// `unparseable`…), `message` its copy when it sent one.
        case unclear(reason: String?, message: String?)
        /// The server can't grade this item at all (a token it didn't seal
        /// for this session, or a stale one). Not a miss; the item is done.
        case invalid(message: String?)
    }

    public let submissionId: String
    public let itemId: String
    public let origin: String?
    public let outcome: Outcome
    /// Why a miss was a miss when the code knows (`wrong_unit`…).
    public let reason: String?
    /// The keyed answer as text, after grading only.
    public let solution: String?
    /// The worked explanation, after grading only.
    public let explanation: String?
    /// The server's own verdict on whether this counts as an independent
    /// attempt (`origin ∈ {practice,test}`, no hint, no reveal).
    public let eligible: Bool
    /// Code worked the answer out itself and the explanation agrees with it
    /// ("Checked"). A server that doesn't say so means no.
    public let checked: Bool
    /// The worked solution as code computed it, in short lines (only with
    /// `checked`).
    public let steps: [String]

    public init(submissionId: String, itemId: String, origin: String? = nil, outcome: Outcome,
                reason: String? = nil, solution: String? = nil, explanation: String? = nil,
                eligible: Bool = false, checked: Bool = false, steps: [String] = []) {
        self.submissionId = submissionId
        self.itemId = itemId
        self.origin = origin
        self.outcome = outcome
        self.reason = reason
        self.solution = solution
        self.explanation = explanation
        self.eligible = eligible
        self.checked = checked
        self.steps = steps
    }

    public var isGraded: Bool {
        switch outcome {
        case .correct, .incorrect: return true
        case .unclear, .invalid: return false
        }
    }
}

/// `POST /api/practice/feedback`: after a miss, one targeted Socratic
/// question about the first supported error, and the worked explanation for
/// when the student asks for it.
public struct PracticeFeedback: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        /// The question is waiting for the student.
        case open
        /// The exchange closed with a short synthesis.
        case finished
        /// The exchange closed with the worked explanation.
        case explained
    }

    /// One short sentence about the attempt ("Close: the setup is right, the
    /// ratio isn't.").
    public let verdict: String?
    /// The targeted question. Nil once the exchange is closed.
    public let question: String?
    public let choices: [CoachChoice]
    public let workedExplanation: String?
    /// Server-signed state for the next reply.
    public let token: String?
    public let status: Status
    public let turn: Int
    /// Merc rechecked and found the item's own key wrong: the item is
    /// excluded from scores and a replacement is offered (spec §7).
    public let invalidated: Bool
    /// `workedExplanation` was checked by code. The verdict and the question
    /// are Merc's own words and never are.
    public let checked: Bool
    /// As on a grade result.
    public let steps: [String]

    public init(verdict: String?, question: String?, choices: [CoachChoice] = [], workedExplanation: String?,
                token: String?, status: Status, turn: Int = 0, invalidated: Bool = false,
                checked: Bool = false, steps: [String] = []) {
        self.verdict = verdict
        self.question = question
        self.choices = choices
        self.workedExplanation = workedExplanation
        self.token = token
        self.status = status
        self.turn = turn
        self.invalidated = invalidated
        self.checked = checked
        self.steps = steps
    }
}

// MARK: - Lenient decoding

/// Practice payloads are validated on the device too, before anything is
/// drawn: an item that would show something wrong is dropped, never
/// repaired (spec §7 "Validate returned structure before rendering").
enum PracticeFrames {
    static let maxQuestionLength = 1_200
    static let maxLabelLength = 200
    static let maxUnitLength = 24

    struct RawItems: Decodable {
        /// One malformed item is dropped on its own, never the whole set.
        let items: [CoachFrames.Tolerant<RawItem>]?
        /// A mistyped flag reads as absent, never as a lost set (Pass 3).
        let short: CoachFrames.Tolerant<Bool>?
    }

    struct RawItem: Decodable {
        let itemToken: String?
        let itemId: String?
        let origin: String?
        let responseType: String?
        let question: String?
        let choices: [CoachFrames.RawChoice]?
        let unit: String?
        let genVersion: Int?
        /// Pass 3: which plan entry the item answers (plan requests only).
        let planIndex: Int?
    }

    static func items(_ raw: RawItems) -> PracticeItemsResponse {
        var seen = Set<String>()
        let items = (raw.items ?? []).compactMap(\.value).compactMap(item).filter { seen.insert($0.itemId).inserted }
        return PracticeItemsResponse(items: items, short: raw.short?.value ?? false)
    }

    /// Pass 3: a plan response, each item with the plan entry it answers.
    /// An item without a usable `planIndex` is dropped (never guessed onto
    /// an entry); a one-entry plan takes untagged items as the server does.
    static func planItems(_ raw: RawItems, entries: Int) -> PracticePlanResponse {
        var seen = Set<String>()
        var items: [PracticePlanResponse.Item] = []
        for rawItem in (raw.items ?? []).compactMap(\.value) {
            guard let item = item(rawItem), seen.insert(item.itemId).inserted else { continue }
            let index = rawItem.planIndex ?? (entries == 1 ? 0 : -1)
            guard (0..<entries).contains(index) else { continue }
            items.append(PracticePlanResponse.Item(planIndex: index, item: item))
        }
        return PracticePlanResponse(items: items, short: raw.short?.value ?? false)
    }

    static func item(_ raw: RawItem) -> PracticeItem? {
        guard raw.genVersion == nil || raw.genVersion == 1,
              let token = raw.itemToken, !token.isEmpty,
              let itemId = raw.itemId, !itemId.isEmpty,
              let type = raw.responseType.flatMap(PracticeResponseType.init(rawValue:)),
              let question = raw.question.map(clean), !question.isEmpty,
              question.count <= maxQuestionLength else { return nil }
        let origin = raw.origin.map(clean).flatMap { $0.isEmpty ? nil : $0 } ?? "practice"
        switch type {
        case .singleChoice:
            guard let rawChoices = raw.choices, (3...4).contains(rawChoices.count),
                  let choices = choices(rawChoices) else { return nil }
            return PracticeItem(itemToken: token, itemId: itemId, origin: origin, responseType: type,
                                question: question, choices: choices)
        case .numeric:
            let unit = raw.unit.map(clean).flatMap { $0.isEmpty ? nil : $0 }
            if let unit, unit.count > maxUnitLength { return nil }
            return PracticeItem(itemToken: token, itemId: itemId, origin: origin, responseType: type,
                                question: question, unit: unit)
        }
    }

    struct RawGrade: Decodable {
        /// A malformed result is dropped on its own (that answer is simply
        /// not graded yet; its retry keeps the submission id).
        let results: [CoachFrames.Tolerant<RawResult>]?
    }

    struct RawResult: Decodable {
        let submissionId: String?
        let itemId: String?
        let origin: String?
        let status: String?
        let correct: Bool?
        let reason: String?
        let message: String?
        let solution: Solution?
        let explanation: String?
        let eligible: Bool?
        let checked: CoachFrames.Tolerant<Bool>?
        let steps: CoachFrames.Tolerant<[String]>?
    }

    /// The keyed answer, as text. Servers may send a string, or an object
    /// with a label / value + unit.
    struct Solution: Decodable {
        let text: String?

        private struct Object: Decodable {
            let label: String?
            let text: String?
            let value: Double?
            let unit: String?
        }

        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let string = try? single.decode(String.self) {
                text = string
            } else if let number = try? single.decode(Double.self) {
                text = PracticeFrames.format(number)
            } else if let object = try? single.decode(Object.self) {
                if let label = object.label ?? object.text {
                    text = label
                } else if let value = object.value {
                    text = [PracticeFrames.format(value), object.unit].compactMap { $0 }.joined(separator: " ")
                } else {
                    text = nil
                }
            } else {
                text = nil
            }
        }
    }

    static func results(_ raw: RawGrade) -> [PracticeGradeResult] {
        (raw.results ?? []).compactMap(\.value).compactMap { result in
            guard let submissionId = result.submissionId, !submissionId.isEmpty else { return nil }
            let outcome: PracticeGradeResult.Outcome
            let graded: Bool
            if result.status == "invalid" {
                outcome = .invalid(message: result.message.map(clean))
                graded = false
            } else if result.status == "unclear" || result.correct == nil
                        || (result.status != nil && result.status != "graded") {
                // Only a "graded" result (or a status-less one from an older
                // server) is a grade; anything else is never invented into one.
                outcome = .unclear(reason: result.reason, message: result.message.map(clean))
                graded = false
            } else {
                outcome = result.correct == true ? .correct : .incorrect
                graded = true
            }
            return PracticeGradeResult(
                submissionId: submissionId, itemId: result.itemId ?? "", origin: result.origin,
                outcome: outcome, reason: result.reason,
                // Nothing about the key is kept from an answer that wasn't graded.
                solution: graded ? result.solution?.text.map(clean) : nil,
                explanation: graded ? result.explanation.map(clean) : nil,
                eligible: graded && result.eligible == true,
                checked: graded && result.checked?.value == true,
                steps: graded ? steps(result.steps?.value, checked: result.checked?.value) : [])
        }
    }

    /// Steps are code's own words, so they come only with `checked`.
    private static func steps(_ raw: [String]?, checked: Bool?) -> [String] {
        checked == true ? (raw ?? []).map(clean).filter { !$0.isEmpty } : []
    }

    struct RawFeedback: Decodable {
        let verdict: String?
        let question: String?
        let choices: [CoachFrames.RawChoice]?
        let workedExplanation: String?
        let token: String?
        let status: String?
        let turn: Int?
        let invalidated: Bool?
        let checked: CoachFrames.Tolerant<Bool>?
        let steps: CoachFrames.Tolerant<[String]>?
    }

    /// Nil when it can't be shown: the item's verdict and "See the worked
    /// explanation" still work without it.
    static func feedback(_ raw: RawFeedback) -> PracticeFeedback? {
        guard let status = raw.status.flatMap(PracticeFeedback.Status.init(rawValue:)) else { return nil }
        let question = raw.question.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        var choices: [CoachChoice] = []
        if let rawChoices = raw.choices, !rawChoices.isEmpty {
            guard (2...4).contains(rawChoices.count), let valid = Self.choices(rawChoices) else { return nil }
            choices = valid
        }
        if status == .open {
            // An open question needs words, and a token to answer it with.
            guard let question, question.count <= CoachFrames.maxPromptLength,
                  raw.token?.isEmpty == false else { return nil }
        }
        return PracticeFeedback(
            verdict: raw.verdict.map(clean).flatMap { $0.isEmpty ? nil : $0 },
            question: status == .open ? question : nil,
            choices: status == .open ? choices : [],
            workedExplanation: raw.workedExplanation.map(clean).flatMap { $0.isEmpty ? nil : $0 },
            token: status == .open ? raw.token : nil, status: status, turn: max(raw.turn ?? 0, 0),
            invalidated: status != .open && raw.invalidated == true,
            checked: raw.checked?.value == true, steps: steps(raw.steps?.value, checked: raw.checked?.value))
    }

    static func choices(_ raw: [CoachFrames.RawChoice]) -> [CoachChoice]? {
        var ids = Set<String>()
        var labels = Set<String>()
        var out: [CoachChoice] = []
        for choice in raw {
            guard let id = choice.id, !id.isEmpty, id != CoachChoice.unsureId,
                  let label = choice.label.map(clean), !label.isEmpty, label.count <= maxLabelLength,
                  ids.insert(id).inserted, labels.insert(label.lowercased()).inserted else { return nil }
            out.append(CoachChoice(id: id, label: label))
        }
        return out
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
