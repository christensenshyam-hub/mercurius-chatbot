import Foundation

/// Luna's way in, screen 13 of the kit. Whoever hosts the chat jumps out of
/// it, says whose turn it is and tosses a star. It slows, turns blue and stops
/// high on the page; night spreads from it, and it becomes the moon. Luna
/// floats down. The night goes home into the star above her palm.
enum ToLuna: HandoffScene {
    static let timing = HandoffTiming(hold: 8.86, exit: HandoffExit.length, button: Beat.button)

    static let loudest = [Beat.host.throwing, 4.46, 4.96, 6.46]

    /// Seconds from the tap.
    enum Beat {
        static let host = HandoffLeaver(
            leap: HandoffLeap(dips: 0.25, leaves: 0.39, lands: 0.89, arc: 130, lean: 9), speaks: 1.08, step: 0.115, quiet: 2.76,
            gathers: 2.62, throwing: 2.96, lets: 3.08, gone: stops, off: HandoffLeap(dips: 3.62, leaves: 3.8, lands: 4.22, arc: 0, lean: 0))
        /// The star, high on the page.
        static let stops = 3.87
        /// Night, and the moon in the star's place, on its way to its own.
        static let falls = 3.97
        static let night = 4.72
        static let moon = 4.22
        static let rises = 4.38
        static let risen = 5.46
        /// Luna: from over the page, down like a feather.
        static let drops = 4.47
        static let lands = 5.72
        static let title = 5.82
        static let line = 6.42
        static let shoots = 6.26
        /// Home into her star.
        static let drains = 7.72
        static let home = 8.24
        static let button = 8.3
    }

    private typealias C = HandoffCurve

    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        let t = moment.time
        var f = HandoffFrame()
        f.page = C.ramp(t, 0.15, 0.45)

        Beat.host.draw(t, stage, &f)
        spark(stage).draw(t, until: Beat.moon + 0.03, fades: 0.16, becomes: Self.moonlight, &f)
        flood(t, stage, &f)
        if let flood = f.flood { sky(t, stage, flood, &f) }

        if t >= Beat.drops {
            let luna = luna(t, stage)
            f.arriver = luna
            let air = max(Double(stage.ground.y) - luna.feet, 0) / luna.height
            f.arriverShadow = .init(x: luna.x, y: Double(stage.ground.y), width: luna.height * (0.44 - 0.14 * min(air, 1)),
                                    opacity: max(1 - air * 1.6, 0) * C.ramp(t, Beat.lands - 0.7, Beat.lands))
            f.closes(C.part(t, Beat.home - 0.02, Beat.home + 0.5), at: luna.prop, radius: luna.propRadius, stage, (0x6F86FF, 0xFFC93C))
        }

        // Her words come down as she did.
        f.title = stage.title.lettering.pieces.indices.map { .drifted(t, at: Beat.title + 0.058 * Double($0)) }
        f.line = HandoffSpeech(stage.line.lettering, from: Beat.line).starts.map { .said(t, at: $0, from: 14, scale: 0.75) }
        let comes = C.spring(t - Beat.button, beats: 1.9, drag: 9)
        f.button = .init(opacity: C.part(t, Beat.button, Beat.button + 0.08), y: (1 - comes) * 90)

