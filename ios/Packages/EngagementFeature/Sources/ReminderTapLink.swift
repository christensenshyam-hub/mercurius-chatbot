import Foundation

extension NotificationScheduler {
    /// The two reminder families a planned request belongs to.
    public enum ReminderFamily: Sendable, Equatable {
        /// The daily streak reminder: rotation lines and the defense line.
        case daily
        /// The Sunday + Wednesday nudges.
        case weekly
    }

    /// The family of a planned reminder, by its identifier prefix. Nil for
    /// anything else (the legacy id, the DEBUG demo ids).
    public nonisolated static func family(ofReminderId id: String) -> ReminderFamily? {
        if id.hasPrefix(ReminderPlanner.idPrefix) { return .daily }
        if id.hasPrefix(ReminderPlanner.weeklyIdPrefix) { return .weekly }
        return nil
    }

    /// The lesson a tapped reminder opens, nil for none (the tap just opens
    /// the app, which resumes where the student left off). A daily reminder
    /// opens `nextLessonId` only while `dailyOpensLesson` — a chat-only
    /// student is invited to chat, not put into Lesson 1; a weekly nudge
    /// (copy about lessons, opted into as "Remind me to practice") always
    /// opens it.
    public nonisolated static func tapLessonId(family: ReminderFamily?,
                                               nextLessonId: String?,
                                               dailyOpensLesson: Bool) -> String? {
        guard let nextLessonId else { return nil }
        if family == .daily, !dailyOpensLesson { return nil }
        return nextLessonId
    }
}
