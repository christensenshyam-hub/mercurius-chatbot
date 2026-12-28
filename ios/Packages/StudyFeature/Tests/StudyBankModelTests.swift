import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

private func tempURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("StudyBankModelTests-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("StudyBank.store")
}

private func practiceAttempt(_ itemId: String, skill: CoachSkill = chemSkill, correct: Bool = true,
                             eligible: Bool = true, submission: String? = nil,
                             source: PracticeLaunch.Source = .tryOnYourOwn) -> PracticeAttempt {
    PracticeAttempt(itemId: itemId, skill: skill, origin: "practice", correct: correct, eligible: eligible,
                    submittedAt: baseDate, launchSource: source, submissionId: submission ?? "sub-\(itemId)",
                    item: PracticeItem(itemToken: "s1.\(itemId)", itemId: itemId, origin: "practice",
                                       responseType: .numeric, question: "How many mol? \(itemId)", unit: "mol"))
}

/// Spec §6: opt-in saving, the one-time invitation, transient results for a
/// student who declines, the individual Save, and erasure with an epoch
/// guard against in-flight requests.
@Suite("StudyBankModel")
@MainActor
struct StudyBankModelTests {

    @Test("The invitation shows until answered; Not now never asks again and saves nothing")
    func invitation() {
        let (bank, prefs) = makeBank(choice: .unset)
        #expect(bank.offersInvitation)
        #expect(!bank.savesTopics)
        bank.recordEncounter(skill: chemSkill, conversationId: UUID(), messageId: UUID())
        #expect(bank.data.isEmpty, "nothing is saved before the student opts in")
        bank.declineSaving()
        #expect(!bank.offersInvitation)
        #expect(prefs.saveChoice == .off && prefs.invitationHandled)
        let again = StudyBankModel(store: InMemoryStudyBankStore(), preferences: prefs)
        #expect(!again.offersInvitation, "a relaunch doesn't ask again")
    }

    @Test("Save topics: the skills of cards the student answered are saved, one encounter per answer")
    func accept() {
        let (bank, _) = makeBank(choice: .unset)
        bank.acceptSaving()
        let message = UUID()
        bank.recordEncounter(skill: chemSkill, conversationId: UUID(), messageId: message)
        bank.recordEncounter(skill: chemSkill, conversationId: UUID(), messageId: message)
        #expect(bank.data.skills.count == 1)
        #expect(bank.data.skills[0].encounterCount == 1)
        #expect(bank.isSaved(skill: chemSkill))
    }

    @Test("Turning saving off keeps what is saved; clearing erases it but keeps the choice")
    func offVersusClear() {
        let (bank, prefs) = makeBank(choice: .on)
        bank.recordEncounter(skill: chemSkill, conversationId: nil, messageId: UUID())
        bank.setSaving(false)
        #expect(bank.hasSavedData)
        bank.recordEncounter(skill: calcSkill, conversationId: nil, messageId: UUID())
        #expect(bank.data.skills.count == 1, "no new saving while off")
        bank.clearSavedTopics()
        #expect(!bank.hasSavedData)
        #expect(prefs.saveChoice == .off)
    }

    @Test("Save for review works after Not now, puts the topic first, and changes no score")
    func individualSave() {
        let (bank, _) = makeBank(choice: .off)
        bank.saveForReview(skill: chemSkill, conversationId: UUID(), messageId: UUID())
        #expect(bank.data.skills.first?.prioritized == true)
        #expect(bank.data.attempts.isEmpty)
        #expect(bank.shelf(for: chemSkill) == .saved, "its practice results are kept")
        #expect(bank.shelf(for: calcSkill) == .transient)
    }

    @Test("Declined: practice results are transient (this run only) and the screen says so")
    func transientResults() throws {
        let (bank, _) = makeBank(store: InMemoryStudyBankStore(), choice: .off)
        let launch = PracticeLaunch(skill: calcSkill, sourceQuestion: nil, source: .study)
        let recorder = bank.practiceResults(for: launch)
        #expect(!recorder.savesResults)
        try recorder.record(practiceAttempt("i1", skill: calcSkill, source: .study))
        #expect(bank.data.isEmpty)
        #expect(bank.transient.attempts.count == 1)
        #expect(ProgressSummary(data: bank.transient).totalIndependent == 1)
    }

