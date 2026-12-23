import Foundation
import Observation
import NetworkingKit

/// What starts a practice screen: one skill, and (for "Practice this") the
/// question the student asked, so the fresh item is on the same skill but
/// never the same problem (spec §7).
public struct PracticeLaunch: Identifiable, Equatable, Sendable {
    public enum Source: String, Equatable, Sendable, Codable {
        /// "Practice this" on a live "Merc asks" card.
        case practiceThis = "practice_this"
        /// "Try one on your own" at the end of a coaching exchange.
        case tryOnYourOwn = "try_on_your_own"
        /// Pass 3: one skill from Study or Progress ("Practice this skill").
        case study
        /// A review that is due (Study's "Ready for review").
        case review
    }

    public let id: UUID
    public let skill: CoachSkill
    /// The student's own question, for context only (≤ 600 characters on
    /// the wire). Never shown in the item.
    public let sourceQuestion: String?
    public let source: Source
    /// The local id of the answer whose card started it (Pass 3: the study
    /// bank links cached items to it, so deleting the chat invalidates them).
    public let sourceMessageId: UUID?
    /// The local conversation that answer belongs to, so deleting the chat
    /// removes the bank's link to it (spec §6).
    public let sourceConversationId: UUID?

    public init(id: UUID = UUID(), skill: CoachSkill, sourceQuestion: String?, source: Source,
                sourceMessageId: UUID? = nil, sourceConversationId: UUID? = nil) {
        self.id = id
        self.skill = skill
        self.sourceQuestion = sourceQuestion
        self.source = source
        self.sourceMessageId = sourceMessageId
        self.sourceConversationId = sourceConversationId
    }
}

