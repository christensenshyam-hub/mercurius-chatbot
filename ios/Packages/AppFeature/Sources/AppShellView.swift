import Arcade
import SwiftUI
import StoreKit
import DesignSystem
import ChatFeature
import CurriculumFeature
import DailyDebateFeature
import MercuriusActivity
import NetworkingKit
import PersistenceKit
import SettingsFeature
import EngagementFeature
import LessonPlayer
import StudyFeature

/// The TabView host. Owns the selected-tab binding and, crucially, a
/// single shared `ChatViewModel` so switching tabs doesn't wipe the
/// conversation — and so lessons tapped in the Curriculum tab can
/// push a starter message into the existing chat.
///
/// Four tab-bar items:
/// - **Chat** and **Curriculum** are real navigation destinations.
/// - **New Chat** and **History** are *action* tab items: tapping
///   them fires a side effect (start a fresh conversation; present
///   the history sheet) and immediately reverts selection to the
///   previous tab. Pattern matches Instagram-style "+" buttons in
///   the tab bar — non-destinations rendered alongside destinations
///   because the user model is "common actions live in the bottom
///   bar."
/// - Settings stays as a sheet accessible from the Chat tab's
///   header. With answer first off, Home in the chat's More menu and on
///   the learning path returns the user to `HomeView`; with it on there is
///   no Home, and the empty Ask chat says its greeting and next step.
struct AppShellView: View {

    // MARK: - Dependencies (from AppEnvironment)

    let apiClient: APIClient
    let sessionIdentity: SessionIdentity
    let chatStore: ChatStore?
    let themeStore: ThemePreferenceStore
    let streakStore: StreakStore
    let achievementStore: AchievementStore
    let reminderStore: ReminderStore
    let progress: CurriculumProgressStore
    let progressSync: CurriculumProgressSync
    /// The learner's course (Basics or the Deep dive).
    let trackStore: CurriculumTrackStore
    let lastActivityStore: LastActivityStore
    let reviewPromptStore: ReviewPromptStore
    /// The entry view's scheduler (it owns the re-plan), shared with the
    /// Progress hub's reminder switches so their changes queue behind it.
    let scheduler: NotificationScheduler

    /// A lesson a tapped reminder asked for. Presented and cleared here while
    /// the shell is up.
    @Binding var pendingLessonId: String?

    /// A tab a link asked for while the shell is already up
    /// (`mercurius://session` → the learning path). Selected and cleared
    /// here. With Spec R2 a launch enters the shell on Ask at once, so the
    /// link can arrive after `initialTab` was read.
    @Binding var requestedTab: Tab?

    /// A stop to open as soon as the shell is up — the first-run flow's
    /// "Start Lesson 1", or Home's next-stop CTA. Presented exactly once
    /// (see `presentInitialStopIfNeeded`).
    let initialLesson: Lesson?
    let initialUnitTest: CurriculumFeature.Unit?

    /// Called when the user taps the Home button in the chat header or the
    /// learning path's bar, with the tab they left (`Tab.homeReturn`).
    /// `AppEntryView` wires this to flip `hasEnteredApp` back to
    /// false, which returns the user to `HomeView`, whose Done button
    /// brings them back to that tab. Nil where there is no Home
    /// (`AppEntryView.homeIsGone`): no button, and Ask greets instead.
    let onGoHome: (@MainActor (Tab) -> Void)?

    /// Called by Settings when the user withdraws the data-use agreement.
    /// `AppEntryView` wires this to reset `consentVersion`, which re-mounts
    /// the consent gate in place of this shell.
    let onConsentWithdrawn: (@MainActor () -> Void)?

    // MARK: - Shared state

    @State private var selectedTab: Tab
    @State private var chatModelHolder = LazyChatModel()
    /// Who comes and who goes in the chat: a full scene goes over the tab bar.
    @State private var handoff = HandoffController()
    #if os(iOS)
    @Environment(\.opening) private var opening
    #endif
    @State private var didPresentInitialStop = false

    /// Drives presentation of the Chat History sheet. Set to true by
    /// the `.history` tab-action; cleared by the row tap or the
    /// Close toolbar button.
    @State private var showChatHistory: Bool = false

    /// Drives the Progress hub sheet (streak / achievements),
    /// opened from the streak chip in the chat header.
    @State private var showProgress: Bool = false

    @Environment(\.requestReview) private var requestReview

    /// The certificates (the Progress hub's row, the course-complete card).
    @EnvironmentObject private var env: AppEnvironment

    /// Standby gamification (quiet progress) cache. Default-constructed, so
    /// `clientEnabled` is false — it makes no network calls and renders nothing
    /// unless the feature is explicitly turned on (client + server flags).
    @State private var gamificationStore = GamificationStore()

    /// The lesson currently presented in its own full-screen curriculum window
    /// (separate from the chat tab and the three modes). nil when none is open.
    @State private var activeLesson: Lesson?

    /// When `activeLesson` opened in the interactive lesson player (the pilot),
    /// its running attempt. Decided once, on open (`handleStartLesson`), so the
    /// experience can't change while the window is up.
    @State private var activePlayer: PlayerLaunch?

    #if os(iOS)
    /// Over the lesson's window as it comes up, on white (`LessonCurtain`).
    @State private var curtain: LessonCurtainRun?
    @State private var window = WindowHolder()
    @Environment(\.brandLook) private var look
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    #endif

    /// Daily Debate, opened from the Curriculum header's entry.
    @State private var debateTarget: DailyDebateTarget?

    /// The open lesson's game, over the lesson, which keeps its place.
    @State private var activeGame: ArcadeGame?

    /// The whole Arcade, from the learning path.
    @State private var showArcade = false
    #if DEBUG
    /// `-OpenArcade menu`, or a game's slug: the Arcade over the first screen,
    /// once.
    @State private var opensArcade = UserDefaults.standard.string(forKey: "OpenArcade") != nil
    #endif

    /// "Ask Merc" from the player: the live tutor in a sheet over the lesson.
    @State private var showAskMerc = false

    /// The unit whose cumulative unit test is presented full-screen. nil when
    /// none is open. Qualified because Foundation also exports a `Unit` type.
    @State private var activeUnitTest: CurriculumFeature.Unit?

    /// A unit check chosen from the lesson celebration. Both covers hang off
    /// the TabView and only one can be up, so it's presented once the lesson
    /// window has finished dismissing.
    @State private var queuedUnitTest: CurriculumFeature.Unit?

    /// A completion earned the App Store review prompt; it's asked once the
    /// lesson (and any unit check) has closed.
    @State private var reviewPrompt = ReviewPromptTiming()

    /// Bumped to close ChatView's own sheet (Settings, the quiz), which this
    /// view can't reach otherwise.
    @State private var chatSheetsDismissToken = 0

    /// The Live Activity is showing a finished unit's lingering win, which
    /// leaving the lesson must not clear.
    @State private var activityShowsWin = false

    /// The lesson whose Live Activity is running, so a streak confirmed
    /// mid-lesson can take the "Streak ends in" countdown off the card.
    @State private var activityLessonId: String?

    /// Raw values are stored (`LastActivityStore.lastTab`) and kept: `chat`
    /// is Ask and `curriculum` is Learn AI under Spec R2 (PROGRESS.md
    /// decision 11), so a resume from an older build lands in the same place.
    enum Tab: String, Hashable {
        case chat
        case history       // action: present chat-history sheet
        case newChat       // action: startNewConversation()
        case curriculum
        /// Spec R2 Pass 3: saved topics, reviews, tests, topic practice.
        case study
        /// Spec R2 Pass 3: independent results (the AI-literacy hub is a
        /// link inside it).
        case progress

        /// A real destination (not an action tab) — the only tabs worth
        /// reopening on a later launch.
        var isDestination: Bool {
            switch self {
            case .chat, .curriculum, .study, .progress: return true
            case .history, .newChat: return false
            }
        }

        /// Shown only with the Spec R2 tab bar.
        var needsStudyTabs: Bool { self == .study || self == .progress }

        /// The tab Home's Done button returns to when Home was opened from
        /// this one: itself, or Chat/Ask for an action tab (which is never
        /// a place to land).
        var homeReturn: Tab { isDestination ? self : .chat }
    }

