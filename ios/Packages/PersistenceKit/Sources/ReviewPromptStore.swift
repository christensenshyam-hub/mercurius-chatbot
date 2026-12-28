import Foundation
import Observation

/// Counts completed lessons for the App Store review prompt and remembers
/// which app version last asked. The rules are `ReviewPromptPolicy`'s: at
/// most once per app version, from the 3rd finished lesson, never in the
/// first session, never on a launch that asked about reminders, never
/// mid-lesson.
///
/// Deliberately separate from curriculum progress: "Delete my data" resets
/// progress, but the prompt budget is per device and must not refill. Not
/// wired into any reset path for the same reason. Nothing here leaves the
/// device: `requestReview` collects no data.
///
/// Every call re-reads `UserDefaults` rather than trusting its in-memory
/// copy, so two instances over the same defaults can never both claim the
/// same version's ask.
@MainActor
@Observable
public final class ReviewPromptStore {
    /// Lessons completed on this device since the counter was introduced.
    public private(set) var completedLessons: Int

    /// This launch is the one the app was first opened on.
    public let isFirstSession: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let appVersion: String?
    @ObservationIgnored private let reminderAskedThisLaunch: @MainActor () -> Bool

    enum Key {
        static let completedLessons = "review.completedLessons"
        /// The version an ask was last made in.
        static let lastAskedVersion = "review.lastAskedVersion"
        /// The launch the app was first opened on (`ReviewPromptLaunch.id`).
        static let firstLaunchId = "review.firstLaunchId"
        /// The old per-count budget (3rd and 10th lesson), before the
        /// once-per-version rule. Read only, to carry an ask already made.
        static let legacyPromptedCounts = "review.promptedCounts"
    }

    /// Stands in for the first launch's id on installs that were already in
    /// use before the first-session rule.
    static let legacyFirstLaunch = "legacy"

    /// - Parameters:
    ///   - appVersion: the running version; the bundle's by default.
    ///   - launchId: names this launch; `ReviewPromptLaunch.id` by default.
    ///   - reminderAskedThisLaunch: whether this launch asked about reminders.
    public init(
        defaults: UserDefaults = .standard,
        appVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        launchId: UUID = ReviewPromptLaunch.id,
        reminderAskedThisLaunch: @escaping @MainActor () -> Bool = { ReviewPromptLaunch.reminderAsked }
    ) {
        self.defaults = defaults
        self.appVersion = appVersion
        self.reminderAskedThisLaunch = reminderAskedThisLaunch
        let completed = defaults.integer(forKey: Key.completedLessons)
        self.completedLessons = completed

        // The first launch to see this key claims it. An install that has
        // already finished lessons (or asked) isn't new, whatever its launch.
        let stored = defaults.string(forKey: Key.firstLaunchId)
        if let stored {
            self.isFirstSession = stored == launchId.uuidString
        } else {
            let used = completed > 0 || defaults.array(forKey: Key.legacyPromptedCounts) != nil
            let claim = used ? Self.legacyFirstLaunch : launchId.uuidString
            defaults.set(claim, forKey: Key.firstLaunchId)
            self.isFirstSession = !used
        }
    }

    /// The version the last ask was made in, if any.
    public var lastAskedVersion: String? {
        defaults.string(forKey: Key.lastAskedVersion)
    }

    /// Record one lesson finished for the first time. Returns `true` when it
    /// earns an ask later in this launch (`ReviewPromptPolicy.isEarned`);
    /// the caller then waits until the lesson has closed and calls
    /// `claimAsk(inLesson:)`, which has the final say.
    @discardableResult
    public func recordCompletion() -> Bool {
        let count = defaults.integer(forKey: Key.completedLessons) + 1
        completedLessons = count
        defaults.set(count, forKey: Key.completedLessons)
        return ReviewPromptPolicy.isEarned(
            completedLessons: count, appVersion: appVersion, lastAskedVersion: lastAskedVersion)
    }

    /// The policy's answer for asking right now.
    public func decision(inLesson: Bool) -> ReviewPromptPolicy.Decision {
        ReviewPromptPolicy.decide(.init(
            completedLessons: defaults.integer(forKey: Key.completedLessons),
            appVersion: appVersion,
            lastAskedVersion: lastAskedVersion,
            isFirstSession: isFirstSession,
            reminderAskedThisLaunch: reminderAskedThisLaunch(),
            inLesson: inLesson
        ))
    }

    /// Right before asking: `true` when the policy allows an ask now, and
    /// then this version's ask is used up, so call `requestReview` right
    /// after. `false` leaves the budget untouched.
    public func claimAsk(inLesson: Bool) -> Bool {
        guard decision(inLesson: inLesson) == .ask, let appVersion else { return false }
        defaults.set(appVersion, forKey: Key.lastAskedVersion)
        return true
    }
}
