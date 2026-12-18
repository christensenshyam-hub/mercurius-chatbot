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
    ///   lesson not started — Home's "Start Lesson 1.1"): a student who chose
    ///   "Just chat" is never told which lesson is "next up".
    ///
    /// Started is Home's rule (`HomeState.resumesNext`): a conversation
    /// exists, or a pilot-player attempt (`hasStartedAttempt`). Opening a
    /// lesson isn't starting it: a fresh lesson opens on its intro, whose
    /// way out leaves it unstarted (AUD-33).
    @MainActor
    static func resolve(progress: CurriculumProgressStore,
                        track: CurriculumTrack,
                        hasStartedAttempt: (String) -> Bool = { _ in false }) -> ReminderPlanner.NextUp? {
        guard case .lesson(let lesson) = HomeState.nextStop(
            in: track, progress: progress, movesPastPendingCheck: true
        ).stop else { return nil }
        let started = progress.totalCompleted(in: track) > 0
            || progress.state(of: lesson.id) == .inProgress
            || hasStartedAttempt(lesson.id)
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