    /// Spec R2 Pass 3 (spec §4): Ask · Study · Progress · Learn AI while
    /// coaching is on, and also while saved study data exists (so a server
    /// switch-off never hides what the student saved; practice then says it
    /// isn't available). Otherwise today's Chat · History · New Chat ·
    /// Curriculum, unchanged.
    private var showsStudyTabs: Bool {
        Self.showsStudyTabs(coachOn: env.coachFlag.isOn, hasSavedStudy: env.studyBank.hasSavedData)
    }

    static func showsStudyTabs(coachOn: Bool, hasSavedStudy: Bool) -> Bool {
        coachOn || hasSavedStudy
    }

    init(
        apiClient: APIClient,
        sessionIdentity: SessionIdentity,
        chatStore: ChatStore?,
        themeStore: ThemePreferenceStore,
        streakStore: StreakStore,
        achievementStore: AchievementStore,
        reminderStore: ReminderStore,
        progress: CurriculumProgressStore,
        progressSync: CurriculumProgressSync,
        trackStore: CurriculumTrackStore,
        lastActivityStore: LastActivityStore,
        reviewPromptStore: ReviewPromptStore,
        scheduler: NotificationScheduler,
        pendingLessonId: Binding<String?>,
        requestedTab: Binding<Tab?> = .constant(nil),
        initialTab: Tab = .chat,
        initialLesson: Lesson? = nil,
        initialUnitTest: CurriculumFeature.Unit? = nil,
        onGoHome: (@MainActor (Tab) -> Void)?,
        onConsentWithdrawn: (@MainActor () -> Void)? = nil
    ) {
        self.apiClient = apiClient
        self.sessionIdentity = sessionIdentity
        self.chatStore = chatStore
        self.themeStore = themeStore
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.reminderStore = reminderStore
        self.progress = progress
        self.progressSync = progressSync
        self.trackStore = trackStore
        self.lastActivityStore = lastActivityStore
        self.reviewPromptStore = reviewPromptStore
        self.scheduler = scheduler
        self._pendingLessonId = pendingLessonId
        self._requestedTab = requestedTab
        self.initialLesson = initialLesson
        self.initialUnitTest = initialUnitTest
        self.onGoHome = onGoHome
        self.onConsentWithdrawn = onConsentWithdrawn
        // Home's CTAs route here: "Chat with Merc" → .chat, the next stop →
        // .curriculum. Fresh @State each entry (the shell leaves the tree
        // when the user goes Home), so this always applies.
        _selectedTab = State(initialValue: initialTab)
    }

    /// Built on first use and kept for the shell's lifetime. Not
    /// `State(initialValue:)`: that evaluates its argument on every init, and
    /// the entry view re-inits the shell on each of its re-renders (a reply's
    /// streak stamp, a progress revision, every scene-phase change) — each
    /// would hydrate a thread from SwiftData and throw it away.
    private var chatModel: ChatViewModel {
        chatModelHolder.resolve { [env, apiClient] in
            let model = ChatViewModel(
                apiClient: apiClient,
                sessionIdentity: sessionIdentity,
                store: chatStore,
                streakStore: streakStore,
                achievementStore: achievementStore,
                remembersOpenThread: true
            )
            // Spec R2: answer first + "Merc asks", while the switch is on.
            // New ordinary chats start with the student's explicit choice
            // in Settings, else answer first.
            let flag = env.coachFlag
            model.configureCoach(
                isEnabled: { flag.isOn },
                tutoringDefault: { TutoringPreferenceStore.storedDefault(in: UserDefaultsPreferenceStore()) },
                retrier: apiClient,
                helper: apiClient
            )
            // Spec R2 Pass 3: eligible new questions' skills reach the
            // on-device study bank, only once the student opted in.
            model.configureStudy(env.studyBank)
            // R2 fixes, section 8 items 1 and 2.
            model.configureCommitFirst(isOn: env.r2Flags.isOn(.commitFirst))
            model.configureYourTurn(isOn: env.r2Flags.isOn(.yourTurnDefault))
            // Spec R2 §10: local pilot events (device only, no ids).
            model.configureTelemetry(env.coachTelemetry)
            return model
        }
    }

    // MARK: - Body

