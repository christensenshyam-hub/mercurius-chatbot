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

/// Spec R2 Pass 4 (spec §4, §11 "New install" / "Update from existing
/// installation"; DESIGN §8): after the required age, disclosure and limits
/// screens a new student lands on Ask with no course to choose; launches land
/// on Ask; nothing about an existing install is reset; coaching off keeps
/// today's flow (Your path, Home) byte for byte.
@Suite("Spec R2 Pass 4: onboarding lands on Ask")
@MainActor
struct OnboardingAskLandingTests {

    // MARK: - The first run

    @Test("Coaching on: 'Got it' on the limits screen ends the first run on Ask (no Your path)")
    func firstRunLandsOnAsk() {
        #expect(OnboardingFlow.exit(afterLimitsIn: .full, landsOnAsk: true) == .ask)
    }

    @Test("Coaching off or unknown: the first run still shows Your path, exactly as before")
    func firstRunKeepsYourPathWhenOff() {
        #expect(OnboardingFlow.exit(afterLimitsIn: .full, landsOnAsk: false) == .step(.path))
        #expect(OnboardingFlow.stepAfterLimits(mode: .full) == .path)
    }

    @Test("Gate-only (a consent bump or withdrawal) is done at 'Got it' either way; the host picks Ask or Home")
    func gateOnlyIsDone() {
        #expect(OnboardingFlow.exit(afterLimitsIn: .gateOnly, landsOnAsk: true) == .gateCleared)
        #expect(OnboardingFlow.exit(afterLimitsIn: .gateOnly, landsOnAsk: false) == .gateCleared)
    }

    @Test("The required screens are never skipped: only an install interrupted on Your path goes to Ask")
    func requiredScreensStay() {
        for step in OnboardingFlow.Step.allCases where step != .path {
            #expect(!OnboardingFlow.opensOnAsk(initial: step, mode: .full, landsOnAsk: true), "\(step)")
        }
        #expect(OnboardingFlow.opensOnAsk(initial: .path, mode: .full, landsOnAsk: true))
        #expect(!OnboardingFlow.opensOnAsk(initial: .path, mode: .full, landsOnAsk: false))
        #expect(!OnboardingFlow.opensOnAsk(initial: .path, mode: .gateOnly, landsOnAsk: true))
        // A block in force still opens on the under-13 screen.
        let blocked = OnboardingFlow.initialStep(for: .full, ageBlocked: true, consentCurrent: true)
        #expect(blocked == .underThirteen)
        #expect(!OnboardingFlow.opensOnAsk(initial: blocked, mode: .full, landsOnAsk: true))
    }

    @Test("'Got it' waits at most 1.5 s for the coaching switch (DESIGN §1)")
    func boundedWait() {
        #expect(OnboardingFlow.askLandingWait == .milliseconds(1500))
    }

    @Test("Ask is the landing only while coaching is on, and never on a platform without the card")
    func landsOnAskRule() {
        #expect(AppEntryView.landsOnAsk(platformRenders: true, coachOn: true))
        #expect(!AppEntryView.landsOnAsk(platformRenders: true, coachOn: false))
        #expect(!AppEntryView.landsOnAsk(platformRenders: false, coachOn: true))
        #expect(!AppEntryView.landsOnAsk(platformRenders: false, coachOn: false))
    }

