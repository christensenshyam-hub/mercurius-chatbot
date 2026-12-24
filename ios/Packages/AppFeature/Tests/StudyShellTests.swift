import Foundation
import Testing
@testable import AppFeature
import ChatFeature
import CurriculumFeature
import EngagementFeature
import NetworkingKit
import PersistenceKit
import SettingsFeature
import StudyFeature

private let chem = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                              objective: "Find product yield from the starting amounts of two reactants.")

/// Spec R2 Pass 3 in the shell: the four destinations, resume, and "Delete
/// my data" covering every new record.
@Suite("Spec R2 Pass 3: shell and erasure")
@MainActor
struct StudyShellTests {

    private func makeBank(_ name: String) -> (StudyBankModel, StudyPreferences) {
        let prefs = StudyPreferences(defaults: freshDefaults(name))
        return (StudyBankModel(store: InMemoryStudyBankStore(), preferences: prefs), prefs)
    }

    private func makeSheet(studyBank: StudyBankModel, reviews: ReviewPlanModel? = nil,
                           showsStudySettings: Bool = true) -> SettingsSheet {
        let identity = SessionIdentity(keychain: InMemoryKeychain())
        let chatStore = InMemoryChatStore()
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        return SettingsSheet(
            sessionIdentity: identity,
            themeStore: ThemePreferenceStore(preferences: InMemoryPreferenceStore()),
            chatStore: chatStore,
            chatModel: ChatViewModel(apiClient: APIClient(environment: .local, sessionIdentity: identity),
                                     sessionIdentity: identity, store: chatStore),
            streakStore: StreakStore(defaults: freshDefaults("study.shell.streak")),
            achievementStore: AchievementStore(defaults: freshDefaults("study.shell.achievements")),
            progress: progress,
            progressSync: CurriculumProgressSync(progress: progress, remote: StubProgressRemote(),
                                                 sessionId: { try identity.current() }, isEnabled: false),
            reminderStore: ReminderStore(defaults: freshDefaults("study.shell.reminders")),
            scheduler: NotificationScheduler(),
            sessionDeleter: nil,
            onConsentWithdrawn: nil,
            studyBank: studyBank,
            reviews: reviews,
            showsStudySettings: showsStudySettings
        )
    }

    @Test("Delete my data erases saved topics, results, sessions and the saving choice")
    func deleteErasesStudyBank() async {
        let (bank, prefs) = makeBank("study.shell.delete")
        bank.acceptSaving()
        bank.recordEncounter(skill: chem, conversationId: UUID(), messageId: UUID())
        bank.saveForReview(skill: chem, conversationId: nil, messageId: UUID())
        #expect(bank.hasSavedData)
        let model = makeSheet(studyBank: bank).makeModel(dismiss: {})
        #expect(await model.deleteServerDataAndStartOver())
        #expect(!bank.hasSavedData)
        #expect(prefs.saveChoice == .unset)
        #expect(!prefs.invitationHandled)
    }

    @Test("Privacy choices shows the reminder switch only once a test date is set, and no dates with testDates off")
    func reminderSwitchWaitsForADate() throws {
        let (bank, _) = makeBank("study.shell.reminders")
        func reviews(tests: Bool = true) -> ReviewPlanModel {
            ReviewPlanModel(bank: bank, file: ReviewPlanFile(url: nil), center: nil, offersTests: tests,
                            offersReminders: true)
        }
        let plan = reviews()
        let model = makeSheet(studyBank: bank, reviews: plan).makeModel(dismiss: {})
        let controls = try #require(model.reminderControls)
        #expect(model.keepsTestDates && !controls.isShown())
        plan.setTest(subject: "Math", on: Date().addingTimeInterval(10 * 86_400))
        #expect(controls.isShown())
        plan.removeTest(subject: "Math")
        #expect(!controls.isShown())

        let off = makeSheet(studyBank: bank, reviews: reviews(tests: false)).makeModel(dismiss: {})
        #expect(!off.keepsTestDates && off.reminderControls == nil)
    }

    @Test("Reset this device only erases the study bank too")
    func resetErasesStudyBank() async {
        let (bank, _) = makeBank("study.shell.reset")
        bank.acceptSaving()
        bank.recordEncounter(skill: chem, conversationId: UUID(), messageId: UUID())
        let model = makeSheet(studyBank: bank).makeModel(dismiss: {})
        #expect(await model.resetSession())
        #expect(!bank.hasSavedData)
    }

    @Test("In-flight practice is fenced off before the server delete runs")
    func cancelInFlightBumpsEpoch() async {
        let (bank, _) = makeBank("study.shell.epoch")
        let before = bank.epoch
        let model = makeSheet(studyBank: bank).makeModel(dismiss: {})
        await model.cancelInFlight?()
        #expect(bank.epoch > before)
    }

    @Test("Settings shows the Study switch and Clear only with the Spec R2 tab bar")
    func settingsControls() {
        let (bank, _) = makeBank("study.shell.controls")
        let shown = makeSheet(studyBank: bank).makeModel(dismiss: {})
        #expect(shown.studyControls != nil)
        shown.studyControls?.setOn(true)
        #expect(bank.savesTopics)
        let hidden = makeSheet(studyBank: bank, showsStudySettings: false).makeModel(dismiss: {})
        #expect(hidden.studyControls == nil)
    }

    @Test("Study and Progress are destinations a cold launch can resume; old raw values still work")
    func resumeNewTabs() {
        let now = Date(timeIntervalSince1970: 1_790_244_000)
        let store = LastActivityStore(defaults: freshDefaults("study.shell.resume"))
        store.touch(now: now.addingTimeInterval(-60))
        for tab in [AppShellView.Tab.study, .progress, .chat, .curriculum] {
            store.lastTab = tab.rawValue
            #expect(LaunchResume.tab(store: store, gateShows: false, now: now) == tab)
        }
        #expect(AppShellView.Tab(rawValue: "chat") == .chat, "Ask keeps the stored value")
        #expect(AppShellView.Tab(rawValue: "curriculum") == .curriculum, "Learn AI keeps the stored value")
        #expect(!AppShellView.Tab.history.isDestination && !AppShellView.Tab.newChat.isDestination)
        #expect(AppShellView.Tab.study.needsStudyTabs && AppShellView.Tab.progress.needsStudyTabs)
        #expect(!AppShellView.Tab.chat.needsStudyTabs)
    }

    @Test("The Spec R2 tab bar shows with coaching on, and stays while saved study data exists")
    func tabBarRule() {
        #expect(AppShellView.showsStudyTabs(coachOn: true, hasSavedStudy: false))
        #expect(AppShellView.showsStudyTabs(coachOn: false, hasSavedStudy: true))
        #expect(!AppShellView.showsStudyTabs(coachOn: false, hasSavedStudy: false))
    }

    @Test("Home opened from a tab returns there with Done; an action tab returns to Ask")
    func homeReturnTab() {
        // Learn AI's Home button → Home → Done lands on Learn AI again.
        #expect(AppShellView.Tab.curriculum.homeReturn == .curriculum)
        for tab in [AppShellView.Tab.chat, .study, .progress] {
            #expect(tab.homeReturn == tab)
        }
        // History and New chat are actions, never a place to land.
        #expect(AppShellView.Tab.history.homeReturn == .chat)
        #expect(AppShellView.Tab.newChat.homeReturn == .chat)
        #expect(HomeView.doneTitle == "Done")
    }
}
