import Foundation
import Observation
import ChatFeature
import NetworkingKit
import PersistenceKit

/// The study bank as the app uses it (Spec R2 Pass 3, spec §6): opt-in,
/// on this device only.
///
/// Two shelves:
/// - `data`, the SAVED bank (the `StudyBankStore`): what the student chose
///   to keep — automatically after "Save topics", or one topic at a time
///   with "Save for review". It survives relaunch.
/// - `transient`, results from this app run that aren't saved (the student
///   declined, or practiced a topic they didn't save). Shown with a note
///   and gone at relaunch (spec §6: "use transient results and explain why
///   no persistent progress appears").
///
/// `epoch` guards every write that started before an erase: "Clear saved
/// topics" and "Delete my data" bump it, and a practice screen or session
/// that captured an older value records nothing (spec §6: in-flight
/// requests never restore deleted data).
@MainActor
@Observable
public final class StudyBankModel: StudyTopicSaving {
    public enum Shelf: Equatable, Sendable {
        case saved
        case transient
    }

    public private(set) var data: StudyBankData
    public private(set) var transient = StudyBankData()
    public private(set) var saveChoice: StudyPreferences.SaveChoice
    public private(set) var invitationHandled: Bool
    public private(set) var epoch = 0

    /// Sessions discarded in this run: a late write from a session model
    /// still in memory is dropped.
    @ObservationIgnored private var removedSessionIds: Set<UUID> = []
    @ObservationIgnored private let store: StudyBankStore
    @ObservationIgnored private let preferences: StudyPreferences
    @ObservationIgnored var now: () -> Date = Date.init
    /// Spec R2 §10: the local pilot recorder, shared with the chat (set by
    /// AppFeature; nil records nothing). Study sessions and practice sheets
    /// write their events through it.
    @ObservationIgnored public var telemetry: CoachTelemetry?

    public init(store: StudyBankStore, preferences: StudyPreferences) {
        self.store = store
        self.preferences = preferences
        self.data = store.load()
        self.saveChoice = preferences.saveChoice
        self.invitationHandled = preferences.invitationHandled
    }

    /// The saved shelf survives relaunch (false: memory only).
    public var isPersistent: Bool { store.isPersistent }

    /// Anything saved (the Study and Progress tabs stay reachable for it even
    /// while practice is switched off on the server).
    public var hasSavedData: Bool { !data.isEmpty }

    // MARK: - The saving choice

    public var savesTopics: Bool { saveChoice == .on }

    public var offersInvitation: Bool { saveChoice == .unset && !invitationHandled }

    public func acceptSaving() {
        setChoice(.on)
    }

    public func declineSaving() {
        setChoice(.off)
    }

    /// Study's and Settings' switch. Off stops NEW saving only; what is
    /// saved stays until "Clear saved topics" (spec §6 distinguishes them).
    public func setSaving(_ on: Bool) {
        setChoice(on ? .on : .off)
    }

    private func setChoice(_ choice: StudyPreferences.SaveChoice) {
        saveChoice = choice
        invitationHandled = true
        preferences.saveChoice = choice
        preferences.invitationHandled = true
    }

    // MARK: - From the chat (StudyTopicSaving)

    public func recordEncounter(skill: CoachSkill, conversationId: UUID?, messageId: UUID) {
        guard savesTopics else { return }
        mutate(.saved) { $0.recordEncounter(skill, conversationId: conversationId, messageId: messageId, now: now()) }
    }

    public func isSaved(skill: CoachSkill) -> Bool {
        data.skill(matching: skill) != nil
    }

    public func saveForReview(skill: CoachSkill, conversationId: UUID?, messageId: UUID) {
        mutate(.saved) { bank in
            guard let id = bank.recordEncounter(skill, conversationId: conversationId, messageId: messageId,
                                                now: now()) else { return }
            bank.setPrioritized(true, skillId: id)
        }
    }

    /// A chat was deleted (spec §6): on both shelves, its links go, items
    /// made from its answers are invalidated (unattempted) or unlinked, and
    /// a chat skill nothing else supports goes.
    public func forgetSources(conversationId: UUID, messageIds: Set<UUID>) {
        for shelf in [Shelf.saved, .transient] {
            mutate(shelf) { $0.removeSources(conversationId: conversationId, messageIds: messageIds) }
        }
    }

    /// "Merc was wrong" (spec §5.4, §11): practice made from that answer
    /// counts for nothing, even what the student already answered.
    public func invalidateDerived(messageId: UUID) {
        for shelf in [Shelf.saved, .transient] {
            mutate(shelf) { $0.invalidateDerived(messageIds: [messageId]) }
        }
    }

    public func practiceResults(for launch: PracticeLaunch) -> any PracticeResultRecording {
        StudyResultRecorder(bank: self, skill: launch.skill, sourceMessageId: launch.sourceMessageId,
                            sourceConversationId: launch.sourceConversationId, epoch: epoch)
    }

    // MARK: - Editing (Saved topics)

