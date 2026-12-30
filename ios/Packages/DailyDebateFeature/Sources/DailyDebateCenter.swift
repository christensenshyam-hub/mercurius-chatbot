import Foundation
import Observation
import NetworkingKit
import PersistenceKit

/// Daily Debate's one shared state for the app: the server's last `/today`
/// answer, the countdown to the next puzzle, and the card every entry point
/// shows. Owned by the composition root (one per process), read by the Home
/// card, the Curriculum header's entry and the game.
///
/// Nothing talks to the server until the host calls `activate(true)` (the
/// data-use agreement is current). The puzzle number, tiles, score and
/// streak always come from the server; the device's copy
/// (`DailyDebateStore`) only stands in while loading or offline.
@MainActor
@Observable
public final class DailyDebateCenter {
    /// This process's last successful `/today`.
    public private(set) var today: DailyDebateToday?
    public private(set) var isLoading = false
    /// How the last load failed, if it did.
    public private(set) var failure: DailyDebateFailure?
    /// Whether the host allows network calls (consent current, not a UI test).
    public private(set) var isActive = false

    @ObservationIgnored let api: DailyDebating
    /// Where "Report response" goes (nil in tests that don't report).
    @ObservationIgnored let reporting: Reporting?
    @ObservationIgnored let store: DailyDebateStore
    @ObservationIgnored let sessionId: @MainActor () throws -> String
    @ObservationIgnored let timeZone: @MainActor () -> String
    @ObservationIgnored let clock: ContinuousClock
    /// When `today` arrived, on the monotonic clock: the countdown is
    /// `nextInSec` minus the time since, never the device's wall clock.
    @ObservationIgnored private var fetchedAt: ContinuousClock.Instant?
    @ObservationIgnored private var rolloverTask: Task<Void, Never>?
    /// The `/today` fetch on its way, if any.
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var viewedThisForeground = false
    /// The Home card is on screen (it stays mounted while the app is in the
    /// background, so a foreground re-tallies `viewed` from here).
    @ObservationIgnored private var cardOnScreen = false
    /// The same for the Learn AI bar's button. Its own flag: as Home gives way
    /// to the tabs, the card's disappearance can follow the button's arrival.
    @ObservationIgnored private var entryOnScreen = false
    /// Bumped by `reset()`, so a load that was in flight under the old
    /// identity can't write its answer back.
    @ObservationIgnored private var generation = 0
    /// The app's under-13 stop (`AgeLock`), read and set here.
    @ObservationIgnored let ageBlock: DailyDebateAgeBlock
    /// Settings' "Share usage counts" is on. Off, no `tally` goes out.
    @ObservationIgnored private let mayCount: @MainActor () -> Bool
    /// Bumped when this process records the block, so the card and the
    /// entry hide at once (the stop itself is the app's).
    private var ageBlockMark = 0
    /// Bumped by `stopGames()` (Delete my data, consent withdrawn): a game
    /// made before the bump is stopped, so a round or start still on its way
    /// can't resend, resync or land under the next identity.
    @ObservationIgnored private(set) var gameEpoch = 0
    /// The games made so far (weakly), to cancel their requests on a stop.
    @ObservationIgnored private var games: [WeakGame] = []

    private struct WeakGame {
        weak var game: DailyDebateGameModel?
    }

    /// The reminder ask on the result screen, wired by the host (nil: no
    /// ask). See `DailyDebateReminderHooks`.
    @ObservationIgnored public var reminderHooks: DailyDebateReminderHooks?

    /// A foreground refetches when the last answer is older than this.
    static let staleAfter: Duration = .seconds(60)

    public init(api: DailyDebating,
                reporting: Reporting? = nil,
                store: DailyDebateStore,
                sessionId: @escaping @MainActor () throws -> String,
                timeZone: @escaping @MainActor () -> String = { TimeZone.current.identifier },
                clock: ContinuousClock = ContinuousClock(),
                ageBlock: DailyDebateAgeBlock = .none,
                mayCount: @escaping @MainActor () -> Bool = { true }) {
        self.api = api
        self.reporting = reporting
        self.store = store
        self.sessionId = sessionId
        self.timeZone = timeZone
        self.clock = clock
        self.ageBlock = ageBlock
        self.mayCount = mayCount
    }

    #if DEBUG
    /// For the app's own tests, which don't link PersistenceKit: a store in
    /// `defaults`.
    convenience init(api: DailyDebating, defaults: UserDefaults, sessionId: @escaping @MainActor () throws -> String,
                     ageBlock: DailyDebateAgeBlock = .none) {
        self.init(api: api, store: DailyDebateStore(defaults: defaults), sessionId: sessionId, ageBlock: ageBlock)
    }
    #endif

