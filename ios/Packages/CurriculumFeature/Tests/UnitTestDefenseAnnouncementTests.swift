import Testing
@testable import CurriculumFeature

// NOTE: deliberately no `import Foundation` — it exports a `Unit` type that
// collides with CurriculumFeature.Unit.

private struct OfflineError: Error {}

/// What VoiceOver hears around the written answer's grading: its start, and
/// every way it can fail. Success and crisis support speak elsewhere (the
/// result screen, `CrisisSupportView`), so they post nothing here.
@Suite("Unit check: written answer announcements")
@MainActor
struct UnitTestDefenseAnnouncementTests {

    private func defenseModel(
        _ gradeDefense: @escaping (String) async throws -> UnitTestViewModel.DefenseResult
    ) -> UnitTestViewModel {
        let unit = Unit(id: "unit_x", number: "0X", title: "Test Unit", summary: "s", lessons: [])
        let test = UnitTest(
            unitId: "unit_x",
            questions: [
                UnitTestQuestion(id: "q1", q: "1?", options: ["a", "b", "c", "d"], answer: "A", explanation: "e"),
            ],
            defensePrompt: "Defend your reasoning."
        )
        let m = UnitTestViewModel(unit: unit, test: test, gradeDefense: gradeDefense)
        for q in m.questions { m.select(q.answer, for: q.id) }
        m.submitQuiz()
        m.continueAfterQuiz()
        m.defenseAnswer = "A written answer."
        return m
    }

    /// Submits the written answer and returns what the view's
    /// `.onChange(of: defenseError)` would speak.
    private func spokenError(
        _ gradeDefense: @escaping (String) async throws -> UnitTestViewModel.DefenseResult
    ) async -> (model: UnitTestViewModel, spoken: String?) {
        let m = defenseModel(gradeDefense)
        let before = m.defenseError
        await m.submitDefense()
        return (m, UnitTestViewModel.defenseErrorAnnouncement(old: before, new: m.defenseError))
    }

    @Test("Grading's start is spoken with the words on screen; its end isn't")
    func gradingStart() {
        #expect(UnitTestViewModel.gradingAnnouncement(wasGrading: false, isGrading: true) == "Grading your answer…")
        #expect(UnitTestViewModel.gradingAnnouncement(wasGrading: false, isGrading: true) == UnitTestViewModel.gradingStatus)
        #expect(UnitTestViewModel.gradingAnnouncement(wasGrading: true, isGrading: false) == nil)
        #expect(UnitTestViewModel.gradingAnnouncement(wasGrading: false, isGrading: false) == nil)
        #expect(UnitTestViewModel.gradingAnnouncement(wasGrading: true, isGrading: true) == nil)
        #if os(macOS)
        #expect(NightUnitTestCopy.grading == UnitTestViewModel.gradingStatus, "the Mac shows and speaks the same line")
        #endif
    }

    @Test("While the answer is out, the model is grading (the start the view speaks)")
    func gradingInFlight() async {
        let gate = AsyncGate()
        let m = defenseModel { _ in
            await gate.wait()
            return .init(grade: "A", pass: true, feedback: "ok")
        }
        let submit = Task { await m.submitDefense() }
        let started = await pollUntil { m.isGrading }
        #expect(started)
        #expect(!m.canSubmitDefense, "the button stays, dimmed, while grading")
        await gate.open()
        await submit.value
        #expect(!m.isGrading)
        #expect(m.phase == .result)
    }

    @Test("Grading unavailable is spoken, word for word")
    func unavailableSpoken() async {
        let (m, spoken) = await spokenError { _ in throw DefenseGradingError.unavailable }
        #expect(spoken != nil)
        #expect(spoken == m.defenseError)
        #expect(spoken?.contains("isn't available yet") == true)
    }

    @Test("A refusal is spoken, retryable or not")
    func refusalSpoken() async {
        let busy = await spokenError { _ in throw DefenseGradingError.refused(message: "Busy.", isRetryable: true) }
        #expect(busy.spoken == "Busy.")

        let limit = "You've hit today's limit. It resets at midnight."
        let usedUp = await spokenError { _ in
            throw DefenseGradingError.refused(message: limit, isRetryable: false, retryAfter: 3600)
        }
        #expect(usedUp.spoken == limit)
    }

    @Test("A connection failure is spoken")
    func offlineSpoken() async {
        let (m, spoken) = await spokenError { _ in throw OfflineError() }
        #expect(spoken == m.defenseError)
        #expect(spoken?.contains("Check your connection") == true)
    }

    @Test("A grade and crisis support post no error announcement")
    func successAndCrisisSilentHere() async {
        let graded = await spokenError { _ in .init(grade: "C", pass: false, feedback: "Shallow.") }
        #expect(graded.spoken == nil)
        #expect(graded.model.phase == .result, "the result screen speaks the grade")

        let crisis = await spokenError { _ in .crisisSupport }
        #expect(crisis.spoken == nil)
        #expect(crisis.model.phase == .support)

        let crisisError = await spokenError { _ in throw DefenseGradingError.crisis }
        #expect(crisisError.spoken == nil)
        #expect(crisisError.model.phase == .support)
    }

    @Test("A retry that fails the same way is spoken again; a cleared line isn't")
    func retrySpokenAgain() async {
        let m = defenseModel { _ in throw DefenseGradingError.refused(message: "Busy.", isRetryable: true) }
        await m.submitDefense()
        #expect(m.defenseError == "Busy.")
        // A new submit clears the line first, then the same failure sets it.
        #expect(UnitTestViewModel.defenseErrorAnnouncement(old: "Busy.", new: nil) == nil)
        #expect(UnitTestViewModel.defenseErrorAnnouncement(old: nil, new: "Busy.") == "Busy.")
        // A different failure replacing the line is spoken.
        #expect(UnitTestViewModel.defenseErrorAnnouncement(old: "Busy.", new: "Offline.") == "Offline.")
        // No change, or an empty line, says nothing.
        #expect(UnitTestViewModel.defenseErrorAnnouncement(old: "Busy.", new: "Busy.") == nil)
        #expect(UnitTestViewModel.defenseErrorAnnouncement(old: nil, new: "") == nil)
    }
}

/// Holds `gradeDefense` open until the test lets it go.
private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let parked = waiters
        waiters = []
        for waiter in parked { waiter.resume() }
    }
}

/// Polls `condition` until it holds or ten seconds pass.
@MainActor
private func pollUntil(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
