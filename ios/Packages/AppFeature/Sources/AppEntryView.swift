import SwiftUI
import Combine
import LessonPlayer
import DesignSystem
import NetworkingKit
import PersistenceKit
import ChatFeature
import CurriculumFeature
import DailyDebateFeature
import EngagementFeature
import SettingsFeature

/// Post-bootstrap entry flow. Owns the consent gate / first-run flow and
/// the Home → AppShell handoff so that `RootView` can stay focused on
/// bootstrap concerns (session resolve, container readiness). Always
/// mounted once bootstrap is ready, so it also owns the reminder re-plan
/// (which only schedules while consent is current) and the routing of
/// tapped reminders.
///
/// Three mutually exclusive states:
///
/// 1. **Gate** — the stored `consentVersion` is older than
///    `ConsentGate.currentVersion`, or `!hasSeenOnboarding`. `OnboardingFlow`
///    runs in `.full` mode on a first run and `.gateOnly` for an existing
///    install (a version bump or a consent withdrawal in Settings). It
///    writes both flags through `@AppStorage`; the shared UserDefaults
///    values propagate here automatically. This branch is evaluated FIRST
///    so no network call can happen before consent: the launch hold only
///    fetches when consent is already current, and everything else that
///    talks to the server waits for the gate to clear.
///
/// 2. **Home** — gate cleared, `!hasEnteredApp`. The branded entry screen
///    with the next-stop and Chat with Merc CTAs, for the older app with
///    answer first off. With it on (`homeIsGone`) there is no Home: every
///    way in lands on Ask, whose empty chat says the greeting and the next
///    step. (`R2Flag.identityCopy` off brings back the Home buttons.)
///
/// 3. **App shell** — `hasEnteredApp`. The main `TabView`. Shown once the
///    user taps a CTA (or finishes the full first-run flow, which routes
///    straight in), or on a cold launch within `LaunchResume.window` of the
///    student's last activity. The chat header and the learning path's bar
///    carry a Home button that flips `hasEnteredApp` back to false; Home
///    opened that way shows a Done button that returns to the tab the user
///    left (`homeReturnTab`), so Home is never a dead end.
///
/// The animations are declared once at this view's root so the
/// child views can each use a bare `.transition(.opacity)` and
/// get a consistent crossfade.
struct AppEntryView: View {
    @EnvironmentObject private var env: AppEnvironment

    @AppStorage(OnboardingFlow.storageKey) private var hasSeenOnboarding: Bool = false
    @AppStorage(ConsentGate.storageKey) private var consentVersion: Int = 0

    /// The flow completed in this launch. The persisted flags decide at
    /// launch; this covers the same launch, because a value pinned through
    /// the UserDefaults argument domain (`-consentVersion 0` in the UI
    /// tests) shadows the flow's own writes for the whole process.
    @State private var gateClearedThisLaunch = false
    /// Whether this launch opened for someone new to the app.
    @State private var opensForNewLearner: Bool?
    /// Home's "Pick up your last chat": read when Home appears
    /// (`HomeState.LastChat.latest`).
    @State private var lastChat: HomeState.LastChat?
    /// The ended streak whose line this Home visit shows (decided once a
    /// recent server seed confirms it, so it shows on one visit per lapse;
    /// nil once dismissed). See `decideLapse`.
    @State private var lapseThisVisit: StreakStore.EndedStreak?
    /// A Home card was answered or dismissed on this visit: no other card
    /// follows it until the next visit.
    @State private var noticeAnsweredThisVisit = false

    private var showsGate: Bool {
        Self.showsGate(
            consentVersion: consentVersion,
            hasSeenOnboarding: hasSeenOnboarding,
            clearedThisLaunch: gateClearedThisLaunch,
            isStopped: isStopped
        )
    }

    /// The under-13 stop is up (`AgeLock`): from the age screen, from an
    /// earlier launch, or from something said in chat while the app runs.
    private var isStopped: Bool { env.gate.ageLock.isStopped }

    /// The reminders, the pilot's local log and the config fetches all wait
    /// for this.
    private var consentIsInForce: Bool {
        Self.reminderReplan(consentVersion: consentVersion, clearedThisLaunch: gateClearedThisLaunch,
                            isStopped: isStopped) == .plan
    }

    private var fetchesLessonPlayerConfig: Bool {
        Self.fetchesLessonPlayerConfig(
            consentVersion: consentVersion,
            clearedThisLaunch: gateClearedThisLaunch,
            isStopped: isStopped,
            arguments: ProcessInfo.processInfo.arguments
        )
    }

    /// Daily Debate may reach the server: consent recorded (like the
    /// lesson player's config), and not a network-free UI test.
    private var dailyDebateMayLoad: Bool {
        AppEnvironment.dailyDebateMayLoad(
            consentCurrent: Self.reminderReplan(consentVersion: consentVersion,
                                                clearedThisLaunch: gateClearedThisLaunch,
                                                isStopped: isStopped) == .plan,
            arguments: ProcessInfo.processInfo.arguments)
    }

