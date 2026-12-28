import Foundation
import OSLog
import CurriculumFeature
import DailyDebateFeature
import EngagementFeature
import MercuriusActivity
import DesignSystem
import NetworkingKit
import PersistenceKit
import SettingsFeature
import StudyFeature
import ChatFeature

/// Shared logger for app-level diagnostics. Surfaces in Console.app
/// under the `com.mayoailiteracy.mercurius` subsystem when filtered
/// by subsystem.
private let log = Logger(
    subsystem: "com.mayoailiteracy.mercurius",
    category: "AppEnvironment"
)

/// The app's composition root — a single place where singletons are
/// constructed and injected into feature modules. Features never reach
/// for a singleton directly; they take their dependencies as inputs.
@MainActor
public final class AppEnvironment: ObservableObject {
    public let apiClient: APIClient
    public let sessionIdentity: SessionIdentity

    /// The theme preference earlier versions offered. No longer read: the
    /// app has one look (`BrandAppearance`), and Settings no longer shows
    /// the choice. Kept so the hosts' initialisers don't change.
    public let themeStore: ThemePreferenceStore

    /// Disk-backed chat history. `nil` only if SwiftData fails to
    /// initialize its container — in that case the app still runs,
    /// just without persistent conversations.
    public let chatStore: ChatStore?

    /// Engagement stores — streak cache + achievements. Shared singletons so the
    /// chat view model (which writes them), the Progress hub, and the toast
    /// presenter all observe the same state.
    public let streakStore: StreakStore
    public let achievementStore: AchievementStore
    public let reminderStore: ReminderStore

    /// Lesson completion + unit mastery. One instance for the process, so
    /// Home, the shell, the reset path and the server sync all see the same
    /// state.
    public let progressStore: CurriculumProgressStore
    /// Keeps `progressStore` in step with `/api/progress`.
    let progressSync: CurriculumProgressSync
    /// Which course the learner follows (Basics or the Deep dive) and the
    /// Basics reading size. Device-local; never synced.
    public let trackStore: CurriculumTrackStore
    /// The lesson player pilot: its switch, and its saved attempts and reward
    /// ledger (same preferences suite as lesson progress; erased with it).
    public let lessonPlayerFlag: LessonPlayerFlag
    public let lessonAttempts: LessonAttemptStore
    /// Spec R2 coaching ("answer first + Merc asks"): its switch.
    public let coachFlag: CoachFlag
    /// The R2 fixes switches (docs/r2-fixes), read once at launch.
    public let r2Flags: R2Flags
    /// Study days, their weekly goal and the effort achievements.
    public let studyLoop: StudyLoopStore
    /// Spec R2 Pass 3: the opt-in, on-device study bank (its own SwiftData
    /// store file) and the launcher Study and Progress share.
    public let studyBank: StudyBankModel
    public let studyLauncher: StudyLauncher
    /// Test dates and review reminders. There with their flag off too, to take
    /// back what an earlier launch scheduled and to be erased; only
    /// `studyLauncher.reviews` is what Study shows. Nil on the Mac: no Study.
    let reviewPlan: ReviewPlanModel?
    /// Spec R2 §10: the local pilot event recorder (device log + memory, no
    /// network, no ids), shared by Ask, practice and Study.
    public let coachTelemetry: CoachTelemetry
    /// The one place that sends content-free usage counts (EVENTS.md).
    public let usage: UsageEventReporter
    /// When the student last did something, for the cold-launch resume.
    public let lastActivityStore: LastActivityStore
    /// The per-device App Store review prompt budget. Never reset.
    public let reviewPromptStore: ReviewPromptStore
    /// Whether the Home card offering weekly nudges has been answered.
    let reminderCardStore: ReminderCardStore
    /// Decides what may happen before the student has agreed (nothing), and
    /// holds the age band and the under-13 stop.
    public let gate: AppGate

    /// The printable certificates: who has earned which, and the name and
    /// dates they print (kept on this device only; Settings' resets erase
    /// them).
    public let certificates: CertificateCenter

    /// Daily Debate: the server's last answer, the countdown, the Home card
    /// and the Curriculum entry. Talks to the server only once consent is
    /// current (`AppEntryView` activates it); hidden while the server says
    /// off. Settings' resets erase it.
    public let dailyDebate: DailyDebateCenter

    /// The link that opened or came back to the app, until `AppEntryView`
    /// follows it and clears it. `RootView` puts it here: the link that starts
    /// the app can come before `AppEntryView` exists (iOS 18).
    @Published public var pendingLink: URL?

    /// A lesson a tapped reminder (or a `mercurius://lesson/<id>` link) asked
    /// to open. The shell presents it and clears it.
    @Published public var pendingLessonId: String?

    /// A tapped Daily Debate reminder (or a `mercurius://daily-debate` link)
    /// asked to open today's debate. Home or the shell presents it and
    /// clears it (`DailyDebateLinkRoute`).
    @Published public var pendingDailyDebate = false

