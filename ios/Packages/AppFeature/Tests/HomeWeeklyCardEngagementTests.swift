import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature

/// Home's weekly-nudge card waits for engagement, not only a finished lesson.
@Suite("Home weekly card: engagement")
@MainActor
struct HomeWeeklyCardEngagementTests {
    private func shows(engaged: Bool) -> Bool {
        ReminderCardStore.shows(weeklyEnabled: false, dailyEnabled: false, handled: false,
                                onboardingComplete: true, hasEngaged: engaged, permission: .notDetermined)
    }

    @Test("Nothing done yet: no engagement, no card")
    func nothingDone() {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let engaged = ReminderCardStore.hasEngaged(progress: progress, hasRecentChat: false)
        #expect(!engaged)
        #expect(!shows(engaged: engaged))
    }

    @Test("A recent chat alone counts")
    func chatOnly() {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let engaged = ReminderCardStore.hasEngaged(progress: progress, hasRecentChat: true)
        #expect(engaged)
        #expect(shows(engaged: engaged))
    }

    @Test("A lesson in progress counts, on either track")
    func inProgress() {
        let deepDive = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        deepDive.markInProgress(MercuriusCurriculum.allLessons[0].id, conversationId: UUID())
        #expect(ReminderCardStore.hasEngaged(progress: deepDive, hasRecentChat: false))
        #expect(shows(engaged: ReminderCardStore.hasEngaged(progress: deepDive, hasRecentChat: false)))

        let basics = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        basics.markInProgress("b1_l1", conversationId: UUID())
        #expect(ReminderCardStore.hasEngaged(progress: basics, hasRecentChat: false))
    }

    @Test("A lesson only opened (no conversation yet) isn't engagement")
    func openedOnly() {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        progress.markOpened(MercuriusCurriculum.allLessons[0].id)
        #expect(!ReminderCardStore.hasEngaged(progress: progress, hasRecentChat: false))
    }

    @Test("A finished lesson still counts, on either track")
    func finished() {
        let deepDive = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        deepDive.markCompleted(MercuriusCurriculum.allLessons[0].id)
        #expect(ReminderCardStore.hasEngaged(progress: deepDive, hasRecentChat: false))
        let basics = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        basics.markCompleted("b1_l1")
        #expect(ReminderCardStore.hasEngaged(progress: basics, hasRecentChat: false))
    }
}
