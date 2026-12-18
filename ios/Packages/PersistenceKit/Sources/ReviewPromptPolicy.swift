import Foundation

/// When Mercurius may ask for an App Store review: pure rules, no storage and
/// no UI, so every case is a unit test (`ReviewPromptPolicyTests`).
/// `ReviewPromptStore` feeds it the facts; the shell asks through SwiftUI's
/// `requestReview` environment action, which sends nothing anywhere and
/// lets the system decide whether the sheet actually shows.
///
/// The ask is polite:
/// - only after a genuine success — a lesson finished for the first time
///   that brings the student to at least `minimumCompletedLessons`;
/// - at most once per app version;
/// - never during the first session (the launch the app was first opened);
/// - never on a launch that already asked about reminders (the system
///   notification prompt, or Home's reminder offer card);
/// - never mid-lesson: the shell waits until the lesson or unit check
///   has closed before it asks.
///
/// Two steps, because the success and the ask happen at different times:
/// `isEarned` runs at the success (while the lesson is still open), and
/// `decide` runs when the shell is about to ask, with everything that may
/// have changed in between (a reminder card that came up as the lesson
/// closed, a lesson that opened again).
public enum ReviewPromptPolicy {
    /// The fewest finished lessons before the first ask: one or two lessons
    /// is still trying the app out.
    public static let minimumCompletedLessons = 3

    /// The facts at the moment of the ask.
    public struct Context: Equatable, Sendable {
        /// Lessons finished on this device (first completions only).
        public var completedLessons: Int
        /// The running app's version (`CFBundleShortVersionString`); nil
        /// when it can't be read — then the once-per-version rule can't be
        /// kept, so there's no ask.
        public var appVersion: String?
        /// The version the last ask was made in, if any.
        public var lastAskedVersion: String?
        /// This launch is the one the app was first opened on.
        public var isFirstSession: Bool
        /// This launch already asked about reminders.
        public var reminderAskedThisLaunch: Bool
        /// A lesson or unit check covers the screen, or is about to.
        public var inLesson: Bool

        public init(
            completedLessons: Int,
            appVersion: String?,
            lastAskedVersion: String?,
            isFirstSession: Bool,
            reminderAskedThisLaunch: Bool,
            inLesson: Bool
        ) {
            self.completedLessons = completedLessons
            self.appVersion = appVersion
            self.lastAskedVersion = lastAskedVersion
            self.isFirstSession = isFirstSession
            self.reminderAskedThisLaunch = reminderAskedThisLaunch
            self.inLesson = inLesson
        }
    }

    /// Why there's no ask, for tests and for reading the code.
    public enum Reason: Equatable, Sendable {
        case tooFewLessons
        case unknownVersion
        case alreadyAskedThisVersion
        case firstSession
        case reminderAskedThisLaunch
        case midLesson
    }

    public enum Decision: Equatable, Sendable {
        case ask
        case skip(Reason)
    }

    /// At the success: whether this first completion earns an ask later in
    /// the launch. Only the facts that can't change before the ask matter
    /// here; `decide` checks the rest when it's time.
    public static func isEarned(
        completedLessons: Int,
        appVersion: String?,
        lastAskedVersion: String?
    ) -> Bool {
        completedLessons >= minimumCompletedLessons
            && appVersion != nil
            && appVersion != lastAskedVersion
    }

    /// When the shell is about to ask: every rule.
    public static func decide(_ context: Context) -> Decision {
        guard context.completedLessons >= minimumCompletedLessons else { return .skip(.tooFewLessons) }
        guard let version = context.appVersion, !version.isEmpty else { return .skip(.unknownVersion) }
        guard version != context.lastAskedVersion else { return .skip(.alreadyAskedThisVersion) }
        guard !context.isFirstSession else { return .skip(.firstSession) }
        guard !context.reminderAskedThisLaunch else { return .skip(.reminderAskedThisLaunch) }
        guard !context.inLesson else { return .skip(.midLesson) }
        return .ask
    }
}

/// What this launch has done, for `ReviewPromptPolicy`. In memory only: a
/// new launch starts clean.
@MainActor
public enum ReviewPromptLaunch {
    /// Names this launch, so the store can tell the launch that first opened
    /// the app from every later one.
    public nonisolated static let id = UUID()

    /// The app asked about reminders on this launch.
    public private(set) static var reminderAsked = false

    /// The system notification prompt or a reminder offer was shown.
    public static func noteReminderAsk() {
        reminderAsked = true
    }

    #if DEBUG
    /// Tests only.
    public static func resetForTesting() {
        reminderAsked = false
    }
    #endif
}
