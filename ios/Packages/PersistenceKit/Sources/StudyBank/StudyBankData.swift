import Foundation
import NetworkingKit

// Spec R2 Pass 3: the on-device study bank (spec §6, docs/spec-r2/DESIGN.md §7).
//
// Value types and every rule that changes them live here, pure and unit-tested
// (`StudyBankDataTests`). The stores (`InMemoryStudyBankStore`,
// `SwiftDataStudyBankStore`) only load and save a `StudyBankData`; nothing in
// them decides anything. What the bank holds is the minimum the spec allows:
// a short neutral subject/topic/skill/objective, local ids of the chat message
// a skill came from (never its text), the practice items Merc wrote (their
// sealed tokens, never a key), and graded attempts. No chat text, photos,
// OCR, names or school details.

/// One reusable skill (spec §6 "Study skill").
public struct StudySkill: Codable, Equatable, Sendable, Identifiable {
    /// Where the skill came from.
    public enum Origin: String, Codable, Sendable, Equatable {
        /// A "Merc asks" card's skill, saved from an eligible new question.
        case chat
        /// Typed in "Choose a topic" (topic practice).
        case topic
        /// One of the app's starter topics.
        case starter
    }

    public var id: UUID
    public var subject: String
    public var topic: String
    public var skill: String
    public var objective: String
    /// Normalized subject + topic + skill: repeated versions of the same
    /// skill merge on it, never on a broad label alone.
    public var dedupeKey: String
    public var createdAt: Date
    /// Last time the skill was seen in a question or practiced.
    public var lastUsedAt: Date
    /// Last graded practice on it (spaced review), nil before any.
    public var lastPracticedAt: Date?
    /// Homework encounters (one per source answer), kept apart from attempts.
    public var encounterCount: Int
    /// "Save this for review": comes first in review, score untouched.
    public var prioritized: Bool
    /// False when the classification was unclear ("Unassigned").
    public var assigned: Bool
    public var origin: Origin

    public init(id: UUID = UUID(), subject: String, topic: String, skill: String, objective: String,
                createdAt: Date, lastUsedAt: Date? = nil, lastPracticedAt: Date? = nil,
                encounterCount: Int = 0, prioritized: Bool = false, origin: Origin = .chat) {
        self.id = id
        self.subject = subject
        self.topic = topic
        self.skill = skill
        self.objective = objective
        self.dedupeKey = StudyBankData.dedupeKey(subject: subject, topic: topic, skill: skill)
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt ?? createdAt
        self.lastPracticedAt = lastPracticedAt
        self.encounterCount = encounterCount
        self.prioritized = prioritized
        self.assigned = StudyBankData.isAssigned(subject: subject, topic: topic, skill: skill)
        self.origin = origin
    }

    /// The payload a practice request sends for this skill.
    public var payload: CoachSkill {
        CoachSkill(subject: subject, topic: topic, skill: skill, objective: objective)
    }

    /// What the student sees for it: the skill, else the topic, else the subject.
    public var displayName: String {
        if !skill.isEmpty { return skill }
        if !topic.isEmpty { return topic }
        return subject
    }

    /// The subject shown in lists ("Unassigned" when unclear).
    public var displaySubject: String { assigned ? subject : StudyBankData.unassignedSubject }
}

/// A skill's link to the chat answer it came from (spec §6 "Source
/// association"). Local ids only: deleting the chat removes the link.
public struct StudySource: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var skillId: UUID
    public var conversationId: UUID?
    /// The local `ChatMessage` id of the answer (never its text).
    public var messageId: UUID?
    public var createdAt: Date
    /// One association per answer: the message id, or a fresh id for a
    /// source with none.
    public var dedupeKey: String

    public init(id: UUID = UUID(), skillId: UUID, conversationId: UUID?, messageId: UUID?, createdAt: Date) {
        self.id = id
        self.skillId = skillId
        self.conversationId = conversationId
        self.messageId = messageId
        self.createdAt = createdAt
        self.dedupeKey = messageId?.uuidString ?? id.uuidString
    }
}

