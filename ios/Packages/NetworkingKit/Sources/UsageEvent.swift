import Foundation

/// Content-free usage events (R2 fixes, section 9 item 5). The wire shape is
/// in docs/r2-fixes/EVENTS.md; `APIClient.sendEvents` is the request.
///
/// Every detail is one of the small enums below, so there is nowhere to put
/// a message, subject, skill, name, photo, grade, id or time: a String
/// payload doesn't compile. `UsageEventTests` also reads every encoded event.
///
/// Not `CoachTelemetry`: that one stays in the device log.
public enum UsageEvent: Hashable, Sendable {
    /// Recorded when consent is given, once per install. Nothing is recorded
    /// before that.
    case firstOpen
    /// With the first question, practice or review of a week: how many weeks
    /// since `firstOpen`. The weekly table is made of these, so nothing has
    /// to say which student sent what.
    case activeWeek(since: WeeksSince)
    case onboardingStep(OnboardingStep)
    case questionSent(input: QuestionInput, mode: Mode)
    /// From tapping send to the first visible words.
    case answerShown(latency: Latency)
    case cardShown
    case cardAnswered(CardResult)
    case cardFailed
    case commit(Commit)
    case practiceStarted
    case practiceFinished
    case practiceFailed
    case skillSaved
    case testDateSet
    case reviewShown
    case reviewDone
    case reminder(ReminderChoice)

    /// Whole weeks (Monday to Sunday, UTC) since the week of `firstOpen`.
    public enum WeeksSince: String, CaseIterable, Sendable {
        case w0 = "0", w1 = "1", w2 = "2", w3 = "3", w4 = "4", w5 = "5", w6 = "6", w7 = "7", w8 = "8"
        case w9 = "9", w10 = "10", w11 = "11", w12 = "12"
        case over12 = "over_12"
        /// Agreed before events existed: there was no `firstOpen`.
        case beforeEvents = "before_events"

        public init(weeks: Int) {
            self = weeks > 12 ? .over12 : WeeksSince(rawValue: String(max(weeks, 0))) ?? .w0
        }
    }

    /// Only steps after the student agrees: earlier ones can't be recorded.
    public enum OnboardingStep: String, CaseIterable, Sendable {
        case agreed, finished
    }

    public enum QuestionInput: String, CaseIterable, Sendable {
        case typed, photo
    }

    public enum Mode: String, CaseIterable, Sendable {
        case ask, guide, debate, discussion
    }

    public enum Latency: String, CaseIterable, Sendable {
        case under2s = "under_2s"
        case from2to5s = "2_5s"
        case from5to10s = "5_10s"
        case from10to20s = "10_20s"
        case from20to45s = "20_45s"
        case over45s = "over_45s"

        public init(seconds: Double) {
            switch seconds {
            case ..<2: self = .under2s
            case ..<5: self = .from2to5s
            case ..<10: self = .from5to10s
            case ..<20: self = .from10to20s
            case ..<45: self = .from20to45s
            default: self = .over45s
            }
        }
    }

    public enum CardResult: String, CaseIterable, Sendable {
        case right, wrong
        case notSure = "not_sure"
    }

    /// The commit-first line: shown, which button, or left without a tap.
    public enum Commit: String, CaseIterable, Sendable {
        case shown
        case haveAnswer = "have_answer"
        case quickGuess = "quick_guess"
        case noIdea = "no_idea"
        case abandoned
    }

    public enum ReminderChoice: String, CaseIterable, Sendable {
        case allowed, declined
    }

    public enum Name: String, CaseIterable, Sendable {
        case firstOpen = "first_open"
        case activeWeek = "active_week"
        case onboardingStep = "onboarding_step"
        case questionSent = "question_sent"
        case answerShown = "answer_shown"
        case cardShown = "card_shown"
        case cardAnswered = "card_answered"
        case cardFailed = "card_failed"
        case commit
        case practiceStarted = "practice_started"
        case practiceFinished = "practice_finished"
        case practiceFailed = "practice_failed"
        case skillSaved = "skill_saved"
        case testDateSet = "test_date_set"
        case reviewShown = "review_shown"
        case reviewDone = "review_done"
        case reminder
    }

    enum Key: String, CodingKey, CaseIterable {
        case event = "e"
        case since, step, input, mode, latency, result, choice
    }

    public var name: Name {
        switch self {
        case .firstOpen: return .firstOpen
        case .activeWeek: return .activeWeek
        case .onboardingStep: return .onboardingStep
        case .questionSent: return .questionSent
        case .answerShown: return .answerShown
        case .cardShown: return .cardShown
        case .cardAnswered: return .cardAnswered
        case .cardFailed: return .cardFailed
        case .commit: return .commit
        case .practiceStarted: return .practiceStarted
        case .practiceFinished: return .practiceFinished
        case .practiceFailed: return .practiceFailed
        case .skillSaved: return .skillSaved
        case .testDateSet: return .testDateSet
        case .reviewShown: return .reviewShown
        case .reviewDone: return .reviewDone
        case .reminder: return .reminder
        }
    }

