import Foundation
import Testing
@testable import AppFeature
import ChatFeature
import CurriculumFeature
import DailyDebateFeature
import EngagementFeature
import NetworkingKit
import PersistenceKit
import SettingsFeature

/// The Settings reset paths — "Delete my data & start over", "Reset this
/// device only", and both consent withdrawals — run the sheet's local wipe,
/// which must leave every reminder off: stored false, so no later re-plan
/// can bring them back.
@Suite("Settings reset turns the reminders off")
@MainActor
struct SettingsResetTests {

    private let reminderDefaults = freshDefaults("settings.reminders")

    private func makeSheet(
        reminderStore: ReminderStore,
        onConsentWithdrawn: (@MainActor () -> Void)? = nil,
        afterReset: (@MainActor () -> Void)? = nil,
        certificates: CertificateCenter? = nil,
        lessonAttempts: LessonAttemptStore? = nil,
        homeOffers: ReminderCardStore? = nil,
        dailyDebate: DailyDebateCenter? = nil,
        identity: SessionIdentity = SessionIdentity(keychain: InMemoryKeychain())
    ) -> SettingsSheet {
        let chatStore = InMemoryChatStore()
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        return SettingsSheet(
            sessionIdentity: identity,
            themeStore: ThemePreferenceStore(preferences: InMemoryPreferenceStore()),
            chatStore: chatStore,
            chatModel: ChatViewModel(
                apiClient: APIClient(environment: .local, sessionIdentity: identity),
                sessionIdentity: identity,
                store: chatStore
            ),
            streakStore: StreakStore(defaults: freshDefaults("settings.streak")),
            achievementStore: AchievementStore(defaults: freshDefaults("settings.achievements")),
            progress: progress,
            progressSync: CurriculumProgressSync(
                progress: progress, remote: StubProgressRemote(),
                sessionId: { try identity.current() }, isEnabled: false
            ),
            reminderStore: reminderStore,
            scheduler: NotificationScheduler(),
            sessionDeleter: nil,
            onConsentWithdrawn: onConsentWithdrawn,
            afterReset: afterReset,
            certificates: certificates,
            lessonAttempts: lessonAttempts,
            homeOffers: homeOffers,
            dailyDebate: dailyDebate
        )
    }

    /// The lesson player's reset test builds the same sheet.
    func makeSheetForPlayer(lessonAttempts: LessonAttemptStore) -> SettingsSheet {
        makeSheet(reminderStore: ReminderStore(defaults: freshDefaults("settings.player.reminders")),
                  lessonAttempts: lessonAttempts)
    }

    private func remindersOn() -> ReminderStore {
        let store = ReminderStore(defaults: reminderDefaults)
        store.enabled = true
        store.weeklyEnabled = true
        return store
    }

    private func expectBothOff(_ store: ReminderStore) {
        #expect(!store.enabled)
        #expect(!store.weeklyEnabled)
        let reloaded = ReminderStore(defaults: reminderDefaults)
        #expect(!reloaded.enabled && !reloaded.weeklyEnabled)
        #expect(reminderDefaults.object(forKey: "engagement.reminder.weeklyEnabled") as? Bool == false)
    }

    @Test("Delete my data & start over")
    func deleteMyData() async {
        let store = remindersOn()
        let model = makeSheet(reminderStore: store).makeModel(dismiss: {})
        #expect(await model.deleteServerDataAndStartOver())
        expectBothOff(store)
    }

    @Test("The host hears about a reset after the local wipe (the Mac sidebar re-reads its chats)")
    func afterResetRunsLast() async {
        let store = remindersOn()
        var remindersOffWhenCalled: Bool?
        let model = makeSheet(reminderStore: store, afterReset: {
            remindersOffWhenCalled = !store.enabled && !store.weeklyEnabled
        }).makeModel(dismiss: {})
        #expect(await model.resetSession())
        #expect(remindersOffWhenCalled == true)
    }

    private func certificateCenter(_ defaults: UserDefaults) -> CertificateCenter {
        CertificateCenter.make(progress: CurriculumProgressStore(preferences: InMemoryPreferenceStore()),
                               defaults: defaults)
    }

