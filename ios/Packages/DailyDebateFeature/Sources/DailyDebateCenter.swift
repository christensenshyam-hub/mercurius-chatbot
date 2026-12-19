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
    /// Bumped by `reset()`, so a load that was in flight under the old
    /// identity can't write its answer back.
    @ObservationIgnored private var generation = 0

    /// A foreground refetches when the last answer is older than this.
    static let staleAfter: Duration = .seconds(60)

    public init(api: DailyDebating,
                store: DailyDebateStore,
                sessionId: @escaping @MainActor () throws -> String,
                timeZone: @escaping @MainActor () -> String = { TimeZone.current.identifier },
                clock: ContinuousClock = ContinuousClock()) {
        self.api = api
        self.store = store
        self.sessionId = sessionId
        self.timeZone = timeZone
        self.clock = clock
    }

    // MARK: - What to show

    /// The Home card / entry state.
    public var card: DailyDebateCard {
        guard isActive else { return .hidden }
        return DailyDebateCard.resolve(live: today, cached: store.cachedToday, loading: isLoading,
                                       failure: failure)
    }

    /// Whether any entry point shows (the card is hidden while the server
    /// says off).
    public var isVisible: Bool { card.isVisible }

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
        isActive = active
        if active {
            await refresh()
        } else {
            rolloverTask?.cancel()
        }
    }

    /// The app came to the foreground: a new "viewed" may count, and a stale
    /// answer (or one past midnight) is fetched again.
    public func foreground() async {
        viewedThisForeground = false
        guard isActive else { return }
        let stale = fetchedAt.map { clock.now - $0 > Self.staleAfter } ?? true
        let rolledOver = secondsUntilNext() == 0
        if stale || rolledOver || failure != nil { await refresh() }
    }

    /// Fetch `/today`. Keeps the last good answer on failure. A call while a
    /// fetch is already on its way waits for that one (so a game opened
    /// during the first load sees its answer) instead of sending another.
    public func refresh() async {
        guard isActive else { return }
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
    func didUpdate(attempt: DailyDebateAttempt) {
        guard var current = today, current.puzzle?.number == attempt.puzzleNumber else { return }
        current.attempt = attempt
        today = current
        store.save(current)
    }

    /// Anonymous daily totals: `viewed` once per foreground while the card
    /// shows. Fire and forget.
    public func noteCardShown() {
        guard isActive, isVisible, !viewedThisForeground else { return }
        viewedThisForeground = true
        tally(.viewed)
    }

    /// A tap on Share or Copy.
    func noteShared() { tally(.shared) }

    private func tally(_ event: DailyDebateTallyEvent) {
        let api = api
        let zone = timeZone()
        Task.detached { await api.tallyDailyDebate(event, timeZone: zone) }
    }

    // MARK: - Delete my data

    /// "Delete my data & start over": forget everything on the device. The
    /// server rows go with the session (`DELETE /api/session`). The next load
    /// runs under the new identity.
    public func reset() {
        generation += 1
        rolloverTask?.cancel()
        inFlight = nil
        today = nil
        failure = nil
        fetchedAt = nil
        isLoading = false
        viewedThisForeground = false
        store.reset()
    }

    /// A game for `target`.
    public func makeGame(_ target: DailyDebateTarget) -> DailyDebateGameModel {
        DailyDebateGameModel(target: target, center: self)
    }
}