    var body: some View {
        tabView
        #if os(iOS)
        .underFullScreen(activeLesson != nil || activeUnitTest != nil || showArcade || debateTarget != nil)
        #endif
        // The selected tab's icon and label, and the text buttons below:
        // Night's readable indigo. The fill indigo drew the selected label
        // at 3.2:1 on its highlight.
        .tint(BrandAppearance.tint)
        #if os(iOS)
        .handoffCover(handoff)
        .background(WindowReader(holder: window))
        .onChange(of: scenePhase) { _, phase in if phase != .active { curtain = nil } }
        .onChange(of: isShellCovered || isPracticing || debateTarget != nil) { _, covered in
            if covered { handoff.interrupt() }
        }
        #endif
        .onChange(of: selectedTab) { oldValue, newValue in
            handoff.interrupt()
            handleSelection(from: oldValue, to: newValue)
            recordTab(newValue)
        }
        .onAppear {
            env.studyLauncher.noteProgress(env.studyLoop)
            // A resumed Study/Progress tab needs the Spec R2 tab bar.
            if selectedTab.needsStudyTabs, !showsStudyTabs { selectedTab = .chat }
            recordTab(selectedTab)
            presentInitialStopIfNeeded()
            presentPendingLesson()
            selectRequestedTab()
            #if DEBUG
            if opensArcade { (opensArcade, showArcade) = (false, true) }
            #endif
        }
        .onChange(of: requestedTab) { _, _ in selectRequestedTab() }
        .onChange(of: showsStudyTabs) { _, shown in
            if !shown, selectedTab.needsStudyTabs { selectedTab = .chat }
        }
        // Study and Progress start sessions; one presenter for both tabs.
        .studySheets(env.studyLauncher)
        // A reminder tapped while the shell is already up.
        .onChange(of: pendingLessonId) { _, _ in presentPendingLesson() }
        #if os(iOS) || os(macOS)
        // No reminder banners while a lesson, a unit check or the Daily
        // Debate game is on screen (retention audit finding 17): they go
        // quietly to the list. Only this onChange drives the flag in the
        // shell; it turns false again when the cover's state clears. No
        // `.onDisappear` reset here: presenting a `fullScreenCover` takes
        // this TabView out of the window, so an onDisappear would clear the
        // flag right as the lesson opens. The debate only quiets banners:
        // `isShellCovered` (review prompt, link routing) leaves it out.
        .onChange(of: Self.quietsBanners(shellCovered: isShellCovered || isPracticing, debateOpen: debateTarget != nil),
                  initial: true) { _, quiet in
            NotificationRouter.shared.isInLesson = quiet
        }
        #endif

        // Completion, mastery and merges move `revision`; the sync debounces
        // them into one PUT (and skips snapshots the server already holds).
        .onChange(of: progress.revision) { _, _ in progressSync.pushSoon() }
        .onChange(of: chatModel.phase) { _, phase in
            if phase == .sending { lastActivityStore.touch() }
        }
        // The lesson's first reply confirms today's streak: a card that was
        // counting down to the streak's end drops the countdown (AUD-37).
        .onChange(of: streakStore.lastUpdatedAt) { _, _ in refreshRunningLearningActivity() }
        .modifier(EffortRows(loop: env.studyLoop, achievements: achievementStore,
                             isShown: selectedTab == .chat && env.r2Flags.isOn(.effortRewards)))
        // A started lesson opens in its OWN full-screen curriculum window — not
        // the chat tab, not a new mode. The starter prompt is sent behind the
        // scenes (see CurriculumLessonView / ChatViewModel.beginLesson).
        // `fullScreenCover` is iOS-only; the app ships for iOS, and macOS is
        // just the SPM test host (where the lesson window isn't presented).
#if os(iOS)
        .fullScreenCover(item: $debateTarget) { target in
            DailyDebateView(center: env.dailyDebate, target: target) { debateTarget = nil }
        }
        // A tapped Daily Debate reminder: today's debate, once nothing
        // covers the shell and the game has loaded.
        .onAppear { presentPendingDailyDebate() }
        .onChange(of: env.pendingDailyDebate) { _, _ in presentPendingDailyDebate() }
        .onChange(of: env.dailyDebate.isVisible) { _, _ in presentPendingDailyDebate() }
        .onChange(of: isShellCovered) { _, _ in presentPendingDailyDebate() }
        .onChange(of: isPracticing) { _, _ in presentPendingDailyDebate() }
        .fullScreenCover(item: $activeLesson, onDismiss: lessonWindowDismissed) { lesson in
            lessonCover(lesson)
                .overlay {
                    if let curtain {
                        LessonCurtainView(run: curtain) { self.curtain = nil }.id(curtain.id)
                    }
                }
                .underFullScreen(activeGame != nil)
                .fullScreenCover(item: $activeGame) { game in
                    ArcadeScreen(startingAt: game, sections: .current(progress: progress, tracks: trackStore),
                                 doneLabel: "Done. Back to the lesson.", onDone: { activeGame = nil })
                }
        }
        // Its XP stays in the Arcade: account XP is off, and only the server
        // grants it, for moves it lists (a game isn't one). Playing completes
        // no lesson. A reward later takes `onFinish` (docs/arcade.md).
        .fullScreenCover(isPresented: $showArcade, onDismiss: presentReviewPromptIfDue) {
            ArcadeScreen(startingAt: Self.openArcadeGame, sections: .current(progress: progress, tracks: trackStore),
                         doneLabel: "Done. Back to your lessons.", onDone: { showArcade = false })
        }
        // On the same host as the lesson window, so the celebration's "Take
        // the Unit N check" can hand over without switching tabs.
        .fullScreenCover(item: $activeUnitTest, onDismiss: unitTestDismissed) { unit in
            unitTestCover(for: unit)
                // Unit Master is awarded here, where there is no thread to
                // put its row in.
                .earnedInset(achievementStore)
                // The pass that completed the course: "Get your certificate"
                // on the result, and its name sheet over the check.
                .certificateMasterySlot(env.certificates)
        }
#endif
        .sheet(isPresented: $showChatHistory) {
            // Wrapped in NavigationStack so ChatHistoryView gets
            // its title bar + filter pill chrome.
            NavigationStack {
                ChatHistoryView(
                    load: { chatModel.archivedConversations() },
                    onSelect: { id in
                        showChatHistory = false
                        // The thread opens in the Chat tab — land the user
                        // there even if they browsed history from another
                        // tab (otherwise the open is invisible).
                        selectedTab = .chat
                        // Defer the open slightly so the sheet
                        // dismissal animation runs cleanly before
                        // the chat thread re-renders behind it.
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(200))
                            await chatModel.openConversation(id: id)
                        }
                    },
                    onDelete: { id in
                        chatModel.deleteConversation(id: id)
                    },
                    coach: chatModel.coachEnabled,
                    newChatTutoring: chatModel.newChatTutoring
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { showChatHistory = false }
                            .accessibilityHint("Closes the chat history list")
                    }
                }
            }
            .largerText()
            .tint(BrandAppearance.tint)
        }
        .sheet(isPresented: $showProgress) {
            ProgressHubView(
                streakStore: streakStore,
                achievementStore: achievementStore,
                reminderStore: reminderStore,
                scheduler: scheduler,
                gamificationStore: gamificationStore,
                nextLessonId: progress.nextLessonId(in: trackStore.track),
                certificates: env.certificates,
                showsDailyDebate: env.dailyDebate.isVisible,
                onDailyDebateEnabled: { env.dailyDebate.noteReminderTurnedOn() },
                onDone: { showProgress = false }
            )
            .largerText()
            // Its Done button reads in Night's indigo; the reminder
            // switches tint themselves.
            .tint(BrandAppearance.tint)
        }
        // Brief, factual progress nudges (standby; inert unless the feature is on).
        .progressNudge(gamificationStore)
        // The launch hold already pulled progress; this catches up a shell
        // entered later (the sync skips a pull that ran moments ago).
        .task {
            chatModel.configureGamification(store: gamificationStore, provider: apiClient)
            await progressSync.pullOnLaunch()
            await refreshGamificationOnLaunch()
        }
    }

    /// Study days are on and there is a Progress tab: it holds everything the
    /// hub sheet does, so nothing opens the sheet.
    private var hasOneProgress: Bool { showsStudyTabs && env.r2Flags.isOn(.studyDays) }

    @ViewBuilder private var progressTab: some View {
        if hasOneProgress {
            LoopProgressView(launcher: env.studyLauncher, loop: env.studyLoop,
                             showsEffort: env.r2Flags.isOn(.effortRewards)) {
                ProgressHubSections(
                    streakStore: streakStore, achievementStore: achievementStore, reminderStore: reminderStore,
                    scheduler: scheduler, gamificationStore: gamificationStore,
                    nextLessonId: progress.nextLessonId(in: trackStore.track), certificates: env.certificates,
                    showsDailyDebate: env.dailyDebate.isVisible,
                    onDailyDebateEnabled: { env.dailyDebate.noteReminderTurnedOn() })
            }
        } else {
            StudyProgressView(
                launcher: env.studyLauncher,
                onOpenAILiteracy: { showProgress = true },
                showsEffort: env.r2Flags.isOn(.effortRewards),
                // The streak lives here, not in the chat's header.
                barItem: AnyView(StreakChip(streakStore: streakStore, inNavigationBar: true,
                                            action: { showProgress = true }))
            )
        }
    }

    /// The tab bar. With Spec R2 on: Ask, Study, Progress, Learn AI.
    /// Otherwise the earlier four items. History and New chat are in the
    /// chat's header with either.
    private var tabView: some View {
        TabView(selection: $selectedTab) {
            if showsStudyTabs {
                chatTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label("Ask", systemImage: "bubble.left.and.text.bubble.right") }
                    .tag(Tab.chat)
                StudyView(launcher: env.studyLauncher)
                    .largerText()
                    .modifier(WhiteTabBar())
                    .tabItem { Label(StudyCopy.studyTitle, systemImage: "books.vertical") }
                    .tag(Tab.study)
                progressTab
                    .largerText()
                    .modifier(WhiteTabBar())
                    .tabItem { Label(StudyCopy.progressTitle, systemImage: "chart.bar.xaxis") }
                    .tag(Tab.progress)
                curriculumTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label(CurriculumView<EmptyView>.tabTitle, systemImage: "book") }
                    .tag(Tab.curriculum)
            } else {
                chatTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right") }
                    .tag(Tab.chat)

                // The History tab is an action — the body just mirrors
                // the chat tab's content so the visual transition during
                // tap-then-revert doesn't flash empty. The sheet
                // attached below the TabView is what the user actually
                // sees once `showChatHistory` flips on.
                chatTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                    .tag(Tab.history)

                // Same pattern: action tab. `square.and.pencil` is the
                // standard iOS "compose / new" symbol — recognizable.
                chatTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label("New Chat", systemImage: "square.and.pencil") }
                    .tag(Tab.newChat)

                curriculumTab
                    .modifier(WhiteTabBar())
                    .tabItem { Label(CurriculumView<EmptyView>.tabTitle, systemImage: "book") }
                    .tag(Tab.curriculum)
            }
        }
    }

    /// One-shot: open `initialLesson` / `initialUnitTest` after the shell is in
    /// the hierarchy. Not `State(initialValue:)` — a `fullScreenCover(item:)`
    /// that is non-nil on the very first render can fail to present until its
    /// host is mounted. The short hop also lets the entry crossfade finish so
    /// the learning path is visibly underneath when the window slides up.
    private func presentInitialStopIfNeeded() {
        guard !didPresentInitialStop else { return }
        didPresentInitialStop = true
        guard initialLesson != nil || initialUnitTest != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard activeLesson == nil, activeUnitTest == nil else { return }
            if let initialLesson {
                handleStartLesson(initialLesson)
            } else if let initialUnitTest {
                handleStartUnitTest(initialUnitTest)
            }
        }
    }

    /// Open the lesson a tapped reminder named. Unknown or still-locked ids
    /// land on the learning path instead, where the frontier is highlighted.
    private func presentPendingLesson() {
        guard let lessonId = pendingLessonId else { return }
        pendingLessonId = nil
        let delay = Self.pendingLessonDelay(closingCover: activeUnitTest != nil || activeGame != nil || showArcade, fromTab: selectedTab)
        selectedTab = .curriculum
        // ChatView's own sheets, also when the lesson can't open: one would
        // stay up over the path.
        chatSheetsDismissToken += 1
        // Either course: a Basics reminder or link names a `b` id.
        guard CurriculumTrack.of(id: lessonId).map(trackStore.offers) ?? true,
              let unit = CurriculumTrack.unit(containingLesson: lessonId),
              let lesson = unit.lessons.first(where: { $0.id == lessonId }),
              progress.isLessonUnlocked(lesson, in: unit),
              activeLesson?.id != lessonId
        else { return }
        // Only one presentation can be up at a time; clear the way.
        showChatHistory = false
        showProgress = false
        activeUnitTest = nil
        activeGame = nil
        showArcade = false
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            handleStartLesson(lesson)
        }
    }

    /// How long `presentPendingLesson` waits before presenting. A sheet
    /// ChatView presented (Settings, the quiz) hangs off the Chat tab's
    /// content, not this TabView, so its close has to finish first, like a
    /// unit check's or a game's. From the Curriculum tab no such sheet can be up.
    static func pendingLessonDelay(closingCover: Bool, fromTab: Tab) -> Duration {
        closingCover || fromTab != .curriculum ? .milliseconds(600) : .milliseconds(250)
    }

    /// Select the tab a link asked for (a destination only), then clear it.
    private func selectRequestedTab() {
        guard let request = requestedTab else { return }
        requestedTab = nil
        guard let tab = Self.tab(forRequest: request, showsStudyTabs: showsStudyTabs) else { return }
        if tab == .study {
            // A tapped reminder: nothing may cover the review it is about. A
            // lesson stays; Study is behind it when it closes.
            showChatHistory = false
            showProgress = false
        }
        // A sheet of ChatView's would stay up over the other tab.
        if tab != .chat { chatSheetsDismissToken += 1 }
        selectedTab = tab
    }

    /// The tab a link's request selects: a destination this tab bar has.
    static func tab(forRequest tab: Tab, showsStudyTabs: Bool) -> Tab? {
        guard tab.isDestination, !tab.needsStudyTabs || showsStudyTabs else { return nil }
        return tab
    }

    /// Remember the destination tab for the cold-launch resume.
    private func recordTab(_ tab: Tab) {
        guard tab.isDestination else { return }
        lastActivityStore.lastTab = tab.rawValue
    }

    /// Refresh the standby gamification cache on launch. A no-op — and no
    /// network call — unless the client gate is on (see `GamificationStore`),
    /// so the default build's launch behavior is unchanged.
    private func refreshGamificationOnLaunch() async {
        guard let sid = try? sessionIdentity.current() else { return }
        await gamificationStore.refresh(using: apiClient, sessionId: sid)
        // Credit the daily return (idempotent per UTC day; server caps at 1/day).
        // No-op unless the feature is on — recordEvent is gated in the store.
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        await gamificationStore.recordEvent(
            using: apiClient, sessionId: sid,
            reason: .dailyReturn, sourceType: "daily", sourceId: today
        )
    }

    // MARK: - Tab selection

    /// Tab-bar tap handler. Real navigation tabs (`.chat`,
    /// `.curriculum`) just pass through. Action tabs (`.history`,
    /// `.newChat`) fire their side effect and revert `selectedTab`
    /// to wherever the user was before — so the action tab never
    /// stays "selected." Reverting triggers another `onChange` whose
    /// `newValue` is one of the real tabs, which falls through the
    /// switch with no further action — no infinite loop.
    private func handleSelection(from oldValue: Tab, to newValue: Tab) {
        switch newValue {
        case .history:
            showChatHistory = true
            selectedTab = oldValue == .history ? .chat : oldValue
        case .newChat:
            chatModel.startNewConversation()
            selectedTab = oldValue == .newChat ? .chat : oldValue
        case .chat, .curriculum, .study, .progress:
            break
        }
    }

    // MARK: - Tabs

    private var chatTab: some View {
        ChatView(
            model: chatModel,
            apiClient: apiClient,
            sessionIdentity: sessionIdentity,
            achievementStore: achievementStore,
            settingsPresenter: { [apiClient, sessionIdentity, themeStore, chatStore, chatModel,
                                  streakStore, achievementStore, progress, progressSync,
                                  reminderStore, scheduler, onConsentWithdrawn,
                                  certificates = env.certificates, lessonAttempts = env.lessonAttempts,
                                  homeOffers = env.reminderCardStore, studyBank = env.studyBank,
                                  reviews = env.reviewPlan, usage = env.usage,
                                  showsStudy = showsStudyTabs, dailyDebate = env.dailyDebate] in
                AnyView(
                    SettingsSheet(
                        sessionIdentity: sessionIdentity,
                        themeStore: themeStore,
                        chatStore: chatStore,
                        chatModel: chatModel,
                        // "Start Over" must also clear the on-device engagement
                        // + curriculum caches — they describe the OLD identity
                        // (streak, badges, resume pointers into deleted
                        // conversations) and would otherwise survive the reset.
                        streakStore: streakStore,
                        achievementStore: achievementStore,
                        progress: progress,
                        progressSync: progressSync,
                        // Deleting the data (or withdrawing consent) turns
                        // every reminder off.
                        reminderStore: reminderStore,
                        scheduler: scheduler,
                        // The server-side erasure behind "Delete my data".
                        sessionDeleter: apiClient,
                        onConsentWithdrawn: onConsentWithdrawn,
                        // The certificate name goes with the rest.
                        certificates: certificates,
                        lessonAttempts: lessonAttempts,
                        // Home's reminder offers can come back after a reset.
                        homeOffers: homeOffers,
                        // Spec R2 Pass 3: erased with the rest.
                        studyBank: studyBank,
                        reviews: reviews,
                        usage: usage,
                        showsStudySettings: showsStudy,
                        // Daily Debate's cached state and drafts.
                        dailyDebate: dailyDebate
                    )
                )
            },
            onShowHistory: { showChatHistory = true },
            onNewChat: { [chatModel] in chatModel.startNewConversation() },
            // The R2 tab bar has a Progress tab.
            onShowProgress: openProgressFromChat,
            onGoHome: goHome,
            askNextStep: askGreeting,
            dismissSheetsToken: chatSheetsDismissToken,
            isCovered: showChatHistory || showProgress,
            handoff: handoff
        )
        #if os(iOS)
        .mercHome { opening?.home = $0.middle }
        #endif
    }

    private var goHome: (@MainActor () -> Void)? {
        onGoHome.map { go in { go(selectedTab.homeReturn) } }
    }

    /// What Home said, for the empty Ask chat, where there is no Home.
    private var askGreeting: (@MainActor () -> AskNextStep?)? {
        guard onGoHome == nil else { return nil }
        return { nextStepInAsk }
    }

    private var nextStepInAsk: AskNextStep {
        let review = env.studyLauncher.readyReview
        let home = HomeState.build(streak: 0, progress: progress, track: trackStore.track, movesPastPendingCheck: true)
        let next = AskNext.decide(review: review.map { ($0.line, $0.title) }, home: home,
                                  hour: Calendar.current.component(.hour, from: Date()))
        return AskNextStep(line: next.line, actionTitle: next.title, actionHint: next.hint) {
            switch next.go {
            case .review: review?.start()
            case .path: openFromAsk(home)
            case .ask: break
            }
        }
    }

    /// The next stop opens over the learning path, as it did from Home.
    private func openFromAsk(_ home: HomeState) {
        if home.primarySwitchesToDeepDive { trackStore.choose(.deepDive) }
        selectedTab = .curriculum
        switch home.primaryStop {
        case .lesson(let lesson): handleStartLesson(lesson)
        case .unitTest(let unit): handleStartUnitTest(unit)
        case nil: break
        }
    }

    private var openProgressFromChat: (@MainActor () -> Void)? {
        guard !showsStudyTabs else { return nil }
        return { showProgress = true }
    }

    /// The path's bar: the one in-app way into Daily Debate outside Home (plan
    /// decision 8; it hides itself while the server says off), then Home.
    private var pathBarItems: AnyView? {
        guard pathHomeButton != nil || env.dailyDebate.isVisible else { return nil }
        return AnyView(HStack(spacing: BrandSpacing.sm) {
            DailyDebateEntryButton(center: env.dailyDebate,
                                   spellsOutTitle: trackStore.track == .basics) { debateTarget = .today }
            if let pathHomeButton { pathHomeButton }
        })
    }

    /// The path's Home button, where there is a Home. It sits in the
    /// navigation bar, as the chat header's controls do, not in an extra row
    /// of chrome above the switch (that row cost ~60 pt).
    private var pathHomeButton: AnyView? {
        guard let goHome else { return nil }
        return AnyView(
            Button(action: goHome) {
                // Basics keeps the word as well as the house: plain, labelled
                // buttons for beginners (docs/basics/CLIENTS.md). A toolbar
                // shows a Label's icon alone (on iOS 26 even with
                // .titleAndIcon), so Basics spells the pair out.
                if trackStore.track == .basics {
                    HStack(spacing: 6) {
                        Image(systemName: "house")
                        Text("Home")
                    }
                } else {
                    Label("Home", systemImage: "house")
                }
            }
            .accessibilityLabel("Home")
            .accessibilityHint("Return to the Mercurius home screen")
            // A bar has a fixed height: cap the word like the streak
            // chip, and offer the long-press magnifier above the cap.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityShowsLargeContentViewer()
        )
    }

    private var curriculumTab: some View {
        // This tab, Study and Progress set `.brandTheme(.merc)` inside their own
        // stacks. Set out here as well, it would cancel that one.
        CurriculumView(
            progress: progress,
            // The "Basics | Deep dive" switch; the path follows the choice.
            tracks: trackStore,
            onStartLesson: { handleStartLesson($0) },
            onStartUnitTest: handleStartUnitTest,
            trailingBarItem: pathBarItems,
            onStartLessonFrom: { handleStartLesson($0, from: $1) },
            isCovered: Self.coversPath(lesson: activeLesson, unitTest: activeUnitTest),
            topBar: {
                #if os(iOS)
                PracticeGameButton(PracticeGameOffer(title: "Arcade", detail: "Eight optional games about how AI works.") {
                    showArcade = true
                }, style: .row, identifier: "path.arcade")
                #endif
            }
        )
    }

    // MARK: - Unit test

    /// Curriculum tapped a unit's test → present it full-screen. All lessons
    /// in the unit are already complete — the row is locked otherwise.
    private func handleStartUnitTest(_ unit: CurriculumFeature.Unit) {
        progress.markUsed(CurriculumTrack.of(id: unit.id))
        lastActivityStore.touch()
        activeUnitTest = unit
    }

    /// The student passed a unit test → mark the unit mastered + award the
    /// badge. Idempotent, so a duplicate callback is harmless. The curriculum
    /// stays fully open — mastery is a checkpoint, not a gate.
    private func handleUnitMastered(_ unitId: String) {
        // The eighth unit's pass completes the course: its moment is kept
        // and the result shows "Get your certificate".
        env.certificates.recordingNewlyEarned { progress.markUnitMastered(unitId) }
        lastActivityStore.touch()
        achievementStore.award(AchievementCatalog.unitMaster)
        // Credit module completion (idempotent per unit). Gated/no-op when off.
        if let sid = try? sessionIdentity.current() {
            Task {
                await gamificationStore.recordEvent(
                    using: apiClient, sessionId: sid,
                    reason: .moduleCompleted, sourceType: "unit_test", sourceId: unitId
                )
            }
        }
    }

