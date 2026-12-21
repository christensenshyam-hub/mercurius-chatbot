import Testing
@testable import CurriculumFeature

// NOTE: deliberately no `import Foundation` — it exports a `Unit` type that
// collides with CurriculumFeature.Unit.

@MainActor
private func freshProgress() -> CurriculumProgressStore {
    CurriculumProgressStore(preferences: InMemoryPreferenceStore())
}

private func unit(_ id: String) -> Unit {
    MercuriusCurriculum.units.first { $0.id == id }!
}

@Suite("Unit check: the step after a pass")
@MainActor
struct UnitTestNextStepTests {

    @Test("Passing Unit 1 with Unit 2 untouched starts Unit 2 at its first lesson")
    func startsNextUnit() throws {
        let step = try #require(UnitTestNextStep.nextStep(afterUnitTest: "unit_1", progress: freshProgress()))
        let first = unit("unit_2").lessons[0]
        #expect(step.lessonId == first.id)
        #expect(step.lessonId == "u2_l1")
        #expect(step.label == "Start Unit 2")
        #expect(step.caption == "Up next · Unit 2, Lesson 1: \(first.title)")
        #expect(step.lesson == first)
    }

    @Test("A next-unit lesson already done is skipped: u2_l1 done gives u2_l2, to continue")
    func skipsCompleted() throws {
        let progress = freshProgress()
        progress.markCompleted("u2_l1")
        let step = try #require(UnitTestNextStep.nextStep(afterUnitTest: "unit_1", progress: progress))
        #expect(step.lessonId == "u2_l2")
        #expect(step.label == "Continue Unit 2")
        #expect(step.caption.hasPrefix("Up next · Unit 2, Lesson 2: "))
    }

    @Test("A whole next unit done walks on to the unit after it")
    func walksPastFinishedUnit() throws {
        let progress = freshProgress()
        for lesson in unit("unit_2").lessons { progress.markCompleted(lesson.id) }
        let step = try #require(UnitTestNextStep.nextStep(afterUnitTest: "unit_1", progress: progress))
        #expect(step.lessonId == "u3_l1")
        #expect(step.label == "Start Unit 3")
    }

    @Test("Every later lesson done: nowhere to go")
    func nothingRemains() {
        let progress = freshProgress()
        for unit in MercuriusCurriculum.units.dropFirst(6) {
            for lesson in unit.lessons { progress.markCompleted(lesson.id) }
        }
        #expect(UnitTestNextStep.nextStep(afterUnitTest: "unit_6", progress: progress) == nil)
        #expect(UnitTestNextStep.nextStep(afterUnitTest: "unit_5", progress: progress)?.lessonId == "u6_l1")
    }

    @Test("Unit 8 (the last) and an unknown id give no step")
    func lastAndUnknown() {
        let progress = freshProgress()
        #expect(UnitTestNextStep.nextStep(afterUnitTest: "unit_8", progress: progress) == nil)
        #expect(UnitTestNextStep.nextStep(afterUnitTest: "unit_nope", progress: progress) == nil)
        #expect(UnitTestNextStep.nextStep(afterUnitTest: "", progress: progress) == nil)
    }

    @Test("Unit numbers read as people say them: Unit 7, not Unit 07")
    func humanUnitNumbers() throws {
        let step = try #require(UnitTestNextStep.nextStep(afterUnitTest: "unit_6", progress: freshProgress()))
        #expect(step.label == "Start Unit 7")
        #expect(!step.caption.contains("07"))
    }

    @Test("The result offers the step only with a way there and no certificate card")
    func offeredOnlyWithoutAccessory() {
        let step = UnitTestNextStep(lessonId: "u2_l1", label: "Start Unit 2", caption: "c")
        #expect(UnitTestView.offeredNextStep(step, hasOnNext: true, hasMasteryAccessory: false) == step)
        #expect(UnitTestView.offeredNextStep(step, hasOnNext: true, hasMasteryAccessory: true) == nil)
        #expect(UnitTestView.offeredNextStep(step, hasOnNext: false, hasMasteryAccessory: false) == nil)
        #expect(UnitTestView.offeredNextStep(nil, hasOnNext: true, hasMasteryAccessory: false) == nil)
    }

    @Test("The result haptic fires when the result screen opens, not when it closes")
    func resultOpened() {
        #expect(UnitTestView.resultOpened(from: .defense, to: .result))
        #expect(UnitTestView.resultOpened(from: .quiz, to: .result))
        #expect(!UnitTestView.resultOpened(from: .result, to: .quiz))
        #expect(!UnitTestView.resultOpened(from: .defense, to: .support))
    }
}

@Suite("Unit check: the lessons each question tests")
struct UnitTestLessonMapTests {

    @Test("Every unit-check question maps to a lesson of its own unit, and nothing else is mapped")
    func integrity() throws {
        var questionIds: Set<String> = []
        for unit in MercuriusCurriculum.units {
            let test = try #require(MercuriusCurriculum.unitTest(for: unit.id))
            let lessonIds = Set(unit.lessons.map(\.id))
            for question in test.questions {
                questionIds.insert(question.id)
                let lessonId = UnitTestLessonMap.lessonForQuestion[question.id]
                #expect(lessonId != nil, "\(question.id) has no lesson")
                if let lessonId {
                    #expect(lessonIds.contains(lessonId), "\(question.id) → \(lessonId) is outside \(unit.id)")
                }
            }
        }
        #expect(questionIds.count == 40)
        #expect(Set(UnitTestLessonMap.lessonForQuestion.keys) == questionIds)
    }