/// One practice item and everything the student has done with it. Pure
/// value type: every transition is a method here, unit-tested in
/// `PracticeItemStateTests`; `PracticeSessionModel` decides when.
///
/// The order the spec asks for (§7 "Carry the teaching method into
/// review"): the student submits first; a miss is recorded once, gets a
/// brief verdict and ONE targeted question automatically; the worked
/// explanation is there on request; the student can move on at any point.
public struct PracticeItemState: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        /// Waiting for the student's first answer.
        case answering
        /// The answer is with the server.
        case grading
        /// The server couldn't grade it (a missing unit, a number it
        /// couldn't read). Not a miss: the student answers again.
        case unclear(String)
        /// Graded. Final for this item.
        case graded(PracticeGradeResult)
        /// The server can't grade this item (expired, not this session's).
        /// Never a miss; the screen offers a new problem.
        case invalid(String)
    }

    /// The targeted question after a miss (`POST /api/practice/feedback`).
    public struct Feedback: Equatable, Sendable {
        public var verdict: String?
        public var question: String?
        public var choices: [CoachChoice]
        public var status: PracticeFeedback.Status
        public var token: String?
        public var turn: Int
        public var workedExplanation: String?
        /// `workedExplanation` was checked by code (never the verdict or the
        /// question: those are always Merc's own words).
        public var workedIsChecked = false
        /// The student's reply to the question on this turn, while it is on
        /// its way (a second tap is ignored).
        public var pendingReply: PracticeAnswer?
        /// Replies the student sent, oldest first (shown above the
        /// question, so the exchange reads in order).
        public var exchange: [Line]
        /// Their last reply was "I'm not sure": the question now up is the
        /// clue they asked for.
        public var isClue = false
        /// What `isClue` was for the question a reply is on its way to.
        var wasClue = false

        public struct Line: Equatable, Sendable {
            public let fromStudent: Bool
            public let text: String
        }

        public var isOpen: Bool { status == .open && token != nil }

        /// Something Merc wrote is on screen here: the worked explanation
        /// has its own label.
        var hasMercsWords: Bool {
            verdict != nil || (question != nil && isOpen) || exchange.contains { !$0.fromStudent }
        }
    }

    public let item: PracticeItem
    public private(set) var stage: Stage = .answering
    /// The picked choice (single choice).
    public var selectedChoiceId: String?
    /// The typed answer (numeric).
    public var typedAnswer: String = ""
    /// The last submission sent: its id is reused when the same answer goes
    /// again (a retry after a dropped connection), so the server dedupes it.
    public private(set) var submission: PracticeSubmission?
    public private(set) var feedback: Feedback?
    /// The targeted question is being fetched (or a reply to it is on its way).
    public private(set) var feedbackInFlight = false
    /// The targeted question couldn't load; the verdict and the worked
    /// explanation still work.
    public private(set) var feedbackFailed = false
    /// The server is checking this question's answer right now (the practice
    /// job's `checking` event): the only time the screen says so.
    public private(set) var isBeingChecked = false
    /// The student opened the worked explanation (after grading only).
    public private(set) var explanationShown = false
    /// The student reported this item.
    public private(set) var reported = false
    /// The outcome went to the result store (once).
    public private(set) var recorded = false
    /// Merc rechecked during feedback and found this item's own key wrong:
    /// it counts for nothing, and the screen offers a replacement.
    public private(set) var invalidatedByMerc = false
    /// Opening-question requests sent for this item. The server allows two
    /// (`MAX_FEEDBACK_OPENINGS`), so "Retry" is offered once.
    public private(set) var feedbackOpenings = 0

    /// The item no longer counts: reported, or found wrong by Merc.
    public var isExcluded: Bool { reported || invalidatedByMerc }

    /// "Retry" for a targeted question that didn't load.
    public var canRetryFeedback: Bool {
        feedbackFailed && feedback == nil && feedbackOpenings < Self.maxFeedbackOpenings
    }

    /// lib/practice/routes.js `MAX_FEEDBACK_OPENINGS`.
    static let maxFeedbackOpenings = 2

    public init(item: PracticeItem) {
        self.item = item
    }

    // MARK: - Reading

    /// The answer as it would be sent now, or nil if there isn't one yet.
    public var answer: PracticeAnswer? {
        switch item.responseType {
        case .singleChoice:
            guard let id = selectedChoiceId, item.choices.contains(where: { $0.id == id }) else { return nil }
            return .choice(id)
        case .numeric:
            let text = typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return .text(text.cappedUTF16(PracticeAnswer.textLimit))
        }
    }

    /// The student may still change and submit an answer.
    public var acceptsAnswer: Bool {
        switch stage {
        case .answering, .unclear: return !reported
        case .grading, .graded, .invalid: return false
        }
    }

    public var canSubmit: Bool { acceptsAnswer && answer != nil }

    public var result: PracticeGradeResult? {
        if case .graded(let result) = stage { return result }
        return nil
    }

    public var isMiss: Bool { result?.outcome == .incorrect }

    /// The worked explanation can be opened: graded, and there is one.
    public var canShowExplanation: Bool { result != nil && workedExplanation != nil }

    /// The fuller worked explanation from the feedback exchange when it
    /// came, else the grade's own.
    public var workedExplanation: String? {
        feedback?.workedExplanation ?? resultExplanation
    }

    /// The grade's own explanation, or the steps code worked out.
    var resultExplanation: String? {
        guard let result else { return nil }
        if let text = result.explanation, !text.isEmpty { return text }
        return result.steps.isEmpty ? nil : result.steps.joined(separator: "\n")
    }

    /// Whether `workedExplanation` was checked. False unless the server said so.
    public var isExplanationChecked: Bool {
        feedback?.workedExplanation == nil ? result?.checked == true : feedback?.workedIsChecked == true
    }

    /// Something Merc wrote about the answer is on screen, with its own
    /// "Report a problem".
    public var showsExplanation: Bool {
        guard let result, !reported else { return false }
        if result.outcome == .correct { return resultExplanation != nil }
        return feedback != nil || (explanationShown && workedExplanation != nil)
    }

    // MARK: - Transitions

    /// Submit the current answer. Nil (nothing to send) unless one can go
    /// now, so a double tap sends once. `newId` is used only when the
    /// answer differs from the last one sent.
    public mutating func beginSubmit(newId: String) -> PracticeSubmission? {
        guard canSubmit, let answer else { return nil }
        // The same answer after a failed send keeps its id (the server
        // dedupes it); anything after an "unclear" is a new submission.
        var id = newId
        if case .answering = stage, let previous = submission, previous.response == answer {
            id = previous.submissionId
        }
        // First submission on a fresh item, before any help: nothing on
        // this screen hints or reveals before grading (spec §8).
        let next = PracticeSubmission(itemToken: item.itemToken, submissionId: id, response: answer,
                                      hintsSeen: false, revealed: false)
        submission = next
        stage = .grading
        return next
    }

    /// The server's grade for `submissionId`. A grade for anything else
    /// (a stale submission) changes nothing; a graded item never changes.
    public mutating func applyGrade(_ result: PracticeGradeResult) {
        guard case .grading = stage, result.submissionId == submission?.submissionId else { return }
        switch result.outcome {
        case .unclear(let reason, let message):
            stage = .unclear(message ?? Self.unclearCopy(reason: reason, unit: item.unit))
        case .invalid(let message):
            stage = .invalid(message ?? Self.invalidCopy)
        case .correct, .incorrect:
            stage = .graded(result)
        }
    }

    /// The grade never came (network, server): the answer is the student's
    /// again, and the same answer retried keeps its submission id.
    public mutating func gradeFailed() {
        guard case .grading = stage else { return }
        stage = .answering
    }

    public mutating func markRecorded() { recorded = true }

    public mutating func setBeingChecked(_ checking: Bool) { isBeingChecked = checking }

    /// The targeted question is on its way: the opening turn (`reply`
    /// nil, once) or the student's reply to the open question (once per
    /// turn). False: nothing to send.
    public mutating func beginFeedback(reply: PracticeAnswer?) -> Bool {
        guard isMiss, !feedbackInFlight, !reported else { return false }
        if let reply {
            guard var current = feedback, current.isOpen, current.pendingReply == nil else { return false }
            current.pendingReply = reply
            current.wasClue = current.isClue
            current.isClue = reply == .choice(CoachChoice.unsureId)
            // The exchange so far reads in order above the next question.
            if let question = current.question { current.exchange.append(.init(fromStudent: false, text: question)) }
            current.exchange.append(.init(fromStudent: true, text: Self.shown(reply, choices: current.choices)))
            feedback = current
        } else {
            guard feedback == nil, feedbackOpenings < Self.maxFeedbackOpenings else { return false }
            feedbackOpenings += 1
        }
        feedbackInFlight = true
        feedbackFailed = false
        return true
    }

    /// The server's next state for the targeted question. Never a second
    /// exchange: a reply moves this one on, closes it, or explains.
    public mutating func applyFeedback(_ next: PracticeFeedback?) {
        guard feedbackInFlight else { return }
        feedbackInFlight = false
        guard let next else {
            // Nothing usable came back: close quietly; the explanation stays.
            if feedback == nil {
                feedbackFailed = true
            } else {
                feedback?.pendingReply = nil
                feedback?.status = .finished
                feedback?.question = nil
                feedback?.token = nil
            }
            return
        }
        if var current = feedback {
            guard next.turn > current.turn || next.status != .open else {
                // A stale turn: the reply is the student's to send again.
                rollBackReply()
                return
            }
            if let verdict = next.verdict { current.exchange.append(.init(fromStudent: false, text: verdict)) }
            current.question = next.question
            current.choices = next.choices
            current.status = next.status
            current.token = next.status == .open ? next.token : nil
            current.turn = next.turn
            if let worked = next.workedExplanation {
                current.workedExplanation = worked
                current.workedIsChecked = next.checked
            }
            current.pendingReply = nil
            feedback = current
        } else {
            feedback = Feedback(verdict: next.verdict, question: next.question, choices: next.choices,
                                status: next.status, token: next.status == .open ? next.token : nil,
                                turn: next.turn, workedExplanation: next.workedExplanation, workedIsChecked: next.checked,
                                pendingReply: nil, exchange: [])
        }
        if next.status == .explained { explanationShown = true }
        if next.invalidated { invalidatedByMerc = true }
    }

    /// The feedback request failed. Opening turn: "Retry" for the question;
    /// a reply: the question is open again for the same reply.
    public mutating func feedbackRequestFailed() {
        guard feedbackInFlight else { return }
        feedbackInFlight = false
        if feedback == nil {
            feedbackFailed = true
        } else {
            rollBackReply()
        }
    }

    private mutating func rollBackReply() {
        guard feedback?.pendingReply != nil else { return }
        feedback?.pendingReply = nil
        let wasClue = feedback?.wasClue ?? false
        feedback?.isClue = wasClue
        if feedback?.exchange.last?.fromStudent == true { feedback?.exchange.removeLast() }
        if feedback?.exchange.last?.fromStudent == false, feedback?.exchange.last?.text == feedback?.question {
            feedback?.exchange.removeLast()
        }
    }

    /// What the student's turn says for "I'm not sure" (as in the chat).
    static let unsureReply = "I'm not sure."

    static func shown(_ reply: PracticeAnswer, choices: [CoachChoice]) -> String {
        switch reply {
        case .choice(let id):
            return id == CoachChoice.unsureId
                ? unsureReply
                : choices.first { $0.id == id }?.label ?? ""
        case .text(let text):
            return text
        }
    }

    /// "See the worked explanation". Only after grading: before it, the
    /// solution stays hidden (spec §7).
    public mutating func showExplanation() {
        guard canShowExplanation else { return }
        explanationShown = true
    }

    /// "Report a problem": the item stops taking answers and is kept out of
    /// scores; the screen offers a replacement.
    public mutating func markReported() {
        reported = true
    }

    // MARK: - Copy (pinned by tests)

    static let invalidCopy = "Merc can't check this problem any more. Try a new one; nothing was counted."

    /// What kind of slip a miss was, when the server's comparison knows
    /// (spec §7: tell an arithmetic slip from a wrong principle). Nil: say
    /// nothing more than "Not quite" — never guess at a misconception.
    public static func slipNote(reason: String?) -> String? {
        switch reason {
        case "wrong_unit": return "Check the unit."
        case "sign": return "Close: check the sign."
        case "power_of_ten": return "Close: check the power of ten."
        case "close": return "Close: check your rounding."
        default: return nil
        }
    }

    static func unclearCopy(reason: String?, unit: String?) -> String {
        switch reason {
        case "missing_unit":
            if let unit { return "Add the unit (\(unit)) so Merc can check it." }
            return "Add the unit so Merc can check it."
        default:
            return "Merc couldn't read that as a number. Try writing it like 4.5 or 3/4."
        }
    }
}