#if os(iOS)
    /// Builds the unit-test cover: looks up the unit's authored test and wires
    /// the server-backed defense grader. Falls back to a dismissable message if
    /// the test is somehow missing (every unit ships one, so this is defensive).
    @ViewBuilder
    private func unitTestCover(for unit: CurriculumFeature.Unit) -> some View {
        if let test = MercuriusCurriculum.unitTest(for: unit.id) {
            UnitTestView(
                unit: unit,
                test: test,
                gradeDefense: { answer in
                    let sid = try sessionIdentity.current()
                    // Crisis → support, 404 → unavailable, other API errors
                    // → their own copy (see `UnitDefenseGrading`).
                    return try await UnitDefenseGrading.grade {
                        try await apiClient.gradeUnitDefense(
                            sessionId: sid,
                            unitId: unit.id,
                            unitTitle: unit.title,
                            defensePrompt: test.defensePrompt,
                            answer: answer
                        )
                    }
                },
                onMastered: { unitId in handleUnitMastered(unitId) },
                onExit: { activeUnitTest = nil }
            )
        } else {
            VStack(spacing: BrandSpacing.md) {
                Text("This unit test isn't available right now.")
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                Button("Done") { activeUnitTest = nil }
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BrandColor.background.ignoresSafeArea())
        }
    }
