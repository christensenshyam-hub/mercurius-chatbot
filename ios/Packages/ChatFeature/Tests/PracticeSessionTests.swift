import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Spec R2 Pass 2 "Practice this" / "Try one on your own" (§7, §9 practice
// policies): one fresh, independent item at once; the solution stays hidden
// until submit; a miss is recorded once and gets one targeted question; the
// worked explanation is there on request; the student advances at once;
// taps and retries are deduped; a reported item is excluded and replaced.

private let chemistry = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                   objective: "Find product yield from the starting amounts of two reactants.")

/// Scripted practice service. Each call takes the next scripted answer;
/// `hold` keeps a grade call open until the test releases it.
final class StubPracticeService: PracticeServing, @unchecked Sendable {
    private let lock = NSLock()
    var itemResults: [Result<PracticeItemsResponse, Error>] = []
    var gradeResults: [Result<[PracticeGradeResult], Error>] = []
    var feedbackResults: [Result<PracticeFeedback?, Error>] = []
    private(set) var itemRequests: [PracticeItemsRequest] = []
    private(set) var gradeCalls: [[PracticeSubmission]] = []
    private(set) var feedbackCalls: [(turn: Int, token: String?, reply: PracticeAnswer?, response: PracticeAnswer)] = []
    var gradeGate: CheckedContinuation<Void, Never>?
    var holdGrades = false

    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        let next: Result<PracticeItemsResponse, Error> = lock.withLock {
            itemRequests.append(request)
            return itemResults.isEmpty ? .success(PracticeItemsResponse(items: [], short: true)) : itemResults.removeFirst()
        }
        return try next.get()
    }

    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] {
        lock.withLock { gradeCalls.append(submissions) }
        if holdGrades {
            await withCheckedContinuation { continuation in
                lock.withLock { gradeGate = continuation }
            }
        }
        let next: Result<[PracticeGradeResult], Error> = lock.withLock {
            gradeResults.isEmpty ? .success([]) : gradeResults.removeFirst()
        }
        return try next.get()
    }

    func releaseGrade() {
        let gate: CheckedContinuation<Void, Never>? = lock.withLock {
            defer { gradeGate = nil }
            return gradeGate
        }
        gate?.resume()
    }

    var hasHeldGrade: Bool { lock.withLock { gradeGate != nil } }

    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                          token: String?, reply: PracticeAnswer?) async throws -> PracticeFeedback? {
        let next: Result<PracticeFeedback?, Error> = lock.withLock {
            feedbackCalls.append((turn, token, reply, response))
            return feedbackResults.isEmpty ? .success(nil) : feedbackResults.removeFirst()
        }
        return try next.get()
    }
}

final class StubPracticeReporting: Reporting, @unchecked Sendable {
    struct Report { let content: String; let reason: ReportReason; let userMessage: String?; let context: ReportContext }
    private(set) var reports: [Report] = []
    var error: Error?

    func reportResponse(content: String, reason: ReportReason, userMessage: String?, context: ReportContext,
                        sessionId: String) async throws {
        reports.append(Report(content: content, reason: reason, userMessage: userMessage, context: context))
        if let error { throw error }
    }
}

private func mcItem(_ id: String = "i1", question: String = "4 mol H₂ and 3 mol O₂ react. How much water forms?")
    -> PracticeItem {
    PracticeItem(itemToken: "sealed-\(id)", itemId: id, origin: "practice", responseType: .singleChoice,
                 question: question,
                 choices: [CoachChoice(id: "a", label: "3 mol"), CoachChoice(id: "b", label: "4 mol"),
                           CoachChoice(id: "c", label: "6 mol")])
}

private func numericItem(_ id: String = "n1") -> PracticeItem {
    PracticeItem(itemToken: "sealed-\(id)", itemId: id, origin: "practice", responseType: .numeric,
                 question: "6 mol H₂ and 5 mol O₂ react. How many mol of water form?", unit: "mol")
}

private func items(_ list: PracticeItem...) -> Result<PracticeItemsResponse, Error> {
    .success(PracticeItemsResponse(items: list, short: false))
}

