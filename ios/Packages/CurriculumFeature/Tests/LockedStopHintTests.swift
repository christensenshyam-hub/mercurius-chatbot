import Testing
@testable import CurriculumFeature

/// Retention audit 2026-12-16, finding 22: a tap on a locked stop says what
/// unlocks it, and VoiceOver reads the same words as the stop's hint.
@Suite("Locked stop hints")
struct LockedStopHintTests {
    private func lesson(_ number: Int) -> Lesson {
        Lesson(id: "u1_l\(number)", number: number, title: "Lesson \(number)", objective: "", starter: "")
    }

    @Test("A locked lesson names the lesson before it")
    func lockedLesson() {
        #expect(PathStopPresentation.lockedLessonHint(previous: lesson(2)) == "Finish Lesson 2 first.")
        #expect(PathStopPresentation.lockedLessonHint(previous: nil) == "Finish the lesson before this one first.")
    }

    @Test("A locked unit test names the one lesson left, or the unit")
    func lockedUnitTest() {
        #expect(PathStopPresentation.lockedUnitTestHint(unitNumber: "01", remaining: [lesson(4)])
                == "Finish Lesson 4 first.")
        #expect(PathStopPresentation.lockedUnitTestHint(unitNumber: "01", remaining: [lesson(3), lesson(4)])
                == "Finish every lesson in Unit 1 first.")
        #expect(PathStopPresentation.lockedUnitTestHint(unitNumber: "02", remaining: [])
                == "Finish every lesson in Unit 2 first.")
    }

    @Test("Every locked lesson on the real path has a lesson before it to name")
    func realPathHints() {
        for unit in CurriculumTrack.deepDive.units + CurriculumTrack.basics.units {
            for (index, lesson) in unit.lessons.enumerated() where index > 0 {
                let hint = PathStopPresentation.lockedLessonHint(previous: unit.lessons[index - 1])
                #expect(hint == "Finish Lesson \(unit.lessons[index - 1].number) first.", "\(lesson.id)")
            }
        }
    }
}
