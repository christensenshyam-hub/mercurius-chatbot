import Foundation

/// Merc's way back in: the look of screen 01 of the kit. The host who leaves
/// throws his spark over the top of the page. It comes down again in the
/// middle of it, violet floods out with its rays, and Merc drops in, waves,
/// and takes the violet back.
enum ToMerc: HandoffScene {
    static let timing = HandoffTiming(hold: 8.5, exit: HandoffExit.length, button: Beat.button)

    static let loudest = [Beat.host.throwing, Beat.hits + 0.1, Beat.lands + 0.15, Beat.line + 0.2]

    /// Seconds from the tap.
    enum Beat {
        static let host = HandoffLeaver(
            leap: HandoffLeap(dips: 0.26, leaves: 0.4, lands: 0.88, arc: 140, lean: 9), speaks: 1.06, step: 0.115, quiet: 2.74,
            gathers: 2.6, throwing: 2.96, lets: 3.08, gone: hits, off: HandoffLeap(dips: 3.6, leaves: 3.78, lands: 4.18, arc: 0, lean: 0))
        /// The spark, back again and in the middle of the page.
        static let hits = 4.26
        static let flooded = 4.74
        /// Merc: from over the page, down on his feet.
        static let drops = 4.4
        static let lands = 4.66
        static let title = 4.84
        static let waves = 5.1
        static let line = 5.46
        static let rests = 6.5
        /// Home into him.
        static let drains = 7.0
        static let home = 7.5
        static let button = 7.62
    }

    private typealias C = HandoffCurve

    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        let t = moment.time, s = stage.scale, ground = stage.ground
        var f = HandoffFrame()
        f.page = C.ramp(t, 0.15, 0.45)

        Beat.host.draw(t, stage, &f)
        spark(stage).draw(t, until: Beat.hits + 0.04, &f)
        flood(t, stage, &f)

        if t >= Beat.drops {
            let merc = merc(t, stage)
            f.arriver = merc
            let air = max(Double(ground.y) - merc.feet, 0) / merc.height
            f.arriverShadow = .init(x: merc.x, y: Double(ground.y), width: merc.height * 0.45 * (merc.scaleX + 0.25) / 1.25,
                                    opacity: (1 - min(air, 1)) * C.part(t, Beat.lands - 0.05, Beat.lands + 0.02))
            f.closes(C.part(t, Beat.home - 0.02, Beat.home + 0.5), at: heart(merc), radius: merc.height * 0.22, stage, (0x7A4BF3, 0xFFC83D), isBehind: true)
        }
        f.lands(t - Beat.lands, stage, ring: 0xFFFFFF, dust: 0xDCD2FF, sparks: (0xFFFFFF, 0xFFD36A), force: 0.86)

        // The mode's own name, and what he says.
        f.title = stage.title.lettering.pieces.indices.map { .bounced(t, at: Beat.title + 0.045 * Double($0), $0) }
        f.line = HandoffSpeech(stage.line.lettering, from: Beat.line).starts.map { .said(t, at: $0, from: 14, scale: 0.75) }
        let comes = C.spring(t - Beat.button, beats: 1.9, drag: 9)
        f.button = .init(opacity: C.part(t, Beat.button, Beat.button + 0.08), y: (1 - comes) * 90)