/// A question that is ready for a student who was waiting for it: spoken
/// once by VoiceOver, without moving its focus.
public struct PracticeArrival: Equatable, Sendable {
    public let itemId: String
    public let text: String

    public init(itemId: String, text: String) {
        self.itemId = itemId
        self.text = text
    }
}

/// The practice screen's model: one fresh, independent item at a time
/// (Spec R2 Pass 2 "Practice this" / "Try one on your own"). It starts
/// generating the moment the screen opens; there is nothing to finish
/// first, and the student can close it at any point.
@MainActor
@Observable
public final class PracticeSessionModel {
    public enum Phase: Equatable, Sendable {
        /// A fresh item is being written.
        case loading
        /// An item is on screen (`current`).
        case ready
        /// No item could be shown. `retryable` offers "Try again".
        case failed(reason: String, retryable: Bool)
        /// The server answered with crisis support (a topic or a reply it
        /// read as a crisis): the hotlines, never an error or "Try again".
        case support
    }

    public let launch: PracticeLaunch
    public private(set) var phase: Phase = .loading
    public private(set) var current: PracticeItemState?
    /// Items graded on this screen, newest last (the concise result).
    public private(set) var completed: [PracticeItemState] = []
    /// Why the last grade or feedback request failed; safe to show.
    public private(set) var notice: String?
    /// What happened to the last report.
    public private(set) var reportOutcome: ChatViewModel.ReportOutcome?
    /// Graded answers the device couldn't save yet, oldest first.
    private var unsaved: [PracticeAttempt] = []
    /// A checked answer isn't saved: the screen says so and offers another try.
    public var saveFailed: Bool { !unsaved.isEmpty }
    /// The level of the item on screen.
    public private(set) var level: PracticeLevel?
    /// The question that just came (spoken once).
    public private(set) var arrival: PracticeArrival?

