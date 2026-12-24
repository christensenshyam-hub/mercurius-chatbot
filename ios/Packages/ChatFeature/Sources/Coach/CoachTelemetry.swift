import Foundation
import NetworkingKit
import OSLog

/// Spec R2 §10 pilot events (DESIGN §9). Local only: there is no telemetry
/// pipeline and none is added. Events go to the device log (Console.app,
/// subsystem `com.mayoailiteracy.mercurius`, category `coachPilot`) and to an
/// in-memory list a test or a DEBUG build can read (`CoachTelemetry.recent`).
/// The founders count a pilot from the manual worksheet
/// (`docs/spec-r2/launch/`), never from a server.
///
/// What an event may carry: its name and a few fields from a fixed allowlist
/// of keys and values (`CoachTelemetry.allowedValues`, enforced by
/// `sanitized`): enums such as `mode=ask` and small counts. Never a prompt,
/// answer, subject, skill name, photo, grade, message id or any identifier;
/// no install id, no fingerprint. Dedupe keys (message, card, submission ids)
/// stay in memory for this run and are never written anywhere.
///
/// "Automatic rendering is never evidence of participation" (spec §10):
/// `card_displayed` only says a valid card arrived; participation is
/// `first_coach_reply`. An ignored card records nothing (no failure event).
public enum CoachTelemetryEvent: String, CaseIterable, Sendable {
    /// The first question this install ever asked in free chat (once).
    case firstQuestion = "first_question"
    /// An answer to a question finished streaming (non-empty).
    case answerRendered = "answer_rendered"
    /// An answer that the server routed to coaching (a card was due:
    /// `coach` frame `open` or `unavailable`, or a card stream that died).
    case eligibleAnswer = "eligible_answer"
    /// A valid "Merc asks" card arrived for an eligible answer.
    case cardDisplayed = "card_displayed"
    /// The student's first reply to a card (a tap, "I'm not sure", typed).
    case firstCoachReply = "first_coach_reply"
    /// Each reply to a card, on either of its two questions. "I'm not sure"
    /// is `reply=unsure`, never folded into a miss (and no event says right
    /// or wrong).
    case cardReply = "card_reply"
    /// The card's exchange closed (`finished` or `explained`).
    case exchangeFinished = "exchange_finished"
    /// An explicit "Move on" on a card.
    case dismissed
    /// A question sent in free chat (every one, the first included).
    case newQuestion = "new_question"
    /// Independent practice opened (a practice sheet or a Study session).
    case practiceStarted = "practice_started"
    /// A graded first attempt the server counts as independent.
    case independentSubmission = "independent_submission"
    /// A Study session reached its results.
    case quizCompleted = "quiz_completed"
    /// The app opened on a later calendar day than the last session, after
    /// a first question.
    case returnSession = "return_session"
    /// The commit line showed over an answer already on its way
    /// (`CommitPrompt`), one of its buttons was tapped, or the student sent
    /// something else, left the chat or stopped instead.
    case commitShown = "commit_shown"
    case commitTapped = "commit_tapped"
    case commitAbandoned = "commit_abandoned"
}

/// One recorded event.
public struct CoachTelemetryRecord: Equatable, Sendable {
    public let event: CoachTelemetryEvent
    public let fields: [String: String]

    public init(event: CoachTelemetryEvent, fields: [String: String]) {
        self.event = event
        self.fields = fields
    }
}

/// Where events go besides the in-memory list.
public protocol CoachTelemetrySink: Sendable {
    func write(_ record: CoachTelemetryRecord)
}

/// The device log only. Nothing leaves the device.
public struct OSLogCoachTelemetrySink: CoachTelemetrySink {
    private let log = Logger(subsystem: "com.mayoailiteracy.mercurius", category: "coachPilot")

    public init() {}

    public func write(_ record: CoachTelemetryRecord) {
        let line = record.fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        log.info("\(record.event.rawValue, privacy: .public) \(line, privacy: .public)")
    }
}

/// The local recorder. One per app run (`AppEnvironment`); the chat, the
/// practice sheet and Study write to it.
@MainActor
public final class CoachTelemetry {
    /// Calendar days (start-of-day timestamps, local time), the only things
    /// kept across launches: no ids. Cleared by "Delete my data".
    public static let firstQuestionDayKey = "com.mayoailiteracy.mercurius.coach.pilot.firstQuestionDay"
    public static let lastSessionDayKey = "com.mayoailiteracy.mercurius.coach.pilot.lastSessionDay"
    public static let allKeys = [firstQuestionDayKey, lastSessionDayKey]

    /// The in-memory list keeps the newest this many events.
    static let recentLimit = 200
    /// Dedupe keys remembered for this run (oldest forgotten first).
    static let dedupeLimit = 4000
    /// `return_session`'s day index is capped here.
    static let maxDayIndex = 99

    private let defaults: UserDefaults
    private let sink: CoachTelemetrySink?
    private let calendar: Calendar
    var now: () -> Date

    /// The newest events of this run, oldest first.
    public private(set) var recent: [CoachTelemetryRecord] = []
    private var seen: Set<String> = []
    private var seenOrder: [String] = []
    /// Set by AppFeature: where the content-free usage events go
    /// (CoachTelemetry+Usage.swift), and what forgets them with the rest.
    public var onUsage: (@MainActor (UsageEvent) -> Void)?
    public var onReset: (@MainActor () -> Void)?

