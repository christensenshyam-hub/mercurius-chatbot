import CurriculumFeature
import EngagementFeature

/// Where a tapped daily reminder may take the student.
enum ReminderTapRule {

    /// Whether a tapped DAILY reminder opens the next lesson of `track`
    /// (`NotificationScheduler.dailyOpensLesson`): only once the student has
    /// started that path — a lesson of it completed, or the lesson a tap
    /// would open already opened or in progress.
    ///
    /// A student who chose "Just chat" earns a streak by chatting, so the
    /// daily reminder (a chat invitation) reaches them too; for them it opens
    /// the app where they left off instead of Lesson 1.
    @MainActor
    static func dailyOpensLesson(progress: CurriculumProgressStore,
                                 track: CurriculumTrack) -> Bool {
        if progress.totalCompleted(in: track) > 0 { return true }
        guard let next = progress.nextLessonId(in: track) else { return false }
        return progress.lastOpenedLessonId == next || progress.state(of: next) == .inProgress
    }
}