/// One answer choice of a cached item.
public struct StudyChoice: Codable, Equatable, Sendable {
    public var id: String
    public var label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// A practice item Merc wrote, cached so a session can resume (spec §6
/// "Practice item"). The grading key is NOT here: it is sealed in
/// `itemToken`, which only the server can open.
public struct StudyItem: Codable, Equatable, Sendable, Identifiable {
    /// The server-minted item id.
    public var id: String
    public var skillId: UUID
    /// The answer whose skill this item practices, if it came from one.
    public var sourceMessageId: UUID?
    public var question: String
    /// `single_choice` or `numeric` (the wire values).
    public var responseType: String
    public var choices: [StudyChoice]
    public var unit: String?
    public var itemToken: String
    /// Server-sealed origin (`practice` or `test`).
    public var origin: String
    public var genVersion: Int
    /// Its source was deleted, or Merc found it wrong: never served again.
    public var invalidated: Bool
    /// Reported as a problem: out of every score pending review.
    public var reported: Bool
    public var createdAt: Date

    public init(id: String, skillId: UUID, sourceMessageId: UUID? = nil, question: String, responseType: String,
                choices: [StudyChoice], unit: String?, itemToken: String, origin: String, genVersion: Int = 1,
                invalidated: Bool = false, reported: Bool = false, createdAt: Date) {
        self.id = id
        self.skillId = skillId
        self.sourceMessageId = sourceMessageId
        self.question = question
        self.responseType = responseType
        self.choices = choices
        self.unit = unit
        self.itemToken = itemToken
        self.origin = origin
        self.genVersion = genVersion
        self.invalidated = invalidated
        self.reported = reported
        self.createdAt = createdAt
    }

    /// Kept out of scores.
    public var isExcluded: Bool { invalidated || reported }
}

/// One graded submission (spec §6 "Attempt"). Only the server's grade makes
/// one; a "Merc asks" reply never does (no code path in the chat writes one).
public struct StudyAttempt: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var itemId: String
    public var skillId: UUID
    /// The client-minted submission id (unique: a retry or relaunch replay
    /// of the same submission is a no-op).
    public var submissionId: String
    public var at: Date
    public var correct: Bool
    /// The first graded submission for its item on this device.
    public var isFirst: Bool
    public var hintsSeen: Bool
    public var revealed: Bool
    /// The server's verdict from the sealed origin (practice/test, first
    /// submission, no hint, no reveal, no feedback before the grade).
    public var serverEligible: Bool
    /// Server-sealed origin.
    public var origin: String
    /// The server's comparison reason for a miss (`wrong_unit`, `sign`…).
    public var reason: String?

    public init(id: UUID = UUID(), itemId: String, skillId: UUID, submissionId: String, at: Date, correct: Bool,
                isFirst: Bool, hintsSeen: Bool = false, revealed: Bool = false, serverEligible: Bool,
                origin: String, reason: String? = nil) {
        self.id = id
        self.itemId = itemId
        self.skillId = skillId
        self.submissionId = submissionId
        self.at = at
        self.correct = correct
        self.isFirst = isFirst
        self.hintsSeen = hintsSeen
        self.revealed = revealed
        self.serverEligible = serverEligible
        self.origin = origin
        self.reason = reason
    }
}

/// An answer held in a test before it is submitted.
public struct StudyResponse: Codable, Equatable, Sendable {
    public var choiceId: String?
    public var text: String?

    public init(choiceId: String? = nil, text: String? = nil) {
        self.choiceId = choiceId
        self.text = text
    }
}

/// What became of one item in a session (the results screen reads these, so
/// reopening it never changes a score).
public struct StudyOutcome: Codable, Equatable, Sendable {
    public var correct: Bool
    public var reason: String?
    /// The outcome counted as an independent result.
    public var counted: Bool

    public init(correct: Bool, reason: String? = nil, counted: Bool) {
        self.correct = correct
        self.reason = reason
        self.counted = counted
    }
}

/// What a session covers.
public struct StudyScope: Codable, Equatable, Sendable {
    public var subject: String?
    public var topic: String?
    /// The skills selected for it, in plan order (one entry per question).
    public var skillIds: [UUID]

    public init(subject: String? = nil, topic: String? = nil, skillIds: [UUID] = []) {
        self.subject = subject
        self.topic = topic
        self.skillIds = skillIds
    }
}

