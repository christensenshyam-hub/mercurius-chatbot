import Foundation
import Observation
import NetworkingKit
import PersistenceKit

/// One Daily Debate: pick a side, five rounds, the result. The server holds
/// the attempt (one per session per puzzle), so leaving and coming back,
/// even after a force-quit, resumes at the same round; the unsent text of the
/// round being written is kept on the device.
@MainActor
@Observable
public final class DailyDebateGameModel {
    public enum Stage: Equatable, Sendable {
        case loading
        /// No attempt today, and an earlier debate left unfinished: "Finish
        /// #N" first, then "Play #today" (`todayNumber` nil when today's
        /// can't be started). Starting today's closes the earlier one.
        case finishFirst(DailyDebateOpenAttempt, todayNumber: Int?)
        /// No attempt yet: For or Against.
        case pickSide
        /// The transcript, and the composer while the attempt is open.
        case debating
        /// Tiles, score, coaching, streak, countdown, share.
        case result
        /// Nothing to play here (off, resting, not live, closed, a network
        /// allowance): the server's copy and a way out.
        case blocked(message: String)
        /// Loading or starting failed in a way Retry can fix.
        case failed(message: String)
    }

    public let target: DailyDebateTarget
    public private(set) var stage: Stage = .loading
    public private(set) var puzzle: DailyDebatePuzzle?
    public private(set) var attempt: DailyDebateAttempt?
    /// A round is on its way to Mars.
    public private(set) var isSending = false
    /// It has taken long enough to say so (`slowAfter`).
    public private(set) var isSlow = false
    /// The argument being scored, shown in the transcript while waiting.
    public private(set) var pendingArgument: String?
    /// A send that failed in a way Retry can fix. The draft is kept.
    public private(set) var sendError: String?
    /// Fixed server copy shown above the composer (under 13, round limit).
    public private(set) var notice: String?
    /// The round limit was reached: the composer is off for this debate.
    public private(set) var inputLocked = false
    /// Set: the crisis support sheet is up (the server's copy).
    public var crisisMessage: String?
    /// The round whose tile just landed (it flips in).
    public private(set) var revealedRound: Int?
    /// From the final round's answer (the stats refresh after).
    public private(set) var currentStreak: Int?
    public private(set) var bestStreak: Int?
    /// A start is on its way (a side was tapped).
    public private(set) var isStarting = false
    /// What went wrong last, for the screen's own words: behind `.blocked` or
    /// `.failed`, or behind `sendError`. Nil when `/today` itself gave the
    /// reason (`center.today` has it).
    private(set) var failure: DailyDebateFailure?
    /// `.blocked` with the under-13 copy: the words, and no character.
    private(set) var isUnderThirteen = false

    /// The text being written for the open round. Kept on the device per
    /// (puzzle, round) and capped at the server's limit.
    public var draft: String = "" {
        didSet {
            if draft.unicodeScalars.count > maxChars { draft = Self.capped(draft, to: maxChars) }
            // A stopped game never writes into the next identity's store.
            if !isStopped, let number = attempt?.puzzleNumber, let round = attempt?.nextRound {
                center.store.setDraft(draft, puzzle: number, round: round)
            }
        }
    }

    @ObservationIgnored let center: DailyDebateCenter
    @ObservationIgnored var slowAfter: Duration = .seconds(8)
    /// How many times one send resends by itself after a timeout, a double
    /// send or a deploy, before showing Retry.
    @ObservationIgnored var autoResends = 2
    @ObservationIgnored var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The center's `gameEpoch` when this game was made.
    @ObservationIgnored let epoch: Int
    /// The send or start on its way (`cancelWork()` cancels it).
    @ObservationIgnored private var work: Task<Void, Never>?

    init(target: DailyDebateTarget, center: DailyDebateCenter, epoch: Int = 0) {
        self.target = target
        self.center = center
        self.epoch = epoch
    }

    /// Stopped by the center (Delete my data, consent withdrawn): nothing
    /// more goes to the server, and no answer still on its way lands.
    public var isStopped: Bool { epoch != center.gameEpoch }

    /// Cancel the send or start on its way (the center's `stopGames()`).
    func cancelWork() {
        work?.cancel()
        work = nil
    }

    /// Run a send or start as the game's own task, so a stop can cancel it
    /// even though the view that asked for it is already gone.
    private func run(_ body: @escaping @MainActor () async -> Void) async {
        let task = Task { @MainActor in await body() }
        work = task
        await task.value
        if work == task { work = nil }
    }

    // MARK: - Derived

