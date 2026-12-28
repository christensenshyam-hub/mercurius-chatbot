import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

private func item(_ id: String, _ skill: UUID, reported: Bool = false, invalidated: Bool = false) -> StudyItem {
    StudyItem(id: id, skillId: skill, question: "Q", responseType: "numeric", choices: [], unit: nil,
              itemToken: "tok", origin: "practice", invalidated: invalidated, reported: reported, createdAt: baseDate)
}

private func graded(_ id: String, _ skill: UUID, submission: String, correct: Bool, at: TimeInterval = 0,
                    eligible: Bool = true, hints: Bool = false, revealed: Bool = false,
                    origin: String = "practice") -> StudyAttempt {
    StudyAttempt(itemId: id, skillId: skill, submissionId: submission, at: baseDate.addingTimeInterval(at),
                 correct: correct, isFirst: true, hintsSeen: hints, revealed: revealed, serverEligible: eligible,
                 origin: origin)
}

/// Spec §8 scoring convention, from attempts (DESIGN §7 "Eligibility &
/// scoring"). The cases the spec names: zero observations, missed-then-guided,
/// revealed-first, interrupted and duplicated submissions.
@Suite("Eligibility and progress (spec §8)")
struct EligibilityTests {

    @Test("Zero observations: no independent attempts yet, no reason, no evidence label")
    func zeroObservations() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        let progress = ProgressSummary(data: bank)
        #expect(progress.totalIndependent == 0)
        let row = progress.groups.first?.skills.first
        #expect(row?.skill.id == skill)
        #expect(row?.hasNoAttempts == true)
        #expect(row?.isLimitedEvidence == false)
        #expect(row?.reviewReason == nil)
        #expect(row?.countsLabel() == StudyCopy.noAttempts)
        #expect(progress.worthRevisiting.isEmpty, "never a manufactured weakness")
    }

    @Test("Missed then guided: the first miss stays a miss; the guided retry is assisted, not counted")
    func missedThenGuided() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.upsertItems([item("i1", skill)])
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: false))
        // The retry after coaching: the server says assisted (not first).
        bank.recordAttempt(graded("i1", skill, submission: "s2", correct: true, at: 60, eligible: false))
        let independent = Eligibility.independentAttempts(in: bank)
        #expect(independent.map(\.submissionId) == ["s1"])
        let row = SkillProgress(skill: bank.skills[0], independent: independent)
        #expect(row.attempted == 1 && row.correct == 0)
        #expect(row.reviewReason == "You missed 1 of your last 1 question.")
    }

    @Test("Even if the server called a retry eligible, the device counts only the first graded submission")
    func firstOnlyOnDevice() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: false))
        bank.recordAttempt(graded("i1", skill, submission: "s2", correct: true, at: 60, eligible: true))
        #expect(Eligibility.independentAttempts(in: bank).map(\.submissionId) == ["s1"])
    }

    @Test("Revealed first, or a hint first: assisted and out of the denominator")
    func revealedFirst() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: true, eligible: false, revealed: true))
        bank.recordAttempt(graded("i2", skill, submission: "s2", correct: true, eligible: true, hints: true))
        bank.recordAttempt(graded("i3", skill, submission: "s3", correct: true, eligible: false))
        #expect(Eligibility.independentAttempts(in: bank).isEmpty)
        #expect(ProgressSummary(data: bank).groups[0].skills[0].hasNoAttempts)
    }

    @Test("An origin other than practice or test never counts, whatever else it says")
    func originEnforced() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: true, origin: "coach"))
        #expect(Eligibility.independentAttempts(in: bank).isEmpty)
    }

    @Test("Interrupted and duplicated submissions count once (same submission id replayed after a relaunch)")
    func duplicates() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: true))
        // Relaunch: the same submission comes back (the server returned the
        // first result again), and a second tap sent it again.
        var relaunched = bank
        relaunched.recordAttempt(graded("i1", skill, submission: "s1", correct: true, at: 300))
        relaunched.recordAttempt(graded("i1", skill, submission: "s1", correct: true, at: 301))
        #expect(relaunched.attempts.count == 1)
        #expect(Eligibility.independentAttempts(in: relaunched).count == 1)
    }

    @Test("Two guided replies and one independent correct answer = 1 of 1")
    func guidedPlusIndependent() {
        // "Merc asks" replies never create attempts: the only record is the
        // fresh practice item.
        var bank = StudyBankData()
        let skill = bank.recordEncounter(chemSkill, conversationId: UUID(), messageId: UUID(), now: baseDate)!
        bank.recordAttempt(graded("fresh", skill, submission: "s1", correct: true))
        let row = ProgressSummary(data: bank).groups[0].skills[0]
        #expect(row.attempted == 1 && row.correct == 1)
        #expect(row.isLimitedEvidence)
        #expect(row.reviewReason == nil, "one correct answer is not mastery, and not a weakness")
    }

    @Test("A report or an invalidation recomputes at once; deleting the skill removes its results")
    func recompute() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        bank.upsertItems([item("i1", skill), item("i2", skill)])
        bank.recordAttempt(graded("i1", skill, submission: "s1", correct: false))
        bank.recordAttempt(graded("i2", skill, submission: "s2", correct: false, at: 10))
        #expect(ProgressSummary(data: bank).worthRevisiting.first?.missed == 2)
        bank.markReported(itemId: "i1")
        #expect(ProgressSummary(data: bank).worthRevisiting.first?.missed == 1)
        bank.markInvalidated(itemId: "i2")
        #expect(ProgressSummary(data: bank).totalIndependent == 0)
        bank.removeSkill(id: skill)
        #expect(ProgressSummary(data: bank).groups.isEmpty)
    }

    @Test("The last five eligible attempts, newest first; limited evidence at one or two")
    func lastFive() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        for i in 0..<7 {
            bank.recordAttempt(graded("i\(i)", skill, submission: "s\(i)", correct: i % 2 == 0, at: Double(i) * 60))
        }
        let row = ProgressSummary(data: bank).groups[0].skills[0]
        #expect(row.recent.map(\.itemId) == ["i6", "i5", "i4", "i3", "i2"])
        #expect(row.correct == 3 && row.attempted == 5)
        #expect(!row.isLimitedEvidence)
        #expect(row.reviewReason == "You missed 2 of your last 5 questions.")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(row.countsLabel(calendar: calendar, locale: Locale(identifier: "en_US"))
                == "3 of your last 5 right · since Jan 15")
    }

    @Test("Saving for review gives a reason without touching the score")
    func prioritized() {
        var bank = StudyBankData()
        let skill = bank.saveSkill(chemSkill, now: baseDate, origin: .chat, prioritized: true)!
        let summary = ProgressSummary(data: bank)
        #expect(summary.worthRevisiting.map(\.skill.id) == [skill])
        #expect(summary.worthRevisiting[0].reviewReason == StudyCopy.savedForReviewReason)
        #expect(summary.totalIndependent == 0)
    }

    @Test("Weekly recap uses real counts and plurals; nothing practiced, no line")
    func weeklyRecap() {
        var bank = StudyBankData()
        #expect(WeeklyRecap.line(data: bank, now: baseDate, reviewSize: 5) == nil)
        let a = bank.saveSkill(chemSkill, now: baseDate, origin: .topic)!
        let b = bank.saveSkill(CoachSkill(subject: "Chemistry", topic: "Gases", skill: "Ideal gas law", objective: ""),
                               now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i1", a, submission: "s1", correct: true, at: -days(1)))
        #expect(WeeklyRecap.line(data: bank, now: baseDate, reviewSize: 5)
                == "You practiced 1 chemistry topic this week. Try a 5-question review.")
        bank.recordAttempt(graded("i2", b, submission: "s2", correct: false, at: -days(2)))
        bank.recordAttempt(graded("i3", b, submission: "s3", correct: false, at: -days(20)))
        #expect(WeeklyRecap.line(data: bank, now: baseDate, reviewSize: 5)
                == "You practiced 2 chemistry topics this week. Try a 5-question review.")
        let c = bank.saveSkill(calcSkill, now: baseDate, origin: .topic)!
        bank.recordAttempt(graded("i4", c, submission: "s4", correct: true, at: -days(3)))
        #expect(WeeklyRecap.line(data: bank, now: baseDate, reviewSize: 5)
                == "You practiced 3 topics this week. Try a 5-question review.")
    }
}
