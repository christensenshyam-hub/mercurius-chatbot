import SwiftUI
import DesignSystem

/// The shape of a course, as the Progress hub's course row needs it: units
/// in order, each with its lesson ids. The app builds it from the curriculum
/// (EngagementFeature can't see it; see `CourseProgressSource`).
public struct CourseOutline: Equatable, Sendable {
    public struct Unit: Equatable, Sendable {
        /// The id mastery is recorded under ("unit_3", "basics_2").
        public let id: String
        /// "Unit 3": the number the path shows.
        public let number: Int
        /// The unit's lessons, in order.
        public let lessonIds: [String]

        public init(id: String, number: Int, lessonIds: [String]) {
            self.id = id
            self.number = number
            self.lessonIds = lessonIds
        }
    }

    /// Which certificate finishing the course earns.
    public let kind: CertificateKind
    /// The course's name on the row: "Deep dive", "Basics".
    public let name: String
    public let units: [Unit]

    public init(kind: CertificateKind, name: String, units: [Unit]) {
        self.kind = kind
        self.name = name
        self.units = units
    }

    /// Only the Deep dive has unit checks; its certificate is all of them
    /// passed. AI Basics' certificate is every lesson finished.
    public var hasUnitChecks: Bool { kind == .deepDive }

    public var lessonIds: [String] { units.flatMap(\.lessonIds) }
}

/// What the course row reads: the learner's course and their local progress
/// in it. Values only, so the derivation is pure.
public struct CourseProgressInput: Equatable, Sendable {
    public var course: CourseOutline
    public var completedLessonIds: Set<String>
    public var masteredUnitIds: Set<String>
    /// The learner picked a course (onboarding's cards or the path's
    /// switch). False for "Just chat" students, whose course only defaults
    /// to the Deep dive.
    public var hasChosenCourse: Bool

    public init(
        course: CourseOutline,
        completedLessonIds: Set<String>,
        masteredUnitIds: Set<String>,
        hasChosenCourse: Bool
    ) {
        self.course = course
        self.completedLessonIds = completedLessonIds
        self.masteredUnitIds = masteredUnitIds
        self.hasChosenCourse = hasChosenCourse
    }
}

/// The Progress hub's course row: "12 of 37 lessons", the bar, and the next
/// milestone. Derived only from progress already stored on the device.
public struct CourseProgressSummary: Equatable, Sendable {
    /// The next thing worth reaching.
    public enum Milestone: Equatable, Sendable {
        /// The Deep dive's next unit check, in course order. `lessonsLeft`
        /// is that unit's lessons not finished yet; `earnsCertificate` when
        /// it's the last check standing.
        case unitCheck(unit: Int, lessonsLeft: Int, earnsCertificate: Bool)
        /// AI Basics' certificate: every lesson finished.
        case certificate(lessonsLeft: Int)
        /// The course's certificate is earned.
        case certificateEarned
    }

    public let courseName: String
    /// The certificate the course earns.
    public let kind: CertificateKind
    public let done: Int
    public let total: Int
    public let milestone: Milestone

    public init(courseName: String, kind: CertificateKind, done: Int, total: Int, milestone: Milestone) {
        self.courseName = courseName
        self.kind = kind
        self.done = done
        self.total = total
        self.milestone = milestone
    }

    /// The row for `input`, or nil when it shouldn't show: a course with
    /// no lessons, or a "Just chat" student who hasn't finished one.
    public static func derive(_ input: CourseProgressInput) -> CourseProgressSummary? {
        let course = input.course
        let lessonIds = course.lessonIds
        guard !lessonIds.isEmpty else { return nil }
        // Only this course's lessons count (ids from the other course, or
        // from an older curriculum, never move the bar).
        let done = lessonIds.filter { input.completedLessonIds.contains($0) }.count
        if done == 0 && !input.hasChosenCourse { return nil }
        return CourseProgressSummary(courseName: course.name, kind: course.kind, done: done, total: lessonIds.count,
                                     milestone: milestone(input))
    }

    private static func milestone(_ input: CourseProgressInput) -> Milestone {
        let course = input.course
        if course.hasUnitChecks {
            let open = course.units.filter { !input.masteredUnitIds.contains($0.id) }
            guard let next = open.first else { return .certificateEarned }
            let left = next.lessonIds.filter { !input.completedLessonIds.contains($0) }.count
            return .unitCheck(unit: next.number, lessonsLeft: left, earnsCertificate: open.count == 1)
        }
        let left = course.lessonIds.filter { !input.completedLessonIds.contains($0) }.count
        return left == 0 ? .certificateEarned : .certificate(lessonsLeft: left)
    }

    // MARK: - Copy

    public var isFresh: Bool { done == 0 }

    /// The bar's fill, 0…1.
    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }

    /// "12 of 37 lessons".
    public var countText: String {
        "\(done) of \(total) \(total == 1 ? "lesson" : "lessons")"
    }

    /// "Next: Unit 3 check" / "Next: your AI Basics certificate" /
    /// "Certificate earned".
    public var milestoneTitle: String {
        switch milestone {
        case .unitCheck(let unit, _, _): return "Next: Unit \(unit) check"
        case .certificate: return "Next: your AI Basics certificate"
        case .certificateEarned: return "Certificate earned"
        }
    }

    /// "2 lessons to go" / "Ready when you are · earns your certificate" /
    /// "Every unit check passed".
    public var milestoneDetail: String {
        switch milestone {
        case .unitCheck(_, let left, let earns):
            let base = left == 0 ? "Ready when you are" : Self.lessonsToGo(left)
            return earns ? "\(base) · earns your certificate" : base
        case .certificate(let left):
            return Self.lessonsToGo(left)
        case .certificateEarned:
            return kind == .deepDive ? "Every unit check passed" : "Every lesson finished"
        }
    }

    /// A gentle first step for a learner who picked a course and hasn't
    /// finished a lesson yet; nil otherwise.
    public var startNote: String? {
        isFresh ? "Your first lesson is ready when you are." : nil
    }

    /// VoiceOver reads the row as one: "Deep dive: 12 of 37 lessons done.
    /// Next: Unit 3 check, 2 lessons to go." The detail follows a comma, so
    /// it starts lower-case ("ready when you are"); a fresh learner hears
    /// the start note too, as sighted learners read it.
    public var accessibilityLabel: String {
        var detail = milestoneDetail.replacingOccurrences(of: " · ", with: ", ")
        if let first = detail.first { detail = first.lowercased() + detail.dropFirst() }
        var label = "\(courseName): \(countText) done. \(milestoneTitle), \(detail)."
        if let startNote { label += " \(startNote)" }
        return label
    }

    private static func lessonsToGo(_ count: Int) -> String {
        count == 1 ? "1 lesson to go" : "\(count) lessons to go"
    }
}

/// Where the Progress hub reads the learner's course from. The app injects
/// it at its root (`RootView`), reading the curriculum and the progress and
/// track stores, so every host of the hub (the iPhone shell, the Mac shell,
/// debug previews) gets it without new parameters. Absent, the course row
/// doesn't show.
public struct CourseProgressSource {
    public let read: @MainActor () -> CourseProgressInput?

    public init(read: @escaping @MainActor () -> CourseProgressInput?) {
        self.read = read
    }
}

private struct CourseProgressSourceKey: EnvironmentKey {
    static let defaultValue: CourseProgressSource? = nil
}

public extension EnvironmentValues {
    /// The learner's course for the Progress hub's course row.
    var courseProgressSource: CourseProgressSource? {
        get { self[CourseProgressSourceKey.self] }
        set { self[CourseProgressSourceKey.self] = newValue }
    }
}