/// A Quick review, a test or topic practice (spec §6 "Study session").
public struct StudySession: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, Equatable {
        case quickReview
        case test
        case topicPractice
    }

    public enum State: String, Codable, Sendable, Equatable {
        case active
        /// A test whose answers went in; results are being read.
        case submitted
        case finished
        case discarded
    }

    public var id: UUID
    public var kind: Kind
    public var title: String
    public var scope: StudyScope
    /// Practice with feedback after each question (true) or a test that
    /// withholds feedback until it is submitted (false).
    public var feedback: Bool
    public var requestedCount: Int
    /// Item ids in question order.
    public var itemOrder: [String]
    public var position: Int
    public var state: State
    /// Test answers not yet submitted.
    public var responses: [String: StudyResponse]
    /// The submission id minted for each item before its grade was asked
    /// for, reused after a relaunch so the server dedupes it.
    public var submissionIds: [String: String]
    public var outcomes: [String: StudyOutcome]
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), kind: Kind, title: String, scope: StudyScope, feedback: Bool,
                requestedCount: Int, itemOrder: [String] = [], position: Int = 0, state: State = .active,
                responses: [String: StudyResponse] = [:], submissionIds: [String: String] = [:],
                outcomes: [String: StudyOutcome] = [:], createdAt: Date, updatedAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.scope = scope
        self.feedback = feedback
        self.requestedCount = requestedCount
        self.itemOrder = itemOrder
        self.position = position
        self.state = state
        self.responses = responses
        self.submissionIds = submissionIds
        self.outcomes = outcomes
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// Started, not finished, not thrown away: "Unfinished practice".
    public var isUnfinished: Bool { state == .active || state == .submitted }
}

/// Everything in the bank. Pure: every mutation is a method here.
public struct StudyBankData: Codable, Equatable, Sendable {
    public var skills: [StudySkill]
    public var sources: [StudySource]
    public var items: [StudyItem]
    public var attempts: [StudyAttempt]
    public var sessions: [StudySession]

    public init(skills: [StudySkill] = [], sources: [StudySource] = [], items: [StudyItem] = [],
                attempts: [StudyAttempt] = [], sessions: [StudySession] = []) {
        self.skills = skills
        self.sources = sources
        self.items = items
        self.attempts = attempts
        self.sessions = sessions
    }

    public var isEmpty: Bool {
        skills.isEmpty && sources.isEmpty && items.isEmpty && attempts.isEmpty && sessions.isEmpty
    }

    // MARK: - Labels

    public static let unassignedSubject = "Unassigned"

    /// Subject labels too broad or empty to file anything under.
    static let vagueSubjects: Set<String> = ["", "general", "misc", "miscellaneous", "other", "unknown",
                                             "none", "n/a", "homework", "school", "study", "unassigned"]

    /// A skill is filed under its subject only when the subject is specific
    /// and something narrower names it; otherwise it is "Unassigned" (spec
    /// §6: treat ambiguous categorization as unassigned).
    public static func isAssigned(subject: String, topic: String, skill: String) -> Bool {
        let s = normalize(subject)
        guard !vagueSubjects.contains(s) else { return false }
        return !normalize(topic).isEmpty || !normalize(skill).isEmpty
    }

    /// Lowercased, punctuation-free, single-spaced.
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    public static func dedupeKey(subject: String, topic: String, skill: String) -> String {
        [subject, topic, skill].map(normalize).joined(separator: "|")
    }

    /// Field lengths the practice route accepts (`lib/schemas.js`).
    static func clean(_ text: String, limit: Int) -> String {
        let collapsed = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.cappedUTF16(limit)
    }

    public func skill(id: UUID) -> StudySkill? { skills.first { $0.id == id } }

    public func skill(matching payload: CoachSkill) -> StudySkill? {
        let key = Self.dedupeKey(subject: payload.subject, topic: payload.topic, skill: payload.skill)
        return skills.first { $0.dedupeKey == key }
    }

    // MARK: - Saving skills

