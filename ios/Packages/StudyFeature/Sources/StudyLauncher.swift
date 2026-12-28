import Foundation
import Observation
import ChatFeature
import NetworkingKit
import PersistenceKit

/// What Study and Progress need to start practice: the bank, the practice
/// routes, reporting and the session id. Built once by AppFeature and shared
/// by both tabs, so a session started from either looks the same.
@MainActor
@Observable
public final class StudyLauncher {
    /// A sheet showing one session (its own identity, so "Retry missed
    /// skills" swaps in a new session cleanly).
    public struct ActiveSession: Identifiable {
        public let id: UUID
        public let model: StudySessionModel
    }

    public let bank: StudyBankModel
    /// The practice routes answer (server `COACH_ENABLED`). False: saved data
    /// is shown, practice buttons say it isn't available.
    @ObservationIgnored public var isAvailable: @MainActor () -> Bool

    /// Test dates and review reminders (nil: `R2Flag.testDates` is off).
    @ObservationIgnored public var reviews: ReviewPlanModel?

    public var activeSession: ActiveSession?
    public var singleSkill: PracticeLaunch?

    @ObservationIgnored let service: PracticeServing
    @ObservationIgnored let reporting: Reporting?
    @ObservationIgnored let sessionIdProvider: @Sendable () throws -> String
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored let policy = SelectionPolicy()
    /// `LoopProgressView`: what it showed last.
    @ObservationIgnored var progressSeen: ProgressSeen?

    public init(bank: StudyBankModel, service: PracticeServing, reporting: Reporting?,
                sessionIdProvider: @escaping @Sendable () throws -> String,
                isAvailable: @escaping @MainActor () -> Bool) {
        self.bank = bank
        self.service = service
        self.reporting = reporting
        self.sessionIdProvider = sessionIdProvider
        self.isAvailable = isAvailable
    }

    /// At launch, so what is earned before Progress is first opened is news there.
    public func noteProgress(_ loop: StudyLoopStore) {
        guard progressSeen == nil else { return }
        let state = LoopProgress(saved: bank.data, transient: bank.transient, tests: reviews?.tests ?? [], now: now(), calendar: .current)
        progressSeen = ProgressSeen(state, days: loop.week.days)
    }

    nonisolated public static let reviewSize = 5

    /// Saved skills to review (Quick review needs at least one).
    public var canQuickReview: Bool { !bank.data.skills.isEmpty }

    /// "Practice this week's questions": up to five questions on saved
    /// skills, picked by `SelectionPolicy` (recent misses, untested, due).
    public func startQuickReview() {
        start(kind: .quickReview, title: "Quick review", scope: StudyScope(), count: Self.reviewSize, feedback: true)
    }

    /// "Build a test" over saved skills: a subject, optionally a topic.
    public func startTest(subject: String?, topic: String?, count: Int, feedback: Bool) {
        let title = [subject, topic].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        start(kind: .test, title: title.isEmpty ? "Test" : title,
              scope: StudyScope(subject: subject, topic: topic), count: count, feedback: feedback)
    }

    /// A skill with no saved history ("Choose a topic", a starter): topic
    /// practice, labelled as such. Saved when saving is on, else this run
    /// only. A typed topic naming a person or a school is never saved. A
    /// skill new to its shelf is saved with the first graded answer
    /// (`PendingStudySkill`): a set that fails to load, or that nobody
    /// answers, leaves no subject behind.
    public func startTopic(_ skill: CoachSkill, origin: StudySkill.Origin, count: Int = reviewSize,
                           feedback: Bool = true) {
        guard StudyBankData.isSavable(skill) else { return }
        let shelf: StudyBankModel.Shelf = TopicParser.hasPersonalDetails(skill) ? .transient : bank.shelf(for: skill)
        let existing = bank.bank(shelf).skill(matching: skill)?.id
        let pending = existing == nil ? PendingStudySkill(skill: skill, origin: origin) : nil
        guard let id = existing ?? pending?.id else { return }
        let entries = Array(repeating: StudyPlanEntry(skillId: id, skill: skill), count: count)
        let name = skill.skill.isEmpty ? skill.subject : "\(skill.subject) · \(skill.skill)"
        present(StudySessionModel(kind: .topicPractice, title: "\(StudyCopy.topicPracticeLabel): \(name)",
                                  scope: StudyScope(skillIds: [id]), feedback: feedback, entries: entries,
                                  basis: origin == .starter ? .starter : .topic, pendingSkill: pending,
                                  shelf: shelf, bank: bank, service: service, reporting: reporting,
                                  sessionIdProvider: sessionIdProvider))
    }

