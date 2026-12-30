#if DEBUG && os(iOS)
import ChatFeature
import DesignSystem
import NetworkingKit
import PersistenceKit
import SwiftUI

// Study's pages with invented answers on them, for the app's own tests
// (`WhiteStudyTests`), which can't make a study bank themselves.

/// A page with what it shows already done on it.
@MainActor
enum StudyPageSamples {
    enum Page: String, CaseIterable, Sendable {
        case studyNew, study, studyOff, studyAsks, progressNew, progress, progressOld, buildTest, saved, editSkill, testDate
        case loading, failed, question, picked, right, miss, explained, number, lastTest, results, testResults
        case practice, practiceRight
        /// The hub's cards, which `EngagementFeature` draws.
        case hub
    }

    static func view(_ page: Page) async -> AnyView {
        let defaults = UserDefaults(suiteName: "white.study.\(UUID().uuidString)")!
        let preferences = StudyPreferences(defaults: defaults)
        switch page {
        case .studyAsks: break
        case .studyOff: (preferences.saveChoice, preferences.invitationHandled) = (.off, true)
        default: (preferences.saveChoice, preferences.invitationHandled) = (.on, true)
        }
        let loop = StudyLoopStore(defaults: defaults)
        let store = InMemoryStudyBankStore()
        if ![.studyNew, .progressNew, .studyOff, .studyAsks].contains(page) { try? store.save(Self.data()) }
        let bank = StudyBankModel(store: store, preferences: preferences, loop: loop)
        let service = StudyServer(page)
        let launcher = StudyLauncher(bank: bank, service: service, reporting: nil, sessionIdProvider: { "session-under-test" },
                                     isAvailable: { true })

        let reviews = ReviewPlanModel(bank: bank, file: ReviewPlanFile(url: nil), center: nil, offersReminders: false)
        if page == .study {
            _ = reviews.setTest(subject: "Chemistry", on: Date().addingTimeInterval(5 * 86_400))
            launcher.reviews = reviews
        }

        func session(_ kind: StudySession.Kind = .quickReview, feedback: Bool = true) -> StudySessionModel {
            let entries = Array(repeating: StudyPlanEntry(skillId: UUID(), skill: StudyServer.skill), count: 5)
            return StudySessionModel(kind: kind, title: kind == .test ? "Chemistry" : "Quick review", scope: StudyScope(),
                                     feedback: feedback, entries: entries, shelf: .transient, bank: page == .explained ? nil : bank, service: service,
                                     reporting: nil, sessionIdProvider: { "session-under-test" })
        }
        func sheet(_ model: StudySessionModel) -> AnyView {
            AnyView(StudySessionView(model: model, onStartFollowUp: { _, _ in }, onClose: {}))
        }
        func answered(_ choice: String, times: Int = 1, feedback: Bool = true, kind: StudySession.Kind = .quickReview) async -> StudySessionModel {
            let model = session(kind, feedback: feedback)
            await model.start()
            for time in 1...times {
                model.select(choiceId: time.isMultiple(of: 2) ? "a" : choice)
                if feedback { await model.submit() }
                if time < times || (times == 5 && feedback) { model.advance() }
            }
            return model
        }

        switch page {
        case .studyNew, .study, .studyOff, .studyAsks: return AnyView(StudyView(launcher: launcher))
        case .progressNew, .progress:
            return AnyView(LoopProgressView(launcher: launcher, loop: loop, showsEffort: true) { EmptyView() })
        case .progressOld:
            return AnyView(StudyProgressView(launcher: launcher, onOpenAILiteracy: {}, showsEffort: false))
        case .buildTest: return AnyView(BuildTestView(bank: bank, initialSubject: "Chemistry", available: true, onStart: { _, _, _, _ in },
                                         onTopic: { _, _, _ in }, onCancel: {}))
        case .saved: return AnyView(NavigationStack { SavedTopicsView(bank: bank) })
        case .editSkill: return AnyView(EditSkillView(skill: bank.data.skills[2], onSave: { _, _, _ in }, onCancel: {}))
        case .testDate:
            let draft = TestDraft(subject: "Chemistry", date: Date().addingTimeInterval(5 * 86_400), isNew: true)
            return AnyView(TestDateSheet(reviews: reviews, draft: draft, onClose: {}))
        case .loading, .failed, .question: return sheet(session())
        case .picked:
            let model = session()
            await model.start()
            model.select(choiceId: "b")
            return sheet(model)
        case .right: return sheet(await answered("a"))
        case .miss: return sheet(await answered("b"))
        case .explained:
            let model = await answered("b")
            model.showExplanation()
            return sheet(model)
        case .number:
            let model = session()
            await model.start()
            model.setTypedAnswer("1.5")
            return sheet(model)
        case .lastTest: return sheet(await answered("b", times: 5, feedback: false, kind: .test))
        case .results: return sheet(await answered("b", times: 5))
        case .testResults:
            let model = await answered("b", times: 5, feedback: false, kind: .test)
            await model.submitTest()
            return sheet(model)
        case .practice, .practiceRight:
            let model = PracticeSessionModel(launch: PracticeLaunch(skill: StudyServer.skill, sourceQuestion: nil, source: .study),
                                             service: service, reporting: nil, sessionIdProvider: { "session-under-test" })
            await model.start()
            if page == .practiceRight {
                model.select(choiceId: "a")
                await model.submit()
            }
            return AnyView(PracticeView(model: model, perches: page == .practice, dismissAction: {}))
        case .hub: return AnyView(EmptyView())
        }
    }

