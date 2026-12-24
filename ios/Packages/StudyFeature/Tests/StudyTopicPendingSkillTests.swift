import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

// 2026-12-20 bug: with the real model, "Choose a topic" → "Biology, cell
// organelles" → Start 5 questions failed (the model took too long), yet
// "Biology · Cell organelles" was already in Saved subjects and Progress.
// Since R2 fixes pass 1 a topic's new skill is saved only with the first
// graded answer: not by asking for questions, not by getting them.

private let organelles = CoachSkill(subject: "Biology", topic: "Cells", skill: "Cell organelles",
                                    objective: "Match an organelle to its job in the cell.")
private let tookTooLong = PracticeError.timedOut(message: "That took too long. Try again.")

@MainActor
private func launcher(_ bank: StudyBankModel, _ service: PracticeServing) -> StudyLauncher {
    StudyLauncher(bank: bank, service: service, reporting: nil, sessionIdProvider: { "session-topic" },
                  isAvailable: { true })
}

@Suite("Choose a topic: the subject is saved with the first answer, never before it")
@MainActor
struct StudyTopicPendingSkillTests {

    @Test("A set that times out saves nothing; questions arriving save nothing; the first graded answer saves it all",
          arguments: [true, false])
    func savedWithTheFirstAnswer(plan: Bool) async throws {
        let (bank, _) = makeBank()
        let service: FakePracticeService = plan ? FakePlanService() : FakePracticeService()
        service.itemsError = tookTooLong
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(model.phase == .failed(reason: "That took too long. Try again.", retryable: true))
        #expect(bank.data.isEmpty && bank.transient.isEmpty)
        #expect(bank.unfinishedSessions.isEmpty)

        service.itemsError = nil
        await model.retryLoad()
        #expect(model.phase == .ready)
        #expect(bank.data.isEmpty, "five questions on screen, none answered: no subject, no item, no session")
        #expect(bank.unfinishedSessions.count == 1)

        model.select(choiceId: "a")
        await model.submit()
        let saved = try #require(bank.data.skills.first)
        #expect(bank.data.skills.count == 1)
        #expect(saved.skill == "Cell organelles" && saved.origin == .topic)
        #expect(model.entries.count == 5 && model.entries.allSatisfy { $0.skillId == saved.id })
        #expect(bank.data.items.count == 5 && bank.data.items.allSatisfy { $0.skillId == saved.id })
        #expect(bank.data.attempts.map(\.skillId) == [saved.id], "results land on the saved subject")
        #expect(bank.data.sessions.first?.itemOrder.count == 5)
        #expect(bank.unfinishedSessions.count == 1, "one set, not one in the bank and one beside it")
    }

