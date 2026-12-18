import Testing
import CurriculumFeature

// The lesson views hide the answer after a wrong pick only in these lessons
// (`quizRevealsAnswerOnWrongPick`), so the set must hold the safety lessons
// and nothing from the Deep dive.
@Suite("Safety lessons that keep a missed check's answer hidden")
struct SafetyCheckLessonsTests {

    @Test("A safety lesson is in the set; an ordinary Basics lesson is not")
    func membership() {
        #expect(BasicsCurriculum.safetyLessonIds.contains("b2_l4"))
        #expect(!BasicsCurriculum.safetyLessonIds.contains("b1_l1"))
    }

    @Test("No Deep dive lesson is in the set")
    func deepDiveUnchanged() {
        for lesson in MercuriusCurriculum.allLessons {
            #expect(!BasicsCurriculum.safetyLessonIds.contains(lesson.id))
        }
    }
}
