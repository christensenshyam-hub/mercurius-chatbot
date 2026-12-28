import Testing
import Foundation
import SwiftData
@testable import PersistenceKit
import NetworkingKit

// R2 fixes, section 3 item 5: one fixed subject list. Everything saved,
// edited or read back goes through it, and rows that turn out to be the same
// skill become one without losing an attempt. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private let sharedCasesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/PersistenceKit/Tests
    .deletingLastPathComponent()   // …/Packages/PersistenceKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root
    .appendingPathComponent("tests/fixtures/r2-fixes/subject-cases.json")

@Suite("Study subjects: the fixed list")
struct StudySubjectTests {

    private struct Cases: Decodable {
        let subjects: [String]
        let cases: [[String]]
    }

    @Test("The list and what each name files under are the server's (the shared cases)")
    func sharedCases() throws {
        let shared = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: sharedCasesURL))
        #expect(shared.subjects == StudySubject.allCases.map(\.rawValue))
        #expect(shared.cases.count > 60)
        for line in shared.cases {
            let filed = StudySubject.canonical(line[0])
            #expect(filed.rawValue == line[1], "\(line[0])")
            #expect(StudySubject.canonical(filed.rawValue) == filed, "filing it again changes nothing")
        }
    }

    @Test("Every name on the list is itself, and no other name belongs to two subjects")
    func listIsSound() {
        for subject in StudySubject.allCases {
            #expect(StudySubject.canonical(subject.rawValue.uppercased()) == subject)
        }
        for (subject, names) in StudySubject.aliases {
            #expect(names.allSatisfy { StudySubject.canonical($0) == subject && StudySubject.nameKey($0) == $0 })
        }
        let names = StudySubject.aliases.flatMap(\.1) + StudySubject.allCases.map { StudySubject.nameKey($0.rawValue) }
        #expect(Set(names).count == names.count)
        #expect(StudySubject.aliases.map(\.0) == StudySubject.allCases)
    }

    @Test("A course keeps its name for the questions, never as a subject")
    func course() {
        let calc = StudySkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule", objective: "o",
                              createdAt: t0)
        #expect(calc.subject == "Math" && calc.displaySubject == "Math")
        #expect(calc.payload == CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                                           objective: "o"))
        // One typed phrase stays readable once its subject is Other.
        let typed = StudySkill(subject: "Photosynthesis", topic: "", skill: "", objective: "", createdAt: t0)
        #expect(typed.subject == "Other" && typed.displayName == "Photosynthesis")
        #expect(typed.payload.subject == "Photosynthesis" && typed.payload.topic.isEmpty)
        // Its own payload finds it again.
        var bank = StudyBankData(skills: [calc, typed])
        #expect(bank.skill(matching: calc.payload)?.id == calc.id)
        #expect(bank.skill(matching: typed.payload)?.id == typed.id)
        // Editing to another subject drops the old course.
        bank.editSkill(id: calc.id, subject: "Physics", topic: "Motion", skill: "Chain rule")
        #expect(bank.skill(id: calc.id)?.payload.subject == "Physics")
    }
}

@Suite("Study subjects: a topic and its short name")
struct StudyShortNameTests {
    private func skill(_ subject: String, _ topic: String, _ skill: String) -> CoachSkill {
        CoachSkill(subject: subject, topic: topic, skill: skill, objective: "o")
    }

    private func bank(_ rows: CoachSkill...) -> StudyBankData {
        var bank = StudyBankData()
        for row in rows { bank.saveSkill(row, now: t0, origin: .chat) }
        return bank
    }

    @Test("Only when one row fits, or one is shown under that very name")
    func unambiguous() {
        var two = bank(skill("Biology", "Photosynthesis", "Light reactions"),
                       skill("Biology", "Photosynthesis", "Calvin cycle"))
        #expect(two.skills.count == 2)
        #expect(two.skill(matching: skill("Photosynthesis", "", "")) == nil)
        two.saveSkill(skill("Biology", "Energy", "Photosynthesis"), now: t0, origin: .chat)
        #expect(two.skill(matching: skill("Photosynthesis", "", ""))?.topic == "Energy")
        let gases = bank(skill("Chemistry", "Gases", "Units"), skill("Chemistry", "Solutions", "Units"))
        #expect(gases.skill(matching: skill("Chemistry", "", "Units")) == nil)
    }