#endif

    // MARK: - Lesson launch

    /// Curriculum tapped a lesson → open it in its own full-screen window
    /// (`.fullScreenCover` on `activeLesson`). The starter prompt is sent behind
    /// the scenes by `CurriculumLessonView`; the main chat tab is untouched.
    /// `disc`: the tapped stop, in global points, when the path opened it.
    private func handleStartLesson(_ lesson: Lesson, from disc: CGRect? = nil) {
        // Open-only. The lesson is NOT complete on open — it becomes "in
        // progress" once its conversation is created (the lesson view's
        // `onStarted` callback records the resume mapping), and only flips to
        // complete when the server reports demonstrated proficiency
        // (`handleLessonComplete`, below).
        progress.markOpened(lesson.id)
        lastActivityStore.touch()
        activePlayer = makePlayerLaunch(for: lesson)
        // A tapped reminder can swap the lesson under its game.
        activeGame = nil
        #if os(iOS)
        // Before the window is up: after, this is a picture of the lesson.
        if raiseCurtain(from: disc) {
            var atOnce = Transaction()
            atOnce.disablesAnimations = true
            withTransaction(atOnce) { activeLesson = lesson }
            return
        }
        #endif
        activeLesson = lesson
    }

    #if os(iOS)
    /// Puts the page's picture up for the lesson that is about to open over
    /// it. False when the window should slide in as the system does.
    private func raiseCurtain(from disc: CGRect?) -> Bool {
        guard let kind = LessonCurtain.kind(look: look, isUp: activeLesson != nil, origin: disc,
                                            isStill: reduceMotion || voiceOver),
              let picture = window.picture() else { return false }
        let run = LessonCurtainRun(kind: kind, picture: picture)
        curtain = run
        Task {
            try? await Task.sleep(for: .seconds(LessonCurtain.limit))
            if curtain?.id == run.id { curtain = nil }
        }
        return true
    }
    #endif

    // MARK: - Lesson player (pilot)

    /// Which experience the lesson opens in (`ExperienceResolver`): nil for the
    /// legacy chat lesson. iPhone and iPad only; the Mac keeps legacy lessons.
    private func makePlayerLaunch(for lesson: Lesson) -> PlayerLaunch? {
#if os(iOS)
        let library = LessonCatalog.library
        // A saved record from a newer build: leave it untouched and use the
        // legacy lesson rather than start over on top of it.
        guard !env.lessonAttempts.hasUnreadableRecord(for: lesson.id) else { return nil }
        let inputs = ExperienceInputs(
            playerEnabled: env.lessonPlayerFlag.isEnabled(for: lesson.id),
            playerAttempt: env.lessonAttempts.attempt(for: lesson.id),
            hasLegacyConversation: progress.resumeConversationId(for: lesson.id) != nil,
            lessonCompleted: progress.isCompleted(lesson.id)
        )
        let machine: LessonMachine?
        let resumed: Bool
        switch ExperienceResolver.decide(lessonId: lesson.id, inputs: inputs, library: library) {
        case .legacy:
            return nil
        case .resumePlayer(let attempt):
            machine = library.content(lessonId: attempt.lessonId, version: attempt.contentVersion)
                .flatMap { LessonMachine(content: $0, attempt: attempt) }
            resumed = true
        case .startPlayer(let version):
            machine = library.content(lessonId: lesson.id, version: version)
                .flatMap { LessonMachine(content: $0, attempt: LessonAttempt(lesson: $0, now: Date())) }
            resumed = false
        }
        guard let machine else { return nil }
        let model = LessonPlayerModel(machine: machine, host: playerHost(for: lesson), resumed: resumed)
        // The same session signals a started legacy lesson gives: Explorer
        // (not in Basics) and the Lock Screen card.
        if !BasicsCurriculum.isBasicsId(lesson.id) { achievementStore.award(AchievementCatalog.explorer) }
        startLearningActivity(for: lesson.id)
        return PlayerLaunch(lessonId: lesson.id, model: model)
#else
        return nil
#endif
    }

    private func playerHost(for lesson: Lesson) -> LessonPlayerHost {
        let attempts = env.lessonAttempts
        return LessonPlayerHost(
            saveAttempt: { attempts.save($0) },
            evaluate: { [apiClient, sessionIdentity] request in
                await LessonPlayerEvaluation.evaluate(request, apiClient: apiClient, sessionIdentity: sessionIdentity)
            },
            lessonCompleted: { content, _ in
                // One-time rewards once per learner (the ledger); a replay of
                // a lesson already complete grants nothing again. The existing
                // completion path is idempotent too.
                if attempts.shouldRecordCompletion(lessonId: content.lessonId,
                                                   progressShowsCompleted: progress.isCompleted(content.lessonId)) {
                    handleLessonComplete(content.lessonId)
                }
            },
            askMerc: { _ in showAskMerc = true },
            practiceGame: practiceGame(for: lesson),
            practice: { [apiClient, sessionIdentity, chatStore, streakStore, achievementStore] request in
                await LessonPlayerPractice.send(request) {
                    ChatViewModel(apiClient: apiClient, sessionIdentity: sessionIdentity, store: chatStore,
                                  streakStore: streakStore, achievementStore: achievementStore)
                }
            },
            unitShare: Self.unitShare(for: lesson, in: parentUnit(of: lesson.id), progress: progress),
            exit: { _ in activeLesson = nil },
            record: { [apiClient, sessionIdentity, streakStore, achievementStore] event in
                LessonPlayerTelemetry.shared.record(event)
                // Start, resume and completion count today toward the streak,
                // as a chat lesson's turns do.
                LessonPlayerActivity.report(event, apiClient: apiClient, sessionIdentity: sessionIdentity,
                                            streakStore: streakStore, achievementStore: achievementStore)
            },
            handoffs: .init(hasMet: { ModeDescriptionStore.hasMet($0) }, markMet: { ModeDescriptionStore.markMet($0) })
        )
    }

    /// The path is behind a window, and its motion waits for the way back.
    static func coversPath(lesson: Lesson?, unitTest: CurriculumFeature.Unit?) -> Bool { lesson != nil || unitTest != nil }

    /// How far through its unit the learner is, from before this lesson to
    /// whenever it is asked. Nil for Basics, whose finish stays quiet.
    static func unitShare(for lesson: Lesson, in unit: CurriculumFeature.Unit?,
                          progress: CurriculumProgressStore) -> (@MainActor () -> UnitShare?)? {
        guard !BasicsCurriculum.isBasicsId(lesson.id), let unit else { return nil }
        let before = progress.completedCount(in: unit)
        return {
            UnitShare(before: before, done: progress.completedCount(in: unit), total: unit.lessons.count)
        }
    }

    /// The lesson's optional game, when it has one.
    private func practiceGame(for lesson: Lesson) -> PracticeGameOffer? {
        ArcadeGame.forLesson(lesson.id).map { game in
            PracticeGameOffer(title: "Play \(game.title)", detail: game.practiceLine, art: game.practiceArt) { activeGame = game }
        }
    }

    /// The celebration's primary button: the next lesson swaps into this
    /// window; the unit check waits for the window to close
    /// (`lessonWindowDismissed`).
    private func advance(to stop: MercuriusCurriculum.PathStop?) {
        switch stop {
        case .lesson(let lesson):
            handleStartLesson(lesson)
        case .unitTest(let unit):
            if progress.isUnitTestUnlocked(unit) {
                queuedUnitTest = unit
            }
            activeLesson = nil
        case nil:
            activeLesson = nil
        }
    }

    /// The lesson window finished closing (not swapped for the next lesson):
    /// the session is over, so its Live Activity goes too — unless it's a
    /// finished unit's win, which lingers by design. Then the queued unit
    /// check, or the review prompt.
    private func lessonWindowDismissed() {
        // The course-complete card goes with the lesson that earned it, by
        // any way out (the certificate stays in Progress ▸ Certificates).
        env.certificates.justEarned = nil
        #if os(iOS)
        curtain = nil
        #endif
        guard activeLesson == nil else { return }
        activePlayer = nil
        showAskMerc = false
#if os(iOS)
        if !activityShowsWin {
            LearningActivityController.shared.endSession(immediately: true)
        }
#endif
        activityShowsWin = false
        activityLessonId = nil
        if let unit = queuedUnitTest {
            queuedUnitTest = nil
            handleStartUnitTest(unit)
            return
        }
        presentReviewPromptIfDue()
    }

    /// The unit check closed: the course-complete card goes with it (the
    /// certificate stays in Progress ▸ Certificates), then the review prompt.
    private func unitTestDismissed() {
        env.certificates.justEarned = nil
        presentReviewPromptIfDue()
    }

    /// Ask for an App Store review once nothing is covering the shell. The
    /// system decides whether the sheet actually shows.
    private func presentReviewPromptIfDue() {
        guard reviewPrompt.startIfClear(covered: isShellCovered) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            if reviewPrompt.askAfterSettling(covered: isShellCovered) {
                requestReview()
            }
        }
    }

    private var isShellCovered: Bool {
        Self.isShellCovered(
            lessonOpen: activeLesson != nil,
            unitTestOpen: activeUnitTest != nil,
            unitTestQueued: queuedUnitTest != nil,
            arcadeOpen: showArcade)
    }

    /// A lesson, unit check or the Arcade covers the shell, or a check is queued to
    /// open as the lesson window closes. Gates the review prompt and, via
    /// `NotificationRouter.isInLesson`, reminder banners.
    static func isShellCovered(lessonOpen: Bool, unitTestOpen: Bool, unitTestQueued: Bool, arcadeOpen: Bool = false) -> Bool {
        lessonOpen || unitTestOpen || unitTestQueued || arcadeOpen
    }

    /// A review or practice sheet is up (`studySheets`). Holds banners and the
    /// Daily Debate link; the review prompt has its own rules.
    private var isPracticing: Bool {
        env.studyLauncher.activeSession != nil || env.studyLauncher.singleSkill != nil
    }

    /// Reminder banners wait in the list while the shell is covered or the
    /// Daily Debate game is open (a reminder for today's debate would land
    /// on top of the round being played).
    static func quietsBanners(shellCovered: Bool, debateOpen: Bool) -> Bool {
        shellCovered || debateOpen
    }

    /// Open today's debate for a tapped Daily Debate reminder. Waits while a
    /// lesson, unit check or practice is open rather than pulling the student out;
    /// closes the chat's sheets first, as a lesson link does.
    private func presentPendingDailyDebate() {
        guard env.pendingDailyDebate else { return }
        switch DailyDebateLinkRoute.resolve(gateShowing: false, visible: env.dailyDebate.isVisible,
                                            answered: env.dailyDebate.today != nil,
                                            covered: isShellCovered || isPracticing) {
        case .wait: return
        case .drop: env.pendingDailyDebate = false
        case .open:
            env.pendingDailyDebate = false
            guard debateTarget == nil else { return }
            let sheetUp = showChatHistory || showProgress || selectedTab != .curriculum
            showChatHistory = false
            showProgress = false
            chatSheetsDismissToken += 1
            Task { @MainActor in
                if sheetUp { try? await Task.sleep(for: .milliseconds(600)) }
                debateTarget = .today
            }
        }
    }

    private static var isUITesting: Bool {
        AppEnvironment.testHookArguments(ProcessInfo.processInfo.arguments).contains(AppEnvironment.uiTestArgument)
    }

    /// The server signalled demonstrated proficiency (`[LESSON_COMPLETE]`).
    /// Mark the lesson complete + award the milestones. All idempotent, so a
    /// duplicate marker (or a later re-review) is harmless. We deliberately do
    /// NOT auto-dismiss the lesson window — the student reads the final feedback
    /// and taps Done; the curriculum row updates underneath them.
    private func handleLessonComplete(_ lessonId: String) {
        let isFirstCompletion = !progress.isCompleted(lessonId)
        // The 18th Basics lesson completes AI Basics: its moment is kept and
        // the complete screen shows "You finished AI Basics". A Deep-dive
        // lesson earns nothing here (its certificate is the unit checks'),
        // so every completion goes through it.
        env.certificates.recordingNewlyEarned { progress.markCompleted(lessonId) }
        lastActivityStore.touch()
        // Only a first completion counts toward the review prompt (the 3rd
        // and 10th); UI tests never ask.
        if isFirstCompletion, reviewPromptStore.recordCompletion(), !Self.isUITesting {
            reviewPrompt.earn()
        }
        // Basics has no badges or toasts (no game pressure, nothing that
        // vanishes before it can be read: BEGINNER_GUIDE §2.3, §2.5).
        if !BasicsCurriculum.isBasicsId(lessonId) {
            achievementStore.award(AchievementCatalog.explorer)
        }
        // Push the fresh count into the Live Activity (after markCompleted so
        // it reads the new state). The unit's last lesson completes the
        // activity — the win lingers on the Lock Screen.
        refreshLearningActivity(afterCompleting: lessonId)
        // Credit module completion (idempotent per lesson id). Gated/no-op off.
        if let sid = try? sessionIdentity.current() {
            Task {
                await gamificationStore.recordEvent(
                    using: apiClient, sessionId: sid,
                    reason: .moduleCompleted, sourceType: "lesson", sourceId: lessonId
                )
            }
        }
    }

    // MARK: - Live Activity

    /// Start the learning Live Activity for the lesson's unit: the ring tracks
    /// lessons-in-unit, the meta line this week's lessons against the goal,
    /// and a countdown to the end of the local day shows only while a live
    /// streak ends tonight (AUD-37). No-ops when the parent unit can't be
    /// resolved or the user has Live Activities off (the controller checks
    /// authorization).
    private func startLearningActivity(for lessonId: String) {
#if os(iOS)
        // Basics has no Lock Screen card: it shows the streak and a countdown.
        guard !BasicsCurriculum.isBasicsId(lessonId), let unit = parentUnit(of: lessonId) else { return }
        activityShowsWin = false
        activityLessonId = lessonId
        LearningActivityController.shared.startSession(
            title: "Unit \(unit.number) · \(unit.title)",
            state: learningState(in: unit)
        )
#endif
    }

    /// After a completion lands: last lesson in the unit → `complete`
    /// (lingering win); otherwise `update` with the new counts. Both no-op
    /// when no activity is running.
    private func refreshLearningActivity(afterCompleting lessonId: String) {
#if os(iOS)
        guard !BasicsCurriculum.isBasicsId(lessonId), let unit = parentUnit(of: lessonId) else { return }
        let state = learningState(in: unit)
        if state.lessonsDone >= state.lessonsTotal {
            LearningActivityController.shared.complete(state: state)
            activityShowsWin = true
            activityLessonId = nil
        } else {
            LearningActivityController.shared.update(state: state)
        }
#endif
    }

    /// Re-push the running lesson's card with fresh streak and week values.
    /// No-op when no lesson card is running (or it's a lingering win).
    private func refreshRunningLearningActivity() {
#if os(iOS)
        guard let lessonId = activityLessonId, !activityShowsWin,
              let unit = parentUnit(of: lessonId) else { return }
        LearningActivityController.shared.update(state: learningState(in: unit))
#endif
    }

    /// Whether a live streak ends tonight: the server confirmed it recently,
    /// today is the last day a chat still saves it (the reminders' window,
    /// counted in local days), and today isn't saved yet. Only then does the
    /// Live Activity show a countdown, labelled "Streak ends in" (AUD-37).
    static func streakEndsTonight(
        streak: Int,
        isFresh: Bool,
        confirmedToday: Bool,
        streakDay: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard isFresh, streak > 0, !confirmedToday, let streakDay else { return false }
        return ReminderPlanner.dailyHorizon(now: now, streakDay: streakDay, calendar: calendar) == 1
    }

    /// What the Live Activity counts down to: the end of the local day, or,
    /// while the streak is at risk, the server's cutoff if that comes first
    /// (west of New York it does: 9 PM in Los Angeles). "Streak ends in"
    /// then names the moment the streak really ends.
    static func activityDeadline(endOfDay: Date, saveDeadline: Date?, atRisk: Bool) -> Date {
        guard atRisk, let saveDeadline else { return endOfDay }
        return min(endOfDay, saveDeadline)
    }

    private func parentUnit(of lessonId: String) -> CurriculumFeature.Unit? {
        CurriculumTrack.unit(containingLesson: lessonId)
    }

    /// The celebration's next stop, resolved against progress so it never
    /// offers a unit check that is still locked, nor a finished lesson while
    /// the unit still has work. Both happen with gaps in a unit (legacy data
    /// from builds that marked lessons complete on open): the student goes to
    /// the unit's first unfinished lesson, else its unmastered check, else a
    /// plain review hop to the next lesson; after a unit's last lesson with
    /// nothing left to name, "Back to lessons" leads.
    @MainActor
    static func resolvedNextStop(
        after lessonId: String,
        progress: CurriculumProgressStore
    ) -> MercuriusCurriculum.PathStop? {
        if BasicsCurriculum.isBasicsId(lessonId) {
            return basicsNextStop(after: lessonId, progress: progress)
        }
        guard let stop = MercuriusCurriculum.nextStop(after: lessonId),
              let unit = MercuriusCurriculum.unit(containingLesson: lessonId)
        else { return nil }
        switch stop {
        case .lesson(let next) where !progress.isCompleted(next.id):
            return stop
        case .unitTest where progress.isUnitTestUnlocked(unit) && !progress.isUnitMastered(unit.id):
            // A mastered unit's check is never offered again (Home's
            // frontier skips it too): its last lesson ends on "Back to lessons".
            return stop
        default:
            break
        }
        if let gap = unit.lessons.first(where: { $0.id != lessonId && !progress.isCompleted($0.id) }) {
            return .lesson(gap)
        }
        if progress.isUnitTestUnlocked(unit), !progress.isUnitMastered(unit.id) {
            return .unitTest(unit)
        }
        if case .lesson = stop { return stop }
        return nil
    }

    /// Basics' next lesson after `lessonId` (it has no unit checks): the next
    /// lesson in the unit while it isn't done; otherwise the first unfinished
    /// lesson of Basics, so finishing a unit carries on into the next one.
    /// Nil once every other lesson is done.
    @MainActor
    static func basicsNextStop(
        after lessonId: String,
        progress: CurriculumProgressStore
    ) -> MercuriusCurriculum.PathStop? {
        if let next = CurriculumTrack.basics.lesson(after: lessonId), !progress.isCompleted(next.id) {
            return .lesson(next)
        }
        for unit in BasicsCurriculum.units {
            for lesson in unit.lessons where lesson.id != lessonId
                && !progress.isCompleted(lesson.id) && progress.isLessonUnlocked(lesson, in: unit) {
                return .lesson(lesson)
            }
        }
        return nil
    }

    /// The path's next stop in the celebration's plain-value form
    /// (ChatFeature can't see the curriculum).
    static func celebrationStop(_ stop: MercuriusCurriculum.PathStop) -> LessonCompleteOverlay.NextStop {
        switch stop {
        case .lesson(let lesson):
            return .lesson(number: lesson.number, title: lesson.title)
        case .unitTest(let unit):
            return .unitTest(unitNumber: unit.number, unitTitle: unit.title)
        }
    }