    public var maxChars: Int { center.today?.argumentMaxChars ?? DailyDebateRules.argumentMaxChars }
    public var studentSide: DailyDebateSide? { attempt?.side }
    public var isOpen: Bool { attempt?.status == .inProgress }
    public var nextRound: Int? { isOpen ? attempt?.nextRound : nil }
    public var tiles: [DailyDebateTile] { attempt?.tiles ?? [] }
    public var number: Int? { puzzle?.number ?? attempt?.puzzleNumber }

    public var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The draft's length as the server counts it: zod 4's `max(400)`
    /// counts Unicode code points, so an emoji with a skin tone is 2 and a
    /// flag or a family is more, though each is one Character here.
    public var draftLength: Int { Self.length(draft) }

    public var canSend: Bool {
        isOpen && !isSending && !inputLocked && !trimmedDraft.isEmpty && Self.length(trimmedDraft) <= maxChars
    }

    /// The server's unit for the argument limit (code points).
    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// `text` cut to at most `limit` code points, on a Character boundary so
    /// an emoji is never split.
    static func capped(_ text: String, to limit: Int) -> String {
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let scalars = text[index].unicodeScalars.count
            guard used + scalars <= limit else { break }
            used += scalars
            end = text.index(after: index)
        }
        return String(text[..<end])
    }

    /// Mars's opener for the side the student took.
    public var opener: String? {
        guard let puzzle, let side = studentSide else { return nil }
        return puzzle.opener(studentSide: side)
    }

    /// The share text, once finished.
    public var shareText: String? {
        guard let number, let attempt, attempt.status == .complete, let score = attempt.score else { return nil }
        return DailyDebateShare.text(number: number, tiles: attempt.tiles, score: score,
                                     streak: currentStreak ?? center.stats?.currentStreak ?? 0)
    }

    // MARK: - Load

    /// Open the target: today's from the center's answer (resume included),
    /// an earlier one through an idempotent `/start` with its own side.
    public func load() async { await load(forceRefresh: false) }

    private func load(forceRefresh: Bool) async {
        // The app's under-13 stop (a reminder or a link can still open the
        // game): the under-13 copy, and nothing sent.
        guard !center.isAgeBlocked else {
            isUnderThirteen = true
            stage = .blocked(message: DailyDebateFailure.under13Fallback)
            return
        }
        stage = .loading
        failure = nil
        switch target {
        case .today, .todayOverEarlier:
            if forceRefresh || center.today == nil || center.failure != nil { await center.refresh() }
            guard !isStopped else { return }
            guard let today = center.today else {
                failure = center.failure
                stage = .failed(message: center.failure?.userMessage ?? DailyDebateCopy.loadFailed)
                return
            }
            open(today, offerEarlier: target == .today)
        case .earlier(let number, let side):
            await start(number: number, side: side)
        }
    }

    func open(_ today: DailyDebateToday, offerEarlier: Bool = true) {
        guard today.enabled else {
            stage = .blocked(message: DailyDebateFailure.disabled.userMessage)
            return
        }
        puzzle = today.puzzle
        if let attempt = today.attempt {
            adopt(attempt)
            return
        }
        guard today.puzzle != nil else {
            stage = .blocked(message: today.message ?? DailyDebateCopy.comeBackTomorrow)
            return
        }
        if !today.available {
            if today.reason == "restarting" {
                // A deploy: back in seconds, so Retry, not a dead end.
                stage = .failed(message: today.message ?? DailyDebateCopy.restarting)
            } else {
                stage = .blocked(message: today.message ?? DailyDebateCopy.restingFallback)
            }
        } else if offerEarlier, let earlier = today.openAttempt {
            // Picking a side would close the earlier debate for good (and
            // break its streak): offer to finish it first (API.md §3.3).
            stage = .finishFirst(earlier, todayNumber: today.canStart ? today.puzzle?.number : nil)
        } else if today.canStart {
            stage = .pickSide
        } else {
            stage = .blocked(message: DailyDebateCopy.comeBackTomorrow)
        }
    }

    /// Take an attempt from the server and land on the right screen.
    func adopt(_ attempt: DailyDebateAttempt) {
        guard !isStopped else { return }
        self.attempt = attempt
        failure = nil
        center.didUpdate(attempt: attempt, epoch: epoch)
        switch attempt.status {
        case .complete:
            stage = .result
        case .inProgress:
            if let round = attempt.nextRound {
                draft = center.store.draft(puzzle: attempt.puzzleNumber, round: round)
            }
            stage = .debating
        case .closed:
            failure = .closed(attempt: nil)
            stage = .blocked(message: DailyDebateFailure.closed(attempt: nil).userMessage)
        }
    }

    // MARK: - Pick a side

    /// "Finish #N" on the Finish-first screen: resume the earlier debate
    /// through an idempotent `/start` with its own side.
    public func finishEarlier() async {
        guard case .finishFirst(let earlier, _) = stage, !isStarting else { return }
        puzzle = nil
        stage = .loading
        await start(number: earlier.puzzleNumber, side: earlier.side)
    }

    /// "Finish #N" on a screen that says today's can't be played (resting,
    /// full, come back tomorrow): the same request as `finishEarlier()`.
    func finishOpenAttempt() async {
        guard let earlier = center.today?.openAttempt, !isStarting else { return }
        puzzle = nil
        stage = .loading
        await start(number: earlier.puzzleNumber, side: earlier.side)
    }

    /// "Play #today" on the Finish-first screen: on to For or Against.
    public func playTodayInstead() {
        guard case .finishFirst(_, let todayNumber) = stage, todayNumber != nil else { return }
        stage = .pickSide
    }

    public func choose(_ side: DailyDebateSide) async {
        guard let number = puzzle?.number, !isStarting else { return }
        await start(number: number, side: side)
    }

    private func start(number: Int, side: DailyDebateSide) async {
        guard !isStopped else { return }
        // Set before the first suspension, so a second tap sees it.
        isStarting = true
        defer { isStarting = false }
        await run { await self.performStart(number: number, side: side) }
    }

    private func performStart(number: Int, side: DailyDebateSide) async {
        do {
            let sid = try center.sessionId()
            let result = try await center.api.startDailyDebate(sessionId: sid, puzzleNumber: number, side: side,
                                                               timeZone: center.timeZone())
            guard !isStopped else { return }
            if let puzzle = result.puzzle { self.puzzle = puzzle }
            adopt(result.attempt)
            if !result.closedPuzzles.isEmpty { Task { await center.refresh() } }
        } catch let failure as DailyDebateFailure {
            guard !isStopped else { return }
            handleStartFailure(failure)
        } catch {
            guard !isStopped else { return }
            stage = .failed(message: DailyDebateCopy.loadFailed)
        }
    }

    private func handleStartFailure(_ failure: DailyDebateFailure) {
        self.failure = failure
        switch failure {
        case .notLive, .closed:
            stage = .blocked(message: failure.userMessage)
            Task { await center.refresh() }
        case .disabled:
            stage = .blocked(message: failure.userMessage)
            // Switched off since the last /today: hide the card and the
            // entry now, not at the next foreground.
            center.didSeeDisabled(epoch: epoch)
        case .resting, .dailyLimit, .consentRequired, .roundLimit, .invalidRequest, .noAttempt:
            stage = .blocked(message: failure.userMessage)
        case .outOfOrder, .inFlight, .restarting, .busy, .rateLimited, .transport:
            stage = .failed(message: failure.userMessage)
        }
    }

    /// A start failed after it may have reached the server, which then keeps
    /// the side it was sent with.
    var mayHaveStarted: Bool {
        guard case .failed = stage, case .transport(let error)? = failure else { return false }
        switch error {
        case .timeout, .connectionLost, .server, .decoding, .invalidModelOutput, .unknown: return true
        default: return false
        }
    }

    /// Try again: today's answer is fetched afresh (a deploy that said
    /// "restarting" a moment ago is likely over).
    public func retryLoad() async { await load(forceRefresh: true) }

    // MARK: - Rounds

    /// Send the draft as the open round's argument. A timeout, a double send
    /// or a deploy resends the same round by itself (the server answers a
    /// finished round with its stored result); anything else keeps the draft
    /// and offers Retry.
    public func send() async {
        guard canSend, !isStopped, let attempt, let round = attempt.nextRound else { return }
        // One session id for the whole send, resends and resync included:
        // never re-read, so nothing of this send can go out under an ID
        // minted after it started (Delete my data).
        let sid: String
        do { sid = try center.sessionId() } catch {
            sendError = DailyDebateCopy.loadFailed
            return
        }
        let argument = trimmedDraft
        isSending = true
        isSlow = false
        sendError = nil
        failure = nil
        notice = nil
        pendingArgument = argument
        let slowTask = Task { [slowAfter, sleep] in
            await sleep(slowAfter)
            guard !Task.isCancelled else { return }
            self.isSlow = true
        }
        defer {
            slowTask.cancel()
            isSending = false
            isSlow = false
            pendingArgument = nil
        }
        await run {
            await self.submit(argument, round: round, puzzleNumber: attempt.puzzleNumber, sessionId: sid)
        }
    }

    /// The round's POST, with its automatic resends; drops out at once if
    /// the game is stopped meanwhile.
    private func submit(_ argument: String, round: Int, puzzleNumber: Int, sessionId sid: String) async {
        var resends = 0
        while true {
            do {
                let outcome = try await center.api.submitDailyDebateRound(
                    sessionId: sid, puzzleNumber: puzzleNumber, round: round, argument: argument,
                    timeZone: center.timeZone())
                guard !isStopped else { return }
                apply(outcome, round: round)
                return
            } catch let failure as DailyDebateFailure {
                guard !isStopped else { return }
                if let wait = failure.autoRetryWait, resends < autoResends {
                    resends += 1
                    await sleep(.seconds(wait))
                    guard !isStopped, !Task.isCancelled else { return }
                    continue
                }
                await handleRoundFailure(failure, round: round, sessionId: sid)
                return
            } catch {
                guard !isStopped else { return }
                sendError = DailyDebateCopy.loadFailed
                return
            }
        }
    }

    public func retrySend() async { await send() }

    func apply(_ outcome: DailyDebateRoundOutcome, round: Int) {
        guard !isStopped, var attempt else { return }
        switch outcome {
        case .scored(let row, let summary):
            attempt.apply(row, summary: summary)
            self.attempt = attempt
            center.store.clearDraft(puzzle: attempt.puzzleNumber, round: row.round)
            revealedRound = row.round
            if let streak = summary.currentStreak { currentStreak = streak }
            if let best = summary.bestStreak { bestStreak = best }
            setDraftQuietly(attempt.nextRound.map { center.store.draft(puzzle: attempt.puzzleNumber, round: $0) } ?? "")
            center.didUpdate(attempt: attempt, epoch: epoch)
            if attempt.status == .complete {
                // The card's tiles and the stats (played, average, streak).
                Task { await center.refresh() }
            }
        case .crisis(let message, _):
            crisisMessage = message
            clearDraft(round: round)
        case .under13(let message, _):
            // Founder decision D9: the server has deleted this debate's
            // messages; the app's under-13 stop comes up, it forgets the
            // debate's drafts and transcript here too, and shows the
            // server's under-13 copy in place of the debate.
            setDraftQuietly("")
            attempt.rounds = []
            self.attempt = attempt
            center.didSeeUnderThirteen(puzzleNumber: attempt.puzzleNumber)
            notice = nil
            crisisMessage = nil
            isUnderThirteen = true
            stage = .blocked(message: message)
        }
    }

    private func handleRoundFailure(_ failure: DailyDebateFailure, round: Int, sessionId: String) async {
        self.failure = failure
        switch failure {
        case .outOfOrder, .noAttempt:
            // Out of step (another device tab, a resend that already landed):
            // take the server's attempt again, idempotently, under the
            // send's own session id.
            await resync(sessionId: sessionId)
        case .closed:
            attempt?.status = .closed
            stage = .blocked(message: failure.userMessage)
        case .roundLimit(let message):
            notice = message
            inputLocked = true
        case .disabled:
            stage = .blocked(message: failure.userMessage)
            center.didSeeDisabled(epoch: epoch)
        default:
            sendError = failure.userMessage
        }
    }

    /// Fetch the attempt again through `/start` (idempotent: it never
    /// changes the side or starts anything new).
    private func resync(sessionId: String) async {
        guard !isStopped, !Task.isCancelled, let attempt else { return }
        do {
            let result = try await center.api.startDailyDebate(
                sessionId: sessionId, puzzleNumber: attempt.puzzleNumber, side: attempt.side,
                timeZone: center.timeZone())
            guard !isStopped else { return }
            if let puzzle = result.puzzle { self.puzzle = puzzle }
            adopt(result.attempt)
        } catch let failure as DailyDebateFailure {
            guard !isStopped else { return }
            self.failure = failure
            sendError = failure.userMessage
        } catch {
            guard !isStopped else { return }
            sendError = DailyDebateCopy.loadFailed
        }
    }

    private func clearDraft(round: Int) {
        if let number = attempt?.puzzleNumber { center.store.clearDraft(puzzle: number, round: round) }
        setDraftQuietly("")
    }

    /// Put `text` in the field (it is saved as the open round's draft, which
    /// is what it already is).
    private func setDraftQuietly(_ text: String) {
        draft = text
    }

    // MARK: - Screens

    public func showResult() {
        guard attempt?.status == .complete else { return }
        stage = .result
    }

    public func showTranscript() {
        guard attempt != nil else { return }
        stage = .debating
    }

    public func dismissNotice() { notice = nil }

    /// A tap on Share or Copy (an anonymous daily total).
    public func noteShared() { center.noteShared() }
}