    #if os(macOS)
    /// The Mac window's navigation state and shared chat model, which the
    /// menu bar and the Settings window act on too.
    public let macShell: MacShellModel
    #endif

    /// The streak seed has succeeded this process.
    private var didSeedStreak = false
    /// When a streak seed last succeeded (nil: none yet this process).
    /// Home's ended-streak line waits for a recent one
    /// (`StreakSeedPolicy.isConfirmed`).
    @Published private(set) var streakSeededAt: Date?
    /// A seed is on its way: a second caller doesn't fetch again.
    private var isSeedingStreak = false

    public convenience init(environment: APIEnvironment = .production) {
        // DEBUG-only dev hook: launch with `-UseLocalServer` (Xcode / simctl)
        // to point the app at the local dev server (http://localhost:3000)
        // instead of production. Never settable by users — only the launcher.
        var environment = environment
        #if DEBUG
        if Self.usesLocalServer(arguments: ProcessInfo.processInfo.arguments) {
            environment = Self.localEnvironment(port: UserDefaults.standard.integer(forKey: "LocalServerPort"))
        }
        #endif

        // Default production init: disk-backed SwiftData, fall back to
        // in-memory on throw. The init below has `chatStore: nil` fall
        // through to this default.
        //
        // Launch-arg hooks — all settable only by the launcher (Xcode /
        // XCUITest / Instruments), never by users from the home screen:
        //   -SeedDemoChat  → InMemoryChatStore preloaded with ~50 msgs
        //                    (used by PerformanceTests for realistic
        //                    scroll / memory measurements).
        //   (Both are DEBUG-only: `testHookArguments`.)
        //   -UITests YES   → empty InMemoryChatStore. MercuriusUITests
        //                    assumes a clean slate each run — without
        //                    this the disk-backed SwiftData store from a
        //                    prior simulator session makes EmptyChatView
        //                    skip, which breaks the starter-prompts test.
        //
        // Order matters: -SeedDemoChat wins over -UITests so the perf
        // suite can still pass both flags if it ever wants the clean-
        // simulator guarantee without losing its seeded history.
        let store: ChatStore?
        if Self.shouldSeedDemoChat() {
            store = Self.makeDemoSeededChatStore()
        } else if Self.shouldUseCleanInMemoryStore() {
            store = InMemoryChatStore()
        } else {
            store = Self.makeDefaultChatStore()
        }
        self.init(environment: environment, chatStore: store, studyStore: Self.makeDefaultStudyStore())
    }

    /// Inject a pre-built `ChatStore` — used by tests that run in
    /// contexts without a resolvable `Bundle.main.bundleIdentifier`
    /// (e.g. `swift test` on a CI runner), where SwiftData's default
    /// disk-backed container crashes with a fatal error inside Apple's
    /// framework rather than throwing — we can't catch a `fatalError`,
    /// so we have to avoid calling into SwiftData at all in those
    /// contexts.
    ///
    /// `seams` lets a test give the gate its own Keychain, defaults and
    /// URLSession configuration, and see every request the app would send.
    public convenience init(environment: APIEnvironment = .production, chatStore: ChatStore?,
                            studyStore: StudyBankStore? = nil) {
        self.init(environment: environment, chatStore: chatStore, studyStore: studyStore, seams: Seams())
    }

    /// What a test swaps out; each nil is what the app itself uses.
    struct Seams {
        var sessionConfiguration: URLSessionConfiguration?
        var sessionKeychain: KeychainStore?
        var ageKeychain: KeychainStore?
        /// Where the agreement and the old under-13 marker are read.
        var gateDefaults: UserDefaults?
        var policy: UnderThirteenPolicy = .current
        /// Between two tries at a Keychain that can't be read.
        var ageRetryDelay: Duration = .milliseconds(250)
        var flags: R2Flags?
        var reviewCenter: ReviewNotificationCenter?
        /// Test dates and reminder settings (nil: memory, for a test).
        var reviewFile: ReviewPlanFile?
    }