#if os(iOS)
    /// Snapshot the unit's progress into the activity's content state.
    /// `level` carries the unit number + 1 (the activity's copy reads it back
    /// as the unit), so `lessonsToLevel` is simply the lessons left in it.
    private func learningState(in unit: CurriculumFeature.Unit) -> LearningActivityAttributes.ContentState {
        let total = unit.lessons.count
        let done = progress.completedCount(in: unit)
        let endOfDay = Calendar.current.date(
            byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: Date())
        ) ?? Date().addingTimeInterval(3600)
        let week = WeeklyPlan.compute(progress: progress)
        // The streak as the chip shows it: 0 once it has lapsed on the server.
        let streak = streakStore.displayed
        let atRisk = Self.streakEndsTonight(
            streak: streak,
            isFresh: streakStore.isCurrentAlive,
            confirmedToday: streakStore.confirmedToday,
            streakDay: streakStore.lastConfirmedDay
        )
        let deadline = Self.activityDeadline(endOfDay: endOfDay, saveDeadline: streakStore.saveDeadline,
                                             atRisk: atRisk)
        let fraction: Double = total > 0 ? Double(done) / Double(total) : 0
        let level: Int = (Int(unit.number) ?? 0) + 1
        var state = LearningActivityAttributes.ContentState(
            phase: .active,
            lessonsDone: done,
            lessonsTotal: total,
            progress: fraction,
            streakCount: streak,
            level: level,
            lessonsToLevel: max(total - done, 0),
            deadline: deadline,
            lastUpdated: Date()
        )
        state.weekDone = week.done
        state.weekGoal = week.goal
        state.streakAtRisk = atRisk
        if env.r2Flags.isOn(.studyDays) { state.studyDays = env.studyLoop.week.count }
        return state
    }
