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
    /// A name from the fixed list (`StudySubject`).
    public var subject: String
    /// The subject as it was written, when the list files it under another
    /// name ("AP Calculus"): context for a practice request only.
    public var course: String?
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
    public var origin: Origin

    /// Any subject may be passed: it is filed under its name on the fixed
    /// list, so a row saved before the list reads back through it too.
    public init(id: UUID = UUID(), subject: String, course: String? = nil, topic: String, skill: String,
                objective: String, createdAt: Date, lastUsedAt: Date? = nil, lastPracticedAt: Date? = nil,
                encounterCount: Int = 0, prioritized: Bool = false, origin: Origin = .chat) {
        let labels = StudyLabels(subject: subject, topic: topic, skill: skill, course: course)
        self.id = id
        self.subject = labels.subject.rawValue
        self.course = labels.course
        self.topic = labels.topic
        self.skill = labels.skill
        self.objective = objective
        self.dedupeKey = labels.dedupeKey
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt ?? createdAt
        self.lastPracticedAt = lastPracticedAt
        self.encounterCount = encounterCount
        self.prioritized = prioritized
        self.origin = origin
    }

    /// The payload a practice request sends for this skill: the course as it
    /// was written, so "AP Calculus" still gets AP Calculus questions.
    public var payload: CoachSkill {
        let topicIsCourse = skill.isEmpty && course != nil && topic == course
        return CoachSkill(subject: course ?? subject, topic: topicIsCourse ? "" : topic, skill: skill,
                          objective: objective)
    }

    /// The same topic in full, on a row saved in its short form: it takes the
    /// subject, topic and skill the row was missing.
    mutating func fillIn(from full: StudySkill) {
        let short = StudyKey(dedupeKey)
        guard short.isShort(for: StudyKey(full.dedupeKey)) else { return }
        if short.isPhrase {
            // Its course and objective were made from the phrase.
            course = full.course
            if !full.objective.isEmpty { objective = full.objective }
        } else {
            course = course ?? full.course
        }
        subject = full.subject
        topic = full.topic
        skill = full.skill
        dedupeKey = full.dedupeKey
    }

    /// Filed under a real subject ("Other" is where the rest goes).
    public var assigned: Bool { subject != StudyBankData.unassignedSubject }

    /// What the student sees for it: the skill, else the topic, else the subject.
    public var displayName: String {
        if !skill.isEmpty { return skill }
        if !topic.isEmpty { return topic }
        return subject
    }

    /// The subject shown in lists.
    public var displaySubject: String { subject }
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
    /// The server's code worked this item's answer out itself and its
    /// explanation agrees. Nil (an item saved before, or never graded) means
    /// not checked.
    public var checked: Bool?
    /// The worked steps code computed, with `checked`.
    public var steps: [String]?

    public init(id: String, skillId: UUID, sourceMessageId: UUID? = nil, question: String, responseType: String,
                choices: [StudyChoice], unit: String?, itemToken: String, origin: String, genVersion: Int = 1,
                invalidated: Bool = false, reported: Bool = false, createdAt: Date,
                checked: Bool? = nil, steps: [String]? = nil) {
        self.checked = checked
        self.steps = steps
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
    /// When each of those was first sent: the day the answer counts on,
    /// however late its grade comes. Nil in sessions saved before it.
    public var submittedAt: [String: Date]?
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

    /// A question that is gone leaves nothing behind in the session.
    mutating func forget(itemId: String) {
        itemOrder.removeAll { $0 == itemId }
        responses[itemId] = nil
        submissionIds[itemId] = nil
        submittedAt?[itemId] = nil
        outcomes[itemId] = nil
        position = min(position, itemOrder.count)
    }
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

    /// Where a topic goes when its subject isn't one the list names (spec
    /// §6: never a guessed subject).
    public static let unassignedSubject = StudySubject.other.rawValue

    /// Subject labels that say nothing: not worth keeping as written.
    static let vagueSubjects: Set<String> = ["", "general", "misc", "miscellaneous", "other", "unknown",
                                             "none", "n a", "homework", "school", "study", "unassigned"]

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
        StudyLabels(subject: subject, topic: topic, skill: skill).dedupeKey
    }

    /// Field lengths the practice route accepts (`lib/schemas.js`).
    static func clean(_ text: String, limit: Int) -> String {
        let collapsed = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.cappedUTF16(limit)
    }

    public func skill(id: UUID) -> StudySkill? { skills.first { $0.id == id } }

    /// The skill an answer of Merc's was saved under, whatever its labels are
    /// now.
    public func skill(fromMessage messageId: UUID) -> StudySkill? {
        sources.first { $0.messageId == messageId }.flatMap { skill(id: $0.skillId) }
    }

    /// The saved skill `payload` is: the same labels, or the same topic
    /// written shorter (`StudyKey.isShort`: a card says "Chemistry,
    /// Stoichiometry, Limiting reactants", a student types "limiting
    /// reactants"). The shorter form counts only when one row fits, or one
    /// row is shown under that very name.
    public func skill(matching payload: CoachSkill) -> StudySkill? {
        let labels = StudyLabels(subject: payload.subject, topic: payload.topic, skill: payload.skill)
        if let same = skills.first(where: { $0.dedupeKey == labels.dedupeKey }) { return same }
        let key = StudyKey(labels.dedupeKey)
        let fits = skills.filter { row in
            let rowKey = StudyKey(row.dedupeKey)
            return key.isShort(for: rowKey) || rowKey.isShort(for: key)
        }
        if fits.count == 1 { return fits[0] }
        let named = fits.filter { StudyKey($0.dedupeKey).name == key.name }
        return named.count == 1 ? named[0] : nil
    }

    /// The bank with every skill filed under the fixed list, and rows that
    /// are now the same skill merged (what a store loads: rows saved before
    /// the list are read through it). The oldest row stays, whatever the
    /// order they come in; no attempt, item, source or session is lost. Done
    /// twice, it changes nothing.
    public func canonicalized() -> StudyBankData {
        var out = self
        out.skills = skills.map { row in
            StudySkill(id: row.id, subject: row.subject, course: row.course, topic: row.topic, skill: row.skill,
                       objective: row.objective, createdAt: row.createdAt, lastUsedAt: row.lastUsedAt,
                       lastPracticedAt: row.lastPracticedAt, encounterCount: row.encounterCount,
                       prioritized: row.prioritized, origin: row.origin)
        }
        var kept: [String: UUID] = [:]
        for row in out.skills.sorted(by: { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }) {
            if let target = kept[row.dedupeKey] {
                out.mergeSkill(row.id, into: target)
            } else {
                kept[row.dedupeKey] = row.id
            }
        }
        return out
    }

    /// The bank with each typed topic folded into the filed skill of the same
    /// name, for screens that list skills: "chain rule" typed in Study and
    /// the card's "Chain rule" under Math are one skill to a student.
    /// Only when exactly one filed skill has that name; what is saved stays
    /// as it is, so a wrong guess costs nothing.
    public func mergingTypedTwins() -> StudyBankData {
        /// 0: no subject from the list. 1: a subject and no topic. 2: filed.
        func filing(_ skill: StudySkill) -> Int {
            guard skill.assigned else { return 0 }
            return Self.normalize(skill.topic).isEmpty ? 1 : 2
        }
        var out = self
        for loose in [1, 0] {
            for row in out.skills where filing(row) == loose {
                let name = Self.normalize(row.displayName)
                let twins = out.skills.filter {
                    filing($0) > loose && (loose == 0 || $0.subject == row.subject) && Self.normalize($0.displayName) == name
                }
                if twins.count == 1, let twin = twins.first { out.mergeSkill(row.id, into: twin.id) }
            }
        }
        return out
    }

    // MARK: - Saving skills

    /// An eligible new question's skill (spec §6): one encounter per source
    /// answer (the answer and all its follow-ups), merged with the same
    /// skill saved before. Returns the skill's id, or nil when there is
    /// nothing usable to save.
    ///
    /// An answer that has its skill keeps it, whatever `payload` says now:
    /// the student may have changed the labels, and the same answer never
    /// brings the old ones back beside them.
    @discardableResult
    public mutating func recordEncounter(_ payload: CoachSkill, conversationId: UUID?, messageId: UUID?,
                                         now: Date, origin: StudySkill.Origin = .chat) -> UUID? {
        if let messageId, let source = sources.firstIndex(where: { $0.messageId == messageId }),
           let s = skills.firstIndex(where: { $0.id == sources[source].skillId }) {
            // A link saved without its chat's id learns it (so deleting the
            // chat finds it).
            if sources[source].conversationId == nil { sources[source].conversationId = conversationId }
            skills[s].lastUsedAt = max(skills[s].lastUsedAt, now)
            return skills[s].id
        }
        guard let id = upsertSkill(payload, now: now, origin: origin) else { return nil }
        if messageId != nil || conversationId != nil {
            // (A link still here points at a skill that is gone.)
            if messageId != nil { sources.removeAll { $0.messageId == messageId } }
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
    /// gets (one minted before it was saved: topic practice saves its skill
    /// with the first graded answer); the same skill already saved keeps its
    /// own.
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
        let new = StudySkill(id: newId ?? UUID(), subject: subject, topic: topic, skill: skillName,
                             objective: objective, createdAt: now, origin: origin)
        // By its id first: a skill saved under `newId` may have new labels.
        let saved = skill(matching: CoachSkill(subject: subject, topic: topic, skill: skillName, objective: objective))
        if let idx = skills.firstIndex(where: { $0.id == newId }) ?? skills.firstIndex(where: { $0.id == saved?.id }) {
            if skills[idx].id != newId { skills[idx].fillIn(from: new) }
            skills[idx].lastUsedAt = max(skills[idx].lastUsedAt, now)
            if skills[idx].objective.isEmpty, !objective.isEmpty { skills[idx].objective = objective }
            return skills[idx].id
        }
        skills.append(new)
        return new.id
    }

    /// "Save this for review": first in line, score untouched.
    public mutating func setPrioritized(_ prioritized: Bool, skillId: UUID) {
        guard let idx = skills.firstIndex(where: { $0.id == skillId }) else { return }
        skills[idx].prioritized = prioritized
    }

    /// The student corrected the labels. A skill that now matches another
    /// merges into it (sources, items, attempts and sessions follow).
    /// Returns the id the skill has now.
    @discardableResult
    public mutating func editSkill(id: UUID, subject: String, topic: String, skill: String) -> UUID? {
        guard let idx = skills.firstIndex(where: { $0.id == id }) else { return nil }
        let subject = Self.clean(subject, limit: 120)
        let topic = Self.clean(topic, limit: 120)
        let skillName = Self.clean(skill, limit: 120)
        guard !subject.isEmpty || !topic.isEmpty || !skillName.isEmpty else { return id }
        let labels = StudyLabels(subject: subject, topic: topic, skill: skillName)
        if let other = skills.first(where: { $0.dedupeKey == labels.dedupeKey && $0.id != id }) {
            mergeSkill(id, into: other.id)
            return other.id
        }
        // The course it was written as still fits only while the subject does.
        let course = labels.subject.rawValue == skills[idx].subject ? skills[idx].course : nil
        skills[idx].subject = labels.subject.rawValue
        skills[idx].course = labels.course ?? course
        skills[idx].topic = labels.topic
        skills[idx].skill = labels.skill
        skills[idx].dedupeKey = labels.dedupeKey
        return id
    }

    /// `id` and `target` are the same skill: everything on `id` moves to
    /// `target`, and `id` goes.
    private mutating func mergeSkill(_ id: UUID, into target: UUID) {
        guard id != target, let from = skills.firstIndex(where: { $0.id == id }),
              let into = skills.firstIndex(where: { $0.id == target }) else { return }
        let old = skills[from]
        skills[into].encounterCount += old.encounterCount
        skills[into].prioritized = skills[into].prioritized || old.prioritized
        skills[into].lastUsedAt = max(skills[into].lastUsedAt, old.lastUsedAt)
        skills[into].lastPracticedAt = [skills[into].lastPracticedAt, old.lastPracticedAt].compactMap { $0 }.max()
        if skills[into].objective.isEmpty { skills[into].objective = old.objective }
        if skills[into].course == nil { skills[into].course = old.course }
        // A topic the student chose outlives its chat links; a chat one
        // doesn't (`pruneOrphan`). The merged skill keeps the longer life.
        if skills[into].origin == .chat { skills[into].origin = old.origin }
        for i in sources.indices where sources[i].skillId == id { sources[i].skillId = target }
        for i in items.indices where items[i].skillId == id { items[i].skillId = target }
        for i in attempts.indices where attempts[i].skillId == id { attempts[i].skillId = target }
        for i in sessions.indices {
            sessions[i].scope.skillIds = sessions[i].scope.skillIds.map { $0 == id ? target : $0 }
        }
        skills.remove(at: from)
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
            for id in itemIds where sessions[i].itemOrder.contains(id) { sessions[i].forget(itemId: id) }
            if let skillId { sessions[i].scope.skillIds.removeAll { $0 == skillId } }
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
                merged.checked = item.checked ?? items[idx].checked
                merged.steps = item.steps ?? items[idx].steps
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

    /// One graded answer, all of it or none: its skill (saved now if the bank
    /// doesn't have it), the questions, the attempt and the session. Keyed by
    /// the attempt's submission id: a repeat changes nothing at all.
    @discardableResult
    public mutating func commit(_ answer: StudyGradedAnswer, now: Date) -> StudyCommitOutcome {
        if let done = attempts.first(where: { $0.submissionId == answer.attempt.submissionId }) {
            return .duplicate(skillId: done.skillId)
        }
        let asked = answer.attempt.skillId
        var saved: UUID? = asked
        if let source = answer.source, let new = answer.skill {
            saved = recordEncounter(new.skill, conversationId: source.conversationId, messageId: source.messageId,
                                    now: now, origin: skill(matching: new.skill)?.origin ?? new.origin)
        } else if let new = answer.skill {
            saved = saveSkill(new.skill, now: now, origin: new.origin, id: new.id)
        }
        guard let skillId = saved, skill(id: skillId) != nil else { return .dropped }
        let known = Set(skills.map(\.id))
        upsertItems(answer.items.map { item in
            var item = item
            if item.skillId == asked { item.skillId = skillId }
            return item
        }.filter { known.contains($0.skillId) })
        var attempt = answer.attempt
        attempt.skillId = skillId
        recordAttempt(attempt)
        if answer.excluded { markReported(itemId: attempt.itemId) }
        if var session = answer.session {
            session.scope.skillIds = session.scope.skillIds.map { $0 == asked ? skillId : $0 }
            storeSession(session)
        }
        return .recorded(skillId: skillId)
    }

    // MARK: - Sessions

    /// Save a session as far as the bank knows its questions and skills (a
    /// removed skill's questions stay out). One with none left isn't saved.
    public mutating func storeSession(_ session: StudySession) {
        var session = session
        let known = Set(items.map(\.id))
        for id in session.itemOrder where !known.contains(id) { session.forget(itemId: id) }
        let skillIds = Set(skills.map(\.id))
        session.scope.skillIds.removeAll { !skillIds.contains($0) }
        guard !session.itemOrder.isEmpty else { return }
        upsertSession(session)
    }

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
