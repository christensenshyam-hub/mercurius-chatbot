import Foundation
import Testing
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

let chemSkill = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                           objective: "Find product yield from the starting amounts of two reactants.")
let calcSkill = CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                           objective: "Differentiate a composite function.")
let bioSkill = CoachSkill(subject: "Biology", topic: "Genetics", skill: "Punnett squares",
                          objective: "Predict offspring ratios.")
let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

func days(_ n: Double) -> TimeInterval { n * 24 * 3600 }

/// A practice server stand-in: writes items whose key is choice "a" (single
/// choice) and grades by that key, deterministically. Records every call.
class FakePracticeService: PracticeServing, @unchecked Sendable {
    let lock = NSLock()
    private(set) var itemRequests: [PracticeItemsRequest] = []
    private(set) var gradeCalls: [[PracticeSubmission]] = []
    private(set) var feedbackCalls = 0
    /// Results already given, by submission id (the server's dedupe).
    private var graded: [String: PracticeGradeResult] = [:]
    /// Items already graded once (a later submission is not first).
    private var gradedItems: Set<String> = []
    var counter = 0
    /// Skills for which the server writes nothing valid.
    var failingSubjects: Set<String> = []
    /// Fail every grade request (a dropped connection).
    var failGrades = false
    /// Items per request at most (a short result).
    var maxItems = 5
    /// Every items / plan request fails with this (e.g. the server's 504 timeout).
    var itemsError: Error?

    var gradeCallCount: Int { lock.withLock { gradeCalls.count } }
    var itemCallCount: Int { lock.withLock { itemRequests.count } }

    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        let items: [PracticeItem] = try lock.withLock {
            itemRequests.append(request)
            if let itemsError { throw itemsError }
            if failingSubjects.contains(request.skill.subject) { return [] }
            return (0..<min(request.count, maxItems)).map { _ in
                counter += 1
                let id = "item-\(counter)"
                return PracticeItem(itemToken: "s1.\(id)", itemId: id, origin: request.mode.rawValue,
                                    responseType: .singleChoice,
                                    question: "\(request.skill.skill) question \(counter)",
                                    choices: [CoachChoice(id: "a", label: "Right"), CoachChoice(id: "b", label: "Wrong"),
                                              CoachChoice(id: "c", label: "Also wrong")])
            }
        }
        if items.isEmpty { throw PracticeError.invalidResult(message: nil) }
        return PracticeItemsResponse(items: items, short: items.count < request.count)
    }

    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] {
        try lock.withLock {
            gradeCalls.append(submissions)
            if failGrades { throw APIError.connectionLost }
            return submissions.map { submission in
                if let earlier = graded[submission.submissionId] { return earlier }
                let itemId = String(submission.itemToken.dropFirst(3))
                let correct = submission.response == .choice("a")
                let first = !gradedItems.contains(itemId)
                gradedItems.insert(itemId)
                let result = PracticeGradeResult(
                    submissionId: submission.submissionId, itemId: itemId, origin: "practice",
                    outcome: correct ? .correct : .incorrect, reason: correct ? nil : "wrong_choice",
                    solution: "a) Right", explanation: "Because.",
                    eligible: first && !submission.hintsSeen && !submission.revealed)
                graded[submission.submissionId] = result
                return result
            }
        }
    }

    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int, token: String?,
                          reply: PracticeAnswer?) async throws -> PracticeFeedback? {
        lock.withLock { feedbackCalls += 1 }
        return PracticeFeedback(verdict: "Close.", question: "Which part runs out first?",
                                choices: [CoachChoice(id: "a", label: "H₂"), CoachChoice(id: "b", label: "O₂")],
                                workedExplanation: nil, token: "fb", status: .open, turn: 0)
    }
}

@MainActor
func makeBank(store: StudyBankStore? = nil, choice: StudyPreferences.SaveChoice = .on)
    -> (StudyBankModel, StudyPreferences) {
    let suite = "study.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let prefs = StudyPreferences(defaults: defaults)
    if choice != .unset {
        prefs.saveChoice = choice
        prefs.invitationHandled = true
    }
    return (StudyBankModel(store: store ?? InMemoryStudyBankStore(), preferences: prefs), prefs)
}

/// A store the test can make refuse its writes, as a full disk would.
@MainActor
final class RefusingStore: StudyBankStore {
    let inner: StudyBankStore
    var refuses = false
    /// Only the file beside the bank (waiting practice) is refused.
    var refusesPending = false
    private(set) var saves = 0

    init(_ inner: StudyBankStore? = nil) { self.inner = inner ?? InMemoryStudyBankStore() }

    var isPersistent: Bool { true }
    func load() -> StudyBankData { inner.load() }
    func save(_ data: StudyBankData) throws {
        try check()
        try inner.save(data)
        saves += 1
    }
    func loadPending() -> [PendingPracticeSet] { inner.loadPending() }
    func savePending(_ sets: [PendingPracticeSet]) throws {
        try check()
        if refusesPending { throw StudyBankError.saveFailed("refused by the test") }
        try inner.savePending(sets)
    }
    func deleteAll() throws {
        try check()
        try inner.deleteAll()
    }
    private func check() throws {
        if refuses { throw StudyBankError.saveFailed("refused by the test") }
    }
}

@MainActor
func until(_ condition: @MainActor () -> Bool, _ what: String = "condition") async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

/// The same stand-in, also answering Pass 3's plan form (one call, several
/// skills). `planUnsupported`: an older server (400 on `plan`).
final class FakePlanService: FakePracticeService, PracticePlanServing, @unchecked Sendable {
    private(set) var planRequests: [PracticePlanRequest] = []
    var planUnsupported = false

    func practicePlan(_ request: PracticePlanRequest) async throws -> PracticePlanResponse {
        let items: [PracticePlanResponse.Item] = try lock.withLock {
            planRequests.append(request)
            if planUnsupported { throw APIError.invalidRequest(reason: "practice_one_of_skill_or_plan") }
            if let itemsError { throw itemsError }
            var out: [PracticePlanResponse.Item] = []
            for (index, entry) in request.plan.enumerated() where !failingSubjects.contains(entry.skill.subject) {
                for _ in 0..<min(entry.count, maxItems) {
                    counter += 1
                    let id = "item-\(counter)"
                    out.append(PracticePlanResponse.Item(planIndex: index, item: PracticeItem(
                        itemToken: "s1.\(id)", itemId: id, origin: request.mode.rawValue, responseType: .singleChoice,
                        question: "\(entry.skill.skill) question \(counter)",
                        choices: [CoachChoice(id: "a", label: "Right"), CoachChoice(id: "b", label: "Wrong"),
                                  CoachChoice(id: "c", label: "Also wrong")])))
                }
            }
            return out
        }
        if items.isEmpty { throw PracticeError.invalidResult(message: nil) }
        return PracticePlanResponse(items: items, short: false)
    }
}
