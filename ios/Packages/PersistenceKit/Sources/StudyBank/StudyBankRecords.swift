import Foundation
import SwiftData

// The study bank's SwiftData models (docs/spec-r2/DESIGN.md §7). They live in
// their OWN container and store file (`StudyBank.store`), so the chat store's
// schema is untouched and "Clear saved topics" is one call. Every attribute
// that may be added later must be optional or defaulted (lightweight,
// additive migration). Lists are JSON in `Data` attributes.

@Model
public final class StudySkillRecord {
    @Attribute(.unique) public var id: UUID
    public var subject: String
    /// Added with the fixed subject list; nil on older rows.
    public var course: String?
    public var topic: String
    public var skill: String
    public var objective: String
    public var dedupeKey: String
    public var createdAt: Date
    public var lastUsedAt: Date
    public var lastPracticedAt: Date?
    public var encounterCount: Int
    public var prioritized: Bool
    public var assigned: Bool
    public var origin: String

    init(_ value: StudySkill) {
        id = value.id
        subject = value.subject
        course = value.course
        topic = value.topic
        skill = value.skill
        objective = value.objective
        dedupeKey = value.dedupeKey
        createdAt = value.createdAt
        lastUsedAt = value.lastUsedAt
        lastPracticedAt = value.lastPracticedAt
        encounterCount = value.encounterCount
        prioritized = value.prioritized
        assigned = value.assigned
        origin = value.origin.rawValue
    }

    func update(from value: StudySkill) {
        if subject != value.subject { subject = value.subject }
        if course != value.course { course = value.course }
        if topic != value.topic { topic = value.topic }
        if skill != value.skill { skill = value.skill }
        if objective != value.objective { objective = value.objective }
        if dedupeKey != value.dedupeKey { dedupeKey = value.dedupeKey }
        if createdAt != value.createdAt { createdAt = value.createdAt }
        if lastUsedAt != value.lastUsedAt { lastUsedAt = value.lastUsedAt }
        if lastPracticedAt != value.lastPracticedAt { lastPracticedAt = value.lastPracticedAt }
        if encounterCount != value.encounterCount { encounterCount = value.encounterCount }
        if prioritized != value.prioritized { prioritized = value.prioritized }
        if assigned != value.assigned { assigned = value.assigned }
        if origin != value.origin.rawValue { origin = value.origin.rawValue }
    }

    /// Read through the fixed subject list, whatever the row was saved as.
    var value: StudySkill {
        StudySkill(id: id, subject: subject, course: course, topic: topic, skill: skill, objective: objective,
                   createdAt: createdAt, lastUsedAt: lastUsedAt, lastPracticedAt: lastPracticedAt,
                   encounterCount: encounterCount, prioritized: prioritized,
                   origin: StudySkill.Origin(rawValue: origin) ?? .chat)
    }
}

@Model
public final class StudySourceRecord {
    @Attribute(.unique) public var id: UUID
    public var skillId: UUID
    public var conversationId: UUID?
    public var messageId: UUID?
    public var createdAt: Date
    public var dedupeKey: String

    init(_ value: StudySource) {
        id = value.id
        skillId = value.skillId
        conversationId = value.conversationId
        messageId = value.messageId
        createdAt = value.createdAt
        dedupeKey = value.dedupeKey
    }

    func update(from value: StudySource) {
        if skillId != value.skillId { skillId = value.skillId }
        if conversationId != value.conversationId { conversationId = value.conversationId }
        if messageId != value.messageId { messageId = value.messageId }
        if dedupeKey != value.dedupeKey { dedupeKey = value.dedupeKey }
    }

    var value: StudySource {
        var source = StudySource(id: id, skillId: skillId, conversationId: conversationId, messageId: messageId,
                                 createdAt: createdAt)
        source.dedupeKey = dedupeKey
        return source
    }
}

@Model
public final class PracticeItemRecord {
    @Attribute(.unique) public var id: String
    public var skillId: UUID
    public var sourceMessageId: UUID?
    public var question: String
    public var responseType: String
    public var choicesJSON: Data
    public var unit: String?
    /// Sealed by the server (AES-256-GCM): the key is not readable here.
    public var itemToken: String
    public var origin: String
    public var genVersion: Int
    public var invalidated: Bool
    public var reported: Bool
    public var createdAt: Date
    // R2 fixes pass 2: optional, so a store written before opens as it is.
    public var checked: Bool?
    public var stepsJSON: Data?

