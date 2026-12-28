import CurriculumFeature
import EngagementFeature

extension ReminderPlanner.NextUp {

    /// The lesson the reminders name for a student following `track`: Home's
    /// next stop, resolved as the iPhone's Home does (`HomeState.nextStop`,
    /// moving past a pending unit check), so the reminder, Home's main button
    /// and the lesson a tapped reminder opens (`nextLessonId(in:)`) agree.
    ///
    /// Nil — the reminders keep their generic copy — when:
    /// - the course is finished (no next stop),
    /// - the next stop is a unit check rather than a lesson,
    /// - the student hasn't started the path (nothing completed and that
    ///   lesson never opened — Home's "Start Lesson 1"): a student who chose
    ///   "Just chat" is never told which lesson is "next up".
    @MainActor
    static func resolve(progress: CurriculumProgressStore,
                        track: CurriculumTrack) -> ReminderPlanner.NextUp? {
        guard case .lesson(let lesson) = HomeState.nextStop(
            in: track, progress: progress, movesPastPendingCheck: true
        ).stop else { return nil }
        let started = progress.totalCompleted(in: track) > 0
            || progress.lastOpenedLessonId == lesson.id
            || progress.state(of: lesson.id) == .inProgress
        guard started else { return nil }
        return ReminderPlanner.NextUp(lessonId: lesson.id, name: name(of: lesson, in: track))
    }

    /// "Lesson 2.3 — How models learn"; Basics says its name, so its
    /// "Lesson 1.2" isn't read as the Deep dive's ("Basics Lesson 1.2 — …").
    static func name(of lesson: Lesson, in track: CurriculumTrack) -> String {
        let course = track == .basics ? "Basics " : ""
        let code = track.unit(containingLesson: lesson.id)
            .flatMap { Int($0.number) }
            .map { "\($0).\(lesson.number)" } ?? "\(lesson.number)"
        return "\(course)Lesson \(code) — \(lesson.title)"
    }
}