    /// One skill, one fresh item at a time (Progress's "Practice", a recent
    /// skill): the Pass 2 practice screen.
    public func practice(skill: StudySkill) {
        singleSkill = PracticeLaunch(skill: skill.payload, sourceQuestion: nil, source: .study)
    }

    /// A review that is due: one new question, answered without help.
    public func review(skillId: UUID) {
        guard let skill = bank.data.skill(id: skillId) else { return }
        singleSkill = PracticeLaunch(skill: skill.payload, sourceQuestion: nil, source: .review)
    }

    /// A new session on these slots ("Retry missed skills", "Try a harder one").
    public func startFollowUp(from model: StudySessionModel, entries: [StudyPlanEntry], harder: Bool) {
        guard !entries.isEmpty else { return }
        // Answers the device refused go first. If it still refuses, their
        // topic isn't saved yet: the new set brings it along too.
        model.retrySave()
        let known = bank.bank(model.shelf)
        let entries = entries.map { entry in
            guard entry.skillId != model.pendingSkill?.id, known.skill(id: entry.skillId) == nil,
                  let saved = known.skill(matching: entry.skill) else { return entry }
            return StudyPlanEntry(skillId: saved.id, skill: entry.skill)
        }
        present(StudySessionModel(kind: model.session.kind, title: model.session.title, scope: model.session.scope,
                                  feedback: true, entries: entries, level: harder ? .challenge : nil,
                                  basis: model.basis, pendingSkill: model.pendingSkill, shelf: model.shelf, bank: bank, service: service, reporting: reporting,
                                  sessionIdProvider: sessionIdProvider))
    }

    public func resume(_ session: StudySession, shelf: StudyBankModel.Shelf) {
        present(StudySessionModel(resume: session, shelf: shelf, bank: bank, service: service,
                                  reporting: reporting, sessionIdProvider: sessionIdProvider))
    }

    public func makePracticeModel(for launch: PracticeLaunch) -> PracticeSessionModel {
        PracticeSessionModel(launch: launch, service: service, reporting: reporting,
                             sessionIdProvider: sessionIdProvider, results: bank.practiceResults(for: launch),
                             telemetry: bank.telemetry)
    }

    /// The plan for a scope, as slots on real saved skills (empty: nothing
    /// to ask about; the caller says so).
    public func plan(scope: StudyScope, count: Int) -> [StudyPlanEntry] {
        let day = UInt64(max(0, now().timeIntervalSince1970 / 86_400))
        let plan = policy.plan(data: bank.data, scope: scope, count: count, now: now(), seed: day)
        return plan.slots.compactMap { slot in
            bank.data.skill(id: slot.skillId).map { StudyPlanEntry(skillId: slot.skillId, skill: $0.payload) }
        }
    }

    private func start(kind: StudySession.Kind, title: String, scope: StudyScope, count: Int, feedback: Bool) {
        let entries = plan(scope: scope, count: count)
        guard !entries.isEmpty else { return }
        present(StudySessionModel(kind: kind, title: title, scope: scope, feedback: feedback, entries: entries,
                                  basis: .saved, shelf: .saved, bank: bank, service: service, reporting: reporting,
                                  sessionIdProvider: sessionIdProvider))
    }

    private func present(_ model: StudySessionModel) {
        activeSession = ActiveSession(id: UUID(), model: model)
    }
}