    @ObservationIgnored private let service: PracticeServing
    @ObservationIgnored private let reporting: Reporting?
    @ObservationIgnored private let sessionIdProvider: @Sendable () throws -> String
    @ObservationIgnored public let results: PracticeResultRecording
    /// Spec R2 §10: the local pilot recorder (nil: nothing recorded).
    @ObservationIgnored let telemetry: CoachTelemetry?
    @ObservationIgnored private var servedStems: [String] = []
    @ObservationIgnored private var loadGeneration = 0
    /// The question being written (`PracticeJobRun`), and what was asked.
    @ObservationIgnored private var run: PracticeJobRun?
    @ObservationIgnored private var hasLeft = false
    @ObservationIgnored var jobPolicy = PracticeJobPolicy()
    @ObservationIgnored private var started = false
    @ObservationIgnored var now: () -> Date = Date.init
    /// When each submission was first sent: a grade that comes late, or with
    /// a retry, doesn't move the answer to another day.
    @ObservationIgnored private var sentAt: [String: Date] = [:]
    @ObservationIgnored var makeId: () -> String = { UUID().uuidString }

    public init(launch: PracticeLaunch, service: PracticeServing, reporting: Reporting?,
                sessionIdProvider: @escaping @Sendable () throws -> String,
                results: PracticeResultRecording? = nil, telemetry: CoachTelemetry? = nil) {
        self.launch = launch
        self.service = service
        self.reporting = reporting
        self.sessionIdProvider = sessionIdProvider
        self.results = results ?? TransientPracticeResults()
        self.telemetry = telemetry
    }

    /// Results outlive this screen (the study bank is on).
    public var savesResults: Bool { results.savesResults }

    // MARK: - Items

    /// Load the first item. Safe to call more than once (the view's
    /// `.task` can run again): only the first call does anything.
    public func start() async {
        guard !started else { return }
        started = true
        telemetry?.record(.practiceStarted, once: launch.id.uuidString, ["source": launch.source.rawValue])
        await loadItem(level: nil)
    }

