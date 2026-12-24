import Foundation
import ChatFeature
import CurriculumFeature
import DailyDebateFeature
import DesignSystem
import EngagementFeature
import MercuriusActivity
import PersistenceKit
import SettingsFeature
import StudyFeature

/// Erases what this device keeps about the learner's work: one list, shared
/// by Settings' reset paths (`SettingsSheet`) and
/// `UnderThirteenPolicy.lockEraseChats` (`AppEnvironment`). It doesn't touch
/// the session ID or anything on the server, and the caller turns the
/// reminders off.
@MainActor
struct LocalDataEraser {
    let chatStore: ChatStore?
    let streakStore: StreakStore
    let achievementStore: AchievementStore
    let progress: CurriculumProgressStore
    let progressSync: CurriculumProgressSync
    /// The certificates' name and dates.
    var certificates: CertificateCenter?
    /// The lesson player's attempts (any answer text in them) and rewards.
    var lessonAttempts: LessonAttemptStore?
    /// Home's one-time offers.
    var homeOffers: ReminderCardStore?
    /// The on-device study bank.
    var studyBank: StudyBankModel?
    /// The pilot recorder's stored days.
    /// (Its reset also clears the usage events waiting to go and their two
    /// dates: `UsageEventReporter.erase`.)
    var telemetry: CoachTelemetry?
    /// Test dates, the reminder time and log, and pending review reminders.
    var reviews: ReviewPlanModel?
    /// Daily Debate's cached card, stats, transcript and unsent drafts.
    var dailyDebate: DailyDebateCenter?

    /// - Parameter chatsDeleted: runs right after the stored chats are gone:
    ///   Settings clears the open chat there (which starts a new, empty one)
    ///   and turns the reminders off, before the streak reset re-plans them.
    func erase(chatsDeleted: () -> Void = {}) {
        chatStore?.deleteAll()
        chatsDeleted()
        // Home offers the reminders again at the new learner's good moments
        // (first lesson, a 2-day streak).
        homeOffers?.reset()
        // These describe the OLD identity: a fresh session must not inherit
        // its streak, badges, or lesson progress, and the resume pointers
        // reference conversations that are now gone.
        streakStore.reset()
        achievementStore.reset()
        // A push queued before the reset would carry the old identity's
        // lessons to the new session id.
        progressSync.cancelPending()
        progress.reset()
        progressSync.cancelPending()
        lessonAttempts?.reset()
        // A new learner: a new pseudonymous install id for the pilot's local
        // event log.
        LessonPlayerTelemetry.shared.reset()
        certificates?.reset()
        dailyDebate?.reset()
        // Saved topics, practice results, unfinished sessions and the saving
        // choice, and the explicit "Start new chats with" choice.
        reviews?.eraseAll()
        studyBank?.eraseAll()
        // Which of them had their laurel today.
        MercLaurelDefaults().erase()
        UserDefaultsPreferenceStore().set(nil, for: TutoringPreferenceStore.key)
        telemetry?.reset()
        // The Lock Screen card would otherwise keep showing the erased
        // streak and progress.
        #if os(iOS)
        LearningActivityController.shared.endSession(immediately: true)
        #endif
    }
}
