import Foundation
import Testing
@testable import PersistenceKit

@Suite("ReviewPromptPolicy")
struct ReviewPromptPolicyTests {
    /// Every rule satisfied: the 3rd lesson, a returning launch, no
    /// reminder ask, the lesson closed, never asked before.
    private func clear(
        lessons: Int = 3,
        version: String? = "2.3.3",
        lastAsked: String? = nil,
        firstSession: Bool = false,
        reminderAsked: Bool = false,
        inLesson: Bool = false
    ) -> ReviewPromptPolicy.Context {
        .init(completedLessons: lessons, appVersion: version, lastAskedVersion: lastAsked,
              isFirstSession: firstSession, reminderAskedThisLaunch: reminderAsked, inLesson: inLesson)
    }

    @Test("asks when every rule is met")
    func asks() {
        #expect(ReviewPromptPolicy.decide(clear()) == .ask)
        #expect(ReviewPromptPolicy.decide(clear(lessons: 12, lastAsked: "2.3.2")) == .ask)
    }

    @Test("one or two lessons is too early", arguments: [0, 1, 2])
    func tooFewLessons(lessons: Int) {
        #expect(ReviewPromptPolicy.decide(clear(lessons: lessons)) == .skip(.tooFewLessons))
        #expect(!ReviewPromptPolicy.isEarned(completedLessons: lessons, appVersion: "2.3.3", lastAskedVersion: nil))
    }

    @Test("at most once per app version")
    func oncePerVersion() {
        #expect(ReviewPromptPolicy.decide(clear(lastAsked: "2.3.3")) == .skip(.alreadyAskedThisVersion))
        #expect(!ReviewPromptPolicy.isEarned(completedLessons: 5, appVersion: "2.3.3", lastAskedVersion: "2.3.3"))
        #expect(ReviewPromptPolicy.isEarned(completedLessons: 5, appVersion: "2.4.0", lastAskedVersion: "2.3.3"))
    }

    @Test("no version, no ask")
    func unknownVersion() {
        #expect(ReviewPromptPolicy.decide(clear(version: nil)) == .skip(.unknownVersion))
        #expect(ReviewPromptPolicy.decide(clear(version: "")) == .skip(.unknownVersion))
        #expect(!ReviewPromptPolicy.isEarned(completedLessons: 3, appVersion: nil, lastAskedVersion: nil))
    }

    @Test("never in the first session")
    func firstSession() {
        #expect(ReviewPromptPolicy.decide(clear(firstSession: true)) == .skip(.firstSession))
    }

    @Test("never on a launch that asked about reminders")
    func reminderAsk() {
        #expect(ReviewPromptPolicy.decide(clear(reminderAsked: true)) == .skip(.reminderAskedThisLaunch))
    }

    @Test("never mid-lesson")
    func midLesson() {
        #expect(ReviewPromptPolicy.decide(clear(inLesson: true)) == .skip(.midLesson))
    }

    @MainActor
    @Test("a reminder ask is remembered for the rest of the launch")
    func launchNotesReminderAsk() {
        ReviewPromptLaunch.resetForTesting()
        #expect(!ReviewPromptLaunch.reminderAsked)
        ReviewPromptLaunch.noteReminderAsk()
        #expect(ReviewPromptLaunch.reminderAsked)
        ReviewPromptLaunch.resetForTesting()
    }
}