    init(environment: APIEnvironment, chatStore: ChatStore?, studyStore: StudyBankStore?, seams: Seams) {
        let launchArguments = ProcessInfo.processInfo.arguments
        let sessionKeychain = seams.sessionKeychain ?? Self.makeKeychain(arguments: launchArguments)
        let ageKeychain = seams.ageKeychain
            ?? Self.makeKeychain(service: AgeBandStore.service, arguments: launchArguments)
        // Not permitted until `AppGate.start()` finds the agreement in force.
        let identity = SessionIdentity(keychain: sessionKeychain, permitted: false)
        let flags = seams.flags ?? R2Flags(arguments: launchArguments, defaults: .standard)
        self.r2Flags = flags
        self.sessionIdentity = identity
        let live = APIClient(
            environment: environment,
            sessionIdentity: identity,
            sessionConfiguration: seams.sessionConfiguration ?? Self.makeSessionConfiguration(arguments: launchArguments)
        )
        #if DEBUG
        self.apiClient = StubRelay.client(identity: identity) ?? live
        #else
        self.apiClient = live
        #endif
        let gateDefaults = seams.gateDefaults ?? .standard
        #if DEBUG
        Self.applyDebugGateArguments(launchArguments, sessionKeychain: sessionKeychain,
                                     ageKeychain: ageKeychain, identity: identity)
        #endif
        self.gate = AppGate(
            ageLock: AgeLock(store: AgeBandStore(keychain: ageKeychain), legacyDefaults: gateDefaults,
                             policy: seams.policy, retryDelay: seams.ageRetryDelay),
            identity: identity, defaults: gateDefaults)
        self.themeStore = ThemePreferenceStore()
        self.chatStore = chatStore
        self.streakStore = StreakStore()
        self.achievementStore = AchievementStore()
        self.reminderStore = ReminderStore()

        let arguments = Self.testHookArguments(ProcessInfo.processInfo.arguments)
        let isUITesting = arguments.contains(Self.uiTestArgument)
        let progress = CurriculumProgressStore(preferences: Self.curriculumProgressPreferences)
        self.progressStore = progress
        #if DEBUG
        // `-SeedCompleted b1_l1,b1_l2` (screenshots, with -UITests, whose
        // progress suite is emptied at every launch and never synced): those
        // lessons count as done.
        if isUITesting, let raw = UserDefaults.standard.string(forKey: "SeedCompleted") {
            progress.merge(completed: raw.split(separator: ",").map(String.init), mastered: [],
                           remoteVersion: MercuriusCurriculum.version)
        }
        #endif
        let tracks = CurriculumTrackStore(preferences: Self.curriculumProgressPreferences)
        Self.applyDebugTrack(tracks, arguments: arguments)
        self.trackStore = tracks
        self.lessonPlayerFlag = LessonPlayerFlag(preferences: Self.curriculumProgressPreferences, arguments: arguments)
        self.lessonAttempts = LessonAttemptStore(preferences: Self.curriculumProgressPreferences)
        self.coachFlag = CoachFlag(preferences: Self.curriculumProgressPreferences, arguments: arguments)
        Self.apply(flags, to: streakStore, achievementStore)
        let studyLoop = StudyLoopStore(
            defaults: Self.makeDefaults(suite: Self.uiTestStudyLoopSuite, arguments: arguments),
            isOn: flags.isOn(.studyDays) || flags.isOn(.effortRewards))
        self.studyLoop = studyLoop
        let reviewFile = seams.reviewFile ?? Self.reviewPlanFile(arguments: arguments)
        // Before the bank below tells the loop what it read.
        if CoachFlag.platformRenders, flags.isOn(.testDates) { studyLoop.tests = ReviewPlanModel.savedTests(in: reviewFile) }
        let studyBank = StudyBankModel(
            store: studyStore ?? InMemoryStudyBankStore(),
            preferences: StudyPreferences(defaults: Self.makeDefaults(suite: Self.uiTestStudySuite, arguments: arguments)),
            loop: studyLoop)
        self.studyBank = studyBank
        #if DEBUG
        // `-SeedStudyTopic YES` (with -UITests, whose bank is in memory): one
        // saved topic, so a test can clear it.
        if isUITesting, arguments.contains("-SeedStudyTopic") {
            studyBank.saveForReview(skill: CoachSkill(subject: "Chemistry", topic: "Stoichiometry",
                                                          skill: "Limiting reagent", objective: "Find it"),
                                    conversationId: nil, messageId: UUID())
        }
        #endif
        let telemetry = CoachTelemetry(
            defaults: Self.makeDefaults(suite: Self.uiTestCoachPilotSuite, arguments: arguments))
        studyBank.telemetry = telemetry
        self.coachTelemetry = telemetry
        let flag = coachFlag
        self.studyLauncher = StudyLauncher(
            bank: studyBank, service: apiClient, reporting: apiClient,
            sessionIdProvider: { try identity.current() },
            isAvailable: { flag.isOn })
        self.reviewPlan = Self.makeReviewPlan(
            flags: flags, hasStudy: CoachFlag.platformRenders, bank: studyBank,
            file: reviewFile,
            center: seams.reviewCenter ?? SystemReviewNotificationCenter())
        if let reviewPlan, reviewPlan.offersTests { studyLauncher.reviews = reviewPlan }
        // A clock that was ahead is set right before anything is due.
        studyBank.settleFutureDates()
        let gate = self.gate
        let usage = UsageEventReporter(
            flagOn: flags.isOn(.usageEvents) && !Self.isNetworkFree(arguments: arguments),
            sender: apiClient,
            defaults: seams.gateDefaults ?? Self.makeDefaults(suite: Self.uiTestUsageSuite, arguments: arguments),
            band: { gate.ageLock.band },
            consented: { gate.consentIsCurrent && !gate.ageLock.isStopped })
        self.usage = usage
        telemetry.onUsage = { usage.report($0) }
        telemetry.onReset = { usage.erase() }
        self.progressSync = CurriculumProgressSync(
            progress: progress,
            remote: apiClient,
            sessionId: { try identity.current() },
            // UI tests are network-free: a real pull could mark Lesson 1
            // complete.
            isEnabled: !Self.isNetworkFree(arguments: arguments)
        )
        self.lastActivityStore = LastActivityStore(
            defaults: Self.makeDefaults(suite: Self.uiTestLastActivitySuite, arguments: arguments))
        self.reviewPromptStore = ReviewPromptStore(
            defaults: Self.makeDefaults(suite: Self.uiTestReviewPromptSuite, arguments: arguments))
        self.reminderCardStore = ReminderCardStore(
            defaults: Self.makeDefaults(suite: Self.uiTestReminderCardSuite, arguments: arguments))
        self.certificates = CertificateCenter.make(
            progress: progress,
            defaults: Self.makeDefaults(suite: Self.uiTestCertificateSuite, arguments: arguments))
        BasicsAccess.apply(flagOn: flags.isOn(.basicsForAdultsOnly), ageLock: gate.ageLock, tracks: tracks,
                           progress: progress, certificates: certificates)
        let dailyDebateStore = DailyDebateStore(
            defaults: Self.makeDefaults(suite: Self.uiTestDailyDebateSuite, arguments: arguments))
        // UI tests anchor on the result's Share and Stats: no reminder ask
        // under them unless DEBUG `-DailyDebateReminderOffer` wants it.
        if isUITesting, !Self.testHookArguments(arguments).contains(Self.dailyDebateReminderOfferArgument) {
            dailyDebateStore.reminderOfferAnswered = true
        }
        let dailyDebate = DailyDebateCenter(
            api: apiClient,
            reporting: apiClient,
            store: dailyDebateStore,
            sessionId: { try identity.current() },
            ageBlock: Self.dailyDebateAgeBlock(gate.ageLock),
            mayCount: { usage.isSwitchedOn }
        )
        self.dailyDebate = dailyDebate
        if isUITesting {
            // Every UI test anchors on Home's CTAs; a card would push them
            // down. Their logic is covered by the AppFeature unit tests.
            reminderCardStore.markHandled()
            reminderCardStore.isQuiet = true
        }
        #if os(macOS)
        let client = apiClient
        let streak = streakStore
        let achievements = achievementStore
        self.macShell = MacShellModel(
            progress: progress,
            tracks: tracks,
            lastActivityStore: lastActivityStore,
            chatStore: chatStore,
            dailyDebate: dailyDebate,
            makeChatModel: {
                let model = ChatViewModel(
                    apiClient: client,
                    sessionIdentity: identity,
                    store: chatStore,
                    streakStore: streak,
                    achievementStore: achievements
                )
                model.configureTelemetry(telemetry)
                return model
            }
        )
        #endif
        #if DEBUG
        // `-OpenLesson <id>` (screenshots): open that lesson through the same
        // route a tapped reminder takes, once the gate is clear.
        if let lessonId = UserDefaults.standard.string(forKey: "OpenLesson") {
            pendingLessonId = lessonId
        }
        #endif
        gate.stopWork = { [weak self] in self?.stopForUnderThirteen() }
        apiClient.onStatedUnder13 { [weak self] needsSupport in
            self?.gate.ageLock.statedUnder13InChat(needsSupport: needsSupport)
        }
    }

