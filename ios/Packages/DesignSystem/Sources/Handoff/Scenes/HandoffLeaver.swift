import Foundation

/// Whoever hands over in a full scene, from their place in the chat until they
/// are off the page: out of it with a jump, their line, a spark gathered and
/// thrown, and away. The same beats for the three who can host a chat; how
/// they go is their own.
struct HandoffLeaver: Equatable, Sendable {
    /// Out of the chat.
    let leap: HandoffLeap
    /// The line, how soon word follows word, and when they go.
    let speaks: Double
    var step = 0.125
    let quiet: Double
    /// The spark: it begins to gather, he is wound up, it is let go, and it is
    /// where it is going.
    let gathers: Double
    let throwing: Double
    let lets: Double
    let gone: Double
    /// Away.
    let off: HandoffLeap

    private typealias C = HandoffCurve

    /// Merc throws with the hand on the viewer's right, the others with the
    /// one on the left. They all go the other way.
    static func side(_ stage: HandoffStage) -> Double { stage.script.from == .merc ? 1 : -1 }

    /// When he turns to where the next one will be. He is there before the
    /// word is: the arm leads.
    private func points(_ speech: HandoffSpeech) -> Double { (speech.turn ?? speaks + 0.6) - 0.36 }

    func speech(_ stage: HandoffStage) -> HandoffSpeech { HandoffSpeech(stage.said.lettering, from: speaks, step: step) }

    // MARK: The frame

    /// Him, his shadow and his words.
    func draw(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        let ground = Double(stage.ground.y)
        if t < off.lands {
            let host = figure(t, stage)
            f.leaver = host
            let lift = max(ground - host.feet, 0) / max(host.height, 1)
            f.leaverShadow = .init(x: host.x, y: ground, width: host.height * 0.46 * (1 - 0.3 * min(lift, 1)),
                                   opacity: C.ramp(t, leap.lands - 0.24, leap.lands + 0.02) * (1 - min(lift * 1.1, 0.8)) * (1 - C.ramp(t, off.leaves, off.leaves + 0.2)))
        }
        f.name = .init(opacity: C.ramp(t, speaks - 0.08, speaks + 0.06) * (1 - C.ramp(t, quiet, quiet + 0.18)))
        f.said = speech(stage).starts.enumerated().map { i, start in
            .said(t, at: start).leaving(t, at: quiet + 0.014 * Double(i), y: -14)
        }
    }

    func figure(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let s = stage.scale, side = Self.side(stage)
        var f = stage.leaverStand
        leap.move(&f, t, from: stage.leaverStart, to: stage.leaverStand, on: stage)
        let speech = speech(stage), points = points(speech)

        // The whole of him: back, over, through, and up on his toes.
        f.turn += side * C.keys(t, .init(gathers, 0), .init(throwing, -12), .init(lets + 0.02, 13, C.out), .init(lets + 0.28, 5), .init(lets + 0.52, 0))
        f.x += side * s * C.keys(t, .init(points - 0.06, 0), .init(points + 0.32, -20), .init(throwing, -22), .init(lets + 0.03, -6, C.out), .init(lets + 0.5, -20))
        f.feet -= 22 * s * C.arc(t, throwing + 0.06, lets + 0.2)
        var tall = f.scaleY
        tall *= C.keys(t, .init(gathers, 1), .init(throwing - 0.02, 0.88), .init(lets, 1.13, C.out), .init(lets + 0.2, 1.02))
        if t > lets + 0.2 { tall *= C.landing(t - lets - 0.2, from: 1, depth: 0.12, beats: 3.2, drag: 10) }
        // Breath, and a little of every word.
        let still = C.ramp(t, leap.lands + 0.3, leap.lands + 0.6) * (1 - C.ramp(t, gathers, gathers + 0.1))
        let word = C.talk(t, speech.starts)
        tall *= 1 + still * (0.01 * sin(t * 4.4) + 0.02 * word)

        goes(t, stage, &f, &tall)
        f.stretch(tall)
        if f.member == .merc { f.rig = merc(t, points: points, word: word) } else { f.pose = other(f.member, t, points: points, word: word) }
        return f
    }