    /// "Try another", "Try a harder one", "Get a replacement" and "Try
    /// again": a fresh item, never one already served here.
    public func next(harder: Bool = false) async {
        if let current, current.result != nil || current.isExcluded { archive(current) }
        await loadItem(level: harder ? .challenge : nil)
    }

    /// "Try again" after a failure: the same request. A job that is still
    /// going is picked up where it is.
    public func retry() async {
        await loadItem(level: level, sameJob: true)
    }

    /// The student closed the screen: the question is stopped on the server,
    /// and dropped if it still comes.
    public func leave() {
        guard !hasLeft else { return }
        hasLeft = true
        loadGeneration += 1
        run?.cancel()
        run = nil
        if phase == .loading { phase = .failed(reason: Self.genericFailure, retryable: true) }
    }

    /// The app is on screen again: ask for the job as it is now, and go on
    /// with it if the connection was given up meanwhile.
    public func returnedToForeground() async {
        guard let run, !hasLeft else { return }
        if phase == .loading {
            run.wake()
        } else if case .failed = phase, run.jobId != nil {
            await retry()
        }
    }

    private func archive(_ state: PracticeItemState) {
        guard !completed.contains(where: { $0.item.itemId == state.item.itemId }) else { return }
        completed.append(state)
    }

    /// A newer load wins: an older one's item, arriving late, is dropped.
    private func loadItem(level: PracticeLevel?, sameJob: Bool = false) async {
        started = true
        hasLeft = false
        if !sameJob {
            run?.cancel()
            run = nil
        }
        loadGeneration += 1
        let generation = loadGeneration
        current = nil
        notice = nil
        reportOutcome = nil
        phase = .loading
        self.level = level
        let request: PracticeItemsRequest
        do {
            request = PracticeItemsRequest(sessionId: try sessionIdProvider(), skill: launch.skill,
                                           mode: .practice, count: 1, avoid: servedStems,
                                           sourceQuestion: launch.sourceQuestion, level: level)
        } catch {
            phase = .failed(reason: Self.genericFailure, retryable: true)
            return
        }
        do {
            if let jobs = service as? PracticeJobService {
                do {
                    try await loadByJob(jobs, request: request, generation: generation)
                    return
                } catch PracticeError.jobsUnsupported {
                    run = nil   // an older server: ask it the older way
                }
                guard generation == loadGeneration else { return }
            }
            let response = try await service.practiceItems(request)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if !show(response.items) {
                phase = .failed(reason: Self.noValidItem, retryable: true)
                noteFailed()
            }
        } catch {
            guard generation == loadGeneration else { return }
            if Self.isCancellation(error) {
                if run != nil { leave() }
                return
            }
            phase = Self.failure(for: error)
            if phase != .support { noteFailed() }
        }
    }

    /// `practice_failed`: a sheet that never got a question. Not a crisis.
    private func noteFailed() {
        if servedStems.isEmpty { telemetry?.report(.practiceFailed, once: launch.id.uuidString) }
    }

    /// One question as a job (docs/r2-fixes/CONTRACT-PASS1.md section 4).
    private func loadByJob(_ service: PracticeJobService, request: PracticeItemsRequest, generation: Int) async throws {
        let run: PracticeJobRun
        if let going = self.run, !going.isOver, !going.isCancelled {
            run = going
        } else {
            run = PracticeJobRun(service: service, request: PracticeJobRequest(request, requestId: UUID().uuidString),
                                 policy: jobPolicy)
            self.run = run
        }
        try await run.open()
        let end = try await firstQuestion(of: run, generation: generation)
        guard generation == loadGeneration, current == nil else { return }
        self.run = nil
        // It ended, and nothing that could be shown had come.
        if let end { throw end.error }
    }

    /// Returns as soon as the question is on screen (or the job ended without
    /// one). The stream then goes on by itself for as long as the server
    /// checks that question, so the screen can say so.
    private func firstQuestion(of run: PracticeJobRun, generation: Int) async throws -> PracticeJobSnapshot? {
        let arrival = Arrival()
        let following = Task { [weak self] in
            let result: Result<PracticeJobSnapshot?, Error>
            do {
                result = .success(try await run.follow(onItems: { items in
                    guard let self, generation == self.loadGeneration else { return false }
                    guard self.results.isCurrent else {   // erased meanwhile
                        self.leave()
                        return false
                    }
                    if self.current == nil, self.show(items.map(\.item)) {
                        run.settle()
                        arrival.finish(.success(nil))
                    }
                    return true
                }, onChecking: { indexes in
                    guard let self, generation == self.loadGeneration else { return }
                    self.current?.setBeingChecked(!indexes.isEmpty)
                }))
            } catch {
                result = .failure(error)
            }
            if let self, self.run === run, self.current != nil { self.run = nil }
            arrival.finish(result)
        }
        return try await withTaskCancellationHandler {
            try await arrival.value()
        } onCancel: {
            following.cancel()
        }
    }

