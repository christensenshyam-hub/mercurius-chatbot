import Foundation

/// Mars's way in, screens 06 to 12 of the kit. Whoever hosts the chat jumps
/// out of it, says whose turn it is and throws a spark off the top of the
/// page. It comes back as lightning, and Mars comes down on it. The red goes
/// home into his shield.
enum ToMars: HandoffScene {
    static let timing = HandoffTiming(hold: 7.9, exit: HandoffExit.length, button: Beat.button)

    static let loudest = [Beat.host.throwing, Beat.hits + 0.06, Beat.lands + 0.15, Beat.line + 0.2]

    /// Seconds from the tap.
    enum Beat {
        static let host = HandoffLeaver(
            leap: HandoffLeap(dips: 0.26, leaves: 0.4, lands: 0.86, arc: 150, lean: 9), speaks: 1.06, step: 0.12, quiet: 2.55,
            gathers: 2.48, throwing: 2.86, lets: 2.98, gone: gone, off: HandoffLeap(dips: 3.48, leaves: 3.66, lands: 4.04, arc: 0, lean: 0))
        /// Over the top.
        static let gone = 3.37
        /// Lightning, and where it hits.
        static let bolt = 4.025
        static let hits = 4.09
        static let flooded = 4.52
        /// Mars: over the top of the page, and down.
        static let drops = 4.08
        static let lands = 4.21
        static let title = 4.52
        static let line = 5.12
        /// Home into the shield.
        static let drains = 6.66
        static let home = 7.16
        static let button = 7.28
    }

    private typealias C = HandoffCurve

    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        let t = moment.time, s = stage.scale, ground = stage.ground
        var f = HandoffFrame()
        f.page = C.ramp(t, 0.15, 0.45)

        Beat.host.draw(t, stage, &f)
        spark(stage).draw(t, until: Beat.gone + 0.08, &f)

        // The strike.
        if t > Beat.bolt, t < Beat.hits + 0.18 {
            f.behind.append(.bolt(tip: ground, down: C.part(t, Beat.bolt, Beat.hits), scale: Double(ground.y) / 560,
                                  1 - C.part(t, Beat.hits + 0.02, Beat.hits + 0.18)))
        }
        flood(t, stage, &f)

        // Mars.
        if t >= Beat.drops {
            let mars = mars(t, stage)
            f.arriver = mars
            let air = max(Double(ground.y) - mars.feet, 0) / mars.height
            f.arriverShadow = .init(x: mars.x, y: Double(ground.y), width: mars.height * 0.47 * (mars.scaleX + 0.25) / 1.25,
                                    opacity: (1 - min(air, 1)) * C.part(t, Beat.lands - 0.05, Beat.lands + 0.02))
        }
        f.lands(t - Beat.lands, stage, ring: 0xFFE7C2, dust: 0xFFD9B8, sparks: (0xFFF6D0, 0xFFD36A))
        // The last of the red jumps off the shield as it closes.
        if let mars = f.arriver { f.closes(C.part(t, Beat.home - 0.02, Beat.home + 0.5), at: mars.prop, radius: mars.propRadius * 0.95, stage, (0xF2364A, 0xFFB33A)) }

        // His words.
        f.title = stage.title.lettering.pieces.indices.map { .bounced(t, at: Beat.title + 0.048 * Double($0), $0) }
        f.line = HandoffSpeech(stage.line.lettering, from: Beat.line).starts.map { .said(t, at: $0, from: 14, scale: 0.75) }
        let comes = C.spring(t - Beat.button, beats: 1.9, drag: 9)
        f.button = .init(opacity: C.part(t, Beat.button, Beat.button + 0.08), y: (1 - comes) * 90)

