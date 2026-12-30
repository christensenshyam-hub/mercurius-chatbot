import CoreGraphics
import CurriculumFeature
import DesignSystem
import Testing
@testable import AppFeature

/// How a lesson's window comes up on white: which curtain, and where its two
/// circles are at any moment.
@Suite("The lesson's curtain")
struct LessonCurtainTests {
    private static let disc = CGRect(x: 116, y: 436, width: 68, height: 68)

    @Test("A tap on the path opens a circle from its disc; anything without a place fades")
    func kinds() {
        func kind(_ look: BrandLook = .white, isUp: Bool = false, from origin: CGRect? = Self.disc, still: Bool = false) -> LessonCurtain.Kind? {
            LessonCurtain.kind(look: look, isUp: isUp, origin: origin, isStill: still)
        }
        #expect(kind() == .circle(center: CGPoint(x: 150, y: 470)))
        #expect(kind(from: nil) == .fade, "a reminder, a link, Home, Ask")
        #expect(kind(still: true) == .fade, "Reduce Motion, VoiceOver")
        #expect(kind(isUp: true) == nil, "the next lesson takes the open one's place")
        #expect(kind(.night) == nil && kind(.night, from: nil) == nil, "the system's slide")
    }

    @Test("The circle reaches every corner, from wherever the disc is")
    func radius() {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 1194, height: 834)] {
            let corners = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height),
                           CGPoint(x: size.width, y: size.height)]
            for center in corners + [CGPoint(x: 150, y: 470), CGPoint(x: size.width / 2, y: size.height / 2)] {
                let radius = LessonCurtain.radius(from: center, in: size)
                let farthest = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
                #expect(abs(radius - farthest) < 0.001)
            }
        }
    }

    @Test("The lesson shows through a hole that never outgrows the circle, and at 0.62 seconds nothing is left")
    func circles() {
        var last = (circle: 0.0, hole: 0.0)
        for hundredth in 0...80 {
            let t = Double(hundredth) / 100
            let circle = LessonCurtain.circle(t), hole = LessonCurtain.hole(t)
            #expect(hole <= circle, "at \(t)")
            #expect(circle >= last.circle && hole >= last.hole)
            last = (circle, hole)
        }
        #expect(LessonCurtain.circle(0) == 0 && LessonCurtain.hole(0.15) == 0)
        #expect(LessonCurtain.circle(0.42) == 1 && LessonCurtain.hole(0.62) == 1)
        #expect(LessonCurtain.fade(0) == 1 && LessonCurtain.fade(0.2) == 0)
        #expect(LessonCurtain.length(.fade) == 0.2 && LessonCurtain.length(.circle(center: .zero)) == 0.62)
        #expect(LessonCurtain.length(.circle(center: .zero)) < LessonCurtain.limit)
    }

    @Test("The player's ring grows by what was finished since the lesson opened, and Basics has none")
    @MainActor
    func unitShare() throws {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let unit = MercuriusCurriculum.units[0]
        progress.markCompleted(unit.lessons[0].id)
        let share = try #require(AppShellView.unitShare(for: unit.lessons[1], in: unit, progress: progress))
        #expect(share() == UnitShare(before: 1, done: 1, total: unit.lessons.count))
        progress.markCompleted(unit.lessons[1].id)
        #expect(share() == UnitShare(before: 1, done: 2, total: unit.lessons.count))

        let basics = BasicsCurriculum.units[0]
        #expect(AppShellView.unitShare(for: basics.lessons[0], in: basics, progress: progress) == nil)
        #expect(AppShellView.unitShare(for: unit.lessons[0], in: nil, progress: progress) == nil)
    }

    @Test("The path's motion waits under a lesson and under a unit test")
    @MainActor
    func coversPath() {
        let unit = MercuriusCurriculum.units[0]
        #expect(AppShellView.coversPath(lesson: unit.lessons[0], unitTest: nil))
        #expect(AppShellView.coversPath(lesson: nil, unitTest: unit))
        #expect(!AppShellView.coversPath(lesson: nil, unitTest: nil))
    }
}
