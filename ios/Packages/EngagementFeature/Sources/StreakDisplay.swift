import Foundation

/// What the streak surfaces (header chip, learning-path bar, Progress hero)
/// show for a streak count. At zero there is no number: a "0" reads as a
/// failure before the student has started, so the flame stands alone with
/// an invitation instead.
struct StreakDisplay: Equatable {
    static let startMessage = "Start your streak today — one lesson does it"
    static let savedTodayMessage = "Today's saved. See you tomorrow."

    let count: Int
    /// The streak was already confirmed today: today's chat or lesson is
    /// done, so the hero stops asking for one.
    let savedToday: Bool

    init(count: Int, savedToday: Bool = false) {
        self.count = max(0, count)
        self.savedToday = savedToday
    }

    var isZero: Bool { count == 0 }

    /// The number to draw next to the flame; `nil` at zero.
    var countText: String? { isZero ? nil : "\(count)" }

    /// The streak sentence for VoiceOver labels.
    var spokenStreak: String {
        isZero ? "\(Self.startMessage)." : "Current streak: \(count) \(count == 1 ? "day" : "days")."
    }

    /// "Best: N days" under the count, while the best beats what shows —
    /// including after a streak ends and the count is back to none.
    func bestLine(best: Int) -> String? {
        guard best > count else { return nil }
        return "Best: \(best) \(best == 1 ? "day" : "days")"
    }

    /// The Progress hero's line under the flame.
    var heroMessage: String {
        if count >= 1 && savedToday { return Self.savedTodayMessage }
        switch count {
        case 0: return Self.startMessage
        case 1: return "You're on the board. Come back tomorrow to keep it going."
        default: return "Keep it alive — one conversation a day."
        }
    }
}