    static func makeReviewPlan(flags: R2Flags, hasStudy: Bool, bank: StudyBankModel, file: ReviewPlanFile,
                               center: ReviewNotificationCenter) -> ReviewPlanModel? {
        guard hasStudy else { return nil }
        return ReviewPlanModel(bank: bank, file: file, center: center, offersTests: flags.isOn(.testDates),
                               offersReminders: flags.isOn(.reviewReminders))
    }

    /// Whether review reminders have taken over from the older ones
    /// (`NotificationScheduler.isRetired`): only where they can be set.
    static func retiresOlderReminders(flags: R2Flags, hasStudy: Bool) -> Bool {
        hasStudy && flags.isOn(.testDates) && flags.isOn(.reviewReminders)
    }

    /// Study days in place of the streak, effort in place of the older
    /// achievements: set on the stores, which every screen and reminder reads.
    static func apply(_ flags: R2Flags, to streaks: StreakStore, _ achievements: AchievementStore) {
        streaks.showsStreak = !flags.isOn(.studyDays)
        achievements.studyDays = flags.isOn(.studyDays)
        achievements.effortRewards = flags.isOn(.effortRewards)
    }

    /// The under-13 stop came up. `SessionIdentity` already refuses IDs and
    /// requests; this ends what was running. (The entry view, which owns the
    /// scheduler, cancels the reminders and shows the stop screen.)
    private func stopForUnderThirteen() {
        apiClient.cancelAllRequests()
        progressSync.cancelPending()
        // A round on its way, and today's debate.
        dailyDebate.deactivate()
        usage.clear()
        #if os(iOS)
        // The Lock Screen card and the Dynamic Island, the app's only widget.
        LearningActivityController.shared.endSession(immediately: true)
        #endif
        guard gate.ageLock.policy.erasesDevice, gate.ageLock.band == .under13 else { return }
        reminderStore.enabled = false
        reminderStore.weeklyEnabled = false
        reminderStore.debateEnabled = false
        studyBank.beginErase()
        localDataEraser.erase()
        lastActivityStore.lastTab = nil
        // Reported nowhere if it fails: the next launch tries again, and
        // nothing can use the ID meanwhile.
        try? sessionIdentity.withdraw()
    }

