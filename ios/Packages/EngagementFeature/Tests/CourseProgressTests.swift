import Foundation
import Testing
import DesignSystem
@testable import EngagementFeature

/// A Deep-dive-shaped course: three units of 2, 3 and 2 lessons, each with
/// a unit check (`unit_1` … `unit_3`).
private let deepDive = CourseOutline(kind: .deepDive, name: "Deep dive", units: [
    .init(id: "unit_1", number: 1, lessonIds: ["u1_l1", "u1_l2"]),
    .init(id: "unit_2", number: 2, lessonIds: ["u2_l1", "u2_l2", "u2_l3"]),
    .init(id: "unit_3", number: 3, lessonIds: ["u3_l1", "u3_l2"]),
])

/// A Basics-shaped course: two units, no unit checks.
private let basics = CourseOutline(kind: .basics, name: "Basics", units: [
    .init(id: "basics_1", number: 1, lessonIds: ["b1_l1", "b1_l2"]),
    .init(id: "basics_2", number: 2, lessonIds: ["b2_l1"]),
])

private func summary(
    _ course: CourseOutline,
    done: Set<String> = [],
    mastered: Set<String> = [],
    chosen: Bool = true
) -> CourseProgressSummary? {
    CourseProgressSummary.derive(CourseProgressInput(course: course, completedLessonIds: done,
                                                     masteredUnitIds: mastered, hasChosenCourse: chosen))
}

@Suite("Course progress row")
struct CourseProgressTests {
    // MARK: Visibility

    @Test("A Just-chat student with no lessons sees no row")
    func hiddenForJustChat() {
        #expect(summary(deepDive, chosen: false) == nil)
    }

    @Test("A Just-chat student who finished a lesson sees the row")
    func shownOnceJustChatFinishesALesson() {
        let row = summary(deepDive, done: ["u1_l1"], chosen: false)
        #expect(row?.done == 1)
    }

    @Test("A course with no lessons shows no row")
    func hiddenForEmptyCourse() {
        let empty = CourseOutline(kind: .deepDive, name: "Deep dive", units: [])
        #expect(summary(empty) == nil)
    }

    @Test("A student who picked a course and hasn't started gets a gentle start")
    func gentleStart() throws {
        let row = try #require(summary(basics))
        #expect(row.isFresh)
        #expect(row.countText == "0 of 3 lessons")
        #expect(row.fraction == 0)
        #expect(row.startNote == "Your first lesson is ready when you are.")
    }

    // MARK: Counting

    @Test("Only this course's lessons count: other tracks' and orphaned ids are ignored")
    func countsOnlyThisCourse() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1", "u2_l1", "b1_l1", "u9_l9"]))
        #expect(row.done == 2)
        #expect(row.total == 7)
        #expect(row.countText == "2 of 7 lessons")
        #expect(row.startNote == nil)
    }

    @Test("The bar's fill is done over total")
    func fraction() throws {
        let row = try #require(summary(basics, done: ["b1_l1"]))
        #expect(abs(row.fraction - 1.0 / 3.0) < 0.0001)
    }

    // MARK: Deep dive milestones

    @Test("Deep dive: the next milestone is the first unit check not passed, with its lessons to go")
    func deepDiveNextCheck() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1", "u1_l2", "u2_l1"], mastered: ["unit_1"]))
        #expect(row.milestone == .unitCheck(unit: 2, lessonsLeft: 2, earnsCertificate: false))
        #expect(row.milestoneTitle == "Next: Unit 2 check")
        #expect(row.milestoneDetail == "2 lessons to go")
    }

    @Test("Deep dive: one lesson to go reads singular")
    func deepDiveOneLesson() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1"]))
        #expect(row.milestoneDetail == "1 lesson to go")
    }

    @Test("Deep dive: a unit with every lesson done has its check ready")
    func deepDiveCheckReady() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1", "u1_l2"]))
        #expect(row.milestone == .unitCheck(unit: 1, lessonsLeft: 0, earnsCertificate: false))
        #expect(row.milestoneDetail == "Ready when you are")
    }

    @Test("Deep dive: the last check standing earns the certificate")
    func deepDiveLastCheck() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1", "u1_l2", "u2_l1", "u2_l2", "u2_l3", "u3_l1"],
                                       mastered: ["unit_1", "unit_2"]))
        #expect(row.milestone == .unitCheck(unit: 3, lessonsLeft: 1, earnsCertificate: true))
        #expect(row.milestoneDetail == "1 lesson to go · earns your certificate")
    }

    @Test("Deep dive: a later check passed doesn't skip an earlier one")
    func deepDiveCourseOrder() throws {
        let row = try #require(summary(deepDive, done: ["u3_l1", "u3_l2"], mastered: ["unit_3"]))
        #expect(row.milestone == .unitCheck(unit: 1, lessonsLeft: 2, earnsCertificate: false))
    }

    @Test("Deep dive: every check passed is the certificate earned")
    func deepDiveEarned() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1"], mastered: ["unit_1", "unit_2", "unit_3"]))
        #expect(row.milestone == .certificateEarned)
        #expect(row.milestoneTitle == "Certificate earned")
        #expect(row.milestoneDetail == "Every unit check passed")
    }

    // MARK: Basics milestones

    @Test("Basics: the milestone is the certificate, with lessons to go")
    func basicsCertificate() throws {
        let row = try #require(summary(basics, done: ["b1_l1"]))
        #expect(row.milestone == .certificate(lessonsLeft: 2))
        #expect(row.milestoneTitle == "Next: your AI Basics certificate")
        #expect(row.milestoneDetail == "2 lessons to go")
    }

    @Test("Basics: unit mastery never matters; every lesson done is the certificate earned")
    func basicsEarned() throws {
        let row = try #require(summary(basics, done: ["b1_l1", "b1_l2", "b2_l1"]))
        #expect(row.milestone == .certificateEarned)
        #expect(row.milestoneDetail == "Every lesson finished")
        #expect(row.fraction == 1)
    }

    // MARK: VoiceOver

    @Test("VoiceOver reads the row as one sentence pair")
    func accessibilityLabel() throws {
        let row = try #require(summary(deepDive, done: ["u1_l1"]))
        #expect(row.accessibilityLabel == "Deep dive: 1 of 7 lessons done. Next: Unit 1 check, 1 lesson to go.")
        let last = try #require(summary(deepDive, done: ["u3_l1", "u3_l2"], mastered: ["unit_1", "unit_2"]))
        #expect(last.accessibilityLabel
            == "Deep dive: 2 of 7 lessons done. Next: Unit 3 check, ready when you are, earns your certificate.")
        let earned = try #require(summary(basics, done: ["b1_l1", "b1_l2", "b2_l1"]))
        #expect(earned.accessibilityLabel == "Basics: 3 of 3 lessons done. Certificate earned, every lesson finished.")
        let fresh = try #require(summary(basics))
        #expect(fresh.accessibilityLabel == "Basics: 0 of 3 lessons done. Next: your AI Basics certificate, "
            + "3 lessons to go. Your first lesson is ready when you are.")
    }
}