    /// Pure gate decision (covered by AppEntryGateTests). The under-13 stop
    /// shows inside the gate, so it wins over everything.
    static func showsGate(consentVersion: Int, hasSeenOnboarding: Bool, clearedThisLaunch: Bool,
                          isStopped: Bool = false) -> Bool {
        if isStopped { return true }
        return !clearedThisLaunch
            && (ConsentGate.needsGate(storedVersion: consentVersion) || !hasSeenOnboarding)
    }

    /// What a reminder re-plan does.
    enum ReminderReplan: Equatable {
        /// Plan from the stored preferences.
        case plan
        /// Cancel every pending reminder and schedule nothing.
        case cancel
    }

    /// Pure consent guard for every reminder re-plan (covered by
    /// AppEntryGateTests): reminders only run while the data-use agreement is
    /// in force. Keyed on recorded consent rather than `showsGate`, because
    /// "Your path" still shows the gate after consent is recorded and the
    /// reminders chosen there must stand. The preferences themselves are
    /// never cleared here, so a choice made before the gate appeared comes
    /// back once the student agrees. The under-13 stop always cancels.
    static func reminderReplan(consentVersion: Int, clearedThisLaunch: Bool,
                               isStopped: Bool = false) -> ReminderReplan {
        if isStopped { return .cancel }
        return clearedThisLaunch || !ConsentGate.needsGate(storedVersion: consentVersion) ? .plan : .cancel
    }

    /// Pure consent guard for the lesson player pilot's config fetch
    /// (covered by AppEntryGateTests): no request reaches the server before
    /// consent, so a first run, the under-13 block, the paused screen and a
    /// withdrawn install never fetch it. Keyed on recorded consent, like the
    /// reminders, rather than `showsGate`: consent is recorded on the limits
    /// screen, so the switch can land during "Your path" before Lesson 1
    /// opens. UI tests stay network-free.
    static func fetchesLessonPlayerConfig(consentVersion: Int, clearedThisLaunch: Bool, isStopped: Bool = false,
                                          arguments: [String]) -> Bool {
        reminderReplan(consentVersion: consentVersion, clearedThisLaunch: clearedThisLaunch,
                       isStopped: isStopped) == .plan
            && !AppEnvironment.isNetworkFree(arguments: arguments)
    }

    /// Spec R2 Pass 4 (spec §4, DESIGN §8): whether the app opens on Ask
    /// rather than the Home doorman (a cold launch with no recent tab, the
    /// end of the first run, a re-consent). Only while coaching is on, on a
    /// platform that renders the card (the Mac keeps its own shell). Saved
    /// Study data keeps the R2 tab bar after a rollback
    /// (`AppShellView.showsStudyTabs`) but not the Ask landing: with
    /// `COACH_ENABLED=0` every student opens on Home again, as before R2
    /// (PROGRESS.md I-P4-1). Covered by OnboardingAskLandingTests.
    static func landsOnAsk(platformRenders: Bool, coachOn: Bool) -> Bool {
        platformRenders && coachOn
    }

    /// `landsOnAsk` for this device now (the cached switch).
    @MainActor
    static func landsOnAsk(env: AppEnvironment) -> Bool {
        landsOnAsk(platformRenders: CoachFlag.platformRenders, coachOn: env.coachFlag.isOn)
    }

    /// No Home, and no way to it (R2 fixes, section 9 item 4). Not with answer
    /// first off: that app is as it was, Home included.
    static func homeIsGone(landsOnAsk: Bool, flags: R2Flags) -> Bool {
        landsOnAsk && flags.isOn(.identityCopy)
    }

    private var homeIsGone: Bool { Self.homeIsGone(landsOnAsk: Self.landsOnAsk(env: env), flags: env.r2Flags) }

    /// The gate decision for a launch, read from the same defaults
    /// `@AppStorage` reads (argument domain included).
    static func gateShowsAtLaunch(defaults: UserDefaults = .standard, isStopped: Bool = false) -> Bool {
        showsGate(
            consentVersion: defaults.integer(forKey: ConsentGate.storageKey),
            hasSeenOnboarding: defaults.bool(forKey: OnboardingFlow.storageKey),
            clearedThisLaunch: false,
            isStopped: isStopped
        )
    }

    /// Flips true when the user taps a CTA on HomeView. In-memory only: a
    /// cold launch starts at Home — Merc greets the learner rather than
    /// dropping them mid-conversation — unless they were active moments ago
    /// (`resumeTab`), in which case it picks up where they were.
    /// DEBUG `-EnterShell` / `-EnterShellCurriculum` skip the Home doorman
    /// so screenshot tooling can reach the shell (no CLI way to tap CTAs).
    @State private var hasEnteredApp: Bool

    /// Which tab the shell should open on — set by the Home CTA the user
    /// chose ("Chat with Merc" → .chat, the next stop → .curriculum).
    @State private var entryTab: AppShellView.Tab