    /// Study days yesterday and today, and a topic for each label there is.
    private static func data(now: Date = Date()) -> StudyBankData {
        var data = StudyBankData()
        func add(_ subject: String, _ name: String, _ answers: [(daysAgo: Int, isRight: Bool)]) {
            func at(_ daysAgo: Int) -> Date { now.addingTimeInterval(-86_400 * Double(daysAgo) - 60) }
            let skill = StudySkill(subject: subject, topic: "", skill: name, objective: "",
                                   createdAt: at(answers.map(\.daysAgo).max() ?? 1))
            data.skills.append(skill)
            for answer in answers {
                let id = "item-\(data.items.count)"
                data.items.append(StudyItem(id: id, skillId: skill.id, question: "Question", responseType: "numeric", choices: [],
                                            unit: nil, itemToken: "t", origin: "practice", createdAt: at(answer.daysAgo)))
                data.recordAttempt(StudyAttempt(itemId: id, skillId: skill.id, submissionId: id, at: at(answer.daysAgo),
                                                correct: answer.isRight, isFirst: true, serverEligible: true, origin: "practice"))
            }
        }
        add("Math", "Chain rule", [(12, true), (10, true), (1, true)])
        add("Math", "Product rule", [(1, true), (0, true)])
        add("Chemistry", "Limiting reactants", [(9, true), (7, true), (6, false)])
        add("Biology", "Punnett squares", [])
        return data
    }
}

/// Writes five questions whose key is "a", and grades by it.
private final class StudyServer: PracticeServing, @unchecked Sendable {
    static let skill = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                  objective: "Find what runs out first.")
    private let page: StudyPageSamples.Page
    private var written = 0

    init(_ page: StudyPageSamples.Page) { self.page = page }

    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        if page == .loading { try await Task.sleep(for: .seconds(20)) }
        if page == .failed { throw APIError.connectionLost }
        let items = (0..<request.count).map { _ in
            written += 1
            return PracticeItem(itemToken: "t.\(written)", itemId: "item-\(written)", origin: "practice",
                                responseType: page == .number ? .numeric : .singleChoice,
                                question: "You mix 4 mol H₂ with 1 mol O₂ to make water. Which runs out first?",
                                choices: page == .number ? [] : [CoachChoice(id: "a", label: "O₂"), CoachChoice(id: "b", label: "H₂"),
                                                                 CoachChoice(id: "c", label: "They run out together, at the same moment")],
                                unit: page == .number ? "mol" : nil)
        }
        return PracticeItemsResponse(items: items, short: false)
    }

    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] {
        submissions.map { submission in
            let isRight = submission.response == .choice("a")
            return PracticeGradeResult(submissionId: submission.submissionId, itemId: "item-" + submission.itemToken.dropFirst(2),
                                       origin: "practice", outcome: isRight ? .correct : .incorrect,
                                       reason: isRight ? nil : "wrong_choice", solution: "O₂",
                                       explanation: "4 mol H₂ would need 2 mol O₂, and there is only 1 mol.", eligible: true)
        }
    }

    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int, token: String?,
                          reply: PracticeAnswer?) async throws -> PracticeFeedback? {
        PracticeFeedback(verdict: "You compared the amounts, but not what each needs.",
                         question: "How much O₂ would 4 mol of H₂ need?",
                         choices: [CoachChoice(id: "a", label: "2 mol"), CoachChoice(id: "b", label: "4 mol")],
                         workedExplanation: nil, token: "fb", status: .open, turn: 0)
    }
}
#endif