    /// Everything this device keeps about the learner's work, for the reset
    /// paths in Settings and `UnderThirteenPolicy.lockEraseChats`.
    var localDataEraser: LocalDataEraser {
        LocalDataEraser(
            chatStore: chatStore, streakStore: streakStore, achievementStore: achievementStore,
            progress: progressStore, progressSync: progressSync, certificates: certificates,
            lessonAttempts: lessonAttempts, homeOffers: reminderCardStore, studyBank: studyBank,
            telemetry: coachTelemetry, reviews: reviewPlan, dailyDebate: dailyDebate)
    }

    /// The Keychain an item lives in: the session id's service, or the age
    /// band's (`AgeBandStore.service`). DEBUG only: `-EphemeralSession` keeps
    /// it in memory instead, so screenshot runs (the Mac's `-MacSnapshot`)
    /// never create or read a real Keychain item on the machine, and
    /// `-UITests` uses a service of its own (`applyDebugGateArguments` empties
    /// it), so a UI test never reads or erases a real session. DEBUG
    /// `-EphemeralSessionId <id>` starts the in-memory one from that id, so a
    /// device check can relaunch into the same (mock server) session: a
    /// Daily Debate resumed after a quit, still without a Keychain item.
    static func makeKeychain(service: String = "com.mayoailiteracy.mercurius", arguments: [String]) -> KeychainStore {
        #if DEBUG
        if let id = seededSessionId(arguments: arguments) {
            let keychain = EphemeralKeychain()
            try? keychain.set(id, for: SessionIdentity.keychainKey)
            return keychain
        }
        if arguments.contains(ephemeralSessionArgument) { return EphemeralKeychain() }
        if arguments.contains(uiTestArgument) { return Keychain(service: service + uiTestKeychainSuffix) }
        #endif
        return Keychain(service: service)
    }

    static let ephemeralSessionArgument = "-EphemeralSession"
    static let uiTestKeychainSuffix = ".uitests"
    /// With `-UITests`: keep the UI-test Keychain items the last launch left,
    /// as a relaunch or a reinstall would.
    static let keepKeychainArgument = "-KeepKeychain"
    /// With `-UITests`: let the app fetch what it fetches for a student, from
    /// the local server. For the tests that prove nothing is sent.
    static let liveFetchesArgument = "-UITestsLiveFetches"

    /// Whether a UI test turned the app's own background requests off (the
    /// streak seed, the progress sync, the feature switches). Always false in
    /// Release, whose `testHookArguments` are empty.
    static func isNetworkFree(arguments: [String]) -> Bool {
        let hooks = testHookArguments(arguments)
        return hooks.contains(uiTestArgument) && !hooks.contains(liveFetchesArgument)
    }

    /// DEBUG: whether to talk to the local dev server. Every UI and
    /// performance test does, whatever its arguments say, so a request one of
    /// them lets through can't reach production.
    static func usesLocalServer(arguments: [String]) -> Bool {
        let hooks = testHookArguments(arguments)
        return ["-UseLocalServer", uiTestArgument, seedDemoChatArgument].contains { hooks.contains($0) }
    }

