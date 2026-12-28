import Foundation
import ChatFeature
import CurriculumFeature

/// The lesson-complete screen's week row (`NightLessonWeek`) from the
/// weekly plan, for the iPhone's lesson covers (`AppShellView`).
///
/// Same body as `MacShellView.lessonWeek`, which the Mac still calls; the
/// two can become one (follow-up).
enum LessonWeekWiring {
    /// This week's lessons for the complete screen: the weekly plan's count
    /// and goal, and whether this lesson is one of them (first completed
    /// this week), so the ring lights its arc.
    @MainActor
    static func lessonWeek(lessonId: String, progress: CurriculumProgressStore,
                           now: Date = Date(), calendar: Calendar = .current) -> NightLessonWeek {
        let plan = WeeklyPlan.compute(progress: progress, now: now, calendar: calendar)
        return NightLessonWeek(done: plan.done, goal: plan.goal,
                               includesThisLesson: progress.completions(since: plan.weekStart).contains(lessonId))
    }
}
