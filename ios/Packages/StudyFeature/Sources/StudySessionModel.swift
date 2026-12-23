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
/// so reopening it never changes a score.
///
/// Loading: the questions are written by a job on the server
/// (`PracticeJobRun`). The set opens on the first one and the others join it;
/// a dropped connection, the app in the background or a relaunch only pauses
/// that. A question that can't be written makes a shorter set, never a failed
/// one. A server without jobs is asked as before (`loadByPlan`).
///
/// Saving: questions arriving save nothing. The set waits outside the bank
/// (`PendingPracticeSet`) with its answers so far, and the first graded
/// answer puts the skill, the questions, the attempt and the session in the
/// bank in one write. Either way it resumes after a relaunch (items, order,
/// position, answers, submission ids).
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
    /// `saved` becomes `transient` if the student turns saving off before the
    /// first answer on a topic that isn't saved.
    public private(set) var shelf: StudyBankModel.Shelf
    public private(set) var phase: Phase = .loading
    public private(set) var states: [PracticeItemState] = []
    /// The item on screen.
    public private(set) var index = 0
    /// Test results: an item opened for review.
    public private(set) var reviewing = false
    public private(set) var notice: String?
    /// More questions are still being written.
    public private(set) var loadingMore = false
    /// Why the next questions stopped coming, when the ones here are fine
    /// (a lost connection); `retryLoad` goes on from there.
    public private(set) var stalled: Stalled?
    public struct Stalled: Equatable, Sendable {
        public let reason: String
        public let retryable: Bool
    }
    /// A question the student was waiting for is here (spoken once).
    public private(set) var arrival: PracticeArrival?
    public private(set) var submitting = false
    /// Slots that got no valid item (an honest shorter session).
    public private(set) var shortfall = 0
    public private(set) var reportOutcome: ChatViewModel.ReportOutcome?
    /// Graded answers the device couldn't save yet, oldest first.
    private var unsaved: [StudyAttempt] = []
    /// A checked answer isn't saved: the screen says so and offers another try.
    public var saveFailed: Bool { !unsaved.isEmpty }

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
    /// Every question of the set as the bank would keep it, by item id.
    @ObservationIgnored private var kept: [String: StudyItem] = [:]
    /// The job's questions by their place in it.
    @ObservationIgnored private var jobItemIds: [Int: String] = [:]
    @ObservationIgnored private var lastError: Error?
    /// Topic practice on a skill not saved yet: it is saved with the first
    /// graded answer, never by questions arriving or a failed load.
    @ObservationIgnored private(set) var pendingSkill: PendingStudySkill?
    /// The questions still being written, and the connection to them.
    @ObservationIgnored private var job: PendingPracticeJob?
    @ObservationIgnored private var run: PracticeJobRun?
    /// Questions already asked before this set, by skill; none comes back.
    @ObservationIgnored private var seenBefore: [UUID: Set<String>]?
    /// Each question's place in the set as planned.
    @ObservationIgnored private var places: [String: Int] = [:]
    /// The last question the student has had on screen: nothing is put
    /// before it.
    @ObservationIgnored private var furthest = 0
    /// The student left; nothing that arrives now is kept.
    @ObservationIgnored private var hasLeft = false
    /// The student took the questions here as the set.
    @ObservationIgnored private var hasEnough = false
    @ObservationIgnored var jobPolicy = PracticeJobPolicy()
    /// The set couldn't be kept for a relaunch (the device refused).
    @ObservationIgnored private var holdFailed = false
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
                pendingSkill: PendingStudySkill? = nil,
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

    /// An unfinished session: one waiting for its first answer, or one from
    /// the bank.
    public init(resume session: StudySession, shelf: StudyBankModel.Shelf, bank: StudyBankModel,
                service: PracticeServing, reporting: Reporting?,
                sessionIdProvider: @escaping @Sendable () throws -> String) {
        let stored = bank.bank(shelf)
        let waiting = bank.pendingSet(id: session.id, on: shelf)
        var session = waiting?.session ?? session
        if waiting != nil, let saved = stored.session(id: session.id) {
            // What the bank recorded stands, whichever copy is newer.
            session.outcomes.merge(saved.outcomes) { _, recorded in recorded }
        }
        let newSkill = waiting?.newSkill
        self.job = waiting?.job
        self.session = session
        self.pendingSkill = newSkill
        // With questions still to come, the plan is the job's, slot by slot.
        let planned = waiting?.job?.slots.sorted { $0.position < $1.position }.map(\.skillId)
        self.entries = (planned ?? session.scope.skillIds).compactMap { id in
            let skill = stored.skill(id: id)?.payload ?? (newSkill?.id == id ? newSkill?.skill : nil)
            return skill.map { StudyPlanEntry(skillId: id, skill: $0) }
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
            await resumeJob()
        } else {
            await load()
        }
    }

    /// "Try again": nothing could be written, or the rest stopped coming. A
    /// job that is still going is picked up where it is. Not while a test is
    /// being graded: questions that came then would be part of a test the
    /// student never saw them in.
    public func retryLoad() async {
        guard states.isEmpty || stalled != nil, !loadingMore, !submitting else { return }
        hasLeft = false
        await load()
    }

    private func load() async {
        if case .failed = phase { phase = .loading }
        notice = nil
        stalled = nil
        loadingMore = true
        shortfall = 0
        lastError = nil
        hasEnough = false
        defer { loadingMore = false }
        if let jobs = service as? PracticeJobService, entries.count <= PracticeJobRequest.maxTotal,
           await loadByJob(jobs) { return }
        if let planService = service as? PracticePlanServing, await loadByPlan(planService) {
            // Loaded (or failed honestly) with one call per five questions.
        } else {
            guard phase != .support else { return }
            await loadPerSkill()
        }
        guard phase != .support, !isStopped else { return }
        shortfall = max(0, entries.count - states.count)
        guard !states.isEmpty else {
            phase = lastError.map(Self.failure(for:))
                ?? .failed(reason: StudyCopy.shortSession(got: 0, asked: entries.count), retryable: true)
            noteLoaded()
            return
        }
        if phase == .loading { phase = .ready }
        noteLoaded()
        persist()
    }

    /// `practice_started` when the first question is on screen, or
    /// `practice_failed` when none came; once per set. A crisis is neither.
    private func noteLoaded() {
        guard !resuming, phase != .support else { return }
        bank?.telemetry?.report(states.isEmpty ? .practiceFailed : .practiceStarted, once: session.id.uuidString)
    }

    private var isStopped: Bool { hasLeft || hasEnough || Task.isCancelled }

    // MARK: - The practice job

    /// The set as one job (docs/r2-fixes/CONTRACT-PASS1.md section 4). False:
    /// this server has no jobs, so ask it the older way.
    private func loadByJob(_ service: PracticeJobService) async -> Bool {
        if let run, let id = run.jobId, id == job?.id, !run.isOver, !run.isCancelled {
            await follow(run)
            return true
        }
        let groups = groupedBySkill(Array(entries.enumerated()))
        do {
            // A run whose job was never confirmed keeps its request id, so a
            // lost answer doesn't make a second job.
            let run: PracticeJobRun
            if let unopened = self.run, unopened.jobId == nil, !unopened.isCancelled {
                run = unopened
            } else {
                let plan = PracticePlanRequest(
                    sessionId: try sessionIdProvider(),
                    entries: groups.map { group in
                        (skill: group.entry.skill, count: group.positions.count,
                         avoid: recentStems(group.entry, limit: PracticeItemsRequest.maxAvoid))
                    },
                    mode: feedback ? .practice : .test, level: level, basis: basis, maxTotal: PracticeJobRequest.maxTotal)
                run = PracticeJobRun(service: service,
                                     request: PracticeJobRequest(plan, requestId: UUID().uuidString), policy: jobPolicy)
                self.run = run
            }
            try await run.open()
            guard self.run === run, let id = run.jobId else { return true }
            guard !isErased else { leave(); return true }
            job = PendingPracticeJob(id: id, slots: groups.flatMap { group in
                group.positions.map { PendingPracticeJob.Slot(skillId: group.entry.skillId, position: $0) }
            })
            persist()
            await follow(run)
        } catch PracticeError.jobsUnsupported {
            run = nil
            return false
        } catch {
            // The student stopped it: that is already dealt with.
            if self.run != nil || !PracticeSessionModel.isCancellation(error) { stopped(by: error) }
        }
        return true
    }

    /// The set was closed (or the app was) while its questions were being
    /// written: get those that came since, and wait for the others.
    private func resumeJob() async {
        guard let job else { return }
        guard let service = service as? PracticeJobService, session.state == .active,
              let sessionId = try? sessionIdProvider() else {
            forgetJob()
            settle()
            return
        }
        loadingMore = true
        defer { loadingMore = false }
        let run = PracticeJobRun(service: service, jobId: job.id, sessionId: sessionId, policy: jobPolicy)
        self.run = run
        await follow(run)
    }

    private func follow(_ run: PracticeJobRun) async {
        if seenBefore == nil {
            seenBefore = Dictionary(entries.map { entry in
                (entry.skillId, Set(recentStems(entry, limit: .max)
                    .map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) }))
            }, uniquingKeysWith: { first, _ in first })
        }
        do {
            let end = try await run.follow(onItems: { [weak self] items in self?.arrived(items, from: run) ?? false },
                                           onChecking: { [weak self] in self?.checking($0, from: run) })
            guard self.run === run else { return }
            forgetJob()
            if end?.crisis == true {
                phase = .support
                persist()
                return
            }
            // Fewer questions than planned is a shorter set, not a failure.
            shortfall = max(0, entries.count - states.count)
            if states.isEmpty { lastError = end?.error }
        } catch PracticeError.jobNotFound {
            guard self.run === run else { return }
            // A day old, or erased: what is here is what there is.
            forgetJob()
            if states.isEmpty { lastError = PracticeError.jobNotFound }
        } catch {
            if self.run === run { stopped(by: error) }
            return
        }
        settle()
    }

    /// Open the set on what it has, or say why it has nothing.
    private func settle() {
        if states.isEmpty {
            phase = lastError.map(Self.failure(for:))
                ?? .failed(reason: StudyCopy.shortSession(got: 0, asked: entries.count), retryable: true)
            noteLoaded()
        } else if phase == .loading {
            // Picked up again with every question checked, and no other came.
            showResults()
            return
        }
        persist()
    }

    /// The questions stopped coming: the student left, a crisis answer, or a
    /// connection that didn't come back (the job goes on; so can the set).
    private func stopped(by error: Error) {
        if PracticeSessionModel.isCancellation(error) {
            leave()
            return
        }
        if case APIError.crisisSupport = error {
            forgetJob()
            phase = .support
            persist()
            return
        }
        let failure = Self.failure(for: error)
        if !states.isEmpty, case .failed(let reason, let retryable) = failure {
            stalled = Stalled(reason: reason, retryable: retryable)
        }
        // Nothing left to answer here: the screen says what happened. With
        // questions to answer, only the row under them does.
        if phase == .loading {
            phase = failure
            noteLoaded()
        }
    }

    /// Questions of the job, new or seen again: each goes to its place once.
    /// False: nobody wants them any more.
    private func arrived(_ items: [PracticeJobItem], from run: PracticeJobRun) -> Bool {
        guard self.run === run, !hasLeft, let job else { return false }
        guard !isErased else {
            leave()
            return false
        }
        furthest = max(furthest, index)
        for item in items { jobItemIds[item.index] = item.item.itemId }
        for known in items where job.slots.indices.contains(known.index) && kept[known.item.itemId] != nil {
            places[known.item.itemId] = job.slots[known.index].position
        }
        let waiting = isWaitingForNext
        var placed = false
        for arrived in items where job.slots.indices.contains(arrived.index) {
            let item = arrived.item
            let slot = job.slots[arrived.index]
            let stem = PracticeSessionModel.stem(item)
            // Never one already here, or asked before (the server's `avoid`
            // holds five a skill); nor one on a topic removed meanwhile.
            guard !states.contains(where: { $0.item.itemId == item.itemId || PracticeSessionModel.stem($0.item) == stem }),
                  seenBefore?[slot.skillId]?.contains(stem) != true, skill(for: slot.skillId) != nil else { continue }
            places[item.itemId] = slot.position
            // In the planned order among those the student hasn't got to.
            let open = states.isEmpty ? 0 : furthest + 1
            let at = states.indices.dropFirst(open)
                .first { places[states[$0].item.itemId, default: -1] > slot.position } ?? states.count
            states.insert(PracticeItemState(item: item), at: at)
            kept[item.itemId] = StudyItem(practice: item, skillId: slot.skillId, sourceMessageId: nil, createdAt: now())
            placed = true
        }
        // Every question is here: from now on the job only checks them.
        if !states.isEmpty, job.slots.indices.allSatisfy({ jobItemIds[$0] != nil }) {
            run.settle()
            shortfall = max(0, entries.count - states.count)
            loadingMore = false
        }
        guard placed else { return true }
        if phase == .loading {
            index = states.firstIndex { !isSettled($0) } ?? index
            furthest = index
            phase = .ready
            noteLoaded()
            announceArrival(at: index)
        } else if waiting {
            announceArrival(at: index + 1)
        }
        persist()
        return true
    }

    /// The questions the server is checking right now ("Merc is checking his
    /// work…" on them, and on no other).
    private func checking(_ indexes: Set<Int>, from run: PracticeJobRun) {
        guard self.run === run || indexes.isEmpty else { return }
        let ids = Set(indexes.compactMap { jobItemIds[$0] })
        for i in states.indices where states[i].isBeingChecked != ids.contains(states[i].item.itemId) {
            states[i].setBeingChecked(ids.contains(states[i].item.itemId))
        }
    }

    private func announceArrival(at i: Int) {
        guard states.indices.contains(i) else { return }
        arrival = PracticeArrival(itemId: states[i].item.itemId, text: StudyCopy.questionReady(i))
    }

    /// The student is done with the last question here and more are coming.
    public var isWaitingForNext: Bool {
        guard phase == .ready, !reviewing, loadingMore, index == states.count - 1 else { return false }
        return feedback ? canAdvance : true
    }

    /// "Delete my data" or "Clear saved topics" since this set began.
    private var isErased: Bool { bank.map { $0.epoch != epoch } ?? false }

    /// Nothing more will come from the job.
    private func forgetJob() {
        job = nil
        run = nil
    }

    /// Stop writing: the questions here are the set.
    public func stopWriting() {
        guard run != nil || job != nil || loadingMore else { return }
        hasEnough = true
        run?.cancel()
        forgetJob()
        loadingMore = false
        stalled = nil
        persist()
    }

    /// The student closed the set. What it has can be picked up again; the
    /// questions still being written are stopped on the server.
    public func leave() {
        hasLeft = true
        stopWriting()
        if phase == .loading { phase = .failed(reason: PracticeSessionModel.genericFailure, retryable: true) }
    }

    /// The app is on screen again: ask for the job as it is now, and go on
    /// with it if the connection was given up meanwhile.
    public func returnedToForeground() async {
        guard let run, !hasLeft else { return }
        if loadingMore {
            run.wake()
        } else if run.jobId != nil {
            await retryLoad()
        }
    }

    /// The set's skills in order of first appearance, with each one's places.
    private func groupedBySkill(_ slots: [(offset: Int, element: StudyPlanEntry)])
        -> [(entry: StudyPlanEntry, positions: [Int])] {
        var groups: [(entry: StudyPlanEntry, positions: [Int])] = []
        for (position, entry) in slots {
            if let i = groups.firstIndex(where: { $0.entry.skillId == entry.skillId }) {
                groups[i].positions.append(position)
            } else {
                groups.append((entry, [position]))
            }
        }
        return groups
    }

    // MARK: - A server without jobs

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
            let served = Set(states.map { PracticeSessionModel.stem($0.item) })
            do {
                // The server's `avoid` holds five stems per skill; an earlier
                // question past that window (maybe coached or explained) must
                // not come back as a fresh one (spec §8 "meaningfully
                // different"): such an item is dropped, the session is shorter.
                let seen = Dictionary(uniqueKeysWithValues: groups.map { group in
                    (group.0.skillId, Set(recentStems(group.0, limit: .max)
                        .map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) }))
                })
                let request = PracticePlanRequest(
                    sessionId: try sessionIdProvider(),
                    entries: groups.map { group in
                        (skill: group.0.skill, count: group.1,
                         avoid: recentStems(group.0, limit: PracticeItemsRequest.maxAvoid))
                    },
                    mode: feedback ? .practice : .test, level: level, basis: basis)
                let response = try await planService.practicePlan(request)
                for (index, group) in groups.enumerated() {
                    let items = response.items.filter { $0.planIndex == index }.map(\.item)
                        .filter { !served.contains(PracticeSessionModel.stem($0)) }
                        .filter { !(seen[group.0.skillId]?.contains(PracticeSessionModel.stem($0)) ?? false) }
                    batches[group.0.skillId, default: []] += Array(items.prefix(group.1))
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
            if isStopped { return true }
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
            if phase == .support || isStopped { return }
            batches[entry.skillId] = items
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
            let cached = recentStems(entry, limit: .max)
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

    private func recentStems(_ entry: StudyPlanEntry, limit: Int) -> [String] {
        bank?.recentStems(skillId: entry.skillId, skill: entry.skill, limit: limit, on: shelf) ?? []
    }

    /// The set's skill is in the bank now, as `id` (its own, or that of the
    /// same skill saved meanwhile: every slot and question moves to it).
    private func adopt(_ id: UUID) {
        guard let pending = pendingSkill else { return }
        pendingSkill = nil
        if id != pending.id { moveSkill(pending.id, to: id) }
    }

    /// One skill became another: everything here on `old` is on `id` now.
    private func moveSkill(_ old: UUID, to id: UUID) {
        entries = entries.map { $0.skillId == old ? StudyPlanEntry(skillId: id, skill: $0.skill) : $0 }
        session.scope.skillIds = session.scope.skillIds.map { $0 == old ? id : $0 }
        for (key, item) in kept where item.skillId == old { kept[key]?.skillId = id }
        for i in unsaved.indices where unsaved[i].skillId == old { unsaved[i].skillId = id }
        if var next = job {
            for i in next.slots.indices where next.slots[i].skillId == old { next.slots[i].skillId = id }
            job = next
        }
        if let seen = seenBefore?.removeValue(forKey: old) { seenBefore?[id] = seen }
    }

    /// The bank doesn't have this answer's skill. It became another one, or
    /// (nobody removed it) it was never saved: then it is saved with the
    /// answer, as a new topic's is. An answer is dropped only when the
    /// student removed its topic, or erased everything.
    private func findSkill(of attempt: StudyAttempt, in bank: StudyBankModel) {
        let id = attempt.skillId
        guard pendingSkill == nil, bank.bank(shelf).skill(id: id) == nil else { return }
        if let kept = bank.mergedSkill(id) {
            moveSkill(id, to: kept)
        } else if !bank.isGone(skillId: id), let entry = entries.first(where: { $0.skillId == id }) {
            pendingSkill = PendingStudySkill(id: id, skill: entry.skill, origin: basis == .starter ? .starter : .topic)
            settleShelf()
        }
    }

    /// Put arrived items into their slots, in plan order, stopping at the
    /// first slot whose skill hasn't arrived yet (unless `final`). A slot
    /// whose skill came back short is skipped (no invented question).
    private func place(batches: [UUID: [PracticeItem]], used: inout [UUID: Int], from start: Int, upTo limit: Int,
                       final: Bool) -> Int {
        var slot = start
        let before = states.count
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
                kept[item.itemId] = StudyItem(practice: item, skillId: entry.skillId, sourceMessageId: nil,
                                              createdAt: now())
            }
            slot += 1
        }
        // Kept to be picked up later, not saved: nobody has answered yet.
        if states.count > before { persist() }
        return slot
    }

    private func restore() {
        guard let bank else {
            phase = .failed(reason: PracticeSessionModel.genericFailure, retryable: false)
            return
        }
        let stored = bank.bank(shelf)
        let waiting = bank.pendingSet(id: session.id, on: shelf)?.items ?? []
        for id in session.itemOrder {
            guard let cached = stored.item(id: id) ?? waiting.first(where: { $0.id == id }),
                  let item = cached.practiceItem else { continue }
            var state = PracticeItemState(item: item)
            if cached.reported { state.markReported() }
            if let response = session.responses[id], session.outcomes[id] == nil {
                state.selectedChoiceId = response.choiceId
                state.typedAnswer = response.text ?? ""
            }
            states.append(state)
            kept[id] = cached
        }
        guard !states.isEmpty else {
            // Closed before the first question came: `resumeJob` gets it.
            if job != nil { return }
            phase = .failed(reason: StudyCopy.shortSession(got: 0, asked: session.requestedCount), retryable: false)
            return
        }
        furthest = states.lastIndex { session.responses[$0.item.itemId] != nil } ?? 0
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
                    if job != nil {   // more may have come since
                        furthest = states.count - 1
                        return
                    }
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
            || (kept[state.item.itemId]?.isExcluded ?? false)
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
        let itemId = state.item.itemId, response = Self.response(state.answer)
        // Another answer than the one sent: a submission of its own.
        if session.responses[itemId] != response {
            session.submissionIds[itemId] = nil
            session.submittedAt?[itemId] = nil
        }
        session.responses[itemId] = response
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

    /// Keep what is about to be sent, and when that answer was first sent.
    private func note(_ submission: PracticeSubmission, for itemId: String, at date: Date) {
        if session.submissionIds[itemId] != submission.submissionId || session.submittedAt?[itemId] == nil {
            session.submittedAt = (session.submittedAt ?? [:]).merging([itemId: date]) { $1 }
        }
        session.responses[itemId] = Self.response(submission.response)
        session.submissionIds[itemId] = submission.submissionId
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
        note(submission, for: itemId, at: now())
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
            applyGrade(result, at: i)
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
        let sent = now()
        for i in states.indices where states[i].result == nil {
            var state = states[i]
            let newId = submissionId(for: state)
            guard let submission = state.beginSubmit(newId: newId) else { continue }
            states[i] = state
            // A millisecond apart, so their order survives saving.
            note(submission, for: state.item.itemId, at: sent.addingTimeInterval(0.001 * Double(submissions.count)))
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
                    applyGrade(result, at: i)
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
        stopWriting()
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
        bank?.telemetry?.report(.practiceFinished, once: session.id.uuidString)
    }

    /// A grade: its item is kept with whether the explanation was checked.
    private func applyGrade(_ result: PracticeGradeResult, at i: Int) {
        states[i].applyGrade(result)
        guard let graded = states[i].result else { return }
        let itemId = states[i].item.itemId
        kept[itemId]?.checked = graded.checked
        kept[itemId]?.steps = graded.steps
    }

    /// Record a graded outcome once.
    private func record(at i: Int) {
        guard states.indices.contains(i), let result = states[i].result, !states[i].recorded else { return }
        let state = states[i]
        let itemId = state.item.itemId
        let correct = result.outcome == .correct
        states[i].markRecorded()
        // The first outcome stands (spec §8): a later answer on the same
        // item is assisted practice in the bank and never rewrites it.
        if session.outcomes[itemId] == nil {
            session.outcomes[itemId] = StudyOutcome(correct: correct, reason: result.reason,
                                                    counted: result.eligible && !state.isExcluded)
        }
        if let skillId = kept[itemId]?.skillId, let submissionId = state.submission?.submissionId {
            let attempt = StudyAttempt(itemId: itemId, skillId: skillId, submissionId: submissionId,
                                       at: min(session.submittedAt?[itemId] ?? now(), now()),
                                       correct: correct, isFirst: true, serverEligible: result.eligible,
                                       origin: result.origin ?? state.item.origin, reason: result.reason)
            unsaved.append(attempt)
            if result.eligible, !state.isExcluded {
                bank?.telemetry?.record(.independentSubmission, once: submissionId,
                                        ["origin": attempt.origin == "test" ? "test" : "practice"])
            }
        }
        retrySave()
    }

    /// Save what isn't saved yet (after each grade, and "Try saving again"),
    /// one write per answer. The answers keep their submission ids, so none
    /// can count twice; one the device refuses stays here, and in the set
    /// that waits outside the bank it is still an answer to check.
    public func retrySave() {
        settleShelf()
        while let bank, let next = unsaved.first {
            findSkill(of: next, in: bank)
            guard let attempt = unsaved.first else { break }   // (on the skill it became)
            let answer = StudyGradedAnswer(attempt: attempt, items: states.compactMap { kept[$0.item.itemId] },
                                           skill: pendingSkill?.id == attempt.skillId ? pendingSkill : nil,
                                           session: storedSession(leavingOut: Set(unsaved.dropFirst().map(\.itemId))))
            do {
                let outcome = try bank.commit(answer, on: shelf, epoch: epoch)
                unsaved.removeFirst()
                switch outcome {
                case .recorded(let skillId), .duplicate(let skillId): adopt(skillId)
                case .dropped: break   // removed by the student, or erased
                }
            } catch {
                break
            }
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

    /// There is a next question to go to.
    public var hasNext: Bool { index + 1 < states.count }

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
        furthest = max(furthest, index)
        index -= 1
        session.position = index
        persist()
    }

    public func goTo(_ i: Int) {
        guard !feedback, states.indices.contains(i) else { return }
        furthest = max(furthest, index)
        index = i
        session.position = i
        persist()
    }

    public func showResults() {
        stopWriting()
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
                    applyGrade(result, at: i)
                    states[i].markRecorded()
                    persist()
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
            let skillId = kept[itemId]?.skillId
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
    public func report(reason: ReportReason, explanation: Bool = false) async -> ChatViewModel.ReportOutcome {
        guard var state = current else { return .failed("There's nothing to report yet.") }
        let first = !state.reported
        state.markReported()
        states[index] = state
        if first { exclude(at: index, reported: true) }
        let outcome: ChatViewModel.ReportOutcome
        if let reporting, let sessionId = try? sessionIdProvider() {
            do {
                try await reporting.reportResponse(
                    content: PracticeSessionModel.reportContent(state, explanation: explanation), reason: reason,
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
              let skillId = kept[state.item.itemId]?.skillId, skill(for: skillId) != nil else { return false }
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
        guard canReplace, let state = current, let skillId = kept[state.item.itemId]?.skillId,
              let skill = skill(for: skillId) else { return }
        let replacedId = state.item.itemId
        replacing = true
        defer { replacing = false }
        replacedItemIds.insert(replacedId)
        notice = nil
        let cached = recentStems(StudyPlanEntry(skillId: skillId, skill: skill), limit: .max)
        let served = Set(states.map { PracticeSessionModel.stem($0.item) }
                         + cached.map { $0.cappedUTF16(PracticeItemsRequest.maxAvoidLength) })
        var avoid: [String] = []
        for stem in states.filter({ kept[$0.item.itemId]?.skillId == skillId }).map(\.item.question).reversed() + cached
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
            kept[item.itemId] = StudyItem(practice: item, skillId: skillId, sourceMessageId: nil, createdAt: now())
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
        if reported { kept[itemId]?.reported = true } else { kept[itemId]?.invalidated = true }
        bank?.exclude(itemId: itemId, reported: reported, epoch: epoch)
        if var outcome = session.outcomes[itemId] {
            outcome.counted = false
            session.outcomes[itemId] = outcome
        }
        persist()
    }

    // MARK: - Leaving

    /// Leaving would lose work: checked answers the device has refused twice
    /// over (the bank and the waiting set), or a session that isn't saved,
    /// holding answers not yet checked (graded ones are already recorded). A
    /// session kept on this device is simply resumable from Study.
    public var leavingLosesWork: Bool {
        if losesCheckedAnswers { return true }
        guard shelf == .transient || holdFailed || !(bank?.isPersistent ?? false) else { return false }
        guard phase != .results else { return false }
        return states.contains { $0.answer != nil && $0.result == nil }
    }

    /// Only this run has them: nothing could be written.
    public var losesCheckedAnswers: Bool { saveFailed && holdFailed }

    /// Discard: the session goes; recorded results stay.
    public func discard() {
        bank?.removeSession(id: session.id)
    }

    // MARK: - Storage

    /// The session as it may be written: an answer whose save failed isn't
    /// settled yet, so picking the set up again checks it again (the same
    /// submission) instead of losing it.
    private func storedSession(leavingOut itemIds: Set<String>) -> StudySession {
        var stored = session
        for id in itemIds { stored.outcomes[id] = nil }
        if !itemIds.isEmpty { stored.state = .active }
        return stored
    }

    private func settleShelf() {
        guard shelf == .saved, let bank, let new = pendingSkill, bank.epoch == epoch else { return }
        shelf = bank.shelf(for: new.skill)
    }

    /// Keep where the student is. In the bank once an answer put the session
    /// there; until then, and for anything the bank doesn't have, in the set
    /// that waits outside it. This never adds a skill, a question or a
    /// session to the bank: only a graded answer does (`retrySave`).
    private func persist() {
        guard !states.isEmpty || resuming || started else { return }
        settleShelf()
        session.itemOrder = states.map(\.item.itemId)
        if !entries.isEmpty { session.scope.skillIds = entries.map(\.skillId) }
        guard let bank else { return }
        let stored = storedSession(leavingOut: Set(unsaved.map(\.itemId)))
        bank.saveSession(stored, on: shelf, epoch: epoch)
        let set = PendingPracticeSet(session: stored, items: states.compactMap { kept[$0.item.itemId] },
                                     newSkill: pendingSkill, job: job)
        holdFailed = !bank.hold(set, on: shelf, epoch: epoch)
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
