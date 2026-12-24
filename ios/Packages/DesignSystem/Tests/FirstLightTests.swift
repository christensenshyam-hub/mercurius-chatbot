import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

/// Where everything is on a phone of this size, as `FirstLightView` lays it
/// out.
private func stage(_ width: CGFloat = 390, _ height: CGFloat = 844, header: CGFloat? = 114) -> FirstLightStage {
    let standing = min(width / 390, height / 760, 1.35) * 243
    let stand = CGPoint(x: width / 2, y: height * 0.55)
    return FirstLightStage(size: CGSize(width: width, height: height), stand: stand, height: standing,
                           dot: CGRect(x: stand.x + standing * 0.2, y: stand.y + standing * 0.11, width: standing * 0.035, height: standing * 0.035),
                           header: header.map { .init(soles: CGPoint(x: width / 2, y: 70 + $0), visible: $0) })
}

private let phones = [stage(375, 667, header: 64), stage(), stage(440, 956), stage(1024, 1366), stage(1194, 834), stage(1366, 1024),
                      stage(375, 667, header: nil)]
private let steps = stride(from: 0.0, through: 5.8, by: 1.0 / 120)

@Suite("First Light, frame by frame")
struct FirstLightSceneTests {
    @Test("Merc comes from the spark's own spot, 15 points tall, and stands at 243", arguments: [stage()])
    func sizes(_ stage: FirstLightStage) throws {
        #expect(FirstLight.merc(0.45, stage) == nil)
        let first = try #require(FirstLight.merc(0.461, stage))
        #expect(abs(first.visible - 15) < 1)
        #expect(hypot(first.x - Double(stage.sunrise.x), first.y - Double(stage.sunrise.y)) < 4)
        let near = try #require(FirstLight.merc(1.88, stage))
        #expect(abs(near.visible - 248) < 4)
        let landed = try #require(FirstLight.merc(2.55, stage))
        #expect(abs(landed.visible - 243) < 1)
        #expect(abs(landed.feet - Double(stage.stand.y)) < 0.5)
        #expect(landed.x == Double(stage.stand.x))
    }

    @Test("The sun is on the screen", arguments: phones)
    func sun(_ stage: FirstLightStage) {
        #expect(stage.sunrise.y < stage.size.height - 10 && stage.sunrise.x > 0)
        #expect(stage.planet.center.y - stage.planet.radius < stage.size.height)
    }

    @Test("Nothing jumps: not him, not his size, not the spark", arguments: phones)
    func continuous(_ stage: FirstLightStage) {
        let s = Double(stage.scale)
        var last: FirstLightFrame?
        for t in steps where t <= FirstLight.duration(stage) {
            let frame = FirstLight.frame(t, stage)
            if let a = last?.merc, let b = frame.merc {
                #expect(hypot(a.x - b.x, a.feet - b.feet) < 16 * s, "\(t)")
                #expect(abs(a.height - b.height) < 9 * s, "\(t)")
                #expect(abs(a.spin - b.spin) < 6, "\(t)")
                #expect(abs(a.rig.rightArm.fore - b.rig.rightArm.fore) < 22, "\(t)")
            }
            if let a = last?.spark, let b = frame.spark {
                #expect(hypot(a.x - b.x, a.y - b.y) < 24 * s, "\(t)")
            }
            last = frame
        }
    }

