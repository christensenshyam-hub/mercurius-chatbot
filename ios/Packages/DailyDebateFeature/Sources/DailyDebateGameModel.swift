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
    /// A round is on its way to Merc.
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

    /// The text being written for the open round. Kept on the device per
    /// (puzzle, round) and capped at the server's limit.
    public var draft: String = "" {
        didSet {
            if draft.unicodeScalars.count > maxChars { draft = Self.capped(draft, to: maxChars) }
            if let number = attempt?.puzzleNumber, let round = attempt?.nextRound {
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

    init(target: DailyDebateTarget, center: DailyDebateCenter) {
        self.target = target
        self.center = center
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

    /// Merc's opener for the side the student took.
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
        // The 7-day under-13 block (a reminder or a link can still open the
        // game): the under-13 copy, and nothing sent.
        guard !center.isAgeBlocked else {
            stage = .blocked(message: DailyDebateFailure.under13Fallback)
            return
        }
        stage = .loading
        switch target {
        case .today, .todayOverEarlier:
            if forceRefresh || center.today == nil || center.failure != nil { await center.refresh() }
            guard let today = center.today else {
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
        self.attempt = attempt
        center.didUpdate(attempt: attempt)
        switch attempt.status {
        case .complete:
            stage = .result
        case .inProgress:
            if let round = attempt.nextRound {
                draft = center.store.draft(puzzle: attempt.puzzleNumber, round: round)
            }
            stage = .debating
        case .closed:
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
        isStarting = true
        defer { isStarting = false }
        do {
            let sid = try center.sessionId()
            let result = try await center.api.startDailyDebate(sessionId: sid, puzzleNumber: number, side: side,
                                                               timeZone: center.timeZone())
            if let puzzle = result.puzzle { self.puzzle = puzzle }
            adopt(result.attempt)
            if !result.closedPuzzles.isEmpty { Task { await center.refresh() } }
        } catch let failure as DailyDebateFailure {
            handleStartFailure(failure)
        } catch {
            stage = .failed(message: DailyDebateCopy.loadFailed)
        }
    }

    private func handleStartFailure(_ failure: DailyDebateFailure) {
        switch failure {
        case .notLive, .closed:
            stage = .blocked(message: failure.userMessage)
            Task { await center.refresh() }
        case .disabled:
            stage = .blocked(message: failure.userMessage)
            // Switched off since the last /today: hide the card and the
            // entry now, not at the next foreground.
            center.didSeeDisabled()
        case .resting, .dailyLimit, .consentRequired, .roundLimit, .invalidRequest, .noAttempt:
            stage = .blocked(message: failure.userMessage)
        case .outOfOrder, .inFlight, .restarting, .busy, .rateLimited, .transport:
            stage = .failed(message: failure.userMessage)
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
        guard canSend, let attempt, let round = attempt.nextRound else { return }
        let argument = trimmedDraft
        isSending = true
        isSlow = false
        sendError = nil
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
        var resends = 0
        while true {
            do {
                let sid = try center.sessionId()
                let outcome = try await center.api.submitDailyDebateRound(
                    sessionId: sid, puzzleNumber: attempt.puzzleNumber, round: round, argument: argument,
                    timeZone: center.timeZone())
                apply(outcome, round: round)
                return
            } catch let failure as DailyDebateFailure {
                if let wait = failure.autoRetryWait, resends < autoResends {
                    resends += 1
                    await sleep(.seconds(wait))
                    continue
                }
                await handleRoundFailure(failure, round: round)
                return
            } catch {
                sendError = DailyDebateCopy.loadFailed
                return
            }
        }
    }

    public func retrySend() async { await send() }

    func apply(_ outcome: DailyDebateRoundOutcome, round: Int) {
        guard var attempt else { return }
        switch outcome {
        case .scored(let row, let summary):
            attempt.apply(row, summary: summary)
            self.attempt = attempt
            center.store.clearDraft(puzzle: attempt.puzzleNumber, round: row.round)
            revealedRound = row.round
            if let streak = summary.currentStreak { currentStreak = streak }
            if let best = summary.bestStreak { bestStreak = best }
            setDraftQuietly(attempt.nextRound.map { center.store.draft(puzzle: attempt.puzzleNumber, round: $0) } ?? "")
            center.didUpdate(attempt: attempt)
            if attempt.status == .complete {
                // The card's tiles and the stats (played, average, streak).
                Task { await center.refresh() }
            }
        case .crisis(let message, _):
            crisisMessage = message
            clearDraft(round: round)
        case .under13(let message, _):
            // Founder decision D9: the server has deleted this debate's
            // messages; the app sets its 7-day age block, forgets the
            // debate's drafts and transcript here too, and shows the
            // server's under-13 copy in place of the debate.
            setDraftQuietly("")
            attempt.rounds = []
            self.attempt = attempt
            center.didSeeUnderThirteen(puzzleNumber: attempt.puzzleNumber)
            notice = nil
            crisisMessage = nil
            stage = .blocked(message: message)
        }
    }

    private func handleRoundFailure(_ failure: DailyDebateFailure, round: Int) async {
        switch failure {
        case .outOfOrder, .noAttempt:
            // Out of step (another device tab, a resend that already landed):
            // take the server's attempt again, idempotently.
            await resync()
        case .closed:
            attempt?.status = .closed
            stage = .blocked(message: failure.userMessage)
        case .roundLimit(let message):
            notice = message
            inputLocked = true
        case .disabled:
            stage = .blocked(message: failure.userMessage)
            center.didSeeDisabled()
        default:
            sendError = failure.userMessage
        }
    }

    /// Fetch the attempt again through `/start` (idempotent: it never
    /// changes the side or starts anything new).
    private func resync() async {
        guard let attempt else { return }
        do {
            let result = try await center.api.startDailyDebate(
                sessionId: try center.sessionId(), puzzleNumber: attempt.puzzleNumber, side: attempt.side,
                timeZone: center.timeZone())
            if let puzzle = result.puzzle { self.puzzle = puzzle }
            adopt(result.attempt)
        } catch let failure as DailyDebateFailure {
            sendError = failure.userMessage
        } catch {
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