    /// The first of: a question on screen, the job's end, a failure.
    private final class Arrival {
        private var result: Result<PracticeJobSnapshot?, Error>?
        private var waiting: CheckedContinuation<PracticeJobSnapshot?, Error>?

        func finish(_ result: Result<PracticeJobSnapshot?, Error>) {
            guard self.result == nil else { return }
            self.result = result
            waiting?.resume(with: result)
            waiting = nil
        }

        func value() async throws -> PracticeJobSnapshot? {
            if let result { return try result.get() }
            return try await withCheckedThrowingContinuation { waiting = $0 }
        }
    }

    /// Show the first question not served here before. False: none of them.
    private func show(_ items: [PracticeItem]) -> Bool {
        let served = Set(servedStems)
        guard results.isCurrent, let item = items.first(where: { !served.contains(Self.stem($0)) }) else { return false }
        servedStems.append(Self.stem(item))
        current = PracticeItemState(item: item)
        phase = .ready
        arrival = PracticeArrival(itemId: item.itemId, text: Self.questionReady)
        telemetry?.report(.practiceStarted, once: launch.id.uuidString)
        if launch.source == .review { telemetry?.report(.reviewShown, once: launch.id.uuidString) }
        return true
    }

    public static func stem(_ item: PracticeItem) -> String {
        item.question.cappedUTF16(PracticeItemsRequest.maxAvoidLength)
    }

    // MARK: - Answering

    public func select(choiceId: String) {
        guard var state = current, state.acceptsAnswer, state.stage != .grading else { return }
        state.selectedChoiceId = choiceId
        current = state
    }

    public func setTypedAnswer(_ text: String) {
        guard var state = current, state.acceptsAnswer else { return }
        state.typedAnswer = text.cappedUTF16(PracticeAnswer.textLimit)
        current = state
    }

    /// Submit the answer. A second tap while it is grading does nothing; a
    /// retry of the same answer reuses its submission id.
    public func submit() async {
        guard var state = current, let submission = state.beginSubmit(newId: makeId()) else { return }
        current = state
        notice = nil
        let itemId = state.item.itemId
        if sentAt[submission.submissionId] == nil { sentAt[submission.submissionId] = now() }
        do {
            let sessionId = try sessionIdProvider()
            let results = try await service.gradePractice(sessionId: sessionId, submissions: [submission])
            guard var now = current, now.item.itemId == itemId else { return }
            guard let result = results.first(where: { $0.submissionId == submission.submissionId }) else {
                now.gradeFailed()
                current = now
                notice = Self.gradeFailure
                return
            }
            now.applyGrade(result)
            current = now
            if now.result != nil { recordOutcome() }
            if now.isMiss { await requestFeedback() }
        } catch {
            guard var now = current, now.item.itemId == itemId else { return }
            now.gradeFailed()
            current = now
            notice = Self.isCancellation(error) ? nil : Self.message(for: error, fallback: Self.gradeFailure)
        }
    }

    /// Record the graded outcome once (spec §8), excluded if the item was
    /// reported.
    private func recordOutcome() {
        guard var state = current, !state.recorded, let result = state.result else { return }
        let sent = state.submission.flatMap { sentAt[$0.submissionId] } ?? now()
        let attempt = PracticeAttempt(
            itemId: state.item.itemId, skill: launch.skill, origin: result.origin ?? state.item.origin,
            correct: result.outcome == .correct, eligible: result.eligible, submittedAt: min(sent, now()),
            launchSource: launch.source, excluded: state.isExcluded,
            submissionId: state.submission?.submissionId, reason: result.reason, item: state.item,
            checked: result.checked, steps: result.steps)
        unsaved.append(attempt)
        retrySave()
        if state.isExcluded { excludeResult(itemId: state.item.itemId) }
        // Spec R2 §10: the server's eligibility only (no grade is logged).
        if result.eligible, !state.isExcluded {
            telemetry?.record(.independentSubmission, once: attempt.submissionId ?? "item:\(attempt.itemId)",
                              ["origin": attempt.origin == "test" ? "test" : "practice"])
            if launch.source == .review { telemetry?.report(.reviewDone, once: launch.id.uuidString) }
        }
        telemetry?.report(.practiceFinished, once: launch.id.uuidString)
        state.markRecorded()
        current = state
    }

    /// Save what isn't saved yet (after each grade, and "Try saving again").
    /// The attempt keeps its submission id, so it can't count twice.
    public func retrySave() {
        while let attempt = unsaved.first {
            do { try results.record(attempt) } catch { return }
            unsaved.removeFirst()
        }
    }