    /// An eligible new question's skill (spec §6): one encounter per source
    /// answer (the answer and all its follow-ups), merged with the same
    /// skill saved before. Returns the skill's id, or nil when there is
    /// nothing usable to save.
    @discardableResult
    public mutating func recordEncounter(_ payload: CoachSkill, conversationId: UUID?, messageId: UUID?,
                                         now: Date, origin: StudySkill.Origin = .chat) -> UUID? {
        guard let id = upsertSkill(payload, now: now, origin: origin) else { return nil }
        let key = messageId?.uuidString
        if let key, sources.contains(where: { $0.dedupeKey == key }) {
            // The same answer again (a follow-up, a relaunch replay): no new
            // encounter. If the classification moved, the source follows; a
            // link saved without its chat's id learns it (so deleting the
            // chat finds it).
            if let idx = sources.firstIndex(where: { $0.dedupeKey == key }), sources[idx].conversationId == nil,
               let conversationId {
                sources[idx].conversationId = conversationId
            }
            if let idx = sources.firstIndex(where: { $0.dedupeKey == key }), sources[idx].skillId != id {
                let old = sources[idx].skillId
                sources[idx].skillId = id
                if let s = skills.firstIndex(where: { $0.id == id }) { skills[s].encounterCount += 1 }
                if let o = skills.firstIndex(where: { $0.id == old }) {
                    skills[o].encounterCount = max(0, skills[o].encounterCount - 1)
                }
                pruneOrphan(skillId: old)
            }
            return id
        }
        if messageId != nil || conversationId != nil {
            sources.append(StudySource(skillId: id, conversationId: conversationId, messageId: messageId,
                                       createdAt: now))
        }
        if let s = skills.firstIndex(where: { $0.id == id }) {
            skills[s].encounterCount += 1
            skills[s].lastUsedAt = max(skills[s].lastUsedAt, now)
        }
        return id
    }

    /// Save a skill with no chat source (a chosen topic, a starter topic,
    /// the individual Save action). Returns its id. `id`: the id a NEW skill
    /// gets (one minted before it was saved, e.g. topic practice that saves
    /// its skill only once questions arrive); the same skill already saved
    /// keeps its own.
    @discardableResult
    public mutating func saveSkill(_ payload: CoachSkill, now: Date, origin: StudySkill.Origin,
                                   prioritized: Bool = false, id newId: UUID? = nil) -> UUID? {
        guard let id = upsertSkill(payload, now: now, origin: origin, newId: newId) else { return nil }
        if prioritized, let s = skills.firstIndex(where: { $0.id == id }) { skills[s].prioritized = true }
        return id
    }

    /// Whether `payload` names something to save (a subject, topic or skill).
    public static func isSavable(_ payload: CoachSkill) -> Bool {
        !clean(payload.subject, limit: 120).isEmpty || !clean(payload.topic, limit: 120).isEmpty
            || !clean(payload.skill, limit: 120).isEmpty
    }

    private mutating func upsertSkill(_ payload: CoachSkill, now: Date, origin: StudySkill.Origin,
                                      newId: UUID? = nil) -> UUID? {
        let subject = Self.clean(payload.subject, limit: 120)
        let topic = Self.clean(payload.topic, limit: 120)
        let skillName = Self.clean(payload.skill, limit: 120)
        let objective = Self.clean(payload.objective, limit: 300)
        guard Self.isSavable(payload) else { return nil }
        let key = Self.dedupeKey(subject: subject, topic: topic, skill: skillName)
        if let idx = skills.firstIndex(where: { $0.dedupeKey == key }) {
            skills[idx].lastUsedAt = max(skills[idx].lastUsedAt, now)
            if skills[idx].objective.isEmpty, !objective.isEmpty { skills[idx].objective = objective }
            return skills[idx].id
        }
        let skill = StudySkill(id: newId ?? UUID(), subject: subject.isEmpty ? Self.unassignedSubject : subject,
                               topic: topic, skill: skillName, objective: objective, createdAt: now, origin: origin)
        skills.append(skill)
        return skill.id
    }

    /// "Save this for review": first in line, score untouched.
    public mutating func setPrioritized(_ prioritized: Bool, skillId: UUID) {
        guard let idx = skills.firstIndex(where: { $0.id == skillId }) else { return }
        skills[idx].prioritized = prioritized
    }

