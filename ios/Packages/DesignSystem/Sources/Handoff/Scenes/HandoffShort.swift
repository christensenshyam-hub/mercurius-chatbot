import Foundation

/// The short handoff, the same for every host: the colour floods the messages
/// from the place where they will stand, they land in it with one squash, and
/// it goes back into them.
///
/// Until the new page is there nobody may know where that is: the colour then
/// comes from the one who leaves, and stays until they can land. If it takes
/// too long the colour goes back without anyone landing: the old page is still
/// there, with whoever had it.
enum HandoffShort {
    static let length = 0.9
    /// The colour is over all of the old page from here on.
    static let covered = 0.25
    /// How long the colour stays for a page that doesn't come.
    static let longestHold = 1.6
    /// They come in from here on, or as soon as the page is ready.
    private static let comes = 0.2

    /// How much longer it is than `length`, for a page that was ready then.
    static func delay(ready: Double) -> Double { max(ready - comes, 0) }

    static func frame(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        typealias C = HandoffCurve
        let tapped = moment.time
        var f = HandoffFrame()
        f.skip = 0
        if let seat = stage.seats.from, stage.script.words.said != nil {
            var host = HandoffFrame.Figure(stage.script.from, on: seat)
            host.rig = MercActing.stand(tapped)
            host.pose = CastPose(time: tapped)
            host.stretch(C.keys(tapped, .init(0, 1), .init(0.07, 0.8), .init(0.16, 1.12, C.out)))
            host.feet -= seat.height * 1.2 * C.into(C.part(tapped, 0.07, 0.24))
            host.opacity = 1 - C.ramp(tapped, 0.16, 0.25)
            f.leaver = host.opacity > 0 ? host : nil
        }
        let middleOfRoom = CGRect(x: stage.room.midX - 40, y: stage.room.midY, width: 80, height: 70)
        let seat = stage.seats.to ?? stage.seats.expected ?? middleOfRoom
        let goal = CGPoint(x: seat.midX, y: seat.midY)
        func flood(from middle: CGPoint, drained: Double) {
            let far = stage.reach(from: middle), radius = far * C.out(C.part(tapped, 0, covered)) * (1 - drained)
            guard radius > 0.5 else { return }
            f.flood = .init(host: stage.script.to, area: .circle(middle, radius), middle: middle, radius: max(far, 1))
        }
        let place = stage.seats.expected ?? stage.seats.from ?? middleOfRoom, origin = CGPoint(x: place.midX, y: place.midY)
        guard let ready = moment.ready else {
            flood(from: origin, drained: 0)
            return f
        }
        // As if the page had been ready from the start.
        let t = tapped - delay(ready: ready)
        if ready >= longestHold {
            flood(from: origin, drained: C.smooth(C.part(t, comes, 0.55)))
            return f
        }
        var host = HandoffFrame.Figure(stage.script.to, on: seat)
        let land = 0.4, height = Double(seat.height)
        host.feet -= height * 1.6 * (1 - C.fall(C.part(t, comes, land)))
        host.stretch(t < land ? 1.16 : C.landing(t - land, from: 1.16, depth: 0.34, beats: 2.6, drag: 9))
        let knees = C.pulse(t, land - 0.02, land + 0.05, land + 0.09, land + 0.3), falls = 1 - C.ramp(t, land, land + 0.14)
        host.rig = MercActing.stand(t)
        host.rig.crouch += 8 * knees
        host.rig.wingLeft += 22 * falls + C.wobble(t - land, 14, beats: 3.4, drag: 8)
        host.rig.wingRight += 22 * falls + C.wobble(t - land, 14, beats: 3.4, drag: 8)
        host.pose = CastPose(time: t)
        host.pose.air = falls
        host.pose.land = 0.7 * knees
        host.pose.hair = C.wobble(t - land, 9, beats: 2.4, drag: 7)
        host.opacity = t < comes ? 0 : 1
        if stage.seats.to == nil { host.opacity *= 1 - C.ramp(t, 0.72, length) }
        f.arriver = host.opacity > 0 ? host : nil

        // Known from the start, their place is where the colour comes from;
        // otherwise it moves there with them.
        let moves = ready == 0 ? 1 : C.smooth(C.part(t, comes, land))
        flood(from: CGPoint(x: C.mix(origin.x, goal.x, moves), y: C.mix(origin.y, goal.y, moves)),
              drained: C.smooth(C.part(t, 0.48, 0.83)))
        // The landing, in small.
        let l = t - land, u = C.out(C.part(l, 0, 0.3))
        if l > 0, l < 0.3 {
            f.behind.append(.ring(CGPoint(x: host.x, y: Double(seat.maxY)), CGSize(width: height * (0.3 + 0.8 * u), height: height * (0.06 + 0.16 * u)),
                                  width: height * 0.05 * (1 - u), 0xFFFFFF, 0.8 * (1 - u)))
            if stage.hasParticles {
                for i in 0..<8 {
                    let a = -Double.pi * (0.08 + 0.84 * Double(i) / 7), r = height * (0.35 + 0.75 * u)
                    f.behind.append(.star(CGPoint(x: host.x + cos(a) * r, y: Double(seat.maxY) - height * 0.1 + sin(a) * r * 0.8), height * 0.1 * (1 - u), turn: Double(i) + l * 5,
                                          WhitePalette.flood[stage.script.to].center, 1))
                }
            }
        }
        return f
    }
}

extension HandoffScene {
    static func short(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame { HandoffShort.frame(moment, stage) }
}