    @Test("Practice this with saving on: the skill, its item and the attempt are saved once, linked to the answer")
    func practiceThisSaved() throws {
        let (bank, _) = makeBank(choice: .on)
        let message = UUID()
        let launch = PracticeLaunch(skill: chemSkill, sourceQuestion: "6 mol H₂…", source: .practiceThis,
                                    sourceMessageId: message)
        let recorder = bank.practiceResults(for: launch)
        try recorder.record(practiceAttempt("i1"))
        try recorder.record(practiceAttempt("i1"))
        #expect(bank.data.attempts.count == 1)
        #expect(bank.data.items.first?.sourceMessageId == message)
        #expect(bank.data.items.first?.itemToken == "s1.i1", "only the sealed token, never a key")
        #expect(bank.data.sources.first?.messageId == message)
        // Deleting the chat keeps the attempted work (its link goes).
        bank.forgetSources(conversationId: UUID(), messageIds: [message])
        #expect(bank.data.attempts.count == 1)
        #expect(bank.data.items.first?.invalidated == false)
        #expect(bank.data.items.first?.sourceMessageId == nil, "no link to a deleted message")
        #expect(bank.data.sources.isEmpty)
    }

    @Test("Practice this on a skill saved later, then the chat is deleted: its link goes, unattempted items are invalidated")
    func practiceThisThenDeleteChat() throws {
        let (bank, _) = makeBank(choice: .on)
        let message = UUID()
        let conversation = UUID()
        let launch = PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis,
                                    sourceMessageId: message, sourceConversationId: conversation)
        try bank.practiceResults(for: launch).record(practiceAttempt("i1", correct: false))
        #expect(bank.data.sources.map(\.conversationId) == [conversation], "the chat's id is kept on the link")
        // A cached item from that answer, never answered.
        let skillId = bank.data.skills[0].id
        let unanswered = StudyItem(id: "i2", skillId: skillId, sourceMessageId: message, question: "Q2",
                                   responseType: "numeric", choices: [], unit: nil, itemToken: "t",
                                   origin: "practice", genVersion: 1, createdAt: baseDate)
        try bank.commit(StudyGradedAnswer(
            attempt: StudyAttempt(itemId: "i1", skillId: skillId, submissionId: "again", at: baseDate, correct: true,
                                  isFirst: true, serverEligible: false, origin: "practice"),
            items: [unanswered]), on: .saved, epoch: bank.epoch)
        bank.forgetSources(conversationId: conversation, messageIds: [])
        #expect(bank.data.sources.isEmpty)
        #expect(bank.data.item(id: "i2")?.invalidated == true)
        #expect(bank.data.item(id: "i1")?.invalidated == false, "attempted work is kept")
        #expect(bank.data.items.allSatisfy { $0.sourceMessageId == nil })