        // In on the throw, and a slow drift under the stars.
        f.camera.zoom = 1 + 0.03 * C.pulse(t, Beat.host.gathers, Beat.host.throwing, Beat.host.lets + 0.05, 3.76) + 0.026 * C.pulse(t, 4.86, 7.46, Beat.drains, Beat.home)
        if let left = moment.left { HandoffExit.apply(left, &f, stage) }
        return f
    }

    // MARK: The star that is tossed

    /// Where it stops, and the night begins.
    static func high(_ stage: HandoffStage) -> CGPoint { CGPoint(x: stage.ground.x, y: moon(stage).y + 14 * stage.scale) }

    /// Up from the hand, slower and slower.
    static func spark(_ stage: HandoffStage) -> HandoffSpark {
        let high = high(stage)
        return HandoffSpark(host: Beat.host, stage: stage, to: 0x6F86FF, pace: C.out) { hand, u in
            CGPoint(x: C.mix(hand.x, high.x, u * u), y: C.mix(hand.y, high.y, u) - 40 * stage.scale * sin(.pi * u) * (1 - u))
        }
    }

    // MARK: The night

    private static func flood(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard t > Beat.falls, t < Beat.home else { return }
        let high = high(stage), far = stage.reach(from: high) * 1.08
        func spread(_ ahead: Double) -> Double { far * C.ramp(t + ahead, Beat.falls, Beat.night) }
        // Dusk runs ahead of it.
        if t < Beat.night {
            for (hex, ahead) in [(UInt32(0xDDE6FF), 0.06), (0xAFC3FF, 0.028)] { f.rings.append(.disc(high, spread(ahead), hex, 1)) }
        }
        let area: HandoffFrame.Flood.Area
        if t < Beat.drains {
            area = .circle(high, spread(0))
        } else {
            let star = luna(t, stage).prop
            area = .circle(star, stage.reach(from: star) * 1.04 * C.drain(t, Beat.drains, Beat.home))
        }
        f.flood = .init(host: .luna, area: area, middle: stage.floodMiddle, radius: stage.floodRadius)
    }

    // MARK: Luna

    static func luna(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let l = t - Beat.lands, s = stage.scale, d = C.part(t, Beat.drops, Beat.lands), high = 1 - d
        var f = stage.arriverStand
        // Slower the nearer she is to the floor, from side to side on the way.
        let falls = pow(high, 2.1), swings = pow(high, 0.8) * C.ramp(d, 0, 0.1)
        f.feet = C.mix(f.feet, -40 * s, falls)
        f.x += 28 * s * sin((t - Beat.lands) * 4.6) * swings
        f.turn = 8 * cos((t - Beat.lands) * 4.6 + 0.35) * swings
        var tall = l < 0 ? 1 + 0.05 * high : 1 - C.wobble(l, 0.07, beats: 1.7, drag: 5)
        tall *= 1 + 0.009 * sin(t * 3.4) * C.ramp(l, 0.4, 0.9)
        // She lifts a little as the night comes to her, and it lights her up.
        tall *= C.keys(t, .init(Beat.drains - 0.06, 1), .init(Beat.home - 0.04, 0.965), .init(Beat.home + 0.08, 1.045, C.out), .init(Beat.home + 0.3, 0.995), .init(Beat.home + 0.46, 1))
        f.stretch(tall)

        let speech = HandoffSpeech(stage.line.lettering, from: Beat.line), word = C.talk(t, speech.starts)
        var p = CastPose(time: t)
        // What trails is as much as she is still falling.
        p.air = 0.85 * pow(high, 0.9)
        p.land = 0.4 * C.pulse(t, Beat.lands - 0.1, Beat.lands + 0.06, Beat.lands + 0.1, Beat.lands + 0.4)
        p.sway = sin(t * 2.7)
        p.bob = 1.4 * sin(t * 3)
        p.hair = -3 * sin(t * 2 - 0.6) + 7 * sin(t * 4.6) * swings + C.wobble(l, 9, beats: 1.4, drag: 3.5) + C.wobble(t - Beat.home, 8, beats: 1.8, drag: 4.5)
        // Her star goes up with the first word, and again to take the night in.
        p.gesture = C.keys(t, .init(Beat.lands - 0.3, 0.45), .init(Beat.lands + 0.1, 0.1), .init(6.26, 0.05), .init(6.58, 0.62), .init(7.46, 0.45), .init(Beat.drains + 0.12, 1), .init(Beat.home + 0.3, 0.9), .init(Beat.home + 0.6, 0.1))
        p.lookX = C.keys(t, .init(Beat.lands, 0), .init(6.02, -0.9), .init(6.36, -0.2), .init(6.56, 0.15), .init(7.48, 0.15), .init(7.68, -0.95), .init(Beat.home + 0.12, -0.95), .init(Beat.home + 0.34, 0))
        p.lookY = C.keys(t, .init(4.76, 0.8), .init(Beat.lands, 0.6), .init(6.06, 0), .init(7.48, 0), .init(7.68, 0.6), .init(Beat.home + 0.12, 0.5), .init(Beat.home + 0.34, 0))
        p.tilt = C.keys(t, .init(Beat.lands, -4), .init(6.5, 4), .init(7.36, -2), .init(7.7, -6), .init(Beat.home + 0.1, -5), .init(Beat.home + 0.4, 1)) + 1.4 * word * sin(t * 7.6)
        p.open = max(0.95 * word, 0.5 * C.pulse(t, 4.46, 4.56, 5.56, 5.96), 0.6 * C.pulse(t, Beat.home - 0.02, Beat.home + 0.08, Beat.home + 0.4, Beat.home + 0.6))
        p.blink = max(C.blink(t, at: 5.22, 6.26, 7.5, Beat.home + 0.62), C.blinks(t, from: 9.96))
        p.smile = 1
        p.glint = C.keys(t, .init(Beat.drains + 0.2, 0), .init(Beat.home - 0.02, 0.5), .init(Beat.home + 0.06, 1, C.out), .init(Beat.home + 0.5, 0))
        f.pose = p
        return f
    }
}

extension HandoffFrame.Piece {
    /// A letter of Luna's title comes down into its place, and in no hurry.
    static func drifted(_ t: Double, at start: Double) -> Self {
        let u = HandoffCurve.spring(t - start, beats: 0.9, drag: 6.5)
        return Self(opacity: HandoffCurve.ramp(t, start, start + 0.24), y: (1 - u) * -26)
    }
}
