import Testing
import Foundation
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

    @Test("Unclear classification is Unassigned, never a guessed subject")
    func unassigned() {
        var bank = StudyBankData()
        bank.recordEncounter(CoachSkill(subject: "General", topic: "", skill: "", objective: ""),
                             conversationId: nil, messageId: UUID(), now: t0)
        bank.recordEncounter(CoachSkill(subject: "Biology", topic: "", skill: "", objective: ""),
                             conversationId: nil, messageId: UUID(), now: t0)
        #expect(bank.skills.allSatisfy { !$0.assigned })
        #expect(bank.skills.allSatisfy { $0.displaySubject == StudyBankData.unassignedSubject })
        #expect(StudyBankData.isAssigned(subject: "Chemistry", topic: "Stoichiometry", skill: ""))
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
            store.save(bank)
        }
        let reopened = try SwiftDataStudyBankStore(url: url)
        #expect(reopened.load() == bank)
        #expect(reopened.isPersistent)

        // A later save that removes things deletes their rows.
        var next = bank
        next.removeSkill(id: a)
        reopened.save(next)
        #expect(try SwiftDataStudyBankStore(url: url).load() == next)
    }

    @Test("Clearing deletes every record in the file")
    func deleteAll() throws {
        let url = tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var bank = StudyBankData()
        bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)
        let store = try SwiftDataStudyBankStore(url: url)
        store.save(bank)
        store.deleteAll()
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
