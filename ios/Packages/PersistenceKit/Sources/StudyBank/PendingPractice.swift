import Foundation
import NetworkingKit

/// A topic's skill that isn't in the bank ("Choose a topic", a starter): its
/// id is minted when the student picks it, and it is saved with their first
/// graded answer.
public struct PendingStudySkill: Codable, Equatable, Sendable {
    public let id: UUID
    public let skill: CoachSkill
    public let origin: StudySkill.Origin

    public init(id: UUID = UUID(), skill: CoachSkill, origin: StudySkill.Origin) {
        self.id = id
        self.skill = skill
        self.origin = origin
    }
}

/// A practice job the server is still writing questions for
/// (docs/r2-fixes/CONTRACT-PASS1.md section 4), kept so that a set the app
/// was closed on is picked up again: its id and where each question goes.
/// The id opens nothing without this device's session id.
public struct PendingPracticeJob: Codable, Equatable, Sendable {
    public struct Slot: Codable, Equatable, Sendable {
        public var skillId: UUID
        /// The question's place in the set as planned (0-based).
        public let position: Int

        public init(skillId: UUID, position: Int) {
            self.skillId = skillId
            self.position = position
        }
    }

    public let id: String
    /// One for each question of the job, in the job's own order.
    public var slots: [Slot]

    public init(id: String, slots: [Slot]) {
        self.id = id
        self.slots = slots
    }

    /// The server forgets a job after a day.
    public static let maxAge: TimeInterval = 24 * 3600
}

/// Practice the student opened that isn't all in the bank: questions are on
/// their way, or arrived and none was answered yet, or an answer couldn't be
/// saved. Kept beside the bank, never in it, so it can be picked up later
/// without showing in Saved subjects or Progress (R2 fixes, section 3 item
/// 5). Goes with "Clear saved topics" and "Delete my data".
public struct PendingPracticeSet: Codable, Equatable, Sendable, Identifiable {
    public var session: StudySession
    public var items: [StudyItem]
    /// The set's own skill, when the bank doesn't have it.
    public var newSkill: PendingStudySkill?
    /// More questions may still come from here.
    public var job: PendingPracticeJob?

    public init(session: StudySession, items: [StudyItem], newSkill: PendingStudySkill? = nil,
                job: PendingPracticeJob? = nil) {
        self.session = session
        self.items = items
        self.newSkill = newSkill
        self.job = job
    }

    public var id: UUID { session.id }

    /// Newest sets kept. One with answers in it is never dropped for room.
    public static let limit = 10
    /// The server can't check an item after 30 days (`ITEM_MAX_AGE`,
    /// lib/practice/grade.js), so an older set has nothing left to answer.
    public static let maxAge: TimeInterval = 30 * 24 * 3600

    /// No question here, and none to come.
    public var isEmpty: Bool { items.isEmpty && job == nil }

    /// The student answered something here: this may be the only copy.
    public var hasAnswers: Bool {
        !session.responses.isEmpty || !session.submissionIds.isEmpty || !session.outcomes.isEmpty
    }

    /// Too old to go on with at `date`: the server can't check its questions,
    /// or never wrote any and has forgotten the job.
    public func isExpired(at date: Date) -> Bool {
        let age = date.timeIntervalSince(session.createdAt)
        return age > Self.maxAge || (items.isEmpty && age > PendingPracticeJob.maxAge)
    }

    /// The set as it can go on beside `bank`: without questions on a skill
    /// neither has. Nil: nothing is left of it, or the bank has it finished.
    /// (A set is a file of its own, so the bank may have moved on without it.)
    public func settled(with bank: StudyBankData) -> PendingPracticeSet? {
        if let saved = bank.session(id: id), !saved.isUnfinished,
           session.submissionIds.keys.allSatisfy({ saved.outcomes[$0] != nil }) { return nil }
        var set = self
        if let new = newSkill, bank.skill(id: new.id) != nil { set.newSkill = nil }
        let known = Set(bank.skills.map(\.id) + [set.newSkill?.id].compactMap { $0 })
        set.dropSkills { !known.contains($0) }
        set.session.scope.skillIds.removeAll { !known.contains($0) }
        return set.isEmpty ? nil : set
    }

    /// Without the questions, here or still to come, on skills `isGone` names.
    public mutating func dropSkills(where isGone: (UUID) -> Bool) {
        for item in items where isGone(item.skillId) { session.forget(itemId: item.id) }
        items.removeAll { isGone($0.skillId) }
        if let slots = job?.slots, slots.allSatisfy({ isGone($0.skillId) }) { job = nil }
    }

    /// One skill became another (merged, or saved meanwhile under its own id).
    public mutating func moveSkill(_ id: UUID, to kept: UUID) {
        for i in items.indices where items[i].skillId == id { items[i].skillId = kept }
        session.scope.skillIds = session.scope.skillIds.map { $0 == id ? kept : $0 }
        if var next = job {
            for i in next.slots.indices where next.slots[i].skillId == id { next.slots[i].skillId = kept }
            job = next
        }
    }
}

/// One graded answer and everything saved with it (`StudyBankData.commit`).
public struct StudyGradedAnswer: Sendable {
    /// The chat answer the practiced skill came from.
    public struct Source: Sendable {
        public let messageId: UUID
        public let conversationId: UUID?

        public init(messageId: UUID, conversationId: UUID?) {
            self.messageId = messageId
            self.conversationId = conversationId
        }
    }

    /// Its `submissionId` names the whole save: a repeat changes nothing.
    public var attempt: StudyAttempt
    /// The question answered, and the rest of its set.
    public var items: [StudyItem]
    /// The skill to save first if the bank doesn't have it. Nil: the
    /// attempt's skill must already be there.
    public var skill: PendingStudySkill?
    public var source: Source?
    public var session: StudySession?
    /// The question was reported before its grade came: out of every score.
    public var excluded: Bool

    public init(attempt: StudyAttempt, items: [StudyItem], skill: PendingStudySkill? = nil, source: Source? = nil,
                session: StudySession? = nil, excluded: Bool = false) {
        self.attempt = attempt
        self.items = items
        self.skill = skill
        self.source = source
        self.session = session
        self.excluded = excluded
    }
}

/// What a commit did.
public enum StudyCommitOutcome: Equatable, Sendable {
    /// Saved, under this skill (the one already in the bank if it was saved
    /// meanwhile).
    case recorded(skillId: UUID)
    /// This submission is already saved: nothing changed.
    case duplicate(skillId: UUID)
    /// Nothing to save to: the skill was removed, or everything was erased.
    case dropped
}

/// The study bank couldn't be written. The device still holds exactly what
/// it held before, and so does memory.
public enum StudyBankError: Error, Equatable, Sendable {
    case saveFailed(String)
}