    @Test("Delete my data & start over erases the certificate name and dates")
    func deleteErasesCertificateName() async {
        let defaults = freshDefaults("settings.certificate")
        let center = certificateCenter(defaults)
        let certificates = center.store
        certificates.setName("Alexandria Montgomery-Vasquez")
        certificates.recordEarned(.deepDive, at: Date())
        certificates.fixCompletionDate(.deepDive, lastMetAt: nil)
        center.justEarned = .deepDive
        let model = makeSheet(reminderStore: remindersOn(), certificates: center).makeModel(dismiss: {})
        #expect(await model.deleteServerDataAndStartOver())
        #expect(certificates.name == nil)
        #expect(certificates.earnedAt(.deepDive) == nil)
        #expect(CertificateStore(defaults: defaults).name == nil)
        for key in CertificateStore.allKeys { #expect(defaults.object(forKey: key) == nil) }
        // A course-complete card left waiting goes too.
        #expect(center.justEarned == nil)
        #expect(certificates.resetCount == 1)
    }

    @Test("Delete my data & start over erases Daily Debate's cached state and drafts")
    func deleteErasesDailyDebate() async {
        let defaults = freshDefaults("settings.dailyDebate")
        let store = DailyDebateStore(defaults: defaults)
        store.save(DailyDebateToday(enabled: true, available: true, canStart: true))
        store.setDraft("half an argument", puzzle: 14, round: 2)
        let identity = SessionIdentity(keychain: InMemoryKeychain())
        let center = DailyDebateCenter(api: APIClient(environment: .local, sessionIdentity: identity), store: store,
                                       sessionId: { try identity.current() })
        let model = makeSheet(reminderStore: remindersOn(), dailyDebate: center).makeModel(dismiss: {})
        #expect(await model.deleteServerDataAndStartOver())
        #expect(store.cachedToday == nil)
        #expect(store.draft(puzzle: 14, round: 2) == "")
        #expect(DailyDebateStore(defaults: defaults).cachedToday == nil)
        #expect(!center.isVisible)
    }

    @Test("Reset this device only erases the certificate name too")
    func resetErasesCertificateName() async {
        let center = certificateCenter(freshDefaults("settings.certificate.reset"))
        center.store.setName("Li Wei")
        center.justEarned = .deepDive
        let model = makeSheet(reminderStore: remindersOn(), certificates: center).makeModel(dismiss: {})
        #expect(await model.resetSession())
        #expect(center.store.name == nil)
        #expect(center.justEarned == nil)
    }

    @Test("Start over turns the reminders off, but Home may offer them again", arguments: [true, false])
    func startOverReopensOffers(deleteServerData: Bool) async {
        let defaults = freshDefaults("settings.homeOffers")
        let offers = ReminderCardStore(defaults: defaults)
        offers.markHandled()
        offers.markStreakOfferHandled()
        offers.markLapseNoticeShown(Date(timeIntervalSince1970: 1_800_000_000))
        let store = remindersOn()
        let model = makeSheet(reminderStore: store, homeOffers: offers).makeModel(dismiss: {})
        if deleteServerData {
            #expect(await model.deleteServerDataAndStartOver())
        } else {
            #expect(await model.resetSession())
        }
        expectBothOff(store)
        let reloaded = ReminderCardStore(defaults: defaults)
        #expect(!reloaded.isHandled)
        #expect(!reloaded.streakOfferHandled)
        #expect(reloaded.lapseNoticeShownFor == nil)
        // The weekly card comes back after the new learner's first lesson.
        #expect(ReminderCardStore.shows(weeklyEnabled: store.weeklyEnabled, dailyEnabled: store.enabled,
                                        handled: reloaded.isHandled,
                                        onboardingComplete: true, hasFinishedLesson: true,
                                        permission: .allowed))
        #expect(ReminderCardStore.showsStreakOffer(streak: 2, dailyEnabled: store.enabled,
                                                   handled: reloaded.streakOfferHandled, permission: .allowed))
    }

    @Test("Reset this device only")
    func resetDeviceOnly() async {
        let store = remindersOn()
        let model = makeSheet(reminderStore: store).makeModel(dismiss: {})
        #expect(await model.resetSession())
        expectBothOff(store)
    }

    @Test("Withdrawing consent leaves no ID, and none can be made until the student agrees again", arguments: [true, false])
    func withdrawalLeavesNoID(reachesServer: Bool) async throws {
        let keychain = InMemoryKeychain()
        let identity = SessionIdentity(keychain: keychain)
        let old = try identity.current()
        let model = makeSheet(reminderStore: remindersOn(), identity: identity).makeModel(dismiss: {})
        let ok = reachesServer ? await model.withdrawConsent() : await model.withdrawConsentLocally()
        #expect(ok)
        #expect(try identity.existing() == nil)
        #expect(throws: SessionIdentity.IdentityError.notPermitted) { try identity.current() }
        #expect(throws: Keychain.KeychainError.itemNotFound) { try keychain.get("session_id") }
        identity.permit()
        #expect(try identity.current() != old)
    }

    @Test("Withdrawing consent, with or without the server: off before the gate comes back",
          arguments: [true, false])
    func withdrawal(reachesServer: Bool) async {
        let store = remindersOn()
        var offWhenGateReturned: Bool?
        var dismissed = false
        let model = makeSheet(reminderStore: store, onConsentWithdrawn: {
            offWhenGateReturned = !store.enabled && !store.weeklyEnabled
        }).makeModel(dismiss: { dismissed = true })

        let ok = reachesServer ? await model.withdrawConsent() : await model.withdrawConsentLocally()
        #expect(ok)
        #expect(dismissed)
        #expect(offWhenGateReturned == true)
        expectBothOff(store)
    }
}