    @Test("Never on a subject alone, across subjects, or between two things under Other")
    func neverBroad() {
        let chem = bank(skill("Chemistry", "Stoichiometry", "Limiting reactants"))
        for other in [skill("Chemistry", "", ""), skill("AP Chemistry", "", ""), skill("Physics", "", "Limiting reactants"),
                      skill("Chemistry", "Kinetics", "Limiting reactants"), skill("Chemistry", "", "Stoichiometry")] {
            #expect(chem.skill(matching: other) == nil, "\(other)")
        }
        let craft = bank(skill("Cooking", "Bread", "Basics"))
        #expect(craft.skill(matching: skill("Knitting", "", "Basics")) == nil)
        #expect(craft.skill(matching: skill("Bread", "", "")) == nil)
    }

    @Test("A short row takes the full name once; the next skill of that topic is its own row")
    func filledOnce() {
        var typed = bank(skill("Photosynthesis", "", ""))
        let id = typed.skills[0].id
        #expect(typed.saveSkill(skill("Biology", "Photosynthesis", "Light reactions"), now: t0, origin: .chat) == id)
        #expect(typed.skills.map(\.subject) == ["Biology"] && typed.skills[0].course == nil)
        #expect(typed.saveSkill(skill("Biology", "Photosynthesis", "Calvin cycle"), now: t0, origin: .chat) != id)
        #expect(typed.skills.count == 2 && typed.canonicalized() == typed)
        var course = bank(skill("AP Chemistry", "", "Limiting reactants"))
        course.saveSkill(skill("Chemistry", "Stoichiometry", "Limiting reactants"), now: t0, origin: .chat)
        #expect(course.skills.count == 1 && course.skills[0].payload.subject == "AP Chemistry")
        #expect(course.skills[0].topic == "Stoichiometry")
    }
}

/// The skill row as builds before the list wrote it (no `course`). SwiftData
/// names the entity after the class, so this is the same table.
private enum BeforeTheList {
    @Model
    final class StudySkillRecord {
        @Attribute(.unique) var id: UUID
        var subject: String
        var topic: String
        var skill: String
        var objective: String
        var dedupeKey: String
        var createdAt: Date
        var lastUsedAt: Date
        var lastPracticedAt: Date?
        var encounterCount: Int
        var prioritized: Bool
        var assigned: Bool
        var origin: String

        init(subject: String, topic: String, skill: String, at: Date) {
            id = UUID()
            self.subject = subject
            self.topic = topic
            self.skill = skill
            objective = ""
            dedupeKey = [subject, topic, skill].map(StudyBankData.normalize).joined(separator: "|")
            createdAt = at
            lastUsedAt = at
            encounterCount = 1
            prioritized = false
            assigned = true
            origin = "chat"
        }
    }
}

@Suite("Study subjects: rows saved before the list")
@MainActor
struct StudySubjectMigrationTests {

    private struct OldRow {
        let id = UUID()
        let subject: String
        let at: Date
        let item: String
        let correct: Bool
    }

    /// A store file as an earlier build left it: two rows for one topic, each
    /// with its own attempt, item, chat link and place in a session.
    private func writeOldStore(_ url: URL, _ rows: [OldRow]) throws {
        let config = ModelConfiguration("StudyBank", schema: SwiftDataStudyBankStore.schema, url: url)
        let container = try ModelContainer(for: SwiftDataStudyBankStore.schema, configurations: [config])
        let context = ModelContext(container)
        for row in rows {
            let record = StudySkillRecord(StudySkill(id: row.id, subject: "Other", topic: "Checking facts",
                                                     skill: "Verify an AI answer", objective: "", createdAt: row.at,
                                                     encounterCount: 1))
            record.subject = row.subject
            record.dedupeKey = "\(row.subject.lowercased())|checking facts|verify an ai answer"
            record.course = nil
            context.insert(record)
            context.insert(StudySourceRecord(StudySource(skillId: row.id, conversationId: nil, messageId: UUID(),
                                                         createdAt: row.at)))
            context.insert(PracticeItemRecord(StudyItem(id: row.item, skillId: row.id, question: "Q \(row.item)",
                                                        responseType: "numeric", choices: [], unit: nil,
                                                        itemToken: "t", origin: "practice", createdAt: row.at)))
            context.insert(AttemptRecord(StudyAttempt(itemId: row.item, skillId: row.id, submissionId: "s-\(row.item)",
                                                      at: row.at, correct: row.correct, isFirst: true,
                                                      serverEligible: true, origin: "practice")))
        }
        context.insert(StudySessionRecord(StudySession(
            kind: .quickReview, title: "Quick review", scope: StudyScope(skillIds: rows.map(\.id)), feedback: true,
            requestedCount: 2, itemOrder: rows.map(\.item), createdAt: t0)))
        try context.save()
    }

