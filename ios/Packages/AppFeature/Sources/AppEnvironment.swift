import Foundation
import OSLog
import CurriculumFeature
import DailyDebateFeature
import EngagementFeature
import DesignSystem
import NetworkingKit
import PersistenceKit
import SettingsFeature
#if os(macOS)
import ChatFeature
#endif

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
    /// app is dark only (`BrandAppearance`), and Settings no longer shows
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
    /// When the student last did something, for the cold-launch resume.
    public let lastActivityStore: LastActivityStore
    /// The per-device App Store review prompt budget. Never reset.
    public let reviewPromptStore: ReviewPromptStore
    /// Whether the Home card offering weekly nudges has been answered.
    let reminderCardStore: ReminderCardStore
    /// Whether this device answered under 13 recently.
    let ageBlockStore: AgeBlockStore

    /// The printable certificates: who has earned which, and the name and
    /// dates they print (kept on this device only; Settings' resets erase
    /// them).
    public let certificates: CertificateCenter

    /// Daily Debate: the server's last answer, the countdown, the Home card
    /// and the Curriculum entry. Talks to the server only once consent is
    /// current (`AppEntryView` activates it); hidden while the server says
    /// off. Settings' resets erase it.
    public let dailyDebate: DailyDebateCenter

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
        if ProcessInfo.processInfo.arguments.contains("-UseLocalServer") {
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
        self.init(environment: environment, chatStore: store)
    }

    /// Inject a pre-built `ChatStore` — used by tests that run in
    /// contexts without a resolvable `Bundle.main.bundleIdentifier`
    /// (e.g. `swift test` on a CI runner), where SwiftData's default
    /// disk-backed container crashes with a fatal error inside Apple's
    /// framework rather than throwing — we can't catch a `fatalError`,
    /// so we have to avoid calling into SwiftData at all in those
    /// contexts.
    public init(environment: APIEnvironment = .production, chatStore: ChatStore?) {
        let identity = SessionIdentity(keychain: Self.makeKeychain(arguments: ProcessInfo.processInfo.arguments))
        self.sessionIdentity = identity
        self.apiClient = APIClient(
            environment: environment,
            sessionIdentity: identity
        )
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
        // Basics shows no streak (BEGINNER_GUIDE §2.5), but its turns still
        // move the server's streak: a Basics learner's save isn't toasted.
        streakStore.celebratesSaves = { [tracks] in tracks.track == .deepDive }
        self.lessonPlayerFlag = LessonPlayerFlag(preferences: Self.curriculumProgressPreferences, arguments: arguments)
        self.lessonAttempts = LessonAttemptStore(preferences: Self.curriculumProgressPreferences)
        self.progressSync = CurriculumProgressSync(
            progress: progress,
            remote: apiClient,
            sessionId: { try identity.current() },
            // UI tests are network-free, and a real pull could mark Lesson 1
            // complete from the simulator's Keychain session.
            isEnabled: !isUITesting
        )
        self.lastActivityStore = LastActivityStore(
            defaults: Self.makeDefaults(suite: Self.uiTestLastActivitySuite, arguments: arguments))
        self.reviewPromptStore = ReviewPromptStore(
            defaults: Self.makeDefaults(suite: Self.uiTestReviewPromptSuite, arguments: arguments))
        self.reminderCardStore = ReminderCardStore(
            defaults: Self.makeDefaults(suite: Self.uiTestReminderCardSuite, arguments: arguments))
        // `-KeepAgeBlock` lets a UI test relaunch into the block it just made.
        let ageBlockStore = AgeBlockStore(
            defaults: Self.makeDefaults(suite: Self.uiTestAgeBlockSuite, arguments: arguments,
                                        wipe: !arguments.contains(Self.keepAgeBlockArgument)))
        self.ageBlockStore = ageBlockStore
        self.certificates = CertificateCenter.make(
            progress: progress,
            defaults: Self.makeDefaults(suite: Self.uiTestCertificateSuite, arguments: arguments))
        let dailyDebateStore = DailyDebateStore(
            defaults: Self.makeDefaults(suite: Self.uiTestDailyDebateSuite, arguments: arguments))
        // UI tests anchor on the result's Share and Stats: no reminder ask
        // under them unless DEBUG `-DailyDebateReminderOffer` wants it.
        if isUITesting, !Self.testHookArguments(arguments).contains(Self.dailyDebateReminderOfferArgument) {
            dailyDebateStore.reminderOfferAnswered = true
        }
        let dailyDebate = DailyDebateCenter(
            api: apiClient,
            store: dailyDebateStore,
            sessionId: { try identity.current() },
            ageBlock: Self.dailyDebateAgeBlock(ageBlockStore)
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
                ChatViewModel(
                    apiClient: client,
                    sessionIdentity: identity,
                    store: chatStore,
                    streakStore: streak,
                    achievementStore: achievements
                )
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
    }

    /// The Keychain the session id lives in. DEBUG `-EphemeralSession` keeps
    /// it in memory instead, so screenshot runs (the Mac's `-MacSnapshot`)
    /// never create or read a real Keychain item on the machine. DEBUG
    /// `-EphemeralSessionId <id>` does the same, starting from that id, so a
    /// device check can relaunch into the same (mock server) session — a
    /// Daily Debate resumed after a quit — still without a Keychain item.
    static func makeKeychain(arguments: [String]) -> KeychainStore {
        #if DEBUG
        if let id = seededSessionId(arguments: arguments) {
            let keychain = EphemeralKeychain()
            try? keychain.set(id, for: SessionIdentity.keychainKey)
            return keychain
        }
        if arguments.contains(ephemeralSessionArgument) { return EphemeralKeychain() }
        #endif
        return Keychain()
    }

    static let ephemeralSessionArgument = "-EphemeralSession"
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

    /// Daily Debate's view of the app's 7-day under-13 block: the same
    /// `AgeBlock` marker the gate's "12 or younger" sets, so an under-13
    /// answer mid-debate (founder decision D9) blocks the device as the
    /// gate would, and the gate's block keeps Daily Debate shut too.
    static func dailyDebateAgeBlock(_ store: AgeBlockStore) -> DailyDebateAgeBlock {
        DailyDebateAgeBlock(isActive: { store.isActive() }, record: { store.record() })
    }

    /// DEBUG: keep the result screen's reminder ask under `-UITests`.
    static let dailyDebateReminderOfferArgument = "-DailyDebateReminderOffer"

    /// Whether Daily Debate may use the network: consent current, and not a
    /// (network-free) UI test unless the demo asks for it.
    static func dailyDebateMayLoad(consentCurrent: Bool, arguments: [String]) -> Bool {
        let hooks = testHookArguments(arguments)
        guard consentCurrent else { return false }
        if hooks.contains(dailyDebateDemoArgument) { return true }
        return !hooks.contains(uiTestArgument)
    }

    /// DEBUG, for screenshots: `-CurriculumTrack basics|deepDive` picks the
    /// course at launch, `-BasicsReadingSize standard|larger|largest` sets
    /// the Basics size (and answers the one-time offer), and
    /// `-BasicsSizeOffered YES` only answers the offer.
    static func applyDebugTrack(_ tracks: CurriculumTrackStore, arguments: [String]) {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "CurriculumTrack"), let track = CurriculumTrack(rawValue: raw) {
            tracks.choose(track)
        }
        if let raw = defaults.string(forKey: "BasicsReadingSize"), let size = ReadingSize(rawValue: raw) {
            tracks.setBasicsReadingSize(size)
        } else if defaults.bool(forKey: "BasicsSizeOffered") {
            tracks.markReadingSizeOfferHandled()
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

    /// The launch arguments the test hooks (`-UITests`, `-KeepAgeBlock`,
    /// `-SeedDemoChat`) may read: all of them in a DEBUG build — the UI
    /// tests and the screenshot harness run Debug — and none in Release.
    /// On a Mac anyone can launch the store build with arguments (`open -a
    /// Mercurius --args -UITests YES`), and `-UITests` would move the
    /// under-13 block into a suite wiped at every launch, ending its 7-day
    /// stop; on iOS an App Store build can't be given arguments at all.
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
    static let uiTestAgeBlockSuite = "com.mayoailiteracy.mercurius.uitests.ageBlock"
    static let uiTestCertificateSuite = "com.mayoailiteracy.mercurius.uitests.certificate"
    static let uiTestDailyDebateSuite = "com.mayoailiteracy.mercurius.uitests.dailyDebate"
    static let keepAgeBlockArgument = "-KeepAgeBlock"

    static func makeCurriculumProgressPreferences(arguments: [String]) -> PreferenceStore {
        guard arguments.contains(uiTestArgument) else { return UserDefaultsPreferenceStore() }
        return UserDefaultsPreferenceStore(defaults: makeDefaults(suite: uiTestProgressSuite, arguments: arguments))
    }

    /// `.standard`, or under `-UITests` the named private suite, emptied —
    /// so what one UI test leaves behind (a recent-activity stamp that would
    /// skip Home, a dismissed card) never reaches the next launch.
    static func makeDefaults(suite: String, arguments: [String], wipe: Bool = true) -> UserDefaults {
        guard arguments.contains(uiTestArgument),
              let defaults = UserDefaults(suiteName: suite) else {
            return .standard
        }
        if wipe { defaults.removePersistentDomain(forName: suite) }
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