    @Test("The spark goes round him: never over his face, the letters or Skip", arguments: phones)
    func clear(_ stage: FirstLightStage) {
        let s = Double(stage.scale)
        let skip = CGRect(x: stage.size.width - 72, y: 0, width: 72, height: stage.size.height > 800 ? 106 : 66)
        let letters = CGRect(x: stage.stand.x - 104 * s, y: stage.dot.maxY + 2, width: 208 * s, height: 40 * s)
        for t in steps where t < FirstLight.Cue.dotted {
            let frame = FirstLight.frame(t, stage)
            guard let spark = frame.spark else { continue }
            let p = CGPoint(x: spark.x, y: spark.y)
            #expect(!skip.insetBy(dx: -spark.size / 2, dy: -spark.size / 2).contains(p), "\(t)")
            #expect(CGRect(origin: .zero, size: stage.size).contains(p), "\(t)")
            if t > 2.6, t < FirstLight.Cue.dotted - 0.02 { #expect(!letters.contains(p), "\(t)") }
            if let merc = frame.merc {
                let face = merc.point(CGPoint(x: 80, y: 60))
                #expect(hypot(face.x - p.x, face.y - p.y) > 27 * merc.height / 180, "\(t)")
                #expect(!skip.contains(CGPoint(x: merc.x, y: merc.feet - merc.visible)), "\(t)")
            }
        }
    }

    @Test("In his hand it hangs just over the palm, wherever the wrist goes", arguments: phones)
    func inHand(_ stage: FirstLightStage) throws {
        for t in stride(from: FirstLight.Cue.inHand, to: 3.28, by: 0.02) {
            let merc = try #require(FirstLight.merc(t, stage)), p = FirstLight.place(t, stage)
            let hand = merc.point(merc.rig.rightArm.hand), unit = merc.height / 180
            #expect(p.y < hand.y - 14 * unit && p.y > hand.y - 40 * unit, "\(t)")
            #expect(abs(p.x - hand.x) < 14 * unit, "\(t)")
        }
    }

    @Test("It lands on the dot, and the dot is there from then on", arguments: phones)
    func dot(_ stage: FirstLightStage) {
        let p = FirstLight.place(FirstLight.Cue.dotted, stage)
        #expect(hypot(p.x - stage.dot.midX, p.y - stage.dot.midY) < 0.5)
        #expect(FirstLight.frame(FirstLight.Cue.dotted - 0.01, stage).dot == 0)
        #expect(FirstLight.frame(FirstLight.Cue.dotted, stage).dot == 1)
        #expect(FirstLight.frame(FirstLight.Cue.dotted, stage).spark == nil)
    }

    @Test("One wink, at 2.79")
    func wink() {
        let shut = steps.filter { (FirstLight.merc($0, stage())?.rig.wink ?? 0) > 0.5 }
        #expect(shut.contains { abs($0 - 2.79) < 0.01 })
        #expect((shut.last ?? 0) - (shut.first ?? 0) < 0.3)
    }

    /// The screen under it shows him from the next frame on.
    @MainActor
    @Test("His last frame is his first one in the header", arguments: [64, 80, 96, 114] as [CGFloat])
    func handoff(_ visible: CGFloat) throws {
        let stage = stage(header: visible)
        let frame = FirstLight.frame(FirstLight.Cue.end, stage), last = try #require(frame.merc)
        #expect(frame.sky == 0 && frame.wordmark == 0 && frame.tagline == 0 && frame.dot == 0 && frame.spark == nil)
        let now: TimeInterval = 1000.9
        let motion = MercMotion(clock: MercClock(now: { now }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }))
        let art = MercSpec.artHeight(visible: visible)
        let next = try #require(MercPerformer().frame(motion.state, sway: motion.sway, map: .inline(size: art), now: now,
                                                      reduceMotion: false, lowPower: false).figure)
        #expect(abs(last.height - next.height) < 0.01)
        #expect(abs(last.feet - Double(70 + visible)) < 0.5)
        let a = last.rig, b = next.rig
        #expect(abs(a.crouch - b.crouch) < 0.5 && abs(a.head - b.head) < 1 && abs(a.lean - b.lean) < 0.6)
        #expect(abs(a.wingLeft - b.wingLeft) < 2 && abs(a.wingRight - b.wingRight) < 2)
        #expect(abs(a.look.width - b.look.width) < 0.6 && abs(a.look.height - b.look.height) < 0.6)
        #expect(abs(a.rightArm.fore - b.rightArm.fore) < 2 && abs(a.rightArm.upper - b.rightArm.upper) < 2)
        #expect(a.leftLeg == b.leftLeg && a.rightLeg == b.rightLeg && a.shadowOpacity == b.shadowOpacity)
        #expect(abs(a.smile - b.smile) < 0.05 && a.happy == b.happy && a.wink == 0 && last.spin == 0)
    }

    @Test("The question comes up only once his feet are clear of it")
    func questionWaits() {
        for stage in phones {
            guard let header = stage.header else { continue }
            for t in stride(from: 5.15, through: 5.8, by: 1.0 / 60) {
                let frame = FirstLight.frame(t, stage)
                // The heading starts 24 pt under his soles.
                if let merc = frame.merc, merc.feet > Double(header.soles.y) + 24 { #expect(frame.sky > 0.9, "\(t)") }
            }
        }
    }

    @Test("Without a place in the header he fades with the night, and nothing is left")
    func dissolve() {
        let last = FirstLight.frame(FirstLight.duration(stage(header: nil)), stage(header: nil))
        #expect(last.sky == 0 && last.merc?.opacity == 0)
    }
}

@Suite("First Light, start to end")
@MainActor
struct FirstLightRunTests {
    private final class Time { var now: TimeInterval = 50 }

    @Test("The clock starts with the first frame that is drawn")
    func clock() {
        let time = Time()
        let run = FirstLightRun(clock: MercClock(now: { time.now }, sleep: { _ in }))
        time.now = 53
        #expect(run.time(of: 5.8) == 0)
        time.now = 54
        #expect(run.time(of: 5.8) == 1)
        time.now = 99
        #expect(run.time(of: 5.8) == 5.8)
    }

    @Test("It ends once, whatever comes after", arguments: [FirstLightRun.End.played, .skipped, .interrupted])
    func once(_ first: FirstLightRun.End) {
        var ends: [FirstLightRun.End] = []
        let run = FirstLightRun { ends.append($0) }
        #expect(run.isPlaying)
        run.finish(first)
        run.finish(.played)
        run.finish(.skipped)
        #expect(ends == [first] && run.end == first && !run.isPlaying)
        // The frames that were still to come show nothing of it.
        #expect(run.time(of: 5.8) == 5.8)
    }
}

@Suite("The wordmark's dot")
struct FirstLightWordmarkTests {
    @Test("The dot is its own piece, over the i and nothing else", arguments: [34, 43, 58] as [CGFloat])
    func dot(_ size: CGFloat) {
        let mark = FirstLightWordmark(fontSize: size)
        let dot = mark.dot.boundingRect
        #expect(!dot.isEmpty && dot.width < size * 0.3 && abs(dot.width - dot.height) < size * 0.05)
        // Of nine letters the i is the seventh.
        #expect(dot.midX > mark.size.width * 0.6 && dot.midX < mark.size.width * 0.8)
        #expect(!mark.letters.contains(CGPoint(x: dot.midX, y: dot.midY)))
        #expect(mark.letters.contains(CGPoint(x: dot.midX, y: mark.size.height * 0.75)))
    }

    @Test("A line that doesn't fit breaks between sentences")
    func balanced() {
        #expect(FirstLightView.balanced("Get the answer. Check it. Prove you know it.") == "Get the answer. Check it.\nProve you know it.")
        #expect(FirstLightView.balanced("One line") == "One line")
    }
}