        // Saving off: results on the transient shelf are cleaned up too.
        let (declined, _) = makeBank(choice: .off)
        let other = UUID()
        try declined.practiceResults(for: PracticeLaunch(skill: calcSkill, sourceQuestion: nil, source: .practiceThis,
                                                     sourceMessageId: other, sourceConversationId: UUID()))
            .record(practiceAttempt("j1", skill: calcSkill))
        #expect(declined.transient.sources.count == 1)
        declined.forgetSources(conversationId: UUID(), messageIds: [other])
        #expect(declined.transient.sources.isEmpty)
        #expect(declined.transient.items.first?.sourceMessageId == nil)
    }

    @Test("An unsaved chat skill with only a link is pruned when its chat is deleted")
    func orphanPruned() {
        let (bank, _) = makeBank(choice: .on)
        let message = UUID()
        bank.recordEncounter(skill: chemSkill, conversationId: nil, messageId: message)
        #expect(bank.data.skills.count == 1)
        bank.forgetSources(conversationId: UUID(), messageIds: [message])
        #expect(bank.data.skills.isEmpty, "linked by message id even without the chat's id")
    }

    @Test("Merc was wrong after a Practice-this miss: the attempt no longer counts anywhere")
    func mercWasWrongInvalidatesAttempted() throws {
        let (bank, _) = makeBank(choice: .on)
        let message = UUID()
        let launch = PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .practiceThis,
                                    sourceMessageId: message, sourceConversationId: UUID())
        try bank.practiceResults(for: launch).record(practiceAttempt("i1", correct: false))
        #expect(ProgressSummary(data: bank.data).totalIndependent == 1)
        bank.invalidateDerived(messageId: message)
        #expect(bank.data.item(id: "i1")?.invalidated == true)
        #expect(ProgressSummary(data: bank.data).totalIndependent == 0, "0 independent attempts")
        #expect(Eligibility.independentAttempts(in: bank.data).isEmpty)
        #expect(bank.data.sources.isEmpty)
        #expect(bank.data.attempts.count == 1, "kept as history, counted for nothing")
    }

    @Test("A report excludes the item from scores; recorded later, it still counts for nothing")
    func reported() throws {
        let (bank, _) = makeBank(choice: .on)
        let recorder = bank.practiceResults(for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .study))
        try recorder.record(practiceAttempt("i1", correct: false))
        recorder.exclude(itemId: "i1")
        #expect(ProgressSummary(data: bank.data).totalIndependent == 0)
    }

    @Test("Delete my data: an in-flight result that lands after the erase records nothing")
    func epochGuard() throws {
        let (bank, prefs) = makeBank(choice: .on)
        let recorder = bank.practiceResults(for: PracticeLaunch(skill: chemSkill, sourceQuestion: nil, source: .study))
        try recorder.record(practiceAttempt("i1"))
        #expect(bank.hasSavedData)
        bank.beginErase()
        bank.eraseAll()
        try recorder.record(practiceAttempt("i2"))
        #expect(bank.data.isEmpty)
        #expect(bank.transient.isEmpty)
        #expect(prefs.saveChoice == .unset)
        #expect(bank.offersInvitation, "a new learner is asked once again")
        // A session's writes carry the epoch too.
        bank.saveSession(StudySession(kind: .test, title: "T", scope: StudyScope(), feedback: false,
                                      requestedCount: 1, itemOrder: ["x"], createdAt: baseDate),
                         on: .saved, epoch: 0)
        #expect(bank.data.sessions.isEmpty)
    }

    @Test("Saved topics survive a relaunch; a deleted chat takes only what it alone supported")
    func relaunch() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let suite = "study.relaunch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let conv = UUID()
        do {
            let bank = StudyBankModel(store: try SwiftDataStudyBankStore(url: url),
                                      preferences: StudyPreferences(defaults: defaults))
            bank.acceptSaving()
            bank.recordEncounter(skill: chemSkill, conversationId: conv, messageId: UUID())
            bank.recordEncounter(skill: calcSkill, conversationId: UUID(), messageId: UUID())
            try bank.practiceResults(for: PracticeLaunch(skill: calcSkill, sourceQuestion: nil, source: .study))
                .record(practiceAttempt("i1", skill: calcSkill))
        }
        let reopened = StudyBankModel(store: try SwiftDataStudyBankStore(url: url),
                                      preferences: StudyPreferences(defaults: defaults))
        #expect(reopened.savesTopics)
        #expect(reopened.data.skills.count == 2)
        #expect(reopened.data.attempts.count == 1)
        reopened.forgetSources(conversationId: conv, messageIds: [])
        #expect(reopened.data.skills.map(\.skill) == ["Chain rule"])
        let third = StudyBankModel(store: try SwiftDataStudyBankStore(url: url),
                                   preferences: StudyPreferences(defaults: defaults))
        #expect(third.data.skills.map(\.skill) == ["Chain rule"])
    }
}

@Suite("Topic parsing and copy")
struct TopicAndCopyTests {
    @Test("\"AP Chemistry, limiting reactants\" starts at once, with no invented details")
    func parse() {
        let skill = TopicParser.parse("AP Chemistry, limiting reactants")
        #expect(skill?.subject == "AP Chemistry")
        #expect(skill?.skill == "Limiting reactants")
        #expect(skill?.topic == "")
        #expect(TopicParser.parse("chemistry limiting reactants")?.subject == "Chemistry")
        #expect(TopicParser.parse("chemistry limiting reactants")?.skill == "Limiting reactants")
        #expect(TopicParser.parse("apush: reconstruction")?.subject == "AP US History")
        #expect(TopicParser.parse("photosynthesis")?.subject == "Photosynthesis")
        #expect(TopicParser.parse("photosynthesis")?.skill == "")
        #expect(TopicParser.parse("  ") == nil)
        #expect(TopicParser.parse("?") == nil)
        let long = String(repeating: "a", count: 400)
        #expect((TopicParser.parse(long)?.subject.count ?? 0) <= 120)
    }