    /// Out of every score, in the store and in an attempt still to be saved.
    private func excludeResult(itemId: String) {
        for i in unsaved.indices where unsaved[i].itemId == itemId { unsaved[i].excluded = true }
        results.exclude(itemId: itemId)
    }

    // MARK: - After a miss

    /// The one targeted question after a miss (automatic), or "Retry" for
    /// it when it didn't load.
    public func requestFeedback() async {
        guard var state = current, state.beginFeedback(reply: nil),
              let submission = state.submission else { return }
        current = state
        _ = await sendFeedback(itemId: state.item.itemId, response: submission.response, turn: 0, token: nil, reply: nil)
    }

    /// The student's answer to the targeted question (a choice, "I'm not
    /// sure", or a few typed words). True when the reply was taken (sent and
    /// answered, so it now reads in the exchange); false when nothing was
    /// sent or it came back to the student (a failed request or a stale
    /// turn), so a typed draft is theirs to send again (spec §5.5).
    @discardableResult
    public func answerFeedback(_ reply: PracticeAnswer) async -> Bool {
        guard var state = current, let feedback = state.feedback, feedback.isOpen,
              let submission = state.submission else { return false }
        var cleaned = reply
        if case .text(let text) = reply {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                .cappedUTF16(CoachReplyPayload.textLimit)
            guard !trimmed.isEmpty else { return false }
            cleaned = .text(trimmed)
        }
        if case .choice(let id) = reply, id != CoachChoice.unsureId,
           !feedback.choices.contains(where: { $0.id == id }) { return false }
        guard state.beginFeedback(reply: cleaned) else { return false }
        current = state
        return await sendFeedback(itemId: state.item.itemId, response: submission.response, turn: feedback.turn,
                                  token: feedback.token, reply: cleaned)
    }

    /// True when the server's answer was applied without handing the reply
    /// back (a stale turn rolls it back).
    private func sendFeedback(itemId: String, response: PracticeAnswer, turn: Int, token: String?,
                              reply: PracticeAnswer?) async -> Bool {
        guard let itemToken = current?.item.itemToken else { return false }
        notice = nil
        do {
            let sessionId = try sessionIdProvider()
            let next = try await service.practiceFeedback(sessionId: sessionId, itemToken: itemToken,
                                                          response: response, turn: turn, token: token,
                                                          reply: reply)
            guard var now = current, now.item.itemId == itemId else { return false }
            let wasExcluded = now.isExcluded
            let turnBefore = now.feedback?.turn
            now.applyFeedback(next)
            current = now
            // Merc found the item itself wrong: it never counts (spec §5.4,
            // §7), and the screen offers a replacement.
            if now.invalidatedByMerc, !wasExcluded, now.recorded { excludeResult(itemId: itemId) }
            guard let next, let turnBefore else { return true }
            return next.turn > turnBefore || next.status != .open
        } catch {
            guard var now = current, now.item.itemId == itemId else { return false }
            now.feedbackRequestFailed()
            current = now
            if case APIError.crisisSupport = error {
                phase = .support
                return false
            }
            if !Self.isCancellation(error), reply != nil {
                notice = Self.message(for: error, fallback: Self.feedbackFailure)
            }
            return false
        }
    }

    public func showExplanation() {
        guard var state = current else { return }
        state.showExplanation()
        current = state
    }

    // MARK: - Report a problem

    /// Report the item on screen (the existing reporting path, surface
    /// `practice`). The item is kept out of scores at once, whatever the
    /// report's fate, and the screen offers a replacement. `explanation`: it
    /// was made beside an explanation, whose words go with it.
    @discardableResult
    public func report(reason: ReportReason, explanation: Bool = false) async -> ChatViewModel.ReportOutcome {
        guard var state = current else { return .failed("There's nothing to report yet.") }
        let firstReport = !state.reported
        state.markReported()
        current = state
        if firstReport, state.recorded, !state.invalidatedByMerc { excludeResult(itemId: state.item.itemId) }
        let outcome = await sendReport(for: state, reason: reason, explanation: explanation)
        reportOutcome = outcome
        return outcome
    }

    private func sendReport(for state: PracticeItemState, reason: ReportReason,
                            explanation: Bool) async -> ChatViewModel.ReportOutcome {
        guard let reporting else { return .failed("Reporting isn't available right now.") }
        let sessionId: String
        do {
            sessionId = try sessionIdProvider()
        } catch {
            return .failed("Could not resolve session.")
        }
        do {
            try await reporting.reportResponse(
                content: Self.reportContent(state, explanation: explanation),
                reason: reason,
                userMessage: Self.reportUserMessage(state),
                context: ReportContext(surface: ReportContext.practiceSurface, appVersion: Self.appVersion,
                                       itemId: state.item.itemId),
                sessionId: sessionId)
            return .sent
        } catch let error as APIError {
            return .failed(error.userFacingMessage)
        } catch {
            return .failed("Couldn't send report. Try again.")
        }
    }