    /// Away to the side he didn't throw to. Merc flies. Mars leaps, and his
    /// whole weight goes into it. Luna only lets go of the floor.
    private func goes(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame.Figure, _ tall: inout Double) {
        let s = stage.scale, side = Self.side(stage), go = off.air(t)
        let far = Double(stage.ground.x) + f.height * 0.75
        switch f.member {
        case .luna:
            // From where the others go down on their knees she is on her way.
            let up = C.part(t, off.dips, off.lands), u = up * up
            tall *= 1 + 0.05 * C.ramp(up, 0, 0.5)
            f.x -= side * far * u * C.mix(1, up, 0.5)
            f.feet -= 210 * s * C.mix(u, C.smooth(up), 0.55)
            f.turn -= side * (15 * C.smooth(up) - 4 * C.arc(up, 0, 0.5))
        case .mars:
            tall *= C.keys(t, .init(off.dips, 1), .init(off.leaves - 0.02, 0.66), .init(off.leaves + 0.1, 1.24, C.out), .init(off.lands, 1.06))
            f.x -= side * far * C.mix(go, C.into(go), 0.4)
            // Up and over: he is on his way down again as he leaves the page.
            f.feet -= 300 * s * sin(.pi * 0.68 * go)
            f.turn -= side * 26 * C.smooth(go)
        case .merc, .mina, .sol:
            tall *= C.keys(t, .init(off.dips, 1), .init(off.leaves - 0.02, 0.72), .init(off.leaves + 0.1, 1.2, C.out), .init(off.lands, 1.1))
            f.x -= side * far * C.mix(go, C.into(go), 0.62)
            f.feet -= 250 * s * C.mix(go, C.smooth(go), 0.4)
            f.turn -= side * 24 * C.smooth(go)
        }
    }

    // MARK: Merc

    private func wing(_ t: Double) -> Double {
        let up = C.pulse(t, leap.leaves - 0.06, leap.leaves + 0.04, leap.lands - 0.08, leap.lands + 0.04)
        let away = C.ramp(t, off.leaves - 0.1, off.leaves)
        return (up + away) * (16 + 27 * sin(t * 42)) + 3 * sin(t * 3) + C.wobble(t - leap.lands, 17, beats: 3.4, drag: 6)
            // Folded for the throw, spread as it goes, folded for the jump.
            + C.keys(t, .init(gathers, 0), .init(throwing, 24), .init(lets + 0.03, -10, C.out), .init(lets + 0.32, 4), .init(off.dips, 4), .init(off.leaves - 0.04, 26), .init(off.leaves, 0))
    }

