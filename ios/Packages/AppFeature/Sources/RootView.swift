import SwiftUI
import ChatFeature
import CurriculumFeature
import DesignSystem
#if DEBUG
import EngagementFeature
import MercuriusActivity
import NetworkingKit
import PersistenceKit
import StudyFeature
import LessonInteractives
#endif

/// Root view of the app. Focused on **bootstrap** only:
///
/// - `.loading`  — `AppGate.start()` reads the age range and, only when
///                 consent is already current, resolves the session identity
///                 (+ SwiftData container spinning up via `AppEnvironment`);
///                 then the streak seed and the progress pull run under the
///                 launch screen, so Home opens on fresh numbers.
/// - `.ready`    — hand off to `AppEntryView`, which owns the user-
///                 facing entry flow (Onboarding → Home → AppShell).
/// - `.failed`   — show a recoverable error with a Try-again CTA.
///                 Never crashes.
///
/// Intentionally does **not** know about onboarding, HomeView, or
/// the TabView. Those concerns live in `AppEntryView`, which keeps
/// this file small and keeps the bootstrap state machine readable.
public struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment

    @State private var bootstrapState: BootstrapState = .loading
    /// Decided once, as bootstrap finishes: the tab this cold launch resumes
    /// (`LaunchResume`), or nil for Home.
    @State private var resumeTab: AppShellView.Tab?

    /// First Light, while it covers the first screen (`FirstLightLaunch`).
    @State private var opening: FirstLightRun?
    #if os(iOS)
    /// Merc's short hello on every later open. Never on one with First Light.
    @State private var mercReturn: MercReturn = {
        #if DEBUG
        MercReturn(isOff: FirstLightLaunch.returnIsOff(ProcessInfo.processInfo.arguments))
        #else
        MercReturn()
        #endif
    }()
    #endif
    #if os(iOS)
    /// The violet opening of the other launches (`OpeningPolicy`).
    @State private var violet: OpeningRun?
    /// Whether it plays was settled, at the first frame.
    @State private var hasOpened = false
    @State private var tip = MercLaunchScreen.randomTip()
    /// First Light's sky is dark enough for a light clock.
    @State private var isDusk = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif
    /// The app was left since it opened: too late for an opening.
    @State private var wasLeft = false
    /// Nil until the gate has read the age range. Until then a launch that
    /// may open with First Light shows the same plain page as the system's
    /// launch screen, and never the usual welcome in front of it.
    @State private var opensPlain: Bool?

    private enum BootstrapState: Equatable {
        case loading
        case ready
        case failed(reason: String)
    }

    public init() {}

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    public var body: some View {
        #if DEBUG
        if let card = InteractiveLaunchOptions.current.gallery {
            // `-InteractiveGallery <slug>`: one card alone (both platforms).
            InteractiveGalleryView(id: card)
                .preferredColorScheme(BrandAppearance.colorScheme)
        } else if Self.opensLessonPreview && !Self.shellHostsPreviews {
            lessonPreview
        } else if ProcessInfo.processInfo.arguments.contains("-NotationGallery") {
            NotationGallery { StudyNotationGallery(questions: $0) }
                .preferredColorScheme(BrandAppearance.colorScheme)
        } else if MercDebug.gallery {
            // `-MercGallery YES`: every Merc move with a replay button.
            MercGalleryView()
        } else if ProcessInfo.processInfo.arguments.contains("-MercPreview") {
            MercPreviewView()
        } else if ProcessInfo.processInfo.arguments.contains("-ChatPreview") && !Self.shellHostsPreviews {
            chatPreview
        } else if ProcessInfo.processInfo.arguments.contains("-LiveActivityGallery") {
            liveActivityGallery
        } else if ProcessInfo.processInfo.arguments.contains("-UnitTestCrisisPreview") && !Self.shellHostsPreviews {
            unitTestCrisisPreview
        } else if ProcessInfo.processInfo.arguments.contains("-UnitTestPreview") && !Self.shellHostsPreviews {
            unitTestPreview
        } else if let mode = CertificateDebug.mode, !Self.shellHostsPreviews {
            certificatePreview(mode)
        } else if ProcessInfo.processInfo.arguments.contains("-QuizCrisisPreview") {
            QuizView(
                model: QuizViewModel(tools: CrisisPreviewTools(), sessionIdProvider: { "debug-preview" }),
                dismissAction: {}
            )
            .preferredColorScheme(BrandAppearance.colorScheme)
        } else {
            mainBody
        }
        #else
        mainBody
        #endif
    }

    #if DEBUG
    /// On the Mac, `-LessonPreview`, `-ChatPreview`, `-UnitTestPreview` and
    /// `-UnitTestCrisisPreview` open inside the window's shell (past the gate,
    /// sidebar and all — see `MacShellView`) rather than replacing the whole
    /// window as they do on iPhone.
    private static var shellHostsPreviews: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// `-LessonPreview`, or `-Interactive <slug>` (which implies it, with
    /// `-LessonSkipIntro` and `-LessonReplay`, for the card's lesson).
    static var opensLessonPreview: Bool {
        ProcessInfo.processInfo.arguments.contains("-LessonPreview") || InteractiveLaunchOptions.current.card != nil
    }

    /// The lesson the preview opens: the card's under `-Interactive
    /// <slug>`, else Unit 1, Lesson 1.
    static var previewLesson: (unit: CurriculumFeature.Unit, lesson: CurriculumFeature.Lesson)? {
        if let card = InteractiveLaunchOptions.current.card,
           let lessonID = InteractiveRegistry.spec(for: card)?.lessonID {
            for unit in MercuriusCurriculum.units {
                if let lesson = unit.lessons.first(where: { $0.id == lessonID }) { return (unit, lesson) }
            }
        }
        guard let unit = MercuriusCurriculum.units.first, let lesson = unit.lessons.first else { return nil }
        return (unit, lesson)
    }

    /// DEBUG-only: launch straight into the redesigned lesson screen for the
    /// first lesson (or `-Interactive`'s card's lesson), wired to the live
    /// environment, so the Playful redesign can be screenshotted without
    /// navigating the whole app.
    @ViewBuilder private var lessonPreview: some View {
        if let unit = Self.previewLesson?.unit, let lesson = Self.previewLesson?.lesson {
            let next = MercuriusCurriculum.nextStop(after: lesson.id)
            // A fake resume id skips the speech-bubble intro (and harmlessly
            // falls through to a fresh start) so the chat can be previewed.
            let skipsIntro = ProcessInfo.processInfo.arguments.contains("-LessonSkipIntro")
                || InteractiveLaunchOptions.current.card != nil
            let fakeResume: UUID? = skipsIntro ? UUID() : nil
            CurriculumLessonView(
                lessonId: lesson.id,
                unitLabel: "UNIT \(unit.number)",
                lessonNumber: lesson.number,
                title: lesson.title,
                objective: lesson.objective,
                starter: lesson.starter,
                resumeConversationId: fakeResume,
                apiClient: env.apiClient,
                sessionIdentity: env.sessionIdentity,
                chatStore: env.chatStore,
                streakStore: env.streakStore,
                achievementStore: env.achievementStore,
                onStarted: { _, _ in },
                onLessonComplete: { _ in },
                onExit: {},
                onAdvanceToNext: {},
                completedInUnit: 3,
                totalInUnit: unit.lessons.count,
                nextStop: next.map(AppShellView.celebrationStop)
            )
            .preferredColorScheme(BrandAppearance.colorScheme)
        } else {
            mainBody
        }
    }

    /// DEBUG-only: the certificate shots (`CertificateDebug`): on the Mac
    /// they open inside the shell.
    @ViewBuilder private func certificatePreview(_ mode: CertificateDebug.Mode) -> some View {
        #if os(iOS)
        CertificateDebugHost(mode: mode)
            .preferredColorScheme(BrandAppearance.colorScheme)
        #else
        mainBody
        #endif
    }

    /// DEBUG-only: Unit 1's test at a stage (`-UnitTestStage`), for
    /// screenshots (see `UnitTestPreviewHost`).
    @ViewBuilder private var unitTestPreview: some View {
        if let unit = MercuriusCurriculum.units.first,
           let test = MercuriusCurriculum.unitTest(for: unit.id) {
            UnitTestPreviewHost(unit: unit, test: test,
                                stage: UserDefaults.standard.string(forKey: "UnitTestStage"))
                .preferredColorScheme(BrandAppearance.colorScheme)
        } else {
            mainBody
        }
    }

    /// DEBUG-only: Unit 1's test driven through the real view model to the
    /// crisis support view, for screenshots (see `UnitTestCrisisPreviewHost`).
    /// `-CrisisVia503` takes the non-2xx path instead.
    @ViewBuilder private var unitTestCrisisPreview: some View {
        if let unit = MercuriusCurriculum.units.first,
           let test = MercuriusCurriculum.unitTest(for: unit.id) {
            UnitTestCrisisPreviewHost(
                unit: unit,
                test: test,
                via503: ProcessInfo.processInfo.arguments.contains("-CrisisVia503")
            )
            .preferredColorScheme(BrandAppearance.colorScheme)
        } else {
            mainBody
        }
    }

    /// DEBUG-only: every Live Activity phase (lock card + DI expanded) as an
    /// in-app gallery — the sim can't fake stale/error on a real activity.
    /// (ActivityKit types are iOS-only; the macOS test host compiles this too.)
    @ViewBuilder private var liveActivityGallery: some View {
        #if os(iOS)
        LiveActivityGalleryView()
        #else
        mainBody
        #endif
    }

    /// DEBUG-only: land directly on the free Chat screen to view the branded
    /// Merc intro + assistant-avatar treatment. Pass `-ChatSeed` to also auto-send
    /// a starter so the thinking → speaking states can be seen.
    @ViewBuilder private var chatPreview: some View {
        ChatPreviewHost(
            apiClient: env.apiClient,
            sessionIdentity: env.sessionIdentity,
            chatStore: env.chatStore,
            autoSend: ProcessInfo.processInfo.arguments.contains("-ChatSeed")
        )
        .preferredColorScheme(BrandAppearance.colorScheme)
    }
    #endif

    /// A link goes where it asks: First Light is over, and nobody waves.
    private func endOpening() {
        opening?.finish(.interrupted)
        #if os(iOS)
        mercReturn.skip()
        #endif
    }

    @ViewBuilder private var mainBody: some View {
        ZStack {
            BrandColor.background.ignoresSafeArea()

            switch bootstrapState {
            case .loading:
                loadingView
            case .ready:
                // In a stack: the page's own `.transition(.opacity)`, further
                // in, would be used here instead of this one.
                ZStack { AppEntryView(resumeTab: resumeTab, onReviewReminder: endOpening) }
                    .modifier(outOfLaunch)
                    .transition(.identity)
                    .environment(\.isUnderFirstLight, opening != nil)
                    #if os(iOS)
                    .environment(\.opening, violet)
                    #endif
                    .accessibilityHidden(opening != nil)
                    .allowsHitTesting(opening == nil)
            case .failed(let reason):
                failureView(reason: reason)
            }

            #if os(iOS)
            if let violet, violet.isPlaying {
                OpeningView(run: violet, tip: tip)
                    .largerText()
                    .transition(.identity)
            }
            #endif

            #if DEBUG
            if DebugRequestCounter.isEnabled(arguments: ProcessInfo.processInfo.arguments) {
                DebugGateProbe(identity: env.sessionIdentity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            #endif
        }
        .animation(.easeOut(duration: 0.2), value: bootstrapState)
        #if os(iOS)
        .overlayPreferenceValue(FirstLightHeaderKey.self) { header in
            GeometryReader { proxy in
                if let opening {
                    let origin = proxy.frame(in: .global).origin
                    FirstLightView(opening, tagline: IdentityCopy.line,
                                   header: header.map { proxy[$0].offsetBy(dx: origin.x, dy: origin.y) })
                }
            }
        }
        .onAppear(perform: openWithViolet)
        // An access check comes first, and an app that was left opens on the
        // real screen. A link ends it too (`onOpenURL`, below).
        .onChange(of: env.gate.ageLock.isStopped) { _, stopped in if stopped { endOpening() } }
        .onChange(of: env.pendingLessonId) { _, id in if id != nil { endOpening() } }
        .onChange(of: env.pendingDailyDebate) { _, isPending in if isPending { endOpening() } }
        .environment(\.mercReturn, mercReturn)
        .onChange(of: scenePhase) { old, phase in
            if phase == .background { mercReturn.wentAway() }
            if phase == .active { mercReturn.cameForward() }
            guard phase == .background || (old == .active && phase != .active) else { return }
            wasLeft = true
            opening?.finish(.interrupted)
            violet?.finish()
        }
        .onChange(of: reduceMotion) { _, on in
            guard on else { return }
            opening?.finish(.interrupted)
            violet?.finish()
        }
        .onChange(of: voiceOver) { _, on in
            guard on else { return }
            opening?.finish(.interrupted)
            violet?.finish()
        }
        #endif
        .preferredColorScheme(scheme)
        // The app's one listener for links, here from the first frame. The
        // link that starts the app is delivered once, to a view that is there:
        // iOS 18 sends it while `bootstrap` still runs, and `AppEntryView`,
        // not made yet, never heard of it.
        .onOpenURL { url in
            endOpening()
            env.pendingLink = url
        }
        .task { await bootstrap() }
        // "Got it" couldn't store an ID (`AppGate.agree`).
        .onChange(of: env.gate.failure) { _, reason in
            if let reason, bootstrapState == .ready { bootstrapState = .failed(reason: reason) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            env.gate.ageLock.saveIfNeeded()
            env.gate.readIDKeptBehindStop()
            // The Keychain couldn't be read before the first unlock after a
            // restart; the student is looking at the app now, so it can.
            if bootstrapState == .failed(reason: AppGate.ageUnreadable) {
                bootstrapState = .loading
                Task { await bootstrap() }
            }
        }
        #if DEBUG
        // `-StateUnder13After <seconds>`: what the chat will do when a student
        // says they are under 13, to see the stop come up over a running app.
        .task {
            let seconds = UserDefaults.standard.double(forKey: "StateUnder13After")
            guard seconds > 0 else { return }
            try? await Task.sleep(for: .seconds(seconds))
            env.gate.ageLock.statedUnder13InChat()
        }
        #endif
        .task {
            #if DEBUG
            // `-NotifPreview`: fire one of each reminder banner flavor (defense
            // / weekly / celebrate) seconds from now so the Merc pose art can
            // be seen without waiting for a real reminder time; tapping one
            // opens the next lesson. Fires from the always-mounted root.
            if ProcessInfo.processInfo.arguments.contains("-NotifPreview") {
                EngagementFeature.NotificationScheduler().scheduleDemo(
                    nextLessonId: env.progressStore.frontierLessonId
                )
            }
            // `-LiveActivityPreview`: start the learning Live Activity with
            // the design handoff's exact sample data (streak 24, lesson 3/5,
            // 2 to Level 7, 2h 40m left) for lock-screen / Dynamic Island
            // eyeballing without running a real session. (ActivityKit types
            // are iOS-only; the macOS test host compiles this file too.)
            #if os(iOS)
            if ProcessInfo.processInfo.arguments.contains("-LiveActivityPreview") {
                LearningActivityController.shared.startDemo()
            }
            #endif
            #endif
        }
    }

    /// The app's scheme, but for First Light's night sky and the violet: the
    /// clock over them is light in either look. (`FirstLightView` can't ask
    /// itself: the outermost `preferredColorScheme` of a window wins.) Under
    /// the violet only while the app isn't there yet, so its bars and keyboard
    /// never come up dark.
    private var scheme: ColorScheme {
        #if os(iOS)
        let isDark = (opening?.isNight == true && isDusk) || (violet?.isOnFlood == true && bootstrapState == .loading)
        return isDark ? .dark : BrandAppearance.colorScheme
        #else
        BrandAppearance.colorScheme
        #endif
    }

    // MARK: - States

    /// The Duolingo-style branded launch moment (Merc hovering under the
    /// wordmark + sweep + rotating tip). Held for a minimum beat by
    /// `bootstrap()` so it never flashes.
    @ViewBuilder private var loadingView: some View {
        #if os(macOS)
        // A Mac app opens straight into its window: no branded hold, so the
        // launch screen would only flash for a frame.
        Color.clear
        #else
        if (opensPlain ?? firstLightLaunch.plays) || coversLaunch {
            Color.clear
        } else {
            MercLaunchScreen(tip: tip).largerText()
        }
        #endif
    }

    private func failureView(reason: String) -> some View {
        #if os(macOS)
        // Night Studio: a line and a way forward on a flat canvas (§5.10).
        MacStartFailure(reason: reason) {
            bootstrapState = .loading
            Task { await bootstrap() }
        }
        #else
        VStack(spacing: BrandSpacing.lg) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(BrandColor.errorText)
            Text("Couldn't start")
                .font(BrandFont.title)
                .foregroundStyle(BrandColor.text)
            Text(reason)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
            BrandButton("Try again", style: .primary) {
                bootstrapState = .loading
                Task { await bootstrap() }
            }
            .frame(maxWidth: 200)
        }
        .padding(BrandSpacing.xl)
        .largerText()
        #endif
    }

    // MARK: - Bootstrap

    /// How long the branded launch screen stays up even when bootstrap
    /// finishes instantly — a beat that registers as a welcome without ever
    /// feeling like waiting.
    private static let minimumLaunchHold: Duration = .seconds(1.2)

    /// The most the launch screen waits on each server read. A slower reply
    /// still lands, just after Home is up.
    private static let launchFetchLimit: Duration = .seconds(2.5)

    private func bootstrap() async {
        let start = ContinuousClock.now
        await env.gate.start()
        let result: BootstrapState = env.gate.failure.map { .failed(reason: $0) } ?? .ready
        // Failures skip the hold — an error should surface immediately, and
        // the beat only pads the happy-path cold open. So does a resume: the
        // student was here moments ago (iOS evicted the app), and the welcome
        // beat would only stand between them and the tab they left. The shell
        // runs its own streak seed and progress pull.
        #if os(macOS)
        // The Mac skips the welcome hold and the resume: its window keeps its
        // place in the sidebar, and the shell runs the streak seed and the
        // progress pull itself once consent is current.
        _ = start
        #if DEBUG
        // `-NightStartFailure YES` (shots only): the start-up failure screen.
        if ProcessInfo.processInfo.arguments.contains("-NightStartFailure") {
            bootstrapState = .failed(reason: AppGate.idUnavailable)
            return
        }
        #endif
        bootstrapState = result
        #else
        if case .ready = result {
            let gateShows = gateShowsAtLaunch
            if gateShows { violet?.leave() }
            if startsFirstLight(gateShows: gateShows) {
                mercReturn.skip()
                mercReturn.opened(isActive: false)
                bootstrapState = .ready
                return
            }
            opensPlain = false
            let resume = LaunchResume.tab(
                store: env.lastActivityStore,
                gateShows: gateShows
            )
            // The welcome beat (and its streak seed) still plays before Ask;
            // only a recent resume skips it.
            if resume == nil { await holdLaunchScreen(since: start) }
            resumeTab = LaunchResume.coldLaunchTab(resume: resume, gateShows: gateShows,
                                                   landsOnAsk: AppEntryView.landsOnAsk(env: env))
        }
        bootstrapState = result
        if case .failed = result { violet?.leave() }
        if case .ready = result {
            if LaunchRoute.isRouted { mercReturn.skip() }
            mercReturn.opened(isActive: scenePhase == .active)
        }
        #endif
    }

    #if os(iOS)
    /// The violet is over the launch page, or will be from the first frame on.
    private var coversLaunch: Bool {
        guard hasOpened else { return playsViolet }
        return violet.map { $0.isPlaying && !$0.isLeaving } ?? false
    }

    /// From what is stored on the device, as `AppEntryView` reads it: a start
    /// that turns up something else later sends the opening away.
    private var playsViolet: Bool {
        let gateShows = gateShowsAtLaunch
        var facts = OpeningPolicy.Facts()
        facts.isWhite = BrandAppearance.look == .white
        facts.playsFirstLight = firstLightLaunch.plays
        facts.isRouted = LaunchRoute.isRouted
        facts.resumes = LaunchResume.tab(store: env.lastActivityStore, gateShows: gateShows) != nil
        facts.gateShows = gateShows
        facts.reducesMotion = reduceMotion
        #if DEBUG
        facts.reducesMotion = facts.reducesMotion || MercDebug.reduceMotion
        #endif
        facts.usesVoiceOver = voiceOver
        facts.hasHugeText = dynamicTypeSize.isAccessibilitySize
        return OpeningPolicy.plays(facts)
    }

    private func openWithViolet() {
        guard !hasOpened else { return }
        hasOpened = true
        // Home's Merc waves when it comes up; Ask's only nods.
        if playsViolet { violet = OpeningRun(waves: AppEntryView.landsOnAsk(env: env)) }
    }

    /// What is known before the gate has read anything.
    private var firstLightLaunch: FirstLightLaunch {
        var launch = FirstLightLaunch(defaults: .standard, flags: env.r2Flags)
        #if DEBUG
        switch FirstLightLaunch.asked(ProcessInfo.processInfo.arguments) {
        case .automatic: break
        case .never: launch.isRouted = true
        case .replay:
            let system = launch
            launch = FirstLightLaunch()
            launch.reducesMotion = system.reducesMotion
            launch.usesVoiceOver = system.usesVoiceOver
        }
        #endif
        return launch
    }

    /// Puts First Light over the first screen if this is the first launch, and
    /// remembers that the first run was shown.
    private func startsFirstLight(gateShows: Bool) -> Bool {
        var launch = firstLightLaunch
        var remembers = true
        #if DEBUG
        remembers = FirstLightLaunch.asked(ProcessInfo.processInfo.arguments) != .replay
        #endif
        if remembers {
            // Written for someone who is past the first run too: after they
            // update and later delete everything, they are still not new.
            defer { UserDefaults.standard.set(true, forKey: FirstLightLaunch.presentedKey) }
            guard gateShows else { return false }
            launch.isStopped = env.gate.ageLock.isStopped
            launch.hasAgeRange = env.gate.ageLock.band != nil
            launch.hasProgress = CurriculumTrack.allCases.contains { env.progressStore.totalCompleted(in: $0) > 0 }
            // An ID that can't be read is not a sign of a new student.
            do { launch.hasID = try env.sessionIdentity.existing() != nil } catch { launch.hasID = true }
        }
        #if DEBUG
        FirstLightLaunch.logger.info("First Light plays: \(launch.plays) \(String(describing: launch), privacy: .public)")
        #endif
        guard launch.plays, !wasLeft else { return false }
        opening = FirstLightRun { _ in opening = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            isDusk = true
        }
        return true
    }
    #endif

    /// Under the violet the page has nothing else to come out of.
    private var outOfLaunch: OutOfLaunch {
        #if os(iOS)
        OutOfLaunch(isCovered: violet?.isPlaying == true) { violet?.leave() }
        #else
        OutOfLaunch()
        #endif
    }

    private var gateShowsAtLaunch: Bool {
        AppEntryView.gateShowsAtLaunch(isStopped: env.gate.ageLock.isStopped)
    }

    /// The minimum beat, overlapped with the streak seed and the progress
    /// pull (each bounded) so Home opens on current numbers. The fetches run
    /// only when consent is already current — before the data-use agreement
    /// nothing may reach the server; the entry view seeds after the gate.
    private func holdLaunchScreen(since start: ContinuousClock.Instant) async {
        let fetches = !gateShowsAtLaunch
        let hold = Self.minimumLaunchHold
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let elapsed = start.duration(to: .now)
                if elapsed < hold {
                    try? await Task.sleep(for: hold - elapsed)
                }
            }
            guard fetches else { return }
            group.addTask { @MainActor [env] in
                await LaunchWork.waitAtMost(Self.launchFetchLimit) { await env.seedStreakIfNeeded() }
            }
            group.addTask { @MainActor [env] in
                await LaunchWork.waitAtMost(Self.launchFetchLimit) { await env.progressSync.pullOnLaunch() }
            }
        }
    }
}