    public init(defaults: UserDefaults, sink: CoachTelemetrySink? = OSLogCoachTelemetrySink(),
                calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.sink = sink
        self.calendar = calendar
        self.now = now
    }

    /// How many of `event` this run recorded (tests, the DEBUG worksheet).
    public func count(_ event: CoachTelemetryEvent) -> Int {
        recent.reduce(0) { $0 + ($1.event == event ? 1 : 0) }
    }

    /// Record `event`. With `once`, only the first record for that key in
    /// this run counts (retries, replayed frames, a second tap, a relaunch
    /// of the same screen). False when it was a duplicate.
    @discardableResult
    public func record(_ event: CoachTelemetryEvent, once key: String? = nil,
                       _ fields: [String: String] = [:]) -> Bool {
        if let key, !isFirst("\(event.rawValue)|\(key)") { return false }
        let record = CoachTelemetryRecord(event: event, fields: Self.sanitized(fields))
        recent.append(record)
        if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
        sink?.write(record)
        if let usage = Self.usage(for: event, record.fields) { onUsage?(usage) }
        return true
    }

    /// Whether this dedupe key is new in this run.
    func isFirst(_ key: String) -> Bool {
        guard seen.insert(key).inserted else { return false }
        seenOrder.append(key)
        if seenOrder.count > Self.dedupeLimit { seen.remove(seenOrder.removeFirst()) }
        return true
    }

    /// Every field an event may carry and the values it may take. A key that
    /// is not listed, or a value that is not in its list, is dropped, so a
    /// careless call site can't log a subject, a skill, a grade word or any
    /// text (spec §10): "chemistry" or "incorrect" never reaches the log.
    /// `nil` = a small count (1–2 digits; `return_session` caps `day` at 99).
    nonisolated static let allowedValues: [String: Set<String>?] = [
        "mode": ["ask", "guide", "socratic", "debate", "discussion"],
        "photo": yesNo, "card_live": yesNo, "active": yesNo, "retried": yesNo,
        "resumed": yesNo, "within_week": yesNo, "invalidated": yesNo,
        "card": ["expected", "none", "shown", "unavailable", "missing"],
        "reply": ["choice", "unsure", "typed"],
        "outcome": ["finished", "explained"],
        "by": ["student", "merc"], "step": ["1", "2"],
        "source": ["practice_this", "try_on_your_own", "study", "review", "quick_review", "test", "topic"],
        "kind": ["quick_review", "test", "topic"],
        "origin": ["practice", "test"],
        "commit": ["have_answer", "quick_guess", "no_idea"],
        "turns": nil, "day": nil, "size": nil,
    ]
    nonisolated private static let yesNo: Set<String>? = ["yes", "no"]

    /// Only allowlisted keys with allowlisted values (or small counts) survive.
    nonisolated static func sanitized(_ fields: [String: String]) -> [String: String] {
        fields.filter { isAllowed(key: $0.key, value: $0.value) }
    }

    nonisolated static func isAllowed(key: String, value: String) -> Bool {
        guard let entry = allowedValues[key] else { return false }
        if let values = entry { return values.contains(value) }
        return (1...2).contains(value.utf8.count) && value.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    // MARK: - Questions and sessions

    /// A question sent in free chat: `new_question`, and `first_question`
    /// the first time ever on this install. `cardWasLive`: a card was open
    /// or on its way when the student moved on (that is not a failure).
    public func questionAsked(mode: String, hasPhoto: Bool, cardWasLive: Bool) {
        let today = startOfToday()
        if defaults.object(forKey: Self.firstQuestionDayKey) == nil {
            defaults.set(today, forKey: Self.firstQuestionDayKey)
            // Today's session is the first one, not a return.
            defaults.set(today, forKey: Self.lastSessionDayKey)
            record(.firstQuestion, ["mode": mode, "photo": hasPhoto ? "yes" : "no"])
        }
        record(.newQuestion, ["mode": mode, "photo": hasPhoto ? "yes" : "no",
                              "card_live": cardWasLive ? "yes" : "no"])
    }

    /// The app became active. A later calendar day than the last session
    /// (after a first question) is a `return_session` with its day index
    /// since the first question, so true day-7 retention (`day=7`) and any
    /// return within a week (`within_week=yes`) can be told apart.
    public func sessionBegan() {
        guard let first = defaults.object(forKey: Self.firstQuestionDayKey) as? Double else { return }
        let today = startOfToday()
        let last = defaults.object(forKey: Self.lastSessionDayKey) as? Double ?? first
        guard today > last else { return }
        defaults.set(today, forKey: Self.lastSessionDayKey)
        let days = dayIndex(from: first, to: today)
        guard days > 0 else { return }
        record(.returnSession, ["day": String(min(days, Self.maxDayIndex)),
                                "within_week": days <= 7 ? "yes" : "no"])
    }

    /// "Delete my data": the stored days, this run's dedupe keys and list.
    public func reset() {
        for key in Self.allKeys { defaults.removeObject(forKey: key) }
        seen.removeAll()
        seenOrder.removeAll()
        recent.removeAll()
        onReset?()
    }

    private func startOfToday() -> Double {
        calendar.startOfDay(for: now()).timeIntervalSince1970
    }

    private func dayIndex(from first: Double, to today: Double) -> Int {
        let start = Date(timeIntervalSince1970: first)
        let end = Date(timeIntervalSince1970: today)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