        // In on the throw, a small kick as he lands, a slow drift on the violet.
        let l = t - Beat.lands, kick = C.part(l, 0, 0.025) * exp(-l / 0.12)
        f.camera = .init(x: kick * 3 * sin(l / 0.017) * s, y: kick * 8 * cos(l / 0.021) * s,
                         zoom: 1 + 0.035 * C.pulse(t, Beat.host.gathers, Beat.host.throwing, Beat.host.lets + 0.02, 3.5) + 0.03 * kick
                             + 0.028 * C.pulse(t, 5, 6.8, Beat.drains, Beat.home))
        if let left = moment.left { HandoffExit.apply(left, &f, stage) }
        return f
    }

    // MARK: The spark

    /// Up over the top, a moment out of sight, and down into the middle.
    static func spark(_ stage: HandoffStage) -> HandoffSpark {
        let s = stage.scale, side = HandoffLeaver.side(stage), middle = stage.floodMiddle
        return HandoffSpark(host: Beat.host, stage: stage, to: HandoffSpark.color(.merc)) { hand, u in
            // Thrown and falling: slowest at the top, 190 points over it.
            let top = -190 * s, turns = 0.46
            let y = u < turns ? C.mix(top, hand.y, pow(1 - u / turns, 2)) : C.mix(top, middle.y, pow((u - turns) / (1 - turns), 2))
            // Out to the side and back in.
            return CGPoint(x: C.mix(hand.x, middle.x, C.smooth(u)) + side * 74 * s * sin(.pi * u), y: y)
        }
    }

    // MARK: The violet

    private static func flood(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard t > Beat.hits, t < Beat.home else { return }
        let middle = stage.floodMiddle, far = stage.reach(from: middle) * 1.08
        // Two paler ones run ahead of it, once.
        if t < Beat.flooded {
            for (hex, length) in [(UInt32(0xE5DCFF), 0.31), (0xC3B0FF, 0.39)] {
                f.rings.append(.disc(middle, far * C.out(C.part(t, Beat.hits, Beat.hits + length)), hex, 1))
            }
        }
        let area: HandoffFrame.Flood.Area
        if t < Beat.drains {
            area = .circle(middle, far * C.out(C.part(t, Beat.hits, Beat.flooded)))
        } else {
            let heart = heart(merc(t, stage))
            area = .circle(heart, stage.reach(from: heart) * 1.04 * C.drain(t, Beat.drains, Beat.home))
        }
        f.flood = .init(host: .merc, area: area, middle: middle, radius: stage.floodRadius,
                        rays: C.ramp(t, Beat.hits, Beat.hits + 0.5), turn: t * 10)
    }

    // MARK: Merc

    /// Where the violet goes: behind his toga, over the belt.
    static func heart(_ merc: HandoffFrame.Figure) -> CGPoint { merc.point(.init(x: 0.5, y: 0.7)) }

    static func merc(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let l = t - Beat.lands, s = stage.scale
        var f = stage.arriverStand
        if l < 0 { f.feet = C.mix(-40 * s, f.feet, C.fall(C.part(t, Beat.drops, Beat.lands))) }
        var tall = l < 0 ? 1.22 : C.keys(l, .init(0, 1.22), .init(0.055, 0.72, C.out), .init(0.13, 0.74), .init(0.3, 1.12, C.out), .init(0.45, 0.98), .init(0.6, 1))
        tall *= 1 + 0.009 * sin(t * 3.8) * C.ramp(l, 0.5, 0.9)
        // He takes a breath as the violet comes in, and it lifts him.
        tall *= C.keys(t, .init(Beat.drains - 0.08, 1), .init(Beat.drains + 0.1, 0.96), .init(Beat.home - 0.03, 0.935), .init(Beat.home + 0.08, 1.07, C.out), .init(Beat.home + 0.26, 0.985), .init(Beat.home + 0.42, 1))
        f.stretch(tall)

        let word = C.talk(t, HandoffSpeech(stage.line.lettering, from: Beat.line).starts)
        var r = MercActing.stand(t)
        // Down with his arms up, onto bent knees, and up again.
        r = .mix(r, MercActing.land(t), C.out(C.part(l, -0.02, 0.05)) * (1 - C.ramp(l, 0.13, 0.4)))
        r = .mix(r, MercActing.dropIn(t), 1 - C.out(C.part(l, 0, 0.09)))
        // The wings go on for a moment.
        r.wings += C.wobble(l, 20, beats: 3, drag: 6)
        r = .mix(r, MercActing.wave(t), C.pulse(t, Beat.waves - 0.1, Beat.waves + 0.16, Beat.rests, Beat.rests + 0.34))
        r = r.talking(t, C.pulse(t, Beat.line - 0.08, Beat.line, Beat.line + 1.5, Beat.line + 1.8) * 0.6, open: word)
        r.mouthOpen = max(r.mouthOpen, CGFloat(0.9 * word))
        // He looks down at it as it comes in, arms a little out, and then it
        // is his: up on his toes, wings wide.
        let takes = C.pulse(t, Beat.drains - 0.12, Beat.drains + 0.1, Beat.home, Beat.home + 0.12)
        var braces = MercActing.stand(t).looking(0, 0.85)
        braces.crouch += 5
        braces.wings += 12
        braces.rightArm = MercArm(upper: 40, fore: 22, open: 1, depth: .front)
        braces.leftArm = braces.rightArm
        r = .mix(r, braces, takes)
        let glad = C.pulse(t, Beat.home - 0.01, Beat.home + 0.1, Beat.home + 0.3, Beat.home + 0.62)
        r.wings += 24 * glad + C.wobble(t - Beat.home, 14, beats: 3.2, drag: 5)
        r.happy = CGFloat(C.pulse(t, Beat.home + 0.02, Beat.home + 0.12, Beat.home + 0.42, Beat.home + 0.6))
        r.mouthOpen = max(r.mouthOpen, CGFloat(0.6 * glad))
        r.head += C.wobble(t - Beat.home, 5, beats: 2.2, drag: 5)
        r = r.blinking(max(C.blink(t, at: Beat.lands + 0.5, 6.72), C.blinks(t, from: 9.1)))
        r.shadowOpacity = 0
        f.rig = r
        return f
    }
}