#if DEBUG
/// DEBUG host for `-ChatPreview`: owns a `ChatViewModel` so it can optionally
/// auto-send a starter (`-ChatSeed`) to exercise the thinking → speaking states.
private struct ChatPreviewHost: View {
    @State private var model: ChatViewModel
    private let apiClient: APIClient
    private let sessionIdentity: SessionIdentity
    private let autoSend: Bool

    init(apiClient: APIClient, sessionIdentity: SessionIdentity, chatStore: ChatStore?, autoSend: Bool) {
        self.apiClient = apiClient
        self.sessionIdentity = sessionIdentity
        self.autoSend = autoSend
        _model = State(initialValue: ChatViewModel(
            apiClient: apiClient, sessionIdentity: sessionIdentity, store: chatStore))
    }

    var body: some View {
        ChatView(
            model: model,
            apiClient: apiClient,
            sessionIdentity: sessionIdentity,
            settingsPresenter: { AnyView(Text("Settings").padding()) },
            onShowHistory: {},
            onNewChat: {},
            onGoHome: {}
        )
        .task {
            guard autoSend, model.messages.isEmpty else { return }
            model.draft = "What is a token in an LLM?"
            model.send()
        }
    }
}

/// DEBUG host for `-UnitTestPreview`: Unit 1's test, driven to a stage for
/// screenshots with no network call. `-UnitTestStage partial` picks three
/// answers (the submit button's "Answer all 5 · 3/5"); `review` answers
/// every question, the first one wrong, and submits; `written` stops at the
/// written question; `mastered` and `almost` reach the result screen through a
/// canned grade. With no stage it opens untouched.
struct UnitTestPreviewHost: View {
    @State private var model: UnitTestViewModel
    private let stage: String?
    private let onMastered: (String) -> Void