    /// The stop the shell should open on arrival — the first-run flow's
    /// "Start Lesson 1" or Home's next-stop CTA. Cleared when the user goes
    /// Home so a later "Chat with Merc" doesn't re-open it.
    @State private var entryLesson: Lesson?
    /// A tab a link asked for while the shell is already up (Spec R2: a
    /// launch enters the shell on Ask, so `entryTab` may be read already).
    @State private var requestedTab: AppShellView.Tab?
    /// The tab the user left when they tapped a Home button inside the
    /// shell: Home's Done button goes back there. Nil when Home is the way
    /// in (a launch, the first run), where Home shows no Done button.
    /// Cleared whenever the shell is entered.
    @State private var homeReturnTab: AppShellView.Tab?
    @State private var entryUnitTest: CurriculumFeature.Unit?

    /// Re-plans the reminders; shared with the shell's Progress hub.
    @State private var scheduler = NotificationScheduler(
        isRetired: AppEnvironment.retiresOlderReminders(flags: .launch, hasStudy: CoachFlag.platformRenders))
    @Environment(\.scenePhase) private var scenePhase

    /// The Daily Debate a Home card tap opened (full screen over Home).
    @State private var debateTarget: DailyDebateTarget?

    /// Where iOS stands on notifications, for the Home reminder card. Nil
    /// until checked.
    @State private var notificationPermission: ReminderCardStore.Permission?

    private let onReviewReminder: () -> Void

    /// - Parameter resumeTab: the tab to reopen on this cold launch
    ///   (`LaunchResume`), or nil to start at Home.
    /// - Parameter onReviewReminder: a tapped review reminder is about to open
    ///   Study. Links, lessons and the debate end the opening in `RootView`,
    ///   which sees them; this one goes straight to a tab.
    init(resumeTab: AppShellView.Tab? = nil, onReviewReminder: @escaping () -> Void = {}) {
        self.onReviewReminder = onReviewReminder
        let debugShell = Self.debugEntersShell
        _hasEnteredApp = State(initialValue: debugShell || resumeTab != nil)
        _entryTab = State(initialValue: Self.debugEntersCurriculum ? .curriculum : (resumeTab ?? .chat))
    }

