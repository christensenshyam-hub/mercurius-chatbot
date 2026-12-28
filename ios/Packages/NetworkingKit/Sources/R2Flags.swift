import Foundation

/// The R2 fixes switches for passes 6 and 7 (docs/r2-fixes), all on by
/// default. Here, in the lowest package, so ChatFeature, StudyFeature and
/// AppFeature read the same list (same reason as `GamificationFlag`).
///
/// Order: launch argument `-Flag_<name> YES|NO`, then the UserDefaults key
/// `Flag_<name>`, then `defaultValue`. A value that isn't a clear yes or no
/// is ignored.
///
/// None of these turns off the age step, consent or a safety rule:
/// `shortOnboarding` only picks how many screens they take.
public enum R2Flag: String, CaseIterable, Sendable {
    /// "Before I show you: where are you on this?" over an answer already on its way.
    case commitFirst
    /// "Your turn: one like it" is the main button after a card.
    case yourTurnDefault
    /// Achievements for effort instead of message counts (`EffortAchievements`).
    case effortRewards
    /// Study days this week instead of the message streak (`StudyDays`).
    case studyDays
    /// A test date for a subject (`ReviewSchedule`).
    case testDates
    /// Local reminders the student asks for (`ReviewReminderPlanner`).
    case reviewReminders
    /// Two onboarding screens instead of four.
    case shortOnboarding
    /// "Get the answer. Check it. Prove you know it."
    case identityCopy
    /// Basics hidden for 13 to 17.
    case basicsForAdultsOnly
    /// Content-free usage events (`UsageEvent`).
    case usageEvents

    public var defaultValue: Bool { true }

    /// The UserDefaults key, and the launch argument without its dash.
    public var key: String { "Flag_\(rawValue)" }
}

/// One read of every flag. A value, so a screen sees one answer for its life
/// and tests need no shared state.
public struct R2Flags: Equatable, Sendable {
    private var values: [R2Flag: Bool]

    /// The defaults, with any flags set by hand (tests, previews).
    public init(_ overrides: [R2Flag: Bool] = [:]) {
        values = overrides
    }

    public init(arguments: [String], defaults: UserDefaults) {
        var values: [R2Flag: Bool] = [:]
        for flag in R2Flag.allCases {
            if let value = Self.argument(flag, in: arguments) ?? Self.bool(defaults.object(forKey: flag.key)) {
                values[flag] = value
            }
        }
        self.values = values
    }

    /// What this launch says.
    public static var launch: R2Flags {
        R2Flags(arguments: ProcessInfo.processInfo.arguments, defaults: .standard)
    }

    public func isOn(_ flag: R2Flag) -> Bool { values[flag] ?? flag.defaultValue }

    /// The last `-Flag_<name> YES|NO` wins.
    static func argument(_ flag: R2Flag, in arguments: [String]) -> Bool? {
        var found: Bool?
        for (index, argument) in arguments.enumerated()
        where argument == "-\(flag.key)" && index + 1 < arguments.count {
            found = bool(arguments[index + 1]) ?? found
        }
        return found
    }

    static func bool(_ value: Any?) -> Bool? {
        if let text = value as? String {
            switch text.uppercased() {
            case "YES", "TRUE", "1": return true
            case "NO", "FALSE", "0": return false
            default: return nil
            }
        }
        return value as? Bool
    }
}