    @Test("The revisit copy: a short lead, then the lessons as a list (one, two, three, none)")
    func revisitCopy() {
        let lessons = unit("unit_1").lessons
        #expect(UnitTestLessonMap.revisitLead(for: [lessons[2]]) == "Revisit this lesson, then retake the check:")
        #expect(UnitTestLessonMap.revisitItems(for: [lessons[2]])
                == ["Lesson 3: Why AI sounds confident but can be wrong"])
        #expect(UnitTestLessonMap.revisitLead(for: [lessons[0], lessons[2]])
                == "Revisit these lessons, then retake the check:")
        #expect(UnitTestLessonMap.revisitItems(for: [lessons[0], lessons[2]])
                == ["Lesson 1: What happens when you type a prompt",
                    "Lesson 3: Why AI sounds confident but can be wrong"])
        #expect(UnitTestLessonMap.revisitLead(for: Array(lessons.prefix(3)))
                == "Revisit these lessons, then retake the check:")
        #expect(UnitTestLessonMap.revisitItems(for: Array(lessons.prefix(3))).count == 3)
        #expect(UnitTestLessonMap.revisitLead(for: []) == nil)
        #expect(UnitTestLessonMap.revisitItems(for: []).isEmpty)
    }

    @Test("The lead stays short: no lesson titles folded into one run-on sentence")
    func leadStaysShort() {
        for unit in MercuriusCurriculum.units {
            let lead = UnitTestLessonMap.revisitLead(for: unit.lessons)
            #expect(lead.map { !$0.contains("Lesson") } == true)
            #expect(lead.map { $0.count <= 50 } == true)
            for item in UnitTestLessonMap.revisitItems(for: unit.lessons) {
                #expect(!item.contains(" and Lesson"))
                #expect(!item.hasSuffix("."))
            }
        }
    }
}

@Suite("Unit check: lessons to revisit after a failed quiz")
@MainActor
struct UnitTestLessonsToRevisitTests {

    private func model(_ unitId: String) throws -> UnitTestViewModel {
        let checkUnit = unit(unitId)
        let test = try #require(MercuriusCurriculum.unitTest(for: unitId))
        return UnitTestViewModel(unit: checkUnit, test: test, shuffleSeed: 7) { _ in
            UnitTestViewModel.DefenseResult(grade: "A", pass: true, feedback: "")
        }
    }

    /// Answers every question, right except `wrong`.
    private func answer(_ model: UnitTestViewModel, wrong: Set<String>) {
        for question in model.questions {
            let right = question.answerIndex
            let pick = wrong.contains(question.id) ? (right + 1) % question.options.count : right
            model.select(UnitTestViewModel.optionLetter(pick), for: question.id)
        }
        model.submitQuiz()
    }

    @Test("Unit 1, q4 and q5 wrong: only their lesson, once")
    func missedLessons() throws {
        let model = try model("unit_1")
        answer(model, wrong: ["ut1_q4", "ut1_q5"])
        #expect(!model.mcqPassed)
        let expected = ["ut1_q4", "ut1_q5"].compactMap { UnitTestLessonMap.lessonForQuestion[$0] }
        #expect(model.lessonsToRevisit.map(\.id) == unit("unit_1").lessons.map(\.id).filter(Set(expected).contains))
        #expect(model.lessonsToRevisit.map(\.id) == ["u1_l3"])
        #expect(model.quizFailedLine == "Revisit this lesson, then retake the check:")
        #expect(model.quizFailedLessons == ["Lesson 3: Why AI sounds confident but can be wrong"])
    }

    @Test("Missed lessons come in path order, whatever order the questions were missed in")
    func pathOrder() throws {
        let model = try model("unit_1")
        answer(model, wrong: ["ut1_q5", "ut1_q1"])
        #expect(model.lessonsToRevisit.map(\.id) == ["u1_l1", "u1_l3"])
        #expect(model.quizFailedLine == "Revisit these lessons, then retake the check:")
        #expect(model.quizFailedLessons == ["Lesson 1: What happens when you type a prompt",
                                            "Lesson 3: Why AI sounds confident but can be wrong"])
    }

    @Test("A passed quiz, or one not yet submitted, has nothing to revisit")
    func passedOrUnsubmitted() throws {
        let unsubmitted = try model("unit_1")
        #expect(unsubmitted.lessonsToRevisit.isEmpty)

        let passed = try model("unit_1")
        answer(passed, wrong: ["ut1_q4"])
        #expect(passed.mcqPassed)
        #expect(passed.lessonsToRevisit.isEmpty)
        #expect(passed.quizFailedLessons.isEmpty)
    }

    @Test("Nothing maps (an unauthored test): the general line")
    func fallback() {
        let unit = Unit(id: "unit_x", number: "0X", title: "T", summary: "s", lessons: [])
        let test = UnitTest(unitId: "unit_x", questions: [
            UnitTestQuestion(id: "x1", q: "?", options: ["a", "b"], answer: "A", explanation: "e"),
        ], defensePrompt: "d")
        let model = UnitTestViewModel(unit: unit, test: test, shuffleSeed: 1) { _ in
            UnitTestViewModel.DefenseResult(grade: "A", pass: true, feedback: "")
        }
        let wrong = model.questions[0].answerIndex == 0 ? "B" : "A"
        model.select(wrong, for: "x1")
        model.submitQuiz()
        #expect(model.lessonsToRevisit.isEmpty)
        #expect(model.quizFailedLine == "Review the unit's lessons, then retake the test when you're ready.")
        #expect(model.quizFailedLessons.isEmpty)
    }
}
