import Testing
import Foundation
@testable import StudyFeature
import NetworkingKit
import PersistenceKit

private func skill(_ name: String, subject: String = "Chemistry", topic: String = "Topic") -> CoachSkill {
    CoachSkill(subject: subject, topic: topic, skill: name, objective: "")
}

private func record(_ bank: inout StudyBankData, _ skill: UUID, correct: Bool, ago: TimeInterval,
                    eligible: Bool = true) {
    let id = UUID().uuidString
    bank.recordAttempt(StudyAttempt(itemId: id, skillId: skill, submissionId: id,
                                    at: baseDate.addingTimeInterval(-ago), correct: correct, isFirst: true,
                                    serverEligible: eligible, origin: "practice"))
}

/// Spec §7 "Selecting questions" (DESIGN §7 selection policy): deterministic,
/// defaults configurable, every rule pinned here.
@Suite("SelectionPolicy")
struct SelectionPolicyTests {
    let policy = SelectionPolicy()

    @Test("Five questions aim for 3 recent misses, 1 untested, 1 due for review")
    func fiveSlotMix() {
        var bank = StudyBankData()
        var missed: [UUID] = []
        for i in 0..<4 {
            let id = bank.saveSkill(skill("Missed \(i)"), now: baseDate, origin: .topic)!
            record(&bank, id, correct: false, ago: days(Double(i + 1)))
            missed.append(id)
        }
        let untested = bank.saveSkill(skill("New"), now: baseDate, origin: .topic)!
        let due = bank.saveSkill(skill("Old"), now: baseDate, origin: .topic)!
        record(&bank, due, correct: true, ago: days(10))
        let plan = policy.plan(data: bank, scope: StudyScope(), count: 5, now: baseDate)
        #expect(plan.slots.map(\.bucket) == [.recentMiss, .recentMiss, .recentMiss, .untested, .dueReview])
        #expect(Array(plan.slots.prefix(3).map(\.skillId)) == Array(missed.prefix(3)), "most recent miss first")
        #expect(plan.slots[3].skillId == untested)
        #expect(plan.slots[4].skillId == due)
        #expect(!plan.isShort)
        #expect(policy.targets(count: 10) == [.recentMiss: 6, .untested: 2, .dueReview: 2, .fill: 0])
    }

    @Test("Unused slots move to the next buckets; a weakness is never invented to fill them")
    func redistributeWithoutInventingMisses() {
        var bank = StudyBankData()
        let a = bank.saveSkill(skill("A"), now: baseDate, origin: .topic)!
        let b = bank.saveSkill(skill("B"), now: baseDate.addingTimeInterval(10), origin: .topic)!
        let c = bank.saveSkill(skill("C"), now: baseDate, origin: .topic)!
        record(&bank, c, correct: true, ago: days(5))
        let plan = policy.plan(data: bank, scope: StudyScope(), count: 5, now: baseDate)
        #expect(!plan.slots.contains { $0.bucket == .recentMiss })
        // Distinct skills first (untested newest first, then due), then
        // rotation through them.
        #expect(plan.slots.map(\.skillId) == [b, a, c, b, a])
    }

    @Test("A miss made with help (not independent) never puts a skill in the miss bucket")
    func assistedMissIgnored() {
        var bank = StudyBankData()
        let a = bank.saveSkill(skill("A"), now: baseDate, origin: .topic)!
        record(&bank, a, correct: false, ago: days(1), eligible: false)
        let plan = policy.plan(data: bank, scope: StudyScope(), count: 1, now: baseDate)
        #expect(plan.slots.first?.bucket == .untested)
    }

    @Test("Old misses are due for review, not recent misses")
    func oldMissIsReview() {
        var bank = StudyBankData()
        let a = bank.saveSkill(skill("A"), now: baseDate, origin: .topic)!
        record(&bank, a, correct: false, ago: days(30))
        #expect(policy.plan(data: bank, scope: StudyScope(), count: 1, now: baseDate).slots.first?.bucket == .dueReview)
    }

    @Test("One skill only: every question on it (the server varies the representation)")
    func oneSkill() {
        var bank = StudyBankData()
        let a = bank.saveSkill(skill("A"), now: baseDate, origin: .topic)!
        let plan = policy.plan(data: bank, scope: StudyScope(), count: 5, now: baseDate)
        #expect(plan.slots.count == 5)
        #expect(Set(plan.slots.map(\.skillId)) == [a])
        #expect(plan.skillIds == [a])
    }

    @Test("Scope: subject and topic filter (case-insensitive); a skill list wins")
    func scope() {
        var bank = StudyBankData()
        let chem = bank.saveSkill(skill("A", subject: "Chemistry", topic: "Gases"), now: baseDate, origin: .topic)!
        let chem2 = bank.saveSkill(skill("B", subject: "Chemistry", topic: "Stoichiometry"), now: baseDate, origin: .topic)!
        let bio = bank.saveSkill(skill("C", subject: "Biology"), now: baseDate, origin: .topic)!
        let bySubject = policy.plan(data: bank, scope: StudyScope(subject: "chemistry"), count: 2, now: baseDate)
        #expect(Set(bySubject.slots.map(\.skillId)) == [chem, chem2])
        let byTopic = policy.plan(data: bank, scope: StudyScope(subject: "Chemistry", topic: "gases"), count: 2,
                                  now: baseDate)
        #expect(Set(byTopic.slots.map(\.skillId)) == [chem])
        let listed = policy.plan(data: bank, scope: StudyScope(subject: "Chemistry", skillIds: [bio]), count: 1,
                                 now: baseDate)
        #expect(listed.slots.map(\.skillId) == [bio])
    }

    @Test("Nothing in scope: an empty plan, flagged short")
    func empty() {
        let plan = policy.plan(data: StudyBankData(), scope: StudyScope(), count: 5, now: baseDate)
        #expect(plan.slots.isEmpty)
        #expect(plan.isShort)
    }

    @Test("Prioritized skills lead their bucket")
    func prioritizedFirst() {
        var bank = StudyBankData()
        bank.saveSkill(skill("A"), now: baseDate.addingTimeInterval(100), origin: .topic)
        let b = bank.saveSkill(skill("B"), now: baseDate, origin: .topic, prioritized: true)!
        #expect(policy.plan(data: bank, scope: StudyScope(), count: 1, now: baseDate).slots.first?.skillId == b)
    }

    @Test("Deterministic: the same bank, clock and seed give the same plan; ties break by seed")
    func deterministic() {
        var bank = StudyBankData()
        for i in 0..<6 { bank.saveSkill(skill("S\(i)"), now: baseDate, origin: .topic) }
        let first = policy.plan(data: bank, scope: StudyScope(), count: 5, now: baseDate, seed: 7)
        let second = policy.plan(data: bank, scope: StudyScope(), count: 5, now: baseDate, seed: 7)
        #expect(first == second)
        let seeds = (0..<8).map { policy.plan(data: bank, scope: StudyScope(), count: 1, now: baseDate,
                                              seed: UInt64($0)).slots[0].skillId }
        #expect(Set(seeds).count > 1, "the seed varies which equal skill comes first")
    }

    @Test("Defaults are configurable")
    func configurable() {
        var defaults = SelectionPolicy.Defaults()
        defaults.recentMissWindow = days(1)
        var bank = StudyBankData()
        let a = bank.saveSkill(skill("A"), now: baseDate, origin: .topic)!
        record(&bank, a, correct: false, ago: days(2))
        #expect(SelectionPolicy(defaults: defaults).plan(data: bank, scope: StudyScope(), count: 1, now: baseDate)
                    .slots.first?.bucket == .fill)
    }
}
