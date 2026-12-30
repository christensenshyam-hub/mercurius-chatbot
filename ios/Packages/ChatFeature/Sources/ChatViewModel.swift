import Foundation
import Observation
import DesignSystem
import NetworkingKit
import PersistenceKit

/// View model for the chat screen.
///
/// Lifecycle:
/// - Constructed with an `APIClient` and a `SessionIdentity`.
/// - Owns the list of visible messages and a draft input.
/// - `send()` appends the user message, opens an SSE stream, and
///   updates the pending assistant message as deltas arrive.
/// - `cancel()` aborts an in-flight request.
///
/// State machine:
/// ```
/// idle → sending → streaming → idle
///          └───→ error (retryable / not)
/// ```
///
/// Isolated to the main actor — all state reads/writes happen on main.
@MainActor
@Observable
public final class ChatViewModel {
    // MARK: - Observable state

    public private(set) var messages: [ChatMessage] = []
    public var draft: String = ""
    public private(set) var phase: Phase = .idle

    /// A photo the user attached to the next message, already prepared
    /// (`attachImage`). Drives the composer's thumbnail; uploaded when the
    /// message is sent. Nil = none.
    public private(set) var pendingImage: ChatImage?

    /// A picked photo is still being downsampled and encoded. Send waits
    /// for it.
    public private(set) var isPreparingAttachment = false

    /// Why the last picked photo couldn't be attached; safe to show. Cleared
    /// by the next pick or removal.
    public private(set) var attachmentError: String?

    /// The server's copy, shown over the composer, when a photo turn came
    /// back unsent because today's photo uploads are used up
    /// (`returnPhotoTurnToComposer`). Stays until the next request, pick or
    /// removal, or until the thread changes. Set, it also means the phase's
    /// last move to idle wasn't a reply arriving.
    public private(set) var photoLimitNotice: String?

    /// While a failed reply's Retry would be refused again — the per-minute
    /// limit's `retryAfterSec` — when it can go. Set only with a retryable
    /// failure that says how long to wait; cleared by the model itself when
    /// the wait ends (so Retry comes back on its own) and by the next
    /// failure. `retry()` does nothing before it. Hosts show a countdown on
    /// Retry and keep it disabled until then.
    public var retryAvailableAt: Date? {
        guard case .failed(_, true) = phase else { return nil }
        return retryHeldUntil
    }
    private var retryHeldUntil: Date?
    @ObservationIgnored private var retryHoldTask: Task<Void, Never>?

    /// While Retry is held (`retryAvailableAt`), the whole seconds left on
    /// the hold, which the model counts down itself once a second; nil when
    /// Retry can go. Hosts show it on Retry ("Retry in 42s").
    var retrySecondsLeft: Int? {
        guard case .failed(_, true) = phase else { return nil }
        return retryCountdown
    }
    private var retryCountdown: Int?

    /// The reply still waiting for its first word, and how far its waiting
    /// line has moved on ("Merc is thinking…", "Still thinking…", "Taking a
    /// little longer than usual…"). Starts again at `.thinking` with every
    /// new placeholder (each send and each Retry), and the model moves it
    /// on at `ReplyWait.startsAfter`, at most twice: rows draw the stage
    /// they're given (`ReplyWait.stage(for:pending:)`), so only the waiting
    /// row redraws, and only when the line changes. A `status: checking`
    /// frame moves it to `.writing` ("Merc is writing…") and
    /// stops the clock (`markReplyHeldBack`). Left as it was once the first
    /// word arrives (the row stops drawing it).
    private(set) var replyWait: PendingReplyWait?
    @ObservationIgnored private var replyWaitTask: Task<Void, Never>?

