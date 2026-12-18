import Foundation

/// Where a passed unit check sends the student: the next unit's first
/// lesson, or the next one they haven't finished. Shown on the result as a
/// caption and the primary button, so a pass leads straight into the next
/// unit instead of ending on "Done".
public struct UnitTestNextStep: Equatable, Sendable {
    public let lessonId: String
    /// The button: "Start Unit 2", or "Continue Unit 2" when part of that
    /// unit is already done.
    public let label: String
    /// "Up next · Unit 2, Lesson 1: Where bias enters AI systems".
    public let caption: String

    public init(lessonId: String, label: String, caption: String) {
        self.lessonId = lessonId
        self.label = label
        self.caption = caption
    }

    /// The lesson `lessonId` names.
    public var lesson: Lesson? {
        MercuriusCurriculum.allLessons.first { $0.id == lessonId }
    }

    /// The step after passing `unitId`'s check: starting from
    /// `MercuriusCurriculum.nextStop(afterUnitTest:)` (the next unit's first
    /// lesson), the first lesson in path order that isn't completed and is
    /// unlocked, walking into later units when one is already done. Nil
    /// after the final unit, for an unknown id, or when every later lesson
    /// is done.
    @MainActor
    public static func nextStep(afterUnitTest unitId: String,
                                progress: CurriculumProgressStore) -> UnitTestNextStep? {
        guard case .lesson(let first)? = MercuriusCurriculum.nextStop(afterUnitTest: unitId),
              let startIndex = MercuriusCurriculum.units.firstIndex(where: { unit in
                  unit.lessons.contains { $0.id == first.id }
              })
        else { return nil }
        for unit in MercuriusCurriculum.units[startIndex...] {
            for lesson in unit.lessons
            where !progress.isCompleted(lesson.id) && progress.isLessonUnlocked(lesson, in: unit) {
                let started = unit.lessons.contains { progress.isCompleted($0.id) }
                return make(lesson: lesson, unit: unit, started: started)
            }
        }
        return nil
    }

    static func make(lesson: Lesson, unit: Unit, started: Bool) -> UnitTestNextStep {
        let number = displayUnit(unit.number)
        return UnitTestNextStep(
            lessonId: lesson.id,
            label: "\(started ? "Continue" : "Start") Unit \(number)",
            caption: "Up next · Unit \(number), Lesson \(lesson.number): \(lesson.title)"
        )
    }

    /// "02" reads as "2".
    static func displayUnit(_ unitNumber: String) -> String {
        Int(unitNumber).map(String.init) ?? unitNumber
    }
}