    // MARK: - What to show

    /// The Home card / entry state.
    public var card: DailyDebateCard {
        guard isActive, !isAgeBlocked else { return .hidden }
        return DailyDebateCard.resolve(live: today, cached: store.cachedToday, loading: isLoading,
                                       failure: failure)
    }

    /// Whether any entry point shows (the card is hidden while the server
    /// says off, and while the app's under-13 stop is up).
    public var isVisible: Bool { card.isVisible }

    /// The app's under-13 stop is up: no card, no entry, no
    /// request, and a game opened anyway shows the under-13 copy.
    public var isAgeBlocked: Bool {
        _ = ageBlockMark
        return ageBlock.isActive()
    }

    /// The freshest stats (live, else cached).
    public var stats: DailyDebateStats? { (today ?? store.cachedToday)?.stats }

    /// Seconds to the player's next local midnight, counted down on the
    /// monotonic clock from the server's `nextInSec`. Nil when unknown.
    public func secondsUntilNext(at now: ContinuousClock.Instant? = nil) -> Int? {
        guard let next = today?.nextInSec, let fetchedAt else { return nil }
        let elapsed = (now ?? clock.now) - fetchedAt
        let seconds = Double(next) - Double(elapsed.components.seconds)
            - Double(elapsed.components.attoseconds) / 1e18
        return max(0, Int(seconds.rounded(.up)))
    }

    // MARK: - Lifecycle

    /// The host's say on network use. Turning on loads at once.
    public func activate(_ active: Bool) async {
        guard active != isActive else { return }
        if active {
            isActive = true
            await refresh()
        } else {
            deactivate()
        }
    }

    /// No more network calls, at once (consent withdrawn): a reload that
    /// `reset()` queued finds the center off and does nothing.
    public func deactivate() {
        isActive = false
        rolloverTask?.cancel()
        stopGames()
    }

    /// The app came to the foreground: a new "viewed" may count, and a stale
    /// answer (or one past midnight) is fetched again.
    public func foreground() async {
        viewedThisForeground = false
        guard isActive else { return }
        let stale = fetchedAt.map { clock.now - $0 > Self.staleAfter } ?? true
        let rolledOver = secondsUntilNext() == 0
        if stale || rolledOver || failure != nil { await refresh() }
        // The card stayed on screen through the background: this foreground
        // counts once (API.md §10.10), like a fresh appearance would.
        if cardOnScreen || entryOnScreen { noteCardShown() }
    }

    /// Fetch `/today`. Keeps the last good answer on failure. A call while a
    /// fetch is already on its way waits for that one (so a game opened
    /// during the first load sees its answer) instead of sending another.
    public func refresh() async {
        guard isActive, !isAgeBlocked else { return }
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await self.load() }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// The fetch itself (`refresh` keeps it to one at a time).
    private func load() async {
        let generation = generation
        isLoading = true
        defer { if generation == self.generation { isLoading = false } }
        let sid = try? sessionId()
        do {
            let answer = try await api.dailyDebateToday(sessionId: sid, timeZone: timeZone())
            guard generation == self.generation else { return }
            accept(answer)
        } catch let error as DailyDebateFailure {
            guard generation == self.generation else { return }
            failure = error
            if error == .disabled { today = .disabled; store.save(.disabled) }
        } catch {
            guard generation == self.generation else { return }
            failure = .transport(.unknown(underlying: String(describing: error)))
        }
    }

    func accept(_ answer: DailyDebateToday) {
        today = answer
        failure = nil
        fetchedAt = clock.now
        store.save(answer)
        scheduleRollover()
    }