    @Test("Rollback with saved Study data: the R2 tab bar stays (data reachable) but launches land on Home")
    func rollbackWithSavedStudyLandsOnHome() {
        // COACH_ENABLED=0 after a student saved topics.
        #expect(AppShellView.showsStudyTabs(coachOn: false, hasSavedStudy: true))
        let landsOnAsk = AppEntryView.landsOnAsk(platformRenders: true, coachOn: false)
        #expect(!landsOnAsk)
        #expect(LaunchResume.coldLaunchTab(resume: nil, gateShows: false, landsOnAsk: landsOnAsk) == nil,
                "no recent tab: the Home doorman, as before R2")
        #expect(OnboardingFlow.exit(afterLimitsIn: .full, landsOnAsk: landsOnAsk) == .step(.path))
    }

    // MARK: - Launches

    @Test("Cold launch: a recent tab still wins; otherwise Ask with coaching on, Home with it off; never around the gate")
    func coldLaunch() {
        #expect(LaunchResume.coldLaunchTab(resume: nil, gateShows: false, landsOnAsk: true) == .chat)
        #expect(LaunchResume.coldLaunchTab(resume: nil, gateShows: false, landsOnAsk: false) == nil)
        // A resumed lesson path or Study tab is kept (spec §4: preserve resumed lessons).
        #expect(LaunchResume.coldLaunchTab(resume: .curriculum, gateShows: false, landsOnAsk: true) == .curriculum)
        #expect(LaunchResume.coldLaunchTab(resume: .study, gateShows: false, landsOnAsk: true) == .study)
        #expect(LaunchResume.coldLaunchTab(resume: .curriculum, gateShows: false, landsOnAsk: false) == .curriculum)
        #expect(LaunchResume.coldLaunchTab(resume: nil, gateShows: true, landsOnAsk: true) == nil)
        #expect(LaunchResume.coldLaunchTab(resume: .chat, gateShows: true, landsOnAsk: true) == nil)
    }

    @Test("A link into a shell that is already up (Ask at launch) still selects the learning path")
    func linkIntoMountedShell() {
        #expect(AppShellView.tab(forRequest: .curriculum, showsStudyTabs: true) == .curriculum)
        #expect(AppShellView.tab(forRequest: .curriculum, showsStudyTabs: false) == .curriculum)
        #expect(AppShellView.tab(forRequest: .study, showsStudyTabs: false) == nil)
        #expect(AppShellView.tab(forRequest: .history, showsStudyTabs: true) == nil)
    }

    @Test("Upgrade: an install that finished onboarding sees no gate, and its flags keep their 2.2.0 keys")
    func upgradeKeepsOnboardingDone() {
        #expect(!AppEntryView.showsGate(consentVersion: ConsentGate.currentVersion, hasSeenOnboarding: true,
                                        clearedThisLaunch: false))
        #expect(OnboardingFlow.storageKey == "hasSeenOnboarding")
        #expect(ConsentGate.storageKey == "consentVersion")
        // Pass 4 changes no disclosure row, so consent stays version 1
        // (PROGRESS.md decision 12): nobody is sent back through the gate.
        #expect(ConsentGate.currentVersion == 1)
    }

    // MARK: - Copy

    @Test("Meet Merc promises what both chats do: no 'holds the answer back', no 'answers instantly'")
    func meetMercCopy() {
        let copy = MeetMercStep.subtitle
        #expect(copy.contains("homework"))
        #expect(copy.contains("AI literacy"))
        for promise in ["one question at a time", "never", "instantly", "grade", "answer back"] {
            #expect(!copy.localizedCaseInsensitiveContains(promise), "\(promise)")
        }
    }

    @Test("Ask's one no-photo example (spec §4; the first-run title is pinned in CoachCardStateTests)")
    func firstRunExample() {
        let examples = ModePromptProvider.prompts(for: .socratic, answersFirst: true)
        #expect(examples.count == 1)
        #expect(!examples[0].isEmpty)
        // Debate and Discussion keep their own starters from Ask.
        #expect(ModePromptProvider.prompts(for: .debate, answersFirst: true) == ModePromptProvider.debatePrompts)
        #expect(ModePromptProvider.prompts(for: .discussion, answersFirst: true) == ModePromptProvider.discussionPrompts)
    }

    // MARK: - Deletion

    @Test("Delete my data also clears the pilot recorder's stored days")
    func deleteClearsPilotDays() async {
        let identity = SessionIdentity(keychain: InMemoryKeychain())
        let chatStore = InMemoryChatStore()
        let chatModel = ChatViewModel(apiClient: APIClient(environment: .local, sessionIdentity: identity),
                                      sessionIdentity: identity, store: chatStore)
        let pilotDefaults = freshDefaults("pilot.delete")
        let telemetry = CoachTelemetry(defaults: pilotDefaults, sink: nil)
        chatModel.configureTelemetry(telemetry)
        telemetry.questionAsked(mode: "ask", hasPhoto: false, cardWasLive: false)
        #expect(pilotDefaults.object(forKey: CoachTelemetry.firstQuestionDayKey) != nil)

        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let sheet = SettingsSheet(
            sessionIdentity: identity,
            themeStore: ThemePreferenceStore(preferences: InMemoryPreferenceStore()),
            chatStore: chatStore,
            chatModel: chatModel,
            streakStore: StreakStore(defaults: freshDefaults("pilot.delete.streak")),
            achievementStore: AchievementStore(defaults: freshDefaults("pilot.delete.achievements")),
            progress: progress,
            progressSync: CurriculumProgressSync(progress: progress, remote: StubProgressRemote(),
                                                 sessionId: { try identity.current() }, isEnabled: false),
            reminderStore: ReminderStore(defaults: freshDefaults("pilot.delete.reminders")),
            scheduler: NotificationScheduler(),
            sessionDeleter: nil,
            onConsentWithdrawn: nil
        )
        let model = sheet.makeModel(dismiss: {})
        #expect(await model.deleteServerDataAndStartOver())
        for key in CoachTelemetry.allKeys { #expect(pilotDefaults.object(forKey: key) == nil) }
        #expect(telemetry.recent.isEmpty)
    }
}
