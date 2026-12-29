import Foundation
import Testing
@testable import DesignSystem

@Suite("The ring and the confetti of a finished lesson")
struct LessonRingTests {
    @Test("A share stays inside its unit")
    func clamps() throws {
        #expect(UnitShare(before: 0, done: 1, total: 0) == nil)
        #expect(UnitShare(before: 0, done: 0, total: -1) == nil)
        for (before, done, total, want) in [(2, 3, 4, [2, 3, 4]), (3, 2, 4, [2, 2, 4]), (-1, 9, 4, [0, 4, 4]), (5, 5, 4, [4, 4, 4])] {
            let share = try #require(UnitShare(before: before, done: done, total: total))
            #expect([share.before, share.done, share.total] == want)
            #expect(share.from >= 0 && share.from <= share.to && share.to <= 1)
        }
    }

    @Test("It says the unit header's words")
    func words() throws {
        let share = try #require(UnitShare(before: 2, done: 3, total: 4))
        #expect(share.line == "3 / 4 lessons")
        #expect(share.spoken == "3 of 4 lessons complete")
        #expect(share.from == 0.5 && share.to == 0.75 && share.hasGrown)
        #expect(try #require(UnitShare(before: 3, done: 3, total: 4)).hasGrown == false)
    }

    @Test("The ring rests on the old share, grows once and ends on the new one")
    func ringGrows() throws {
        let share = try #require(UnitShare(before: 1, done: 2, total: 4))
        #expect(LessonFinish.filled(share, at: 0) == 0.25)
        #expect(LessonFinish.filled(share, at: 0.8) == 0.25)
        #expect(abs(LessonFinish.filled(share, at: 1.2) - 0.375) < 0.0001)
        #expect(LessonFinish.filled(share, at: 1.6) == 0.5)
        #expect(LessonFinish.filled(share, at: 60) == 0.5)
        var last = 0.0
        for step in 0...200 {
            let now = LessonFinish.filled(share, at: Double(step) / 100)
            #expect(now >= last)
            last = now
        }
    }

    @Test("Confetti: nothing before 0.7 s, 46 pieces, faded out and gone at 3.3")
    func confetti() {
        #expect(LessonFinish.confetti(at: 0).isEmpty)
        #expect(LessonFinish.confetti(at: 0.69).isEmpty)
        #expect(LessonFinish.confetti(at: 3.3).isEmpty)
        #expect(LessonFinish.confetti(at: 100).isEmpty)
        let start = LessonFinish.confetti(at: 0.7)
        #expect(start.count == 46)
        #expect(start.allSatisfy { $0.x == 0 && $0.y == 0 && $0.opacity == 1 })
        #expect(Set(start.map(\.color)).count == LessonFinish.colors.count)
        #expect(LessonFinish.confetti(at: 2.6).allSatisfy { $0.opacity == 1 })
        #expect(LessonFinish.confetti(at: 3.0).allSatisfy { abs($0.opacity - 0.5) < 0.0001 })
    }

    @Test("The same time is the same picture, up and to both sides first and then down")
    func confettiFlies() {
        #expect(LessonFinish.confetti(at: 1.4) == LessonFinish.confetti(at: 1.4))
        let early = LessonFinish.confetti(at: 0.9), late = LessonFinish.confetti(at: 3.2)
        #expect(early.allSatisfy { $0.y < 20 })
        #expect(early.contains { $0.x < -20 } && early.contains { $0.x > 20 })
        #expect(late.allSatisfy { $0.y > 300 })
    }

    @Test("Merc stands inside the ring at every size, and the confetti starts at his feet")
    func mercFits() {
        for diameter in [296, 240, 184] as [CGFloat] {
            let soles = LessonFinish.soles(diameter: diameter), height = LessonFinish.mercHeight(diameter: diameter)
            #expect(soles - height > LessonFinish.stroke)
            #expect(soles < diameter - LessonFinish.stroke)
            // His widest, his wings, is well inside the circle at that height.
            #expect(LessonRing.confettiDrop(diameter: diameter) == soles - diameter / 2)
        }
        #expect(abs(LessonRing.confettiDrop(diameter: 296) - 100) < 6)
    }
}
