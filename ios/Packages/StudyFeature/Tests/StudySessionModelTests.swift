import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

@MainActor
private func entries(_ bank: StudyBankModel, _ skills: [CoachSkill]) -> [StudyPlanEntry] {
    skills.map { skill in
        let id = bank.ensureSkill(skill, on: .saved, origin: .topic)!
        return StudyPlanEntry(skillId: id, skill: skill)
    }
}

@MainActor
private func session(_ bank: StudyBankModel, _ service: FakePracticeService, _ plan: [StudyPlanEntry],
                     feedback: Bool, shelf: StudyBankModel.Shelf = .saved) -> StudySessionModel {
    var counter = 0
    let model = StudySessionModel(kind: feedback ? .quickReview : .test, title: "Review", scope: StudyScope(),
                                  feedback: feedback, entries: plan, shelf: shelf, bank: bank, service: service,
                                  reporting: nil, sessionIdProvider: { "session-study" })
    model.makeId = {
        counter += 1
        return "sub-\(counter)"
    }
    return model
}

/// Spec §7 sessions: practice with feedback vs a test that withholds it,
/// recorded once, idempotent results, resume after a relaunch.
@Suite("StudySessionModel")
@MainActor
struct StudySessionModelTests {

    @Test("Items load per skill in plan order; each skill is asked once for all its slots")
    func loadsInPlanOrder() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let plan = entries(bank, [chemSkill, calcSkill, chemSkill])
        let model = session(bank, service, plan, feedback: true)
        await model.start()
        #expect(model.phase == .ready)
        #expect(model.states.map { $0.item.question } == ["Limiting reactants question 1", "Chain rule question 3",
                                                           "Limiting reactants question 2"])
        #expect(service.itemRequests.map(\.count) == [2, 1])
        #expect(service.itemRequests.allSatisfy { $0.mode == .practice })
        #expect(bank.data.items.isEmpty && bank.data.sessions.isEmpty, "questions arriving save nothing")
        #expect(bank.unfinishedSessions.first?.0.itemOrder.count == 3, "but the set can be picked up again")
    }

    @Test("Practice: a miss is recorded once, then gets ONE targeted question; a correct answer adds nothing")
    func practiceFlow() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, chemSkill]), feedback: true)
        await model.start()
        model.select(choiceId: "b")
        await model.submit()
        await model.submit()   // a second tap: nothing more
        #expect(service.gradeCallCount == 1)
        #expect(model.current?.isMiss == true)
        #expect(service.feedbackCalls == 1, "the targeted question comes on its own after a miss")
        #expect(bank.data.attempts.count == 1)
        #expect(model.canAdvance)
        model.advance()
        model.select(choiceId: "a")
        await model.submit()
        #expect(service.feedbackCalls == 1, "no new question after a correct answer")
        #expect(model.isLastQuestion)
        model.advance()
        #expect(model.phase == .results)
        let results = model.results
        #expect(results.correct == 1 && results.graded == 2)
        #expect(results.keyMistake == "Question 1 (Limiting reactants) is worth another look.")
        #expect(results.missedSkills.map(\.skill) == [chemSkill])
        // Reading the results again changes nothing (spec §8).
        _ = model.results
        _ = model.results
        #expect(bank.data.attempts.count == 2)
        #expect(ProgressSummary(data: bank.data).totalIndependent == 2)
        #expect(model.retryPlan.count == 1)
    }

    @Test("Test mode: nothing is graded or hinted before Submit; one request checks every answer")
    func testModeWithholds() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill, bioSkill]), feedback: false)
        await model.start()
        #expect(service.itemRequests.allSatisfy { $0.mode == .test })
        model.select(choiceId: "a")
        await model.submit()   // not in a test
        #expect(service.gradeCallCount == 0)
        model.advance()
        model.select(choiceId: "b")
        model.goBack()
        #expect(model.current?.selectedChoiceId == "a", "answers are held while moving around")
        model.goTo(2)
        // Question 3 left unanswered.
        #expect(service.feedbackCalls == 0)
        await model.submitTest()
        #expect(service.gradeCallCount == 1)
        #expect(service.gradeCalls.first?.count == 2)
        #expect(model.phase == .results)
        let results = model.results
        #expect(results.correct == 1 && results.graded == 2 && results.ungraded == 1)
        #expect(bank.data.attempts.count == 2)
        #expect(service.feedbackCalls == 0, "no queue of dialogues on the results screen")
        // Opening the missed item presents its reasoning check, once.
        await model.openReview(1)
        #expect(service.feedbackCalls == 1)
        model.backToResults()
        await model.openReview(1)
        #expect(service.feedbackCalls == 1)
    }

    @Test("Interrupted test: the submission ids are saved before grading, reused after a relaunch, counted once")
    func interruptedTestResumes() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let plan = entries(bank, [chemSkill, calcSkill])
        let model = session(bank, service, plan, feedback: false)
        await model.start()
        model.select(choiceId: "a")
        model.advance()
        model.select(choiceId: "b")
        service.failGrades = true
        await model.submitTest()
        #expect(model.phase == .ready, "a failed submit keeps the test as it was")
        #expect(model.notice != nil)
        #expect(bank.data.sessions.isEmpty, "nothing graded yet, so nothing in the bank")
        let saved = bank.unfinishedSessions.first!.0
        #expect(saved.submissionIds.count == 2)
        #expect(saved.responses.count == 2)

        // Relaunch: a new model from the bank.
        service.failGrades = false
        let resumed = StudySessionModel(resume: saved, shelf: .saved, bank: bank, service: service, reporting: nil,
                                        sessionIdProvider: { "session-study" })
        resumed.makeId = { "never-used" }
        await resumed.start()
        #expect(resumed.phase == .ready)
        #expect(resumed.states.map(\.selectedChoiceId) == ["a", "b"])
        await resumed.submitTest()
        let sent = service.gradeCalls.last?.map(\.submissionId) ?? []
        #expect(Set(sent) == Set(saved.submissionIds.values), "the same submissions, so the server dedupes them")
        #expect(bank.data.attempts.count == 2)
        #expect(resumed.results.correct == 1)

        // Reopening the results after another relaunch re-reads, never re-counts.
        let again = StudySessionModel(resume: bank.data.sessions.first!, shelf: .saved, bank: bank, service: service,
                                      reporting: nil, sessionIdProvider: { "session-study" })
        await again.start()
        #expect(again.phase == .results)
        #expect(again.results.correct == 1 && again.results.graded == 2)
        await again.openReview(1)
        #expect(bank.data.attempts.count == 2, "a regrade of the same submission is a no-op")
    }

    @Test("A test sent on Monday counts on Monday, however late its grade comes", arguments: [false, true])
    func lateGradeKeepsItsDay(relaunched: Bool) async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let monday = baseDate, wednesday = baseDate.addingTimeInterval(days(2))
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill, bioSkill]), feedback: false)
        model.now = { monday }
        bank.now = { wednesday }
        await model.start()
        for choice in ["a", "b", "a"] {
            model.select(choiceId: choice)
            model.advance()
        }
        service.failGrades = true
        await model.submitTest()
        service.failGrades = false
        var retried = model
        if relaunched {
            retried = StudySessionModel(resume: bank.unfinishedSessions.first!.0, shelf: .saved, bank: bank,
                                        service: service, reporting: nil, sessionIdProvider: { "session-study" })
            await retried.start()
        }
        retried.now = { wednesday }
        // One answer is changed first: that one is Wednesday's.
        retried.goTo(1)
        retried.select(choiceId: "c")
        await retried.submitTest()
        #expect(retried.phase == .results)
        let given = bank.data.attempts.map { Int($0.at.timeIntervalSince(baseDate) / days(1)) }
        #expect(given == [0, 2, 0])
        let sent = service.gradeCalls.map { $0.map(\.submissionId) }
        #expect(zip(sent[0], sent[1]).map(==) == [true, false, true], "a changed answer is a submission of its own")
    }

    @Test("A session saved before its times were kept still opens")
    func oldSessionDecodes() throws {
        let old = StudySession(kind: .test, title: "T", scope: StudyScope(skillIds: []), feedback: false, requestedCount: 1,
                               submissionIds: ["i": "s"], createdAt: baseDate)
        let json = try JSONEncoder().encode(old)
        #expect(!String(decoding: json, as: UTF8.self).contains("submittedAt"))
        #expect(try JSONDecoder().decode(StudySession.self, from: json) == old)
    }

    @Test("Practice resumes at the first unanswered question after a relaunch")
    func practiceResumes() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill, bioSkill]), feedback: true)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        let resumed = StudySessionModel(resume: bank.data.sessions.first!, shelf: .saved, bank: bank,
                                        service: service, reporting: nil, sessionIdProvider: { "s" })
        await resumed.start()
        #expect(resumed.index == 1)
        #expect(resumed.states.count == 3)
        #expect(bank.unfinishedSessions.count == 1)
    }

    @Test("Too few valid items: a shorter session, said honestly; none at all: a retryable failure")
    func shortSession() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        service.failingSubjects = ["Biology"]
        let model = session(bank, service, entries(bank, [chemSkill, bioSkill, calcSkill]), feedback: true)
        await model.start()
        #expect(model.states.count == 2)
        #expect(model.shortfall == 1)

        let empty = FakePracticeService()
        empty.failingSubjects = ["Chemistry"]
        let none = session(bank, empty, entries(bank, [chemSkill]), feedback: true)
        await none.start()
        if case .failed(_, let retryable) = none.phase {
            #expect(retryable)
        } else {
            Issue.record("expected a failure, got \(none.phase)")
        }
    }

    @Test("Reporting an item keeps it out of the score and the bank's results")
    func reportExcludes() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill]), feedback: true)
        await model.start()
        model.select(choiceId: "b")
        await model.submit()
        await model.report(reason: .wrong)
        #expect(model.results.graded == 0)
        #expect(ProgressSummary(data: bank.data).totalIndependent == 0)
    }

    @Test("A transient session (saving declined) never writes the saved bank")
    func transientSession() async {
        let (bank, _) = makeBank(choice: .off)
        let service = FakePracticeService()
        let id = bank.ensureSkill(calcSkill, on: .transient, origin: .topic)!
        let model = session(bank, service, [StudyPlanEntry(skillId: id, skill: calcSkill)], feedback: true,
                            shelf: .transient)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.isEmpty)
        #expect(bank.transient.attempts.count == 1)
        #expect(model.leavingLosesWork == false, "graded and recorded; nothing left to lose")
    }

    @Test("Delete my data mid-session: later grades record nothing")
    func eraseMidSession() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, chemSkill]), feedback: true)
        await model.start()
        bank.beginErase()
        bank.eraseAll()
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.isEmpty)
    }

    // MARK: - Pass 3 plan form (one call per five questions)

    @Test("Plan form: a five-question review over three skills is ONE call, items filed by plan entry")
    func planOneCall() async {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let plan = entries(bank, [chemSkill, calcSkill, chemSkill, bioSkill, chemSkill])
        let model = session(bank, service, plan, feedback: true)
        await model.start()
        #expect(service.planRequests.count == 1)
        #expect(service.itemCallCount == 0)
        let request = service.planRequests[0]
        #expect(request.plan.map(\.count) == [3, 1, 1])
        #expect(request.plan.map(\.skill.skill) == ["Limiting reactants", "Chain rule", "Punnett squares"])
        #expect(request.mode == .practice)
        #expect(model.states.map { $0.item.question.components(separatedBy: " question").first! }
                == ["Limiting reactants", "Chain rule", "Limiting reactants", "Punnett squares", "Limiting reactants"])
    }

    @Test("Plan form: ten questions are two calls; the second avoids the first's stems")
    func planTenQuestions() async {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let plan = entries(bank, Array(repeating: chemSkill, count: 10))
        let model = session(bank, service, plan, feedback: false)
        await model.start()
        #expect(service.planRequests.count == 2)
        #expect(service.planRequests.allSatisfy { $0.mode == .test && $0.plan.count == 1 && $0.plan[0].count == 5 })
        #expect(service.planRequests[1].plan[0].avoid?.count == 5)
        #expect(model.states.count == 10)
        #expect(model.shortfall == 0)
    }

    @Test("Plan form: a skill that comes back empty is a shorter session, not an invented question")
    func planShort() async {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        service.failingSubjects = ["Biology"]
        let model = session(bank, service, entries(bank, [chemSkill, bioSkill, calcSkill]), feedback: true)
        await model.start()
        #expect(model.states.count == 2)
        #expect(model.shortfall == 1)
    }

    @Test("A server without the plan form (400): one request per skill instead")
    func planFallback() async {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        service.planUnsupported = true
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill]), feedback: true)
        await model.start()
        #expect(service.planRequests.count == 1)
        #expect(service.itemCallCount == 2)
        #expect(model.states.count == 2)
    }

    // MARK: - Finisher review fixes

    @Test("Resumed after every question was checked: the results, never a graded question answered again")
    func resumeAfterEverythingGraded() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill]), feedback: true)
        await model.start()
        model.select(choiceId: "b")
        await model.submit()
        #expect(model.results.correct == 0 && model.results.graded == 1)
        // Closed before opening the results (a saved session is simply kept).
        let saved = bank.data.sessions.first!
        #expect(saved.position == 0)
        #expect(StudyView.resumeIndex(saved) == 1, "Study's row says See results, not Question 1 of 1")
        let resumed = StudySessionModel(resume: saved, shelf: .saved, bank: bank, service: service, reporting: nil,
                                        sessionIdProvider: { "s" })
        resumed.makeId = { "second-answer" }
        await resumed.start()
        #expect(resumed.phase == .results, "every question is checked: straight to the results")
        // Even a forced second answer on the restored item changes nothing.
        await resumed.openReview(0)
        resumed.backToResults()
        let results = resumed.results
        #expect(results.correct == 0 && results.graded == 1, "the first independent miss stays a miss")
        #expect(results.missedSkills.map(\.skill) == [chemSkill])
        #expect(results.keyMistake != nil)
        #expect(bank.data.sessions.first?.outcomes.values.first?.correct == false)
        #expect(bank.unfinishedSessions.isEmpty, "finished once its results were shown")
    }

    @Test("A recorded outcome is never overwritten by a later answer on the same item")
    func outcomeRecordedOnce() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill]), feedback: true)
        await model.start()
        model.select(choiceId: "b")
        await model.submit()
        model.advance()
        // Relaunch mid-session: question 1 is settled, question 2 opens.
        let resumed = StudySessionModel(resume: bank.data.sessions.first!, shelf: .saved, bank: bank,
                                        service: service, reporting: nil, sessionIdProvider: { "s" })
        await resumed.start()
        #expect(resumed.index == 1)
        resumed.select(choiceId: "a")
        await resumed.submit()
        resumed.advance()
        #expect(resumed.phase == .results)
        #expect(resumed.results.correct == 1 && resumed.results.graded == 2)
        let first = bank.data.sessions.first!.outcomes[resumed.states[0].item.itemId]
        #expect(first?.correct == false)
        #expect(ProgressSummary(data: bank.data).totalIndependent == 2)
    }

    @Test("Discard while a grade is in flight: the session never comes back")
    func discardedSessionStaysGone() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill]), feedback: true)
        await model.start()
        #expect(bank.unfinishedSessions.count == 1)
        bank.removeSession(id: model.session.id)
        #expect(bank.unfinishedSessions.isEmpty)
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.unfinishedSessions.isEmpty && bank.data.sessions.isEmpty,
                "a late write from the old model is dropped")
        #expect(bank.data.attempts.count == 1, "the graded result itself still counts")
    }

    @Test("A removed skill's questions are not written back by a session still open")
    func removedSkillStaysOutOfSession() async {
        let (bank, _) = makeBank()
        let service = FakePracticeService()
        let plan = entries(bank, [chemSkill, calcSkill])
        let model = session(bank, service, plan, feedback: true)
        await model.start()
        bank.removeSkill(id: plan[1].skillId)
        model.select(choiceId: "a")
        await model.submit()
        let saved = bank.data.sessions.first
        #expect(saved?.itemOrder.count == 1)
        #expect(saved?.scope.skillIds == [plan[0].skillId])
    }

    @Test("Report a problem in a session: the item is excluded and ONE replacement on the same skill is offered")
    func reportOffersReplacement() async {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let model = session(bank, service, entries(bank, [chemSkill, calcSkill]), feedback: true)
        await model.start()
        #expect(!model.canReplace)
        await model.report(reason: .wrong)
        #expect(model.canReplace)
        await model.replaceCurrent()
        #expect(model.states.count == 3)
        #expect(model.index == 1, "the replacement opens at once")
        #expect(model.states[1].item.question.hasPrefix("Limiting reactants"))
        let request = service.itemRequests.last
        #expect(request?.count == 1 && request?.skill.skill == chemSkill.skill)
        #expect(request?.avoid?.contains(model.states[0].item.question) == true)
        #expect(!model.canReplace, "the new question was not reported")
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        #expect(model.phase == .results)
        #expect(model.results.correct == 2 && model.results.graded == 2, "the reported one counts for nothing")
        #expect(bank.data.sessions.first?.itemOrder.count == 3)
    }
}
