import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// R2 fixes pass 1, section 3 item 5: write data only after success.
// - a practice request killed mid-generation changes nothing saved;
// - an unanswered set can be picked up again from outside the bank;
// - an answer is saved whole or not at all, and a refused write is said out
//   loud and can be tried again.

/// A practice server that takes the request and never finishes the answer:
/// some bytes, then either silence (until the app gives up) or a dropped
/// connection.
private final class HangingPracticeProtocol: URLProtocol, @unchecked Sendable {
    static let host = "killed-practice.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var started: [String] = []
    nonisolated(unsafe) private static var stopped = 0
    nonisolated(unsafe) private static var drops = false

    static var startedPaths: [String] { lock.withLock { started } }
    static var stops: Int { lock.withLock { stopped } }
    static func reset(drops: Bool) { lock.withLock { started = []; stopped = 0; self.drops = drops } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { Self.lock.withLock { Self.stopped += 1 } }

    override func startLoading() {
        guard let url = request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"items":[{"planIndex":0,"itemId":"#.utf8))
        let drop = Self.lock.withLock { () -> Bool in
            Self.started.append(url.path)
            return Self.drops
        }
        if drop { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
    }
}

@Suite("Saving: a practice request killed mid-generation", .serialized)
@MainActor
struct KilledPracticeTests {
    enum Start: String, CaseIterable, Sendable { case newTopic, knownTopic, quickReview }

    /// A bank on disk with a topic, a graded answer and a session in it.
    private func usedBank(_ url: URL) async throws -> StudyBankModel {
        let (bank, _) = makeBank(store: try SwiftDataStudyBankStore(url: url))
        bank.recordEncounter(skill: calcSkill, conversationId: UUID(), messageId: UUID())
        let study = StudyLauncher(bank: bank, service: FakePlanService(), reporting: nil,
                                  sessionIdProvider: { "s" }, isAvailable: { true })
        study.startTopic(chemSkill, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        model.finish()
        #expect(bank.data.skills.count == 2 && bank.data.attempts.count == 1)
        #expect(bank.data.items.count == 5 && bank.data.sessions.count == 1)
        return bank
    }

    @Test("Saved topics, items, attempts and sessions are exactly as before, in memory and on disk",
          arguments: Start.allCases, [true, false])
    func nothingChanges(start: Start, connectionDrops: Bool) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KilledPractice-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let bank = try await usedBank(url)
        let before = bank.data
        let progress = ProgressSummary(data: before)
        #expect(try SwiftDataStudyBankStore(url: url).load() == before)

        HangingPracticeProtocol.reset(drops: connectionDrops)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HangingPracticeProtocol.self]
        let api = APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(HangingPracticeProtocol.host)")!),
                            sessionIdentity: SessionIdentity(), sessionConfiguration: config, pathSatisfied: { true })
        let study = StudyLauncher(bank: bank, service: api, reporting: nil, sessionIdProvider: { "s" },
                                  isAvailable: { true })
        switch start {
        case .newTopic: study.startTopic(bioSkill, origin: .topic)
        case .knownTopic: study.startTopic(chemSkill, origin: .topic)
        case .quickReview: study.startQuickReview()
        }
        let model = try #require(study.activeSession?.model)
        let loading = Task { await model.start() }
        await until({ !HangingPracticeProtocol.startedPaths.isEmpty }, "the request to reach the server")
        if !connectionDrops { loading.cancel() }   // the student closes the sheet
        await loading.value

        #expect(model.states.isEmpty)
        #expect(bank.data == before)
        #expect(bank.transient.isEmpty)
        #expect(ProgressSummary(data: bank.data) == progress)
        #expect(bank.unfinishedSessions.isEmpty)
        let reopened = try SwiftDataStudyBankStore(url: url)
        #expect(reopened.load() == before)
        #expect(reopened.loadPending().isEmpty)
    }
}

@Suite("Saving: a set nobody has answered yet")
@MainActor
struct UnansweredSetTests {

    private func start(_ bank: StudyBankModel, _ service: PracticeServing = FakePlanService(),
                       feedback: Bool = true) async throws -> StudySessionModel {
        let study = StudyLauncher(bank: bank, service: service, reporting: nil, sessionIdProvider: { "s" },
                                  isAvailable: { true })
        study.startTopic(bioSkill, origin: .topic, feedback: feedback)
        let model = try #require(study.activeSession?.model)
        await model.start()
        return model
    }

    @Test("It resumes after a relaunch, and its first answer then saves the topic, the questions and the session")
    func resumes() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let service = FakePlanService()
        let first = try await start(bank, service)
        #expect(store.saves == 0, "the bank was never written")
        #expect(ProgressSummary(data: bank.data).groups.isEmpty)

        let relaunched = StudyBankModel(store: store, preferences: prefs)
        #expect(relaunched.data.isEmpty)
        let (session, shelf) = try #require(relaunched.unfinishedSessions.first)
        #expect(session.id == first.session.id && shelf == .saved)
        let study = StudyLauncher(bank: relaunched, service: service, reporting: nil, sessionIdProvider: { "s" },
                                  isAvailable: { true })
        study.resume(session, shelf: shelf)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(model.phase == .ready && model.index == 0)
        #expect(model.states.map(\.item) == first.states.map(\.item))
        #expect(service.planRequests.count == 1, "no question is written twice")
        model.select(choiceId: "b")
        await model.submit()
        #expect(store.saves == 1, "one write for the whole answer")
        #expect(relaunched.data.skills.map(\.skill) == ["Punnett squares"])
        #expect(relaunched.data.items.count == 5 && relaunched.data.attempts.count == 1)
        #expect(store.loadPending().isEmpty, "all of it is in the bank now")
    }

    @Test("Its questions still count as seen: the next set never repeats them")
    func avoided() async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let first = try await start(bank, service)
        _ = try await start(bank, service)
        #expect(Set(service.planRequests[1].plan[0].avoid ?? []) == Set(first.states.map(\.item.question)))
    }