#endif

    /// "UNIT 0X" label for the lesson's parent unit, for the lesson header;
    /// "BASICS UNIT X" for a Basics lesson.
    private func unitLabel(for lesson: Lesson) -> String {
        Self.unitLabel(forLessonId: lesson.id)
    }

    static func unitLabel(forLessonId lessonId: String) -> String {
        if let unit = BasicsCurriculum.unit(containingLesson: lessonId) {
            return "BASICS UNIT \(Int(unit.number) ?? 0)"
        }
        if let unit = MercuriusCurriculum.unit(containingLesson: lessonId) {
            return "UNIT \(unit.number)"
        }
        return "CURRICULUM"
    }

    // MARK: - Lesson window

    /// The lesson in its own full-screen window. A Basics lesson gets its
    /// beginner presentation (`BasicsLessonOptions`) and the learner's text
    /// size; a Deep-dive lesson is unchanged.
    @ViewBuilder
    private func lessonCover(_ lesson: Lesson) -> some View {
        if let launch = activePlayer, launch.lessonId == lesson.id {
            playerCover(launch, lesson: lesson)
        } else {
            legacyLessonCover(lesson)
        }
    }

    /// The pilot's interactive lesson, with "Ask Merc" opening the live tutor
    /// (the chat, in its current mode, unchanged) in a sheet above it.
    @ViewBuilder
    private func playerCover(_ launch: PlayerLaunch, lesson: Lesson) -> some View {
        LessonPlayerView(model: launch.model)
            .id(launch.model.machine.attempt.attemptId)
            .certificateLessonSlot(env.certificates, onDeepDive: deepDiveFromBasics)
            .earnedInset(achievementStore)
            .sheet(isPresented: $showAskMerc) {
                AskMercSheet(onClose: { showAskMerc = false }) {
                    ChatView(
                        model: chatModel,
                        apiClient: apiClient,
                        sessionIdentity: sessionIdentity,
                        achievementStore: achievementStore
                    )
                }
            }
    }

    @ViewBuilder
    private func legacyLessonCover(_ lesson: Lesson) -> some View {
        // One resolved value for the celebration's label AND its action.
        let next = Self.resolvedNextStop(after: lesson.id, progress: progress)
        let parentUnit = parentUnit(of: lesson.id)
        let isBasics = BasicsCurriculum.isBasicsId(lesson.id)
        CurriculumLessonView(
            lessonId: lesson.id,
            unitLabel: unitLabel(for: lesson),
            lessonNumber: lesson.number,
            title: lesson.title,
            objective: lesson.objective,
            starter: lesson.starter,
            resumeConversationId: Self.debugResumeOverride ?? progress.resumeConversationId(for: lesson.id),
            apiClient: apiClient,
            sessionIdentity: sessionIdentity,
            chatStore: chatStore,
            streakStore: streakStore,
            achievementStore: achievementStore,
            onStarted: { lessonId, convoId in
                LessonPlayerTelemetry.shared.recordLegacy("lesson_start", lessonId: lessonId)
                progress.markInProgress(lessonId, conversationId: convoId)
                // Explorer is "Started a structured curriculum lesson"
                // (Achievement.swift) — award it at start, matching the
                // copy and the web widget's semantics. Idempotent. Not in
                // Basics, which has no badges.
                if !isBasics {
                    achievementStore.award(AchievementCatalog.explorer)
                }
                // Surface the session on the Lock Screen / Dynamic Island.
                // Started here (not on open) so it only appears once a
                // conversation actually exists; re-starting on a later
                // lesson simply replaces the running activity.
                startLearningActivity(for: lessonId)
            },
            // A lesson picked up again (Home's Continue, a reminder, the
            // path) is a session too: the card closed with the window last
            // time, and without one here its unit's win never showed.
            onResumed: { lessonId in
                LessonPlayerTelemetry.shared.recordLegacy("lesson_resumed", lessonId: lessonId)
                startLearningActivity(for: lessonId)
            },
            onLessonComplete: { lessonId in
                LessonPlayerTelemetry.shared.recordLegacy("lesson_completed", lessonId: lessonId)
                handleLessonComplete(lessonId)
            },
            onExit: { activeLesson = nil },
            onAdvanceToNext: { advance(to: next) },
            completedInUnit: parentUnit.map { progress.completedCount(in: $0) } ?? 0,
            totalInUnit: parentUnit?.lessons.count ?? 0,
            nextStop: next.map(Self.celebrationStop),
            basics: isBasics ? Self.basicsOptions(for: lesson.id) : nil,
            practiceGame: practiceGame(for: lesson)
        )
        // The completion that finished AI Basics: "You finished AI Basics"
        // on the complete screen, and the certificate's name sheet over the
        // lesson. Inside the `.id`, so the next lesson starts without it.
        .certificateLessonSlot(env.certificates, onDeepDive: deepDiveFromBasics)
        // Swapping `activeLesson` to the next lesson must give a FRESH view
        // (new ChatViewModel + re-run of `beginOrResume`), not reuse this
        // one's @State. Keying on the lesson id forces that re-identity.
        .id(lesson.id)
    }

    /// The Basics certificate card's "Take the Deep dive": the Deep dive
    /// becomes the course and its next stop opens in place of the finished
    /// lesson. Nil (no button) once the Deep dive has nowhere left to go.
    private var deepDiveFromBasics: (() -> Void)? {
        guard let stop = HomeState.deepDiveLead(progress: progress, movesPastPendingCheck: true) else { return nil }
        return {
            trackStore.choose(.deepDive)
            advance(to: stop)
        }
    }

    /// What a Basics lesson shows beyond the reused lesson screen: "Try this
    /// today" for the completion.
    static func basicsOptions(for lessonId: String) -> BasicsLessonOptions {
        BasicsLessonOptions(wrapUp: basicsWrapUp(for: lessonId))
    }

    /// "Try this today" for a Basics lesson, with its message when it quotes one.
    static func basicsWrapUp(for lessonId: String) -> BasicsWrapUp? {
        BasicsCurriculum.tryThisToday(for: lessonId).map {
            BasicsWrapUp(tryThisToday: $0, message: BasicsCurriculum.tryThisTodayMessage(for: lessonId))
        }
    }

    /// The game DEBUG `-OpenArcade` names; nil is the menu.
    private static var openArcadeGame: ArcadeGame? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "OpenArcade").flatMap(ArcadeGame.init)
        #else
        nil
        #endif
    }

    /// DEBUG `-LessonSkipIntro`: a fake resume id skips a fresh lesson's
    /// intro (it falls through to a fresh start), as on the Mac.
    private static var debugResumeOverride: UUID? {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-LessonSkipIntro") ? UUID() : nil
        #else
        nil
        #endif
    }
}

