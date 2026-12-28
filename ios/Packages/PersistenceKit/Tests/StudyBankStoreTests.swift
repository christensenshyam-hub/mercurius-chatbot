import Testing
import Foundation
import SwiftData
@testable import PersistenceKit
import NetworkingKit

private let chem = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                              objective: "Find product yield from the starting amounts of two reactants.")
private let calc = CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                              objective: "Differentiate a composite function.")
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func tempStoreURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("StudyBankTests-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("StudyBank.store")
}

private func item(_ id: String, skill: UUID, source: UUID? = nil, at: Date = t0) -> StudyItem {
    StudyItem(id: id, skillId: skill, sourceMessageId: source, question: "Q \(id)", responseType: "numeric",
              choices: [], unit: "mol", itemToken: "s1.sealed-\(id)", origin: "practice", createdAt: at)
}

private func attempt(_ item: String, skill: UUID, submission: String, correct: Bool, at: Date = t0,
                     eligible: Bool = true) -> StudyAttempt {
    StudyAttempt(itemId: item, skillId: skill, submissionId: submission, at: at, correct: correct, isFirst: true,
                 serverEligible: eligible, origin: "practice")
}

/// The practice item's table as it was before R2 fixes pass 2: no `checked`,
/// no `stepsJSON`. Same entity names, so a file written with it is what an
/// upgrading device has.
private enum StudyBankSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [StudySkillRecord.self, StudySourceRecord.self, PracticeItemRecord.self, AttemptRecord.self,
         StudySessionRecord.self]
    }

    @Model
    final class PracticeItemRecord {
        @Attribute(.unique) var id: String
        var skillId: UUID
        var sourceMessageId: UUID?
        var question: String
        var responseType: String
        var choicesJSON: Data
        var unit: String?
        var itemToken: String
        var origin: String
        var genVersion: Int
        var invalidated: Bool
        var reported: Bool
        var createdAt: Date

        init(id: String, skillId: UUID) {
            self.id = id
            self.skillId = skillId
            question = "Q \(id)"
            responseType = "numeric"
            choicesJSON = Data("[]".utf8)
            itemToken = "s1.old"
            origin = "practice"
            genVersion = 1
            invalidated = false
            reported = false
            createdAt = t0
        }
    }
}

@Suite("Study bank: whether an explanation was checked (R2 fixes pass 2)", .serialized)
@MainActor
struct StudyItemCheckedTests {
    @Test("A store from before opens with its items unchecked, then keeps checked and steps")
    func upgrade() throws {
        let url = tempStoreURL()
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let skill = UUID()
        do {
            let schema = Schema(versionedSchema: StudyBankSchemaV1.self)
            let config = ModelConfiguration("StudyBank", schema: schema, url: url)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            context.insert(StudyBankSchemaV1.PracticeItemRecord(id: "old", skillId: skill))
            try context.save()
        }
        let store = try SwiftDataStudyBankStore(url: url)
        var bank = store.load()
        #expect(bank.items.map(\.id) == ["old"] && bank.items[0].question == "Q old")
        #expect(bank.items[0].checked == nil && bank.items[0].steps == nil)
        bank.items[0].checked = true
        bank.items[0].steps = ["2 × 3 = 6", "6 mol"]
        try store.save(bank)
        let after = try SwiftDataStudyBankStore(url: url).load().items[0]
        #expect(after.checked == true && after.steps == ["2 × 3 = 6", "6 mol"])
    }

    @Test("A set that waits outside the bank, saved before, reads back unchecked")
    func pendingItem() throws {
        var json = try #require(try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(item("a", skill: UUID()))) as? [String: Any])
        json["checked"] = nil
        json["steps"] = nil
        let old = try JSONDecoder().decode(StudyItem.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.checked == nil && old.steps == nil)
    }

    @Test("Seeing an item again without a grade keeps what is known about it")
    func upsertKeeps() {
        var bank = StudyBankData()
        let skill = bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)!
        var graded = item("a", skill: skill)
        graded.checked = true
        graded.steps = ["6 mol"]
        bank.upsertItems([graded])
        bank.upsertItems([item("a", skill: skill)])
        #expect(bank.items[0].checked == true && bank.items[0].steps == ["6 mol"])
    }
}

/// Spec R2 Pass 3 (spec §6): the study bank's rules and its own SwiftData
/// store file.
@Suite("Study bank: data rules")
struct StudyBankDataTests {