    /// What a reviewer sees: the item exactly as the student saw it, and
    /// after grading the keyed answer the server returned (never before).
    public static func reportContent(_ state: PracticeItemState, explanation: Bool = false) -> String {
        var lines = ["Practice item: \(state.item.question)"]
        for (index, choice) in state.item.choices.enumerated() {
            lines.append("\(ChatAnnouncement.letter(index))) \(choice.label)")
        }
        if let unit = state.item.unit { lines.append("Unit: \(unit)") }
        if let result = state.result {
            lines.append("Graded: \(result.outcome == .correct ? "correct" : "incorrect")")
            if let solution = result.solution { lines.append("Key: \(solution)") }
            if explanation { lines += explanationLines(state) }
        }
        return lines.joined(separator: "\n")
    }

    private static func explanationLines(_ state: PracticeItemState) -> [String] {
        var lines = [state.feedback?.verdict, state.feedback?.question].compactMap { $0 }.map { "Merc: \($0)" }
        if let worked = state.workedExplanation, state.explanationShown || state.result?.outcome == .correct {
            lines.append("Explanation (\(ExplanationLabel.text(checked: state.isExplanationChecked))): \(worked)")
        }
        return lines
    }

    /// The student's own answer, when they gave one.
    public static func reportUserMessage(_ state: PracticeItemState) -> String? {
        switch state.submission?.response {
        case .choice(let id)?:
            return state.item.choices.first { $0.id == id }.map { "Answered: \($0.label)" }
        case .text(let text)?:
            return "Answered: \(text)"
        case nil:
            return nil
        }
    }

    private static var appVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    // MARK: - Copy and errors (pinned by tests)

    public static let genericFailure = "Couldn't start practice. Try again."
    public static let noValidItem = "Merc couldn't write a problem it could check this time. Try again."
    public static let cannotGenerate = "Merc can't make a practice question on that. Try another topic."
    public static let unavailable = "Practice isn't available right now. Your chat still works."
    public static let gradeFailure = "Couldn't check that answer. Try again."
    public static let feedbackFailure = "Merc's question didn't load. Try again."
    /// The server's own copy for a set that took too long (lib/practice/routes COPY.timeout).
    public static let tookTooLong = "That took too long. Try again."
    /// The server or its answer was at fault.
    public static let couldNotWrite = "Merc couldn't write a question just now. Try again."
    /// The questions were thrown away on the server (a day old).
    public static let questionsGone = "Those questions aren't available any more. Try again for new ones."
    static let questionReady = "Your question is ready."

    public static func failure(for error: Error) -> Phase {
        switch error {
        case APIError.crisisSupport:
            return .support
        case PracticeError.cannotGenerate(let message):
            // Merc says this skill can't be made into a checkable question:
            // trying again would get the same answer.
            return .failed(reason: message ?? cannotGenerate, retryable: false)
        case PracticeError.invalidResult:
            return .failed(reason: noValidItem, retryable: true)
        case PracticeError.timedOut(let message):
            // The model took too long (504 `timeout`): the server's own copy,
            // never "The server hit an error". Another try usually works.
            return .failed(reason: message ?? tookTooLong, retryable: true)
        case PracticeError.jobNotFound:
            return .failed(reason: questionsGone, retryable: true)
        case APIError.unknown(let underlying) where underlying.contains("422"):
            return .failed(reason: noValidItem, retryable: true)
        case APIError.server(let status) where status == 503:
            return .failed(reason: unavailable, retryable: false)
        case APIError.serviceUnavailable(let code, let message, _):
            return code == "coach_disabled"
                ? .failed(reason: unavailable, retryable: false)
                : .failed(reason: message, retryable: true)
        case APIError.server, APIError.decoding, APIError.invalidModelOutput, APIError.unknown:
            // What it means here, never "The server hit an error".
            return .failed(reason: couldNotWrite, retryable: true)
        case let error as APIError:
            return .failed(reason: error.userFacingMessage, retryable: error.isRetryable)
        default:
            return .failed(reason: genericFailure, retryable: true)
        }
    }

    public static func message(for error: Error, fallback: String) -> String {
        if let error = error as? APIError {
            switch error {
            case .unknown, .decoding, .invalidModelOutput, .server, .invalidRequest: return fallback
            default: return error.userFacingMessage
            }
        }
        return fallback
    }

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if case APIError.cancelled = error { return true }
        return false
    }
}