    /// How the model waits for a moment on its own timers (the waiting
    /// line, the Retry countdown). Real time; tests speed it up.
    @ObservationIgnored var sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void = {
        try await Task.sleep(until: $0, clock: .continuous)
    }
    /// The moment those timers count from. Real time; tests set it with
    /// `sleepUntil` so both read the same clock (a real start against a
    /// hand-moved sleep left the deadlines short by however long the test
    /// took to get there).
    @ObservationIgnored var timerNow: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }

    /// Active teaching mode. Defaults to `socratic` on first launch;
    /// updated from the server on each `complete` event and on
    /// successful `switchMode(to:)` calls. Spec R2: `socratic` is the
    /// ordinary chat's server mode; whether a thread answers first or
    /// guides first is its tutoring style (`currentTutoring`), not a mode.
    public private(set) var currentMode: ChatMode = .socratic

    /// State of an in-flight mode switch, used by the UI to disable
    /// title menu and show a progress indicator.
    public private(set) var modeSwitchInFlight: ChatMode?

    // MARK: - Spec R2 coaching ("Merc asks")

    /// The active thread's recorded tutoring style
    /// (`ConversationRecord.tutoring`); nil when none is recorded.
    private var threadTutoring: TutoringStyle?

    /// The message whose card is this conversation's one active coaching
    /// sequence. Every other card is inert until explicitly reactivated.
    public private(set) var activeCoachMessageId: UUID?

    // MARK: - Commit first (rules and methods in `CommitPrompt.swift`)

    /// "Before I show you: where are you on this?", over the reply it names.
    /// Nil: nothing is held behind it.
    public internal(set) var commitPrompt: CommitPrompt?
    /// The reply a tap on the line showed: VoiceOver reads it out.
    var revealedByCommit: UUID?
    /// When things happened around the newest line.
    @ObservationIgnored var commitTimeline: CommitTimeline?
    /// That turn's: what the line records waits for it.
    @ObservationIgnored var commitCredit: TurnCredit?
    @ObservationIgnored var commitFirstOn = false
    /// The finished card "Your turn: one like it" shows under (`YourTurn.swift`).
    public internal(set) var yourTurnMessageId: UUID?
    @ObservationIgnored var yourTurnOn = false

    /// The student flipped the composer's "Replying to Merc's question"
    /// label: the draft goes as a new question. Reset after each send.
    public var sendDraftAsNewQuestion = false

    /// Whether coaching is on for this build and server (`CoachFlag`), set
    /// by the host (`configureCoach`). Off by default: tests, previews and
    /// hosts that never configure it get exactly the pre-Spec R2 chat.
    @ObservationIgnored private var coachGate: @MainActor () -> Bool = { false }
    /// The style a new ordinary chat starts with (Settings' explicit
    /// preference, else answer first).
    @ObservationIgnored private var tutoringDefaultProvider: @MainActor () -> TutoringStyle = { .answerFirst }
    /// "Retry question" for a missing card.
    @ObservationIgnored private var coachRetrier: CoachRetrying?
    /// Help inside a card (`/api/coach/help`). Nil once the server turned out
    /// not to have it.
    @ObservationIgnored private var coachHelper: CoachHelping?
    @ObservationIgnored private var cardHelpTasks: [UUID: Task<Void, Never>] = [:]
    private struct CardHelpRequest {
        let kind: CoachHelpKind
        let turn: Int
        let id: String
    }
    /// The newest help request of each card, for a retry.
    @ObservationIgnored private var cardHelpRequests: [UUID: CardHelpRequest] = [:]
    /// Help on its way into a card, or why there is none, by message.
    public internal(set) var cardHelp: [UUID: CoachHelpProgress] = [:]
    /// Spec R2 Pass 3: the on-device study bank (opt-in). Nil: nothing is
    /// ever saved from the chat (tests, previews, the Mac).
    @ObservationIgnored public private(set) var studyTopics: StudyTopicSaving?
    /// Answers whose savable card arrived in this app run (Spec R2 Pass 3):
    /// only these bring the "Save topics" invitation, and only these are
    /// saved when it is accepted. A thread restored from History has none.
    @ObservationIgnored private var liveStudyExchanges: Set<UUID> = []
    /// Answers whose "Save for review" the device refused: the chip says so
    /// and stays tappable.
    public private(set) var reviewSaveFailed: Set<UUID> = []
    /// The newest request's id: a card whose request isn't this one arrived
    /// late and never takes over the newest problem.
    @ObservationIgnored private var latestRequestId: String?
    /// Streams whose answer is done but whose card is still coming. Not
    /// cancelled by a new send (cancelling would skip the server's save of
    /// the answer); their late frames land per `applyCoachEvent`.
    @ObservationIgnored private var cardTasks: [String: Task<Void, Never>] = [:]
    /// Streams still running only for their answer's card (tests).
    var cardStreamCount: Int { cardTasks.count }
    /// Spec R2 §10: the local pilot recorder (`CoachTelemetry`). Nil:
    /// nothing is recorded (tests, previews, the Mac).
    @ObservationIgnored public private(set) var telemetry: CoachTelemetry?
    /// Answers (assistant placeholders) to counted free-chat questions still
    /// streaming: only these record `answer_rendered` (never "Show steps",
    /// "Explain simply", a [Q] pick or a card reply). Run memory only.
    @ObservationIgnored private var questionAnswerIds: Set<UUID> = []
    /// A "Retry question" on its way, by message.
    public private(set) var cardRetryInFlight: Set<UUID> = []
    /// "Retry question" requests the server answered, by message. The
    /// server takes at most `cardRetryLimit` per answer (`COACH_RETRY_MAX`,
    /// then 429 `retry_limit`), so the action goes away after that instead of
    /// failing silently.
    public private(set) var cardRetryAttempts: [UUID: Int] = [:]
    /// server.js `COACH_RETRY_MAX` (CoachWireContractTests keeps them equal).
    static let cardRetryLimit = 2

    public enum Phase: Equatable, Sendable {
        /// No request in flight.
        case idle
        /// Request sent, waiting on first token.
        case sending
        /// Deltas are arriving.
        case streaming
        /// The last request failed. `reason` is safe to show.
        /// `isRetryable` drives the Retry button.
        case failed(reason: String, isRetryable: Bool)
    }

    // MARK: - Dependencies

    private let chatClient: ChatStreaming
    private let modeClient: ModeChanging
    private let sessionIdProvider: @Sendable () throws -> String
    private let store: ChatStore?
    /// Image upload client + preparer for attached photos. `imageUploader` is
    /// nil in tests that don't exercise attachments; the production init wires
    /// the real `APIClient`.
    private let imageUploader: ImageUploading?
    private let preparer: ImagePreparing
    /// Reports objectionable AI responses (App Store Guideline 1.2). Nil in
    /// tests that don't exercise it; the production init wires `APIClient`.
    private let reporting: Reporting?
    /// Engagement stores. Optional — nil in tests that don't exercise
    /// streaks/achievements. Streak is captured from each `complete` event;
    /// achievements are awarded at chat milestones.
    private let streakStore: StreakStore?
    private let achievementStore: AchievementStore?
    /// What the server's session mode is known to be. Shared across the
    /// app's chat models in production; tests get their own.
    @ObservationIgnored private let serverModes: ServerSessionModes
    /// This model took its mode from a stored thread, not from the server
    /// (`hydrateFromStore`), so until the server reports its mode the two
    /// may disagree.
    @ObservationIgnored private var modeAdoptedFromStore = false
    /// A mode change failed after it may have reached the server, so the
    /// session's mode is unknown: the next free-chat turn syncs it first.
    @ObservationIgnored private var serverModeUncertain = false
    /// A request moving the server's mode that is still on its way. A mode
    /// switch waits for it, so the student's choice is the last one the
    /// server sees (a Stop or New Chat doesn't call the request back).
    @ObservationIgnored private var pendingServerModeSync: Task<Void, Never>?
    /// Standby gamification — set post-init via `configureGamification`. When a
    /// reasoning move is detected in a send, a gated, fire-and-forget event is
    /// requested (the server decides). No-op unless the feature is on.
    @ObservationIgnored private var gamificationStore: GamificationStore?
    @ObservationIgnored private var progressionProvider: ProgressionProviding?

    /// Fired when the lesson is completed this turn (proficiency demonstrated).
    /// Set by the curriculum lesson view; nil for normal chat — so its non-nil
    /// state also marks "this is a lesson conversation".
    @ObservationIgnored public var onLessonComplete: (() -> Void)?

    /// Bumps each time the current turn reports lesson completion (server flag
    /// or a pass marker in the reply text), so the lesson view can present a
    /// celebration. Observable on purpose; distinct from `onLessonComplete`,
    /// which marks progress.
    public private(set) var lessonCompletionEvents = 0

    /// A lesson thread sets `onLessonComplete`; normal chat leaves it nil. Used
    /// to gate marker handling so ordinary chat text is never touched.
    var isLessonConversation: Bool { onLessonComplete != nil }

    /// Whose task this chat is (`CastMember.performing`). The mode says so; a
    /// message never does. A lesson is the lesson's, whatever the mode.
    var castTask: CastTask { isLessonConversation ? .general : currentMode.castTask }

    /// The chat's colours are its mode's, whoever steps in for one turn.
    var theme: BrandTheme { BrandTheme(CastMember.performing(castTask)) }

    /// The page's colours on the iPhone. On white a chat with help lines in
    /// it, or one closed for age, is Merc's whatever its mode: Mars's red is
    /// no colour for it. The night look and the Mac keep the mode's.
    func theme(look: BrandLook) -> BrandTheme {
        look == .white && isQuiet ? .merc : theme
    }

    /// Help lines on the page, or the chat is closed for age.
    var isQuiet: Bool { MercChatSnapshot.isQuiet(displayedMessages) || isClosedForAge }

    /// Whose name this chat's own words say (`ChatCast.host`).
    var host: CastMember {
        ChatCast.host(of: castTask, in: displayedMessages, isQuiet: isQuiet)
    }

    /// Who the next reply is shown under, nil for Merc.
    private var nextHelper: CastMember? {
        let member = CastMember.performing(castTask, isQuiet: isClosedForAge || messages.contains(where: \.needsSupport))
        return member == .merc ? nil : member
    }

    /// The curriculum lesson this thread belongs to (e.g. `"u1_l1"`), set by
    /// `beginLessonConversation` / `resumeLesson`. Nil in free chat. Travels
    /// with a report so a reviewer can open the same lesson.
    public private(set) var currentLessonId: String?

    /// What happened to the most recent `reportMessage` call. Observable so a
    /// host can drive its one feedback alert from the real result rather than
    /// confirming before the request has been sent.
    public private(set) var lastReportOutcome: ReportOutcome?

    /// Result of a report submission. `failed` carries a user-safe reason.
    public enum ReportOutcome: Equatable, Sendable {
        case sent
        case failed(String)
    }

    /// Set during streaming if a pass marker arrives in the raw deltas, so a
    /// stream that truncates before its `.complete` event (legacy backend, no
    /// flag) still registers the completion. Reset at the start of each turn.
    @ObservationIgnored private var sawPassMarkerThisTurn = false
    /// The `[CURRICULUM: …]` opener, sent wire-only (hidden from the visible
    /// thread) as the FIRST user message on every lesson turn so the server
    /// keeps the whole lesson — including graded follow-ups — in curriculum mode.
    @ObservationIgnored private var lessonWirePrefix: ChatMessageDTO?

    /// Set by `makeLesson` until `beginLessonConversation` / `resumeLesson`
    /// anchors the lesson. A send before then (the composer behind the intro)
    /// would open an ordinary chat thread with no curriculum opener.
    @ObservationIgnored var awaitsLessonStart = false

    // MARK: - Private

    private var streamingTask: Task<Void, Never>?
    @ObservationIgnored private var attachmentTask: Task<Void, Never>?
    @ObservationIgnored private var attachmentGeneration = 0

    /// Streamed text not yet applied to the reply. Every `messages` mutation
    /// re-renders the thread, so deltas after a turn's first are applied at
    /// most once per `deltaFlushInterval`.
    @ObservationIgnored private var pendingDelta = ""
    @ObservationIgnored private var deltaFlushTask: Task<Void, Never>?
    @ObservationIgnored private var appliedFirstDeltaThisTurn = false
    /// The raw stream since its last newline, so a pass marker is detected on
    /// its own line without rescanning the whole reply on every delta.
    @ObservationIgnored private var rawStreamLineTail = ""
    static let deltaFlushInterval: Duration = .milliseconds(70)
    /// The active conversation id. Public read so the curriculum lesson view can
    /// record it for resume; only the view model mutates it.
    public private(set) var conversationId: UUID? {
        didSet {
            if remembersOpenThread, conversationId != oldValue { store?.openConversationId = conversationId }
        }
    }
    /// The iPhone's main chat: the app reopens the thread that was open, not
    /// the one written in last (they differ after a change of mode). Never a
    /// lesson's thread.
    @ObservationIgnored private let remembersOpenThread: Bool

    /// The clock a daily limit's reset time is read on ("Try again after
    /// 8:00 PM"). The device's own; tests pin it.
    var clock: LocalClock = .current

    /// Response-mode used by the most recent `send` call. `retry()`
    /// reuses this so a failed deep request retries deep, not as a
    /// concise one-off. Defaults to `.concise` (the mobile default).
    private var lastResponseMode: ResponseMode = .concise

    // MARK: - Init

    /// Production initializer — takes the real `APIClient`, a
    /// `SessionIdentity`, and (optionally) a persistence store so
    /// conversations survive app kills.
    public convenience init(
        apiClient: APIClient,
        sessionIdentity: SessionIdentity,
        store: ChatStore? = nil,
        streakStore: StreakStore? = nil,
        achievementStore: AchievementStore? = nil,
        remembersOpenThread: Bool = false
    ) {
        self.init(
            chatClient: apiClient,
            modeClient: apiClient,
            sessionIdProvider: { try sessionIdentity.current() },
            store: store,
            imageUploader: apiClient,
            reporting: apiClient,
            streakStore: streakStore,
            achievementStore: achievementStore,
            serverModes: .shared,
            remembersOpenThread: remembersOpenThread
        )
    }

    /// Designated initializer — useful in tests, where stub clients
    /// and a fixed session id can be injected.
    public init(
        chatClient: ChatStreaming,
        modeClient: ModeChanging,
        sessionIdProvider: @escaping @Sendable () throws -> String,
        store: ChatStore? = nil,
        imageUploader: ImageUploading? = nil,
        preparer: ImagePreparing = JPEGImagePreparer(),
        reporting: Reporting? = nil,
        streakStore: StreakStore? = nil,
        achievementStore: AchievementStore? = nil,
        serverModes: ServerSessionModes? = nil,
        hydrateOnInit: Bool = true,
        remembersOpenThread: Bool = false
    ) {
        self.remembersOpenThread = remembersOpenThread
        self.chatClient = chatClient
        self.modeClient = modeClient
        self.sessionIdProvider = sessionIdProvider
        self.store = store
        self.imageUploader = imageUploader
        self.preparer = preparer
        self.reporting = reporting
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.serverModes = serverModes ?? ServerSessionModes()
        if hydrateOnInit { hydrateFromStore() }
    }

    /// Load the latest persisted conversation, if any. Runs on init
    /// so the UI can render immediately without a loading flicker.
    ///
    /// Mode-resume policy: pick the conversation that was most
    /// recently updated across every mode and adopt ITS mode as the
    /// current one. That way a user who was in Debate when the app
    /// quit lands back in Debate on relaunch — without any persisted
    /// "current mode" pref of our own. The server's session keeps its own
    /// mode (the one the student last switched to, maybe in a thread that
    /// isn't the latest), so the first free-chat turn moves it to this
    /// thread's first (`alignServerMode`).
    ///
    /// With `remembersOpenThread` it is the thread that was open, while it
    /// is still there: a Debate opened again and not yet written in isn't the
    /// latest.
    private func hydrateFromStore() {
        guard let store else { return }
        modeAdoptedFromStore = true
        let open = remembersOpenThread ? store.openConversationId.flatMap { store.loadConversation(conversationId: $0) } : nil
        if let convo = open.flatMap({ ChatMode(rawValue: $0.mode) == nil ? nil : $0 })
            ?? store.latestConversationId().flatMap({ store.loadConversation(conversationId: $0) }),
           let parsed = ChatMode(rawValue: convo.mode) {
            conversationId = convo.id
            currentMode = parsed
            messages = convo.messages.compactMap(Self.hydratedMessage)
            adoptCoachState(of: convo)
            markInterruptedIfTrailingUserTurn()
        } else {
            // Fresh install, cleared store — or the latest record carries a
            // mode this build no longer knows (e.g. the retired "direct"
            // from shipped betas). Never adopt an unknown-mode thread as
            // the writable active conversation: new turns would persist
            // into a record whose tag lies about its contents, breaking the
            // mode-locked invariant. The legacy thread stays in History.
            conversationId = store.createConversation(mode: currentMode)
        }
    }

    /// A loaded thread that ends on the student's turn lost its reply — the
    /// app was killed or left mid-stream, or the send failed in an earlier
    /// model. Only the user turn is ever persisted before the reply, so offer
    /// Retry instead of an unanswered question with no way forward.
    private func markInterruptedIfTrailingUserTurn() {
        guard let last = messages.last, last.role == .user else { return }
        // A card reply whose card is no longer waiting for it (the server
        // refused it, or the card moved on) has nothing to replay: resending
        // it would go out as a brand-new question made of the choice text.
        // The card already shows where it stands, so the composer is free.
        if last.isCoachReply, interruptedCardReply(last) == nil { return }
        holdRetry(for: nil)
        phase = .failed(reason: "\(host.name)'s reply was interrupted.", isRetryable: true)
    }

    /// Rebuild one persisted record as a renderable message. Unknown roles
    /// are skipped rather than crashing. Empty user content — a photo-only
    /// turn persisted by an older build (image bytes are in-memory only) —
    /// is healed to the same placeholder new sends use, so the turn stays
    /// visible and its replay is never rejected as empty content.
    private static func hydratedMessage(_ record: StoredMessage) -> ChatMessage? {
        guard let role = ChatMessage.Role(rawValue: record.role) else { return nil }
        var content = record.content
        if role == .user, content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content = photoOnlyContent
        }
        // Spec R2 metadata comes back as it was, without rerunning
        // anything: a reply that never landed reopens its card, a card that
        // never came leaves nothing (`CoachCardState.restored`).
        let meta = MessageMeta.decode(record.meta)
        var message = ChatMessage(
            id: record.id,
            role: role,
            content: content,
            createdAt: record.createdAt,
            status: .idle,
            serverMessageId: meta?.serverMessageId,
            coach: meta?.coach?.restored(),
            coachReply: role == .user ? meta?.coachReply : nil,
            needsSupport: role == .assistant && meta?.support == true
        )
        if role == .assistant { message.helper = meta?.helper.flatMap(CastMember.init(rawValue:)) }
        return message
    }

    /// A loaded thread's coaching state: its recorded style, and its one
    /// active card — the latest answer's, if that card is still open.
    /// The active card is the NEWEST open one, wherever it sits: a card
    /// that stays open after Merc's follow-up (its reply kept the exchange
    /// going) is no longer on the latest assistant message. Any older card
    /// still open is set aside (folded, one tap from live again), so no card
    /// comes back open but dead (final review composer F1).
    private func adoptCoachState(of convo: StoredConversation?) {
        yourTurnMessageId = nil
        revealedByCommit = nil
        threadTutoring = convo?.tutoring.flatMap(TutoringStyle.init(rawValue:))
        let open = messages.indices.filter { messages[$0].role == .assistant && messages[$0].coach?.status == .open }
        activeCoachMessageId = open.last.map { messages[$0].id }
        for idx in open.dropLast() { messages[idx].coach?.release() }
    }

    /// What a photo-only user turn says, on screen and on the wire.
    static let photoOnlyContent = "[Shared an image]"

    /// Ensure a conversation exists and return its id. Creates one in
    /// the current mode lazily if the store is present but no
    /// conversation has been opened yet. Returns `nil` if no store is
    /// attached.
    private func ensureConversationId() -> UUID? {
        guard let store else { return nil }
        if let existing = conversationId { return existing }
        let fresh = store.createConversation(mode: currentMode)
        conversationId = fresh
        return fresh
    }

    private func persistMessage(_ message: ChatMessage) {
        guard let store, let convoId = ensureConversationId() else { return }
        // A crisis reply may be saved already, before it was whole
        // (`keepSupportReply`).
        if message.needsSupport, store.loadMessages(conversationId: convoId).contains(where: { $0.id == message.id }) {
            return persistUpdate(of: message)
        }
        store.append(
            StoredMessage(
                id: message.id,
                role: message.role.rawValue,
                content: message.content,
                createdAt: message.createdAt,
                meta: message.storedMeta
            ),
            to: convoId
        )
    }

    /// Rewrite an already-saved message (its final text, its card). A no-op
    /// when the message was never saved or its thread is gone.
    private func persistUpdate(of message: ChatMessage) {
        guard let store, let conversationId else { return }
        store.update(
            StoredMessage(
                id: message.id,
                role: message.role.rawValue,
                content: message.content,
                createdAt: message.createdAt,
                meta: message.storedMeta
            ),
            in: conversationId
        )
    }

    // MARK: - Actions

    /// Send the current draft as a user message.
    ///
    /// No-op if the draft is empty or a request is already in flight.
    /// After a previous failure, an empty failed reply is dropped; one that
    /// had already streamed text is kept as cut off and sent on the wire
    /// (see `settleTrailingFailedReply`).
    ///
    /// `responseMode` controls the answer's length / depth. The default
    /// is `.concise` — the mobile-native short answer. The "Explain
    /// more" affordance flips this to `.deep` for one round; see
    /// `explainMore()`.
    /// Attach a photo to the next message. It is downsampled and encoded for
    /// upload once, off the main actor; the original bytes are not kept.
    public func attachImage(data: Data) {
        attachmentTask?.cancel()
        attachmentGeneration += 1
        let generation = attachmentGeneration
        pendingImage = nil
        attachmentError = nil
        photoLimitNotice = nil
        isPreparingAttachment = true
        let preparer = self.preparer
        attachmentTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ChatImage.prepare(data, preparer: preparer) }
            }.value
            guard let self, generation == self.attachmentGeneration else { return }
            self.isPreparingAttachment = false
            self.attachmentTask = nil
            switch result {
            case .success(let image):
                self.pendingImage = image
            case .failure(let error):
                self.attachmentError = (error as? ImagePreparationError)?.userMessage
                    ?? "Couldn't attach that photo. Try again."
            }
        }
    }

    /// Remove the pending photo attachment (or abandon one still preparing).
    public func clearAttachment() {
        attachmentTask?.cancel()
        attachmentTask = nil
        attachmentGeneration += 1
        isPreparingAttachment = false
        pendingImage = nil
        attachmentError = nil
        photoLimitNotice = nil
    }

    public func send(responseMode: ResponseMode = .concise) {
        guard !isPreparingAttachment else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // A short reply typed in the composer while a card is open answers
        // that card, under the composer's "Replying to Merc's question"
        // label (one tap sends it as a new question instead).
        if let cardMessageId = composerReplyTarget {
            guard answerCard(messageId: cardMessageId, text: text) else { return }
            draft = ""
            sendDraftAsNewQuestion = false
            return
        }
        let attachedImage = pendingImage
        guard submitTurn(text: text, image: attachedImage, responseMode: responseMode) else { return }
        draft = ""
        pendingImage = nil
        sendDraftAsNewQuestion = false
    }

    /// Add a student turn to the thread and start its reply. Reads neither
    /// the draft nor the attached photo: `send()` passes those in and clears
    /// them, and a quiz pick passes only itself. False when nothing was sent.
    /// What kind of student turn `submitTurn` sends (Spec R2).
    private enum TurnKind {
        /// A new question (or anything typed): releases the active card.
        case question
        /// A reply to the card on `cardMessageId`.
        case coachReply(CoachReplyPayload, cardMessageId: UUID)
        /// A card's "Show steps" / "Explain simply": direct help this turn,
        /// the card left as it is.
        case directive(CoachDirective)
    }

    @discardableResult
    private func submitTurn(text: String, image attachedImage: ChatImage?, responseMode: ResponseMode,
                            kind: TurnKind = .question, countsAsQuestion: Bool = true) -> Bool {
        // A mode switch that lands swaps the thread and cancels the reply
        // running then, so a turn started while one is in flight would
        // vanish, its reply cut off after the server had already taken it.
        // The turn waits (its draft stays) until the switch has landed.
        guard !awaitsLessonStart, modeSwitchInFlight == nil, !isClosedForAge else { return false }
        // Allow sending text, a photo, or both — but not nothing.
        guard !text.isEmpty || attachedImage != nil else { return false }

        switch phase {
        case .sending, .streaming:
            return false  // in flight — ignore
        case .idle:
            break
        case .failed:
            settleTrailingFailedReply()
        }
        // The last answer was still behind its line: it shows, unread.
        endCommit(.abandoned)
        yourTurnMessageId = nil
        let mercAnswered = messages.contains { $0.role == .assistant && !$0.content.isEmpty }

        // A photo-only turn must never carry empty content: Anthropic
        // rejects empty user text when the thread is replayed on later
        // curriculum turns (bricking the lesson), and an empty persisted
        // turn hydrates as an invisible message after relaunch. Mirror the
        // server's own dbHistory substitution.
        let content = text.isEmpty && attachedImage != nil ? Self.photoOnlyContent : text
        photoLimitNotice = nil
        // Spec R2: a new question moves focus off the card it leaves behind
        // (still readable), and an empty thread's first turn records the
        // style it was asked in.
        var coachReplyRef: CoachReplyRef?
        var options: ChatRequestOptions
        // Asked past a card that can still be answered: the server closes it
        // if its reply gives the card's answer away.
        let openCard = openCardPayload
        // Spec R2 §10: whether the student moved on while a card was live
        // (recorded, never counted as a failure).
        var cardWasLive = false
        switch kind {
        case .question:
            cardWasLive = messages.contains { message in
                guard let status = message.coach?.status else { return false }
                return status == .open || status == .pending || status == .awaitingReply
            }
            releaseActiveCoach()
            if coachEnabled, currentMode == .socratic, threadTutoring == nil, messages.isEmpty {
                recordTutoring(currentTutoring)
            }
            options = coachOptions(openCard: openCard)
        case .coachReply(let payload, _):
            coachReplyRef = CoachReplyRef(cardId: payload.cardId, turn: payload.turn, choiceId: payload.choiceId)
            options = coachOptions(reply: payload)
        case .directive(let directive):
            options = coachOptions(directive: directive, openCard: openCard)
        }
        var userMessage = ChatMessage(role: .user, content: content, image: attachedImage)
        userMessage.coachReply = coachReplyRef
        messages.append(userMessage)
        persistMessage(userMessage)
        // What this turn earns and records waits for its reply (`TurnCredit`).
        let credit = TurnCredit()
        if case .question = kind, countsAsQuestion, !isLessonConversation {
            let mode = telemetryMode, live = cardWasLive
            credit.add { [telemetry] in
                telemetry?.questionAsked(mode: mode, hasPhoto: attachedImage != nil, cardWasLive: live)
            }
        }
        // Replies to a "Merc asks" card earn nothing and never touch the
        // streak or achievements (Spec R2; PROGRESS.md decision 3).
        if coachReplyRef == nil {
            creditSend(to: credit)
            credit.add { [weak self] in self?.recordReasoningMove(from: text) }
        }

        var assistantPlaceholder = ChatMessage(
            role: .assistant,
            content: "",
            status: .streaming
        )
        assistantPlaceholder.requestId = options.requestId
        assistantPlaceholder.helper = nextHelper
        messages.append(assistantPlaceholder)
        let assistantId = assistantPlaceholder.id
        if case .question = kind, countsAsQuestion, !isLessonConversation, telemetry != nil {
            questionAnswerIds.insert(assistantId)
        }
        if case .question = kind, countsAsQuestion {
            beginCommit(for: assistantId, text: text, hasPhoto: attachedImage != nil, mercAnswered: mercAnswered,
                        credit: credit)
        }
        startReplyWait(for: assistantId)

        phase = .sending
        lastResponseMode = responseMode
        latestRequestId = options.requestId
        lastRequest = LastRequest(responseMode: responseMode,
                                  injectedUserTurn: nil,
                                  image: attachedImage,
                                  options: options,
                                  credit: credit)

        streamingTask = Self.replyTask { [weak self] in
            await self?.runSend(assistantId: assistantId, responseMode: responseMode, image: attachedImage,
                                options: options, credit: credit)
        }
        return true
    }

    /// Send a quiz-option tap as a normal, VISIBLE user turn ("I picked B) …").
    /// Reuses send()'s full plumbing (placeholder, persistence, retry capture,
    /// curriculum wire prefix in runSend) so server-side history stays a
    /// coherent user/assistant alternation — the model just sees the student
    /// answering its question. Balanced budget: the reaction beat teaches.
    /// Also allowed after a failure: a [Q] that streamed in full before the
    /// reply was cut off can still be answered, and `send()` keeps that reply
    /// on the wire, so the model sees the question being answered.
    /// The pick goes alone: whatever the student had typed or attached stays
    /// in the composer, and a photo still being prepared doesn't hold it up.
    public func sendQuickReply(_ text: String) {
        // A pick answers Merc's in-reply check; it isn't a new question.
        submitTurn(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                   image: nil,
                   responseMode: .balanced,
                   countsAsQuestion: false)
    }

    /// Attach the standby gamification store + provider after init (avoids a
    /// SwiftUI @State ordering problem at the call site). The feature stays
    /// no-op when off — `recordEvent` is gated in the store.
    public func configureGamification(store: GamificationStore, provider: ProgressionProviding) {
        self.gamificationStore = store
        self.progressionProvider = provider
    }

    /// The Task every reply streams in. It holds a background task (iOS), so
    /// a short app switch doesn't kill the stream before the reply is saved.
    private static func replyTask(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            let endBackgroundTask = ReplyBackgroundTask.begin()
            defer { endBackgroundTask() }
            await operation()
        }
    }

    /// Detect a reasoning move in the user's turn and request a gated XP
    /// evaluation (the server decides, validates, and caps). Fire-and-forget;
    /// never blocks the send. No-op unless gamification is configured + on.
    private func recordReasoningMove(from userText: String) {
        guard let gamificationStore, let provider = progressionProvider,
              let reason = ReasoningMoveDetector.detect(in: userText),
              let sid = try? sessionIdProvider() else { return }
        Task { await gamificationStore.recordEvent(using: provider, sessionId: sid, reason: reason, sourceType: "chat") }
    }

    /// Upload the attached photo (if any), then open the chat stream with its
    /// id so the server can show it to Claude. Upload failures mark the turn
    /// failed (retryable) without ever opening the stream.
    private func runSend(assistantId: UUID, responseMode: ResponseMode, image: ChatImage?,
                         options: ChatRequestOptions = .none, credit: TurnCredit? = nil) async {
        var imageId: String?
        if let image, let uploader = imageUploader {
            do {
                let sessionId = try sessionIdProvider()
                let response = try await uploader.uploadImage(image.upload, sessionId: sessionId)
                imageId = response.id
            } catch is CancellationError {
                return
            } catch _ where Task.isCancelled {
                // Stop, New Chat or opening another thread cancelled the
                // upload, and the canceller has already set the state, as in
                // runStream. APIClient reports the cancel as
                // `APIError.cancelled`, which the arm above never sees.
                return
            } catch let error as APIError {
                if let refusal = error.serverRefusal, refusal.isPhotoAllowance,
                   returnPhotoTurnToComposer(assistantId: assistantId, image: image, refusal: refusal) {
                    return
                }
                markCurrentFailed(reason: error.userFacingMessage(clock: clock), isRetryable: error.isRetryable,
                                  assistantId: assistantId, retryWait: error.retryWait)
                return
            } catch {
                markCurrentFailed(reason: "Couldn't attach that photo. Try again.", isRetryable: true, assistantId: assistantId)
                return
            }
        }
        await runStream(assistantId: assistantId, responseMode: responseMode, imageId: imageId, options: options,
                        credit: credit)
    }

    /// Today's photo uploads are used up (the student's, or the school
    /// network's), but typed questions still go through. A failed turn would
    /// leave the student's question in a bubble that looks sent, next to a
    /// photo Merc never saw, with an empty composer. After a relaunch it came
    /// back as "Merc's reply was interrupted.", and Retry sent the question
    /// without its photo.
    ///
    /// So the turn goes back to the composer unsent. It leaves the thread and
    /// the device, its text returns to the field, and the server's copy, with
    /// its reset as a local time, shows over the field. The photo stays
    /// attached only for the network's allowance, where another network
    /// (cellular data) can send it now: Send is its retry, so the phase
    /// offers none. The phase goes back to idle: the thread ends on Merc's
    /// last finished reply again, so Explain more and the other controls
    /// that wait for an idle chat stay. Views read `photoLimitNotice` to
    /// know no reply came, so nothing greets it as one (VoiceOver hears the
    /// copy, not "Merc replied.", and there's no encouraging beat). False
    /// when the turn isn't the thread's latest any more; the caller then
    /// marks it failed as before.
    private func returnPhotoTurnToComposer(assistantId: UUID, image: ChatImage, refusal: ServerRefusal) -> Bool {
        guard let replyIndex = messages.indices.last, messages[replyIndex].id == assistantId,
              replyIndex > 0, messages[replyIndex - 1].role == .user,
              messages[replyIndex - 1].image == image else { return false }
        let turn = messages[replyIndex - 1]
        messages.removeSubrange((replyIndex - 1)...replyIndex)
        if let store, let conversationId {
            store.removeMessage(id: turn.id, from: conversationId)
        }
        let typed = turn.content == Self.photoOnlyContent ? "" : turn.content
        // Anything typed while the photo was uploading stays, after it.
        draft = [typed, draft].filter { !$0.isEmpty }.joined(separator: "\n")
        if refusal.isNetworkScoped, pendingImage == nil { pendingImage = image }
        let notice = refusal.studentMessage(clock: clock)
        photoLimitNotice = notice
        lastRequest = nil
        phase = .idle
        return true
    }

    /// "Explain more" — asks the model to expand on the previous reply
    /// with a `deep` token budget. The instruction is sent on the wire
    /// as an injected user turn but NEVER added to the visible chat
    /// thread or to local persistence. From the user's perspective,
    /// tapping the button just produces a new, deeper assistant reply
    /// in place — no "Explain more" message appears in their history.
    ///
    /// Server-side that injected turn does land in the SQLite memory
    /// table on the chat path, which is fine — that table feeds the
    /// model's memory profile and isn't replayed into the user-visible
    /// conversation.
    ///
    /// No-op if the chat is empty, the last turn isn't from the
    /// assistant, or a request is already in flight.
    public func explainMore() {
        // A switch in flight would swap the thread and cancel this reply.
        guard modeSwitchInFlight == nil, !isClosedForAge else { return }
        guard let last = messages.last, last.role == .assistant else { return }
        guard !last.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if case .sending = phase { return }
        if case .streaming = phase { return }
        // The answer was still behind its line: it shows.
        endCommit(.abandoned)

        // Mirror `send()`'s housekeeping: the guard above means a failed
        // trailing reply has text, so it stays as a cut-off reply on the wire.
        if case .failed = phase { settleTrailingFailedReply() }

        var placeholder = ChatMessage(role: .assistant, content: "", status: .streaming)
        placeholder.helper = nextHelper
        messages.append(placeholder)
        startReplyWait(for: placeholder.id)
        let assistantId = placeholder.id

        phase = .sending
        photoLimitNotice = nil
        lastResponseMode = .deep

        let instruction = "Explain more — go deeper on the same topic. Don't repeat what you already said."
        // Asked-for depth is direct help: on an answer-first thread it goes
        // as `explain_more` (no card on it, and no brevity cap: spec §5.2
        // "expand for explicitly requested depth").
        let options = coachOptions(directive: .explainMore, openCard: openCardPayload)
        latestRequestId = options.requestId
        placeholderRequest(assistantId, options.requestId)
        lastRequest = LastRequest(responseMode: .deep,
                                  injectedUserTurn: instruction,
                                  image: nil,
                                  options: options)
        streamingTask = Self.replyTask { [weak self] in
            await self?.runStream(
                assistantId: assistantId,
                responseMode: .deep,
                injectedUserTurn: instruction,
                options: options
            )
        }
    }

    // MARK: - Spec R2 coaching: configuration and tutoring style

    /// Turn Spec R2 coaching on for this model. `isEnabled` is read at each
    /// send (it follows the server's switch); `tutoringDefault` is the style
    /// a new ordinary chat starts with.
    /// `helper` writes help inside a card; without one a card's help is a
    /// chat turn, as it was before.
    public func configureCoach(isEnabled: @escaping @MainActor () -> Bool,
                               tutoringDefault: @escaping @MainActor () -> TutoringStyle,
                               retrier: CoachRetrying? = nil,
                               helper: CoachHelping? = nil) {
        coachGate = isEnabled
        tutoringDefaultProvider = tutoringDefault
        coachRetrier = retrier
        coachHelper = helper
    }

    /// Connect the local pilot recorder (Spec R2 §10; device only).
    public func configureTelemetry(_ telemetry: CoachTelemetry?) {
        self.telemetry = telemetry
    }

    /// Connect the study bank (Spec R2 Pass 3). Only eligible new questions'
    /// skills reach it, and only while the student has chosen to save them.
    public func configureStudy(_ study: StudyTopicSaving?) {
        studyTopics = study
    }

    /// Coaching applies to this thread: on for this build and server, free
    /// chat (never a lesson), the ordinary (`socratic`) server mode.
    public var coachEnabled: Bool {
        coachGate() && !isLessonConversation && !awaitsLessonStart
    }

    /// How this ordinary thread teaches. A thread with a recorded style uses
    /// it; an empty new thread takes the current default; a thread saved
    /// before Spec R2 (no style, has messages) keeps question-first.
    public var currentTutoring: TutoringStyle {
        if let threadTutoring { return threadTutoring }
        return messages.isEmpty ? tutoringDefaultProvider() : .guideFirst
    }

    /// The style a new ordinary chat starts with (Settings' explicit
    /// preference, else answer first). Chat History names an empty thread
    /// with no recorded style by it.
    public var newChatTutoring: TutoringStyle { tutoringDefaultProvider() }

    /// This thread is an ordinary one that answers first (else it guides
    /// first, or is a Debate or Discussion).
    public var answersFirst: Bool { currentMode == .socratic && currentTutoring == .answerFirst }

    /// "Answer first" or "Guide me first". In an ordinary thread the style
    /// flips in place: no reply is rerun and nothing else changes. From
    /// Debate or Discussion it opens the latest thread of that style, or a
    /// new one: a thread is never given another style just by being opened.
    ///
    /// `isInUse`: see `switchMode`.
    @discardableResult
    public func setTutoring(_ style: TutoringStyle, isInUse: Bool = false) async -> Bool {
        guard coachEnabled, modeSwitchInFlight == nil, !isReplying else { return false }
        guard currentMode == .socratic else { return await switchMode(to: .socratic, style: style, isInUse: isInUse) }
        recordTutoring(style)
        return true
    }

    private func recordTutoring(_ style: TutoringStyle) {
        threadTutoring = style
        if let store, let id = ensureConversationId() {
            store.setTutoring(style.rawValue, for: id)
        }
    }

    private var isReplying: Bool { phase == .sending || phase == .streaming }

    /// What the next ordinary turn declares and sends for coaching.
    private func coachOptions(directive: CoachDirective? = nil,
                              reply: CoachReplyPayload? = nil,
                              openCard: OpenCardPayload? = nil) -> ChatRequestOptions {
        guard coachEnabled, currentMode == .socratic else {
            return ChatRequestOptions(requestId: ChatRequestOptions.newRequestId())
        }
        return ChatRequestOptions(requestId: ChatRequestOptions.newRequestId(), coachCapable: true,
                                  tutoring: currentTutoring, directive: directive, coach: reply, openCard: openCard)
    }

    /// The card a turn is sent past: the active one, else the newest folded
    /// one that still offers "Answer".
    private var openCardPayload: OpenCardPayload? {
        let payload: (ChatMessage) -> OpenCardPayload? = { $0.coach?.openPayload(serverMessageId: $0.serverMessageId) }
        if let id = activeCoachMessageId, let active = messages.first(where: { $0.id == id }) { return payload(active) }
        return messages.lazy.reversed().compactMap(payload).first
    }

    // MARK: - Spec R2 coaching: the card's lifecycle

    /// `answer_done`: the answer text is complete. It is saved now, the
    /// composer is the student's again, and the stream lives on only for the
    /// card (`cardTasks`).
    private func finishAnswer(assistantId: UUID, serverMessageId: String?, options: ChatRequestOptions,
                              credit: TurnCredit?, isSafetyTurn: Bool) {
        flushPendingDelta(to: assistantId)
        markCommit(.answerDone, for: assistantId)
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else { return }
        messages[idx].status = .idle
        // The blank line the model wrote before its card block streamed in
        // too; the answer is over, so it goes now, before the card arrives.
        let trimmed = Self.trailingTrimmed(messages[idx].content)
        if trimmed != messages[idx].content { messages[idx].content = trimmed }
        messages[idx].serverMessageId = serverMessageId
        // Only an ordinary answer-first question expects a card. A card
        // reply, a directive, a guided turn or a safety turn never gets one,
        // whatever arrives (`applyCoachEvent` drops it).
        if !isSafetyTurn, options.coachCapable, options.coach == nil, options.directive == nil,
           options.tutoring == .answerFirst {
            messages[idx].coach = .pending
        }
        persistMessage(messages[idx])
        creditAnswer(at: idx, to: credit)
        if let requestId = options.requestId, let task = streamingTask { cardTasks[requestId] = task }
        streamingTask = nil
        phase = .idle
    }

    /// A `coach` frame for the answer `assistantId`. A card for an answer
    /// that expected none is dropped; a card whose request is no longer the
    /// newest, or that was released meanwhile, lands inactive and never
    /// takes focus; a repeated frame changes nothing.
    private func applyCoachEvent(_ event: CoachEvent, to assistantId: UUID, requestId: String?,
                                 conversationId requestConversationId: UUID? = nil) {
        // Merc had no question here: a safety reply (the wire doesn't say
        // so), or one that asks for a detail. It never waits for a tap.
        if event.status == .none, event.reason != "dropped" { endCommit(.shownAtOnce, for: assistantId) }
        #if DEBUG && os(iOS)
        ChatTurnTiming.received("card", sentAt: messages.last?.createdAt)
        #endif
        // The student moved to another thread (New chat, History) while the
        // card was on its way: it lands in its own thread's store, inactive
        // (final review data-safety F2).
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else {
            applyStoredCoachEvent(event, to: assistantId, in: requestConversationId)
            return
        }
        // The thread was reopened before the card came: its saved answer is
        // still waiting for it (`restored()` hides a pending card on load).
        guard let current = messages[idx].coach
                ?? storedCoach(of: assistantId, in: requestConversationId).flatMap({ $0.status == .pending ? $0 : nil })
        else { return }
        if let id = event.messageId, let known = messages[idx].serverMessageId, id != known { return }
        let isCurrent = requestId == nil || requestId == latestRequestId
        let next = current.receiving(event, isCurrent: isCurrent)
        guard next != current else { return }
        noteCoachFrame(event, landed: next, assistantId: assistantId)
        if next?.status == .open {
            if let other = activeCoachMessageId, other != assistantId { updateCard(other) { $0.release() } }
            activeCoachMessageId = assistantId
        }
        messages[idx].coach = next
        if messages[idx].serverMessageId == nil { messages[idx].serverMessageId = event.messageId }
        persistUpdate(of: messages[idx])
        // The invitation may be about this exchange once it is over. Its
        // topic is not saved for having arrived: only the student's answer to
        // the card (`noteCardAnswered`) or a tap on save does that.
        if let card = next, card.bankEligible, card.skill != nil { liveStudyExchanges.insert(assistantId) }
    }

    /// The server accepted the student's reply to this card: with "Save
    /// topics" on, its skill goes to the study bank (spec §6). The server
    /// decides eligibility (`bankEligible`: never chit-chat, safety, a
    /// lesson or a direct request), and an answer Merc took back has no
    /// skill left; one encounter per answer, however many replies.
    private func noteCardAnswered(_ card: CoachCardState?, messageId: UUID, conversationId: UUID?) {
        guard let card, card.bankEligible, let skill = card.skill, let study = studyTopics, study.savesTopics
        else { return }
        study.recordEncounter(skill: skill, conversationId: conversationId, messageId: messageId)
    }

    /// `card_answered`, once per card. `card`: as it was when the student replied.
    private func noteCardResult(_ event: CoachStateEvent, card: CoachCardState?) {
        guard let result = UsageEvent.CardResult(choiceId: card?.submission?.choiceId, skill: card?.skill,
                                                 state: event) else { return }
        telemetry?.report(.cardAnswered(result), once: event.cardId)
    }

    /// The saved card of a message in `conversationId` (any thread).
    private func storedCoach(of messageId: UUID, in conversationId: UUID?) -> CoachCardState? {
        guard let store, let conversationId else { return nil }
        let record = store.loadMessages(conversationId: conversationId).first { $0.id == messageId }
        return MessageMeta.decode(record?.meta)?.coach
    }

    /// Change the saved card of a message that is not on screen (its thread
    /// was left), in its own thread. Returns the new state.
    @discardableResult
    private func updateStoredCoach(of messageId: UUID, in conversationId: UUID?,
                                   _ change: (inout MessageMeta) -> Void) -> CoachCardState? {
        guard let store, let conversationId, conversationId != self.conversationId,
              let record = store.loadMessages(conversationId: conversationId).first(where: { $0.id == messageId }),
              // Nothing stored yet is an empty record; one this build can't
              // read is left alone.
              var meta = record.meta == nil ? MessageMeta() : MessageMeta.decode(record.meta) else { return nil }
        let before = meta
        change(&meta)
        guard meta != before else { return nil }
        store.update(StoredMessage(id: record.id, role: record.role, content: record.content,
                                   createdAt: record.createdAt, meta: meta.encoded()),
                     in: conversationId)
        return meta.coach
    }

    /// A late `coach` frame for an answer whose thread the student left.
    /// It is no longer the current request, so it lands inactive. Nothing
    /// goes to the study bank: the student hasn't answered it.
    private func applyStoredCoachEvent(_ event: CoachEvent, to assistantId: UUID, in conversationId: UUID?) {
        updateStoredCoach(of: assistantId, in: conversationId) { meta in
            guard let current = meta.coach else { return }
            if let id = event.messageId, let known = meta.serverMessageId, id != known { return }
            meta.coach = current.receiving(event, isCurrent: false)
            if meta.serverMessageId == nil { meta.serverMessageId = event.messageId }
        }
    }

    /// A `coach_state` frame: the reply moved its card (the same card, never
    /// a new one). `reply`: Merc's words for the tap it answers.
    private func applyCoachState(_ event: CoachStateEvent, cardMessageId: UUID?, reply: String? = nil,
                                 conversationId requestConversationId: UUID? = nil) {
        let id = cardMessageId ?? messages.last { $0.coach?.card?.cardId == event.cardId }?.id
        guard let id else { return }
        if !messages.contains(where: { $0.id == id }) {
            // The thread was left after the reply's answer: move the saved card.
            var before: CoachCardState?
            let moved = updateStoredCoach(of: id, in: requestConversationId) { meta in
                before = meta.coach
                meta.coach?.apply(event, reply: reply)
            }
            if before?.submission != nil {
                if event.resolution?.by != .merc { noteCardAnswered(moved, messageId: id, conversationId: requestConversationId) }
                noteCardResult(event, card: before)
            }
            return
        }
        // Only a reply of the student's counts as an answer, not a card the
        // server moved for another reason.
        let before = messages.first { $0.id == id }?.coach
        updateCard(id) { $0.apply(event, reply: reply) }
        let after = messages.first { $0.id == id }?.coach
        offerYourTurn(for: id, before: before, after: after)
        if before?.submission != nil, before != after, event.resolution?.by != .merc {
            noteCardAnswered(after, messageId: id, conversationId: conversationId)
            noteCardResult(event, card: before)
        }
        cardMoved(to: event, cardMessageId: id)
    }

    /// What follows from a card's new state, whoever moved it.
    private func cardMoved(to event: CoachStateEvent, cardMessageId id: UUID) {
        if event.status == .finished || event.status == .explained {
            // `invalidated`: "Merc was wrong" closed it (the server files that
            // close under `coach_reply_total{status="invalidated"}`).
            telemetry?.record(.exchangeFinished, once: event.cardId,
                              ["outcome": event.status.rawValue, "turns": String(min(max(event.turn, 0), 9)),
                               "by": event.resolution?.by == .merc ? "merc" : "student",
                               "invalidated": event.invalidated ? "yes" : "no"])
        }
        // "Merc was wrong": nothing derived from that answer counts any more,
        // practice already answered on it included (spec §11).
        if event.invalidated { studyTopics?.invalidateDerived(messageId: id) }
    }

    /// `complete` after `answer_done`: the server's final text for the
    /// answer (saved over the streamed one if they differ) and the end of a
    /// card that never came. Text that differs only by trailing whitespace
    /// (the blank line streamed before the card block) is left alone: a
    /// content change here would make the list follow the bottom and scroll
    /// the answer up under the card (spec §5.2).
    private func completeAfterAnswer(assistantId: UUID, response: ChatResponse, cardMessageId: UUID?,
                                     submissionId: String?) {
        if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
            var message = messages[idx]
            let final = Self.trailingTrimmed(response.reply)
            if !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               final != Self.trailingTrimmed(message.content) {
                message.content = response.reply
                if CommitPrompt.mustShow(response.reply) { endCommit(.shownAtOnce, for: assistantId) }
            }
            message.coach = message.coach?.completing()
            if message != messages[idx] {
                messages[idx] = message
                persistUpdate(of: message)
            }
        }
        if let cardMessageId, !hasNewerReply(cardMessageId, than: submissionId) {
            updateCard(cardMessageId) { $0.replyEnded() }
        }
    }

    /// The student has already answered the card's next question, while the
    /// stream of the answer before (`submissionId`) was still closing: its end
    /// says nothing about the new one.
    private func hasNewerReply(_ cardMessageId: UUID, than submissionId: String?) -> Bool {
        guard let current = messages.first(where: { $0.id == cardMessageId })?.coach?.submission else { return false }
        return current.id != submissionId
    }

    static func trailingTrimmed(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let before = text.index(before: end)
            guard text[before].isWhitespace else { break }
            end = before
        }
        return String(text[..<end])
    }

    /// The card's stream ended (or failed) after the answer: the answer
    /// stays exactly as it is; only the card is affected. A card reply whose
    /// turn never got its `coach_state` leaves the card open with the same
    /// submission, never shown "Done" (final review composer F4): a tapped
    /// choice is held, to go out again. A refusal of the reply closes it.
    private func endCardStream(assistantId: UUID, cardMessageId: UUID?, submissionId: String?, reason: String,
                               rejection code: String? = nil) {
        if let idx = messages.firstIndex(where: { $0.id == assistantId }), let current = messages[idx].coach {
            let next = current.endingWithoutCard(reason: reason)
            if next != current {
                messages[idx].coach = next
                persistUpdate(of: messages[idx])
                // A card was due and never came: still an eligible answer.
                if current.status == .pending {
                    telemetry?.record(.eligibleAnswer, once: assistantId.uuidString, ["card": "missing"])
                }
            }
        }
        guard let cardMessageId, !hasNewerReply(cardMessageId, than: submissionId) else { return }
        if let code { rejectCardReply(cardMessageId, code: code) } else { updateCard(cardMessageId) { $0.replyCutOff() } }
    }

    /// The server refused a card reply. "Merc already has that answer" can
    /// come while the first try is still being finished there, so a tapped
    /// choice stays on the card; anything else closes it.
    private func rejectCardReply(_ messageId: UUID, code: String) {
        updateCard(messageId) { card in
            if code == CoachRejectionCode.duplicateSubmission.rawValue, card.pendingChoiceId != nil {
                card.replyCutOff()
            } else {
                card.replyRejected()
            }
        }
    }

    /// Whether the server can have taken a card reply that ended in `error`:
    /// not when nothing went out, nor when it said no.
    private static func mayHaveArrived(_ error: Error) -> Bool {
        switch error {
        case APIError.offline, APIError.unreachableOnThisNetwork, APIError.rateLimited, APIError.quotaExceeded,
             APIError.serviceUnavailable, APIError.server, APIError.unauthorized, APIError.invalidRequest,
             APIError.messageTooLong:
            return false
        default:
            return true
        }
    }

    /// Change one message's card and save it. The active sequence follows:
    /// a card that is no longer open stops being the active one.
    private func updateCard(_ messageId: UUID, _ change: (inout CoachCardState) -> Void) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId }),
              var card = messages[idx].coach else { return }
        change(&card)
        if card.status != .open, card.status != .awaitingReply, activeCoachMessageId == messageId {
            activeCoachMessageId = nil
        }
        guard card != messages[idx].coach else { return }
        messages[idx].coach = card
        persistUpdate(of: messages[idx])
    }

    /// A new question: every live card is set aside (still readable). A
    /// card still on its way will land inactive.
    private func releaseActiveCoach() {
        for idx in messages.indices {
            guard let status = messages[idx].coach?.status,
                  status == .open || status == .pending || status == .awaitingReply else { continue }
            messages[idx].coach?.release()
            persistUpdate(of: messages[idx])
            if case .failed? = cardHelp[messages[idx].id] { cardHelp[messages[idx].id] = nil }
        }
        activeCoachMessageId = nil
    }

    private func placeholderRequest(_ messageId: UUID, _ requestId: String?) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId }) else { return }
        messages[idx].requestId = requestId
    }

    /// A card reply cut off by a relaunch goes again as that reply (same
    /// submission id, so the server can dedupe it), never as a new question.
    private func interruptedCardReply(_ turn: ChatMessage) -> CoachReplyPayload? {
        guard let ref = turn.coachReply,
              let message = messages.last(where: { $0.coach?.card?.cardId == ref.cardId }),
              let serverId = message.serverMessageId,
              let card = message.coach, let payload = card.card, let token = card.token,
              let submission = card.submission, submission.turn == ref.turn, payload.turn == ref.turn
        else { return nil }
        return CoachReplyPayload(messageId: serverId, cardId: payload.cardId, turn: payload.turn,
                                 submissionId: submission.id, token: token,
                                 choiceId: submission.choiceId, text: submission.text)
    }

    /// Retry re-sends a card reply: its card is waiting for it again.
    private func rearmCardReply(_ reply: CoachReplyPayload) {
        guard let id = messages.last(where: { $0.coach?.card?.cardId == reply.cardId })?.id else { return }
        updateCard(id) { $0.replyResent() }
        // A card a crisis closed stays closed; only the reply comes again.
        guard messages.first(where: { $0.id == id })?.coach?.status == .awaitingReply else { return }
        activeCoachMessageId = id
    }

    /// The server writes its own student copy for a refused reply (as for
    /// any refusal); this stands in when it sent none.
    static func coachRejectionCopy(_ serverMessage: String) -> String {
        let trimmed = serverMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Merc has moved on from that question. Ask your next one any time." : trimmed
    }

    // MARK: - Spec R2 §10: local pilot events

    /// The mode a question was asked in, as the pilot worksheet names it.
    private var telemetryMode: String {
        switch currentMode {
        case .socratic:
            guard coachEnabled else { return "socratic" }
            return currentTutoring == .answerFirst ? "ask" : "guide"
        case .debate: return "debate"
        case .discussion: return "discussion"
        }
    }

    /// `answer_rendered`, once per answer: a non-empty reply to a counted
    /// free-chat question (the turns that record `new_question`), never to a
    /// card reply, a directive ("Show steps", "Explain simply", "Just the
    /// answer", "Explain more") or a [Q] pick, outside lessons.
    private func creditAnswer(at idx: Int, to credit: TurnCredit?) {
        guard let telemetry, let credit, !isLessonConversation, messages.indices.contains(idx) else { return }
        let message = messages[idx]
        guard questionAnswerIds.contains(message.id), message.role == .assistant,
              !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        questionAnswerIds.remove(message.id)
        let card = message.coach == nil ? "none" : "expected"
        credit.firstWords()   // a reply that came in one piece
        credit.add { [weak credit] in
            telemetry.record(.answerRendered, once: message.id.uuidString, ["card": card])
            if let latency = credit?.latency { telemetry.report(.answerShown(latency: latency), once: message.id.uuidString) }
        }
    }

    /// A `coach` frame that changed an expected card: `eligible_answer`
    /// (the server routed it to coaching) and, for a valid card,
    /// `card_displayed` (arrival only; participation is the first reply).
    private func noteCoachFrame(_ event: CoachEvent, landed next: CoachCardState?, assistantId: UUID) {
        guard let telemetry else { return }
        switch event.status {
        case .open(let payload):
            telemetry.record(.eligibleAnswer, once: assistantId.uuidString, ["card": "shown"])
            telemetry.record(.cardDisplayed, once: payload.cardId,
                             ["active": next?.status == .open ? "yes" : "no", "retried": "no"])
        case .unavailable:
            telemetry.record(.eligibleAnswer, once: assistantId.uuidString, ["card": "unavailable"])
        case .none:
            break
        }
    }

    // MARK: - Safety turns (`safety_v1`)

    /// The student said they are under 13: this chat takes nothing more. The
    /// app's stop screen (`AgeLock`) covers it at the same moment.
    public private(set) var isClosedForAge = false

    /// The turn is a safety turn: the help card for a crisis, and no question
    /// from Merc for any kind.
    private func applySafety(_ notice: SafetyNotice, to assistantId: UUID, conversationId requestConversationId: UUID?) {
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else {
            // The student is in another thread by now.
            updateStoredCoach(of: assistantId, in: requestConversationId) { meta in
                meta.coach = nil
                if notice.needsSupport { meta.support = true }
            }
            return
        }
        // Help is never behind a tap.
        endCommit(.shownAtOnce, for: assistantId)
        // Nor is there a next problem after it.
        yourTurnMessageId = nil
        messages[idx].coach = nil
        if notice.needsSupport {
            messages[idx].needsSupport = true
            keepSupportReply(at: idx)
        } else {
            persistUpdate(of: messages[idx])
        }
    }

    /// A crisis typed as a card reply: the question is over, however the turn
    /// ends (Stop, a drop, an error), and the card doesn't keep the words.
    private func closeCardForCrisis(_ cardMessageId: UUID?, conversationId requestConversationId: UUID?) {
        guard let cardMessageId else { return }
        updateCard(cardMessageId) { $0.forgetReply() }
        // The student is in another thread by now.
        updateStoredCoach(of: cardMessageId, in: requestConversationId) { $0.coach?.forgetReply() }
    }

    /// A crisis reply is saved as soon as it is known to be one, and again if
    /// it is cut off: its help card is there when the chat is opened again,
    /// however the reply ended. With no word of it yet, it keeps the words it
    /// was saved with (a Retry that failed), else the help line. Returns the
    /// words saved.
    @discardableResult
    private func keepSupportReply(at idx: Int) -> String {
        var kept = messages[idx]
        kept.content = isLessonConversation
            ? LessonMarker.cleaned(kept.content)
            : kept.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if kept.content.isEmpty {
            kept.content = storedMessage(kept.id, in: conversationId)?.content ?? CrisisCardCopy.line
        }
        persistMessage(kept)
        return kept.content
    }

    private func storedMessage(_ id: UUID, in conversationId: UUID?) -> StoredMessage? {
        guard let store, let conversationId else { return nil }
        return store.loadMessages(conversationId: conversationId).first { $0.id == id }
    }

    /// "I'm 11": the chat ends. This turn (`askedId`, and what a card kept of
    /// it) leaves the thread and the device (the server doesn't keep it
    /// either), and whatever was on its way or in the composer goes with it.
    private func closeForAge(assistantId: UUID, askedId: UUID?, cardMessageId: UUID?,
                             conversationId requestConversationId: UUID?) {
        isClosedForAge = true
        endCommit(.shownAtOnce)
        yourTurnMessageId = nil
        if let cardMessageId {
            updateCard(cardMessageId) { $0.forgetReply() }
            // The student is in another thread by now.
            updateStoredCoach(of: cardMessageId, in: requestConversationId) { $0.coach?.forgetReply() }
        }
        let ids = [assistantId, askedId].compactMap { $0 }
        messages.removeAll { ids.contains($0.id) || $0.status == .streaming }
        if let store, let requestConversationId {
            for id in ids { store.removeMessage(id: id, from: requestConversationId) }
        }
        discardPendingDelta()
        streamingTask?.cancel()
        streamingTask = nil
        cancelCardStreams()
        activeCoachMessageId = nil
        lastRequest = nil
        draft = ""
        clearAttachment()
        phase = .idle
    }

    // MARK: - Spec R2 coaching: the student's moves

    /// The open card a send from the composer would answer: a short reply
    /// with no photo while the card is live, unless the student flipped the
    /// label to "Send as new question". Nil: the draft is a new question.
    public var composerReplyTarget: UUID? {
        sendDraftAsNewQuestion ? nil : composerReplyCandidate
    }

    /// The open card the draft looks like an answer to, whichever way the
    /// student set the label. Drives whether the label shows at all.
    public var composerReplyCandidate: UUID? {
        // A card behind the commit line is one the student hasn't seen.
        guard coachEnabled, let id = activeCoachMessageId, id != commitPrompt?.messageId,
              pendingImage == nil, !isPreparingAttachment,
              let card = messages.first(where: { $0.id == id })?.coach, card.status == .open, card.heldChoiceId == nil,
              CoachReplyClassifier.looksLikeReply(draft) else { return nil }
        return id
    }

    /// The active card, open, with nothing in flight.
    private func freeCard(_ messageId: UUID) -> CoachCardState? {
        guard coachEnabled, !isReplying, modeSwitchInFlight == nil, messageId == activeCoachMessageId,
              let card = messages.first(where: { $0.id == messageId })?.coach, card.status == .open else { return nil }
        return card
    }

    /// Whether the active card can take a reply right now.
    public func canAnswerCard(_ messageId: UUID) -> Bool {
        freeCard(messageId).map { $0.heldChoiceId == nil } ?? false
    }

    /// Whether the card offers "Try again" for a choice Merc didn't finish
    /// answering. Not while Retry under the thread does the same.
    public func canResendCardReply(_ messageId: UUID) -> Bool {
        guard let card = freeCard(messageId), card.heldChoiceId != nil else { return false }
        if case .failed(_, isRetryable: true) = phase,
           messages.last(where: { $0.role == .user })?.coachReply?.cardId == card.card?.cardId { return false }
        return true
    }

    /// "Try again" on the card: the same choice, the same submission. When
    /// it is still the thread's last turn, Merc's line for it is replaced;
    /// after a later turn it goes at the end.
    @discardableResult
    public func resendCardReply(messageId: UUID) -> Bool {
        guard canResendCardReply(messageId), let card = freeCard(messageId), let choiceId = card.heldChoiceId
        else { return false }
        guard let turn = messages.lastIndex(where: { $0.role == .user }), messages.count - turn <= 2,
              messages[turn].coachReply?.cardId == card.card?.cardId,
              let reply = interruptedCardReply(messages[turn]) else {
            return sendCardReply(messageId: messageId, choiceId: choiceId, text: nil)
        }
        for said in messages[(turn + 1)...] {
            if let store, let conversationId { store.removeMessage(id: said.id, from: conversationId) }
        }
        messages.removeSubrange((turn + 1)...)
        let request = LastRequest(responseMode: .balanced, injectedUserTurn: nil, image: nil,
                                  options: coachOptions(reply: reply))
        lastRequest = request
        replay(request)
        return true
    }

    /// A tapped choice (or the client's own "I'm not sure",
    /// `CoachChoice.unsureId`). It goes as a visible student turn bound to
    /// the card. A second tap while it is on its way does nothing.
    @discardableResult
    public func answerCard(messageId: UUID, choiceId: String) -> Bool {
        sendCardReply(messageId: messageId, choiceId: choiceId, text: nil)
    }

    /// A typed reply to the card (its inline field, or a short composer
    /// message under the reply label).
    @discardableResult
    public func answerCard(messageId: UUID, text: String) -> Bool {
        sendCardReply(messageId: messageId, choiceId: nil, text: text)
    }

    /// What the student's turn says on screen for a tapped choice.
    static let unsureReply = "I'm not sure."

    private func sendCardReply(messageId: UUID, choiceId: String?, text: String?) -> Bool {
        guard var card = freeCard(messageId),
              let idx = messages.firstIndex(where: { $0.id == messageId }),
              // A saved submission (persisted with the card) means this card's
              // reply was already sent once, possibly in an earlier run: it
              // is not a first reply again (dedupe keys are run memory only).
              case let alreadyReplied = card.submission != nil,
              let serverId = messages[idx].serverMessageId,
              let payload = card.beginReply(serverMessageId: serverId, choiceId: choiceId, text: text,
                                            submissionId: UUID().uuidString) else { return false }
        let visible: String
        if let choiceId {
            visible = choiceId == CoachChoice.unsureId
                ? Self.unsureReply
                : card.card?.choices.first { $0.id == choiceId }?.label ?? ""
        } else {
            visible = payload.text ?? ""
        }
        messages[idx].coach = card
        persistUpdate(of: messages[idx])
        guard submitTurn(text: visible, image: nil, responseMode: .balanced,
                         kind: .coachReply(payload, cardMessageId: messageId)) else {
            updateCard(messageId) { $0.replyFailed() }
            return false
        }
        cancelCardHelp(messageId)
        // "I'm not sure" is counted as itself, on either question.
        let how = choiceId == nil ? "typed" : (choiceId == CoachChoice.unsureId ? "unsure" : "choice")
        telemetry?.record(.cardReply, once: "\(payload.cardId)|\(payload.turn)",
                          ["reply": how, "step": payload.turn == 0 ? "1" : "2"])
        if payload.turn == 0, !alreadyReplied {
            lastRequest?.credit?.add { [telemetry] in
                telemetry?.record(.firstCoachReply, once: payload.cardId, ["reply": how])
            }
        }
        return true
    }

    // MARK: - Help inside a card (R2 fixes section 4 item 4)

    /// "Show steps" / "Explain simply" on the open card: Merc's help comes
    /// into the card, with no student turn and no bubble. A server from
    /// before `/api/coach/help` answers it as a chat turn, as it did.
    @discardableResult
    public func requestCardHelp(messageId: UUID, kind: CoachHelpKind) -> Bool {
        guard canAnswerCard(messageId), cardHelpTasks[messageId] == nil,
              let message = messages.first(where: { $0.id == messageId }), let card = message.coach else { return false }
        guard let coachHelper, let open = card.openPayload(serverMessageId: message.serverMessageId) else {
            return sendHelpAsTurn(kind)
        }
        // The same help asked again keeps its id, so the server can answer
        // from what it already wrote.
        let asked = CardHelpRequest(kind: kind, turn: open.turn,
                                    id: cardHelpRequests[messageId].flatMap {
                                        $0.kind == kind && $0.turn == open.turn ? $0.id : nil
                                    } ?? ChatRequestOptions.newRequestId())
        cardHelpRequests[messageId] = asked
        cardHelp[messageId] = .loading(kind)
        let threadId = conversationId
        cardHelpTasks[messageId] = Task { [weak self, sessionIdProvider] in
            let result: Result<CoachHelpReply, Error>
            do {
                result = .success(try await coachHelper.coachHelp(sessionId: try sessionIdProvider(), requestId: asked.id,
                                                                  card: open, kind: kind))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, let self else { return }
            self.cardHelpTasks[messageId] = nil
            self.finishCardHelp(result, asked: asked, messageId: messageId, threadId: threadId)
        }
        return true
    }

    private func finishCardHelp(_ result: Result<CoachHelpReply, Error>, asked: CardHelpRequest, messageId: UUID,
                                threadId: UUID?) {
        cardHelp[messageId] = nil
        let isHere = messages.contains { $0.id == messageId }
        switch result {
        case .success(let reply):
            cardHelpRequests[messageId] = nil
            let change: (inout CoachCardState) -> Void = { $0.applyHelp(reply, kind: asked.kind, turn: asked.turn) }
            guard isHere else {
                updateStoredCoach(of: messageId, in: threadId) { meta in
                    if var card = meta.coach { change(&card); meta.coach = card }
                }
                return
            }
            let before = messages.first { $0.id == messageId }?.coach
            updateCard(messageId, change)
            let after = messages.first { $0.id == messageId }?.coach
            offerYourTurn(for: messageId, before: before, after: after)
            if before != after {
                cardMoved(to: reply.state, cardMessageId: messageId)
            }
        case .failure(let error):
            guard isHere, messages.first(where: { $0.id == messageId })?.coach?.card?.turn == asked.turn else { return }
            switch error {
            case APIError.crisisSupport:
                yourTurnMessageId = nil
                cardHelp[messageId] = .support
            case CoachHelpError.unsupported:
                coachHelper = nil
                requestCardHelp(messageId: messageId, kind: asked.kind)
            case CoachHelpError.cardOver(let code, let message):
                // The card's token is too old, or from a session the server
                // doesn't have: the help can still come as a chat turn.
                let asTurn = (code == .staleToken || code == .invalid) && isLatestQuestion(messageId)
                    && !isReplying && modeSwitchInFlight == nil
                updateCard(messageId) { $0.replyRejected(notice: asTurn ? nil : Self.coachRejectionCopy(message ?? "")) }
                if asTurn { sendHelpAsTurn(asked.kind) }
            case CoachHelpError.notForThisCard:
                cardHelp[messageId] = .failed(asked.kind, message: Self.noStepsCopy)
            case CoachHelpError.failed(let message):
                cardHelp[messageId] = .failed(asked.kind, message: message ?? Self.helpFailedCopy)
            case let error as APIError:
                cardHelp[messageId] = .failed(asked.kind, message: error.userFacingMessage)
            default:
                cardHelp[messageId] = .failed(asked.kind, message: Self.helpFailedCopy)
            }
        }
    }

    /// The student has asked nothing new since the answer `messageId`.
    private func isLatestQuestion(_ messageId: UUID) -> Bool {
        guard let idx = messages.firstIndex(where: { $0.id == messageId }) else { return false }
        return !messages[idx...].contains { $0.role == .user && !$0.isCoachReply }
    }

    static let helpFailedCopy = "Merc couldn't explain that just now. Try again."
    static let noStepsCopy = "There are no steps to show for this question."

    /// The student answered, moved on or left: help still on its way is
    /// stopped, and what it said about failing goes with it. Support stays.
    private func cancelCardHelp(_ messageId: UUID) {
        cardHelpTasks.removeValue(forKey: messageId)?.cancel()
        if cardHelp[messageId] != .support { cardHelp[messageId] = nil }
    }

    @discardableResult
    private func sendHelpAsTurn(_ kind: CoachHelpKind) -> Bool {
        switch kind {
        case .showSteps: return requestDirectHelp(.showSteps)
        case .explainSimply: return requestDirectHelp(.explainSimply)
        case .explainMore: return requestDirectHelp(.explainMore)
        }
    }

    /// "Show steps" / "Explain simply" as a chat turn (a server without
    /// `/api/coach/help`, or a card it no longer takes): direct help for this turn, as a visible student
    /// turn. No card comes with it and the card above stays as it is.
    @discardableResult
    public func requestDirectHelp(_ directive: CoachDirective) -> Bool {
        guard coachEnabled else { return false }
        let text: String
        switch directive {
        case .showSteps: text = "Show me the steps."
        case .explainSimply: text = "Explain it more simply."
        case .justAnswer: text = "Just the answer, please."
        case .explainMore: text = "Explain more."
        }
        return submitTurn(text: text, image: nil, responseMode: .balanced, kind: .directive(directive))
    }

    /// "Practice this" (a live card) or "Try one on your own" (a closed one
    /// the server offered practice on): what the practice screen needs to
    /// start one fresh, independent item at once (spec §5.3, §7). Nil when
    /// the card offers nothing. It sends nothing and changes no card: the
    /// card stays as it is for when the student comes back.
    public func practiceLaunch(for messageId: UUID) -> PracticeLaunch? {
        guard coachEnabled, let message = messages.first(where: { $0.id == messageId }),
              message.role == .assistant, let card = message.coach,
              let skill = card.practiceSkill else { return nil }
        let source: PracticeLaunch.Source = card.isClosed ? .tryOnYourOwn : .practiceThis
        return PracticeLaunch(skill: skill, sourceQuestion: practiceSourceQuestion(for: message), source: source,
                              sourceMessageId: message.id, sourceConversationId: conversationId)
    }

    /// The problem a fresh item must not reuse. A photographed question has
    /// no text of its own ("[Shared an image]", or just a caption), so the
    /// server's "not the student's own problem" check would have nothing to
    /// compare: Merc's answer, which restates and solves it, goes with it
    /// (final review spec-conformance F2).
    func practiceSourceQuestion(for answer: ChatMessage) -> String? {
        let asked = precedingUserTurn(before: answer)
        guard let idx = messages.firstIndex(where: { $0.id == answer.id }),
              let user = messages[..<idx].last(where: { $0.role == .user }) else { return asked }
        let photoTurn = user.image != nil || asked == Self.photoOnlyContent
        guard photoTurn else { return asked }
        let caption = asked == Self.photoOnlyContent ? nil : asked
        let solved = BlockParser.plainText(answer.content).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [caption, solved.isEmpty ? nil : solved].compactMap { $0 }
        return parts.isEmpty ? asked : parts.joined(separator: "\n")
    }

    // MARK: - Spec R2 Pass 3: the study bank from the chat

    /// The skill an answer's card could save: an eligible new question's
    /// skill (never one Merc took back).
    public func savableSkill(for messageId: UUID) -> CoachSkill? {
        guard let card = messages.first(where: { $0.id == messageId })?.coach, card.bankEligible,
              !card.isInvalidated else { return nil }
        return card.skill
    }

    /// The card's skill is already in the saved bank.
    public func isSavedForReview(_ messageId: UUID) -> Bool {
        guard let skill = savableSkill(for: messageId), let study = studyTopics else { return false }
        return study.isSaved(skill: skill, messageId: messageId)
    }

    /// The individual Save action (spec §6): this one skill, whatever the
    /// automatic choice; first in review; its score untouched. No request.
    public func saveForReview(messageId: UUID) {
        guard let skill = savableSkill(for: messageId), let study = studyTopics else { return }
        if study.saveForReview(skill: skill, conversationId: conversationId, messageId: messageId) {
            reviewSaveFailed.remove(messageId)
        } else {
            reviewSaveFailed.insert(messageId)
        }
    }

    /// "Save topics for practice?" may show at the end of the thread: never
    /// answered before, nothing streaming, and an exchange with a savable
    /// skill that the student had in THIS app run is over (answered, set
    /// aside or dismissed). It never covers an answer or a live card, and an
    /// old thread reopened from History never brings it back (spec §6).
    public var showsStudyInvitation: Bool {
        guard let study = studyTopics, study.offersInvitation, coachEnabled, !isReplying, commitPrompt == nil,
              messages.last?.needsSupport != true else { return false }
        return messages.contains { message in
            guard liveStudyExchanges.contains(message.id), let card = message.coach, card.bankEligible,
                  card.skill != nil, !card.isInvalidated,
                  // Help just closed it: it must not scroll away under this.
                  card.resolution?.by != .merc else { return false }
            switch card.status {
            case .finished, .explained, .released, .dismissed, .inactive: return true
            case .pending, .open, .awaitingReply, .unavailable: return false
            }
        }
    }

    /// "Save topics": saving starts now, with the cards the student answered
    /// in this thread during this app run. One they left or dismissed isn't
    /// saved for them (its own "Save for review" is still there). Older
    /// chats, and older exchanges of a thread reopened from History, are
    /// never imported (spec §6).
    public func acceptStudyInvitation() {
        guard let study = studyTopics else { return }
        study.acceptSaving()
        for message in messages where liveStudyExchanges.contains(message.id) {
            guard message.coach.map({ $0.replies > 0 }) == true, let skill = savableSkill(for: message.id)
            else { continue }
            study.recordEncounter(skill: skill, conversationId: conversationId, messageId: message.id)
        }
    }

    /// "Not now": nothing is saved, and the question never comes back.
    public func declineStudyInvitation() {
        studyTopics?.declineSaving()
    }

    /// "Move on": the card folds away. No request, no score, no reminder.
    public func dismissCard(messageId: UUID) {
        cancelCardHelp(messageId)
        cardHelp[messageId] = nil
        let before = messages.first(where: { $0.id == messageId })?.coach
        updateCard(messageId) { $0.dismiss() }
        let after = messages.first(where: { $0.id == messageId })?.coach
        if before != after, after?.status == .dismissed {
            telemetry?.record(.dismissed, once: messageId.uuidString)
        }
    }

    /// An explicit tap on a folded card makes it the active one again.
    public func reactivateCard(messageId: UUID) {
        guard coachEnabled, !isReplying,
              messages.first(where: { $0.id == messageId })?.coach?.isSetAside == true else { return }
        if let other = activeCoachMessageId, other != messageId { updateCard(other) { $0.release() } }
        updateCard(messageId) { $0.reactivate() }
        activeCoachMessageId = messageId
        // The student chose this card: a card still on its way for an
        // earlier question lands inactive instead of taking focus back
        // (final review composer F7).
        latestRequestId = nil
    }

    /// "Retry question" is offered for a missing card while its answer is
    /// still the newest and nothing is in flight.
    public func canRetryCardQuestion(_ messageId: UUID) -> Bool {
        guard coachEnabled, coachRetrier != nil, !isReplying, !cardRetryInFlight.contains(messageId),
              cardRetryAttempts[messageId, default: 0] < Self.cardRetryLimit,
              let message = messages.last(where: { $0.role == .assistant }), message.id == messageId,
              message.coach?.status == .unavailable, message.coach?.retryToken != nil,
              message.serverMessageId != nil else { return false }
        return true
    }

    /// One more try at the card (`POST /api/coach/retry`, no chat turn).
    /// A failure leaves the answer and the "card unavailable" state as they
    /// were; a newer question meanwhile wins.
    public func retryCardQuestion(messageId: UUID) async {
        guard canRetryCardQuestion(messageId), let coachRetrier,
              let idx = messages.firstIndex(where: { $0.id == messageId }),
              let serverId = messages[idx].serverMessageId,
              let sessionId = try? sessionIdProvider() else { return }
        let question = precedingUserTurn(before: messages[idx]) ?? ""
        let answer = BlockParser.plainText(messages[idx].content)
        let requestAtStart = latestRequestId
        cardRetryInFlight.insert(messageId)
        defer { cardRetryInFlight.remove(messageId) }
        let retryToken = messages[idx].coach?.retryToken
        let result: CoachEvent?
        do {
            result = try await coachRetrier.retryCoachQuestion(
                sessionId: sessionId, messageId: serverId, retryToken: retryToken,
                question: question, answer: answer)
            cardRetryAttempts[messageId, default: 0] += 1
        } catch {
            // The request never reached the server: it doesn't count.
            if !Self.neverReachedServer(error) { cardRetryAttempts[messageId, default: 0] += 1 }
            return
        }
        guard let event = result else { return }
        guard latestRequestId == requestAtStart, !isReplying,
              let now = messages.firstIndex(where: { $0.id == messageId }),
              messages[now].coach?.status == .unavailable,
              let next = CoachCardState.pending.receiving(event, isCurrent: true),
              next.status == .open else { return }
        if let other = activeCoachMessageId, other != messageId { updateCard(other) { $0.release() } }
        messages[now].coach = next
        activeCoachMessageId = messageId
        persistUpdate(of: messages[now])
        if let cardId = next.card?.cardId {
            telemetry?.record(.cardDisplayed, once: cardId, ["active": "yes", "retried": "yes"])
        }
        // The retried card is this answer's card, as if its frame had come.
        if next.bankEligible, next.skill != nil { liveStudyExchanges.insert(messageId) }
    }

    /// A failure before the server could count the request (offline, the
    /// connection dropped, a school network in the way, cancelled).
    private static func neverReachedServer(_ error: Error) -> Bool {
        switch error {
        case APIError.offline, APIError.connectionLost, APIError.unreachableOnThisNetwork, APIError.cancelled,
             is CancellationError:
            return true
        default:
            return false
        }
    }

    // MARK: - Curriculum lessons (persisted + resumable)

    /// A lesson view model: persists to `store` (for resume) but does NOT
    /// hydrate the latest main conversation. Pair with `beginLessonConversation`
    /// (new lesson) or `resumeLesson` (continue a saved one).
    public static func makeLesson(
        apiClient: APIClient,
        sessionIdentity: SessionIdentity,
        store: ChatStore?,
        streakStore: StreakStore? = nil,
        achievementStore: AchievementStore? = nil
    ) -> ChatViewModel {
        let model = ChatViewModel(
            chatClient: apiClient,
            modeClient: apiClient,
            sessionIdProvider: { try sessionIdentity.current() },
            store: store,
            imageUploader: apiClient,
            reporting: apiClient,
            streakStore: streakStore,
            achievementStore: achievementStore,
            serverModes: .shared,
            hydrateOnInit: false
        )
        model.awaitsLessonStart = true
        return model
    }

    /// Start a NEW lesson: create a curriculum-tagged conversation, anchor the
    /// `[CURRICULUM: …]` opener as a hidden wire prefix (so every turn — opener
    /// and graded follow-ups — stays in curriculum mode), and stream the first
    /// reply. The raw opener is never shown. Returns the conversation id for the
    /// resume mapping. Only valid on an empty thread.
    @discardableResult
    public func beginLessonConversation(starter: String, lessonId: String? = nil) -> UUID? {
        guard messages.isEmpty else { return conversationId }
        awaitsLessonStart = false
        currentLessonId = lessonId
        lessonWirePrefix = ChatMessageDTO(role: "user", content: Self.withCompletionContract(starter))
        let convoId = store?.createCurriculumConversation()
        if let convoId { conversationId = convoId }

        var placeholder = ChatMessage(role: .assistant, content: "", status: .streaming)
        placeholder.helper = nextHelper
        messages.append(placeholder)
        startReplyWait(for: placeholder.id)
        phase = .sending
        photoLimitNotice = nil
        lastResponseMode = .balanced
        lastRequest = LastRequest(responseMode: .balanced,
                                  injectedUserTurn: nil,
                                  image: nil)
        streamingTask = Self.replyTask { [weak self] in
            await self?.runStream(assistantId: placeholder.id, responseMode: .balanced)
        }
        return convoId
    }

    /// Resume a saved lesson: load its persisted transcript and re-anchor the
    /// curriculum wire prefix so follow-ups stay in curriculum mode. Does NOT
    /// re-send the opener. Returns false if the saved conversation is gone —
    /// or empty: nothing persists until the first reply finalizes, so a
    /// zero-message record means the opener stream never finished (Stop /
    /// app-kill / network error mid-first-reply). Reporting false lets the
    /// host start fresh and re-send the opener instead of presenting a blank
    /// lesson that never teaches.
    @discardableResult
    public func resumeLesson(conversationId: UUID, starter: String, lessonId: String? = nil) async -> Bool {
        awaitsLessonStart = false
        currentLessonId = lessonId
        lessonWirePrefix = ChatMessageDTO(role: "user", content: Self.withCompletionContract(starter))
        let opened = await openConversation(id: conversationId)
        return opened && !messages.isEmpty
    }

    /// The lesson opener plus the completion contract. The current backend's
    /// curriculum prompt already instructs the `[LESSON_COMPLETE]` marker, but
    /// the deployed legacy generation's prompt does not — embedding the
    /// contract in the opener makes completion detectable against BOTH server
    /// generations (the client's `LessonMarker` fallback recognizes and strips
    /// the marker either way).
    private static func withCompletionContract(_ starter: String) -> String {
        starter + " When I have clearly demonstrated proficiency at this lesson's objective, end your reply with [LESSON_COMPLETE] on its own final line."
    }

    /// The request that was actually sent on the wire, captured at every
    /// send site so `retry()` can replay it verbatim. Inferring the request
    /// from the visible thread breaks for wire-only turns: the explain-more
    /// instruction and the lesson opener never appear in `messages`, so a
    /// rebuilt history would end on an assistant turn (a deterministic 400)
    /// or — for a failed lesson opener — contain nothing to re-send at all.
    /// Cleared whenever the active thread changes.
    private struct LastRequest {
        var responseMode: ResponseMode
        var injectedUserTurn: String?
        var image: ChatImage?
        /// Spec R2 fields. A retry goes out under a new request id; a card
        /// reply keeps its submission id so the server can dedupe it.
        var options: ChatRequestOptions = .none
        /// Still unsettled: a retry's reply settles it.
        var credit: TurnCredit?
    }
    private var lastRequest: LastRequest?

    /// Retry the last send after a failure. The last user message stays
    /// in the history; a new assistant placeholder is created and the
    /// failed request is replayed exactly as it originally went out.
    public func retry() {
        guard case .failed = phase, !isClosedForAge else { return }
        // The server said when Retry can work; sooner, it says no again.
        if let until = retryAvailableAt, until > clock.now() { return }
        // A switch in flight would swap the thread and cancel this reply.
        guard modeSwitchInFlight == nil else { return }
        // Remove the failed assistant bubble if present.
        // A crisis reply stays: the new one takes its place and its help card.
        var support: ChatMessage?
        if let last = messages.last, last.role == .assistant, case .failed = last.status {
            if last.needsSupport { support = last } else { messages.removeLast() }
        }
        guard let request = lastRequest ?? fallbackRequestFromVisibleThread() else {
            phase = .idle
            return
        }
        if support != nil { messages.removeLast() }
        replay(request, support: support)
    }

    /// Send `request` again as it went out, under a new request id. `support`:
    /// the failed reply with a help card, whose place the new one takes.
    private func replay(_ request: LastRequest, support: ChatMessage? = nil) {
        var options = request.options
        if options.requestId != nil { options.requestId = ChatRequestOptions.newRequestId() }
        if let reply = options.coach { rearmCardReply(reply) }
        var placeholder = ChatMessage(id: support?.id ?? UUID(), role: .assistant, content: "",
                                      createdAt: support?.createdAt ?? Date(), status: .streaming,
                                      needsSupport: support != nil)
        placeholder.helper = nextHelper
        placeholder.requestId = options.requestId
        messages.append(placeholder)
        startReplyWait(for: placeholder.id)
        request.credit?.sent()
        phase = .sending
        photoLimitNotice = nil
        lastResponseMode = request.responseMode
        latestRequestId = options.requestId

        let assistantId = placeholder.id
        streamingTask = Self.replyTask { [weak self] in
            if let image = request.image {
                // Re-send the last user turn, re-uploading its photo.
                await self?.runSend(assistantId: assistantId,
                                    responseMode: request.responseMode,
                                    image: image,
                                    options: options,
                                    credit: request.credit)
            } else {
                await self?.runStream(assistantId: assistantId,
                                      responseMode: request.responseMode,
                                      injectedUserTurn: request.injectedUserTurn,
                                      options: options,
                                      credit: request.credit)
            }
        }
    }

    /// Reconstruct a replayable request from the visible thread — the
    /// pre-capture behavior, kept as a fallback. A lesson whose wire-only
    /// opener failed has no visible user turn, but the wire prefix still
    /// carries the opener, so a bare stream re-sends it.
    private func fallbackRequestFromVisibleThread() -> LastRequest? {
        guard let lastUser = messages.last(where: { $0.role == .user }) else {
            return lessonWirePrefix != nil
                ? LastRequest(responseMode: .balanced, injectedUserTurn: nil, image: nil)
                : nil
        }
        // Never replay a card reply as an ordinary question (see
        // markInterruptedIfTrailingUserTurn).
        if lastUser.isCoachReply, interruptedCardReply(lastUser) == nil { return nil }
        let credit = TurnCredit()
        if !lastUser.isCoachReply { creditSend(to: credit) }
        let reply = interruptedCardReply(lastUser)
        return LastRequest(responseMode: lastResponseMode,
                           injectedUserTurn: nil,
                           image: lastUser.image,
                           options: coachOptions(reply: reply, openCard: reply == nil ? openCardPayload : nil),
                           credit: credit)
    }

    /// The student moved on after a failed reply (typed, tapped an option,
    /// asked for more) instead of tapping Retry. A failed reply with no text
    /// goes. One that had already streamed text stays — the student is
    /// answering it — marked cut off, saved with the thread, and replayed on
    /// the wire as Merc's turn, so the model sees what it already said (and
    /// the question being answered) instead of re-teaching from before it.
    /// The server has no "interrupted" field, so the text goes as it is.
    private func settleTrailingFailedReply() {
        guard let idx = messages.indices.last,
              messages[idx].role == .assistant,
              case .failed = messages[idx].status else { return }
        let said = isLessonConversation
            ? LessonMarker.cleaned(messages[idx].content)
            : messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else {
            messages.removeLast()
            return
        }
        messages[idx].content = said
        messages[idx].status = .interrupted
        persistMessage(messages[idx])
    }

    /// The failure line of a reply the student stopped.
    nonisolated static let stoppedReason = "Cancelled."

    /// Cancel any in-flight request. The assistant bubble is marked
    /// failed so the user sees why it stopped.
    public func cancel() {
        endCommit(.abandoned)
        streamingTask?.cancel()
        streamingTask = nil
        // A card reply cut off by Stop: its card is open again (Retry
        // re-sends it with the same submission id). A cancelled stream
        // returns without touching the card, so it is done here.
        for message in messages where message.coach?.status == .awaitingReply {
            updateCard(message.id) { $0.replyCutOff() }
        }
        markCurrentFailed(
            reason: Self.stoppedReason,
            isRetryable: true,
            assistantId: messages.last?.id
        )
    }

    /// Report an assistant message as objectionable (App Store Guideline 1.2).
    /// Sends the reply text, the visible user turn that preceded it, and
    /// where it happened, then returns what actually happened so the host
    /// can confirm truthfully. Also recorded in `lastReportOutcome`.
    @discardableResult
    public func reportMessage(_ message: ChatMessage, reason: ReportReason) async -> ReportOutcome {
        let outcome = await submitReport(message, reason: reason)
        lastReportOutcome = outcome
        return outcome
    }

    private func submitReport(_ message: ChatMessage, reason: ReportReason) async -> ReportOutcome {
        guard let reporting else { return .failed("Reporting isn't available right now.") }
        guard message.role == .assistant else { return .failed("Only Merc's replies can be reported.") }
        // Flatten ALL markup ([CHECK] callouts + blocks_v1 cards/quizzes) so
        // the moderation payload carries clean reply text — and never the
        // [Q] answer key (BlockParser.plainText drops ANS lines).
        let content = BlockParser.plainText(message.content)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return .failed("There's nothing to report yet.") }

        let sessionId: String
        do {
            sessionId = try sessionIdProvider()
        } catch {
            return .failed("Could not resolve session.")
        }

        let context = ReportContext(
            surface: isLessonConversation ? "lesson" : "chat",
            mode: isLessonConversation ? "curriculum" : currentMode.rawValue,
            lessonId: currentLessonId,
            appVersion: Self.appVersion
        )

        return await send(content, reason: reason, about: message, context: context, sessionId: sessionId,
                          through: reporting)
    }

    private func send(_ content: String, reason: ReportReason, about message: ChatMessage, context: ReportContext,
                      sessionId: String, through reporting: Reporting) async -> ReportOutcome {
        do {
            try await reporting.reportResponse(
                content: content,
                reason: reason,
                userMessage: precedingUserTurn(before: message),
                context: context,
                sessionId: sessionId
            )
            return .sent
        } catch APIError.invalidRequest where context.surface == ReportContext.cardSurface {
            // A server from before the card surface: as a chat report.
            var plain = context
            plain.surface = "chat"
            plain.cardId = nil
            return await send(content, reason: reason, about: message, context: plain, sessionId: sessionId,
                              through: reporting)
        } catch let error as APIError {
            return .failed(error.userFacingMessage)
        } catch {
            return .failed("Couldn't send report. Try again.")
        }
    }

    /// Report the "Merc asks" question under a reply: the question and its
    /// choices as the student saw them (the app never has the answer key).
    @discardableResult
    public func reportCard(messageId: UUID, reason: ReportReason) async -> ReportOutcome {
        let outcome: ReportOutcome
        if let reporting, let message = messages.first(where: { $0.id == messageId }), let coach = message.coach, let card = coach.card {
            if let sessionId = try? sessionIdProvider() {
                outcome = await send(
                    CoachCardFace(coach).reportText, reason: reason, about: message,
                    context: ReportContext(surface: ReportContext.cardSurface, mode: currentMode.rawValue,
                                           appVersion: Self.appVersion, cardId: card.cardId),
                    sessionId: sessionId, through: reporting)
            } else {
                outcome = .failed("Could not resolve session.")
            }
        } else {
            outcome = .failed(reporting == nil ? "Reporting isn't available right now."
                              : "There's nothing to report yet.")
        }
        lastReportOutcome = outcome
        return outcome
    }

    /// The nearest VISIBLE user turn before `message` — what the student
    /// actually typed (or the photo placeholder). Wire-only turns never
    /// appear here: an "Explain more" reply maps back to the real question,
    /// and a lesson's first reply has no user turn at all (nil).
    private func precedingUserTurn(before message: ChatMessage) -> String? {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return nil }
        guard let user = messages[..<idx].last(where: { $0.role == .user }) else { return nil }
        let text = user.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `CFBundleShortVersionString` of the host app; nil under `swift test`
    /// (no app bundle) — the report context omits the key then.
    static var appVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    // MARK: - Engagement (streaks + achievements)

    /// Achievements a sent message earns once its reply is in: first
    /// conversation, deep diver (20+ user turns in this conversation), and
    /// the current mode's badge.
    private func creditSend(to credit: TurnCredit) {
        // Card replies aren't turns of the student's own (Spec R2).
        let userTurns = messages.filter { $0.role == .user && !$0.isCoachReply }.count
        let debating = currentMode == .debate
        credit.add { [achievementStore] in
            achievementStore?.award(AchievementCatalog.firstConversation)
            if userTurns >= 20 { achievementStore?.award(AchievementCatalog.deepDiver) }
            if debating { achievementStore?.award(AchievementCatalog.debater) }
        }
    }

    /// Record streak signals from a chat `complete` event: cache the
    /// server's authoritative streak and award any streak-milestone
    /// badges. Idempotent.
    private func recordSessionSignals(_ response: ChatResponse) {
        // As in `TurnCredit.settle`: a crisis hand-off earns nothing.
        guard !LessonCrisisGuard.isHandoff(response.reply) else { return }
        if let streak = response.streak {
            streakStore?.update(streak: streak)
            for id in AchievementCatalog.streakMilestones(for: streak) {
                achievementStore?.award(id)
            }
        }
    }

    /// Award badges tied to the current mode (currently: Debate). Idempotent.
    private func awardModeAchievementsIfNeeded() {
        if currentMode == .debate { achievementStore?.award(AchievementCatalog.debater) }
    }

    /// Start a fresh conversation.
    ///
    /// - Cancels any in-flight streaming task silently (no "Cancelled"
    ///   bubble is left behind — unlike `cancel()`, which is for the
    ///   user pressing stop during a reply).
    /// - Clears all visible messages and the composer (draft and photo).
    /// - Resets `phase` to `.idle`.
    /// - If a persistence store is attached, opens a brand-new
    ///   conversation record. Prior conversations stay on disk so
    ///   history could be surfaced later, but are no longer shown.
    ///
    /// Mode is **preserved** on purpose — it's a user preference that
    /// shouldn't be disturbed by starting a new chat. The new record is
    /// always tagged with `currentMode` so the "every conversation is
    /// mode-locked" invariant holds.
    public func startNewConversation() { startNewConversation(keepsWords: false, keepsPhoto: false) }

    private func startNewConversation(keepsWords: Bool, keepsPhoto: Bool) {
        endCommit(.abandoned)
        streamingTask?.cancel()
        streamingTask = nil
        discardPendingDelta()
        let hadMessages = !messages.isEmpty
        messages = []
        if !keepsWords { draft = "" }
        // The photo is part of the composer too, and after "Delete my data"
        // it's the erased learner's. Also abandons one still being prepared,
        // and clears `photoLimitNotice`.
        if !keepsPhoto { clearAttachment() }
        phase = .idle
        lastRequest = nil
        adoptCoachState(of: nil)
        sendDraftAsNewQuestion = false
        // Don't mint another record when the active thread is already a
        // fresh empty one — repeated New Chat taps would otherwise litter
        // Chat History with permanent zero-message "New chat" rows. But the
        // record must still exist: after `deleteAll()` (Settings resets) or
        // History deleting the active row, keeping the old id would make
        // every later `append` a silent no-op and lose the whole chat. The
        // store lookup faults the whole messages relationship, so it only
        // runs when an empty thread could actually be reused.
        if let store {
            let canReuseRecord = !hadMessages
                && conversationId.map { store.loadConversation(conversationId: $0) != nil } == true
            if !canReuseRecord {
                conversationId = store.createConversation(mode: currentMode)
            }
        }
    }

    /// Start over under a freshly minted session id (Settings' delete /
    /// reset / withdraw paths). The server opens a new session in
    /// `socratic`, so the mode and the new thread's tag return there too:
    /// keeping the old mode would get ordinary replies in a thread filed
    /// under it.
    public func startOverForNewSession() {
        currentMode = .socratic
        // Cards still on their way belong to the erased learner.
        cancelCardStreams()
        startNewConversation()
    }

    /// Stop every stream whose answer is done but whose card is still on
    /// its way ("Delete my data": they run under the id being erased). Their
    /// answers are already saved on the device; the cards just never come.
    public func cancelCardStreams() {
        for task in cardTasks.values { task.cancel() }
        cardTasks = [:]
        for task in cardHelpTasks.values { task.cancel() }
        cardHelpTasks = [:]
        cardHelpRequests = [:]
        cardHelp = [:]
    }

    /// Reopen an archived conversation by id. Loads its messages, adopts its
    /// mode and makes it the active thread, all from the device: the server
    /// is moved to that mode in the background, and a turn sent before then
    /// waits for it (`alignServerMode`).
    ///
    /// No-op if the store is missing or the id is unknown.
    /// Cancels any in-flight stream before swapping — letting the
    /// stream finish into a different conversation than the user
    /// is now looking at would be confusing.
    @discardableResult
    public func openConversation(id: UUID) async -> Bool {
        // Reopening the thread that is already open while Merc replies (its
        // own row tops Chat History, the user turn having just bumped it)
        // must not cancel the live reply or reload the thread from the
        // store, which doesn't hold the reply until it finishes. The Mac
        // sidebar skips this open itself (`MacShellModel.route`).
        if id == conversationId, phase == .sending || phase == .streaming {
            return true
        }
        guard let store, let convo = store.loadConversation(conversationId: id) else {
            return false
        }
        // A record whose mode this build no longer knows (e.g. the retired
        // "direct" from shipped betas) can't become the writable active
        // thread — new turns would persist under a mode tag that lies about
        // the contents. Curriculum threads carry their own tag and open
        // through `resumeLesson`.
        guard ChatMode(rawValue: convo.mode) != nil || convo.mode == ChatStoreTag.curriculum else {
            return false
        }
        // A mode chosen in the title menu and still on its way swaps the
        // thread when it lands, so it would take this one's place. Opening a
        // thread never sets this, so a second pick replaces the first.
        guard modeSwitchInFlight == nil else {
            modeSwitchError = "Another mode switch is in progress. Try again."
            return false
        }

        endCommit(.abandoned)
        streamingTask?.cancel()
        streamingTask = nil
        discardPendingDelta()
        phase = .idle
        draft = ""
        clearAttachment()   // the whole composer, photo too (and photoLimitNotice)
        lastRequest = nil   // a failed request must not replay into this thread

        // The thread is on screen in its own mode at once, whatever the
        // connection does. The server follows quietly: if it can't be
        // reached, the next turn moves it first.
        if let mode = ChatMode(rawValue: convo.mode), mode != currentMode {
            modeSwitchError = nil
            currentMode = mode
            awardModeAchievementsIfNeeded()
            if let sessionId = try? sessionIdProvider() { startServerModeSync(sessionId: sessionId) }
        }
        applyLoadedConversation(convo)
        return true
    }

    /// A new chat in `mode`, from whichever is open. A switch the server
    /// refuses leaves this chat as it is and says why (`modeSwitchError`).
    ///
    /// `isInUse`: see `switchMode`.
    @discardableResult
    public func startNewConversation(in mode: ChatMode, isInUse: Bool = false) async -> Bool {
        let words = draft, photo = attachmentGeneration
        if mode != currentMode { guard await switchMode(to: mode, style: nil, isInUse: isInUse) else { return false } }
        // Written or attached since the tap: it is for the new chat.
        let keepsWords = isInUse && draft != words, keepsPhoto = isInUse && attachmentGeneration != photo
        // The switch opens the latest chat of that mode; this one is new.
        startNewConversation(keepsWords: keepsWords, keepsPhoto: keepsPhoto)
        return true
    }

    /// Lightweight read of the saved conversation list, used by the
    /// Chat History screen. Returns an empty list if no store is
    /// attached. A chat nobody wrote in isn't listed (as on the Mac): New
    /// chat and then another mode would leave one there.
    public func archivedConversations() -> [ConversationSummary] {
        (store?.listConversations() ?? []).filter { $0.messageCount > 0 }
    }

    /// Delete an archived conversation. If the deleted one is the
    /// active conversation, behavior matches `startNewConversation`
    /// for the current mode so the chat surface doesn't end up
    /// pointing at a phantom id.
    public func deleteConversation(id: UUID) {
        guard let store else { return }
        let wasActive = (conversationId == id)
        // Spec §6: deleting a source removes what only it supported in the
        // study bank (other work is kept). The thread's message ids also
        // catch links a practice sheet saved.
        let messageIds = Set(store.loadMessages(conversationId: id).map(\.id))
            .union(wasActive ? Set(messages.map(\.id)) : [])
        store.delete(conversationId: id)
        studyTopics?.forgetSources(conversationId: id, messageIds: messageIds)
        if wasActive {
            startNewConversation()
        }
    }

    /// Ask the server to switch the active teaching mode.
    ///
    /// Returns a discardable error for callers that want to surface it;
    /// the UI typically just reads `modeSwitchError` instead.
    public private(set) var modeSwitchError: String?

    ///
    /// `isInUse`: the chat stays in use while the server answers (the white
    /// iPhone, `HandoffController`). If help lines came into it meanwhile the
    /// student stays with them, whatever they had picked before: that is
    /// false too, without an error.
    @discardableResult
    public func switchMode(to mode: ChatMode, isInUse: Bool = false) async -> Bool {
        await switchMode(to: mode, style: nil, isInUse: isInUse)
    }

    /// `style` picks between ordinary threads (`setTutoring`).
    private func switchMode(to mode: ChatMode, style: TutoringStyle?, isInUse: Bool) async -> Bool {
        let succeeded = await _serverSyncMode(to: mode, staysWithHelp: isInUse && !isQuiet)
        if succeeded {
            // Abandon any in-flight reply before swapping (mirrors
            // `openConversation`): a stream finishing into a conversation
            // the user just swapped away from would render nothing, persist
            // nothing, and let its stale `.complete` snap `currentMode`
            // back to the old mode.
            streamingTask?.cancel()
            streamingTask = nil
            discardPendingDelta()
            phase = .idle
            // Mode-switch (via the title menu) feels like switching
            // workspaces — the chat thread changes too, not just a
            // setting somewhere off-screen. `openConversation` loads a
            // specific archived conversation and doesn't come through here.
            swapActiveConversation(forMode: currentMode, style: style)
        }
        return succeeded
    }

    /// Server side of the mode switch — talks to the backend,
    /// updates `currentMode` / `modeSwitchError` /
    /// `modeSwitchInFlight`. Does NOT touch `conversationId` or
    /// `messages`; the caller decides whether to swap the active
    /// thread. `staysWithHelp`: not if help lines came into this one.
    @discardableResult
    private func _serverSyncMode(to mode: ChatMode, staysWithHelp: Bool = false) async -> Bool {
        guard mode != currentMode else { return true }
        guard !isClosedForAge else { return false }
        guard modeSwitchInFlight == nil else {
            // Say so: a silent skip would look like a menu that doesn't work.
            modeSwitchError = "Another mode switch is in progress. Try again."
            return false
        }

        modeSwitchError = nil
        modeSwitchInFlight = mode
        // A turn's own mode sync may still be on its way: let it land first,
        // so the server ends in the mode chosen now, not the one before.
        if let pending = pendingServerModeSync { await pending.value }

        let sessionId: String
        do {
            sessionId = try sessionIdProvider()
        } catch {
            modeSwitchInFlight = nil
            modeSwitchError = "Could not resolve session."
            return false
        }

        do {
            let result = try await modeClient.changeMode(to: mode, sessionId: sessionId)
            if staysWithHelp, isQuiet {
                if let parsed = ChatMode(rawValue: result.mode) { serverModes.record(parsed, for: sessionId) }
                modeSwitchInFlight = nil
                startServerModeSync(sessionId: sessionId)
                return false
            }
            if let parsed = ChatMode(rawValue: result.mode) {
                currentMode = parsed
                serverModes.record(parsed, for: sessionId)
            }
            awardModeAchievementsIfNeeded()
            modeSwitchInFlight = nil
            return true
        } catch let error as APIError {
            markServerModeUncertain(sessionId)
            modeSwitchInFlight = nil
            modeSwitchError = error.userFacingMessage
            return false
        } catch {
            markServerModeUncertain(sessionId)
            modeSwitchInFlight = nil
            modeSwitchError = "Could not change mode. Try again."
            return false
        }
    }

    /// Swap the visible thread to the latest conversation in `mode` (and of
    /// `style`, when given), creating a fresh one if there is none.
    private func swapActiveConversation(forMode mode: ChatMode, style: TutoringStyle?) {
        guard let store else {
            if let style { threadTutoring = style }
            return
        }
        endCommit(.abandoned)
        lastRequest = nil   // a failed request must not replay into this thread
        if let id = latestConversationId(in: mode, style: style),
           let convo = store.loadConversation(conversationId: id) {
            applyLoadedConversation(convo)
        } else {
            let newId = store.createConversation(mode: mode)
            conversationId = newId
            messages = []
            adoptCoachState(of: nil)
        }
        // A new or still-empty thread keeps the style it was opened for.
        if let style, threadTutoring == nil { recordTutoring(style) }
    }

    private func latestConversationId(in mode: ChatMode, style: TutoringStyle?) -> UUID? {
        guard let style else { return store?.latestConversationId(in: mode) }
        let newChat = newChatTutoring
        return store?.latestConversationId(in: mode) { tutoring, messageCount in
            TutoringStyle.ofThread(tutoring: tutoring, messageCount: messageCount, newChat: newChat) == style
        }
    }

    /// Who has the thread that a change to `mode` opens, and whether it holds
    /// help lines: known before the change is asked for. Nil: a new thread.
    func threadToOpen(in mode: ChatMode, style: TutoringStyle?) -> (host: CastMember, isQuiet: Bool)? {
        guard let id = latestConversationId(in: mode, style: style),
              let convo = store?.loadConversation(conversationId: id) else { return nil }
        let messages = convo.messages.compactMap(Self.hydratedMessage)
        guard !messages.isEmpty else { return nil }
        let isQuiet = MercChatSnapshot.isQuiet(messages)
        return (ChatCast.host(of: mode.castTask, in: messages, isQuiet: isQuiet), isQuiet)
    }

    /// Apply an already-fetched conversation: update id + hydrate
    /// in-memory messages. Shared by `swapActiveConversation` and
    /// `openConversation`.
    private func applyLoadedConversation(_ convo: StoredConversation) {
        conversationId = convo.id
        messages = convo.messages.compactMap(Self.hydratedMessage)
        adoptCoachState(of: convo)
        markInterruptedIfTrailingUserTurn()
    }

    /// Dismiss the current mode-switch error from the UI.
    public func clearModeSwitchError() {
        modeSwitchError = nil
    }

    /// Whether a turn already opens with a lesson tag — a Deep-dive
    /// `[CURRICULUM: …]` or a Basics `[BASICS: …]` — so the legacy bridge
    /// must not tag it again. The lesson's opener is the only such turn: on
    /// the first request it is also the last user turn, and a second tag
    /// would make that request's opener differ from every later one's.
    static func carriesLessonTag(_ content: String) -> Bool {
        content.hasPrefix("[CURRICULUM") || content.hasPrefix("[BASICS:")
    }

    /// The `[CURRICULUM: Unit X, Lesson Y]` (or `[BASICS: Unit X, Lesson Y]`)
    /// tag extracted from the lesson's wire prefix, for re-tagging follow-up
    /// turns (legacy-server bridge).
    private var curriculumTurnTag: String? {
        guard let content = lessonWirePrefix?.content, content.hasPrefix("["),
              let close = content.firstIndex(of: "]") else { return nil }
        return String(content[...close])
    }

    // MARK: - Message length

    // Both limits count UTF-16 units — a JS string's `length`, which is what
    // the server measures — not `String.count`.

    /// The server reads only this much of the request's LAST message
    /// (server.js slices it).
    static let latestTurnCharacterLimit = 2_000

    /// The server's per-message cap on everything else it is sent.
    static let replayedTurnCharacterLimit = 10_000

    /// The most the composer should hold: what the server will read of it.
    /// A lesson turn goes out behind its `[CURRICULUM: …]` tag, which the
    /// server's cut counts too.
    public var draftCharacterLimit: Int {
        let tagOverhead = curriculumTurnTag.map { $0.utf16.count + 1 } ?? 0
        return Self.latestTurnCharacterLimit - tagOverhead
    }

    /// `text` cut to at most `limit` UTF-16 units, on a Character boundary
    /// so an emoji or a surrogate pair is never split.
    public static func clamped(_ text: String, toUTF16 limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var out = ""
        var units = 0
        for character in text {
            let width = character.utf16.count
            if units + width > limit { break }
            out.append(character)
            units += width
        }
        return out
    }

    /// Every turn clamped to what the server accepts, the last one to what
    /// it reads. Turns saved before the composer had a cap can be far longer,
    /// and one over the server's limit fails every later request in its
    /// thread. `lastTurnLimit` is for a history that isn't the request yet:
    /// when a wire-only turn will follow (Explain more), the visible thread's
    /// last message is Merc's reply, replayed, not the turn the server reads.
    static func clampedForServer(
        _ history: [ChatMessageDTO],
        lastTurnLimit: Int? = nil
    ) -> [ChatMessageDTO] {
        let lastTurnLimit = lastTurnLimit ?? latestTurnCharacterLimit
        return history.indices.map { index in
            let message = history[index]
            let limit = index == history.count - 1 ? lastTurnLimit : replayedTurnCharacterLimit
            guard message.content.utf16.count > limit else { return message }
            return ChatMessageDTO(role: message.role, content: clamped(message.content, toUTF16: limit))
        }
    }

    /// Bound the outbound history to what the server will actually use:
    /// at most `maxMessages` (matching the server's own trim) and roughly
    /// `maxBytes` of content (safely under the 32kb JSON body limit),
    /// dropping oldest turns first. Never drops the latest turn. Unless a
    /// caller puts its own user turn in front (`leadingUserTurn`), never
    /// leaves an assistant turn first — Anthropic requires the replayed
    /// thread to start with a user message.
    static func cappedHistory(
        _ history: [ChatMessageDTO],
        maxMessages: Int = 40,
        maxBytes: Int = 24_000,
        leadingUserTurn: Bool = false
    ) -> [ChatMessageDTO] {
        var trimmed = Array(history.suffix(maxMessages))
        var bytes = trimmed.reduce(0) { $0 + $1.content.utf8.count }
        while bytes > maxBytes, trimmed.count > 1 {
            bytes -= trimmed.removeFirst().content.utf8.count
        }
        guard !leadingUserTurn else { return trimmed }
        while let first = trimmed.first, first.role == "assistant", trimmed.count > 1 {
            trimmed.removeFirst()
        }
        return trimmed
    }

    // MARK: - Streaming

    /// `injectedUserTurn`: an extra user-role wire message appended to
    /// the request history but NOT shown in the local chat UI. Used by
    /// `explainMore()` so the "go deeper, don't repeat" instruction
    /// reaches the model without polluting the visible thread. Nil
    /// for normal sends.
    private func runStream(
        assistantId: UUID,
        responseMode: ResponseMode,
        injectedUserTurn: String? = nil,
        imageId: String? = nil,
        options: ChatRequestOptions = .none,
        credit: TurnCredit? = nil
    ) async {
        let sessionId: String
        do {
            sessionId = try sessionIdProvider()
        } catch {
            markCurrentFailed(
                reason: "Could not resolve session. Please restart the app.",
                isRetryable: false,
                assistantId: assistantId
            )
            return
        }

        // The server answers in its session's mode, not the thread's: move
        // it first if they may differ. Whoever cancelled meanwhile (Stop, New
        // Chat, another thread) has already set the state.
        await alignServerMode(sessionId: sessionId)
        if Task.isCancelled { return }

        // With an injected turn still to come, the visible thread's last
        // message is Merc's reply: a replayed turn, not the one the server
        // reads. Cut to 2,000 here, the model would be asked to go deeper on
        // an answer it can only see the start of. The final pass below holds
        // the request's real last turn to the latest-turn limit.
        var history = Self.clampedForServer(
            messages
                .filter { $0.id != assistantId }
                .map(\.dto),
            lastTurnLimit: injectedUserTurn == nil ? Self.latestTurnCharacterLimit : Self.replayedTurnCharacterLimit
        )
        // Cap the outbound thread. The server trims curriculum replays to
        // their last 40 messages and chat to its last 20, while express's
        // 32kb JSON body cap 413s an unbounded payload long before that —
        // permanently, since Retry would re-send the same bytes. A lesson's
        // hidden opener and an injected turn count toward the server's 40:
        // past it, the opener (and the completion contract) would be cut.
        // The opener is the thread's leading user turn, so the first reply
        // stays in.
        let wireOnlyTurns = (lessonWirePrefix != nil ? 1 : 0) + (injectedUserTurn != nil ? 1 : 0)
        history = Self.cappedHistory(
            history,
            maxMessages: 40 - wireOnlyTurns,
            leadingUserTurn: lessonWirePrefix != nil
        )
        // Lesson turns carry the [CURRICULUM: …] opener as a hidden first wire
        // message so the server keeps the whole lesson in curriculum mode —
        // including the graded follow-ups where [LESSON_COMPLETE] is emitted.
        if let lessonWirePrefix {
            history.insert(lessonWirePrefix, at: 0)
            // Legacy-server bridge: the deployed production generation detects
            // curriculum mode from the LAST user message only, so tag the
            // outgoing final user turn too. Wire-only — the visible thread is
            // untouched, and the current server's any-message detection is
            // unaffected by the extra tag.
            if let tag = curriculumTurnTag,
               let lastUserIdx = history.lastIndex(where: { $0.role == "user" }),
               !Self.carriesLessonTag(history[lastUserIdx].content) {
                history[lastUserIdx] = ChatMessageDTO(
                    role: "user",
                    content: tag + " " + history[lastUserIdx].content
                )
            }
        }
        if let injectedUserTurn {
            history.append(ChatMessageDTO(role: "user", content: injectedUserTurn))
        }
        history = Self.clampedForServer(history)

        // Spec R2: whether this request's answer has finished (`answer_done`).
        // From then on the stream only carries the answer's card: nothing
        // in it may touch `phase`, which belongs to whatever the student
        // does next, and no failure may touch the answer.
        var answerDone = false
        let requestId = options.requestId
        // The thread this request belongs to: a card that arrives after the
        // student left it is saved there (final review data-safety F2).
        let requestConversationId = conversationId
        defer { if let requestId { cardTasks[requestId] = nil } }
        let cardMessageId = options.coach.flatMap { reply in
            messages.last { $0.coach?.card?.cardId == reply.cardId }?.id
        }
        // A `coach_state` can also close the card this turn was sent past.
        let movedCardId = cardMessageId ?? options.openCard.flatMap { open in
            messages.last { $0.coach?.card?.cardId == open.cardId }?.id
        }
        /// Merc's words for a tap, which the card shows too.
        func tapReply() -> String? {
            options.coach == nil ? nil : messages.first { $0.id == assistantId }?.content
        }
        // The student's own turn this answers, if it is right above.
        let askedId: UUID? = messages.firstIndex { $0.id == assistantId }.flatMap { idx in
            idx > 0 && messages[idx - 1].role == .user ? messages[idx - 1].id : nil
        }
        func belongs(_ frameRequestId: String?) -> Bool {
            frameRequestId == nil || requestId == nil || frameRequestId == requestId
        }
        // `safety_v1`: what the server found in this turn. With one, nothing
        // about it is earned, counted or asked. True: the chat is over.
        // A retried crisis reply is one from the start.
        var notice: SafetyNotice? = messages.contains { $0.id == assistantId && $0.needsSupport }
            ? SafetyNotice(kind: .crisis) : nil
        func take(_ found: SafetyNotice?) -> Bool {
            guard let found, notice.map({ found.saysUnder13 && !$0.saysUnder13 }) ?? true else { return false }
            notice = found
            credit?.drop()
            guard !found.saysUnder13 else {
                closeForAge(assistantId: assistantId, askedId: askedId, cardMessageId: cardMessageId,
                            conversationId: requestConversationId)
                return true
            }
            applySafety(found, to: assistantId, conversationId: requestConversationId)
            if found.needsSupport { closeCardForCrisis(cardMessageId, conversationId: requestConversationId) }
            return false
        }
        func settle(reply: String? = nil) {
            credit?.settle(reply: reply ?? messages.first { $0.id == assistantId }?.content ?? "")
        }
        // The stream ended before the server said what kind of turn it was: a
        // reply that gave both hotlines is a crisis by the server's own rule.
        // (It adds them before `answer_done` when the model left them out.)
        func readCutOffReply() {
            let reply = messages.first { $0.id == assistantId }?.content
                ?? storedMessage(assistantId, in: requestConversationId)?.content ?? ""
            if LessonCrisisGuard.isHandoff(reply) { _ = take(SafetyNotice(kind: .crisis)) }
        }

        do {
            markCommit(.requestStarted, for: assistantId)
            var options = options
            let speaker = messages.first { $0.id == assistantId }?.speaker
            options.showsLuna = speaker == .luna
            options.showsMars = speaker == .mars
            let stream = chatClient.streamChat(
                messages: history,
                sessionId: sessionId,
                responseMode: responseMode,
                imageId: imageId,
                options: options
            )
            var sawAnyDelta = false
            sawPassMarkerThisTurn = false
            discardPendingDelta()
            appliedFirstDeltaThisTurn = false
            rawStreamLineTail = ""

            for try await event in stream {
                // Before the cancelled check: the stop screen may be ending
                // this chat already, and the turn still has to go.
                if case .safety(let found) = event, take(found) { return }
                if Task.isCancelled { return }

                // After the answer: only its card and its final record.
                if answerDone {
                    switch event {
                    case .coach(let coach):
                        guard notice == nil, belongs(coach.requestId) else { continue }
                        settle()
                        applyCoachEvent(coach, to: assistantId, requestId: requestId,
                                        conversationId: requestConversationId)
                    case .coachState(let state):
                        guard notice == nil, belongs(state.requestId) else { continue }
                        settle()
                        applyCoachState(state, cardMessageId: movedCardId, reply: tapReply(),
                                        conversationId: requestConversationId)
                    case .complete(let response):
                        if take(response.safety.map { SafetyNotice(kind: $0) }) { return }
                        settle(reply: response.reply)
                        completeAfterAnswer(assistantId: assistantId, response: response,
                                            cardMessageId: cardMessageId,
                                            submissionId: options.coach?.submissionId)
                        if let held = ChatMode(rawValue: response.mode) {
                            serverModes.record(held, for: sessionId)
                        }
                        if options.coach == nil, notice == nil { recordSessionSignals(response) }
                        return
                    case .refusal, .streamError:
                        readCutOffReply()
                        settle()
                        endCardStream(assistantId: assistantId, cardMessageId: cardMessageId,
                                      submissionId: options.coach?.submissionId, reason: "error")
                        return
                    case .coachRejected(let code, _):
                        endCardStream(assistantId: assistantId, cardMessageId: cardMessageId,
                                      submissionId: options.coach?.submissionId, reason: "error", rejection: code)
                        return
                    case .delta, .status, .answerDone, .safety:
                        continue
                    }
                    continue
                }

                switch event {
                case .safety:
                    continue

                case .status(let status):
                    // Before any text only: once words show, they say it.
                    if status == .checking, !sawAnyDelta { markReplyHeldBack(assistantId) }

                case .delta(let text):
                    #if DEBUG && os(iOS)
                    if !sawAnyDelta { ChatTurnTiming.received("token", sentAt: messages.last?.createdAt) }
                    #endif
                    sawAnyDelta = true
                    credit?.firstWords()
                    markCommit(.firstText, for: assistantId)
                    if phase == .sending { phase = .streaming }
                    receiveDelta(text, to: assistantId)

                case .answerDone(let done):
                    guard belongs(done.requestId) else { continue }
                    answerDone = true
                    finishAnswer(assistantId: assistantId, serverMessageId: done.messageId, options: options,
                                 credit: credit, isSafetyTurn: notice != nil)

                case .coach(let coach):
                    // A card before its answer_done: the answer is done.
                    guard notice == nil, belongs(coach.requestId) else { continue }
                    answerDone = true
                    finishAnswer(assistantId: assistantId, serverMessageId: coach.messageId, options: options,
                                 credit: credit, isSafetyTurn: false)
                    settle()
                    applyCoachEvent(coach, to: assistantId, requestId: requestId)

                case .coachState(let state):
                    guard notice == nil, belongs(state.requestId) else { continue }
                    settle()
                    flushPendingDelta(to: assistantId)
                    applyCoachState(state, cardMessageId: movedCardId, reply: tapReply())

                case .coachRejected(let code, let message):
                    // The server refused the reply and left the exchange as
                    // it was. Close the card quietly; the reply bubble says
                    // why (no Retry: it would be refused again).
                    if let cardMessageId { rejectCardReply(cardMessageId, code: code) }
                    markCurrentFailed(
                        reason: Self.coachRejectionCopy(message),
                        isRetryable: false,
                        assistantId: assistantId
                    )
                    return

                case .complete(let response):
                    if take(response.safety.map { SafetyNotice(kind: $0) }) { return }
                    finalize(assistantId: assistantId, fullReply: response.reply, credit: credit)
                    settle(reply: response.reply)
                    if let held = ChatMode(rawValue: response.mode) {
                        serverModes.record(held, for: sessionId)
                    }
                    // A reply whose card never moved: the exchange is over.
                    if let cardMessageId { updateCard(cardMessageId) { $0.replyEnded() } }
                    // The reply carries the session's mode. A thread is locked
                    // to its own, so a mismatch — a session minted by a reset,
                    // or a reinstall that kept the Keychain id but not the
                    // threads — moves the server back, not the pill.
                    let sessionDrifted = !isLessonConversation
                        && ChatMode(rawValue: response.mode).map { $0 != currentMode } == true
                    // A card reply never touches the streak (Spec R2).
                    if options.coach == nil, notice == nil { recordSessionSignals(response) }
                    // Lesson completion: the current backend sets `lessonComplete`;
                    // the legacy backend only emits a pass marker inline. Either
                    // one advances the lesson (and triggers the celebration).
                    let lessonPassed = notice == nil && (response.lessonComplete == true
                        || (isLessonConversation && LessonMarker.indicatesCompletion(response.reply)))
                    if lessonPassed {
                        onLessonComplete?()
                        lessonCompletionEvents += 1
                    }
                    phase = .idle
                    if sessionDrifted { await realignServerMode() }
                    return

                case .refusal(let code, let message, let retryAfter, let scope):
                    // The server declined before answering and wrote the
                    // copy for the student itself — show it (no sanitize:
                    // its wording is trusted and must not be masked by the
                    // billing heuristics), with a daily limit's reset as a
                    // local time. Retry only where it can help: not for a
                    // used-up allowance, the spend cap or a pause; yes for
                    // busy or restarting, and for a network's allowance
                    // (cellular data gets past it). See `ServerRefusal`.
                    let refusal = ServerRefusal(code: code, message: message, retryAfter: retryAfter, scope: scope)
                    if let cardMessageId { updateCard(cardMessageId) { $0.replyFailed() } }
                    markCurrentFailed(
                        reason: refusal.studentMessage(clock: clock),
                        isRetryable: refusal.isRetryable,
                        assistantId: assistantId,
                        retryWait: refusal.retryWait
                    )
                    return

                case .streamError(let message):
                    // Server-side and upstream errors sometimes arrive
                    // with raw JSON / status-code-prefixed bodies baked
                    // into the SSE error event. Sanitize before
                    // showing — internal API JSON is never useful to a
                    // student.
                    if let cardMessageId { updateCard(cardMessageId) { $0.replyFailed() } }
                    markCurrentFailed(
                        reason: Self.sanitize(streamErrorMessage: message),
                        isRetryable: true,
                        assistantId: assistantId
                    )
                    return
                }
            }

            // A cancelled consumer ends stream iteration by returning nil
            // (it does NOT throw), so control falls through to here. The
            // canceller (Stop, New Chat, opening another thread) has already
            // reset or re-marked state — never finalize a truncated reply or
            // plant a failure over what it set.
            if Task.isCancelled { return }

            // The answer is in; its card never came.
            if answerDone {
                readCutOffReply()
                settle()
                endCardStream(assistantId: assistantId, cardMessageId: cardMessageId,
                              submissionId: options.coach?.submissionId, reason: "missing")
                return
            }

            // Stream ended without a `.complete` event. If we saw deltas,
            // commit whatever we have; otherwise treat as failure.
            if sawAnyDelta {
                // Nothing is earned: the reply may have been cut before the
                // words, or the frame, that would say it was a crisis.
                finalizeFromDeltas(assistantId: assistantId)
                readCutOffReply()
                if let cardMessageId { updateCard(cardMessageId) { $0.replyCutOff() } }
                // A legacy stream can drop after the pass marker but before
                // `.complete`; honor the completion we saw in the deltas.
                if isLessonConversation, sawPassMarkerThisTurn, notice == nil {
                    onLessonComplete?()
                    lessonCompletionEvents += 1
                }
                phase = .idle
            } else {
                if let cardMessageId { updateCard(cardMessageId) { $0.replyCutOff() } }
                markCurrentFailed(
                    reason: "The server closed the connection without a response.",
                    isRetryable: true,
                    assistantId: assistantId
                )
            }
        } catch {
            // After the answer, a failure only costs the card.
            if answerDone {
                if !Task.isCancelled {
                    readCutOffReply()
                    settle()
                    endCardStream(assistantId: assistantId, cardMessageId: cardMessageId,
                                  submissionId: options.coach?.submissionId, reason: "error")
                }
                return
            }
            if let cardMessageId {
                updateCard(cardMessageId) { Self.mayHaveArrived(error) ? $0.replyCutOff() : $0.replyFailed() }
            }
            switch error {
            case let error as APIError:
                markCurrentFailed(
                    reason: error.userFacingMessage(clock: clock),
                    isRetryable: error.isRetryable,
                    assistantId: assistantId,
                    retryWait: error.retryWait
                )
            case is CancellationError:
                markCurrentFailed(reason: Self.stoppedReason, isRetryable: true, assistantId: assistantId)
            default:
                markCurrentFailed(
                    reason: "Something went wrong. Try again.",
                    isRetryable: true,
                    assistantId: assistantId
                )
            }
        }
    }

    /// Move the server's session back to this thread's mode. Quiet: a
    /// failure leaves the next turn to try again first (`alignServerMode`).
    private func realignServerMode() async {
        guard modeSwitchInFlight == nil, let sessionId = try? sessionIdProvider() else { return }
        await syncServerMode(sessionId: sessionId)
    }

    /// Before a free-chat turn: move the server's session to this thread's
    /// mode unless it is known to be there. A chat request carries no mode,
    /// so a thread adopted without telling the server (relaunch, Home and
    /// back after peeking at another mode, another chat model switching it)
    /// would get its reply in the session's mode, saved into the thread for
    /// good. Unknown counts as different only for a model that took its mode
    /// from a stored thread. Lessons skip it: the server ignores the session
    /// mode for curriculum turns. Quiet: on a failure the turn goes out as
    /// before, and the reply's mode still triggers the realign.
    private func alignServerMode(sessionId: String) async {
        guard !isLessonConversation else { return }
        // A thread just opened may still be moving the server.
        if let pending = pendingServerModeSync { await pending.value }
        let known = serverModes.mode(for: sessionId)
        guard known.map({ $0 != currentMode }) ?? (modeAdoptedFromStore || serverModeUncertain) else { return }
        await syncServerMode(sessionId: sessionId)
    }

    /// The request may have changed the server's mode even though no answer
    /// came back, so stop trusting the recorded one.
    private func markServerModeUncertain(_ sessionId: String) {
        serverModes.forget(sessionId)
        serverModeUncertain = true
    }

    /// `startServerModeSync`, waited for.
    private func syncServerMode(sessionId: String) async {
        await startServerModeSync(sessionId: sessionId).value
    }

    /// Ask the server to hold this thread's mode, and record what it says.
    /// Runs as its own task, so a cancelled reply doesn't call it back
    /// half-sent; `_serverSyncMode` waits for it. One at a time, in the order
    /// asked, so the server ends in the last one: threads opened in quick
    /// succession skip the modes in between, and nothing goes out under a
    /// session id that was erased meanwhile.
    @discardableResult
    private func startServerModeSync(sessionId: String) -> Task<Void, Never> {
        let mode = currentMode
        let previous = pendingServerModeSync
        let sync = Task { [weak self, modeClient, serverModes] in
            if let previous {
                await previous.value
                guard let self, self.currentMode == mode, (try? self.sessionIdProvider()) == sessionId,
                      serverModes.mode(for: sessionId) != mode else { return }
            }
            do {
                let result = try await modeClient.changeMode(to: mode, sessionId: sessionId)
                if let held = ChatMode(rawValue: result.mode) { serverModes.record(held, for: sessionId) }
            } catch {
                serverModes.forget(sessionId)
            }
            if serverModes.mode(for: sessionId) == nil { self?.serverModeUncertain = true }
        }
        pendingServerModeSync = sync
        return sync
    }

    // MARK: - State mutations

    /// A turn's first delta renders at once, so time-to-first-text is
    /// unchanged; later ones batch into one mutation per flush interval.
    private func receiveDelta(_ text: String, to id: UUID) {
        if isLessonConversation, !sawPassMarkerThisTurn {
            // Note any pass marker in the RAW stream before scrubbing, so a
            // truncated stream (no `.complete`) still registers completion.
            let window = rawStreamLineTail + text
            if LessonMarker.indicatesCompletion(window) { sawPassMarkerThisTurn = true }
            if let newline = window.lastIndex(where: \.isNewline) {
                rawStreamLineTail = String(window[window.index(after: newline)...])
            } else {
                rawStreamLineTail = window
            }
        }
        pendingDelta += text
        guard appliedFirstDeltaThisTurn else {
            appliedFirstDeltaThisTurn = true
            flushPendingDelta(to: id)
            return
        }
        guard deltaFlushTask == nil else { return }
        deltaFlushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.deltaFlushInterval)
            guard !Task.isCancelled else { return }
            self?.flushPendingDelta(to: id)
        }
    }

    private func flushPendingDelta(to id: UUID) {
        deltaFlushTask?.cancel()
        deltaFlushTask = nil
        guard !pendingDelta.isEmpty else { return }
        let text = pendingDelta
        pendingDelta = ""
        // The streaming reply is always the last message.
        guard let idx = messages.indices.last, messages[idx].id == id else { return }
        let combined = messages[idx].content + text
        // Scrub control markers as they stream so a legacy `[TEST_PASSED]`
        // never flashes in the transcript.
        messages[idx].content = isLessonConversation ? LessonMarker.removingMarkers(combined) : combined
        if commitPrompt != nil, CommitPrompt.mustShow(combined) { endCommit(.shownAtOnce, for: id) }
    }

    private func discardPendingDelta() {
        deltaFlushTask?.cancel()
        deltaFlushTask = nil
        pendingDelta = ""
    }

    private func finalize(assistantId: UUID, fullReply: String, credit: TurnCredit?) {
        discardPendingDelta()
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else { return }
        // Prefer the server's full reply over concatenated deltas in case any
        // deltas were dropped.
        guard isLessonConversation else {
            messages[idx].content = fullReply
            messages[idx].status = .idle
            markCommit(.answerDone, for: assistantId)
            if CommitPrompt.mustShow(fullReply) { endCommit(.shownAtOnce, for: assistantId) }
            persistMessage(messages[idx])
            creditAnswer(at: idx, to: credit)
            return
        }
        // In a lesson, strip any inline control markers a backend may have left.
        // If the reply was NOTHING but a marker (cleans to empty), substitute a
        // short confirmation — never render or persist the raw token. Mirrors the
        // server's fallback in lib/lessonOutcome.js.
        let cleaned = LessonMarker.cleaned(fullReply)
        messages[idx].content = cleaned.isEmpty ? "Lesson complete — nice work." : cleaned
        messages[idx].status = .idle
        persistMessage(messages[idx])
    }

    private func finalizeFromDeltas(assistantId: UUID) {
        flushPendingDelta(to: assistantId)
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else { return }
        if isLessonConversation {
            // Mirror `finalize()`: deltas were marker-scrubbed as they
            // streamed, so a truncated marker-only reply leaves empty
            // content — substitute rather than render/persist a blank
            // bubble (an empty assistant turn would also be rejected when
            // the curriculum thread is replayed on later turns).
            let cleaned = LessonMarker.cleaned(messages[idx].content)
            if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages[idx].content = sawPassMarkerThisTurn
                    ? "Lesson complete — nice work."
                    : "Got it."
            } else {
                messages[idx].content = cleaned
            }
        }
        messages[idx].status = .idle
        persistMessage(messages[idx])
    }

    /// Defensive sanitizer for the message that arrives via an SSE
    /// `error` event. Three cases, in priority order:
    ///
    /// 1. **Recognized billing / quota errors** (Anthropic credits,
    ///    Stripe-style "billing", or `invalid_request_error` from
    ///    upstream) → a service-down message. The student can't fix
    ///    this; surfacing the raw text just embarrasses us.
    /// 2. **Anything that looks like raw JSON** (starts with `{` /
    ///    `[`, or `<status_code> {…}`) → a generic "can't reach the AI"
    ///    message. JSON is never appropriate UI text.
    /// 3. **Otherwise** → trust it and pass through (covers the
    ///    legitimate "rate limit" / "upstream_timeout" / etc. cases
    ///    where the server already produces user-readable strings).
    ///
    /// Internal so unit tests in the same package can pin the
    /// individual branches; `static` because it has no view-model
    /// state dependency.
    static func sanitize(streamErrorMessage raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()

        // 1. Known billing / quota signatures.
        let billingMarkers = [
            "credit balance",
            "billing",
            "invalid_request_error",
            "insufficient_quota",
        ]
        if billingMarkers.contains(where: lowered.contains) {
            return "Mercurius can't reach the AI right now. We're aware — please try again in a few minutes."
        }

        // 2. Any JSON-shaped payload — "{...}", "[...]", or
        //    "<digits> {..." (a status-code prefix from a layer that
        //    unhelpfully concatenated the response body).
        let firstChar = trimmed.first
        let looksLikeJSON = firstChar == "{" || firstChar == "["
        let looksLikeStatusPrefixedJSON: Bool = {
            guard let firstChar, firstChar.isNumber else { return false }
            return trimmed.contains("{") || trimmed.contains("[")
        }()
        if looksLikeJSON || looksLikeStatusPrefixedJSON {
            return "Mercurius can't reach the AI right now. Please try again."
        }

        // 3. Trust the server's text.
        return trimmed.isEmpty ? "Something went wrong. Try again." : trimmed
    }

    /// `retryWait`: seconds before a Retry can work (`APIError.retryWait`,
    /// `ServerRefusal.retryWait`), held on `retryAvailableAt`.
    private func markCurrentFailed(reason: String, isRetryable: Bool, assistantId: UUID?,
                                   retryWait: TimeInterval? = nil) {
        // Keep whatever had streamed: the failed bubble shows it.
        if let id = assistantId { flushPendingDelta(to: id) }
        // An error shows as one, not behind the line.
        endCommit(.shownAtOnce, for: assistantId)
        if let id = assistantId, let idx = messages.firstIndex(where: { $0.id == id }) {
            // Cut off (Stop, a dropped connection) with both hotlines given
            // and no frame yet: a crisis reply, as in `runStream`.
            if messages[idx].role == .assistant, !messages[idx].needsSupport,
               LessonCrisisGuard.isHandoff(messages[idx].content) {
                messages[idx].needsSupport = true
                yourTurnMessageId = nil
                lastRequest?.credit?.drop()
                closeCardForCrisis(lastRequest?.options.coach.flatMap { reply in
                    messages.last { $0.coach?.card?.cardId == reply.cardId }?.id
                }, conversationId: conversationId)
            }
            if messages[idx].needsSupport { messages[idx].content = keepSupportReply(at: idx) }
            messages[idx].status = .failed(reason: reason)
        }
        holdRetry(for: isRetryable ? retryWait : nil)
        phase = .failed(reason: reason, isRetryable: isRetryable)
    }

    /// Hold Retry for `wait` seconds (none: release it now), counting the
    /// seconds down (`retrySecondsLeft`), then let it go on its own so the
    /// button comes back without a tap.
    private func holdRetry(for wait: TimeInterval?) {
        retryHoldTask?.cancel()
        retryHoldTask = nil
        let steps = RetryCountdown.steps(wait: wait ?? 0)
        guard let wait, steps.initial != nil else {
            retryHeldUntil = nil
            retryCountdown = nil
            return
        }
        retryHeldUntil = clock.now().addingTimeInterval(wait)
        retryCountdown = steps.initial
        let start = timerNow()
        let sleepUntil = self.sleepUntil
        retryHoldTask = Task { [weak self] in
            for step in steps.changes {
                do { try await sleepUntil(start.advanced(by: .seconds(step.after))) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.retryCountdown = step.secondsLeft
                if step.secondsLeft == nil {
                    self.retryHeldUntil = nil
                    self.retryHoldTask = nil
                }
            }
        }
    }

    /// The waiting line for a new reply placeholder: "Merc is thinking…"
    /// now, then moved on at each later stage's `startsAfter` for as long as
    /// the placeholder is still the last message and has no word yet.
    private func startReplyWait(for placeholderId: UUID) {
        replyWaitTask?.cancel()
        replyWait = PendingReplyWait(messageID: placeholderId, stage: .thinking)
        let start = timerNow()
        let sleepUntil = self.sleepUntil
        replyWaitTask = Task { [weak self] in
            for stage in ReplyWait.timed where stage.startsAfter > 0 {
                do { try await sleepUntil(start.advanced(by: .seconds(stage.startsAfter))) } catch { return }
                guard !Task.isCancelled, let self else { return }
                guard let last = self.messages.last, last.id == placeholderId,
                      ReplyWait.isAwaitingFirstWord(last) else {
                    self.replyWaitTask = nil
                    return
                }
                // The server said it holds the reply back: that line stays
                // until the first word (`markReplyHeldBack`).
                guard self.replyWait?.stage != .writing else {
                    self.replyWaitTask = nil
                    return
                }
                self.replyWait = PendingReplyWait(messageID: placeholderId, stage: stage)
            }
            self?.replyWaitTask = nil
        }
    }

    /// The server is holding this reply back until all of it is written (a
    /// `.status(.checking)` frame: a homework or writing turn, retention
    /// audit 2026-12-16). Its waiting line says "Merc is writing…" from now
    /// until the first word, in place of whichever thinking line it had
    /// reached; the clock no longer moves it on (the reply comes in one
    /// piece). It never says Merc is checking: no audit runs in the chat
    /// (R2 fixes section 4 item 6). Only for the
    /// placeholder still waiting: a Stop-and-resend's newer reply owns the
    /// line.
    private func markReplyHeldBack(_ placeholderId: UUID) {
        guard replyWait?.messageID == placeholderId,
              let last = messages.last, last.id == placeholderId,
              ReplyWait.isAwaitingFirstWord(last) else { return }
        replyWaitTask?.cancel()
        replyWaitTask = nil
        replyWait = PendingReplyWait(messageID: placeholderId, stage: .writing)
    }
}
