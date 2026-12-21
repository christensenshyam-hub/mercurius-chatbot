import Foundation
import Observation
import ChatFeature
import NetworkingKit
import PersistenceKit

/// One question slot of a planned session: which skill it asks about.
public struct StudyPlanEntry: Equatable, Sendable {
    public let skillId: UUID
    public let skill: CoachSkill

    public init(skillId: UUID, skill: CoachSkill) {
        self.skillId = skillId
        self.skill = skill
    }
}

/// A Quick review, a built test or topic practice (spec §7): a run of fresh
/// items, answered with feedback after each (practice) or all at once and
/// checked on submission (test: no hint, correction, coaching or key before
/// it). Each item reuses the practice engine of Pass 2 (`PracticeItemState`,
/// server grading, the one targeted question after a miss) and the same
/// `PracticeItemPanel` on screen.
///
/// Recording: an outcome is recorded once, when the server grades it (the
/// bank dedupes on the submission id and counts only the first graded
/// submission per item). The results screen only READS what was recorded,
/// so reopening it never changes a score. Saved sessions resume after a
/// relaunch from the bank (items, order, position, answers, submission ids).
@MainActor
@Observable
public final class StudySessionModel: PracticeItemDriving {
    public enum Phase: Equatable, Sendable {
        case loading
        case ready
        case failed(reason: String, retryable: Bool)
        /// The server answered with crisis support.
        case support
        case results
    }

    /// The results screen's numbers, read from the recorded outcomes.
    public struct Results: Equatable, Sendable {
        public let correct: Int
        public let graded: Int
        /// Answered but not gradable, or not answered (test).
        public let ungraded: Int
        public let keyMistake: String?
        /// Skills with a counted or assisted miss, in question order.
        public let missedSkills: [StudyPlanEntry]
    }

    public private(set) var session: StudySession
    public let shelf: StudyBankModel.Shelf
    public private(set) var phase: Phase = .loading
    public private(set) var states: [PracticeItemState] = []
    /// The item on screen.
    public private(set) var index = 0
    /// Test results: an item opened for review.
    public private(set) var reviewing = false
    public private(set) var notice: String?
    /// More questions are still being written.
    public private(set) var loadingMore = false
    public private(set) var submitting = false
    /// Slots that got no valid item (an honest shorter session).
    public private(set) var shortfall = 0
    public private(set) var reportOutcome: ChatViewModel.ReportOutcome?

    public private(set) var entries: [StudyPlanEntry]
    public let level: PracticeLevel?
    /// What the set is based on (Pass 3 `basis`: saved evidence, a typed
    /// topic, a starter), so the server writes for it honestly.
    public let basis: PracticePlanRequest.Basis?

    @ObservationIgnored private let service: PracticeServing
    @ObservationIgnored private let reporting: Reporting?
    @ObservationIgnored private let sessionIdProvider: @Sendable () throws -> String
    @ObservationIgnored private weak var bank: StudyBankModel?
    @ObservationIgnored private let epoch: Int
    @ObservationIgnored private let resuming: Bool
    @ObservationIgnored private var started = false
    @ObservationIgnored private var itemSkill: [String: UUID] = [:]
    @ObservationIgnored private var lastError: Error?
    /// Topic practice on a skill not saved yet: saved when its first
    /// questions arrive (`adoptPendingSkill`), never by a failed load.
    @ObservationIgnored private var pendingSkill: StudyBankModel.PendingSkill?
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var makeId: () -> String = { UUID().uuidString }

    public var id: UUID { session.id }
    public var feedback: Bool { session.feedback }
    public var current: PracticeItemState? { states.indices.contains(index) ? states[index] : nil }
    /// The session's size as far as it is known now.
    public var expectedTotal: Int { loadingMore ? max(states.count, entries.count - shortfall) : states.count }

    /// A new session.
    public init(kind: StudySession.Kind, title: String, scope: StudyScope, feedback: Bool, entries: [StudyPlanEntry],
                level: PracticeLevel? = nil, basis: PracticePlanRequest.Basis? = nil,
                pendingSkill: StudyBankModel.PendingSkill? = nil,
                shelf: StudyBankModel.Shelf, bank: StudyBankModel?,
                service: PracticeServing, reporting: Reporting?,
                sessionIdProvider: @escaping @Sendable () throws -> String) {
        self.session = StudySession(kind: kind, title: title, scope: scope, feedback: feedback,
                                    requestedCount: entries.count, createdAt: Date())
        self.entries = entries
        self.level = level
        self.basis = basis
        self.pendingSkill = pendingSkill
        self.shelf = shelf
        self.bank = bank
        self.epoch = bank?.epoch ?? 0
        self.service = service
        self.reporting = reporting
        self.sessionIdProvider = sessionIdProvider
        self.resuming = false
    }

