import Testing
import Foundation
@testable import PersistenceKit
import NetworkingKit

// R2 fixes, section 3 item 5: a graded answer is one write, keyed by its
// submission id, all or nothing. Synthetic data only.

private let topic = CoachSkill(subject: "Biology", topic: "Cells", skill: "Cell organelles", objective: "Match them.")
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func answer(_ new: PendingStudySkill, submission: String = "s1", item: String = "i1") -> StudyGradedAnswer {
    let items = ["i1", "i2"].enumerated().map { index, id in
        // Apart in time: the file gives rows back oldest first.
        StudyItem(id: id, skillId: new.id, question: "Q \(id)", responseType: "numeric", choices: [], unit: nil,
                  itemToken: "t-\(id)", origin: "practice", createdAt: t0.addingTimeInterval(Double(index)))
    }
    let attempt = StudyAttempt(itemId: item, skillId: new.id, submissionId: submission, at: t0, correct: true,
                               isFirst: true, serverEligible: true, origin: "practice")
    let session = StudySession(kind: .topicPractice, title: "Topic practice", scope: StudyScope(skillIds: [new.id]),
                               feedback: true, requestedCount: 2, itemOrder: ["i1", "i2"],
                               outcomes: [item: StudyOutcome(correct: true, counted: true)], createdAt: t0)
    return StudyGradedAnswer(attempt: attempt, items: items, skill: new, session: session)
}

@Suite("Study bank: one graded answer, one write")
@MainActor
struct StudyBankCommitTests {

    @Test("The skill, the questions, the attempt and the session go in together; the same submission again changes nothing")
    func commitOnce() {
        var bank = StudyBankData()
        let new = PendingStudySkill(skill: topic, origin: .topic)
        #expect(bank.commit(answer(new), now: t0) == .recorded(skillId: new.id))
        #expect(bank.skills.map(\.id) == [new.id])
        #expect(bank.items.count == 2 && bank.attempts.count == 1)
        #expect(bank.sessions.first?.itemOrder == ["i1", "i2"])
        let once = bank
        var replay = answer(new)
        replay.session?.position = 2
        replay.excluded = true
        #expect(bank.commit(replay, now: t0.addingTimeInterval(60)) == .duplicate(skillId: new.id))
        #expect(bank == once)
    }

    @Test("The same skill saved meanwhile keeps its id, and everything lands on it")
    func savedMeanwhile() {
        var bank = StudyBankData()
        let there = bank.saveSkill(topic, now: t0, origin: .chat)!
        let new = PendingStudySkill(skill: topic, origin: .topic)
        #expect(bank.commit(answer(new), now: t0) == .recorded(skillId: there))
        #expect(bank.skills.map(\.id) == [there])
        #expect(bank.items.allSatisfy { $0.skillId == there } && bank.attempts.allSatisfy { $0.skillId == there })
        #expect(bank.sessions.first?.scope.skillIds == [there])
    }

    @Test("A skill the student removed takes no new answer")
    func removedSkill() {
        var bank = StudyBankData()
        var late = answer(PendingStudySkill(skill: topic, origin: .topic))
        late.skill = nil
        #expect(bank.commit(late, now: t0) == .dropped)
        #expect(bank.isEmpty)
    }

    @Test("A write the disk refuses leaves the file as it was, and the next one works")
    func refusedWrite() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudyCommit-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var before = StudyBankData()
        let known = before.saveSkill(CoachSkill(subject: "Chemistry", topic: "Gases", skill: "Ideal gas law",
                                                objective: ""), now: t0, origin: .topic)!
        let store = try SwiftDataStudyBankStore(url: url)
        try store.save(before)

        var after = before
        after.commit(answer(PendingStudySkill(skill: topic, origin: .topic)), now: t0.addingTimeInterval(1))
        after.setPrioritized(true, skillId: known)
        after.sources = []
        struct DiskFull: Error {}
        store.beforeCommit = { throw DiskFull() }
        #expect(throws: StudyBankError.self) { try store.save(after) }
        #expect(throws: StudyBankError.self) { try store.deleteAll() }
        #expect(store.load() == before, "nothing half-written stays behind to be saved later")
        #expect(try SwiftDataStudyBankStore(url: url).load() == before)

        store.beforeCommit = nil
        #expect(store.load() == before)
        try store.save(after)
        #expect(try SwiftDataStudyBankStore(url: url).load() == after)
    }

    @Test("Practice waiting for an answer sits beside the bank: never in it, back after a relaunch, gone with an erase")
    func pendingFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudyPending-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let new = PendingStudySkill(skill: topic, origin: .topic)
        let waiting = answer(new)
        let set = PendingPracticeSet(session: try #require(waiting.session), items: waiting.items, newSkill: new)
        let store = try SwiftDataStudyBankStore(url: url)
        try store.savePending([set])
        #expect(store.load().isEmpty)
        let reopened = try SwiftDataStudyBankStore(url: url)
        #expect(reopened.loadPending() == [set])
        try reopened.deleteAll()
        #expect(reopened.loadPending().isEmpty)
        let file = url.deletingLastPathComponent().appendingPathComponent("StudyPendingPractice.json")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // The launch where the bank didn't open erases that file too.
        try store.savePending([set])
        try DiskFallbackStudyBankStore(url: url).deleteAll()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Labels the student changed stay: another reply to that card, or practice from it, lands on the same skill")
    func relabelled() {
        var bank = StudyBankData()
        let message = UUID()
        let id = bank.recordEncounter(topic, conversationId: nil, messageId: message, now: t0)!
        bank.setPrioritized(true, skillId: id)
        bank.editSkill(id: id, subject: "Physics", topic: "My unit 3", skill: "My name")
        let chat = UUID()
        #expect(bank.recordEncounter(topic, conversationId: chat, messageId: message, now: t0.addingTimeInterval(9)) == id)
        #expect(bank.skills.map(\.id) == [id] && bank.skills[0].skill == "My name" && bank.skills[0].prioritized)
        #expect(bank.skills[0].encounterCount == 1 && bank.skills[0].lastUsedAt == t0.addingTimeInterval(9))
        #expect(bank.sources.map(\.conversationId) == [chat])

        var practiced = answer(PendingStudySkill(skill: topic, origin: .chat))
        practiced.source = .init(messageId: message, conversationId: chat)
        #expect(bank.commit(practiced, now: t0) == .recorded(skillId: id))
        #expect(bank.skills.map(\.skill) == ["My name"] && bank.attempts.map(\.skillId) == [id])
        // Removed by the student, then answered again: saved anew, one link.
        bank.removeSkill(id: id)
        bank.recordEncounter(topic, conversationId: chat, messageId: message, now: t0)
        #expect(bank.skills.map(\.skill) == ["Cell organelles"] && bank.sources.count == 1)
    }

    @Test("A skill saved under an id minted before keeps that one row, whatever its labels are now")
    func relabelledById() {
        var bank = StudyBankData()
        let new = PendingStudySkill(skill: topic, origin: .topic)
        bank.commit(answer(new), now: t0)
        bank.editSkill(id: new.id, subject: "Physics", topic: "", skill: "My name")
        #expect(bank.commit(answer(new, submission: "s2", item: "i2"), now: t0) == .recorded(skillId: new.id))
        #expect(bank.skills.map(\.skill) == ["My name"] && bank.attempts.count == 2)
    }
}