    private func merc(_ t: Double, points: Double, word: Double) -> MercRig {
        var r = MercActing.stand(t)
        let inAir = C.pulse(t, leap.leaves, leap.leaves + 0.1, leap.lands - 0.14, leap.lands + 0.02)
        let away = C.ramp(t, off.leaves - 0.02, off.leaves + 0.1)

        // Eyes first, then the head: at the student, at where the next one
        // will be, into his hand, after the spark, and where he is going.
        func looks(_ d: Double) -> (x: Double, y: Double) {
            let t = t - d
            return (C.keys(t, .init(leap.dips, 0.3), .init(leap.leaves, 0.7), .init(leap.lands - 0.05, 0), .init(points - 0.1, 0), .init(points + 0.08, 0.95), .init(points + 0.55, 0.95),
                           .init(points + 0.72, 0), .init(gathers, 0), .init(gathers + 0.14, -0.55), .init(throwing - 0.05, -0.4), .init(lets, 0.8, C.out),
                           .init(lets + 0.46, 0.85), .init(off.leaves - 0.06, -0.7), .init(off.lands, -1)),
                    C.keys(t, .init(leap.dips, 0.5), .init(leap.leaves, -0.2), .init(leap.lands, 0.5), .init(leap.lands + 0.2, 0.05), .init(gathers, 0.05), .init(gathers + 0.16, 0.95),
                           .init(throwing - 0.05, 0.6), .init(lets, -0.8, C.out), .init(lets + 0.12, -1), .init(lets + 0.44, -1), .init(off.leaves - 0.06, 0.1)))
        }
        let eyes = looks(0), head = looks(0.07)
        r.gaze = CGSize(width: 2.4 * eyes.x, height: eyes.y < 0 ? 1.4 * eyes.y : 2.4 * eyes.y)
        r.look = CGSize(width: 3.6 * head.x, height: head.y < 0 ? head.y : 1 + 2.2 * head.y)
        r.head += 7 * head.x + 1.4 * word * sin(t * 9)
        // The head is the last to follow the throw.
        r.head += C.keys(t, .init(gathers + 0.04, 0), .init(throwing + 0.04, 5), .init(lets + 0.05, -9, C.out), .init(lets + 0.32, -8), .init(lets + 0.52, 0))
        r.headShift.height += -1.5 * C.pulse(t, lets, lets + 0.1, lets + 0.36, lets + 0.52) + 3 * C.wobble(t - leap.lands, 1, beats: 3, drag: 7)

        r.lean = C.keys(t, .init(points - 0.05, 0), .init(points + 0.2, 4), .init(points + 0.5, 3), .init(gathers + 0.03, 0), .init(throwing + 0.02, -8), .init(lets + 0.03, 9, C.out),
                        .init(lets + 0.32, 3), .init(lets + 0.52, 0))
        r.crouch += 9 * leap.knees(t) + 6 * C.pulse(t, gathers, throwing - 0.03, throwing, lets) + 10 * C.pulse(t, off.dips, off.leaves - 0.02, off.leaves, off.leaves + 0.06)

        // The tips come a beat after the root.
        r.wingLeft = wing(t)
        r.wingRight = wing(t - 0.02)
        r.tipLeft = (wing(t - 0.045) - wing(t)) * 0.45
        r.tipRight = (wing(t - 0.065) - wing(t - 0.02)) * 0.45

        // The arm he points and throws with: the elbow leads the hand.
        func swing(_ t: Double, relaxed: Double, trails: Double, out: Double, wound: Double, over: Double, late: Double) -> Double {
            C.keys(t, .init(leap.dips, relaxed), .init(leap.leaves - 0.02, trails * 0.6), .init(leap.leaves + 0.1, trails, C.out), .init(leap.lands - 0.06, trails), .init(leap.lands + 0.07, relaxed + 34, C.out), .init(leap.lands + 0.34, relaxed),
                   .init(points, relaxed), .init(points + 0.05, relaxed - 8), .init(points + 0.21, out + 9, C.out), .init(points + 0.34, out), .init(points + 0.6, out - 3), .init(gathers, relaxed + 14),
                   .init(throwing, wound), .init(lets + 0.02, over, C.out), .init(lets + 0.18, over - 16), .init(lets + 0.46, late), .init(off.leaves - 0.03, 40), .init(off.leaves + 0.1, 52))
        }
        r.rightArm = MercArm(upper: swing(t, relaxed: 14, trails: 58, out: 94, wound: -44, over: 142, late: 46),
                             fore: swing(t - 0.03, relaxed: 5, trails: 74, out: 99, wound: -84, over: 166, late: 30),
                             open: C.pulse(t, points + 0.04, points + 0.2, points + 0.55, gathers) + C.pulse(t, lets - 0.02, lets + 0.04, lets + 0.32, lets + 0.52),
                             depth: t > leap.leaves ? .front : .behind)
        // The other one keeps his balance.
        func balance(_ t: Double, _ relaxed: Double, _ out: Double) -> Double {
            C.keys(t, .init(leap.dips, relaxed), .init(leap.leaves + 0.1, out, C.out), .init(leap.lands - 0.06, out), .init(leap.lands + 0.07, relaxed + 40, C.out), .init(leap.lands + 0.36, relaxed),
                   .init(points, relaxed), .init(points + 0.25, relaxed + 10), .init(gathers, relaxed), .init(throwing, out * 0.9), .init(lets + 0.04, relaxed - 12, C.out), .init(lets + 0.32, relaxed + 18),
                   .init(lets + 0.52, relaxed), .init(off.leaves - 0.03, relaxed + 26), .init(off.leaves + 0.1, 12))
        }
        r.leftArm = MercArm(upper: balance(t, 14, 58), fore: balance(t - 0.03, 5, 70), depth: .behind)

        r.leftLeg = -26 * inAir + 24 * away - 9 * C.arc(t, throwing + 0.06, lets + 0.2)
        r.rightLeg = -34 * inAir + 34 * away - 14 * C.arc(t, throwing + 0.06, lets + 0.2)

        r = r.blinking(C.blink(t, at: leap.lands + 0.06, points - 0.12, gathers + 0.02, lets + 0.49))
        r.mouthOpen = max(0.85 * word, 0.5 * inAir, 0.75 * C.pulse(t, lets - 0.04, lets + 0.05, lets + 0.36, lets + 0.52), 0.4 * away)
        r.brow = 1 + 1.2 * C.pulse(t, points, points + 0.12, points + 0.5, points + 0.7) + 0.9 * C.pulse(t, lets, lets + 0.08, lets + 0.38, lets + 0.52) - 0.9 * C.pulse(t, gathers + 0.05, throwing, throwing + 0.02, lets)
        r.smile = 0.7
        return r
    }