        f.camera = camera(t, s)
        if let left = moment.left { HandoffExit.apply(left, &f, stage) }
        return f
    }

    /// Off the top of the page, turning red on the way.
    static func spark(_ stage: HandoffStage) -> HandoffSpark {
        let s = stage.scale, side = HandoffLeaver.side(stage)
        return HandoffSpark(host: Beat.host, stage: stage, to: HandoffSpark.color(.mars)) { hand, u in
            var p = C.mix(hand, CGPoint(x: Double(hand.x) + side * 62 * s, y: -60 * s), C.mix(u, 1 - (1 - u) * (1 - u), 0.35))
            p.y -= 46 * s * sin(.pi * u)
            return p
        }
    }

    // MARK: The red

    private static func flood(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        let ground = stage.ground
        guard t > Beat.hits, t < Beat.home else { return }
        let far = stage.reach(from: ground) * 1.08
        // Two paler ones run ahead of it, once.
        if t < Beat.flooded {
            for (hex, start, length) in [(UInt32(0xFFE1D6), Beat.hits, 0.29), (0xFFB27A, Beat.hits, 0.36)] {
                f.rings.append(.disc(ground, far * C.out(C.part(t, start, start + length)), hex, 1))
            }
        }
        let area: HandoffFrame.Flood.Area
        if t < Beat.drains {
            area = .circle(ground, far * C.out(C.part(t, Beat.hits, Beat.flooded)))
        } else {
            let shield = mars(t, stage).prop
            area = .circle(shield, stage.reach(from: shield) * 1.04 * C.drain(t, Beat.drains, Beat.home))
        }
        f.flood = .init(host: .mars, area: area, middle: stage.floodMiddle, radius: stage.floodRadius,
                        rays: C.ramp(t, Beat.hits, Beat.hits + 0.5), turn: t * 11)
    }

    // MARK: Mars

    static func mars(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let l = t - Beat.lands, s = stage.scale
        var f = stage.arriverStand
        if l < 0 { f.feet = C.mix(-40 * s, f.feet, C.fall(C.part(t, Beat.drops, Beat.lands))) }
        var tall = l < 0 ? 1.3 : C.keys(l, .init(0, 1.3), .init(0.05, 0.66, C.out), .init(0.15, 0.69), .init(0.32, 1.13, C.out), .init(0.47, 0.975), .init(0.62, 1))
        tall *= 1 + 0.009 * sin(t * 3.8) * C.ramp(l, 0.5, 0.9)
        // He braces while the red comes in, and it pushes him up.
        tall *= C.keys(t, .init(6.58, 1), .init(6.76, 0.955), .init(Beat.home - 0.03, 0.93), .init(Beat.home + 0.07, 1.06, C.out), .init(Beat.home + 0.24, 0.99), .init(Beat.home + 0.38, 1))
        f.stretch(tall)

        let speech = HandoffSpeech(stage.line.lettering, from: Beat.line), word = C.talk(t, speech.starts)
        var p = CastPose(time: t)
        p.air = l < 0 ? 1 : 1 - C.out(C.part(l, 0, 0.13)) - 0.35 * C.pulse(l, 0.17, 0.27, 0.32, 0.5)
        p.land = C.out(C.part(l, -0.01, 0.05)) * (1 - C.ramp(l, 0.14, 0.36))
        p.crouch = 0.35 * C.pulse(t, 6.6, 6.8, Beat.home - 0.03, Beat.home + 0.08)
        // His point, with a swing back first.
        p.gesture = C.keys(t, .init(4.6, 0), .init(4.7, -0.2), .init(4.88, 1.12, C.out), .init(5.02, 1), .init(6.34, 1), .init(6.6, 0))
        p.hair = C.wobble(l, 11, beats: 2.1, drag: 4.5) + C.wobble(t - 4.88, 6, beats: 2.4, drag: 5) + C.wobble(t - Beat.home, 9, beats: 2.4, drag: 5)
        p.lookX = C.keys(t, .init(6.42, 0), .init(6.62, 0.9), .init(Beat.home + 0.08, 0.9), .init(Beat.home + 0.28, 0))
        p.lookY = C.keys(t, .init(6.42, 0), .init(6.62, 1), .init(Beat.home + 0.08, 1), .init(Beat.home + 0.28, 0))
        p.tilt = C.keys(t, .init(Beat.lands, 0), .init(Beat.lands + 0.07, 7, C.out), .init(4.5, 0), .init(4.86, -5), .init(5.5, 3), .init(6, -3), .init(6.6, 6), .init(Beat.home, 6), .init(Beat.home + 0.1, -4, C.out), .init(Beat.home + 0.45, 0))
            + 1.4 * word * sin(t * 9)
        p.open = max(0.95 * word, l < 0 ? 0.8 : 0.85 * C.pulse(l, 0.18, 0.28, 0.62, 0.82), 0.6 * C.pulse(t, Beat.home, Beat.home + 0.08, Beat.home + 0.3, Beat.home + 0.5))
        p.blink = max(l < 0.2 && l > 0 ? C.pulse(l, 0, 0.04, 0.14, 0.2) : 0, C.blink(t, at: 5.08, 6.4), C.blinks(t, from: 7.75))
        p.smile = 1
        p.glint = C.keys(t, .init(Beat.drains + 0.1, 0), .init(Beat.home - 0.02, 0.4), .init(Beat.home + 0.08, 1, C.out), .init(Beat.home + 0.2, 0.8), .init(Beat.home + 0.52, 0))
        f.pose = p
        return f
    }

    /// In on the throw, one kick as he lands, and a slow drift on the red.
    private static func camera(_ t: Double, _ s: Double) -> HandoffFrame.Camera {
        let l = t - Beat.lands, kick = C.part(l, 0, 0.025) * exp(-l / 0.13)
        return .init(x: kick * 6 * sin(l / 0.017) * s, y: kick * 13 * cos(l / 0.021) * s,
                     zoom: 1 + 0.035 * C.pulse(t, Beat.host.gathers, Beat.host.throwing, Beat.host.lets + 0.02, 3.4) + 0.045 * kick
                         + 0.028 * C.pulse(t, 4.7, 6.5, Beat.drains, Beat.home))
    }
}