    public func removeSkill(id: UUID) {
        mutate(.saved) { $0.removeSkill(id: id) }
        mutate(.transient) { $0.removeSkill(id: id) }
    }

    public func editSkill(id: UUID, subject: String, topic: String, skill: String) {
        mutate(.saved) { $0.editSkill(id: id, subject: subject, topic: topic, skill: skill) }
    }

    public func setPrioritized(_ prioritized: Bool, skillId: UUID) {
        mutate(.saved) { $0.setPrioritized(prioritized, skillId: skillId) }
    }

    /// "Clear saved topics": every saved record goes; the saving choice is
    /// kept (clearing is not turning off).
    public func clearSavedTopics() {
        epoch += 1
        store.deleteAll()
        data = StudyBankData()
        transient = StudyBankData()
    }

    /// Before "Delete my data" reaches the server: anything still in flight
    /// records nothing from now on.
    public func beginErase() {
        epoch += 1
    }

    /// "Delete my data" / reset: every record and both preferences.
    public func eraseAll() {
        clearSavedTopics()
        preferences.reset()
        saveChoice = .unset
        invitationHandled = false
    }

    // MARK: - Practice results

    /// Where a skill's results go: the saved shelf when the skill is saved,
    /// or saving is on (it is saved now); otherwise this run only.
    public func shelf(for skill: CoachSkill) -> Shelf {
        isSaved(skill: skill) || savesTopics ? .saved : .transient
    }

    /// The bank's id for `skill` on `shelf`, adding it there if needed.
    @discardableResult
    /// With a source answer, its link is recorded too (once per answer), so
    /// deleting that chat, or Merc taking the answer back, reaches every
    /// item made from it.
    public func ensureSkill(_ skill: CoachSkill, on shelf: Shelf, origin: StudySkill.Origin,
                            sourceMessageId: UUID? = nil, sourceConversationId: UUID? = nil) -> UUID? {
        var id: UUID?
        mutate(shelf) { bank in
            if let sourceMessageId {
                id = bank.recordEncounter(skill, conversationId: sourceConversationId, messageId: sourceMessageId,
                                          now: now(), origin: bank.skill(matching: skill)?.origin ?? origin)
            } else if let existing = bank.skill(matching: skill) {
                id = existing.id
            } else {
                id = bank.saveSkill(skill, now: now(), origin: origin)
            }
        }
        return id
    }

    /// A topic's skill that isn't in the bank yet ("Choose a topic", a
    /// starter): its id is minted now, but it is saved only once questions
    /// for it arrive (`adoptSkill`), so a set that fails to load leaves no
    /// subject in Saved subjects or Progress.
    public struct PendingSkill: Equatable, Sendable {
        public let id: UUID
        public let skill: CoachSkill
        public let origin: StudySkill.Origin

        public init(id: UUID = UUID(), skill: CoachSkill, origin: StudySkill.Origin) {
            self.id = id
            self.skill = skill
            self.origin = origin
        }
    }

    /// Save a pending topic skill on `shelf` under its own id, or find the
    /// same skill already there (saved meanwhile: its id comes back). Nil
    /// after an erase since `epoch`, or when there is nothing to save.
    public func adoptSkill(_ pending: PendingSkill, on shelf: Shelf, epoch: Int) -> UUID? {
        guard epoch == self.epoch else { return nil }
        var id: UUID?
        mutate(shelf) { id = $0.saveSkill(pending.skill, now: now(), origin: pending.origin, id: pending.id) }
        return id
    }

    /// Record one graded attempt (and cache its item) on `shelf`, unless an
    /// erase happened since `epoch`. Duplicate submissions change nothing.
    @discardableResult
    public func record(attempt: StudyAttempt, item: StudyItem?, on shelf: Shelf, epoch: Int) -> Bool {
        guard epoch == self.epoch else { return false }
        var recorded = false
        mutate(shelf) { bank in
            guard bank.skill(id: attempt.skillId) != nil else { return }
            if let item { bank.upsertItems([item]) }
            recorded = bank.recordAttempt(attempt)
        }
        return recorded
    }

    public func cacheItems(_ items: [StudyItem], on shelf: Shelf, epoch: Int) {
        guard epoch == self.epoch, !items.isEmpty else { return }
        mutate(shelf) { $0.upsertItems(items) }
    }

    /// A reported item, or one Merc found wrong: out of every score.
    public func exclude(itemId: String, reported: Bool, epoch: Int) {
        guard epoch == self.epoch else { return }
        for shelf in [Shelf.saved, .transient] {
            mutate(shelf) { bank in
                if reported { bank.markReported(itemId: itemId) } else { bank.markInvalidated(itemId: itemId) }
            }
        }
    }

    // MARK: - Sessions