    // MARK: Mars and Luna

    private func other(_ member: CastMember, _ t: Double, points: Double, word: Double) -> CastPose {
        var p = CastPose(time: t)
        let floats = member == .luna, dips = off.dips
        p.open = max(0.9 * word, 0.6 * C.pulse(t, lets - 0.04, lets + 0.05, lets + 0.36, lets + 0.52))
        p.blink = C.blink(t, at: leap.lands + 0.06, points - 0.12, gathers + 0.02, lets + 0.49)
        p.crouch = leap.knees(t) + 0.6 * C.pulse(t, gathers, throwing - 0.03, throwing, lets)
        p.air = leap.trail(t)
        if floats {
            // Her hair and her feet are drawn out under her.
            p.air -= C.ramp(t, dips + 0.02, dips + 0.3)
        } else {
            p.crouch += C.pulse(t, dips, off.leaves - 0.02, off.leaves, off.leaves + 0.06)
            p.air -= C.keys(t, .init(off.leaves, 0), .init(off.leaves + 0.08, 1), .init(off.leaves + 0.18, 1), .init(off.lands, -0.5))
        }
        p.land = 0.4 * C.pulse(t, leap.lands - 0.02, leap.lands + 0.05, leap.lands + 0.09, leap.lands + 0.34)
        p.point = C.pulse(t, points, points + 0.2, points + 0.6, gathers)
        p.reach = C.keys(t, .init(gathers, 0), .init(throwing, -1), .init(lets + 0.02, 1, C.out), .init(lets + 0.18, 0.85), .init(lets + 0.48, 0))
        p.lookX = -C.pulse(t, points - 0.1, points + 0.08, points + 0.55, points + 0.72) - 0.8 * C.pulse(t, lets - 0.03, lets + 0.04, lets + 0.46, lets + 0.62) + C.ramp(t, off.leaves - 0.06, off.leaves + 0.14)
        p.lookY = 0.8 * C.pulse(t, gathers, gathers + 0.16, throwing - 0.05, lets) - C.pulse(t, lets - 0.03, lets + 0.05, lets + 0.44, lets + 0.62)
        p.tilt = 5 * p.lookX + 1.5 * sin(t * 2.2)
        p.sway = 0.4 * sin(t * 2.2)
        p.hair = -8 * leap.trail(t) + C.wobble(t - leap.lands, 12, beats: 2, drag: 4) + C.wobble(t - lets, 14, beats: 1.8, drag: 4)
        // It is her own star that she throws.
        if floats { p.held = 1 - C.ramp(t, gathers + 0.04, gathers + 0.26) }
        return p
    }
}