    init(unit: CurriculumFeature.Unit, test: UnitTest, stage: String?, onMastered: @escaping (String) -> Void = { _ in }) {
        self.onMastered = onMastered
        let pass = stage == "mastered"
        _model = State(initialValue: UnitTestViewModel(unit: unit, test: test, shuffleSeed: 42) { _ in
            .init(grade: pass ? "A" : "C", pass: pass,
                  feedback: pass ? "Clear, specific and well reasoned." : "Name a concrete example of where it goes wrong.")
        })
        self.stage = stage
    }

    var body: some View {
        UnitTestView(model: model, onMastered: onMastered, onExit: {})
            .task {
                guard model.phase == .quiz, !model.quizSubmitted, let stage else { return }
                switch stage {
                case "partial":
                    for question in model.questions.prefix(3) { model.select(question.answer, for: question.id) }
                case "review":
                    for (i, question) in model.questions.enumerated() {
                        let wrong = question.answer == "A" ? "B" : "A"
                        model.select(i == 0 ? wrong : question.answer, for: question.id)
                    }
                    model.submitQuiz()
                case "mastered", "almost":
                    for question in model.questions { model.select(question.answer, for: question.id) }
                    model.submitQuiz()
                    model.continueAfterQuiz()
                    model.defenseAnswer = "DEBUG preview answer."
                    await model.submitDefense()
                case "written":
                    // The written question, not yet answered.
                    for question in model.questions { model.select(question.answer, for: question.id) }
                    model.submitQuiz()
                    model.continueAfterQuiz()
                default:
                    break
                }
            }
    }
}