    @Test("Nothing valid at all: no subject either")
    func invalidSavesNothing() async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        service.failingSubjects = ["Biology"]
        let study = launcher(bank, service)
        study.startTopic(organelles, origin: .starter)
        await study.activeSession?.model.start()
        #expect(bank.data.isEmpty)
    }

    @Test("Saving off: the topic goes to this run's shelf, and only when it is answered")
    func transientShelf() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, _) = makeBank(store: store, choice: .off)
        let study = launcher(bank, FakePlanService())
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        #expect(bank.transient.isEmpty && bank.data.isEmpty)
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.transient.skills.count == 1 && bank.data.isEmpty)
        #expect(store.load().isEmpty && store.loadPending().isEmpty, "nothing on the device")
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

    @Test("The same skill saved while the set was open: the slots move to it, no duplicate subject")
    func savedMeanwhile() async throws {
        let (bank, _) = makeBank()
        let study = launcher(bank, FakePlanService())
        study.startTopic(organelles, origin: .topic)
        let model = try #require(study.activeSession?.model)
        let other = try #require(bank.ensureSkill(organelles, on: .saved, origin: .chat))
        #expect(model.entries.allSatisfy { $0.skillId != other })
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.skills.map(\.id) == [other])
        #expect(model.entries.allSatisfy { $0.skillId == other })
        #expect(!model.session.scope.skillIds.isEmpty && model.session.scope.skillIds.allSatisfy { $0 == other })
        #expect(bank.data.items.count == 5 && bank.data.items.allSatisfy { $0.skillId == other })
        model.advance()
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.attempts.map(\.skillId) == [other, other])
    }

    @Test("A course's own name still reaches the server; it is filed under its subject")
    func courseIsFiled() async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let study = launcher(bank, service)
        let chainRule = try #require(StarterTopics.all.first { $0.skill.skill == "Chain rule" })
        study.startTopic(chainRule.skill, origin: .starter)
        let model = try #require(study.activeSession?.model)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
        #expect(bank.data.skills.map(\.subject) == ["Math"])
        // The same topic under another name is the same skill.
        study.startTopic(CoachSkill(subject: "Calculus", topic: "Derivatives", skill: "Chain rule", objective: ""),
                         origin: .topic)
        #expect(study.activeSession?.model.entries.first?.skillId == bank.data.skills.first?.id)
        study.startQuickReview()
        await study.activeSession?.model.start()
        #expect(service.planRequests.last?.plan.first?.skill.subject == "AP Calculus")
    }

    // MARK: One topic, one row: a card names subject, topic and skill; a typed
    // topic is shorter.

    /// Types `text` in "Choose a topic" and answers one question.
    private func practice(_ text: String, _ bank: StudyBankModel, _ service: PracticeServing) async throws {
        let study = launcher(bank, service)
        study.startTopic(try #require(TopicParser.parse(text)), origin: .topic)
        let model = try #require(study.activeSession?.model)
        await model.start()
        model.select(choiceId: "a")
        await model.submit()
    }

    private static let limiting = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                             objective: "Find the yield from two amounts.")
    private static let light = CoachSkill(subject: "Biology", topic: "Photosynthesis", skill: "Light reactions",
                                          objective: "Say what the light reactions make.")

    @Test("A card's topic, typed or carded first, is one row with all its attempts", arguments: [
        ("AP Chemistry, limiting reactants", limiting), ("Chemistry, Limiting Reactants", limiting),
        ("limiting reactants", limiting), ("Photosynthesis", light), ("Biology: light reactions", light),
    ], [true, false])
    func typedAndCarded(_ topic: (typed: String, card: CoachSkill), cardFirst: Bool) async throws {
        let (bank, _) = makeBank()
        let service = FakePlanService()
        let card = { bank.recordEncounter(skill: topic.card, conversationId: UUID(), messageId: UUID()) }
        if cardFirst { card() }
        try await practice(topic.typed, bank, service)
        if !cardFirst { card() }
        try await practice(topic.typed, bank, service)
        let row = try #require(bank.data.skills.first)
        #expect(bank.data.skills.count == 1)
        #expect(row.subject == topic.card.subject && row.topic == topic.card.topic && row.skill == topic.card.skill)
        #expect(row.payload.subject.hasSuffix(topic.card.subject), "never the typed phrase as the course")
        #expect(bank.data.attempts.count == 2 && bank.data.attempts.allSatisfy { $0.skillId == row.id })
        #expect(row.encounterCount == 1)
        #expect(service.planRequests.last?.plan.first?.avoid?.isEmpty == false, "questions already asked on it don't come back")
    }

    @Test("Removing the row also removes waiting practice on its short name")
    func removedWithItsShortName() async throws {
        let (bank, _) = makeBank()
        let study = launcher(bank, FakePlanService())
        study.startTopic(try #require(TopicParser.parse("Chemistry, limiting reactants")), origin: .topic)
        await study.activeSession?.model.start()
        #expect(bank.unfinishedSessions.count == 1)
        bank.recordEncounter(skill: Self.limiting, conversationId: UUID(), messageId: UUID())
        bank.removeSkill(id: try #require(bank.data.skills.first?.id))
        #expect(bank.unfinishedSessions.isEmpty && bank.data.skills.isEmpty)
    }
}