    /// The student corrected the labels. A skill that now matches another
    /// merges into it (sources, items, attempts and sessions follow).
    public mutating func editSkill(id: UUID, subject: String, topic: String, skill: String) {
        guard let idx = skills.firstIndex(where: { $0.id == id }) else { return }
        let subject = Self.clean(subject, limit: 120)
        let topic = Self.clean(topic, limit: 120)
        let skillName = Self.clean(skill, limit: 120)
        guard !subject.isEmpty || !topic.isEmpty || !skillName.isEmpty else { return }
        let key = Self.dedupeKey(subject: subject, topic: topic, skill: skillName)
        if let other = skills.firstIndex(where: { $0.dedupeKey == key && $0.id != id }) {
            let target = skills[other].id
            skills[other].encounterCount += skills[idx].encounterCount
            skills[other].prioritized = skills[other].prioritized || skills[idx].prioritized
            skills[other].lastUsedAt = max(skills[other].lastUsedAt, skills[idx].lastUsedAt)
            skills[other].lastPracticedAt = [skills[other].lastPracticedAt, skills[idx].lastPracticedAt]
                .compactMap { $0 }.max()
            for i in sources.indices where sources[i].skillId == id { sources[i].skillId = target }
            for i in items.indices where items[i].skillId == id { items[i].skillId = target }
            for i in attempts.indices where attempts[i].skillId == id { attempts[i].skillId = target }
            for i in sessions.indices {
                sessions[i].scope.skillIds = sessions[i].scope.skillIds.map { $0 == id ? target : $0 }
            }
            skills.remove(at: idx)
            return
        }
        skills[idx].subject = subject.isEmpty ? Self.unassignedSubject : subject
        skills[idx].topic = topic
        skills[idx].skill = skillName
        skills[idx].dedupeKey = key
        skills[idx].assigned = Self.isAssigned(subject: subject, topic: topic, skill: skillName)
    }

    // MARK: - Deleting

    /// "Remove" on one saved skill: the skill and everything derived from
    /// it (sources, cached items, attempts) go; sessions drop its questions.
    public mutating func removeSkill(id: UUID) {
        let itemIds = Set(items.filter { $0.skillId == id }.map(\.id))
        skills.removeAll { $0.id == id }
        sources.removeAll { $0.skillId == id }
        items.removeAll { $0.skillId == id }
        attempts.removeAll { $0.skillId == id }
        dropFromSessions(itemIds: itemIds, skillId: id)
    }

    /// A chat (or some of its answers) was deleted: the associations go;
    /// cached items made from those answers and never attempted are
    /// invalidated, and attempted ones lose their link (it would point at
    /// nothing); a skill left with no source and no attempt is removed.
    /// A skill another answer or an attempt still supports survives with
    /// that work intact (spec §6: unrelated work is preserved).
    /// `alsoMessageIds`: answers deleted with the chat, for items linked to
    /// one that has no source row here.
    public mutating func removeSources(where shouldRemove: (StudySource) -> Bool, alsoMessageIds: Set<UUID> = []) {
        let gone = sources.filter(shouldRemove)
        let messageIds = Set(gone.compactMap(\.messageId)).union(alsoMessageIds)
        guard !gone.isEmpty || items.contains(where: { $0.sourceMessageId.map(messageIds.contains) ?? false })
        else { return }
        let touched = Set(gone.map(\.skillId))
        sources.removeAll(where: shouldRemove)
        let attempted = Set(attempts.map(\.itemId))
        for i in items.indices {
            guard let source = items[i].sourceMessageId, messageIds.contains(source) else { continue }
            if !attempted.contains(items[i].id) { items[i].invalidated = true }
            items[i].sourceMessageId = nil
        }
        for id in touched { pruneOrphan(skillId: id) }
    }

    public mutating func removeSources(conversationId: UUID, messageIds: Set<UUID> = []) {
        removeSources(where: { source in
            source.conversationId == conversationId || (source.messageId.map(messageIds.contains) ?? false)
        }, alsoMessageIds: messageIds)
    }

    public mutating func removeSources(messageIds: Set<UUID>) {
        removeSources(where: { $0.messageId.map(messageIds.contains) ?? false }, alsoMessageIds: messageIds)
    }

