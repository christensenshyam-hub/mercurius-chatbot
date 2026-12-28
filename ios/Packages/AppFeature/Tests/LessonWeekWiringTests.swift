import Foundation
import Testing
@testable import AppFeature
import ChatFeature
import CurriculumFeature

/// The iPhone's complete-sheet week row reads the same week as the Mac's card.
@Suite("Lesson week wiring (iPhone)")
@MainActor
struct LessonWeekWiringTests {
    @Test("This week's count and goal, and whether this lesson is in it; the same as the Mac's")
    func lessonWeek() {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let lesson = MercuriusCurriculum.allLessons[0]
        let none = LessonWeekWiring.lessonWeek(lessonId: lesson.id, progress: progress)
        #expect(none.done == 0)
        #expect(!none.includesThisLesson)
        progress.markCompleted(lesson.id)
        let one = LessonWeekWiring.lessonWeek(lessonId: lesson.id, progress: progress)
        #expect(one.done == 1)
        #expect(one.includesThisLesson)
        #if os(macOS)
        #expect(one == MacShellView.lessonWeek(lessonId: lesson.id, progress: progress))
        #endif
        // Another lesson's sheet this week: counted, but not its arc.
        let other = LessonWeekWiring.lessonWeek(lessonId: MercuriusCurriculum.allLessons[1].id, progress: progress)
        #expect(other.done == 1)
        #expect(!other.includesThisLesson)
    }
}