    @Test("\"AI literacy\" and \"Digital literacy\" become one skill, whichever was saved first; every attempt stays",
          arguments: [["AI literacy", "Digital literacy"], ["Digital literacy", "AI literacy"]])
    func mergesOldRows(subjects: [String]) throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudySubjects-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = OldRow(subject: subjects[0], at: t0, item: "i1", correct: true)
        let second = OldRow(subject: subjects[1], at: t0.addingTimeInterval(60), item: "i2", correct: false)
        try writeOldStore(url, [first, second])

        let store = try SwiftDataStudyBankStore(url: url)
        let bank = store.load()
        #expect(bank.skills.map(\.id) == [first.id], "the older row stays")
        #expect(bank.skills.first?.subject == "AI literacy")
        #expect(bank.skills.first?.encounterCount == 2)
        #expect(bank.attempts.map(\.submissionId) == ["s-i1", "s-i2"])
        #expect(bank.attempts.map(\.correct) == [true, false])
        #expect(bank.attempts.allSatisfy { $0.skillId == first.id })
        #expect(bank.items.count == 2 && bank.items.allSatisfy { $0.skillId == first.id })
        #expect(bank.sources.count == 2 && bank.sources.allSatisfy { $0.skillId == first.id })
        #expect(bank.sessions.first?.scope.skillIds == [first.id, first.id], "one entry per question, as before")
        #expect(bank.sessions.first?.itemOrder == ["i1", "i2"])

        // Again changes nothing: read twice, saved, read by a new launch.
        #expect(bank.canonicalized() == bank)
        #expect(store.load() == bank)
        try store.save(bank)
        #expect(try SwiftDataStudyBankStore(url: url).load() == bank)
    }

    @Test("A file from an earlier build opens, with its topics under their subjects")
    func opensEarlierFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudyEarlier-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do {
            let schema = Schema([BeforeTheList.StudySkillRecord.self, StudySourceRecord.self, PracticeItemRecord.self,
                                 AttemptRecord.self, StudySessionRecord.self])
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration("StudyBank", schema: schema, url: url)])
            let context = ModelContext(container)
            let calculus = BeforeTheList.StudySkillRecord(subject: "AP Calculus", topic: "Derivatives",
                                                          skill: "Chain rule", at: t0)
            context.insert(calculus)
            context.insert(AttemptRecord(StudyAttempt(itemId: "i1", skillId: calculus.id, submissionId: "s1", at: t0,
                                                      correct: true, isFirst: true, serverEligible: true,
                                                      origin: "practice")))
            try context.save()
        }
        let bank = try SwiftDataStudyBankStore(url: url).load()
        #expect(bank.skills.map(\.subject) == ["Math"])
        #expect(bank.skills.first?.payload.subject == "AP Calculus")
        #expect(bank.attempts.map(\.submissionId) == ["s1"])
    }

    @Test("The merge doesn't depend on the order the rows come in")
    func eitherOrder() {
        let a = StudySkill(subject: "Digital literacy", topic: "", skill: "Verify an answer", objective: "",
                           createdAt: t0, encounterCount: 1, prioritized: true)
        let b = StudySkill(subject: "AI literacy", topic: "", skill: "verify an answer", objective: "Check it.",
                           createdAt: t0.addingTimeInterval(5), encounterCount: 2, origin: .topic)
        let attempts = [a, b].enumerated().map { index, skill in
            StudyAttempt(itemId: "i\(index)", skillId: skill.id, submissionId: "s\(index)", at: t0, correct: true,
                         isFirst: true, serverEligible: true, origin: "practice")
        }
        let one = StudyBankData(skills: [a, b], attempts: attempts).canonicalized()
        let other = StudyBankData(skills: [b, a], attempts: attempts).canonicalized()
        #expect(one == other)
        #expect(one.skills.count == 1 && one.attempts.count == 2)
        let kept = one.skills[0]
        #expect(kept.id == a.id && kept.encounterCount == 3 && kept.prioritized && kept.objective == "Check it.")
        #expect(kept.origin == .topic, "a topic the student chose doesn't go with a deleted chat")
    }
}