    init(_ value: StudyItem) {
        checked = value.checked
        stepsJSON = Self.encoded(value.steps)
        id = value.id
        skillId = value.skillId
        sourceMessageId = value.sourceMessageId
        question = value.question
        responseType = value.responseType
        choicesJSON = (try? JSONEncoder().encode(value.choices)) ?? Data("[]".utf8)
        unit = value.unit
        itemToken = value.itemToken
        origin = value.origin
        genVersion = value.genVersion
        invalidated = value.invalidated
        reported = value.reported
        createdAt = value.createdAt
    }

    func update(from value: StudyItem) {
        if skillId != value.skillId { skillId = value.skillId }
        if sourceMessageId != value.sourceMessageId { sourceMessageId = value.sourceMessageId }
        if invalidated != value.invalidated { invalidated = value.invalidated }
        if reported != value.reported { reported = value.reported }
        if itemToken != value.itemToken { itemToken = value.itemToken }
        if checked != value.checked { checked = value.checked }
        let steps = Self.encoded(value.steps)
        if stepsJSON != steps { stepsJSON = steps }
    }

    private static func encoded(_ steps: [String]?) -> Data? {
        steps.flatMap { try? JSONEncoder().encode($0) }
    }

    var value: StudyItem {
        StudyItem(id: id, skillId: skillId, sourceMessageId: sourceMessageId, question: question,
                  responseType: responseType,
                  choices: (try? JSONDecoder().decode([StudyChoice].self, from: choicesJSON)) ?? [],
                  unit: unit, itemToken: itemToken, origin: origin, genVersion: genVersion,
                  invalidated: invalidated, reported: reported, createdAt: createdAt, checked: checked,
                  steps: stepsJSON.flatMap { try? JSONDecoder().decode([String].self, from: $0) })
    }
}

@Model
public final class AttemptRecord {
    @Attribute(.unique) public var id: UUID
    public var itemId: String
    public var skillId: UUID
    @Attribute(.unique) public var submissionId: String
    public var at: Date
    /// `correct` or `incorrect` (an ungraded answer never makes a record).
    public var outcome: String
    public var isFirst: Bool
    public var hintsSeen: Bool
    public var revealed: Bool
    public var eligible: Bool
    public var origin: String
    public var reason: String?

    init(_ value: StudyAttempt) {
        id = value.id
        itemId = value.itemId
        skillId = value.skillId
        submissionId = value.submissionId
        at = value.at
        outcome = value.correct ? "correct" : "incorrect"
        isFirst = value.isFirst
        hintsSeen = value.hintsSeen
        revealed = value.revealed
        eligible = value.serverEligible
        origin = value.origin
        reason = value.reason
    }

    func update(from value: StudyAttempt) {
        if skillId != value.skillId { skillId = value.skillId }
        if isFirst != value.isFirst { isFirst = value.isFirst }
        // Only `settleFutureDates` changes it.
        if at != value.at { at = value.at }
    }

    var value: StudyAttempt {
        StudyAttempt(id: id, itemId: itemId, skillId: skillId, submissionId: submissionId, at: at,
                     correct: outcome == "correct", isFirst: isFirst, hintsSeen: hintsSeen, revealed: revealed,
                     serverEligible: eligible, origin: origin, reason: reason)
    }
}

@Model
public final class StudySessionRecord {
    @Attribute(.unique) public var id: UUID
    public var kind: String
    /// The whole session (scope, order, answers, outcomes) as JSON.
    public var payload: Data
    public var state: String
    public var createdAt: Date
    public var updatedAt: Date

    init(_ value: StudySession) {
        id = value.id
        kind = value.kind.rawValue
        payload = (try? Self.encoder.encode(value)) ?? Data()
        state = value.state.rawValue
        createdAt = value.createdAt
        updatedAt = value.updatedAt
    }

    func update(from value: StudySession) {
        guard let data = try? Self.encoder.encode(value), data != payload else { return }
        payload = data
        state = value.state.rawValue
        updatedAt = value.updatedAt
    }

    var value: StudySession? { try? JSONDecoder().decode(StudySession.self, from: payload) }

    /// Sorted keys: the same session always encodes to the same bytes, so
    /// an unchanged session is never rewritten.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