    /// `.default`, or DEBUG `-CountRequests YES` one that counts every
    /// request (`DebugRequestCounter`).
    private static func makeSessionConfiguration(arguments: [String]) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        #if DEBUG
        if DebugRequestCounter.isEnabled(arguments: arguments) {
            configuration.protocolClasses = [DebugRequestCounter.self] + (configuration.protocolClasses ?? [])
        }
        #endif
        return configuration
    }

    #if DEBUG
    /// - `-ResetConsent`: forget the stored consent, first-run flag and age
    ///   band before anything reads them, so the gate can be exercised on a
    ///   simulator that already agreed. Unlike the argument domain
    ///   (`-consentVersion 0`), this leaves later writes observable.
    /// - `-UITests`: start with empty (UI-test) Keychain items, unless
    ///   `-KeepKeychain`.
    /// - The previews that replace the whole app (`-ChatPreview`,
    ///   `-LessonPreview`, `-Interactive`) never run the gate, so they are
    ///   allowed an ID here.
    private static func applyDebugGateArguments(_ arguments: [String], sessionKeychain: KeychainStore,
                                                ageKeychain: KeychainStore, identity: SessionIdentity) {
        let resets = arguments.contains("-ResetConsent")
        if resets {
            let defaults = UserDefaults.standard
            for key in [ConsentGate.storageKey, OnboardingFlow.storageKey, LegacyAgeBlock.storageKey,
                        FirstAnswerLimits.storageKey, FirstLightLaunch.presentedKey] {
                defaults.removeObject(forKey: key)
            }
        }
        let empties = arguments.contains(uiTestArgument) && !arguments.contains(keepKeychainArgument)
        if resets || empties { try? AgeBandStore(keychain: ageKeychain).clear() }
        // `-EphemeralSessionId` asked for that very id.
        if empties, seededSessionId(arguments: arguments) == nil { try? identity.reset() }
        if ["-ChatPreview", "-LessonPreview", "-Interactive"].contains(where: arguments.contains) {
            identity.permit()
        }
    }
    #endif

    static let ephemeralSessionIdArgument = "-EphemeralSessionId"

    /// The id after `-EphemeralSessionId`, when it is one the server takes
    /// (`SessionIdentity.isValid`); nil otherwise.
    static func seededSessionId(arguments: [String]) -> String? {
        guard let flag = arguments.firstIndex(of: ephemeralSessionIdArgument), flag + 1 < arguments.count else {
            return nil
        }
        let id = arguments[flag + 1]
        return SessionIdentity.isValid(id) ? id : nil
    }

    /// DEBUG `-UseLocalServer` with `-LocalServerPort 4150`: a local server
    /// on another port than 3000 (a second mock server beside the usual one).
    static func localEnvironment(port: Int) -> APIEnvironment {
        guard (1...65535).contains(port), port != 3000,
              let url = URL(string: "http://localhost:\(port)") else { return .local }
        return APIEnvironment(baseURL: url)
    }

    /// DEBUG `-DailyDebateDemo`: Daily Debate talks to the (local) server even
    /// under `-UITests`, and opens straight after the gate, so the flow can be
    /// driven on the mock server (`-UseLocalServer -LocalServerPort <n>`).
    static let dailyDebateDemoArgument = "-DailyDebateDemo"

    /// Daily Debate's view of the app's under-13 stop (`AgeLock`): an under-13
    /// answer mid-debate (founder decision D9) stops the app as the same words
    /// in chat would (`UnderThirteenPolicy`), and the stop keeps Daily Debate
    /// shut too.
    static func dailyDebateAgeBlock(_ lock: AgeLock) -> DailyDebateAgeBlock {
        DailyDebateAgeBlock(isActive: { lock.isStopped }, record: { lock.statedUnder13InChat() })
    }

    /// DEBUG: keep the result screen's reminder ask under `-UITests`.
    static let dailyDebateReminderOfferArgument = "-DailyDebateReminderOffer"

    /// Whether Daily Debate may use the network: consent current, and not a
    /// (network-free) UI test unless the demo asks for it.
    static func dailyDebateMayLoad(consentCurrent: Bool, arguments: [String]) -> Bool {
        let hooks = testHookArguments(arguments)
        guard consentCurrent else { return false }
        if hooks.contains(dailyDebateDemoArgument) { return true }
        return !isNetworkFree(arguments: arguments)
    }

    /// DEBUG, for screenshots: `-CurriculumTrack basics|deepDive` picks the
    /// course at launch.
    static func applyDebugTrack(_ tracks: CurriculumTrackStore, arguments: [String]) {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "CurriculumTrack"), let track = CurriculumTrack(rawValue: raw) {
            tracks.choose(track)
        }
        #endif
    }

    /// Seed the streak cache from the server's session row. Runs at most once
    /// successfully per process: the launch hold runs it when consent is
    /// already current, and the entry view retries after the gate clears.
    /// Callers must only invoke it once the data-use agreement is current.
    func seedStreakIfNeeded() async {
        guard !didSeedStreak else { return }
        await seedStreak()
    }

    /// Seed again unless one succeeded within `StreakSeedPolicy.freshFor`:
    /// on each foreground and when Home shows. The server moves the streak
    /// on at the start of every chat turn, so a turn that failed mid-stream
    /// (no `complete` event) moved it without the cache knowing. Same
    /// consent rule as `seedStreakIfNeeded`.
    func reseedStreakIfStale(now: Date = Date()) async {
        guard !StreakSeedPolicy.isConfirmed(seededAt: streakSeededAt, now: now) else { return }
        await seedStreak()
    }

    private func seedStreak() async {
        // Before `current()`: a network-free UI test asks for no ID either.
        guard !Self.isNetworkFree(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard !isSeedingStreak, let sid = try? sessionIdentity.current() else { return }
        isSeedingStreak = true
        defer { isSeedingStreak = false }
        guard let snapshot = try? await apiClient.sessionStreak(sessionId: sid) else { return }
        // `seed`, not `update`: the session row's streak is only recomputed
        // when the user chats, so a lapsed user's row can be weeks stale —
        // freshness must come from the row's own `last_session_date`, not
        // from when we happened to fetch it, or the Home greeting would
        // claim a dead streak is alive.
        streakStore.seed(streak: snapshot.streak, lastSessionDate: snapshot.lastSessionDate)
        didSeedStreak = true
        streakSeededAt = Date()
    }

    /// Constructs the production default `ChatStore` — disk-backed
    /// SwiftData, falling through to `InMemoryChatStore` if SwiftData's
    /// `ModelContainer` init throws. Logs the failure to the console so
    /// the reason is still visible.
    /// The study bank's own store file (`StudyBank.store`). Memory only
    /// under `-UITests` / `-SeedDemoChat` (a clean slate per run), on the
    /// Mac (no Study there yet: nothing to keep), or if the file can't
    /// open (practice still works; results last until the app closes).
    private static func makeDefaultStudyStore() -> StudyBankStore {
        #if os(macOS)
        return InMemoryStudyBankStore()
        #else
        #if DEBUG
        // `-SeedReviews YES` (UI tests and screenshots, with `-UITests`):
        // invented topics saved four days ago, so they are ready for review.
        if shouldUseCleanInMemoryStore(), UserDefaults.standard.bool(forKey: "SeedReviews") {
            let saved = Date().addingTimeInterval(-4 * 86_400)
            let skills = [("Math", "Derivatives", "Chain rule"), ("Chemistry", "Stoichiometry", "Limiting reactants")]
                .map { StudySkill(subject: $0.0, topic: $0.1, skill: $0.2, objective: "", createdAt: saved) }
            return InMemoryStudyBankStore(StudyBankData(skills: skills))
        }
        if shouldUseCleanInMemoryStore(), ProcessInfo.processInfo.arguments.contains(StudyDemoSeed.argument) {
            let store = InMemoryStudyBankStore()
            try? store.save(StudyDemoSeed.bank())
            return store
        }
        #endif
        if shouldSeedDemoChat() || shouldUseCleanInMemoryStore() { return InMemoryStudyBankStore() }
        do {
            return try SwiftDataStudyBankStore()
        } catch {
            log.error("Study bank store failed to open: \(String(describing: error), privacy: .public)")
            // An erase this run still removes the file (final review data-safety F3).
            if let url = try? SwiftDataStudyBankStore.defaultURL() { return DiskFallbackStudyBankStore(url: url) }
            return InMemoryStudyBankStore()
        }
        #endif
    }

    /// Test dates and reminder settings: a file beside the study bank, or
    /// memory wherever the bank is only in memory.
    private static func reviewPlanFile(arguments: [String]) -> ReviewPlanFile {
        let hooks = testHookArguments(arguments)
        guard Bundle.main.bundleIdentifier != nil, !hooks.contains(uiTestArgument),
              !hooks.contains(seedDemoChatArgument) else { return ReviewPlanFile(url: nil) }
        return ReviewPlanFile(url: try? ReviewPlanFile.defaultURL())
    }

    private static func makeDefaultChatStore() -> ChatStore? {
        do {
            return try SwiftDataChatStore()
        } catch {
            // Surface to os_log rather than stdout so Console.app / `log
            // stream` picks it up with structured metadata. The user
            // still gets a working app via the InMemoryChatStore
            // fallback; they just lose chat persistence across kills.
            log.error("SwiftData init failed — falling back to in-memory store. \(error.localizedDescription, privacy: .public)")
            return InMemoryChatStore()
        }
    }

    // MARK: - Demo-chat seeding (perf-test hook)

    /// Launch-argument flag that tells `AppEnvironment` to use an
    /// in-memory ChatStore pre-populated with a long conversation.
    /// Toggled by `MercuriusUITests/PerformanceTests` when measuring
    /// scroll perf + memory in a realistic state.
    static let seedDemoChatArgument = "-SeedDemoChat"

    /// Launch-argument flag the UITest harness passes (`-UITests YES`) to
    /// force a clean, in-memory ChatStore. Without this, a persisted
    /// SwiftData store from a prior simulator session bleeds through
    /// into the test run — EmptyChatView doesn't render and assertions
    /// against starter-prompt buttons fail non-deterministically
    /// depending on the simulator's history.
    static let uiTestArgument = "-UITests"

    private static func shouldSeedDemoChat() -> Bool {
        testHookArguments(ProcessInfo.processInfo.arguments).contains(seedDemoChatArgument)
    }

    private static func shouldUseCleanInMemoryStore() -> Bool {
        testHookArguments(ProcessInfo.processInfo.arguments).contains(uiTestArgument)
    }

    /// The launch arguments the test hooks (`-UITests`, `-SeedDemoChat`, …)
    /// may read: all of them in a DEBUG build — the UI tests and the
    /// screenshot harness run Debug — and none in Release. On a Mac anyone
    /// can launch the store build with arguments (`open -a Mercurius --args
    /// -UITests YES`), and `-UITests` would swap the Keychain item holding
    /// the under-13 stop for one emptied at every launch; on iOS an App Store
    /// build can't be given arguments at all.
    static func testHookArguments(_ arguments: [String]) -> [String] {
        #if DEBUG
        arguments
        #else
        []
        #endif
    }

    /// Where `CurriculumProgressStore` persists. Under `-UITests` this is a
    /// private, emptied defaults suite: the chat store is in-memory then, so
    /// resume pointers left by an earlier simulator run would dangle — and
    /// hide the lesson intro the first-run UI test anchors on. Evaluated once
    /// per process, so the wipe happens once per launch.
    public static let curriculumProgressPreferences: PreferenceStore =
        makeCurriculumProgressPreferences(arguments: testHookArguments(ProcessInfo.processInfo.arguments))

    static let uiTestProgressSuite = "com.mayoailiteracy.mercurius.uitests.curriculumProgress"
    static let uiTestLastActivitySuite = "com.mayoailiteracy.mercurius.uitests.lastActivity"
    static let uiTestReviewPromptSuite = "com.mayoailiteracy.mercurius.uitests.reviewPrompt"
    static let uiTestReminderCardSuite = "com.mayoailiteracy.mercurius.uitests.reminderCard"
    static let uiTestCertificateSuite = "com.mayoailiteracy.mercurius.uitests.certificate"
    static let uiTestStudySuite = "com.mayoailiteracy.mercurius.uitests.study"
    static let uiTestUsageSuite = "com.mayoailiteracy.mercurius.uitests.usage"
    static let uiTestStudyLoopSuite = "com.mayoailiteracy.mercurius.uitests.studyloop"
    static let uiTestCoachPilotSuite = "com.mayoailiteracy.mercurius.uitests.coachPilot"
    static let uiTestDailyDebateSuite = "com.mayoailiteracy.mercurius.uitests.dailyDebate"

    static func makeCurriculumProgressPreferences(arguments: [String]) -> PreferenceStore {
        guard arguments.contains(uiTestArgument) else { return UserDefaultsPreferenceStore() }
        return UserDefaultsPreferenceStore(defaults: makeDefaults(suite: uiTestProgressSuite, arguments: arguments))
    }

    /// `.standard`, or under `-UITests` the named private suite, emptied —
    /// so what one UI test leaves behind (a recent-activity stamp that would
    /// skip Home, a dismissed card) never reaches the next launch.
    static func makeDefaults(suite: String, arguments: [String]) -> UserDefaults {
        guard arguments.contains(uiTestArgument),
              let defaults = UserDefaults(suiteName: suite) else {
            return .standard
        }
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Build an `InMemoryChatStore` preloaded with a 50-message
    /// conversation. Not representative of real Claude output —
    /// just long enough that a LazyVStack has to lazily create cells
    /// and scroll perf has signal.
    ///
    /// Deterministic (same content every run) so scroll-time
    /// measurements are comparable across invocations.
    private static func makeDemoSeededChatStore() -> ChatStore {
        let store = InMemoryChatStore()
        // Seeded conversation is tagged Socratic — the default mode the
        // performance tests exercise. If perf tests ever care about
        // other modes, seed one per mode here.
        let convoId = store.createConversation(mode: .socratic)
        let start = Date().addingTimeInterval(-60 * 60)  // 1 hour ago

        let userPrompts = [
            "What's the alignment problem?",
            "Can you give me an example of a hallucination?",
            "How does RLHF differ from supervised fine-tuning?",
            "Why is 'fluency' not the same as 'accuracy'?",
            "What counts as 'training data', exactly?",
        ]
        let assistantReplies = [
            "The alignment problem is about getting AI behavior to match human intent, especially at scale. It gets harder as capability grows.",
            "A hallucination is when a model produces a confident-sounding statement that isn't grounded in fact. Classic example: citing a paper that doesn't exist.",
            "RLHF tunes the model based on human preference comparisons between outputs. Supervised fine-tuning just trains on labeled examples.",
            "Fluency is about producing plausible-looking text. Accuracy is about whether the text is correct. LLMs optimize for the first.",
            "The text corpus the model trained on — typically a huge mix of web pages, books, and code.",
        ]

        for i in 0..<50 {
            let role = i % 2 == 0 ? "user" : "assistant"
            let content: String
            if role == "user" {
                content = userPrompts[(i / 2) % userPrompts.count]
            } else {
                content = assistantReplies[(i / 2) % assistantReplies.count]
            }
            let message = StoredMessage(
                id: UUID(),
                role: role,
                content: content,
                createdAt: start.addingTimeInterval(TimeInterval(i * 30))
            )
            store.append(message, to: convoId)
        }

        log.info("Seeded demo chat with 50 messages (\(seedDemoChatArgument))")
        return store
    }
}

/// How recent a streak seed must be for Home to say a streak ended.
enum StreakSeedPolicy {
    /// One fetch per quarter hour at most, however often the student
    /// switches apps (a school's students share one IP's API limit).
    static let freshFor: TimeInterval = 15 * 60

    /// A seed succeeded within `freshFor` of `now`.
    static func isConfirmed(seededAt: Date?, now: Date) -> Bool {
        guard let seededAt else { return false }
        let age = now.timeIntervalSince(seededAt)
        return age >= 0 && age < freshFor
    }
}
