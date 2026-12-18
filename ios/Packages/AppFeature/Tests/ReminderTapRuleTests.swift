import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import EngagementFeature
import PersistenceKit

/// Pins when a tapped daily reminder may open the next lesson: never for a
/// student who hasn't started the path ("Just chat"), always once they have.
@Suite("Reminder tap rule")
@MainActor
struct ReminderTapRuleTests {

    private func makeStore() -> CurriculumProgressStore {
        CurriculumProgressStore(preferences: InMemoryPreferenceStore(),
                                now: { Date(timeIntervalSince1970: 1_790_244_000) })
    }

    @Test("A chat-only student's daily reminder opens no lesson, on either track")
    func chatOnly() {
        let store = makeStore()
        #expect(store.nextLessonId(in: .deepDive) != nil)
        #expect(!ReminderTapRule.dailyOpensLesson(progress: store, track: .deepDive))
        #expect(!ReminderTapRule.dailyOpensLesson(progress: store, track: .basics))
        // ...so the daily banner carries no link, while the weekly one keeps it.
        let next = store.nextLessonId(in: .deepDive)
        #expect(NotificationScheduler.tapLessonId(family: .daily, nextLessonId: next,
                                                  dailyOpensLesson: false) == nil)
        #expect(NotificationScheduler.tapLessonId(family: .weekly, nextLessonId: next,
                                                  dailyOpensLesson: false) == next)
    }

    @Test("Lesson 1 opened: the path is started")
    func openedFirstLesson() throws {
        let store = makeStore()
        let first = try #require(store.nextLessonId(in: .deepDive))
        store.markOpened(first)
        #expect(ReminderTapRule.dailyOpensLesson(progress: store, track: .deepDive))
    }

    @Test("Lesson 1 in progress: the path is started")
    func inProgressFirstLesson() throws {
        let store = makeStore()
        let first = try #require(store.nextLessonId(in: .basics))
        store.markInProgress(first, conversationId: UUID())
        #expect(ReminderTapRule.dailyOpensLesson(progress: store, track: .basics))
    }

    @Test("A completed lesson starts the path; the daily reminder opens the next one")
    func completedLesson() throws {
        let store = makeStore()
        let first = try #require(store.nextLessonId(in: .deepDive))
        store.markCompleted(first)
        let next = try #require(store.nextLessonId(in: .deepDive))
        #expect(next != first)
        #expect(ReminderTapRule.dailyOpensLesson(progress: store, track: .deepDive))
        #expect(NotificationScheduler.tapLessonId(family: .daily, nextLessonId: next,
                                                  dailyOpensLesson: true) == next)
    }

    @Test("Progress on the other track doesn't start this one")
    func otherTrackDoesNotCount() throws {
        let store = makeStore()
        let basicsFirst = try #require(store.nextLessonId(in: .basics))
        store.markCompleted(basicsFirst)
        #expect(ReminderTapRule.dailyOpensLesson(progress: store, track: .basics))
        #expect(!ReminderTapRule.dailyOpensLesson(progress: store, track: .deepDive))
    }
}