@MainActor
private func makeSession(_ service: StubPracticeService, reporting: StubPracticeReporting? = nil,
                         results: TransientPracticeResults? = nil,
                         source: PracticeLaunch.Source = .practiceThis) -> PracticeSessionModel {
    var counter = 0
    let model = PracticeSessionModel(
        launch: PracticeLaunch(skill: chemistry, sourceQuestion: "2 mol H2 and 2 mol O2: how much water?",
                               source: source),
        service: service, reporting: reporting, sessionIdProvider: { "session-practice" },
        results: results ?? TransientPracticeResults())
    model.makeId = {
        counter += 1
        return "sub-\(counter)"
    }
    return model
}

@Suite("Practice: one fresh independent item (Pass 2)")
@MainActor
struct PracticeSessionTests {

    @Test("Review fix: a typed reply that fails comes back to the student (answerFeedback is false)")
    func failedReplyIsNotTaken() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(
            submissionId: "sub-1", itemId: "i1", origin: "practice", outcome: .incorrect, solution: "3 mol",
            explanation: "Hydrogen limits.", eligible: true)])]
        service.feedbackResults = [
            .success(PracticeFeedback(verdict: "You used the oxygen amount.", question: "Which reactant runs out first?",
                                      choices: [], workedExplanation: nil, token: "ft0", status: .open, turn: 0)),
            .failure(APIError.unknown(underlying: "HTTP 502")),
            .success(PracticeFeedback(verdict: "Yes.", question: nil, workedExplanation: nil,
                                      token: nil, status: .finished, turn: 1)),
        ]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "c")
        await model.submit()
        #expect(model.current?.feedback?.isOpen == true)
        let failed = await model.answerFeedback(.text("hydrogen runs out"))
        #expect(failed == false)
        #expect(model.current?.feedback?.exchange.isEmpty == true, "the reply is rolled back")
        #expect(model.current?.feedback?.isOpen == true)
        let taken = await model.answerFeedback(.text("hydrogen runs out"))
        #expect(taken == true)
        #expect(await model.answerFeedback(.text("again")) == false, "the exchange closed: nothing sent")
    }

    @Test("Opening starts one item at once: one skill, the source question, no chat history, count 1")
    func startsImmediately() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        let model = makeSession(service)
        await model.start()
        await model.start()   // the view's .task again: nothing more
        #expect(service.itemRequests.count == 1)
        let request = service.itemRequests[0]
        #expect(request.count == 1)
        #expect(request.mode == .practice)
        #expect(request.skill.skill == "Limiting reactants")
        #expect(request.skill.version == 1)
        #expect(request.source?.q == "2 mol H2 and 2 mol O2: how much water?")
        #expect(request.avoid == nil)
        #expect(model.phase == .ready)
        #expect(model.current?.item.itemId == "i1")
        #expect(model.current?.result == nil)
    }

    @Test("Checked only when the server says so; a miss's feedback never is; a report beside it carries the words")
    func explanationLabels() async throws {
        func graded(_ outcome: PracticeGradeResult.Outcome, checked: Bool = false, steps: [String] = [],
                    explanation: String? = "Hydrogen limits.") -> PracticeGradeResult {
            PracticeGradeResult(submissionId: "sub-1", itemId: "i1", origin: "practice", outcome: outcome, solution: "2 mol",
                                explanation: explanation, eligible: true, checked: checked, steps: steps)
        }
        func submitted(_ result: PracticeGradeResult, feedback: PracticeFeedback? = nil,
                       reporting: StubPracticeReporting? = nil,
                       results: TransientPracticeResults? = nil) async -> PracticeSessionModel {
            let service = StubPracticeService()
            service.itemResults = [items(mcItem())]
            service.gradeResults = [.success([result])]
            service.feedbackResults = [.success(feedback)]
            let model = makeSession(service, reporting: reporting, results: results)
            await model.start()
            #expect(model.current?.showsExplanation == false)
            model.select(choiceId: "a")
            await model.submit()
            return model
        }
        let results = TransientPracticeResults()
        let checked = await submitted(graded(.correct, checked: true, steps: ["2 × 1 = 2"]), results: results)
        #expect(checked.current?.isExplanationChecked == true && checked.current?.showsExplanation == true)
        #expect(results.attempts[0].checked == true && results.attempts[0].steps == ["2 × 1 = 2"])
        // Steps alone are an explanation too.
        let steps = await submitted(graded(.correct, checked: true, steps: ["2 × 1 = 2", "2 mol"], explanation: nil))
        #expect(steps.current?.workedExplanation == "2 × 1 = 2\n2 mol")

        let reporting = StubPracticeReporting()
        let miss = await submitted(graded(.incorrect, checked: true),
                                   feedback: PracticeFeedback(verdict: "Look at the ratio.", question: "What is it?",
                                                              workedExplanation: "Fuller words.", token: "f", status: .open,
                                                              turn: 0),
                                   reporting: reporting)
        #expect(miss.current?.showsExplanation == true, "the feedback is Merc's words")
        #expect(miss.current?.isExplanationChecked == false, "the fuller explanation came without the field")
        miss.showExplanation()
        await miss.report(reason: .wrong, explanation: true)
        let content = try #require(reporting.reports.first?.content)
        #expect(content.contains("Merc: Look at the ratio.") && content.contains("(AI-written, not checked): Fuller words."))
        #expect(miss.current?.showsExplanation == false, "reported once is enough")
    }

    @Test("Before submitting nothing on screen or in a report carries a key")
    func noSolutionBeforeSubmit() async throws {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        let model = makeSession(service)
        await model.start()
        let state = try #require(model.current)
        #expect(state.workedExplanation == nil)
        #expect(!state.canShowExplanation)
        model.showExplanation()
        #expect(model.current?.explanationShown == false)
        #expect(!PracticeSessionModel.reportContent(state).contains("Key"))
        // The wire item has no field that could hold a key.
        let json = String(decoding: try JSONEncoder().encode(state.item), as: UTF8.self)
        #expect(!json.contains("correct"))
        #expect(!json.contains("explanation"))
    }

    @Test("Correct: recorded once as independent, briefly reinforced, no new item on its own")
    func correctIsRecordedOnce() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(
            submissionId: "sub-1", itemId: "i1", origin: "practice", outcome: .correct, solution: "3 mol",
            explanation: "3 mol O₂ needs 6 mol H₂; hydrogen limits: 4 mol water.", eligible: true)])]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "b")
        await model.submit()
        await model.submit()   // a second tap after grading: nothing
        #expect(service.gradeCalls.count == 1)
        let submission = service.gradeCalls[0][0]
        #expect(submission.itemToken == "sealed-i1")
        #expect(submission.response == .choice("b"))
        #expect(!submission.hintsSeen)
        #expect(!submission.revealed)
        #expect(model.current?.result?.outcome == .correct)
        #expect(results.attempts.count == 1)
        #expect(results.attempts[0].eligible)
        #expect(results.attempts[0].correct)
        #expect(results.attempts[0].launchSource == .practiceThis)
        #expect(results.independent.count == 1)
        #expect(service.feedbackCalls.isEmpty)
        #expect(service.itemRequests.count == 1)
        #expect(!model.savesResults)
    }

    @Test("A double tap while grading sends one submission")
    func doubleTapSubmitsOnce() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.holdGrades = true
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .correct, eligible: true)])]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        let first = Task { await model.submit() }
        while !service.hasHeldGrade { try? await Task.sleep(for: .milliseconds(2)) }
        await model.submit()
        model.select(choiceId: "c")   // can't change while grading
        #expect(model.current?.selectedChoiceId == "a")
        service.releaseGrade()
        await first.value
        #expect(service.gradeCalls.count == 1)
    }

    @Test("A failed grade keeps the answer; retrying the same answer reuses its submission id")
    func retryReusesSubmissionId() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.failure(APIError.connectionLost),
                                .success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, eligible: true)])]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.stage == .answering)
        #expect(model.notice != nil)
        #expect(results.attempts.isEmpty)
        await model.submit()
        #expect(service.gradeCalls.map { $0[0].submissionId } == ["sub-1", "sub-1"])
        #expect(results.attempts.count == 1)
        #expect(results.attempts[0].correct == false)
    }

    @Test("A retry of the same answer is dated by its first try; a changed answer by its own")
    func retryKeepsTheFirstTime() async {
        for changes in [false, true] {
            let service = StubPracticeService()
            service.itemResults = [items(mcItem())]
            service.gradeResults = [.failure(APIError.connectionLost),
                                    .success([PracticeGradeResult(submissionId: changes ? "sub-2" : "sub-1", itemId: "i1",
                                                                  outcome: .correct, eligible: true)])]
            let results = TransientPracticeResults()
            let model = makeSession(service, results: results)
            let monday = Date(timeIntervalSince1970: 1_800_000_000), wednesday = monday.addingTimeInterval(2 * 86_400)
            model.now = { monday }
            await model.start()
            model.select(choiceId: "a")
            await model.submit()
            model.now = { wednesday }
            if changes { model.select(choiceId: "b") }
            await model.submit()
            #expect(results.attempts.map(\.submittedAt) == [changes ? wednesday : monday])
        }
    }

    @Test("A miss: recorded once, then ONE targeted question automatically; replies move the same exchange")
    func missGetsOneTargetedQuestion() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(
            submissionId: "sub-1", itemId: "i1", origin: "practice", outcome: .incorrect, solution: "3 mol",
            explanation: "Hydrogen limits.", eligible: true)])]
        service.feedbackResults = [
            .success(PracticeFeedback(verdict: "You used the oxygen amount.", question: "Which reactant runs out first?",
                                      choices: [CoachChoice(id: "a", label: "Hydrogen"),
                                                CoachChoice(id: "b", label: "Oxygen")],
                                      workedExplanation: nil, token: "ft0", status: .open, turn: 0)),
            .success(PracticeFeedback(verdict: "Yes: hydrogen.", question: nil, workedExplanation: "4 mol H₂ → 4 mol H₂O.",
                                      token: nil, status: .finished, turn: 1)),
        ]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "c")
        await model.submit()
        #expect(results.attempts.count == 1)
        #expect(results.attempts[0].correct == false)
        #expect(service.feedbackCalls.count == 1)
        #expect(service.feedbackCalls[0].turn == 0)
        #expect(service.feedbackCalls[0].token == nil)
        #expect(service.feedbackCalls[0].reply == nil)
        #expect(service.feedbackCalls[0].response == .choice("c"))
        #expect(model.current?.feedback?.isOpen == true)
        // The explanation is on request, not shown with the verdict.
        #expect(model.current?.explanationShown == false)
        #expect(model.current?.canShowExplanation == true)

        await model.answerFeedback(.choice("a"))
        await model.answerFeedback(.choice("b"))   // the exchange closed: nothing
        #expect(service.feedbackCalls.count == 2)
        #expect(service.feedbackCalls[1].turn == 0)
        #expect(service.feedbackCalls[1].token == "ft0")
        #expect(service.feedbackCalls[1].reply == .choice("a"))
        #expect(model.current?.feedback?.status == .finished)
        #expect(model.current?.feedback?.exchange.map(\.text) == ["Which reactant runs out first?", "Hydrogen",
                                                                 "Yes: hydrogen."])
        // Still one recorded outcome, never re-graded.
        #expect(results.attempts.count == 1)
        #expect(service.gradeCalls.count == 1)
        model.showExplanation()
        #expect(model.current?.explanationShown == true)
        #expect(model.current?.workedExplanation == "4 mol H₂ → 4 mol H₂O.")
    }

    @Test("The targeted question failing to load leaves the verdict and the explanation; Retry asks again")
    func feedbackFailureIsRecoverable() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, explanation: "Hydrogen limits.",
                                                              eligible: true)])]
        service.feedbackResults = [.failure(APIError.timeout),
                                   .success(PracticeFeedback(verdict: "Close.", question: "Which runs out first?",
                                                             workedExplanation: nil, token: "ft0", status: .open))]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.feedbackFailed == true)
        #expect(model.current?.canShowExplanation == true)
        await model.requestFeedback()
        #expect(model.current?.feedback?.question == "Which runs out first?")
        #expect(service.feedbackCalls.count == 2)
    }

    @Test("The opening question is retried at most once (the server allows two)")
    func feedbackOpeningCap() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, explanation: "e", eligible: true)])]
        service.feedbackResults = [.failure(APIError.timeout), .failure(APIError.timeout)]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.canRetryFeedback == true)
        await model.requestFeedback()
        #expect(model.current?.canRetryFeedback == false)
        await model.requestFeedback()
        #expect(service.feedbackCalls.count == 2)
        #expect(model.current?.canShowExplanation == true)
    }

    @Test("Merc finds the item itself wrong during feedback: excluded from scores, a replacement offered")
    func feedbackInvalidatesItem() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, eligible: true)])]
        service.feedbackResults = [
            .success(PracticeFeedback(verdict: "Check the ratio.", question: "What ratio does the equation give?",
                                      workedExplanation: nil, token: "ft0", status: .open)),
            .success(PracticeFeedback(verdict: "You're right: the key was wrong.", question: nil,
                                      workedExplanation: nil, token: nil, status: .finished, turn: 1,
                                      invalidated: true)),
        ]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(results.independent.count == 1)
        await model.answerFeedback(.text("The key says 3 mol but 4 mol H2 makes 4 mol water"))
        #expect(model.current?.invalidatedByMerc == true)
        #expect(model.current?.isExcluded == true)
        #expect(results.attempts.count == 1)
        #expect(results.independent.isEmpty)
    }

    @Test("An explained close opens the worked explanation itself")
    func explainedOpensExplanation() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, eligible: true)])]
        service.feedbackResults = [.success(PracticeFeedback(verdict: "Let's work it.", question: nil,
                                                             workedExplanation: "Step 1…", token: nil,
                                                             status: .explained))]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.explanationShown == true)
        #expect(model.current?.workedExplanation == "Step 1…")
    }

    @Test("The feedback label needs words of Merc's above it: an explained reply with none has only the explanation's",
          arguments: [true, false])
    func feedbackLabelNeedsWords(checked: Bool) async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, eligible: true)])]
        service.feedbackResults = [.success(PracticeFeedback(verdict: nil, question: nil, workedExplanation: "Step 1…",
                                                             token: nil, status: .explained, checked: checked))]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        let state = model.current
        #expect(state?.feedback != nil && state?.feedback?.hasMercsWords == false)
        #expect(state?.explanationShown == true && state?.isExplanationChecked == checked)
        var feedback = state?.feedback
        feedback?.exchange = [.init(fromStudent: true, text: "3")]
        #expect(feedback?.hasMercsWords == false)
        feedback?.verdict = "Not quite."
        #expect(feedback?.hasMercsWords == true)
    }

    @Test("Numeric: an unclear answer (missing unit) is not graded and not a miss; the fix is a new submission")
    func unclearIsNotAMiss() async {
        let service = StubPracticeService()
        service.itemResults = [items(numericItem())]
        service.gradeResults = [
            .success([PracticeGradeResult(submissionId: "sub-1", itemId: "n1",
                                          outcome: .unclear(reason: "missing_unit", message: nil))]),
            .success([PracticeGradeResult(submissionId: "sub-2", itemId: "n1", outcome: .correct,
                                          solution: "6 mol", eligible: true)]),
        ]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.setTypedAnswer(String(repeating: "9", count: 80))
        #expect(model.current?.typedAnswer.count == PracticeAnswer.textLimit)
        model.setTypedAnswer("6")
        await model.submit()
        #expect(model.current?.stage == .unclear("Add the unit (mol) so Merc can check it."))
        #expect(results.attempts.isEmpty)
        #expect(service.feedbackCalls.isEmpty)
        #expect(model.current?.acceptsAnswer == true)
        model.setTypedAnswer("6 mol")
        await model.submit()
        #expect(service.gradeCalls.map { $0[0].submissionId } == ["sub-1", "sub-2"])
        #expect(service.gradeCalls[1][0].response == .text("6 mol"))
        #expect(results.attempts.count == 1)
        #expect(results.attempts[0].eligible)
    }

    @Test("An item the server can't grade any more is never a miss and offers a new one")
    func invalidItem() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .invalid(message: nil))])]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.stage == .invalid(PracticeItemState.invalidCopy))
        #expect(model.current?.acceptsAnswer == false)
        #expect(results.attempts.isEmpty)
        #expect(service.feedbackCalls.isEmpty)
    }

    @Test("Try another / a harder one: a fresh item that avoids every stem already served")
    func nextAvoidsServedStems() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem("i1")), items(mcItem("i2", question: "A different problem."))]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1", outcome: .correct,
                                                              eligible: true)])]
        let model = makeSession(service)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        await model.next(harder: true)
        #expect(service.itemRequests.count == 2)
        #expect(service.itemRequests[1].avoid == [mcItem("i1").question])
        #expect(service.itemRequests[1].level == .challenge)
        #expect(model.current?.item.itemId == "i2")
        #expect(model.completed.map(\.item.itemId) == ["i1"])
    }

    @Test("A repeat of an item already served is never shown again")
    func repeatedItemIsRejected() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem("i1")), items(mcItem("i9"))]
        let model = makeSession(service)
        await model.start()
        await model.next()
        #expect(model.phase == .failed(reason: PracticeSessionModel.noValidItem, retryable: true))
        #expect(model.current == nil)
    }

    @Test("Report a problem: the existing report path (surface practice + item id), excluded, then replaced")
    func reportExcludesAndReplaces() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem("i1")), items(mcItem("i2", question: "Replacement problem."))]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                              outcome: .incorrect, solution: "3 mol",
                                                              eligible: true)])]
        let reporting = StubPracticeReporting()
        let results = TransientPracticeResults()
        let model = makeSession(service, reporting: reporting, results: results)
        await model.start()
        model.select(choiceId: "c")
        await model.submit()
        #expect(results.independent.count == 1)
        let outcome = await model.report(reason: .wrong)
        #expect(outcome == .sent)
        #expect(reporting.reports.count == 1)
        let report = reporting.reports[0]
        #expect(report.context.surface == "practice")
        #expect(report.context.itemId == "i1")
        #expect(report.context.mode == nil)
        #expect(report.content.contains(mcItem().question))
        #expect(report.userMessage == "Answered: 6 mol")
        // Kept out of every score at once.
        #expect(results.attempts.count == 1)
        #expect(results.attempts[0].excluded)
        #expect(results.independent.isEmpty)
        #expect(model.current?.reported == true)
        // A replacement, never the reported problem again.
        await model.next()
        #expect(model.current?.item.itemId == "i2")
        #expect(service.itemRequests[1].avoid == [mcItem().question])
    }

    @Test("Reporting before answering: the item takes no answer, and a failed report still excludes it")
    func reportBeforeAnswering() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        let reporting = StubPracticeReporting()
        reporting.error = APIError.offline
        let results = TransientPracticeResults()
        let model = makeSession(service, reporting: reporting, results: results)
        await model.start()
        model.select(choiceId: "a")
        let outcome = await model.report(reason: .other)
        if case .failed = outcome {} else { Issue.record("expected a failed report") }
        #expect(model.current?.reported == true)
        #expect(model.current?.canSubmit == false)
        await model.submit()
        #expect(service.gradeCalls.isEmpty)
        // Nothing was graded, and nothing ever counts for it.
        results.record(PracticeAttempt(itemId: "i1", skill: chemistry, origin: "practice", correct: true,
                                       eligible: true, submittedAt: Date(), launchSource: .practiceThis))
        #expect(results.independent.isEmpty == false)   // not excluded by the store unless told
        results.exclude(itemId: "i1")
        #expect(results.independent.isEmpty)
    }

    @Test("Failures are honest: 422 is retryable, coaching off is not, nothing is invented")
    func failures() async {
        let service = StubPracticeService()
        service.itemResults = [.failure(APIError.unknown(underlying: "HTTP 422"))]
        let model = makeSession(service)
        await model.start()
        #expect(model.phase == .failed(reason: PracticeSessionModel.noValidItem, retryable: true))
        #expect(model.current == nil)

        let off = StubPracticeService()
        off.itemResults = [.failure(APIError.server(status: 503))]
        let offModel = makeSession(off)
        await offModel.start()
        #expect(offModel.phase == .failed(reason: PracticeSessionModel.unavailable, retryable: false))

        let quota = StubPracticeService()
        quota.itemResults = [.failure(APIError.quotaExceeded(message: "Today's limit is used up.", retryAfter: nil))]
        let quotaModel = makeSession(quota)
        await quotaModel.start()
        #expect(quotaModel.phase == .failed(reason: "Today's limit is used up.", retryable: false))

        let empty = StubPracticeService()
        let emptyModel = makeSession(empty)
        await emptyModel.start()
        #expect(emptyModel.phase == .failed(reason: PracticeSessionModel.noValidItem, retryable: true))

        // The model took too long (504 timeout): the server's own copy, with Retry,
        // never "The server hit an error".
        let slow = StubPracticeService()
        slow.itemResults = [.failure(PracticeError.timedOut(message: "That took too long. Try again."))]
        let slowModel = makeSession(slow)
        await slowModel.start()
        #expect(slowModel.phase == .failed(reason: "That took too long. Try again.", retryable: true))
        #expect(PracticeSessionModel.failure(for: PracticeError.timedOut(message: nil))
            == .failed(reason: PracticeSessionModel.tookTooLong, retryable: true))
    }

    @Test("A grade for a different submission is ignored (never a made-up grade)")
    func foreignGradeIgnored() async {
        let service = StubPracticeService()
        service.itemResults = [items(mcItem())]
        service.gradeResults = [.success([PracticeGradeResult(submissionId: "someone-else", itemId: "i1",
                                                              outcome: .correct, eligible: true)])]
        let results = TransientPracticeResults()
        let model = makeSession(service, results: results)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.result == nil)
        #expect(model.current?.stage == .answering)
        #expect(results.attempts.isEmpty)
        #expect(model.notice == PracticeSessionModel.gradeFailure)
    }

    @Test("Transient results record an item once and honour exclusions that came first")
    func transientStore() {
        let store = TransientPracticeResults()
        store.exclude(itemId: "x")
        let attempt = PracticeAttempt(itemId: "x", skill: chemistry, origin: "practice", correct: false,
                                      eligible: true, submittedAt: Date(), launchSource: .tryOnYourOwn)
        store.record(attempt)
        store.record(attempt)
        #expect(store.attempts.count == 1)
        #expect(store.attempts[0].excluded)
        #expect(store.independent.isEmpty)
        #expect(!store.savesResults)
    }

    @Test("Crisis support from the server shows the hotlines, never an error")
    func crisisSupport() async {
        let service = StubPracticeService()
        service.itemResults = [.failure(APIError.crisisSupport(message: "support"))]
        let model = makeSession(service)
        await model.start()
        #expect(model.phase == .support)

        let replying = StubPracticeService()
        replying.itemResults = [items(mcItem())]
        replying.gradeResults = [.success([PracticeGradeResult(submissionId: "sub-1", itemId: "i1",
                                                               outcome: .incorrect, eligible: true)])]
        replying.feedbackResults = [
            .success(PracticeFeedback(verdict: "v", question: "Which runs out first?", workedExplanation: nil,
                                      token: "ft0", status: .open)),
            .failure(APIError.crisisSupport(message: "support")),
        ]
        let second = makeSession(replying)
        await second.start()
        second.select(choiceId: "a")
        await second.submit()
        await second.answerFeedback(.text("a reply the server reads as a crisis"))
        #expect(second.phase == .support)
    }

    @Test("A slip is named only when the server's comparison knows it")
    func slipNotes() {
        #expect(PracticeItemState.slipNote(reason: "wrong_unit") == "Check the unit.")
        #expect(PracticeItemState.slipNote(reason: "sign") == "Close: check the sign.")
        #expect(PracticeItemState.slipNote(reason: "power_of_ten") == "Close: check the power of ten.")
        #expect(PracticeItemState.slipNote(reason: "off") == nil)
        #expect(PracticeItemState.slipNote(reason: "wrong_choice") == nil)
        #expect(PracticeItemState.slipNote(reason: nil) == nil)
    }

    @Test("Copy is pinned")
    func copy() {
        #expect(PracticeView.submitLabel == "Check my answer")
        #expect(PracticeView.explanationLabel == "See the worked explanation")
        #expect(PracticeView.reportLabel == "Report a problem")
        #expect(PracticeView.replacementLabel == "Get a replacement")
        #expect(PracticeItemState.unclearCopy(reason: "missing_unit", unit: nil) == "Add the unit so Merc can check it.")
        #expect(PracticeItemState.unclearCopy(reason: "unparseable", unit: "mol").hasPrefix("Merc couldn't read"))
    }
}