    /// "Merc was wrong" on these answers (spec §5.4, §11): every item made
    /// from them counts for nothing, attempted or not (scores are derived on
    /// read, so the attempts drop out), and their links go.
    public mutating func invalidateDerived(messageIds: Set<UUID>) {
        for i in items.indices where items[i].sourceMessageId.map(messageIds.contains) ?? false {
            items[i].invalidated = true
        }
        removeSources(messageIds: messageIds)
    }

    /// A skill from chat with no source and no attempt left is removed
    /// (with its cached items). Topic and starter skills have no source by
    /// design and stay until removed.
    private mutating func pruneOrphan(skillId: UUID) {
        guard let skill = skills.first(where: { $0.id == skillId }), skill.origin == .chat,
              !sources.contains(where: { $0.skillId == skillId }),
              !attempts.contains(where: { $0.skillId == skillId }) else { return }
        removeSkill(id: skillId)
    }

    private mutating func dropFromSessions(itemIds: Set<String>, skillId: UUID?) {
        for i in sessions.indices {
            var session = sessions[i]
            let before = session.itemOrder
            if !itemIds.isEmpty {
                session.itemOrder.removeAll { itemIds.contains($0) }
                for id in itemIds {
                    session.responses[id] = nil
                    session.submissionIds[id] = nil
                    session.outcomes[id] = nil
                }
            }
            if let skillId { session.scope.skillIds.removeAll { $0 == skillId } }
            if session.itemOrder != before {
                session.position = min(session.position, session.itemOrder.count)
            }
            sessions[i] = session
        }
        sessions.removeAll { $0.itemOrder.isEmpty && $0.scope.skillIds.isEmpty }
    }

    // MARK: - Items

    /// Cache items Merc wrote (a newer copy of the same id replaces it).
    public mutating func upsertItems(_ new: [StudyItem]) {
        for item in new {
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                var merged = item
                merged.invalidated = items[idx].invalidated || item.invalidated
                merged.reported = items[idx].reported || item.reported
                items[idx] = merged
            } else {
                items.append(item)
            }
        }
    }

    public func item(id: String) -> StudyItem? { items.first { $0.id == id } }

    /// Reported as a problem: excluded from scores pending resolution.
    public mutating func markReported(itemId: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemId }) else { return }
        items[idx].reported = true
    }

    /// Merc found the item's own key wrong: it counts for nothing.
    public mutating func markInvalidated(itemId: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemId }) else { return }
        items[idx].invalidated = true
    }

    /// Recent question stems on a skill (sent as `avoid`, so a new item is
    /// never a repeat).
    public func recentStems(skillId: UUID, limit: Int) -> [String] {
        Array(items.filter { $0.skillId == skillId }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(limit)
            .map(\.question))
    }

    // MARK: - Attempts

    /// Record a graded submission. A submission id already recorded is a
    /// no-op (retries, repeated taps, relaunch replays). Only the first
    /// graded submission for an item is `isFirst`. Returns whether anything
    /// was recorded.
    @discardableResult
    public mutating func recordAttempt(_ attempt: StudyAttempt) -> Bool {
        guard !attempts.contains(where: { $0.submissionId == attempt.submissionId }) else { return false }
        var attempt = attempt
        attempt.isFirst = !attempts.contains { $0.itemId == attempt.itemId }
        attempts.append(attempt)
        if let s = skills.firstIndex(where: { $0.id == attempt.skillId }) {
            skills[s].lastPracticedAt = max(skills[s].lastPracticedAt ?? attempt.at, attempt.at)
            skills[s].lastUsedAt = max(skills[s].lastUsedAt, attempt.at)
        }
        return true
    }

    public func attempts(skillId: UUID) -> [StudyAttempt] {
        attempts.filter { $0.skillId == skillId }
    }

    // MARK: - Sessions

    public mutating func upsertSession(_ session: StudySession) {
        if let idx = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[idx] = session
        } else {
            sessions.append(session)
        }
    }

    public mutating func removeSession(id: UUID) {
        sessions.removeAll { $0.id == id }
    }

    public func session(id: UUID) -> StudySession? { sessions.first { $0.id == id } }
}
