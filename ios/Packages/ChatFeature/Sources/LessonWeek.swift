import SwiftUI

// MARK: - What the host hands the complete screen

/// This week's count after the completion, for the lesson-complete screen's
/// week row, on the Mac's card and the iPhone's sheet. The host passes it
/// (ChatFeature can't see the curriculum's weekly plan): `MacShellView` on
/// the Mac, `AppShellView` on the iPhone and iPad; nil hides the row
/// (Basics has no weekly goal).
public struct NightLessonWeek: Equatable, Sendable {
    /// Lessons first completed this week, this one included when it counts.
    public let done: Int
    public let goal: Int
    /// This lesson's completion is one of `done` (first completed this week),
    /// so the ring lights one more arc as the card arrives.
    public let includesThisLesson: Bool

    public init(done: Int, goal: Int, includesThisLesson: Bool) {
        self.done = done
        self.goal = goal
        self.includesThisLesson = includesThisLesson
    }

    /// The count the ring starts from.
    var before: Int { includesThisLesson ? max(done - 1, 0) : done }
}

private struct NightLessonWeekKey: EnvironmentKey {
    static let defaultValue: NightLessonWeek? = nil
}

public extension EnvironmentValues {
    /// The lesson-complete screen's week row: this week's count after the
    /// completion (`MacShellView`, `AppShellView`). The name is the Mac's,
    /// where the row started.
    var nightLessonWeek: NightLessonWeek? {
        get { self[NightLessonWeekKey.self] }
        set { self[NightLessonWeekKey.self] = newValue }
    }
}

// MARK: - The words (pure, tested)

/// The week row's two lines, the same on the Mac's card and the iPhone's
/// sheet: true at any hour (no "call it a night").
enum LessonWeekCopy {
    static func weekHeadline(done: Int, goal: Int) -> String {
        done > goal ? "\(done) this week" : "\(done) of \(goal) this week"
    }

    /// The stopping cue.
    static func weekDetail(done: Int, goal: Int) -> String {
        let left = goal - done
        if left <= 0 { return "Weekly goal met. Anything more is a bonus." }
        if left == 1 { return "One more meets this week's goal. Or stop here for today." }
        return "\(left) more meet this week's goal. Or stop here for today."
    }

    /// The row's one VoiceOver label: both lines.
    static func accessibilityLabel(_ week: NightLessonWeek) -> String {
        "\(weekHeadline(done: week.done, goal: week.goal)). " + weekDetail(done: week.done, goal: week.goal)
    }
}
