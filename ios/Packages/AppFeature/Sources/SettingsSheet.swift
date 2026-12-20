import SwiftUI
import NetworkingKit
import PersistenceKit
import ChatFeature
import CurriculumFeature
import EngagementFeature
import MercuriusActivity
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
    /// Show Settings' Study section (the saving switch, "Clear saved
    /// topics"): with the Spec R2 tab bar only.
    var showsStudySettings = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsView(model: makeModel(dismiss: { [dismiss] in dismiss() }), dismissAction: { dismiss() })
    }

    /// The view model with the host's reset wiring (split out of `body` so
    /// the tests can drive the reset paths).
    func makeModel(dismiss: @escaping @MainActor () -> Void) -> SettingsViewModel {
        let model = SettingsViewModel(
            sessionStorage: sessionIdentity,
            themeStore: themeStore,
            extraReset: { [chatStore, chatModel, streakStore, achievementStore, progress, progressSync,
                           reminderStore, scheduler, afterReset, certificates, lessonAttempts,
                           homeOffers, studyBank] in
                // Order matters: wipe the disk store first so the
                // new conversation `startNewConversation()` opens
                // is the only record in the freshly-empty store.
                // Reversing the order would wipe the new record.
                chatStore?.deleteAll()
                // Clear in-memory messages too — otherwise the user
                // dismisses the sheet and still sees the old chat
                // on screen until app relaunch, which reads as a
                // bug ("I just hit Start Over, why are they still
                // here?"). Also resets `draft`, cancels any in-
                // flight stream, flips phase back to `.idle`, and
                // returns to Socratic — the new session's mode.
                chatModel.startOverForNewSession()
                // The on-device engagement + curriculum caches describe
                // the OLD identity: a fresh session must not inherit its
                // streak, badges, or lesson progress — and the curriculum
                // resume pointers now reference conversations `deleteAll()`
                // just removed, so they'd show dead "Resume" affordances.
                // The reminders go first: the streak reset below re-plans, and
                // must read them as off.
                ReminderEnabler.disableAll(store: reminderStore, scheduler: scheduler)
                // Off, but not for good: Home offers them again at the new
                // learner's good moments (first lesson, a 2-day streak).
                homeOffers?.reset()
                streakStore.reset()
                achievementStore.reset()
                // A push queued before the reset would carry the old
                // identity's lessons to the new session id.
                progressSync.cancelPending()
                progress.reset()
                progressSync.cancelPending()
                // The lesson player's attempts (and any answer text in them)
                // and its one-time reward ledger go with the progress.
                lessonAttempts?.reset()
                // A new learner: a new pseudonymous install id for the
                // pilot's local event log.
                LessonPlayerTelemetry.shared.reset()
                // The name typed for a certificate (and the certificates'
                // dates) describe the old learner too.
                certificates?.reset()
                // Spec R2 Pass 3: saved topics, practice results, unfinished
                // sessions and the saving choice describe the old learner
                // too, as does the explicit "Start new chats with" choice.
                studyBank?.eraseAll()
                UserDefaultsPreferenceStore().set(nil, for: TutoringPreferenceStore.key)
                // Spec R2 §10: the pilot recorder's stored days (first
                // question, last session) describe the old learner too.
                chatModel.telemetry?.reset()
                // The Lock Screen card would otherwise keep showing the
                // erased streak/progress (a lesson open under Settings is
                // still running one).
#if os(iOS)
                LearningActivityController.shared.endSession(immediately: true)
#endif
                afterReset?()
            },
            sessionDeleter: sessionDeleter
        )
        // A reply still streaming under the old id must stop BEFORE the server
        // erasure, or its completion re-creates the session. `cancel()` from
        // idle would stamp "Cancelled." on a finished bubble, so only stop a
        // request that is actually running. Not `startNewConversation()`: that
        // clears the thread before the server has confirmed anything.
        model.cancelInFlight = { [chatModel, progressSync, beforeErase, studyBank] in
            beforeErase?()
            // Spec R2 Pass 3: practice still in flight records nothing from
            // here on (its epoch is now stale), so it can't restore data.
            studyBank?.beginErase()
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
        // Spec R2: the "Start new chats with" choice and the answer-first
        // copy show only while coaching is on.
        model.coachAvailable = chatModel.coachEnabled
        if showsStudySettings, let studyBank {
            model.studyControls = SettingsViewModel.StudyControls(
                isOn: { studyBank.savesTopics },
                setOn: { studyBank.setSaving($0) },
                hasSaved: { studyBank.hasSavedData },
                clear: { studyBank.clearSavedTopics() })
        }
        // Close the sheet before its host (the shell) leaves the tree.
        model.onConsentWithdrawn = { [onConsentWithdrawn] in
            dismiss()
            onConsentWithdrawn?()
        }
        return model
    }
}