/// DEBUG host for `-UnitTestCrisisPreview`: answers every multiple-choice
/// question correctly, then submits a written answer whose grade is the
/// production server's exact crisis payload, run through the real decode
/// (`UnitDefenseResult`) and mapping (`UnitDefenseGrading`). With `via503` the
/// same copy arrives as a helper route's 503 crisis body through
/// `APIClient.validate`. No network call is made.
struct UnitTestCrisisPreviewHost: View {
    @State private var model: UnitTestViewModel

    /// `/api/unit-test/grade`'s crisis answer, byte for byte (server.js
    /// CRISIS_GRADE with lib/safetyCore.js CRISIS_COPY).
    static let grade200 = #"{"grade":"—","pass":false,"feedback":"I'm really glad you told me. I'm an AI, so I can't be your support person, but you deserve real support right now.\n\nCall or text 988 — the Suicide & Crisis Lifeline (US, 24/7).\nText HOME to 741741 — Crisis Text Line.\n\nIf you might be in immediate danger, call 911. Please tell a trusted adult too, like a parent or school counselor. Everything else can wait — come back to it whenever you're ready.","crisis":true}"#
    /// A JSON helper route's crisis answer (server.js CRISIS_RESULT, 503).
    nonisolated static let helper503 = #"{"error":"crisis","message":"I'm really glad you told me. I'm an AI, so I can't be your support person, but you deserve real support right now.\n\nCall or text 988 — the Suicide & Crisis Lifeline (US, 24/7).\nText HOME to 741741 — Crisis Text Line.\n\nIf you might be in immediate danger, call 911. Please tell a trusted adult too, like a parent or school counselor. Everything else can wait — come back to it whenever you're ready.","crisis":true}"#

