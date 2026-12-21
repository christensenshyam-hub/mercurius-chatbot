import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

// 2026-12-20 bug: with the real model, "Choose a topic" → "Biology, cell
// organelles" → Start 5 questions failed (the model took too long), yet
// "Biology · Cell organelles" was already in Saved subjects and Progress:
// the skill was saved before any question was asked for. A topic's new
// skill is now saved only once its questions arrive.

private let organelles = CoachSkill(subject: "Biology", topic: "Cells", skill: "Cell organelles",
                                    objective: "Match an organelle to its job in the cell.")
private let tookTooLong = PracticeError.timedOut(message: "That took too long. Try again.")

@MainActor
private func launcher(_ bank: StudyBankModel, _ service: PracticeServing) -> StudyLauncher {
    StudyLauncher(bank: bank, service: service, reporting: nil, sessionIdProvider: { "session-topic" },
                  isAvailable: { true })
}

@Suite("Choose a topic: the subject is saved with its questions, never by a failed set")
@MainActor
struct StudyTopicPendingSkillTests {

    @Test("A set that times out saves no subject and shows the server's own copy; Retry saves it with its questions",
          arguments: [true, false])
    func timeoutSavesNothing(plan: Bool) async throws {
        let (bank, _) = makeBank()
        let service: FakePracticeService = plan ? FakePlanService() : FakePracticeService()
        service.itemsError = tookTooLong
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(model.phase == .failed(reason: "That took too long. Try again.", retryable: true))
        #expect(bank.data.skills.isEmpty, "no subject in Saved subjects or Progress")
        #expect(bank.transient.skills.isEmpty)
        #expect(bank.data.items.isEmpty && bank.data.sessions.isEmpty)

        service.itemsError = nil
        await model.retryLoad()
        #expect(model.phase == .ready)
        let saved = try #require(bank.data.skills.first)
        #expect(bank.data.skills.count == 1)
        #expect(saved.skill == "Cell organelles" && saved.origin == .topic)
        #expect(model.entries.count == 5 && model.entries.allSatisfy { $0.skillId == saved.id })
        #expect(bank.data.items.count == 5 && bank.data.items.allSatisfy { $0.skillId == saved.id })
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.attempts.map(\.skillId) == [saved.id], "results land on the saved subject")
    }

    @Test("Nothing valid at all: no subject either")
    func invalidSavesNothing() async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        service.failingSubjects = ["Biology"]
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .starter)
        await study.activeSession?.model.start()
        #expect(bank.data.skills.isEmpty)
    }

    @Test("Saving off: the topic goes to this run's shelf only when its questions arrive")
    func transientShelf() async throws {
        let (bank, _) = makeBank(choice: .off)
        let service = FakePlanService()
        service.itemsError = tookTooLong
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(bank.transient.skills.isEmpty && bank.data.skills.isEmpty)
        service.itemsError = nil
        await model.retryLoad()
        #expect(bank.transient.skills.count == 1 && bank.data.skills.isEmpty)
    }

    @Test("A topic already saved keeps its id; a failed set leaves it as it was")
    func existingSkill() async throws {
        let (bank, _) = makeBank()
        let id = try #require(bank.ensureSkill(organelles, on: .saved, origin: .chat))
        let before = bank.data
        let service = FakePlanService()
        service.itemsError = tookTooLong
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        #expect(model.entries.allSatisfy { $0.skillId == id })
        await model.start()
        #expect(bank.data == before)
    }

    @Test("The same skill saved while the set loaded: the slots move to it, no duplicate subject")
    func savedMeanwhile() async throws {
        let (bank, _) = makeBank()
        let study = launcher(bank, FakePlanService())
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        let other = try #require(bank.ensureSkill(organelles, on: .saved, origin: .chat))
        #expect(model.entries.allSatisfy { $0.skillId != other })
        await model.start()
        #expect(model.phase == .ready)
        #expect(bank.data.skills.map(\.id) == [other])
        #expect(model.entries.allSatisfy { $0.skillId == other })
        #expect(!model.session.scope.skillIds.isEmpty && model.session.scope.skillIds.allSatisfy { $0 == other })
        #expect(bank.data.items.count == 5 && bank.data.items.allSatisfy { $0.skillId == other })
    }
}