    @Test("Clear saved topics and Delete my data remove it; one still loading then keeps nothing")
    func erased() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, _) = makeBank(store: store)
        let model = try await start(bank)
        #expect(bank.hasSavedData && store.loadPending().count == 1, "so Settings offers to clear it")
        bank.clearSavedTopics()
        #expect(bank.unfinishedSessions.isEmpty && store.loadPending().isEmpty && !bank.hasSavedData)
        model.select(choiceId: "a")   // the old screen is still up
        await model.submit()
        #expect(bank.data.isEmpty && bank.unfinishedSessions.isEmpty && store.loadPending().isEmpty)

        _ = try await start(bank)
        bank.beginErase()
        bank.eraseAll()
        #expect(store.loadPending().isEmpty)
    }

    @Test("Discard, a finished set and one too old to check are not offered again")
    func goesAway() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let model = try await start(bank)
        bank.removeSession(id: model.session.id)
        #expect(store.loadPending().isEmpty)
        // A test handed in blank: nothing to count, nothing to save.
        let blank = try await start(bank, feedback: false)
        await blank.submitTest()
        blank.finish()
        #expect(bank.data.isEmpty && store.loadPending().isEmpty)

        _ = try await start(bank)
        var old = store.loadPending()
        old[0].session.createdAt = Date().addingTimeInterval(-PendingPracticeSet.maxAge - 60)
        store.savePending(old)
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
    }

    @Test("Saving turned off before the first answer: the topic isn't saved, on screen or picked up again")
    func savingTurnedOff() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let model = try await start(bank)
        bank.setSaving(false)
        #expect(store.loadPending().isEmpty)
        #expect(bank.unfinishedSessions.map(\.1) == [.transient], "still there for this run")
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.isEmpty && store.load().isEmpty && store.loadPending().isEmpty)
        #expect(model.shelf == .transient && bank.transient.attempts.count == 1)
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
    }

    @Test("A deleted chat takes a waiting set on its topic with it")
    func deletedChat() async throws {
        let (bank, _) = makeBank()
        let chat = UUID()
        bank.recordEncounter(skill: bioSkill, conversationId: chat, messageId: UUID())
        _ = try await start(bank)
        #expect(bank.unfinishedSessions.count == 1)
        bank.forgetSources(conversationId: chat, messageIds: [])
        #expect(bank.data.isEmpty && bank.unfinishedSessions.isEmpty)
    }

    @Test("Removing its topic takes its questions with it; a merged topic takes them along")
    func followsTheTopic() async throws {
        let (bank, _) = makeBank()
        let bio = try #require(bank.ensureSkill(bioSkill, on: .saved, origin: .topic))
        let chem = try #require(bank.ensureSkill(chemSkill, on: .saved, origin: .topic))
        _ = try await start(bank)
        bank.editSkill(id: bio, subject: chemSkill.subject, topic: chemSkill.topic, skill: chemSkill.skill)
        let waiting = try #require(bank.unfinishedSessions.first?.0)
        #expect(bank.pendingSet(id: waiting.id, on: .saved)?.items.allSatisfy { $0.skillId == chem } == true)
        bank.removeSkill(id: chem)
        #expect(bank.unfinishedSessions.isEmpty)
    }
}

