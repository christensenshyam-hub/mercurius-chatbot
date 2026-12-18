import SwiftUI
import LessonPlayer
import DesignSystem
import NetworkingKit
import PersistenceKit
import ChatFeature
import CurriculumFeature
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
///    with the next-stop and Chat with Merc CTAs.
///
/// 3. **App shell** — `hasEnteredApp`. The main `TabView`. Shown once the
///    user taps a CTA (or finishes the full first-run flow, which routes
///    straight in), or on a cold launch within `LaunchResume.window` of the
///    student's last activity. The chat header carries a Home button that
///    flips `hasEnteredApp` back to false so the user always has a way back.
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
    /// Home's "Pick up your last chat": read when Home appears
    /// (`HomeState.LastChat.latest`).
    @State private var lastChat: HomeState.LastChat?
    /// The certificate opened from a finished course's Home ("See your
    /// certificate").
    @State private var homeCertificate: CertificateKind?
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
            clearedThisLaunch: gateClearedThisLaunch
        )
    }

    private var fetchesLessonPlayerConfig: Bool {
        Self.fetchesLessonPlayerConfig(
            consentVersion: consentVersion,
            clearedThisLaunch: gateClearedThisLaunch,
            arguments: ProcessInfo.processInfo.arguments
        )
    }

    /// Pure gate decision (covered by AppEntryGateTests).
    static func showsGate(consentVersion: Int, hasSeenOnboarding: Bool, clearedThisLaunch: Bool) -> Bool {
        !clearedThisLaunch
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
    /// back once the student agrees.
    static func reminderReplan(consentVersion: Int, clearedThisLaunch: Bool) -> ReminderReplan {
        clearedThisLaunch || !ConsentGate.needsGate(storedVersion: consentVersion) ? .plan : .cancel
    }

    /// Pure consent guard for the lesson player pilot's config fetch
    /// (covered by AppEntryGateTests): no request reaches the server before
    /// consent, so a first run, the under-13 block, the paused screen and a
    /// withdrawn install never fetch it. Keyed on recorded consent, like the
    /// reminders, rather than `showsGate`: consent is recorded on the limits
    /// screen, so the switch can land during "Your path" before Lesson 1
    /// opens. UI tests stay network-free.
    static func fetchesLessonPlayerConfig(consentVersion: Int, clearedThisLaunch: Bool, arguments: [String]) -> Bool {
        reminderReplan(consentVersion: consentVersion, clearedThisLaunch: clearedThisLaunch) == .plan
            && !AppEnvironment.testHookArguments(arguments).contains(AppEnvironment.uiTestArgument)
    }

    /// The gate decision for a launch, read from the same defaults
    /// `@AppStorage` reads (argument domain included).
    static func gateShowsAtLaunch(defaults: UserDefaults = .standard) -> Bool {
        showsGate(
            consentVersion: defaults.integer(forKey: ConsentGate.storageKey),
            hasSeenOnboarding: defaults.bool(forKey: OnboardingFlow.storageKey),
            clearedThisLaunch: false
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
    @State private var entryUnitTest: CurriculumFeature.Unit?

    /// Re-plans the reminders; shared with the shell's Progress hub.
    @State private var scheduler = NotificationScheduler()
    @Environment(\.scenePhase) private var scenePhase

    /// Where iOS stands on notifications, for the Home reminder card. Nil
    /// until checked.
    @State private var notificationPermission: ReminderCardStore.Permission?

    /// - Parameter resumeTab: the tab to reopen on this cold launch
    ///   (`LaunchResume`), or nil to start at Home.
    init(resumeTab: AppShellView.Tab? = nil) {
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
            // `mercurius://lesson/<id>` (a reminder's link, or the Live
            // Activity's while its lesson is unfinished) opens that lesson;
            // `mercurius://session` (the Live Activity's otherwise) skips the
            // Home doorman and lands on the learning path, where the
            // in-progress lesson is the highlighted node. Neither shortcuts
            // the gate: the `content` order below checks it first.
            .onOpenURL { url in
                if let lessonId = LessonDeepLink.lessonId(from: url) {
                    env.pendingLessonId = lessonId
                    return
                }
                guard url.scheme == "mercurius", url.host == "session" else { return }
                entryTab = .curriculum
                hasEnteredApp = true
            }
            .onChange(of: env.pendingLessonId) { _, _ in routePendingLesson() }
            // The lesson player pilot: log the activation denominator once per
            // new install, right away (docs/lesson-player-pilot/METRICS.md;
            // local only).
            .task {
                LessonPlayerTelemetry.shared.recordFirstOpenIfNeeded(
                    isNewLearner: !hasSeenOnboarding && env.progressStore.totalCompleted() == 0,
                    playerEligible: env.lessonPlayerFlag.knownEnabled(for: LessonCatalog.library.lessonIds))
            }
            // Then refresh the server's switch, cached for the lessons opened
            // later — only once consent is recorded (at launch, or on the
            // limits screen in this launch), never from the gate.
            .task(id: fetchesLessonPlayerConfig) {
                guard fetchesLessonPlayerConfig else { return }
                await env.lessonPlayerFlag.refresh(using: { try await env.apiClient.lessonPlayerConfig() },
                                                   isNotServed: LessonPlayerFlag.isNotServed)
            }
            .onAppear {
                // Every re-plan asks whether a tapped daily reminder may open
                // the next lesson: not for a student who never started the
                // path (they chat; the banner invites a chat).
                scheduler.dailyOpensLesson = { [progress = env.progressStore, tracks = env.trackStore,
                                                attempts = env.lessonAttempts] in
                    ReminderTapRule.dailyOpensLesson(
                        progress: progress, track: tracks.track,
                        // Home's rule: a pilot-player attempt starts a lesson.
                        hasStartedAttempt: { attempts.attempt(for: $0) != nil }
                    )
                }
                // Every re-plan reads this week's lessons, so the weekly
                // nudges skip a week whose goal is met (AUD-36). It counts
                // the course the learner follows, read at each re-plan, so
                // a Basics learner's lessons count (and the Deep dive's
                // don't count for them).
                scheduler.weekProgress = { [progress = env.progressStore, tracks = env.trackStore] in
                    Self.weekProgress(WeeklyPlan.compute(progress: progress, track: tracks.track),
                                      frontier: progress.frontier(in: tracks.track))
                }
                // ...and the student's next lesson, so they name it.
                scheduler.nextUp = { [progress = env.progressStore, tracks = env.trackStore,
                                      attempts = env.lessonAttempts] in
                    ReminderPlanner.NextUp.resolve(
                        progress: progress, track: tracks.track,
                        // Home's rule: a pilot-player attempt starts a lesson.
                        hasStartedAttempt: { attempts.attempt(for: $0) != nil }
                    )
                }
                #if os(iOS) || os(macOS)
                // Before this, a reminder tapped at cold launch is held by
                // the router; setting the handler delivers it.
                NotificationRouter.shared.onOpenLesson = { [env] lessonId in
                    env.pendingLessonId = lessonId
                }
                #endif
                #if os(iOS)
                // App Shortcuts and Home Screen quick actions: held by the
                // router until now, like a reminder tapped at cold launch.
                AppShortcutRouter.shared.onAction = { openShortcut($0) }
                #endif
                routePendingLesson()
                refreshReminders()
            }
            // Keep the reminders current (rotating Merc copy, streak defense,
            // the lesson a tap opens): re-plan on every foreground change,
            // after every chat that touches the streak, and whenever the next
            // stop may have moved.
            .onChange(of: scenePhase) { _, phase in
                refreshReminders()
                // Leaving the app from inside the shell counts as activity,
                // so reopening it shortly after resumes there.
                if phase == .background, hasEnteredApp, !showsGate {
                    env.lastActivityStore.touch()
                }
                // Permission may have changed in the iOS Settings app. And
                // the server's streak may have moved without the cache (a
                // chat turn that failed mid-stream): seed it again if the
                // last seed is old, before Home says a streak ended.
                if phase == .active {
                    Task { await refreshNotificationPermission() }
                    if !showsGate { Task { await env.reseedStreakIfStale() } }
                }
            }
            .onChange(of: env.streakStore.lastUpdatedAt) { _, _ in refreshReminders() }
            // The achievement toasts read it for the day's streak save.
            .environment(env.streakStore)
            .onChange(of: env.progressStore.revision) { _, _ in refreshReminders() }
            .onChange(of: env.trackStore.track) { _, _ in refreshReminders() }
            // Withdrawing consent cancels at once; agreeing re-plans.
            .onChange(of: consentVersion) { _, _ in refreshReminders() }
            .onChange(of: gateClearedThisLaunch) { _, _ in refreshReminders() }
            // Consent given in this launch: the launch hold skipped the
            // streak seed (it never fetches before consent), so run it now.
            // Entering the shell retries one that failed.
            .task(id: showsGate) {
                guard !showsGate else { return }
                await refreshNotificationPermission()
                await env.seedStreakIfNeeded()
            }
            .onChange(of: hasEnteredApp) { _, entered in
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

    /// The consent gate / first-run flow — the same one on iPhone and Mac.
    private var onboardingFlow: some View {
        OnboardingFlow(
            mode: hasSeenOnboarding ? .gateOnly : .full,
            ageBlockStore: env.ageBlockStore,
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
            onGateCleared: { gateClearedThisLaunch = true }
        )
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
                consentVersion = 0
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
                initialTab: entryTab,
                initialLesson: entryLesson,
                initialUnitTest: entryUnitTest,
                onGoHome: {
                    hasEnteredApp = false
                    entryLesson = nil
                    entryUnitTest = nil
                    // Going Home on purpose isn't activity, and the next cold
                    // launch should honour it rather than resume the shell.
                    env.lastActivityStore.lastTab = nil
                },
                // Withdrawing consent in Settings drops the user back onto the
                // gate (gate-only mode, since the first run already happened).
                // The entry stop/tab are cleared too — otherwise a first-run
                // "Start Lesson 1" would re-open Lesson 1 from "Chat with Merc"
                // after re-consenting. Withdrawal is a full deletion, so the
                // reminders go too, not just while the gate shows.
                onConsentWithdrawn: {
                    ReminderEnabler.disableAll(store: env.reminderStore, scheduler: scheduler)
                    consentVersion = 0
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
                onOpenCertificate: { homeCertificate = $0 },
                notice: homeNotice(streak: state.streak),
                onAcceptNotice: { acceptNotice(homeNotice(streak: state.streak)) },
                onDismissNotice: { dismissNotice(homeNotice(streak: state.streak)) }
            )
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
            .sheet(item: $homeCertificate) { kind in
                CertificateSheet(center: env.certificates, kind: kind, onClose: { homeCertificate = nil })
            }
            // Leaving Home with the certificate open (an App Shortcut, a
            // tapped reminder or the Live Activity) takes the sheet with it,
            // so it doesn't come back by itself on the next Home visit.
            .onDisappear { homeCertificate = nil }
            .transition(.opacity)
        }
        #endif
    }

    // MARK: - Home

    private var homeState: HomeState {
        HomeState.build(
            // Only a streak the server confirmed recently and hasn't yet
            // ended — a stale cache would make Merc claim a dead streak.
            streak: env.streakStore.isCurrentAlive ? env.streakStore.current : 0,
            // Today already counted (on this day or the server's): Merc
            // stops asking for it, and never promises a chat would grow it.
            streakSavedToday: env.streakStore.savedToday && env.streakStore.isCurrentAlive,
            progress: env.progressStore,
            track: env.trackStore.track,
            // A pilot-player lesson (default-off flag) starts without a
            // conversation: its saved attempt counts as started.
            hasStartedAttempt: { [attempts = env.lessonAttempts] in attempts.attempt(for: $0) != nil },
            // The thread "Chat with Merc" reopens, read from this device only.
            lastChat: lastChat,
            // An unpassed check doesn't hold Home once the next unit is open.
            movesPastPendingCheck: true,
            // A finished course offers its certificate once it's earned.
            certificateEarned: { [certificates = env.certificates] in
                certificates.status($0)?.isEarned == true
            }
        )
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

    /// The weekly nudges (once the student has engaged: a finished lesson,
    /// a lesson in progress, or the recent chat Home offers to pick up) on
    /// the iPhone's Home and the Mac's Today, decided the same way.
    private var showsWeeklyCard: Bool {
        ReminderCardStore.shows(
            weeklyEnabled: env.reminderStore.weeklyEnabled,
            dailyEnabled: env.reminderStore.enabled,
            handled: env.reminderCardStore.isHandled,
            onboardingComplete: hasSeenOnboarding,
            // `lastChat` is Home's "Pick up your last chat", read as Home appears.
            hasEngaged: ReminderCardStore.hasEngaged(progress: env.progressStore, hasRecentChat: lastChat != nil),
            // The planner's rule (`weekProgress`), so the offer and the
            // nudges it turns on always agree.
            courseFinished: WeeklyPlan.compute(progress: env.progressStore,
                                               track: env.trackStore.track).projectedFinish == nil,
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
                handled: env.reminderCardStore.streakOfferHandled,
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

    // MARK: - Reminders + routing

    /// The weekly plan in the reminder planner's terms. A course with no
    /// lesson left (`projectedFinish == nil`) is finished: its weekly nudges
    /// would announce a lesson that isn't there. When `frontier` (the
    /// course's path frontier) is then a unit check, the nudge names it.
    static func weekProgress(_ plan: WeeklyPlan,
                             frontier: MercuriusCurriculum.PathStop? = nil) -> ReminderPlanner.WeekProgress {
        let finished = plan.projectedFinish == nil
        var nextCheck: String?
        if finished, case .unitTest(let unit) = frontier {
            nextCheck = HomeState.unitNumber(unit)
        }
        return ReminderPlanner.WeekProgress(weekStart: plan.weekStart, done: plan.done, goal: plan.goal,
                                            courseFinished: finished, nextCheckUnit: nextCheck)
    }

    private func refreshNotificationPermission() async {
        notificationPermission = await ReminderCardStore.notificationPermission()
    }

    private func refreshReminders() {
        switch Self.reminderReplan(consentVersion: consentVersion, clearedThisLaunch: gateClearedThisLaunch) {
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

    #if os(iOS)
    /// An App Shortcut or quick action: a lesson takes the reminder route; a
    /// tab is asked of the shell when it's up, or entered from Home. The
    /// gate still comes first when it's showing; the first-run flow ignores
    /// it (`ShortcutAction.isIgnored`).
    private func openShortcut(_ action: ShortcutAction) {
        guard !ShortcutAction.isIgnored(showsGate: showsGate, hasSeenOnboarding: hasSeenOnboarding) else { return }
        switch action.route(progress: env.progressStore, track: env.trackStore.track) {
        case .lesson(let lessonId):
            env.pendingLessonId = lessonId
        case .tab(let tab):
            if hasEnteredApp {
                AppShortcutRouter.shared.requestedTab = tab
            } else {
                entryLesson = nil
                entryUnitTest = nil
                entryTab = tab
                hasEnteredApp = true
            }
        }
    }
    #endif
}
