import Foundation
import NetworkingKit
import Observation

/// The one place that sends usage events (docs/r2-fixes/EVENTS.md): counts of
/// what gets used, with nothing that says whose they are. Everything else
/// only calls `report`.
///
/// Nothing is recorded, let alone sent, without the flag, a current
/// agreement, an age range of 13 or over, and the student's own switch
/// (`UsageEventPolicy`).
@MainActor
@Observable
public final class UsageEventReporter {
    private enum Key {
        static let off = "usageEvents.off"
        /// Weeks (see `week(of:)`): when this install first agreed, and the
        /// last one it was counted as active in. The only dates kept.
        static let firstWeek = "usageEvents.firstWeek"
        static let lastWeek = "usageEvents.lastWeek"
    }

    @ObservationIgnored private let flagOn: Bool
    @ObservationIgnored private let sender: UsageEventSending
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let band: @MainActor () -> AgeBand?
    @ObservationIgnored private let consented: @MainActor () -> Bool
    @ObservationIgnored private let now: () -> Date
    /// How long an event waits for others before the batch goes.
    @ObservationIgnored private let delay: Duration

    @ObservationIgnored private(set) var queue = UsageEventQueue()
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var isSending = false
    /// The week whose `activeWeek` waits in the queue or is on its way.
    @ObservationIgnored private var weekOnItsWay: Int?
    /// Goes up at every erase: a batch from before puts nothing back.
    @ObservationIgnored private var generation = 0

    /// The student's switch. On until they turn it off.
    public private(set) var isSwitchedOn: Bool

    init(flagOn: Bool, sender: UsageEventSending, defaults: UserDefaults,
         band: @escaping @MainActor () -> AgeBand?, consented: @escaping @MainActor () -> Bool,
         now: @escaping () -> Date = Date.init, delay: Duration = .seconds(10)) {
        self.flagOn = flagOn
        self.sender = sender
        self.defaults = defaults
        self.band = band
        self.consented = consented
        self.now = now
        self.delay = delay
        self.isSwitchedOn = !defaults.bool(forKey: Key.off)
    }

    /// This student's app could send events, so Settings explains them and
    /// shows the switch.
    public var isOffered: Bool { flagOn && (ageBand == .teen || ageBand == .adult) }

    private var ageBand: UsageEventPolicy.AgeBand {
        switch band() {
        case .under13: return .under13
        case .teen13to17: return .teen
        case .adult18plus: return .adult
        case nil: return .unknown
        }
    }

    private var policy: UsageEventPolicy {
        UsageEventPolicy(flagOn: flagOn, consented: consented(), ageBand: ageBand, switchedOn: isSwitchedOn)
    }

    // MARK: - What the app says

    /// The student just agreed. A first run is a new install's first open.
    public func agreed(isFirstRun: Bool) {
        guard isFirstRun, policy.allows, defaults.object(forKey: Key.firstWeek) == nil,
              defaults.object(forKey: Key.lastWeek) == nil else { return }
        defaults.set(week, forKey: Key.firstWeek)
        report(.firstOpen)
        report(.onboardingStep(.agreed))
    }

    public func finishedOnboarding() { report(.onboardingStep(.finished)) }

    public func report(_ event: UsageEvent) {
        let policy = policy
        guard policy.allows else { return clear() }
        if Self.countsAsActive(event), let since = weeksSinceFirst() {
            queue.record(.activeWeek(since: since), policy: policy)
            weekOnItsWay = week
        }
        queue.record(event, policy: policy)
        guard flushTask == nil else { return }
        flushTask = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flushTask = nil
            await self?.flush()
        }
    }

    public func setOn(_ isOn: Bool) {
        isSwitchedOn = isOn
        defaults.set(!isOn, forKey: Key.off)
        if !isOn { clear() }
    }

    /// Send what waits now (the app is going to the background).
    public func flush() async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        while let batch = queue.nextBatch(policy: policy) {
            let sentIn = generation
            let delivery = await sender.sendEvents(batch)
            guard sentIn == generation else { return }
            switch delivery {
            case .done:
                if batch.events.contains(where: { $0.name == .activeWeek }), let week = weekOnItsWay {
                    defaults.set(week, forKey: Key.lastWeek)
                    weekOnItsWay = nil
                }
            case .notStored:
                // The next event, or the next time the app is left, tries again.
                return queue.restore(batch, policy: policy)
            }
        }
    }

    /// Whatever waits is dropped: the switch went off, or the stop came up.
    func clear() {
        queue.clear()
        weekOnItsWay = nil
        flushTask?.cancel()
        flushTask = nil
        generation += 1
    }

    /// "Delete my data": the queue and both dates. The switch stays as the
    /// student left it.
    func erase() {
        clear()
        defaults.removeObject(forKey: Key.firstWeek)
        defaults.removeObject(forKey: Key.lastWeek)
    }

    // MARK: - Weeks

    private var week: Int { Self.week(of: now()) }

    /// Weeks counted from Monday 29 December 1969, UTC, so every install's
    /// weeks turn over together.
    static func week(of date: Date) -> Int {
        let day = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        return Int((Double(day + 3) / 7).rounded(.down))
    }

    private static func countsAsActive(_ event: UsageEvent) -> Bool {
        [.questionSent, .practiceFinished, .reviewDone].contains(event.name)
    }

    /// Nil: this week is counted already.
    private func weeksSinceFirst() -> UsageEvent.WeeksSince? {
        guard weekOnItsWay != week, defaults.object(forKey: Key.lastWeek) as? Int != week else { return nil }
        guard let first = defaults.object(forKey: Key.firstWeek) as? Int else { return .beforeEvents }
        return UsageEvent.WeeksSince(weeks: week - first)
    }
}