@Suite("Saving: a write the device refuses")
@MainActor
struct RefusedWriteTests {

    private func launcher(_ bank: StudyBankModel, _ service: PracticeServing) -> StudyLauncher {
        StudyLauncher(bank: bank, service: service, reporting: nil, sessionIdProvider: { "s" }, isAvailable: { true })
    }

    @Test("A graded answer is all or nothing: refused, it changes nothing and says so; tried again, it is saved once")
    func answerIsAtomic() async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        let service = FakePlanService()
        let study = launcher(bank, service)
        study.startTopic(bioSkill, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        store.refuses = true
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.result?.outcome == .correct, "the student still sees the grade")
        #expect(model.saveFailed)
        #expect(bank.data.isEmpty && store.load().isEmpty, "no skill without its attempt, in memory either")
        #expect(model.canAdvance, "nothing on screen is blocked")

        model.retrySave()
        #expect(model.saveFailed && bank.data.isEmpty)
        // The next answer brings the first one with it.
        model.advance()
        store.refuses = false
        model.select(choiceId: "b")
        await model.submit()
        #expect(!model.saveFailed)
        #expect(store.load() == bank.data)
        #expect(bank.data.skills.count == 1 && bank.data.attempts.count == 2 && bank.data.items.count == 5)
        #expect(bank.data.attempts.map(\.correct) == [true, false])
        #expect(bank.data.sessions.first?.outcomes.count == 2)
        let saved = bank.data
        model.retrySave()
        #expect(bank.data.attempts == saved.attempts && bank.data.skills == saved.skills)
    }

    @Test("Closed with an answer unsaved: picking the set up checks the same submission again and saves it")
    func recoveredOnResume() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let service = FakePlanService()
        let study = launcher(bank, service)
        study.startTopic(bioSkill, origin: .topic, count: 1)
        let model = try #require(study.activeSession?.model)
        await model.start()
        model.select(choiceId: "b")
        service.failGrades = true
        await model.submit()          // the submission is kept with the set
        service.failGrades = false
        store.refuses = true
        await model.submit()
        model.advance()
        model.finish()
        #expect(model.saveFailed)
        store.refuses = false

        let relaunched = StudyBankModel(store: store, preferences: prefs)
        let (session, shelf) = try #require(relaunched.unfinishedSessions.first)
        let again = launcher(relaunched, service)
        again.resume(session, shelf: shelf)
        let resumed = try #require(again.activeSession?.model)
        await resumed.start()
        #expect(resumed.current?.selectedChoiceId == "b")
        await resumed.submit()
        #expect(service.gradeCalls.last?.first?.submissionId == service.gradeCalls.first?.first?.submissionId)
        #expect(relaunched.data.attempts.count == 1)
        #expect(ProgressSummary(data: relaunched.data).totalIndependent == 1)
    }

    @Test("The practice sheet: the same, for one question")
    func practiceSheet() async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        let message = UUID()
        let model = launcher(bank, FakePracticeService()).makePracticeModel(
            for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis, sourceMessageId: message))
        await model.start()
        #expect(bank.data.isEmpty)
        store.refuses = true
        model.select(choiceId: "b")
        await model.submit()
        #expect(model.saveFailed && bank.data.isEmpty && store.load().isEmpty)
        // Reported while it waits: it is saved as one that doesn't count.
        await model.report(reason: .wrong)
        store.refuses = false
        model.retrySave()
        #expect(!model.saveFailed)
        #expect(bank.data.skills.count == 1 && bank.data.attempts.count == 1 && bank.data.sources.count == 1)
        #expect(store.saves == 1)
        #expect(ProgressSummary(data: bank.data).totalIndependent == 0)
    }

    @Test("Edits and removals say no and change nothing; an answered card's topic goes again with the next write")
    func otherChanges() throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        let id = try #require(bank.ensureSkill(chemSkill, on: .saved, origin: .topic))
        let before = bank.data
        store.refuses = true
        #expect(!bank.editSkill(id: id, subject: "Physics", topic: "", skill: "Units"))
        #expect(!bank.removeSkill(id: id))
        #expect(!bank.saveForReview(skill: calcSkill, conversationId: nil, messageId: UUID()))
        #expect(!bank.hasUnsavedChanges, "those are the student's to tap again")
        bank.recordEncounter(skill: calcSkill, conversationId: nil, messageId: UUID())
        #expect(bank.data == before && store.load() == before)
        #expect(bank.hasUnsavedChanges)
        bank.retrySaving()
        #expect(bank.hasUnsavedChanges)
        store.refuses = false
        bank.retrySaving()
        #expect(!bank.hasUnsavedChanges)
        #expect(bank.data.skills.map(\.skill) == ["Limiting reactants", "Chain rule"])
        #expect(store.load() == bank.data)
    }

    @Test("An erase the store refuses is finished before anything is read or saved again")
    func eraseIsOwed() throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        bank.ensureSkill(chemSkill, on: .saved, origin: .topic)
        store.refuses = true
        bank.beginErase()
        bank.eraseAll()
        #expect(bank.data.isEmpty)
        #expect(!store.load().isEmpty)
        #expect(StudyBankModel(store: store, preferences: prefs).data.isEmpty, "still refused: not shown")
        store.refuses = false
        #expect(StudyBankModel(store: store, preferences: prefs).data.isEmpty)
        #expect(store.load().isEmpty)
        // A new learner's topic is safe: the erase is not run twice.
        let next = StudyBankModel(store: store, preferences: prefs)
        next.ensureSkill(calcSkill, on: .saved, origin: .topic)
        #expect(StudyBankModel(store: store, preferences: prefs).data.skills.count == 1)
    }

    @Test("Practice from a card whose topic was relabelled counts on that topic, with saving off too")
    func relabelledTopic() async throws {
        let (bank, _) = makeBank(store: RefusingStore())
        let message = UUID()
        bank.recordEncounter(skill: chemSkill, conversationId: nil, messageId: message)
        let id = try #require(bank.data.skills.first?.id)
        bank.editSkill(id: id, subject: "Physics", topic: "", skill: "My name")
        bank.setSaving(false)
        #expect(bank.isSaved(skill: chemSkill, messageId: message) && !bank.isSaved(skill: chemSkill, messageId: UUID()))
        let model = launcher(bank, FakePracticeService()).makePracticeModel(
            for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis, sourceMessageId: message))
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.savesResults && bank.transient.isEmpty)
        #expect(bank.data.skills.map(\.skill) == ["My name"] && bank.data.attempts.map(\.skillId) == [id])
    }

    @Test("Retry missed skills after a refused save: both answers are saved, the second even while the first waited",
          arguments: [true, false])
    func followUpOnUnsavedTopic(recoversBeforeTheTap: Bool) async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic, count: 1)
        let model = try #require(study.activeSession?.model)
        await model.start()
        store.refuses = true
        model.select(choiceId: "b")
        await model.submit()
        model.advance()
        #expect(model.phase == .results && model.saveFailed && bank.data.isEmpty)
        if recoversBeforeTheTap { store.refuses = false }
        model.finish()
        study.startFollowUp(from: model, entries: model.retryPlan, harder: false)
        let next = try #require(study.activeSession?.model)
        #expect(next.id != model.id)
        store.refuses = false
        await next.start()
        next.select(choiceId: "a")
        await next.submit()
        #expect(!next.saveFailed)
        #expect(bank.data.skills.map(\.skill) == ["Punnett squares"])
        #expect(bank.data.attempts.count == (recoversBeforeTheTap ? 2 : 1))
        if !recoversBeforeTheTap {
            #expect(bank.unfinishedSessions.contains { $0.0.id == model.id }, "the first is still there to check")
            model.retrySave()
            #expect(bank.data.attempts.count == 2 && bank.data.skills.count == 1)
        }
        #expect(store.load() == bank.data)
    }

    @Test("An answer whose topic isn't in the bank is saved with it, unless the student removed the topic or merged it")
    func topicNotInTheBank() async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        func session(_ skillId: UUID) async -> StudySessionModel {
            let model = StudySessionModel(kind: .topicPractice, title: "T", scope: StudyScope(skillIds: [skillId]),
                                          feedback: true, entries: [StudyPlanEntry(skillId: skillId, skill: bioSkill)],
                                          shelf: .saved, bank: bank, service: service, reporting: nil,
                                          sessionIdProvider: { "s" })
            await model.start()
            #expect(model.states.count == 1)
            model.select(choiceId: "a")
            return model
        }
        let lost = UUID()
        await session(lost).submit()
        #expect(bank.data.skills.map(\.id) == [lost] && bank.data.attempts.count == 1)

        let merged = await session(lost)
        let chem = try #require(bank.ensureSkill(chemSkill, on: .saved, origin: .topic))
        bank.editSkill(id: lost, subject: chemSkill.subject, topic: chemSkill.topic, skill: chemSkill.skill)
        merged.makeId = { "after the merge" }
        await merged.submit()
        #expect(bank.data.skills.map(\.id) == [chem])
        #expect(bank.data.attempts.contains { $0.submissionId == "after the merge" && $0.skillId == chem })

        let known = try #require(bank.ensureSkill(bioSkill, on: .saved, origin: .topic))
        let removed = await session(known)
        bank.removeSkill(id: known)
        let before = bank.data
        await removed.submit()
        #expect(bank.data == before && !removed.saveFailed)
    }

    @Test("A test with answers in it outlives any number of newer sets nobody answered")
    func answeredTestIsKept() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic, feedback: false)
        let test = try #require(study.activeSession?.model)
        await test.start()
        for i in test.states.indices {
            test.goTo(i)
            test.select(choiceId: "a")
        }
        test.leave()
        var opened: [UUID] = []
        for n in 0..<(PendingPracticeSet.limit + 2) {
            study.startTopic(CoachSkill(subject: "Biology", topic: "Unit \(n)", skill: "", objective: ""), origin: .topic)
            let model = try #require(study.activeSession?.model)
            await model.start()
            model.leave()
            opened.append(model.id)
        }
        let waiting = Set(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.map(\.0.id))
        #expect(waiting == Set([test.id] + opened.suffix(PendingPracticeSet.limit - 1)), "the oldest empty ones go")
        #expect(bank.pendingSet(id: test.id, on: .saved)?.session.responses.count == 5)
    }

    @Test("Closing a set asks first when a checked answer could be written nowhere, on the results too")
    func leavingAsks() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic, count: 1)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(!model.leavingLosesWork)
        store.refuses = true
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.leavingLosesWork)
        model.advance()
        #expect(model.phase == .results && model.leavingLosesWork)
        // Left anyway: Study says so, and its Try again keeps the answer.
        model.finish()
        #expect(bank.hasUnsavedChanges)
        store.refuses = false
        bank.retrySaving()
        #expect(!bank.hasUnsavedChanges)
        let relaunched = StudyBankModel(store: store, preferences: prefs)
        #expect(relaunched.unfinishedSessions.map(\.0.id) == [model.id])
        #expect(relaunched.unfinishedSessions.first?.0.submissionIds.count == 1)
    }

    @Test("A practice sheet closed on a refused answer: Study says so, and the next write takes it along, once")
    func closedPracticeSheet() async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        func answered() async -> PracticeSessionModel {
            let model = launcher(bank, FakePracticeService()).makePracticeModel(
                for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis, sourceMessageId: UUID()))
            await model.start()
            model.select(choiceId: "a")
            await model.submit()
            return model
        }
        store.refuses = true
        let model = await answered()
        model.retrySave()
        model.leave()
        #expect(model.saveFailed && bank.hasUnsavedChanges && bank.data.isEmpty)
        store.refuses = false
        bank.ensureSkill(calcSkill, on: .saved, origin: .topic)
        #expect(!bank.hasUnsavedChanges && bank.data.attempts.count == 1 && bank.data.skills.count == 2)
        #expect(store.load() == bank.data)
        model.retrySave()
        #expect(!model.saveFailed && bank.data.attempts.count == 1)

        // Erased before it could be saved: it never is.
        bank.clearSavedTopics()
        store.refuses = true
        _ = await answered()
        bank.beginErase()
        store.refuses = false
        bank.retrySaving()
        #expect(bank.data.isEmpty && !bank.hasUnsavedChanges)
    }

    @Test("Saving turned off while an answer and a card's topic still wait: neither is saved later")
    func turnedOffWhileOwed() async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        let model = launcher(bank, FakePracticeService()).makePracticeModel(
            for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis, sourceMessageId: UUID()))
        await model.start()
        store.refuses = true
        model.select(choiceId: "a")
        await model.submit()
        bank.recordEncounter(skill: calcSkill, conversationId: nil, messageId: UUID())
        await model.report(reason: .wrong)
        bank.setSaving(false)
        store.refuses = false
        bank.retrySaving()
        model.retrySave()
        #expect(bank.data.isEmpty && store.load().isEmpty && !bank.hasUnsavedChanges && !model.saveFailed)
        #expect(bank.transient.attempts.count == 1 && bank.transient.skills.map(\.skill) == ["Limiting reactants"])
        #expect(ProgressSummary(data: bank.transient).totalIndependent == 0, "reported")
    }

    // Two files: the bank and the practice waiting beside it.
    @Test("Only the waiting practice is refused: a removed topic is gone and says so, also after a relaunch")
    func removedWithOnePending() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let id = try #require(bank.ensureSkill(bioSkill, on: .saved, origin: .topic))
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic)
        await study.activeSession?.model.start()
        #expect(store.loadPending().first?.items.count == 5)
        store.refusesPending = true
        #expect(bank.removeSkill(id: id))
        #expect(bank.data.isEmpty && bank.unfinishedSessions.isEmpty && bank.hasUnsavedChanges)
        #expect(store.loadPending().count == 1, "the file is behind")
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
        store.refusesPending = false
        bank.retrySaving()
        #expect(store.loadPending().isEmpty && !bank.hasUnsavedChanges)
        #expect(bank.removeSkill(id: id), "already gone")
    }

    @Test("Only the waiting practice is refused: a merge and a discard change nothing, and work the next time")
    func mergedAndDiscardedWithOnePending() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let bio = try #require(bank.ensureSkill(bioSkill, on: .saved, origin: .topic))
        let chem = try #require(bank.ensureSkill(chemSkill, on: .saved, origin: .topic))
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        let before = bank.data
        let merge = { bank.editSkill(id: bio, subject: chemSkill.subject, topic: chemSkill.topic, skill: chemSkill.skill) }
        store.refusesPending = true
        #expect(!merge() && !bank.removeSession(id: model.id))
        #expect(bank.data == before && store.load() == before && bank.unfinishedSessions.count == 1)
        store.refusesPending = false
        #expect(merge())
        #expect(store.loadPending().first?.items.allSatisfy { $0.skillId == chem } == true)
        let relaunched = StudyBankModel(store: store, preferences: prefs)
        #expect(relaunched.unfinishedSessions.count == 1)
        #expect(relaunched.removeSession(id: model.id))
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
    }

    @Test("A waiting copy left behind by a set the bank has finished isn't offered again")
    func staleCopy() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        let study = launcher(bank, FakePlanService())
        study.startTopic(bioSkill, origin: .topic, count: 1)
        let model = try #require(study.activeSession?.model)
        await model.start()
        store.refusesPending = true
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        model.finish()
        #expect(!model.saveFailed && !model.leavingLosesWork && store.loadPending().count == 1)
        store.refusesPending = false
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
        #expect(store.loadPending().isEmpty)
    }
}
