import SwiftUI
import Testing
@testable import DesignSystem

@Suite("Merc in a scene")
struct MercActingTests {
    /// Every beat, `t` seconds in.
    static func beats(_ t: Double) -> [(String, MercRig)] {
        typealias A = MercActing
        return [("stand", A.stand(t)), ("talking", A.stand(t).talking(t)), ("looking", A.stand(t).looking(1, -1)),
                ("dropIn", A.dropIn(t)), ("land", A.land(t)), ("wave", A.wave(t))]
    }

    private static let times = stride(from: 0.0, to: 4, by: 1.0 / 60).map { $0 }

    /// How far two rigs are apart where it shows: his hands, in art points,
    /// and his wings and body in degrees.
    private func distance(_ a: MercRig, _ b: MercRig) -> Double {
        func hand(_ right: Bool) -> Double {
            let p = a.hand(right: right), q = b.hand(right: right)
            return hypot(p.x - q.x, p.y - q.y)
        }
        return max(hand(true), hand(false), abs(a.lean - b.lean), abs(a.head - b.head))
    }

    @Test("The scene draws the shadow and does the squashing, not he")
    func scenes() {
        for t in Self.times {
            for (name, rig) in Self.beats(t) {
                #expect(rig.shadowOpacity == 0 && rig.stretchX == 1 && rig.stretchY == 1, "\(name) at \(t)")
                #expect(rig.mouthOpen >= 0 && rig.mouthOpen <= 1 && rig.eyeOpen > 0.9, "\(name) at \(t)")
            }
        }
    }

    @Test("Within a beat nothing jumps from one frame to the next")
    func steady() {
        for (now, next) in zip(Self.times, Self.times.dropFirst()) {
            for (a, b) in zip(Self.beats(now), Self.beats(next)) { #expect(distance(a.1, b.1) < 6, "\(a.0) at \(now)") }
        }
    }

    /// How he hands over, in the two scenes where it is he who does.
    private static let leaving = [(ToMars.Beat.host, HandoffScreen.kit.stage(.toMars(.full))), (ToLuna.Beat.host, HandoffScreen.kit.stage(.toLuna(.full)))]

    @Test("The throw begins in the wind-up, goes through the release without a break, and ends watching")
    func throwing() {
        for (host, stage) in Self.leaving {
            func rig(_ t: Double) -> MercRig { host.figure(t, stage).rig }
            #expect(distance(rig(host.throwing - 0.0005), rig(host.throwing + 0.0005)) < 1)
            #expect(distance(rig(host.lets - 0.0005), rig(host.lets + 0.0005)) < 3)
            // Let go of high and in front of him, from low and across him.
            let low = rig(host.throwing).hand(), high = rig(host.lets + 0.02).hand()
            #expect(high.y < low.y - 40 && high.x > low.x + 30, "\(low) \(high)")
            #expect(rig(host.lets + 0.3).look.width > 2 && rig(host.lets + 0.3).look.height < 0, "after the spark")
        }
    }

    @Test("The way he goes is the way he looks")
    func sides() {
        for (host, stage) in Self.leaving {
            #expect(host.figure(host.off.lands - 0.02, stage).rig.look.width < -2)
            #expect(host.figure(host.off.lands - 0.02, stage).x < host.figure(host.off.leaves, stage).x - 100)
        }
    }

    @Test("Wings beat in the air, five times a second or more, and only there")
    func wings() {
        func beats(_ rig: (Double) -> MercRig) -> Int {
            let open = Self.times.map { rig($0).wingLeft }, middle = (open.min()! + open.max()!) / 2
            guard open.max()! - open.min()! > 20 else { return 0 }
            return zip(open, open.dropFirst()).filter { $0 < middle && $1 >= middle }.count
        }
        #expect(beats { MercActing.dropIn($0) } >= 20)
        #expect(beats { MercActing.stand($0) } == 0)
        // On his way off the page.
        for (host, stage) in Self.leaving {
            let off = host.off, open = stride(from: off.leaves + 0.06, to: off.lands, by: 1.0 / 120).map { host.figure($0, stage).rig.wingLeft }
            #expect(open.max()! - open.min()! > 20)
        }
    }

    @Test("He talks with an open and a shut mouth; standing it stays shut")
    func mouth() {
        let talk = Self.times.map { MercActing.stand($0).talking($0).mouthOpen }
        #expect(talk.max()! > 0.5 && talk.min()! < 0.2)
        #expect(Self.times.allSatisfy { MercActing.stand($0).mouthOpen == MercRig().mouthOpen })
        // The words' own mouth, when there is one.
        #expect(abs(MercActing.stand(0).talking(0, open: 0.8).mouthOpen - 0.8) < 0.001)
    }

    @Test("A blink shuts his eyes and nothing else")
    func blink() {
        var shut = MercActing.stand(1).blinking(1)
        #expect(shut.eyeOpen < 0.15)
        shut.eyeOpen = MercActing.stand(1).eyeOpen
        #expect(shut == MercActing.stand(1))
    }
}

@Suite("The cast in a scene")
struct CastSceneTests {
    @Test("Every joint goes from one pose to another, and starts and ends there")
    func mix() {
        var to = CastPose()
        (to.crouch, to.air, to.reach, to.point) = (0.8, -1, 1, 0.6)
        (to.land, to.step, to.held) = (1, -1, 0)
        let from = CastPose()
        #expect(CastPose.mix(from, to, 0) == from && CastPose.mix(from, to, 1) == to)
        let half = CastPose.mix(from, to, 0.5)
        #expect(abs(half.crouch - 0.4) < 1e-9 && abs(half.air + 0.5) < 1e-9 && abs(half.reach - 0.5) < 1e-9)
        #expect(abs(half.point - 0.3) < 1e-9 && abs(half.land - 0.5) < 1e-9 && abs(half.step + 0.5) < 1e-9 && abs(half.held - 0.5) < 1e-9)
    }

    @Test("A hand goes with every joint, a little at a time", arguments: [CastMember.mina, .mars, .luna, .sol])
    func smooth(_ member: CastMember) {
        let joints: [WritableKeyPath<CastPose, Double>] = [\.crouch, \.air, \.reach, \.point, \.land, \.step, \.gesture]
        for joint in joints {
            let track = stride(from: -1.0, through: 1, by: 0.02).map { value -> UnitPoint in
                var p = CastPose()
                p[keyPath: joint] = value
                return CastAnchor.hand(member, p)
            }
            for (a, b) in zip(track, track.dropFirst()) { #expect(hypot(a.x - b.x, a.y - b.y) < 0.03, "\(joint)") }
        }
    }
}
