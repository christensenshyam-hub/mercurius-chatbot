import Testing
import Foundation
@testable import StudyFeature
@testable import ChatFeature
import NetworkingKit
import PersistenceKit

/// Spec R2 §10 from Study and the practice sheet: practice started, an
/// independent submission (the server's eligibility only; never a grade),
/// a completed quiz. Retries and second taps count once.
@Suite("Study: local pilot events")
@MainActor
struct StudyTelemetryTests {

    private func telemetry(on bank: StudyBankModel) -> CoachTelemetry {
        let telemetry = CoachTelemetry(defaults: UserDefaults(suiteName: "study-pilot-\(UUID().uuidString)")!,
                                       sink: nil)
        bank.telemetry = telemetry
        return telemetry
    }

    @Test("A Quick review: started once, one independent submission per first answer, completed once")
    func quickReview() async {
        let (bank, _) = makeBank()
        let events = telemetry(on: bank)
        let service = FakePracticeService()
        let ids = [chemSkill, chemSkill].map { bank.ensureSkill($0, on: .saved, origin: .topic)! }
        let model = StudySessionModel(kind: .quickReview, title: "Quick review", scope: StudyScope(), feedback: true,
                                      entries: zip(ids, [chemSkill, chemSkill]).map { StudyPlanEntry(skillId: $0, skill: $1) },
                                      shelf: .saved, bank: bank, service: service, reporting: nil,
                                      sessionIdProvider: { "session-study" })
        await model.start()
        await model.start()   // a view's .task running again
        #expect(events.count(.practiceStarted) == 1)
        #expect(events.recent.first?.fields == ["source": "quick_review", "resumed": "no"])

        model.select(choiceId: "b")
        await model.submit()   // a miss: still an independent attempt
        await model.submit()   // a second tap
        model.advance()
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        #expect(model.phase == .results)
        model.showResults()    // results shown again
        #expect(events.count(.independentSubmission) == 2)
        #expect(events.recent.filter { $0.event == .independentSubmission }.allSatisfy { $0.fields == ["origin": "practice"] })
        #expect(events.count(.quizCompleted) == 1)
        #expect(events.recent.first { $0.event == .quizCompleted }?.fields == ["kind": "quick_review", "size": "2"])
        // No grade, skill or subject in any event.
        #expect(events.recent.allSatisfy { $0.fields["correct"] == nil && !$0.fields.values.contains("chemistry") })
    }

    @Test("The practice sheet: started once per launch; a guided retry on the same item is not independent")
    func practiceSheet() async {
        let (bank, _) = makeBank()
        let events = telemetry(on: bank)
        let launcher = StudyLauncher(bank: bank, service: FakePracticeService(), reporting: nil,
                                     sessionIdProvider: { "session-study" }, isAvailable: { true })
        let launch = PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis)
        let model = launcher.makePracticeModel(for: launch)
        await model.start()
        await model.start()
        #expect(events.count(.practiceStarted) == 1)
        #expect(events.recent.first?.fields == ["source": "practice_this"])
        model.select(choiceId: "a")
        await model.submit()
        #expect(events.count(.independentSubmission) == 1)
        // The same launch opened again (a sheet rebuilt): not a second start.
        let again = launcher.makePracticeModel(for: launch)
        await again.start()
        #expect(events.count(.practiceStarted) == 1)
    }
}