/// Holds the shell's one `ChatViewModel`, made on first access.
@MainActor
final class LazyChatModel {
    private var model: ChatViewModel?

    func resolve(_ make: () -> ChatViewModel) -> ChatViewModel {
        if let model { return model }
        let made = make()
        model = made
        return made
    }
}

extension AppShellView {
    /// When an earned review prompt is asked: once every cover has closed,
    /// after a settle delay. The covers are checked again after the delay —
    /// the system sheet would land on anything presented meanwhile (a path
    /// node tapped, a reminder's lesson) — and a prompt that finds one waits
    /// for that cover to close instead.
    struct ReviewPromptTiming: Equatable {
        private(set) var isDue = false

        /// A first completion earned it.
        mutating func earn() {
            isDue = true
        }

        /// A cover closed: whether to start the settle delay now.
        mutating func startIfClear(covered: Bool) -> Bool {
            guard isDue, !covered else { return false }
            isDue = false
            return true
        }

        /// The settle delay is over: whether to ask now. A cover that went up
        /// during it re-arms the prompt for when that cover closes.
        mutating func askAfterSettling(covered: Bool) -> Bool {
            guard covered else { return true }
            isDue = true
            return false
        }
    }
}

/// The system's tab bar on a white page: white too, and there even when the
/// page isn't scrolled. Its places, names and sizes are the system's.
private struct WhiteTabBar: ViewModifier {
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white {
            content
                .toolbarBackground(BrandColor.background, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
