import Foundation
import Observation

/// Persists the reminder preferences: the daily streak reminder (on/off +
/// time-of-day), the weekly nudges, and the Daily Debate reminder (on/off +
/// its own time). The actual scheduling lives in
/// `EngagementFeature.NotificationScheduler`; this is just the stored state,
/// kept in infra so both the Progress hub and the app shell can read it.
/// `@Observable` so the toggles/time picker stay in sync.
@MainActor
@Observable
public final class ReminderStore {
    /// The daily streak reminder.
    public var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Key.enabled) }
    }
    /// The weekly nudges (Wednesday + Sunday). Off until the student turns
    /// them on (Home's card, onboarding's "Your path", or the Progress hub).
    /// A missing key reads as off, so no install — including one upgraded
    /// from before the nudges existed — gets them without choosing them.
    public var weeklyEnabled: Bool {
        didSet { defaults.set(weeklyEnabled, forKey: Key.weeklyEnabled) }
    }
    /// Hour (0–23) the reminder fires.
    public var hour: Int {
        didSet { defaults.set(hour, forKey: Key.hour) }
    }
    /// Minute (0–59) the reminder fires.
    public var minute: Int {
        didSet { defaults.set(minute, forKey: Key.minute) }
    }
    /// The Daily Debate reminder: one a day while today's debate is still
    /// open. Off until the student says yes (the result screen's ask after
    /// their first finished debate, or the Progress hub's switch). A missing
    /// key reads as off.
    public var debateEnabled: Bool {
        didSet { defaults.set(debateEnabled, forKey: Key.debateEnabled) }
    }
    /// Hour (0–23) the Daily Debate reminder fires. Its own time, apart
    /// from the streak reminder's.
    public var debateHour: Int {
        didSet { defaults.set(debateHour, forKey: Key.debateHour) }
    }
    /// Minute (0–59) the Daily Debate reminder fires.
    public var debateMinute: Int {
        didSet { defaults.set(debateMinute, forKey: Key.debateMinute) }
    }

    /// The Daily Debate reminder's time until the student picks one: 5:00 PM,
    /// after school.
    public static let defaultDebateHour = 17
    public static let defaultDebateMinute = 0

    @ObservationIgnored private let defaults: UserDefaults
    private enum Key {
        static let enabled = "engagement.reminder.enabled"
        static let weeklyEnabled = "engagement.reminder.weeklyEnabled"
        static let hour = "engagement.reminder.hour"
        static let minute = "engagement.reminder.minute"
        static let debateEnabled = "engagement.reminder.debateEnabled"
        static let debateHour = "engagement.reminder.debateHour"
        static let debateMinute = "engagement.reminder.debateMinute"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.enabled = defaults.bool(forKey: Key.enabled)
        self.weeklyEnabled = defaults.bool(forKey: Key.weeklyEnabled)
        // Default to 6:00 PM if the user has never set a time.
        if defaults.object(forKey: Key.hour) != nil {
            self.hour = defaults.integer(forKey: Key.hour)
            self.minute = defaults.integer(forKey: Key.minute)
        } else {
            self.hour = 18
            self.minute = 0
        }
        self.debateEnabled = defaults.bool(forKey: Key.debateEnabled)
        if defaults.object(forKey: Key.debateHour) != nil {
            self.debateHour = defaults.integer(forKey: Key.debateHour)
            self.debateMinute = defaults.integer(forKey: Key.debateMinute)
        } else {
            self.debateHour = Self.defaultDebateHour
            self.debateMinute = Self.defaultDebateMinute
        }
    }
}
