import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import EngagementFeature
import PersistenceKit

/// Pins which lesson the reminders name: Home's next stop, on the followed
/// track, only once the student has started the path.
@Suite("Reminder next-up")
@MainActor
struct ReminderNextUpTests {

    private func makeStore() -> CurriculumProgressStore {
        CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { Date(timeIntervalSince1970: 1_790_244_000) })
    }

    private var deepUnits: [CurriculumFeature.Unit] { MercuriusCurriculum.units }

    @Test("A student who has only chatted gets the generic copy (no next-up)")
    func justChatIsGeneric() {
        let store = makeStore()
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive) == nil)
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .basics) == nil)
    }

    @Test("Lesson 1 only opened (intro, not started): still the generic copy, as Home says Start")
    func openedOnlyIsGeneric() {
        let store = makeStore()
        store.markOpened(deepUnits[0].lessons[0].id)
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive) == nil)
    }

    @Test("Lesson 1 started: the reminder names it, and it is the lesson a tap opens")
    func startedLessonIsNamed() {
        let store = makeStore()
        let first = deepUnits[0].lessons[0]
        store.markOpened(first.id)
        store.markInProgress(first.id, conversationId: UUID())
        let next = ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive)
        #expect(next == ReminderPlanner.NextUp(lessonId: first.id, name: "Lesson 1.1 — \(first.title)"))
        #expect(next?.lessonId == store.nextLessonId(in: .deepDive))
    }

    @Test("A lesson-player attempt counts as started, as on Home")
    func playerAttemptIsNamed() {
        let store = makeStore()
        let first = deepUnits[0].lessons[0]
        store.markOpened(first.id)
        let next = ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive,
                                                  hasStartedAttempt: { $0 == first.id })
        #expect(next?.lessonId == first.id)
        // Another lesson's attempt doesn't start this one.
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive,
                                               hasStartedAttempt: { $0 == "u2_l1" }) == nil)
    }

    @Test("After finishing lessons, the next one is named with its unit code")
    func namesTheNextLesson() {
        let store = makeStore()
        let unit = deepUnits[1]
        for lesson in deepUnits[0].lessons { store.markCompleted(lesson.id) }
        store.markCompleted(unit.lessons[0].id)
        store.markCompleted(unit.lessons[1].id)
        let next = ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive)
        let expected = store.nextLesson(in: .deepDive)!
        #expect(next?.lessonId == expected.id)
        #expect(next?.lessonId == store.nextLessonId(in: .deepDive))
        #expect(next?.name.hasPrefix("Lesson ") == true)
        // Whatever Home's frontier is (unit 1's check waits), the name is
        // the lesson's own code and title.
        let code = "\(Int(deepUnits.first { $0.lessons.contains(expected) }!.number)!).\(expected.number)"
        #expect(next?.name == "Lesson \(code) — \(expected.title)")
    }

    @Test("Moving past a pending unit check, as Home's main button does")
    func movesPastPendingCheck() {
        let store = makeStore()
        for lesson in deepUnits[0].lessons { store.markCompleted(lesson.id) }
        // Unit 1's check is the frontier; Unit 2's first lesson is open.
        #expect(store.frontier(in: .deepDive) == .unitTest(deepUnits[0]))
        let next = ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive)
        #expect(next?.lessonId == deepUnits[1].lessons[0].id)
        #expect(next?.name == "Lesson 2.1 — \(deepUnits[1].lessons[0].title)")
    }

    @Test("Basics names its own lesson, and says it's Basics")
    func basicsTrack() {
        let store = makeStore()
        let units = BasicsCurriculum.units
        store.markCompleted(units[0].lessons[0].id)
        let next = ReminderPlanner.NextUp.resolve(progress: store, track: .basics)
        let expected = store.nextLesson(in: .basics)!
        #expect(next?.lessonId == expected.id)
        #expect(next?.lessonId == store.nextLessonId(in: .basics))
        #expect(next?.name.hasPrefix("Basics Lesson ") == true)
        #expect(next?.name.hasSuffix(" — \(expected.title)") == true)
        // The Deep dive is not the followed course: its progress is
        // untouched, so it stays generic.
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive) == nil)
    }

    @Test("A finished course names nothing")
    func finishedCourse() {
        let store = makeStore()
        for lesson in CurriculumTrack.basics.allLessons { store.markCompleted(lesson.id) }
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .basics) == nil)
    }

    @Test("A unit check as the only next stop names nothing (it isn't a lesson)")
    func checkOnlyIsGeneric() {
        let store = makeStore()
        for lesson in CurriculumTrack.deepDive.allLessons { store.markCompleted(lesson.id) }
        if case .unitTest = store.frontier(in: .deepDive) {} else {
            Issue.record("expected a pending unit check")
        }
        #expect(ReminderPlanner.NextUp.resolve(progress: store, track: .deepDive) == nil)
    }
}