    /// An unfinished session from the bank.
    public init(resume session: StudySession, shelf: StudyBankModel.Shelf, bank: StudyBankModel,
                service: PracticeServing, reporting: Reporting?,
                sessionIdProvider: @escaping @Sendable () throws -> String) {
        self.session = session
        let stored = bank.bank(shelf)
        self.entries = session.scope.skillIds.compactMap { id in
            stored.skill(id: id).map { StudyPlanEntry(skillId: id, skill: $0.payload) }
        }
        self.level = nil
        self.basis = session.kind == .topicPractice ? .topic : .saved
        self.shelf = shelf
        self.bank = bank
        self.epoch = bank.epoch
        self.service = service
        self.reporting = reporting
        self.sessionIdProvider = sessionIdProvider
        self.resuming = true
    }

    // MARK: - Loading

    /// Safe to call more than once (a view's `.task` can rerun).
    public func start() async {
        guard !started else { return }
        started = true
        bank?.telemetry?.record(.practiceStarted, once: session.id.uuidString,
                                ["source": telemetryKind, "resumed": resuming ? "yes" : "no"])
        if resuming {
            restore()
        } else {
            await load()
        }
    }

    /// "Try again" after nothing could be written.
    public func retryLoad() async {
        guard states.isEmpty else { return }
        await load()
    }

    private func load() async {
        phase = .loading
        notice = nil
        loadingMore = true
        shortfall = 0
        lastError = nil
        defer { loadingMore = false }
        if let planService = service as? PracticePlanServing, await loadByPlan(planService) {
            // Loaded (or failed honestly) with one call per five questions.
        } else {
            guard phase != .support else { return }
            await loadPerSkill()
        }
        guard phase != .support, !Task.isCancelled else { return }
        shortfall = max(0, entries.count - states.count)
        guard !states.isEmpty else {
            phase = lastError.map(Self.failure(for:))
                ?? .failed(reason: StudyCopy.shortSession(got: 0, asked: entries.count), retryable: true)
            return
        }
        if phase == .loading { phase = .ready }
        persist()
    }