    private static var debugEntersShell: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-EnterShell") || args.contains("-EnterShellCurriculum")
        #else
        return false
        #endif
    }

    private static var debugEntersCurriculum: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-EnterShellCurriculum")
        #else
        return false
        #endif
    }

    var body: some View {
        content
            .animation(.easeInOut(duration: 0.25), value: hasSeenOnboarding)
            .animation(.easeInOut(duration: 0.25), value: consentVersion)
            .animation(.easeInOut(duration: 0.25), value: gateClearedThisLaunch)
            .animation(.easeInOut(duration: 0.25), value: hasEnteredApp)
            .animation(.easeInOut(duration: 0.25), value: isStopped)
            // `mercurius://lesson/<id>` (a reminder's link) opens that lesson;
            // `mercurius://session` (the Live Activity's tap target) skips the
            // Home doorman and lands on the learning path, where the
            // in-progress lesson is the highlighted node. Neither shortcuts
            // the gate: the `content` order below checks it first.
            // `RootView` listens, and holds the link until this page is here.
            .onChange(of: env.pendingLink, initial: true) { _, url in
                guard let url else { return }
                env.pendingLink = nil
                follow(url)
            }
            .onChange(of: env.pendingLessonId) { _, _ in routePendingLesson() }
            #if os(iOS)
            .onChange(of: env.pendingDailyDebate) { _, _ in routePendingDailyDebate() }
            .onChange(of: env.dailyDebate.isVisible) { _, _ in routePendingDailyDebate() }
            .onChange(of: showsGate) { _, _ in routePendingDailyDebate() }
            #endif
            // The Daily Debate reminder follows the game: re-planned when
            // today's debate is finished (no reminder today), when the game
            // switches off (none at all), and when it comes back.
            .onChange(of: env.dailyDebate.reminderDay) { _, _ in refreshReminders() }
            .onAppear { wireDailyDebateReminders() }
            // The lesson player pilot: log the activation denominator once per
            // new install (docs/lesson-player-pilot/METRICS.md; local only),
            // as soon as the student agrees. Not before: it makes the random
            // install id, and nothing is made until then. Whether they are
            // new is read as the app opens, before the first run can end.
            .onAppear {
                if opensForNewLearner == nil {
                    opensForNewLearner = !hasSeenOnboarding && env.progressStore.totalCompleted() == 0
                }
            }
            .task(id: consentIsInForce) {
                guard consentIsInForce else { return }
                LessonPlayerTelemetry.shared.recordFirstOpenIfNeeded(
                    isNewLearner: opensForNewLearner ?? false,
                    playerEligible: env.lessonPlayerFlag.knownEnabled(for: LessonCatalog.library.lessonIds))
                // Agreeing again after a withdrawal isn't a new learner.
                opensForNewLearner = false
            }
            // Then refresh the server's switch, cached for the lessons opened
            // later — only once consent is recorded (at launch, or on the
            // limits screen in this launch), never from the gate.
            .task(id: fetchesLessonPlayerConfig) {
                guard fetchesLessonPlayerConfig else { return }
                await env.lessonPlayerFlag.refresh(using: { try await env.apiClient.lessonPlayerConfig() },
                                                   isNotServed: LessonPlayerFlag.isNotServed)
            }
            // Spec R2 coaching's switch, under the same consent rule: never
            // before consent, never in UI tests (they stay network-free and
            // so keep today's Socratic chat). Ask stays usable while it
            // loads: until it answers, the cached value (or off) holds.
            .task(id: fetchesLessonPlayerConfig) {
                guard fetchesLessonPlayerConfig, CoachFlag.platformRenders else { return }
                await env.coachFlag.refresh(using: { try await env.apiClient.coachConfig() },
                                            isNotServed: CoachFlag.isNotServed)
            }
            // Daily Debate's `/today`: only once consent is recorded, never
            // from the gate. Withdrawing consent switches it off again.
            .task(id: dailyDebateMayLoad) {
                await env.dailyDebate.activate(dailyDebateMayLoad)
                #if DEBUG && os(iOS)
                if dailyDebateMayLoad, !showsGate,
                   ProcessInfo.processInfo.arguments.contains(AppEnvironment.dailyDebateDemoArgument),
                   env.dailyDebate.isVisible {
                    // Over Home or in the tabs, whichever is up.
                    env.pendingDailyDebate = true
                }
                #endif
            }
            .onAppear {
                // Every re-plan reads this week's lessons, so the weekly
                // nudges skip a week whose goal is met (AUD-36). It counts
                // the course the learner follows, read at each re-plan, so
                // a Basics learner's lessons count (and the Deep dive's
                // don't count for them).
                scheduler.weekProgress = { [progress = env.progressStore, tracks = env.trackStore] in
                    Self.weekProgress(WeeklyPlan.compute(progress: progress, track: tracks.track))
                }
                #if os(iOS) || os(macOS)
                // Before this, a reminder tapped at cold launch is held by
                // the router; setting the handler delivers it.
                NotificationRouter.shared.onOpenLesson = { [env] lessonId in
                    env.pendingLessonId = lessonId
                }
                #endif
                #if os(iOS)
                // A tapped review reminder opens Study, where the review is.
                NotificationRouter.shared.onOpenStudy = { [onReviewReminder] in
                    onReviewReminder()
                    entryTab = .study
                    requestedTab = .study
                    hasEnteredApp = true
                }
                #endif
                routePendingLesson()
                refreshReminders()
                if !showsGate { env.coachTelemetry.sessionBegan() }
            }
            // Keep the reminders current (rotating Merc copy, streak defense,
            // the lesson a tap opens): re-plan on every foreground change,
            // after every chat that touches the streak, and whenever the next
            // stop may have moved.
            .onChange(of: scenePhase) { _, phase in
                refreshReminders()
                // "Clear saved topics" is final once the app is left.
                if phase == .background { env.studyBank.endUndo() }
                // Leaving the app from inside the shell counts as activity,
                // so reopening it shortly after resumes there.
                if phase == .background, hasEnteredApp, !showsGate {
                    env.lastActivityStore.touch()
                }
                if phase == .background { Task { await env.usage.flush() } }
                // Permission may have changed in the iOS Settings app. And
                // the server's streak may have moved without the cache (a
                // chat turn that failed mid-stream): seed it again if the
                // last seed is old, before Home says a streak ended.
                if phase == .active {
                    // Spec R2 §10: a later day's first session is a return
                    // (local log only). Never behind the gate.
                    if !showsGate { env.coachTelemetry.sessionBegan() }
                    Task { await refreshNotificationPermission() }
                    if !showsGate { Task { await env.reseedStreakIfStale() } }
                    Task { await env.dailyDebate.foreground() }
                }
            }
            .modifier(ClockChanges(onChange: { refreshReminders() }))
            .onChange(of: env.streakStore.lastUpdatedAt) { _, _ in refreshReminders() }
            .onChange(of: env.progressStore.revision) { _, _ in refreshReminders() }
            // Withdrawing consent cancels at once; agreeing re-plans.
            .onChange(of: consentVersion) { _, _ in refreshReminders() }
            .onChange(of: gateClearedThisLaunch) { _, _ in refreshReminders() }
            .onChange(of: env.coachFlag.isOn) { _, _ in refreshReminders() }
            // The under-13 stop: cancel them, and forget where a link or a
            // reminder was about to go. `AppEnvironment` ends the rest.
            .onChange(of: isStopped) { _, stopped in
                guard stopped else { return }
                refreshReminders()
                env.pendingLessonId = nil
                entryLesson = nil
                entryUnitTest = nil
                // Also when a debate is what found it: nothing may cover the
                // stop screen.
                env.pendingDailyDebate = false
                debateTarget = nil
            }
            // Consent given in this launch: the launch hold skipped the
            // streak seed (it never fetches before consent), so run it now.
            // Entering the shell retries one that failed.
            .task(id: showsGate) {
                guard !showsGate else { return }
                await refreshNotificationPermission()
                await env.seedStreakIfNeeded()
            }
            // The server turned answer first on while Home was up, or the gate
            // cleared with nothing else chosen: Ask. A debate open over Home is
            // finished first (Home, and its cover, would go).
            .onChange(of: homeIsGone && !showsGate && debateTarget == nil, initial: true) { _, opensAsk in
                guard opensAsk, !hasEnteredApp, debateTarget == nil else { return }
                entryTab = .chat
                hasEnteredApp = true
            }
            .onChange(of: hasEnteredApp) { _, entered in
                // Home's Done only offers the way back from this one visit.
                if entered {
                    homeReturnTab = nil
                    // Home's cover went with it: don't reopen it next visit.
                    debateTarget = nil
                }
                guard !showsGate else { return }
                Task {
                    if entered {
                        await env.seedStreakIfNeeded()
                    } else {
                        // Back on Home: the Progress hub may have asked already.
                        await refreshNotificationPermission()
                    }
                }
            }
    }

    private func follow(_ url: URL) {
        if let lessonId = LessonDeepLink.lessonId(from: url) {
            env.pendingLessonId = lessonId
            return
        }
        // `mercurius://daily-debate` (the Daily Debate reminder's target)
        // opens today's debate once the gate is clear. The Mac's debate
        // screens come with PR E.
        #if os(iOS)
        if DailyDebateDeepLink.matches(url) {
            env.pendingDailyDebate = true
            return
        }
        #endif
        guard url.scheme == "mercurius", url.host == "session" else { return }
        entryTab = .curriculum
        requestedTab = .curriculum
        hasEnteredApp = true
    }

    /// The consent gate / first-run flow — the same one on iPhone and Mac.
    private var onboardingFlow: some View {
        OnboardingFlow(
            mode: hasSeenOnboarding ? .gateOnly : .full,
            gate: env.gate,
            reminderStore: env.reminderStore,
            scheduler: scheduler,
            streakStore: env.streakStore,
            reminderCardStore: env.reminderCardStore,
            onStartLesson1: { track in
                // The card the learner tapped is their course from now on
                // (switchable on the path, or the Mac's sidebar).
                env.trackStore.choose(track)
                let lesson1 = track.units.first?.lessons.first
                entryTab = .curriculum
                entryLesson = lesson1
                hasEnteredApp = true
                gateClearedThisLaunch = true
                #if os(macOS)
                if let lesson1 { env.macShell.openLesson(lesson1) }
                #endif
            },
            onJustChat: {
                entryTab = .chat
                hasEnteredApp = true
                gateClearedThisLaunch = true
                #if os(macOS)
                env.macShell.openChat()
                #endif
            },
            onGateCleared: {
                gateClearedThisLaunch = true
                // Spec R2: a re-consent lands on Ask, as a launch does.
                if Self.landsOnAsk(env: env) {
                    entryTab = .chat
                    hasEnteredApp = true
                }
            },
            landsOnAskNow: Self.landsOnAsk(env: env),
            resolveAskLanding: { await resolveAskLanding() },
            short: env.r2Flags.isOn(.shortOnboarding),
            mentionsUsage: env.usage.isOffered,
            welcomeLead: env.r2Flags.isOn(.identityCopy)
                ? IdentityCopy.welcome(canAnswerFirst: CoachFlag.platformRenders, coaching: env.coachFlag.known) : nil,
            courses: YourPathCopy.order.filter { env.trackStore.offers($0) },
            onAgreed: { env.usage.agreed(isFirstRun: !hasSeenOnboarding) },
            onFinished: { env.usage.finishedOnboarding() }
        )
    }

    /// Spec R2 (DESIGN §1, §8): right after a first run's consent, ask the
    /// server for the coaching switch, waiting at most
    /// `OnboardingFlow.askLandingWait`; past that the cached value (off on a
    /// fresh install) decides and the fetch lands whenever it finishes. UI
    /// tests never fetch (they stay network-free, coaching off, Your path).
    private func resolveAskLanding() async -> Bool {
        guard CoachFlag.platformRenders else { return false }
        let fetches = Self.fetchesLessonPlayerConfig(consentVersion: ConsentGate.currentVersion,
                                                     clearedThisLaunch: true,
                                                     arguments: ProcessInfo.processInfo.arguments)
        if fetches {
            await LaunchWork.waitAtMost(OnboardingFlow.askLandingWait) { [env] in
                await env.coachFlag.refresh(using: { try await env.apiClient.coachConfig() },
                                            isNotServed: CoachFlag.isNotServed)
            }
        }
        return Self.landsOnAsk(env: env)
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        // The Mac window is one NavigationSplitView for its whole life: the
        // gate shows in its detail column (sidebar hidden) until consent is
        // current, then Today, the path by unit and the chats take over. No
        // Home doorman — Today is a sidebar row.
        MacShellView(
            shell: env.macShell,
            gate: showsGate ? AnyView(onboardingFlow) : nil,
            scheduler: scheduler,
            onConsentWithdrawn: {
                ReminderEnabler.disableAll(store: env.reminderStore, scheduler: scheduler)
                // No Daily Debate call before consent is given again (the
                // reset just queued a reload under the new identity).
                env.dailyDebate.deactivate()
                env.gate.withdrawConsent()
                gateClearedThisLaunch = false
                env.lastActivityStore.lastTab = nil
            },
            // Today's weekly-nudge offer, decided as for the iPhone's Home.
            todayReminders: MacTodayReminders(
                shows: !env.reminderCardStore.isQuiet && showsWeeklyCard,
                onAccept: acceptReminders,
                onDismiss: { env.reminderCardStore.markHandled() }
            )
        )
        .onAppear { env.macShell.scheduler = scheduler }
        // A `mercurius://` link (a reminder's lesson) goes to this window
        // rather than opening a second one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #else
        if showsGate {
            onboardingFlow
                .transition(.opacity)
        } else if hasEnteredApp {
            AppShellView(
                apiClient: env.apiClient,
                sessionIdentity: env.sessionIdentity,
                chatStore: env.chatStore,
                themeStore: env.themeStore,
                streakStore: env.streakStore,
                achievementStore: env.achievementStore,
                reminderStore: env.reminderStore,
                progress: env.progressStore,
                progressSync: env.progressSync,
                trackStore: env.trackStore,
                lastActivityStore: env.lastActivityStore,
                reviewPromptStore: env.reviewPromptStore,
                scheduler: scheduler,
                pendingLessonId: $env.pendingLessonId,
                requestedTab: $requestedTab,
                initialTab: entryTab,
                initialLesson: entryLesson,
                initialUnitTest: entryUnitTest,
                onGoHome: goHome,
                // Withdrawing consent in Settings drops the user back onto the
                // gate (gate-only mode, since the first run already happened).
                // The entry stop/tab are cleared too — otherwise a first-run
                // "Start Lesson 1" would re-open Lesson 1 from "Chat with Merc"
                // after re-consenting. Withdrawal is a full deletion, so the
                // reminders go too, not just while the gate shows.
                onConsentWithdrawn: {
                    ReminderEnabler.disableAll(store: env.reminderStore, scheduler: scheduler)
                    // No Daily Debate call before consent is given again (the
                    // reset just queued a reload under the new identity).
                    env.dailyDebate.deactivate()
                    env.gate.withdrawConsent()
                    gateClearedThisLaunch = false
                    hasEnteredApp = false
                    entryLesson = nil
                    entryUnitTest = nil
                    entryTab = .chat
                    env.lastActivityStore.lastTab = nil
                }
            )
            .transition(.opacity)
        } else {
            let state = homeState
            HomeView(
                state: state,
                onStartNext: {
                    // Basics done: the Deep dive is the course from now on.
                    if state.primarySwitchesToDeepDive { env.trackStore.choose(.deepDive) }
                    startNext(state.primaryStop)
                },
                onStartChat: {
                    entryTab = .chat
                    hasEnteredApp = true
                },
                onOpenLessons: {
                    entryTab = .curriculum
                    hasEnteredApp = true
                },
                onStartPendingCheck: {
                    if let unit = state.pendingCheck { startNext(.unitTest(unit)) }
                },
                notice: homeNotice(streak: state.streak),
                onAcceptNotice: { acceptNotice(homeNotice(streak: state.streak)) },
                onDismissNotice: { dismissNotice(homeNotice(streak: state.streak)) },
                // Opened from the shell: back to the tab the student left.
                onDone: homeReturnTab.map { tab in
                    {
                        entryTab = tab
                        hasEnteredApp = true
                    }
                },
                dailyDebateCard: env.dailyDebate.isVisible
                    ? AnyView(DailyDebateHomeCard(center: env.dailyDebate) { debateTarget = $0 })
                    : nil
            )
            // Before the cover: Daily Debate keeps its own sizes.
            .largerText()
            .underFullScreen(debateTarget != nil)
            .fullScreenCover(item: $debateTarget) { target in
                DailyDebateView(center: env.dailyDebate, target: target) { debateTarget = nil }
            }
            // No reminder banners over the game (today's debate reminder
            // included): they go quietly to the list, as in a lesson.
            .onChange(of: debateTarget != nil) { _, playing in
                NotificationRouter.shared.isInLesson = playing
            }
            // Read once each time Home shows, not on every body pass: it
            // fetches the thread. Nothing can add a chat while Home is up.
            .onAppear {
                lastChat = HomeState.LastChat.latest(in: env.chatStore)
                // A new visit: one card may be answered again, and the
                // ended-streak line is decided afresh.
                noticeAnsweredThisVisit = false
                lapseThisVisit = nil
                decideLapse()
                Task { await env.reseedStreakIfStale() }
            }
            // Decided again once a seed lands, after a chat, and on a warm
            // resume onto Home (whose `onAppear` doesn't run again).
            .onChange(of: env.streakSeededAt) { _, _ in decideLapse() }
            .onChange(of: env.streakStore.lastUpdatedAt) { _, _ in decideLapse() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { decideLapse() }
            }
            .transition(.opacity)
        }
        #endif
    }

    // MARK: - Home

    /// The shell's way back to Home, where there is one.
    private var goHome: (@MainActor (AppShellView.Tab) -> Void)? {
        guard !homeIsGone else { return nil }
        return { returnTab in
            homeReturnTab = returnTab
            hasEnteredApp = false
            entryLesson = nil
            entryUnitTest = nil
            // Going Home on purpose isn't activity, and the next cold
            // launch should honour it rather than resume the shell.
            env.lastActivityStore.lastTab = nil
        }
    }

    private var homeState: HomeState {
        HomeState.build(
            // Only a streak the server confirmed recently and hasn't yet
            // ended — a stale cache would make Merc claim a dead streak.
            streak: env.streakStore.isCurrentAlive ? env.streakStore.current : 0,
            progress: env.progressStore,
            track: env.trackStore.track,
            // The thread "Chat with Merc" reopens, read from this device only.
            lastChat: lastChat,
            // An unpassed check doesn't hold Home once the next unit is open.
            movesPastPendingCheck: true,
            studyDaysLine: studyDaysLine
        )
    }

    private var studyDaysLine: String? {
        guard env.r2Flags.isOn(.studyDays),
              AppShellView.showsStudyTabs(coachOn: env.coachFlag.isOn, hasSavedStudy: env.studyBank.hasSavedData)
        else { return nil }
        let week = env.studyLoop.week
        return week.count > 0 ? week.line : nil
    }

    private func startNext(_ stop: MercuriusCurriculum.PathStop?) {
        entryTab = .curriculum
        switch stop {
        case .lesson(let lesson):
            entryLesson = lesson
            entryUnitTest = nil
        case .unitTest(let unit):
            entryLesson = nil
            entryUnitTest = unit
        case nil:
            entryLesson = nil
            entryUnitTest = nil
        }
        hasEnteredApp = true
    }

    /// The weekly nudges (after the first finished lesson) on the
    /// iPhone's Home and the Mac's Today, decided the same way.
    private var showsWeeklyCard: Bool {
        ReminderCardStore.shows(
            weeklyEnabled: env.reminderStore.weeklyEnabled,
            dailyEnabled: env.reminderStore.enabled,
            handled: env.reminderCardStore.isHandled || scheduler.isRetired,
            onboardingComplete: hasSeenOnboarding,
            hasFinishedLesson: env.progressStore.totalCompleted(in: .deepDive)
                + env.progressStore.totalCompleted(in: .basics) > 0,
            permission: notificationPermission
        )
    }

    /// Home's one card, if any. `streak` is the live streak Home shows (0
    /// on Basics, and once it has ended).
    private func homeNotice(streak: Int) -> HomeNotice? {
        HomeNotice.resolve(
            quiet: env.reminderCardStore.isQuiet,
            answeredThisVisit: noticeAnsweredThisVisit,
            endedStreak: lapseThisVisit,
            showsStreakOffer: ReminderCardStore.showsStreakOffer(
                streak: streak,
                dailyEnabled: env.reminderStore.enabled,
                handled: env.reminderCardStore.streakOfferHandled || scheduler.isRetired,
                permission: notificationPermission
            ),
            showsWeeklyCard: showsWeeklyCard
        )
    }

    /// The ended-streak line for this visit (`HomeNotice.lapseForVisit`):
    /// kept while it still holds, else shown once a recent seed confirms the
    /// streak ended, and recorded as shown when it first appears. Not while
    /// another card is up: Home swaps no card for another under the
    /// student's thumb.
    private func decideLapse() {
        let state = homeState
        if lapseThisVisit == nil, homeNotice(streak: state.streak) != nil { return }
        let decided = HomeNotice.lapseForVisit(
            showing: lapseThisVisit,
            ended: env.streakStore.endedStreak(),
            seedConfirmed: StreakSeedPolicy.isConfirmed(seededAt: env.streakSeededAt, now: Date()),
            answeredThisVisit: noticeAnsweredThisVisit,
            track: env.trackStore.track,
            store: env.reminderCardStore
        )
        if let decided, decided != lapseThisVisit {
            env.reminderCardStore.markLapseNoticeShown(decided.lapsedAt)
        }
        lapseThisVisit = decided
    }

    private func acceptNotice(_ notice: HomeNotice?) {
        if notice != nil { noticeAnsweredThisVisit = true }
        switch notice {
        case .weeklyReminders: acceptReminders()
        case .streakReminder: acceptStreakReminder()
        case .streakEnded, nil: break
        }
    }

    private func dismissNotice(_ notice: HomeNotice?) {
        if notice != nil { noticeAnsweredThisVisit = true }
        switch notice {
        case .weeklyReminders: env.reminderCardStore.markHandled()
        case .streakReminder: env.reminderCardStore.markStreakOfferHandled()
        case .streakEnded: lapseThisVisit = nil
        case nil: break
        }
    }

    /// The daily streak reminder, from Home's offer: asks for permission
    /// (the student just tapped "Remind me") and turns on only that one.
    private func acceptStreakReminder() {
        env.reminderCardStore.markStreakOfferHandled()
        Task {
            _ = await ReminderEnabler.enable(
                .daily,
                store: env.reminderStore,
                scheduler: scheduler,
                streakStore: env.streakStore,
                nextLessonId: env.progressStore.nextLessonId(in: env.trackStore.track)
            )
        }
    }

    private func acceptReminders() {
        env.reminderCardStore.markHandled()
        Task {
            // Weekly only — the card promises twice a week, not a daily ping.
            _ = await ReminderEnabler.enable(
                .weekly,
                store: env.reminderStore,
                scheduler: scheduler,
                streakStore: env.streakStore,
                nextLessonId: env.progressStore.nextLessonId(in: env.trackStore.track)
            )
        }
    }

    // MARK: - Daily Debate reminders

    /// The Daily Debate reminder's wiring: the planner reads the game's day
    /// at every re-plan (none while it's off, none today once it's played);
    /// a tapped reminder opens the game; the result screen's ask turns the
    /// reminder on. Re-plans once wired (its own `onAppear`, so it doesn't
    /// depend on running after the main one).
    private func wireDailyDebateReminders() {
        scheduler.dailyDebate = { [reminders = env.reminderStore, debate = env.dailyDebate] in
            Self.debateReminderUpdate(enabled: reminders.debateEnabled, hour: reminders.debateHour,
                                      minute: reminders.debateMinute, day: debate.reminderDay,
                                      nextPuzzleDate: debate.nextPuzzleDate)
        }
        #if os(iOS)
        NotificationRouter.shared.onOpenDailyDebate = { [env] in
            env.pendingDailyDebate = true
        }
        env.dailyDebate.reminderHooks = Self.dailyDebateReminderHooks(
            reminderStore: env.reminderStore,
            scheduler: scheduler,
            streakStore: env.streakStore,
            nextLessonId: { [progress = env.progressStore, tracks = env.trackStore] in
                progress.nextLessonId(in: tracks.track)
            }
        )
        routePendingDailyDebate()
        #endif
        refreshReminders()
    }

    /// Today's debate was asked for (a tapped reminder): on Home, open it
    /// over Home; in the shell, the shell presents it.
    private func routePendingDailyDebate() {
        guard env.pendingDailyDebate, !hasEnteredApp else { return }
        switch DailyDebateLinkRoute.resolve(gateShowing: showsGate, visible: env.dailyDebate.isVisible,
                                            answered: env.dailyDebate.today != nil, covered: false) {
        case .wait: break
        case .drop: env.pendingDailyDebate = false
        case .open:
            env.pendingDailyDebate = false
            if debateTarget == nil { debateTarget = .today }
        }
    }

    // MARK: - Reminders + routing

    /// The weekly plan in the reminder planner's terms. A course with no
    /// lesson left (`projectedFinish == nil`) is finished: its weekly nudges
    /// would announce a lesson that isn't there.
    static func weekProgress(_ plan: WeeklyPlan) -> ReminderPlanner.WeekProgress {
        ReminderPlanner.WeekProgress(weekStart: plan.weekStart, done: plan.done, goal: plan.goal,
                                     courseFinished: plan.projectedFinish == nil)
    }

    private func refreshNotificationPermission() async {
        notificationPermission = await ReminderCardStore.notificationPermission()
    }

    private func refreshReminders() {
        // With answer first off nothing can be reviewed: the student's switch
        // and time are kept, and the older reminders are the ones in use.
        env.reviewPlan?.refresh(isPermitted: consentIsInForce && env.coachFlag.isOn)
        scheduler.isRetired = AppEnvironment.retiresOlderReminders(
            flags: .launch, hasStudy: CoachFlag.platformRenders && env.coachFlag.isOn)
        switch Self.reminderReplan(consentVersion: consentVersion, clearedThisLaunch: gateClearedThisLaunch,
                                   isStopped: isStopped) {
        case .plan:
            ReminderEnabler.refresh(
                store: env.reminderStore,
                scheduler: scheduler,
                streakStore: env.streakStore,
                nextLessonId: env.progressStore.nextLessonId(in: env.trackStore.track)
            )
        case .cancel:
            scheduler.cancel()
        }
    }

    /// A lesson was asked for while the shell isn't up: go in on the
    /// curriculum tab and let the shell present it (and clear it) on mount.
    /// The gate still comes first when it's showing.
    private func routePendingLesson() {
        guard env.pendingLessonId != nil, !hasEnteredApp else { return }
        entryLesson = nil
        entryUnitTest = nil
        entryTab = .curriculum
        hasEnteredApp = true
    }
}

/// The clock, the day or the time zone moved: pending reminders were planned
/// in the old one.
private struct ClockChanges: ViewModifier {
    let onChange: @MainActor () -> Void

    private static let names: [Notification.Name] = {
        var names: [Notification.Name] = [.NSSystemTimeZoneDidChange, .NSSystemClockDidChange, .NSCalendarDayChanged]
        #if os(iOS)
        names.append(UIApplication.significantTimeChangeNotification)
        #endif
        return names
    }()

    func body(content: Content) -> some View {
        content.onReceive(
            Publishers.MergeMany(Self.names.map { NotificationCenter.default.publisher(for: $0) })
                .receive(on: DispatchQueue.main)) { _ in onChange() }
    }
}