    /// A session's progress. A discarded session never comes back (a grade
    /// still in flight when the student discarded it writes nothing), and
    /// questions removed from the bank meanwhile (a removed skill) stay
    /// out.
    public func saveSession(_ session: StudySession, on shelf: Shelf, epoch: Int) {
        guard epoch == self.epoch, !removedSessionIds.contains(session.id) else { return }
        var session = session
        session.updatedAt = now()
        mutate(shelf) { bank in
            let known = Set(bank.items.map(\.id))
            let gone = session.itemOrder.filter { !known.contains($0) }
            if !gone.isEmpty {
                session.itemOrder.removeAll { !known.contains($0) }
                for id in gone {
                    session.responses[id] = nil
                    session.submissionIds[id] = nil
                    session.outcomes[id] = nil
                }
                session.position = min(session.position, session.itemOrder.count)
            }
            let skills = Set(bank.skills.map(\.id))
            session.scope.skillIds.removeAll { !skills.contains($0) }
            guard !session.itemOrder.isEmpty else { return }
            bank.upsertSession(session)
        }
    }

    public func removeSession(id: UUID) {
        removedSessionIds.insert(id)
        mutate(.saved) { $0.removeSession(id: id) }
        mutate(.transient) { $0.removeSession(id: id) }
    }

    /// Sessions to offer under "Unfinished practice", newest first.
    public var unfinishedSessions: [(StudySession, Shelf)] {
        (data.sessions.filter(\.isUnfinished).map { ($0, Shelf.saved) }
            + transient.sessions.filter(\.isUnfinished).map { ($0, Shelf.transient) })
            .sorted { $0.0.updatedAt > $1.0.updatedAt }
    }

    public func bank(_ shelf: Shelf) -> StudyBankData {
        shelf == .saved ? data : transient
    }

    // MARK: - Storage

    private func mutate(_ shelf: Shelf, _ change: (inout StudyBankData) -> Void) {
        switch shelf {
        case .saved:
            var next = data
            change(&next)
            guard next != data else { return }
            data = next
            store.save(next)
        case .transient:
            var next = transient
            change(&next)
            guard next != transient else { return }
            transient = next
        }
    }
}

/// A practice sheet's results (Ask's "Practice this", Study's single-skill
/// practice): saved when the skill is, else for this run only.
@MainActor
final class StudyResultRecorder: PracticeResultRecording {
    private weak var bank: StudyBankModel?
    private let skill: CoachSkill
    private let sourceMessageId: UUID?
    private let sourceConversationId: UUID?
    private let epoch: Int

    init(bank: StudyBankModel, skill: CoachSkill, sourceMessageId: UUID?, sourceConversationId: UUID?, epoch: Int) {
        self.bank = bank
        self.skill = skill
        self.sourceMessageId = sourceMessageId
        self.sourceConversationId = sourceConversationId
        self.epoch = epoch
    }

    var savesResults: Bool {
        guard let bank else { return false }
        return bank.shelf(for: skill) == .saved && bank.isPersistent
    }

    func record(_ attempt: PracticeAttempt) {
        guard let bank, bank.epoch == epoch else { return }
        let shelf = bank.shelf(for: skill)
        let origin: StudySkill.Origin = attempt.launchSource == .study ? .topic : .chat
        guard let skillId = bank.ensureSkill(skill, on: shelf, origin: origin, sourceMessageId: sourceMessageId,
                                             sourceConversationId: sourceConversationId) else {
            return
        }
        let item = attempt.item.map { StudyItem(practice: $0, skillId: skillId, sourceMessageId: sourceMessageId,
                                                 createdAt: attempt.submittedAt) }
        let record = StudyAttempt(itemId: attempt.itemId, skillId: skillId,
                                  submissionId: attempt.submissionId ?? "item:\(attempt.itemId)",
                                  at: attempt.submittedAt, correct: attempt.correct, isFirst: true,
                                  serverEligible: attempt.eligible, origin: attempt.origin, reason: attempt.reason)
        bank.record(attempt: record, item: item, on: shelf, epoch: epoch)
        if attempt.excluded { bank.exclude(itemId: attempt.itemId, reported: true, epoch: epoch) }
    }

    func exclude(itemId: String) {
        bank?.exclude(itemId: itemId, reported: true, epoch: epoch)
    }
}

extension StudyItem {
    /// Cache a served item (its sealed token, never a key).
    public init(practice item: PracticeItem, skillId: UUID, sourceMessageId: UUID?, createdAt: Date) {
        self.init(id: item.itemId, skillId: skillId, sourceMessageId: sourceMessageId, question: item.question,
                  responseType: item.responseType.rawValue,
                  choices: item.choices.map { StudyChoice(id: $0.id, label: $0.label) },
                  unit: item.unit, itemToken: item.itemToken, origin: item.origin, genVersion: 1,
                  createdAt: createdAt)
    }

    /// Back to what the practice screens show.
    public var practiceItem: PracticeItem? {
        guard let type = PracticeResponseType(rawValue: responseType) else { return nil }
        return PracticeItem(itemToken: itemToken, itemId: id, origin: origin, responseType: type, question: question,
                            choices: choices.map { CoachChoice(id: $0.id, label: $0.label) }, unit: unit)
    }
}