    @Test("A typed topic naming a teacher or a school is practiced but never saved")
    func typedTopicPrivacy() {
        for text in ["Mr. Rivera's chemistry quiz", "mr. rivera chemistry", "Chemistry for Ms Okafor",
                     "Lincoln High School chemistry", "my teacher's limiting reactants", "chemistry 3rd period",
                     "email sam.lee@example.org", "call 555-123-4567"] {
            let skill = TopicParser.parse(text)!
            #expect(TopicParser.hasPersonalDetails(skill), "\(text)")
        }
        for text in ["AP Chemistry, limiting reactants", "US History: Reconstruction", "Period 3 elements",
                     "chemistry ms to seconds", "Missed questions on derivatives", "AP Statistics, expected value"] {
            let skill = TopicParser.parse(text)!
            #expect(!TopicParser.hasPersonalDetails(skill), "\(text)")
        }
    }

    @Test("The weekly recap keeps the capitals a subject's name needs")
    func recapCasing() {
        #expect(StudyCopy.weeklyRecap(count: 3, subject: "Chemistry", reviewSize: 5)
                == "You practiced 3 chemistry topics this week. Try a 5-question review.")
        #expect(StudyCopy.weeklyRecap(count: 1, subject: "AI literacy", reviewSize: 5)
                == "You practiced 1 AI literacy topic this week. Try a 5-question review.")
        #expect(StudyCopy.weeklyRecap(count: 2, subject: "English", reviewSize: 5)
                == "You practiced 2 English topics this week. Try a 5-question review.")
    }

    @Test("Starter topics are original, labelled and free of exam claims")
    func starters() {
        #expect(StarterTopics.all.count >= 6)
        let courses = Set(StarterTopics.all.map(\.course))
        for course in ["AP Calculus", "Chemistry", "Psychology", "US History", "Biology", "Human Geography"] {
            #expect(courses.contains(course))
        }
        let text = StarterTopics.all.map { "\($0.skill.topic) \($0.skill.skill) \($0.skill.objective)" }.joined()
        for banned in ["Unit ", "College Board", "official", "exam score", "predict your"] {
            #expect(!text.contains(banned))
        }
        #expect(StudyCopy.startersNote.contains("Not official exam content"))
        #expect(StudyCopy.savingExplainer.contains("your question (for a photo, Merc's answer to it as well)"))
    }

    @Test("Copy uses real values and singular/plural wording")
    func plurals() {
        #expect(StudyCopy.missedReason(missed: 2, of: 4) == "You missed 2 of your last 4 questions.")
        #expect(StudyCopy.missedReason(missed: 1, of: 1) == "You missed 1 of your last 1 question.")
        #expect(StudyCopy.weeklyRecap(count: 1, subject: nil, reviewSize: 5)
                == "You practiced 1 topic this week. Try a 5-question review.")
        #expect(StudyCopy.shortSession(got: 3, asked: 5)
                == "Merc could write 3 of 5 questions it could check, so this session is shorter.")
        #expect(StudyCopy.loading(count: 1) == "Writing 1 fresh question…")
        #expect(StudyCopy.skillCount(1) == "1 skill")
    }
}

private let starterJSON = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/StudyFeature/Tests
    .deletingLastPathComponent()   // …/Packages/StudyFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root
    .appendingPathComponent("docs/spec-r2/starter-topics.json")

@Suite("Starter topics match the server's copy")
struct StarterTopicsContractTests {
    private struct File: Decodable {
        struct Course: Decodable {
            let title: String
            let topics: [Topic]
        }
        struct Topic: Decodable {
            let skill: Skill
        }
        struct Skill: Decodable {
            let subject: String
            let topic: String
            let skill: String
            let objective: String
        }
        let notice: String
        let courses: [Course]
    }

    @Test("docs/spec-r2/starter-topics.json lists the same topics, in order, with the same notice",
          .enabled(if: FileManager.default.fileExists(atPath: starterJSON.path)))
    func mirror() throws {
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: starterJSON))
        let server = file.courses.flatMap { course in course.topics.map { (course.title, $0.skill) } }
        #expect(server.count == StarterTopics.all.count)
        for (app, (course, skill)) in zip(StarterTopics.all, server) {
            #expect(app.course == course)
            #expect(app.skill == CoachSkill(subject: skill.subject, topic: skill.topic, skill: skill.skill,
                                            objective: skill.objective))
        }
        #expect(file.notice == StudyCopy.startersNote)
    }
}