    /// Pass 3's plan form (docs/spec-r2/API.md "Pass 3: study"): every skill
    /// of the next five questions in ONE helper call. False: this server
    /// doesn't know the plan form (a 400 before anything loaded); the
    /// caller asks one skill at a time instead.
    private func loadByPlan(_ planService: PracticePlanServing) async -> Bool {
        var batches: [UUID: [PracticeItem]] = [:]
        var used: [UUID: Int] = [:]
        var placed = 0
        var start = 0
        while start < entries.count {
            let chunk = Array(entries[start..<min(start + PracticePlanRequest.maxTotal, entries.count)])
            start += chunk.count
            var groups: [(StudyPlanEntry, Int)] = []
            for entry in chunk {
                if let i = groups.firstIndex(where: { $0.0.skillId == entry.skillId }) {
                    groups[i].1 += 1
                } else {
                    groups.append((entry, 1))
                }
            }
            let stored = bank?.bank(shelf)
            let served = Set(states.map { PracticeSessionModel.stem($0.item) })
            do {
                // The server's `avoid` holds five stems per skill; an earlier
                // question past that window (maybe coached or explained) must
                // not come back as a fresh one (spec §8 "meaningfully
                // different"): such an item is dropped, the session is shorter.
                let seen = Dictionary(uniqueKeysWithValues: groups.map { group in
                    (group.0.skillId, Set((stored?.recentStems(skillId: group.0.skillId, limit: .max) ?? [])
                        .map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) }))
                })
                let request = PracticePlanRequest(
                    sessionId: try sessionIdProvider(),
                    entries: groups.map { group in
                        (skill: group.0.skill, count: group.1,
                         avoid: stored?.recentStems(skillId: group.0.skillId,
                                                    limit: PracticeItemsRequest.maxAvoid) ?? [])
                    },
                    mode: feedback ? .practice : .test, level: level, basis: basis)
                let response = try await planService.practicePlan(request)
                for (index, group) in groups.enumerated() {
                    let items = response.items.filter { $0.planIndex == index }.map(\.item)
                        .filter { !served.contains(PracticeSessionModel.stem($0)) }
                        .filter { !(seen[group.0.skillId]?.contains(PracticeSessionModel.stem($0)) ?? false) }
                    let key = items.isEmpty ? group.0.skillId : adoptPendingSkill(group.0.skillId)
                    batches[key, default: []] += Array(items.prefix(group.1))
                }
            } catch {
                if case APIError.crisisSupport = error {
                    phase = .support
                    return true
                }
                if PracticeSessionModel.isCancellation(error) { return true }
                if case APIError.invalidRequest = error, states.isEmpty, placed == 0 { return false }
                lastError = error
                for group in groups where batches[group.0.skillId] == nil { batches[group.0.skillId] = [] }
            }
            if Task.isCancelled { return true }
            placed = place(batches: batches, used: &used, from: placed, upTo: start, final: false)
            if !states.isEmpty, phase == .loading { phase = .ready }
        }
        placed = place(batches: batches, used: &used, from: placed, upTo: entries.count, final: true)
        return true
    }

    /// The Pass 2 form: one request per skill (≤ 5 questions each), in order
    /// of first appearance, so the first questions are ready soonest.
    private func loadPerSkill() async {
        var groups: [(StudyPlanEntry, Int)] = []
        for entry in entries {
            if let i = groups.firstIndex(where: { $0.0.skillId == entry.skillId }) {
                groups[i].1 += 1
            } else {
                groups.append((entry, 1))
            }
        }
        var batches: [UUID: [PracticeItem]] = [:]
        var placedSlots = 0
        var used: [UUID: Int] = [:]
        for (entry, count) in groups {
            let items = await fetch(entry: entry, count: count)
            if phase == .support { return }
            if Task.isCancelled { return }
            batches[items.isEmpty ? entry.skillId : adoptPendingSkill(entry.skillId)] = items
            placedSlots = place(batches: batches, used: &used, from: placedSlots, upTo: entries.count, final: false)
            if !states.isEmpty, phase == .loading { phase = .ready }
        }
        placedSlots = place(batches: batches, used: &used, from: placedSlots, upTo: entries.count, final: true)
    }

    /// Up to `count` fresh items on one skill (several calls when more than
    /// five), never one already served here or recently (sent as `avoid`).
    private func fetch(entry: StudyPlanEntry, count: Int) async -> [PracticeItem] {
        var got: [PracticeItem] = []
        var remaining = count
        while remaining > 0 {
            let n = min(remaining, PracticeItemsRequest.maxCount)
            remaining -= n
            let cached = bank?.bank(shelf).recentStems(skillId: entry.skillId, limit: .max) ?? []
            let recent = Array(cached.prefix(PracticeItemsRequest.maxAvoid))
            // As the plan form: nothing already cached on this skill comes back.
            let served = Set(states.map { PracticeSessionModel.stem($0.item) } + got.map(PracticeSessionModel.stem)
                             + cached.map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) })
            let avoid = Array((got.map(\.question) + recent).prefix(PracticeItemsRequest.maxAvoid))
            do {
                let request = PracticeItemsRequest(sessionId: try sessionIdProvider(), skill: entry.skill,
                                                   mode: feedback ? .practice : .test, count: n, avoid: avoid,
                                                   level: level)
                let response = try await service.practiceItems(request)
                got += response.items.filter { !served.contains(PracticeSessionModel.stem($0)) }
            } catch {
                if case APIError.crisisSupport = error {
                    phase = .support
                    return []
                }
                if PracticeSessionModel.isCancellation(error) { return got }
                lastError = error
                break
            }
        }
        return got
    }

    /// The first questions for a pending topic skill arrived: save the skill
    /// now (its id, or the id of the same skill if it was saved meanwhile,
    /// and then every slot moves to that one). Any other skill: unchanged.
    private func adoptPendingSkill(_ skillId: UUID) -> UUID {
        guard let pending = pendingSkill, pending.id == skillId, let bank,
              let id = bank.adoptSkill(pending, on: shelf, epoch: epoch) else { return skillId }
        pendingSkill = nil
        if id != skillId {
            entries = entries.map { $0.skillId == skillId ? StudyPlanEntry(skillId: id, skill: $0.skill) : $0 }
            session.scope.skillIds = session.scope.skillIds.map { $0 == skillId ? id : $0 }
        }
        return id
    }

    /// Put arrived items into their slots, in plan order, stopping at the
    /// first slot whose skill hasn't arrived yet (unless `final`). A slot
    /// whose skill came back short is skipped (no invented question).
    private func place(batches: [UUID: [PracticeItem]], used: inout [UUID: Int], from start: Int, upTo limit: Int,
                       final: Bool) -> Int {
        var slot = start
        var added: [StudyItem] = []
        while slot < min(limit, entries.count) {
            let entry = entries[slot]
            guard let batch = batches[entry.skillId] else {
                if final { slot += 1; continue }
                break
            }
            let next = used[entry.skillId, default: 0]
            if next < batch.count {
                let item = batch[next]
                used[entry.skillId] = next + 1
                states.append(PracticeItemState(item: item))
                itemSkill[item.itemId] = entry.skillId
                added.append(StudyItem(practice: item, skillId: entry.skillId, sourceMessageId: nil, createdAt: now()))
            }
            slot += 1
        }
        if !added.isEmpty {
            bank?.cacheItems(added, on: shelf, epoch: epoch)
            session.itemOrder = states.map(\.item.itemId)
        }
        return slot
    }

    private func restore() {
        guard let bank else {
            phase = .failed(reason: PracticeSessionModel.genericFailure, retryable: false)
            return
        }
        let stored = bank.bank(shelf)
        for id in session.itemOrder {
            guard let cached = stored.item(id: id), let item = cached.practiceItem else { continue }
            var state = PracticeItemState(item: item)
            if cached.reported { state.markReported() }
            if let response = session.responses[id], session.outcomes[id] == nil {
                state.selectedChoiceId = response.choiceId
                state.typedAnswer = response.text ?? ""
            }
            states.append(state)
            itemSkill[id] = cached.skillId
        }
        guard !states.isEmpty else {
            phase = .failed(reason: StudyCopy.shortSession(got: 0, asked: session.requestedCount), retryable: false)
            return
        }
        switch session.state {
        case .submitted, .finished:
            phase = .results
        case .active, .discarded:
            if feedback {
                // Practice: the first question not yet checked. Every one
                // checked (closed before the results): the results, never a
                // graded question reopened blank to be answered again
                // (spec §8 "Record an outcome once").
                guard let next = states.firstIndex(where: { !isSettled($0) }) else {
                    index = 0
                    showResults()
                    return
                }
                index = next
            } else {
                index = min(session.position, states.count - 1)
            }
            phase = .ready
        }
    }

    /// Already checked (an outcome was recorded) or out of every score.
    private func isSettled(_ state: PracticeItemState) -> Bool {
        session.outcomes[state.item.itemId] != nil || state.isExcluded
            || (bank?.bank(shelf).item(id: state.item.itemId)?.isExcluded ?? false)
    }

    // MARK: - Answering (PracticeItemDriving)

    public func select(choiceId: String) {
        guard var state = current, state.acceptsAnswer, state.stage != .grading else { return }
        state.selectedChoiceId = choiceId
        states[index] = state
        holdAnswer(state)
    }

    public func setTypedAnswer(_ text: String) {
        guard var state = current, state.acceptsAnswer else { return }
        state.typedAnswer = text.cappedUTF16(PracticeAnswer.textLimit)
        states[index] = state
        holdAnswer(state)
    }

    /// A test holds its answers (saved, so they survive a relaunch).
    private func holdAnswer(_ state: PracticeItemState) {
        guard !feedback, !reviewing else { return }
        session.responses[state.item.itemId] = Self.response(state.answer)
        persist()
    }

    /// The submission id for `state`'s current answer: the one minted
    /// before, if the same answer went (or was about to go) to the server,
    /// so a retry or a relaunch replay is deduped; otherwise a new one.
    private func submissionId(for state: PracticeItemState) -> String {
        let id = state.item.itemId
        if let stored = session.submissionIds[id], session.responses[id] == Self.response(state.answer) {
            return stored
        }
        return makeId()
    }

    /// Practice: check the answer on screen (then, after a miss, the one
    /// targeted question). In a test this is only for an item opened after
    /// submission that was never graded.
    public func submit() async {
        guard feedback || reviewing else { return }
        guard var state = current else { return }
        // An outcome recorded before a relaunch is final: only a review
        // regrades it, with its stored submission (`openReview`).
        if !reviewing, session.outcomes[state.item.itemId] != nil, state.result == nil { return }
        let newId = submissionId(for: state)
        guard let submission = state.beginSubmit(newId: newId) else { return }
        let itemId = state.item.itemId
        states[index] = state
        session.responses[itemId] = Self.response(submission.response)
        session.submissionIds[itemId] = submission.submissionId
        persist()
        notice = nil
        do {
            let results = try await service.gradePractice(sessionId: try sessionIdProvider(), submissions: [submission])
            guard let i = states.firstIndex(where: { $0.item.itemId == itemId }) else { return }
            guard let result = results.first(where: { $0.submissionId == submission.submissionId }) else {
                states[i].gradeFailed()
                notice = PracticeSessionModel.gradeFailure
                return
            }
            states[i].applyGrade(result)
            record(at: i)
            if states[i].isMiss, i == index { await requestFeedback() }
        } catch {
            guard let i = states.firstIndex(where: { $0.item.itemId == itemId }) else { return }
            states[i].gradeFailed()
            notice = PracticeSessionModel.isCancellation(error)
                ? nil : PracticeSessionModel.message(for: error, fallback: PracticeSessionModel.gradeFailure)
        }
    }

    /// Test: every answered item goes in one request; nothing about any
    /// answer is shown before it. Unanswered items are not graded and not
    /// counted either way.
    public func submitTest() async {
        guard !feedback, !submitting, !loadingMore, phase == .ready else { return }
        submitting = true
        defer { submitting = false }
        notice = nil
        var submissions: [PracticeSubmission] = []
        for i in states.indices where states[i].result == nil {
            var state = states[i]
            let newId = submissionId(for: state)
            guard let submission = state.beginSubmit(newId: newId) else { continue }
            states[i] = state
            session.responses[state.item.itemId] = Self.response(submission.response)
            session.submissionIds[state.item.itemId] = submission.submissionId
            submissions.append(submission)
        }
        persist()
        if !submissions.isEmpty {
            do {
                let results = try await service.gradePractice(sessionId: try sessionIdProvider(),
                                                              submissions: submissions)
                for result in results {
                    guard let i = states.firstIndex(where: { $0.submission?.submissionId == result.submissionId })
                    else { continue }
                    states[i].applyGrade(result)
                    record(at: i)
                }
                // Anything the server didn't answer is the student's again.
                for i in states.indices where states[i].stage == .grading { states[i].gradeFailed() }
            } catch {
                for i in states.indices where states[i].stage == .grading { states[i].gradeFailed() }
                notice = PracticeSessionModel.isCancellation(error)
                    ? nil : PracticeSessionModel.message(for: error, fallback: PracticeSessionModel.gradeFailure)
                return
            }
        }
        session.state = .submitted
        index = 0
        phase = .results
        noteCompleted()
        persist()
    }

    // MARK: - Spec R2 §10: local pilot events (no grades, no skills)

    private var telemetryKind: String {
        switch session.kind {
        case .quickReview: return "quick_review"
        case .test: return "test"
        case .topicPractice: return "topic"
        }
    }

    /// `quiz_completed`, once per session: its results are on screen.
    private func noteCompleted() {
        bank?.telemetry?.record(.quizCompleted, once: session.id.uuidString,
                                ["kind": telemetryKind, "size": String(min(states.count, 99))])
    }

    /// Record a graded outcome once.
    private func record(at i: Int) {
        guard states.indices.contains(i), let result = states[i].result, !states[i].recorded else { return }
        let state = states[i]
        let itemId = state.item.itemId
        let correct = result.outcome == .correct
        if let skillId = itemSkill[itemId], let submissionId = state.submission?.submissionId {
            let attempt = StudyAttempt(itemId: itemId, skillId: skillId, submissionId: submissionId, at: now(),
                                       correct: correct, isFirst: true, serverEligible: result.eligible,
                                       origin: result.origin ?? state.item.origin, reason: result.reason)
            bank?.record(attempt: attempt, item: nil, on: shelf, epoch: epoch)
            if result.eligible, !state.isExcluded {
                bank?.telemetry?.record(.independentSubmission, once: submissionId,
                                        ["origin": attempt.origin == "test" ? "test" : "practice"])
            }
        }
        states[i].markRecorded()
        // The first outcome stands (spec §8): a later answer on the same
        // item is assisted practice in the bank and never rewrites it.
        if session.outcomes[itemId] == nil {
            session.outcomes[itemId] = StudyOutcome(correct: correct, reason: result.reason,
                                                    counted: result.eligible && !state.isExcluded)
        }
        persist()
    }

    public func requestFeedback() async {
        guard var state = current, state.beginFeedback(reply: nil), let submission = state.submission else { return }
        states[index] = state
        _ = await sendFeedback(itemId: state.item.itemId, response: submission.response, turn: 0, token: nil,
                               reply: nil)
    }

    @discardableResult
    public func answerFeedback(_ reply: PracticeAnswer) async -> Bool {
        guard var state = current, let feedback = state.feedback, feedback.isOpen,
              let submission = state.submission else { return false }
        var cleaned = reply
        if case .text(let text) = reply {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).cappedUTF16(CoachReplyPayload.textLimit)
            guard !trimmed.isEmpty else { return false }
            cleaned = .text(trimmed)
        }
        if case .choice(let id) = reply, id != CoachChoice.unsureId,
           !feedback.choices.contains(where: { $0.id == id }) { return false }
        guard state.beginFeedback(reply: cleaned) else { return false }
        states[index] = state
        return await sendFeedback(itemId: state.item.itemId, response: submission.response, turn: feedback.turn,
                                  token: feedback.token, reply: cleaned)
    }

    private func sendFeedback(itemId: String, response: PracticeAnswer, turn: Int, token: String?,
                              reply: PracticeAnswer?) async -> Bool {
        guard let itemToken = current?.item.itemToken else { return false }
        notice = nil
        do {
            let next = try await service.practiceFeedback(sessionId: try sessionIdProvider(), itemToken: itemToken,
                                                          response: response, turn: turn, token: token, reply: reply)
            guard let i = states.firstIndex(where: { $0.item.itemId == itemId }) else { return false }
            let wasExcluded = states[i].isExcluded
            let turnBefore = states[i].feedback?.turn
            states[i].applyFeedback(next)
            if states[i].invalidatedByMerc, !wasExcluded { exclude(at: i, reported: false) }
            guard let next, let turnBefore else { return true }
            return next.turn > turnBefore || next.status != .open
        } catch {
            guard let i = states.firstIndex(where: { $0.item.itemId == itemId }) else { return false }
            states[i].feedbackRequestFailed()
            if case APIError.crisisSupport = error {
                phase = .support
                return false
            }
            if !PracticeSessionModel.isCancellation(error), reply != nil {
                notice = PracticeSessionModel.message(for: error, fallback: PracticeSessionModel.feedbackFailure)
            }
            return false
        }
    }

    public func showExplanation() {
        guard var state = current else { return }
        state.showExplanation()
        states[index] = state
    }

    // MARK: - Moving

    /// Practice: the item on screen is done (graded, reported, invalid).
    public var canAdvance: Bool {
        guard let state = current else { return false }
        if state.result != nil || state.isExcluded { return true }
        if case .invalid = state.stage { return true }
        return false
    }

    public var isLastQuestion: Bool { index >= states.count - 1 && !loadingMore }

    /// "Next question", or the results after the last one. Practice never
    /// adds a question after a correct answer on its own (spec §7).
    public func advance() {
        if feedback {
            if isLastQuestion {
                showResults()
                return
            }
            guard index + 1 < states.count else { return }
            index += 1
        } else {
            guard index + 1 < states.count else { return }
            index += 1
        }
        notice = nil
        reportOutcome = nil
        session.position = index
        persist()
    }

    /// Test: move between questions before submitting.
    public func goBack() {
        guard !feedback, index > 0 else { return }
        index -= 1
        session.position = index
        persist()
    }

    public func goTo(_ i: Int) {
        guard !feedback, states.indices.contains(i) else { return }
        index = i
        session.position = i
        persist()
    }

    public func showResults() {
        if feedback { session.state = .finished }
        session.position = states.count
        phase = .results
        reviewing = false
        noteCompleted()
        persist()
    }

    /// Test results: open one item. A missed item opens with its targeted
    /// reasoning check (spec §7), never a queue of dialogues. An item
    /// graded before a relaunch is fetched again with the SAME submission
    /// (the server dedupes it; the bank never counts it twice).
    public func openReview(_ i: Int) async {
        guard states.indices.contains(i) else { return }
        index = i
        reviewing = true
        phase = .ready
        notice = nil
        let itemId = states[i].item.itemId
        if states[i].result == nil, session.outcomes[itemId] != nil,
           let response = session.responses[itemId], let stored = session.submissionIds[itemId] {
            var state = states[i]
            state.selectedChoiceId = response.choiceId
            state.typedAnswer = response.text ?? ""
            if let submission = state.beginSubmit(newId: stored) {
                states[i] = state
                if let results = try? await service.gradePractice(sessionId: try sessionIdProvider(),
                                                                  submissions: [submission]),
                   let result = results.first(where: { $0.submissionId == submission.submissionId }) {
                    states[i].applyGrade(result)
                    states[i].markRecorded()
                } else {
                    states[i].gradeFailed()
                    notice = PracticeSessionModel.gradeFailure
                }
            }
        }
        if states[i].isMiss, states[i].feedback == nil, !states[i].feedbackInFlight { await requestFeedback() }
    }

    public func backToResults() {
        reviewing = false
        notice = nil
        phase = .results
    }

    /// "Finish": done; nothing more to resume.
    public func finish() {
        session.state = .finished
        persist()
    }

    // MARK: - Results (read only)

    public var results: Results {
        var correct = 0
        var graded = 0
        var ungraded = 0
        var firstMiss: String?
        var firstSlip: String?
        var missed: [StudyPlanEntry] = []
        let stored = bank?.bank(shelf)
        for (offset, state) in states.enumerated() {
            let itemId = state.item.itemId
            guard !state.isExcluded else { continue }
            guard let outcome = session.outcomes[itemId] else {
                ungraded += 1
                continue
            }
            graded += 1
            if outcome.correct {
                correct += 1
                continue
            }
            let skillId = itemSkill[itemId]
            let entry = entries.first { $0.skillId == skillId }
                ?? skillId.flatMap { id in stored?.skill(id: id).map { StudyPlanEntry(skillId: id, skill: $0.payload) } }
            if let entry, !missed.contains(where: { $0.skillId == entry.skillId }) { missed.append(entry) }
            // One key mistake (spec §7): the first miss whose kind the grader
            // knows (a unit, a sign…), else the first miss, with no guessed
            // misconception.
            let name = skillId.flatMap { stored?.skill(id: $0)?.displayName } ?? entry?.skill.skill ?? ""
            let slip = PracticeItemState.slipNote(reason: outcome.reason)
            if firstMiss == nil { firstMiss = StudyCopy.keyMistake(question: offset + 1, slip: nil, skill: name) }
            if firstSlip == nil, let slip {
                firstSlip = StudyCopy.keyMistake(question: offset + 1, slip: slip, skill: name)
            }
        }
        return Results(correct: correct, graded: graded, ungraded: ungraded, keyMistake: firstSlip ?? firstMiss,
                       missedSkills: missed)
    }

    /// "Retry missed skills": new questions on each missed skill (rotating,
    /// up to five), with feedback.
    public var retryPlan: [StudyPlanEntry] {
        let missed = results.missedSkills
        guard !missed.isEmpty else { return [] }
        let count = min(5, max(missed.count, results.graded - results.correct))
        return (0..<count).map { missed[$0 % missed.count] }
    }

    // MARK: - Report a problem

    @discardableResult
    public func report(reason: ReportReason) async -> ChatViewModel.ReportOutcome {
        guard var state = current else { return .failed("There's nothing to report yet.") }
        let first = !state.reported
        state.markReported()
        states[index] = state
        if first { exclude(at: index, reported: true) }
        let outcome: ChatViewModel.ReportOutcome
        if let reporting, let sessionId = try? sessionIdProvider() {
            do {
                try await reporting.reportResponse(
                    content: PracticeSessionModel.reportContent(state), reason: reason,
                    userMessage: PracticeSessionModel.reportUserMessage(state),
                    context: ReportContext(surface: ReportContext.practiceSurface,
                                           appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                           itemId: state.item.itemId),
                    sessionId: sessionId)
                outcome = .sent
            } catch let error as APIError {
                outcome = .failed(error.userFacingMessage)
            } catch {
                outcome = .failed("Couldn't send report. Try again.")
            }
        } else {
            outcome = .failed("Reporting isn't available right now.")
        }
        reportOutcome = outcome
        return outcome
    }

    // MARK: - A replacement (spec §7 Grading)

    /// One fresh question may take the place of a reported or invalid one
    /// (spec §7: "exclude it from scores … and offer a replacement"), once
    /// per question, while the session is being answered.
    public var canReplace: Bool {
        guard phase == .ready, !reviewing, !replacing, !submitting, session.state == .active,
              let state = current, !replacedItemIds.contains(state.item.itemId),
              let skillId = itemSkill[state.item.itemId], skill(for: skillId) != nil else { return false }
        if state.isExcluded { return true }
        if case .invalid = state.stage { return true }
        return false
    }

    public private(set) var replacing = false
    @ObservationIgnored private var replacedItemIds: Set<String> = []

    /// "Get a replacement": one item on the same skill (the Pass 2 request,
    /// one helper call), never a question this session or the bank already
    /// holds, placed right after the reported one and opened. Nothing
    /// usable: the session stays honestly shorter.
    public func replaceCurrent() async {
        guard canReplace, let state = current, let skillId = itemSkill[state.item.itemId],
              let skill = skill(for: skillId) else { return }
        let replacedId = state.item.itemId
        replacing = true
        defer { replacing = false }
        replacedItemIds.insert(replacedId)
        notice = nil
        let cached = bank?.bank(shelf).recentStems(skillId: skillId, limit: .max) ?? []
        let served = Set(states.map { PracticeSessionModel.stem($0.item) }
                         + cached.map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) })
        var avoid: [String] = []
        for stem in states.filter({ itemSkill[$0.item.itemId] == skillId }).map(\.item.question).reversed() + cached
        where !avoid.contains(stem) {
            avoid.append(stem)
        }
        do {
            let request = PracticeItemsRequest(sessionId: try sessionIdProvider(), skill: skill,
                                               mode: feedback ? .practice : .test, count: 1,
                                               avoid: Array(avoid.prefix(PracticeItemsRequest.maxAvoid)), level: level)
            let response = try await service.practiceItems(request)
            guard let item = response.items.first(where: { !served.contains(PracticeSessionModel.stem($0)) }),
                  let at = states.firstIndex(where: { $0.item.itemId == replacedId }) else {
                notice = Self.noReplacement
                return
            }
            states.insert(PracticeItemState(item: item), at: at + 1)
            itemSkill[item.itemId] = skillId
            bank?.cacheItems([StudyItem(practice: item, skillId: skillId, sourceMessageId: nil, createdAt: now())],
                             on: shelf, epoch: epoch)
            if index == at { index = at + 1 }
            reportOutcome = nil
            session.position = index
            persist()
        } catch {
            if case APIError.crisisSupport = error {
                phase = .support
                return
            }
            if PracticeSessionModel.isCancellation(error) { return }
            notice = PracticeSessionModel.message(for: error, fallback: Self.noReplacement)
        }
    }

    static let noReplacement = "Merc couldn't write a replacement just now. This question won't count."

    private func skill(for skillId: UUID) -> CoachSkill? {
        entries.first { $0.skillId == skillId }?.skill ?? bank?.bank(shelf).skill(id: skillId)?.payload
    }

    /// Out of every score, here and in the bank.
    private func exclude(at i: Int, reported: Bool) {
        let itemId = states[i].item.itemId
        bank?.exclude(itemId: itemId, reported: reported, epoch: epoch)
        if var outcome = session.outcomes[itemId] {
            outcome.counted = false
            session.outcomes[itemId] = outcome
        }
        persist()
    }

    // MARK: - Leaving

    /// Leaving would lose work: a session that isn't saved, holding answers
    /// not yet checked (graded ones are already recorded). A saved session
    /// is simply resumable from Study.
    public var leavingLosesWork: Bool {
        guard shelf == .transient || !(bank?.isPersistent ?? false) else { return false }
        guard phase != .results else { return false }
        return states.contains { $0.answer != nil && $0.result == nil }
    }

    /// Discard: the session goes; recorded results stay.
    public func discard() {
        bank?.removeSession(id: session.id)
    }

    // MARK: - Storage

    private func persist() {
        guard !states.isEmpty || resuming else { return }
        session.itemOrder = states.map(\.item.itemId)
        if !entries.isEmpty { session.scope.skillIds = entries.map(\.skillId) }
        bank?.saveSession(session, on: shelf, epoch: epoch)
    }

    /// The practice screen's reading of a failed load, as this screen's phase.
    static func failure(for error: Error) -> Phase {
        switch PracticeSessionModel.failure(for: error) {
        case .support: return .support
        case .failed(let reason, let retryable): return .failed(reason: reason, retryable: retryable)
        case .loading, .ready: return .failed(reason: PracticeSessionModel.genericFailure, retryable: true)
        }
    }

    static func response(_ answer: PracticeAnswer?) -> StudyResponse? {
        switch answer {
        case .choice(let id)?: return StudyResponse(choiceId: id)
        case .text(let text)?: return StudyResponse(text: text)
        case nil: return nil
        }
    }
}