    /// Every event there can be: 51 of them.
    public static let all: [UsageEvent] = {
        var all: [UsageEvent] = [.firstOpen, .cardShown, .cardFailed, .practiceStarted, .practiceFinished,
                                 .practiceFailed, .skillSaved, .testDateSet, .reviewShown, .reviewDone]
        all += WeeksSince.allCases.map { .activeWeek(since: $0) }
        all += OnboardingStep.allCases.map(UsageEvent.onboardingStep)
        for input in QuestionInput.allCases {
            all += Mode.allCases.map { .questionSent(input: input, mode: $0) }
        }
        all += Latency.allCases.map { .answerShown(latency: $0) }
        all += CardResult.allCases.map(UsageEvent.cardAnswered)
        all += Commit.allCases.map(UsageEvent.commit)
        all += ReminderChoice.allCases.map(UsageEvent.reminder)
        return all
    }()
}

extension UsageEvent: Encodable {
    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Key.self)
        /// The only way a detail gets in: a case of a fixed list.
        func put<Value: RawRepresentable & CaseIterable>(_ value: Value, _ key: Key) throws where Value.RawValue == String {
            try fields.encode(value.rawValue, forKey: key)
        }
        try put(name, .event)
        switch self {
        case .activeWeek(let since): try put(since, .since)
        case .onboardingStep(let step): try put(step, .step)
        case .questionSent(let input, let mode):
            try put(input, .input)
            try put(mode, .mode)
        case .answerShown(let latency): try put(latency, .latency)
        case .cardAnswered(let result): try put(result, .result)
        case .commit(let choice): try put(choice, .choice)
        case .reminder(let choice): try put(choice, .choice)
        case .firstOpen, .cardShown, .cardFailed, .practiceStarted, .practiceFinished, .practiceFailed,
             .skillSaved, .testDateSet, .reviewShown, .reviewDone: break
        }
    }
}

/// The body of one POST /api/events.
public struct UsageEventBatch: Encodable, Equatable, Sendable {
    public static let version = 1
    public static let maxEvents = 50

    public let events: [UsageEvent]

    enum CodingKeys: String, CodingKey { case version = "v", events }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.version, forKey: .version)
        try container.encode(events, forKey: .events)
    }

    public func body() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

/// Whether anything may be recorded or sent. All four must hold; an age the
/// app doesn't know counts as under 13.
public struct UsageEventPolicy: Equatable, Sendable {
    public enum AgeBand: Sendable { case unknown, under13, teen, adult }

    public var flagOn: Bool
    public var consented: Bool
    public var ageBand: AgeBand
    /// The student's own switch.
    public var switchedOn: Bool

    public init(flagOn: Bool, consented: Bool, ageBand: AgeBand, switchedOn: Bool) {
        self.flagOn = flagOn
        self.consented = consented
        self.ageBand = ageBand
        self.switchedOn = switchedOn
    }

    public var allows: Bool {
        flagOn && consented && switchedOn && (ageBand == .teen || ageBand == .adult)
    }
}

/// Events waiting to be sent. In memory only, so an event that was never
/// sent is gone when the app closes. Any call under a policy that doesn't
/// allow events empties it. Full, it drops the oldest.
public struct UsageEventQueue: Equatable, Sendable {
    public static let limit = 200

    public private(set) var waiting: [UsageEvent] = []

    public init() {}

    public mutating func record(_ event: UsageEvent, policy: UsageEventPolicy) {
        guard policy.allows else { return clear() }
        waiting.append(event)
        trim()
    }

    /// Takes the next batch out. Nil when there is nothing to send.
    public mutating func nextBatch(policy: UsageEventPolicy) -> UsageEventBatch? {
        guard policy.allows else {
            clear()
            return nil
        }
        guard !waiting.isEmpty else { return nil }
        let batch = UsageEventBatch(events: Array(waiting.prefix(UsageEventBatch.maxEvents)))
        waiting.removeFirst(batch.events.count)
        return batch
    }

    /// Puts a batch back at the front, only when the server certainly didn't
    /// store it (offline, 429, 503). After a timeout, let it go: a missing
    /// event is better than one counted twice.
    public mutating func restore(_ batch: UsageEventBatch, policy: UsageEventPolicy) {
        guard policy.allows else { return clear() }
        waiting.insert(contentsOf: batch.events, at: 0)
        trim()
    }

    /// The off switch, "Delete my data" and a changed age band.
    public mutating func clear() { waiting.removeAll() }

    private mutating func trim() {
        if waiting.count > Self.limit { waiting.removeFirst(waiting.count - Self.limit) }
    }
}
