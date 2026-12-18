import CurriculumFeature
import EngagementFeature

/// Where a tapped daily reminder may take the student.
enum ReminderTapRule {

    /// Whether a tapped DAILY reminder opens the next lesson of `track`
    /// (`NotificationScheduler.dailyOpensLesson`): only once the student has
    /// started that path — a lesson of it completed, or the lesson a tap
    /// would open started.
    ///
    /// Started is Home's rule (`HomeState.resumesNext`, and the reminders'
    /// "Next up" in `ReminderPlanner.NextUp.resolve`): a conversation exists,
    /// or a pilot-player attempt (`hasStartedAttempt`). Opening a lesson
    /// isn't starting it: a fresh lesson opens on its intro, whose way out
    /// leaves it unstarted, and Home still says "Start Lesson 1.1".
    ///
    /// A student who chose "Just chat" earns a streak by chatting, so the
    /// daily reminder (a chat invitation) reaches them too; for them it opens
    /// the app where they left off instead of Lesson 1.
    @MainActor
    static func dailyOpensLesson(progress: CurriculumProgressStore,
                                 track: CurriculumTrack,
                                 hasStartedAttempt: (String) -> Bool = { _ in false }) -> Bool {
        if progress.totalCompleted(in: track) > 0 { return true }
        guard let next = progress.nextLessonId(in: track) else { return false }
        return progress.state(of: next) == .inProgress || hasStartedAttempt(next)
    }
}