    init(unit: CurriculumFeature.Unit, test: UnitTest, via503: Bool) {
        _model = State(initialValue: UnitTestViewModel(unit: unit, test: test) { _ in
            try await UnitDefenseGrading.grade {
                if via503 {
                    try APIClient.validate(statusCode: 503, data: Data(Self.helper503.utf8))
                }
                return try JSONDecoder().decode(UnitDefenseResult.self, from: Data(Self.grade200.utf8))
            }
        })
    }

    var body: some View {
        UnitTestView(model: model, onMastered: { _ in }, onExit: {})
            .task {
                guard model.phase == .quiz else { return }
                for question in model.questions { model.select(question.answer, for: question.id) }
                model.submitQuiz()
                model.continueAfterQuiz()
                model.defenseAnswer = "DEBUG crisis preview answer."
                await model.submitDefense()
            }
    }
}

/// DEBUG `-QuizCrisisPreview`: `/api/quiz`'s crisis answer (server.js
/// CRISIS_RESULT, a 503) through the real `APIClient.validate`, so the quiz
/// sheet's support state can be screenshotted. No network call is made.
private struct CrisisPreviewTools: ToolsProviding {
    func generateQuiz(sessionId: String) async throws -> Quiz {
        try APIClient.validate(statusCode: 503, data: Data(UnitTestCrisisPreviewHost.helper503.utf8))
        throw APIError.unknown(underlying: "unreachable")
    }

    func generateReportCard(sessionId: String) async throws -> ReportCard {
        throw APIError.unknown(underlying: "unused")
    }
}
#endif

/// The page comes out of the launch screen's plain colour. It is there at once and a
/// veil fades off it: faded in itself, it went through the black behind the
/// tabs, and Merc's layers showed through each other.
private struct OutOfLaunch: ViewModifier {
    /// The opening is over the page and goes by itself: no veil.
    var isCovered = false
    var onDrawn: () -> Void = {}
    @State private var isIn = false
    /// Then the veil is taken away: clear, it still counted as something in
    /// front of the page's buttons, for VoiceOver too.
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if !isOver, !isCovered {
                    BrandColor.background
                        .opacity(isIn ? 0 : 1)
                        .animation(.easeOut(duration: 0.2), value: isIn)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .task {
                // Once the page is drawn: making it holds the app up for
                // longer than the fade takes.
                try? await Task.sleep(for: .milliseconds(20))
                onDrawn()
                isIn = true
                try? await Task.sleep(for: .milliseconds(250))
                isOver = true
            }
    }
}