    @Test("One answer is one encounter, however often its frames arrive; repeats of a skill merge")
    func encountersDedupe() {
        var bank = StudyBankData()
        let conv = UUID(), m1 = UUID(), m2 = UUID()
        let a = bank.recordEncounter(chem, conversationId: conv, messageId: m1, now: t0)
        let again = bank.recordEncounter(chem, conversationId: conv, messageId: m1, now: t0.addingTimeInterval(5))
        let b = bank.recordEncounter(
            CoachSkill(subject: "chemistry", topic: "stoichiometry ", skill: "Limiting  reactants!", objective: ""),
            conversationId: conv, messageId: m2, now: t0.addingTimeInterval(60))
        #expect(a != nil && a == again && a == b)
        #expect(bank.skills.count == 1)
        #expect(bank.sources.count == 2)
        #expect(bank.skills[0].encounterCount == 2)
        #expect(bank.attempts.isEmpty, "an encounter is never an attempt")
    }

    @Test("Skills that only share a broad label stay apart")
    func broadLabelsDontMerge() {
        var bank = StudyBankData()
        bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)
        bank.recordEncounter(CoachSkill(subject: "Chemistry", topic: "Gases", skill: "Ideal gas law", objective: ""),
                             conversationId: nil, messageId: UUID(), now: t0)
        #expect(bank.skills.count == 2)
    }

    @Test("A subject the list doesn't name is Other, never a guessed one; a named one is itself")
    func unassigned() {
        var bank = StudyBankData()
        bank.recordEncounter(CoachSkill(subject: "General", topic: "", skill: "", objective: ""),
                             conversationId: nil, messageId: UUID(), now: t0)
        bank.recordEncounter(CoachSkill(subject: "Biology", topic: "", skill: "", objective: ""),
                             conversationId: nil, messageId: UUID(), now: t0)
        #expect(bank.skills.map(\.displaySubject) == ["Other", "Biology"])
        #expect(bank.skills.map(\.assigned) == [false, true])
    }

    @Test("Deleting a chat: shared skills keep their other sources; unattempted items from it are invalidated")
    func sourceDeletionWithSharedSkills() {
        var bank = StudyBankData()
        let conv1 = UUID(), conv2 = UUID(), m1 = UUID(), m2 = UUID()
        let shared = bank.recordEncounter(chem, conversationId: conv1, messageId: m1, now: t0)!
        bank.recordEncounter(chem, conversationId: conv2, messageId: m2, now: t0)
        let lonely = bank.recordEncounter(calc, conversationId: conv1, messageId: UUID(), now: t0)!
        bank.upsertItems([item("i1", skill: shared, source: m1), item("i2", skill: shared, source: m1),
                          item("i3", skill: shared, source: m2)])
        bank.recordAttempt(attempt("i2", skill: shared, submission: "s2", correct: false))

        bank.removeSources(conversationId: conv1)

        #expect(bank.skill(id: shared) != nil, "another chat still supports it")
        #expect(bank.skill(id: lonely) == nil, "no source and no attempt left")
        #expect(bank.sources.map(\.messageId) == [m2])
        #expect(bank.item(id: "i1")?.invalidated == true, "made from the deleted answer, never attempted")
        #expect(bank.item(id: "i2")?.invalidated == false, "attempted: the student's work is kept")
        #expect(bank.item(id: "i3")?.invalidated == false, "unrelated work is preserved")

        bank.removeSources(conversationId: conv2)
        #expect(bank.skill(id: shared) != nil, "an attempt still stands on it")
        #expect(bank.attempts.count == 1)
    }

    @Test("Removing a skill removes everything derived from it, and its questions in sessions")
    func removeSkill() {
        var bank = StudyBankData()
        let a = bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)!
        let b = bank.recordEncounter(calc, conversationId: nil, messageId: UUID(), now: t0)!
        bank.upsertItems([item("i1", skill: a), item("i2", skill: b)])
        bank.recordAttempt(attempt("i1", skill: a, submission: "s1", correct: true))
        bank.upsertSession(StudySession(kind: .quickReview, title: "Quick review", scope: StudyScope(skillIds: [a, b]),
                                        feedback: true, requestedCount: 2, itemOrder: ["i1", "i2"], position: 1,
                                        createdAt: t0))
        bank.removeSkill(id: a)
        #expect(bank.skills.map(\.id) == [b])
        #expect(bank.items.map(\.id) == ["i2"])
        #expect(bank.attempts.isEmpty)
        #expect(bank.sessions.first?.itemOrder == ["i2"])
        #expect(bank.sessions.first?.position == 1)
    }

    @Test("Correcting labels merges into a matching skill (sources, items, attempts follow)")
    func editMerges() {
        var bank = StudyBankData()
        let a = bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)!
        let b = bank.recordEncounter(CoachSkill(subject: "Chem", topic: "Stoich", skill: "Limiting reagent",
                                                objective: ""), conversationId: nil, messageId: UUID(), now: t0)!
        bank.upsertItems([item("i1", skill: b)])
        bank.recordAttempt(attempt("i1", skill: b, submission: "s1", correct: false))
        bank.editSkill(id: b, subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants")
        #expect(bank.skills.map(\.id) == [a])
        #expect(bank.skills[0].encounterCount == 2)
        #expect(bank.attempts.first?.skillId == a)
        #expect(bank.items.first?.skillId == a)
    }

    @Test("A submission is recorded once; only the first graded submission of an item is first")
    func attemptsDedupe() {
        var bank = StudyBankData()
        let a = bank.saveSkill(chem, now: t0, origin: .topic)!
        let first = bank.recordAttempt(attempt("i1", skill: a, submission: "s1", correct: false))
        let replay = bank.recordAttempt(attempt("i1", skill: a, submission: "s1", correct: false))
        let retry = bank.recordAttempt(attempt("i1", skill: a, submission: "s2", correct: true))
        #expect(first)
        #expect(!replay, "same submission")
        #expect(retry)
        #expect(bank.attempts.map(\.isFirst) == [true, false])
        #expect(bank.skill(id: a)?.lastPracticedAt == t0)
    }
}

