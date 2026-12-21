import Foundation
import NetworkingKit

/// A time of day for the Daily Debate reminder.
public struct DailyDebateReminderTime: Equatable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }
}

/// The host's side of the result screen's reminder ask. The reminders live in
/// EngagementFeature, which this module can't import (features depend on
/// infra only), so the composition root wires these to `ReminderEnabler` and
/// `ReminderStore`. Without them (`DailyDebateCenter.reminderHooks == nil`,
/// e.g. the Mac until its debate screens land) no ask shows.
@MainActor
public struct DailyDebateReminderHooks {
    /// The Daily Debate reminder is already on.
    public var isOn: @MainActor () -> Bool
    /// The system has said no to notifications for Mercurius (iOS never asks
    /// again after that, so the ask would only fail).
    public var isDenied: @MainActor () async -> Bool
    /// The time the picker starts at (the stored one, else the default).
    public var initialTime: @MainActor () -> DailyDebateReminderTime
    /// Ask for permission and, if granted, turn the reminder on at `time`.
    /// Returns whether permission was granted.
    public var enable: @MainActor (DailyDebateReminderTime) async -> Bool

    public init(isOn: @escaping @MainActor () -> Bool,
                isDenied: @escaping @MainActor () async -> Bool,
                initialTime: @escaping @MainActor () -> DailyDebateReminderTime,
                enable: @escaping @MainActor (DailyDebateReminderTime) async -> Bool) {
        self.isOn = isOn
        self.isDenied = isDenied
        self.initialTime = initialTime
        self.enable = enable
    }
}

/// What today means for the Daily Debate reminder. A pure function of the
/// same inputs as the Home card, so the reminder and the card never disagree.
public enum DailyDebateReminderDay: Equatable, Sendable {
    /// Not known yet: the center isn't active (the launch hasn't reached
    /// `activate(true)`, or this is a network-free UI test) or no answer,
    /// live or cached, has arrived. Reminders already planned (and today's
    /// delivered one) are left as they are until it is known. Consent
    /// withdrawal doesn't come through here: it cancels every reminder.
    case unknown
    /// No reminders at all: the feature is off, or its launch day hasn't
    /// come.
    case off
    /// Today's debate can still be played: today's reminder may fire.
    case open
    /// Nothing left to play today (done, closed, or the game is resting):
    /// today's reminder is dropped; later days keep theirs.
    case skipToday

    /// - Parameters:
    ///   - localDay: today on the device ("2026-12-20"), compared with the
    ///     answer's `day`: a cached answer from an earlier day says nothing
    ///     about today, so today stays open until a fresh one lands.
    ///   - liveIsCurrent: `live` arrived this process and its puzzle hasn't
    ///     rolled over yet. Then its content is trusted even when its `day`
    ///     differs from the device's (the server fell back to New York for an
    ///     unknown zone, or the device clock is off): the date check applies
    ///     only to an answer that may be out of date.
    public static func resolve(isActive: Bool, live: DailyDebateToday?, cached: DailyDebateToday?,
                               failure: DailyDebateFailure?, localDay: String,
                               liveIsCurrent: Bool = false) -> DailyDebateReminderDay {
        guard isActive else { return .unknown }
        if failure == .disabled { return .off }
        guard let source = live ?? cached else { return .unknown }
        guard source.enabled, source.reason != "not_started" else { return .off }
        let current = live != nil && liveIsCurrent
        if !current, let day = source.day, day != localDay { return .open }
        switch DailyDebateCard.content(for: source) {
        case .played, .comeBackTomorrow, .resting:
            return .skipToday
        case .hidden:
            return .off
        case .loading, .unplayed, .finishEarlier, .inProgress, .restarting, .failed:
            return .open
        }
    }

    /// "2026-12-20" for `date` in `timeZone` (the zone the app sends the
    /// server, so it matches the answer's `day`).
    public static func dayKey(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}

/// Whether the result screen asks about the reminder.
public enum DailyDebateReminderOffer {
    /// Only on a finished debate's result (so only after the first one),
    /// only once (`DailyDebateStore.reminderOfferAnswered`), never while the
    /// reminder is already on, and only where the host wired the reminders.
    /// The system's own "no" is checked separately (it is async).
    public static func shows(hooked: Bool, complete: Bool, answered: Bool, reminderOn: Bool) -> Bool {
        hooked && complete && !answered && !reminderOn
    }
}

extension DailyDebateCenter {
    /// Today, for the reminder planner (`.off` hides every reminder,
    /// `.unknown` leaves them as they are). `.off` while the app's 7-day
    /// under-13 block holds (founder decision D9): no "today's debate is
    /// open" reminder for a device Daily Debate is shut on. Reading
    /// `isAgeBlocked` makes recording the block an observed change, so the
    /// host's `onChange(of: reminderDay)` clears the reminders at once.
    public var reminderDay: DailyDebateReminderDay {
        reminderDay(localDay: DailyDebateReminderDay.dayKey(Date()))
    }

    func reminderDay(localDay: String) -> DailyDebateReminderDay {
        if isAgeBlocked { return .off }
        return DailyDebateReminderDay.resolve(isActive: isActive, live: today, cached: store.cachedToday,
                                       failure: failure, localDay: localDay,
                                       liveIsCurrent: (secondsUntilNext() ?? 0) > 0)
    }

    /// When the puzzle in this process's live answer gives way to the next
    /// one (the server's own rollover, counted on the monotonic clock). Nil
    /// without a live answer. A device whose zone the server couldn't use
    /// rolls over at a different hour than its own midnight, so today's
    /// reminder may fall in the next puzzle even after this one is played.
    public var nextPuzzleDate: Date? {
        secondsUntilNext().map { Date().addingTimeInterval(TimeInterval($0)) }
    }

    /// The Daily Debate reminder was turned on outside the result screen's
    /// ask (the Progress hub's switch): tallies `notification_opted_in`
    /// like an accepted ask, and the ask isn't shown after that.
    public func noteReminderTurnedOn() {
        reminderOfferAnswered = true
        noteReminderOptIn()
    }
}
