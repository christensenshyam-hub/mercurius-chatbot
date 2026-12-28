import SwiftUI
import NetworkingKit
import PersistenceKit
import ChatFeature
import CurriculumFeature
import DailyDebateFeature
import DesignSystem
import EngagementFeature
import SettingsFeature
import StudyFeature

/// Thin wrapper around `SettingsView` that constructs the view model
/// and wires up the sheet's own dismiss action. Lives in `AppFeature`
/// because it's a composition concern — `SettingsFeature` itself
/// shouldn't know about presentation mode or PersistenceKit.
struct SettingsSheet: View {
    let sessionIdentity: SessionIdentity
    let themeStore: ThemePreferenceStore
    let chatStore: ChatStore?
    let chatModel: ChatViewModel
    let streakStore: StreakStore
    let achievementStore: AchievementStore
    let progress: CurriculumProgressStore
    let progressSync: CurriculumProgressSync
    let reminderStore: ReminderStore
    /// The entry view's scheduler: its cancel queues behind any re-plan
    /// already running, so that re-plan can't add the reminders back.
    let scheduler: NotificationScheduler
    /// Server-side erasure for "Delete my data" (the `APIClient`, narrowed).
    let sessionDeleter: SessionDeleting?
    /// Fires after the user withdraws the data-use agreement; the entry
    /// view re-mounts the consent gate.
    let onConsentWithdrawn: (@MainActor () -> Void)?
    /// Runs before an erasure reaches the server, with the chat's own stop
    /// (the Mac closes a lesson open in its main window). Not needed on iOS.
    var beforeErase: (@MainActor () -> Void)? = nil
    /// Runs after a reset has cleared the on-device state (the Mac sidebar
    /// re-reads its chat list). Not needed on iOS.
    var afterReset: (@MainActor () -> Void)? = nil
    /// The certificates' name and dates (and a course-complete card still
    /// waiting): a reset erases them with the rest.
    var certificates: CertificateCenter? = nil
    /// The lesson player's saved attempts (short-response text included) and
    /// reward ledger: a reset erases them with lesson progress.
    var lessonAttempts: LessonAttemptStore? = nil
    /// Home's one-time offers (the weekly and daily reminders) and the
    /// ended-streak note: a reset starts the journey again, so they can
    /// come back.
    var homeOffers: ReminderCardStore? = nil
    /// Spec R2 Pass 3: the on-device study bank. Every reset erases it (and
    /// the saving choice); nothing in flight may write to it afterwards.
    var studyBank: StudyBankModel? = nil
    /// Test dates and review reminders: erased with the rest, shown or not.
    var reviews: ReviewPlanModel? = nil
    /// The usage counts and their switch.
    var usage: UsageEventReporter? = nil
    /// Show Settings' Study section (the saving switch, "Clear saved
    /// topics"): with the Spec R2 tab bar only.
    var showsStudySettings = false
    /// Daily Debate's on-device copy (the last state, unsent drafts): a reset
    /// erases it. The server's debate rows go with `DELETE /api/session`.
    var dailyDebate: DailyDebateCenter? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsView(model: makeModel(dismiss: { [dismiss] in dismiss() }), dismissAction: { dismiss() })
            .largerText()
    }

    /// The view model with the host's reset wiring (split out of `body` so
    /// the tests can drive the reset paths).
    func makeModel(dismiss: @escaping @MainActor () -> Void) -> SettingsViewModel {
        let model = SettingsViewModel(
            sessionStorage: sessionIdentity,
            themeStore: themeStore,
            extraReset: { [chatStore, chatModel, streakStore, achievementStore, progress, progressSync,
                           reminderStore, scheduler, afterReset, certificates, lessonAttempts,
                           homeOffers, studyBank, reviews, dailyDebate] in
                LocalDataEraser(
                    chatStore: chatStore, streakStore: streakStore, achievementStore: achievementStore,
                    progress: progress, progressSync: progressSync, certificates: certificates,
                    lessonAttempts: lessonAttempts, homeOffers: homeOffers, studyBank: studyBank,
                    telemetry: chatModel.telemetry, reviews: reviews, dailyDebate: dailyDebate
                ).erase(chatsDeleted: {
                    // After the disk store is wiped, so the new conversation
                    // this opens is the only record in it. Clears the chat on
                    // screen, `draft` and any in-flight stream, and returns
                    // to Socratic, the new session's mode.
                    chatModel.startOverForNewSession()
                    // Before the streak reset, which re-plans: it must read
                    // the reminders as off.
                    ReminderEnabler.disableAll(store: reminderStore, scheduler: scheduler)
                })
                afterReset?()
            },
            sessionDeleter: sessionDeleter
        )
        // A reply still streaming under the old id must stop BEFORE the server
        // erasure, or its completion re-creates the session. `cancel()` from
        // idle would stamp "Cancelled." on a finished bubble, so only stop a
        // request that is actually running. Not `startNewConversation()`: that
        // clears the thread before the server has confirmed anything.
        model.cancelInFlight = { [chatModel, progressSync, beforeErase, studyBank, dailyDebate] in
            beforeErase?()
            // Spec R2 Pass 3: practice still in flight records nothing from
            // here on (its epoch is now stale), so it can't restore data.
            studyBank?.beginErase()
            // A debate round still being resent, too.
            dailyDebate?.stopGames()
            switch chatModel.phase {
            case .sending, .streaming: chatModel.cancel()
            case .idle, .failed: break
            }
            // Spec R2: a card still streaming after its answer runs under
            // the old id too.
            chatModel.cancelCardStreams()
            // Same for a progress PUT: landing after the erasure would
            // recreate the old session's progress on the server.
            progressSync.cancelPending()
        }
        // Spec R2: the "New chats" choice and the answer-first
        // copy show only while coaching is on.
        model.coachAvailable = chatModel.coachEnabled
        model.showsStreak = streakStore.showsStreak
        if showsStudySettings, let studyBank {
            model.keepsStudyDays = studyBank.loop?.isOn == true
            model.studyControls = SettingsViewModel.StudyControls(
                isOn: { studyBank.savesTopics },
                setOn: { studyBank.setSaving($0) },
                hasSaved: { studyBank.hasSomethingToClear },
                clear: { studyBank.clearSavedTopics() },
                canUndoClear: { studyBank.canUndoClear },
                undoClear: { studyBank.undoClear() })
        }
        if let usage, usage.isOffered {
            model.usageControls = SettingsViewModel.SwitchControls(
                isOn: { usage.isSwitchedOn }, setOn: { usage.setOn($0) })
        }
        if let reviews, reviews.offersTests {
            model.keepsTestDates = true
            if reviews.offersReminders {
                model.reminderControls = SettingsViewModel.SwitchControls(
                    isShown: { reviews.showsReminderSwitch },
                    isOn: { reviews.isAsking || (reviews.remindersOn && reviews.permission != .denied) },
                    setOn: { on in
                        if on { Task { await reviews.turnOnReminders() } } else { reviews.turnOffReminders() }
                    })
            }
        }
        // Close the sheet before its host (the shell) leaves the tree.
        model.onConsentWithdrawn = { [onConsentWithdrawn, dailyDebate] in
            dismiss()
            // Consent is gone: Daily Debate's reload under the new identity
            // (queued by its reset) must not reach the server.
            dailyDebate?.deactivate()
            onConsentWithdrawn?()
        }
        return model
    }
}