@Suite("Study bank: SwiftData store")
@MainActor
struct StudyBankStoreTests {

    @Test("Saved skills, items, attempts and sessions survive a relaunch (a new container on the same file)")
    func persistsAcrossReopen() throws {
        let url = tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var bank = StudyBankData()
        let conv = UUID(), message = UUID()
        let a = bank.recordEncounter(chem, conversationId: conv, messageId: message, now: t0)!
        bank.setPrioritized(true, skillId: a)
        bank.upsertItems([StudyItem(id: "i1", skillId: a, sourceMessageId: message, question: "Which runs out?",
                                    responseType: "single_choice",
                                    choices: [StudyChoice(id: "a", label: "H₂"), StudyChoice(id: "b", label: "O₂"),
                                              StudyChoice(id: "c", label: "Neither")],
                                    unit: nil, itemToken: "s1.sealed", origin: "test", createdAt: t0)])
        bank.recordAttempt(attempt("i1", skill: a, submission: "sub-1", correct: true))
        bank.upsertSession(StudySession(kind: .test, title: "Chemistry", scope: StudyScope(subject: "Chemistry",
                                        skillIds: [a]), feedback: false, requestedCount: 1, itemOrder: ["i1"],
                                        responses: ["i1": StudyResponse(choiceId: "b")],
                                        submissionIds: ["i1": "sub-1"],
                                        outcomes: ["i1": StudyOutcome(correct: true, counted: true)], createdAt: t0))
        do {
            let store = try SwiftDataStudyBankStore(url: url)
            try store.save(bank)
        }
        let reopened = try SwiftDataStudyBankStore(url: url)
        #expect(reopened.load() == bank)
        #expect(reopened.isPersistent)

        // A later save that removes things deletes their rows.
        var next = bank
        next.removeSkill(id: a)
        try reopened.save(next)
        #expect(try SwiftDataStudyBankStore(url: url).load() == next)
    }

    @Test("Clearing deletes every record in the file")
    func deleteAll() throws {
        let url = tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var bank = StudyBankData()
        bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)
        let store = try SwiftDataStudyBankStore(url: url)
        try store.save(bank)
        try store.deleteAll()
        #expect(try SwiftDataStudyBankStore(url: url).load().isEmpty)
    }

    @Test("Preferences: unset by default, a choice sticks, reset forgets both")
    func preferences() {
        let suite = "study.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = StudyPreferences(defaults: defaults)
        #expect(prefs.saveChoice == .unset)
        #expect(!prefs.invitationHandled)
        prefs.saveChoice = .off
        prefs.invitationHandled = true
        #expect(StudyPreferences(defaults: defaults).saveChoice == .off)
        prefs.reset()
        #expect(prefs.saveChoice == .unset)
        #expect(!prefs.invitationHandled)
    }
}