    /// At the player's midnight, fetch the next puzzle. `Task.sleep` runs on
    /// the continuous clock, so a device-clock change doesn't move it.
    private func scheduleRollover() {
        rolloverTask?.cancel()
        guard let seconds = secondsUntilNext(), seconds > 0, today?.enabled == true else { return }
        rolloverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 1))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: - From the game

    /// The game moved an attempt on (a start, a round): keep the card in step
    /// without waiting for the next `/today`.
    /// A POST answered `404 disabled` (switched off since the last
    /// `/today`): hide the card and the entry now, as `/today` would.
    func didSeeDisabled(epoch: Int) {
        guard epoch == gameEpoch else { return }
        today = .disabled
        failure = nil
        rolloverTask?.cancel()
        store.save(.disabled)
    }

    func didUpdate(attempt: DailyDebateAttempt, epoch: Int) {
        // A game stopped by an erase (or a consent withdrawal) never writes
        // the old identity's attempt into the new one's card or store.
        guard epoch == gameEpoch, var current = today, current.puzzle?.number == attempt.puzzleNumber else { return }
        current.attempt = attempt
        today = current
        store.save(current)
    }

    /// Under 13 found mid-debate (founder decision D9): set the app's
    /// under-13 stop, which hides the card and the entry at once, and forget
    /// what the device holds of that debate's messages (the server has
    /// deleted them: API.md §5.3). The tiles stay, as on the server.
    func didSeeUnderThirteen(puzzleNumber: Int) {
        ageBlock.record()
        ageBlockMark += 1
        rolloverTask?.cancel()
        store.forgetTranscript(puzzle: puzzleNumber)
        if var current = today, var attempt = current.attempt, attempt.puzzleNumber == puzzleNumber {
            attempt.rounds = []
            current.attempt = attempt
            today = current
        }
    }

    /// Anonymous daily totals: `viewed` once per foreground while the card
    /// shows. Fire and forget.
    /// The Home card appeared (`true`) or went (`false`). Appearing counts a
    /// `viewed` for this foreground.
    public func cardVisibilityChanged(_ onScreen: Bool) {
        cardOnScreen = onScreen
        if onScreen { noteCardShown() }
    }

    /// The same for the Learn AI bar's button.
    public func entryVisibilityChanged(_ onScreen: Bool) {
        entryOnScreen = onScreen
        if onScreen { noteCardShown() }
    }

    public func noteCardShown() {
        guard isActive, isVisible, !viewedThisForeground else { return }
        viewedThisForeground = true
        tally(.viewed)
    }

    /// A tap on Share or Copy.
    func noteShared() { tally(.shared) }

    /// The reminder ask was accepted and permission granted.
    func noteReminderOptIn() { tally(.notificationOptedIn) }

    /// Whether the result screen's reminder ask was answered (device only).
    var reminderOfferAnswered: Bool {
        get { store.reminderOfferAnswered }
        set { store.reminderOfferAnswered = newValue }
    }

    private func tally(_ event: DailyDebateTallyEvent) {
        guard mayCount() else { return }
        let api = api
        let zone = timeZone()
        Task.detached { await api.tallyDailyDebate(event, timeZone: zone) }
    }

    // MARK: - Delete my data

    /// "Delete my data & start over": forget everything on the device. The
    /// server rows go with the session (`DELETE /api/session`). While the
    /// center is on (consent kept), today's debate loads again at once under
    /// the new identity, so the card and the entry come back.
    public func reset() {
        stopGames()
        generation += 1
        rolloverTask?.cancel()
        inFlight = nil
        today = nil
        failure = nil
        fetchedAt = nil
        isLoading = false
        viewedThisForeground = false
        store.reset()
        // The generation bump keeps an old-identity answer from landing; the
        // check runs when the task does, so a consent withdrawal right after
        // (`deactivate()`) stops it.
        Task { [weak self] in
            guard let self, self.isActive else { return }
            await self.refresh()
        }
    }

    /// A game for `target`.
    public func makeGame(_ target: DailyDebateTarget) -> DailyDebateGameModel {
        let game = DailyDebateGameModel(target: target, center: self, epoch: gameEpoch)
        games.removeAll { $0.game == nil }
        games.append(WeakGame(game: game))
        return game
    }

    /// Stop every game made so far: its round or start still on its way is
    /// cancelled, and whatever answer still arrives is dropped (no resend,
    /// no resync, nothing written to the card or the store). Settings calls
    /// this before Delete my data reaches the server, as it stops a lesson
    /// reply; `reset()` and `deactivate()` call it too.
    public func stopGames() {
        gameEpoch += 1
        let stopping = games.compactMap(\.game)
        games.removeAll()
        for game in stopping { game.cancelWork() }
    }
}

/// The app's under-13 stop (`AgeLock` in AppFeature), handed in by
/// the composition root: Daily Debate reads it to stay shut, and sets it
/// when the server finds an under-13 player mid-debate.
public struct DailyDebateAgeBlock {
    let isActive: @MainActor () -> Bool
    let record: @MainActor () -> Void

    public init(isActive: @escaping @MainActor () -> Bool, record: @escaping @MainActor () -> Void) {
        self.isActive = isActive
        self.record = record
    }

    /// No block (previews and tests that don't exercise it).
    public static var none: DailyDebateAgeBlock { DailyDebateAgeBlock(isActive: { false }, record: {}) }
}
