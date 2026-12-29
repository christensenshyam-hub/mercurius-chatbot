import SwiftUI

/// Mina's way in, screen 17 of the kit, in a lesson. Merc says whose turn it
/// is and points to where she will come from. A page turns across the screen,
/// she walks in with it, loose papers come after her, and she touches her
/// glasses. The teal goes home into the lens.
enum ToMina: HandoffScene {
    static let timing = HandoffTiming(hold: 6.2, exit: HandoffExit.length)

    static let loudest = [Beat.turns + 0.3, Beat.stops + 0.1, Beat.line + 0.2, Beat.home + 0.12]

    /// Seconds from the tap.
    enum Beat {
        /// Up onto the page.
        static let leap = HandoffLeap(dips: 0.2, leaves: 0.34, lands: 0.8, arc: 120, lean: 9)
        static let speaks = 1.0
        static let step = 0.115
        static let quiet = 2.45
        /// Off to the left, away from the page.
        static let off = HandoffLeap(dips: 2.47, leaves: 2.63, lands: 3.01, arc: 0, lean: 0)
        /// The page: its first edge comes in, and it lies flat.
        static let turns = 2.67
        static let turned = 3.27
        /// Mina.
        static let walks = 2.91
        static let stops = 3.4
        static let title = 3.53
        static let line = 4.09
        /// Her hand to her glasses, and there.
        static let reaches = 4.75
        static let touches = 5.13
        /// Home into the lens.
        static let drains = 5.27
        static let home = 5.79
    }

    private typealias C = HandoffCurve

    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        let t = moment.time, ground = stage.ground
        var f = HandoffFrame()
        f.page = C.ramp(t, 0.15, 0.45)

        if t < Beat.off.lands {
            let host = leaver(t, stage)
            f.leaver = host
            let lift = max(Double(ground.y) - host.feet, 0) / max(host.height, 1)
            f.leaverShadow = .init(x: host.x, y: Double(ground.y), width: host.height * 0.46 * (1 - 0.3 * min(lift, 1)),
                                   opacity: C.ramp(t, 0.56, 0.82) * (1 - min(lift * 1.1, 0.8)) * (1 - C.ramp(t, Beat.off.leaves, Beat.off.leaves + 0.2)))
        }
        let speech = HandoffSpeech(stage.said.lettering, from: Beat.speaks, step: Beat.step)
        f.name = .init(opacity: C.ramp(t, Beat.speaks - 0.08, Beat.speaks + 0.06) * (1 - C.ramp(t, Beat.quiet, Beat.quiet + 0.16)))
        f.said = speech.starts.enumerated().map { i, start in
            .said(t, at: start).leaving(t, at: Beat.quiet + 0.012 * Double(i), for: 0.16, y: -14)
        }

        page(t, stage, &f)
        if t >= Beat.walks {
            let mina = mina(t, stage)
            f.arriver = mina
            let lift = max(Double(ground.y) - mina.feet, 0) / mina.height
            f.arriverShadow = .init(x: mina.x, y: Double(ground.y), width: mina.height * 0.44, opacity: 1 - min(lift * 6, 0.5))
        }
        papers(t, stage, &f)
        glint(t, stage, &f)

        f.title = stage.title.lettering.pieces.indices.map { .bounced(t, at: Beat.title + 0.045 * Double($0), $0) }
        f.line = HandoffSpeech(stage.line.lettering, from: Beat.line).starts.map { .said(t, at: $0, from: 14, scale: 0.75) }
        f.camera.zoom = 1 + 0.022 * C.pulse(t, Beat.stops, Beat.touches, Beat.drains, Beat.home)
        if let left = moment.left { HandoffExit.apply(left, &f, stage) }
        return f
    }

    // MARK: Merc

    static func leaver(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let s = stage.scale
        var f = stage.leaverStand
        Beat.leap.move(&f, t, from: stage.leaverStart, to: stage.leaverStand, on: stage)
        let speech = HandoffSpeech(stage.said.lettering, from: Beat.speaks, step: Beat.step), word = C.talk(t, speech.starts)
        // Up as he says her name: the arm is there with it.
        let points = (speech.turn ?? Beat.speaks + 0.54) - 0.45

        var tall = f.scaleY
        let still = C.ramp(t, Beat.leap.lands + 0.3, Beat.leap.lands + 0.6) * (1 - C.ramp(t, Beat.quiet, Beat.quiet + 0.1))
        tall *= 1 + still * (0.01 * sin(t * 4.4) + 0.02 * word)
        // He rocks away from the arm he points with.
        f.x += s * C.keys(t, .init(points - 0.06, 0), .init(points + 0.32, -18), .init(Beat.off.dips, -20), .init(Beat.off.leaves, -14))
        f.turn += C.keys(t, .init(points - 0.05, 0), .init(points + 0.24, -3, C.out), .init(Beat.off.dips, -2), .init(Beat.off.leaves, 0))

        // Down, and away before the page is there.
        let go = Beat.off.air(t)
        tall *= C.keys(t, .init(Beat.off.dips, 1), .init(Beat.off.leaves - 0.02, 0.72), .init(Beat.off.leaves + 0.1, 1.2, C.out), .init(Beat.off.lands, 1.1))
        f.x -= (Double(stage.ground.x) + f.height * 0.75) * C.mix(go, C.into(go), 0.55)
        f.feet -= 230 * s * C.mix(go, C.smooth(go), 0.4)
        f.turn -= 22 * C.smooth(go)
        f.stretch(tall)

        if f.member == .merc { f.rig = merc(t, points: points, word: word) } else { f.pose = other(t, points: points, word: word) }
        return f
    }

    private static func wing(_ t: Double) -> Double {
        let up = C.pulse(t, Beat.leap.leaves - 0.06, Beat.leap.leaves + 0.04, Beat.leap.lands - 0.08, Beat.leap.lands + 0.04)
        let away = C.ramp(t, Beat.off.leaves - 0.1, Beat.off.leaves)
        return (up + away) * (16 + 27 * sin(t * 42)) + 3 * sin(t * 3) + C.wobble(t - Beat.leap.lands, 17, beats: 3.4, drag: 6)
            // Folded for the jump.
            + C.keys(t, .init(Beat.off.dips - 0.02, 0), .init(Beat.off.leaves - 0.04, 24), .init(Beat.off.leaves, 0))
    }

    private static func merc(_ t: Double, points: Double, word: Double) -> MercRig {
        var r = MercActing.stand(t)
        let leap = Beat.leap, off = Beat.off
        let inAir = C.pulse(t, leap.leaves, leap.leaves + 0.1, leap.lands - 0.14, leap.lands + 0.02), away = C.ramp(t, off.leaves - 0.02, off.leaves + 0.1)

        // Eyes first, then the head: at the student, along his arm, back, and
        // at what is coming.
        func looks(_ d: Double) -> (x: Double, y: Double) {
            let t = t - d
            return (C.keys(t, .init(leap.dips, 0.3), .init(leap.leaves, 0.7), .init(leap.lands - 0.05, 0), .init(points - 0.06, 0), .init(points + 0.12, 0.95), .init(points + 0.52, 0.95),
                           .init(points + 0.68, 0), .init(Beat.quiet - 0.16, 0), .init(Beat.quiet - 0.02, 0.9), .init(off.dips + 0.06, 0.9), .init(off.leaves, -0.6), .init(off.lands, -1)),
                    C.keys(t, .init(leap.dips, 0.5), .init(leap.leaves, -0.2), .init(leap.lands, 0.5), .init(leap.lands + 0.2, 0.05), .init(off.dips, 0.05), .init(off.leaves, -0.2)))
        }
        let eyes = looks(0), head = looks(0.07)
        r.gaze = CGSize(width: 2.4 * eyes.x, height: eyes.y < 0 ? 1.4 * eyes.y : 2.4 * eyes.y)
        r.look = CGSize(width: 3.6 * head.x, height: head.y < 0 ? head.y : 1 + 2.2 * head.y)
        r.head += 7 * head.x + 1.4 * word * sin(t * 9)
        r.headShift.height += 3 * C.wobble(t - leap.lands, 1, beats: 3, drag: 7)
        r.lean = C.keys(t, .init(points - 0.05, 0), .init(points + 0.2, 4), .init(off.dips, 3), .init(off.leaves, 0))
        r.crouch += 9 * leap.knees(t) + 10 * C.pulse(t, off.dips, off.leaves - 0.02, off.leaves, off.leaves + 0.06)

        // The tips come a beat after the root.
        r.wingLeft = wing(t)
        r.wingRight = wing(t - 0.02)
        r.tipLeft = (wing(t - 0.045) - wing(t)) * 0.45
        r.tipRight = (wing(t - 0.065) - wing(t - 0.02)) * 0.45

        // The arm he points with: a little back, out past the place, there.
        func swing(_ t: Double, relaxed: Double, trails: Double, out: Double) -> Double {
            C.keys(t, .init(leap.dips, relaxed), .init(leap.leaves - 0.02, trails * 0.6), .init(leap.leaves + 0.1, trails, C.out), .init(leap.lands - 0.06, trails), .init(leap.lands + 0.07, relaxed + 34, C.out), .init(points - 0.02, relaxed),
                   .init(points + 0.05, relaxed - 9), .init(points + 0.21, out + 9, C.out), .init(points + 0.34, out), .init(Beat.quiet - 0.04, out - 3), .init(off.dips + 0.04, relaxed + 16), .init(off.leaves - 0.03, 40), .init(off.leaves + 0.1, 52))
        }
        r.rightArm = MercArm(upper: swing(t, relaxed: 14, trails: 58, out: 95), fore: swing(t - 0.03, relaxed: 5, trails: 74, out: 100),
                             open: C.pulse(t, points + 0.04, points + 0.2, Beat.quiet - 0.04, off.dips + 0.08), depth: t > leap.leaves ? .front : .behind)
        // The other one keeps his balance.
        func balance(_ t: Double, _ relaxed: Double, _ out: Double) -> Double {
            C.keys(t, .init(leap.dips, relaxed), .init(leap.leaves + 0.1, out, C.out), .init(leap.lands - 0.06, out), .init(leap.lands + 0.07, relaxed + 40, C.out), .init(leap.lands + 0.36, relaxed),
                   .init(points + 0.35, relaxed + 10), .init(off.dips, relaxed), .init(off.leaves - 0.03, relaxed + 26), .init(off.leaves + 0.1, 12))
        }
        r.leftArm = MercArm(upper: balance(t, 14, 58), fore: balance(t - 0.03, 5, 70), depth: .behind)
        r.leftLeg = -26 * inAir + 24 * away
        r.rightLeg = -34 * inAir + 34 * away

        r = r.blinking(C.blink(t, at: leap.lands + 0.06, points - 0.1, 2.35))
        r.mouthOpen = max(0.85 * word, 0.5 * inAir, 0.45 * away)
        r.brow = 1 + 1.2 * C.pulse(t, points, points + 0.12, points + 0.5, points + 0.7) + 1.1 * C.pulse(t, Beat.quiet - 0.1, Beat.quiet, off.leaves, off.lands)
        r.smile = 0.7
        return r
    }

    /// Anyone else who may one day hand over to her.
    private static func other(_ t: Double, points: Double, word: Double) -> CastPose {
        var p = CastPose(time: t)
        let off = Beat.off
        p.open = 0.9 * word
        p.blink = C.blink(t, at: Beat.leap.lands + 0.06, points - 0.1, 2.35)
        p.crouch = Beat.leap.knees(t) + C.pulse(t, off.dips, off.leaves - 0.02, off.leaves, off.leaves + 0.06)
        p.air = Beat.leap.trail(t) - C.ramp(t, off.leaves, off.leaves + 0.08)
        p.point = C.pulse(t, points, points + 0.2, Beat.quiet - 0.04, off.dips + 0.08)
        p.tilt = 1.5 * sin(t * 2.2)
        return p
    }

    // MARK: The page

    /// Its leading edge, a shallow bow from top to bottom: `u` 0 is past the
    /// right side of the screen, 1 past the left.
    struct Edge {
        let top: CGPoint, bow: CGPoint, foot: CGPoint

        init(_ u: Double, _ stage: HandoffStage) {
            let w = Double(stage.size.width), h = Double(stage.size.height), k = h / 844
            let x = C.mix(w + 82 * k, -130 * k, C.smooth(min(max(u, 0), 1)))
            // Level with its middle, so that its height goes evenly with its
            // length.
            top = CGPoint(x: x + 40 * k, y: -20)
            bow = CGPoint(x: x - 120 * k, y: h / 2)
            foot = CGPoint(x: x + 60 * k, y: h + 20)
        }

        /// How far left the page is at a height.
        func x(at y: Double) -> Double {
            let v = (y - Double(top.y)) / Double(foot.y - top.y), n = 1 - v
            return n * n * Double(top.x) + 2 * n * v * Double(bow.x) + v * v * Double(foot.x)
        }

        /// Everything it has covered.
        func path(_ size: CGSize) -> Path {
            Path { path in
                path.move(to: top)
                path.addQuadCurve(to: foot, control: bow)
                // Wider than the screen: the camera moves it.
                path.addLine(to: CGPoint(x: size.width + 120, y: foot.y))
                path.addLine(to: CGPoint(x: size.width + 120, y: top.y))
                path.closeSubpath()
            }
        }
    }

    /// The pages before it, seen as cream edges.
    private static let edges: [(UInt32, Double)] = [(0xFFE9B8, 0.13), (0xFFF7E2, 0.09), (0x8FEBD6, 0.045)]

    private static func page(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard t > Beat.turns, t < Beat.home else { return }
        let u = C.part(t, Beat.turns, Beat.turned), size = stage.size
        let area: HandoffFrame.Flood.Area
        /// From here to the right it is there, at a height.
        let starts: (Double) -> ClosedRange<Double>?
        if u < 1 {
            for (hex, ahead) in edges { f.rings.append(.shape(Edge(u + ahead * C.part(u, 0, 0.1), stage).path(size), hex, 1)) }
            let edge = Edge(u, stage), right = Double(size.width) + 80
            area = .path(edge.path(size))
            starts = { y in edge.x(at: y) < right ? edge.x(at: y)...right : nil }
        } else {
            let lens = t < Beat.drains ? stage.floodMiddle : mina(t, stage).prop
            // Slow to go, and gone with a snap.
            let left = 1 - C.keys(C.part(t, Beat.drains, Beat.home), .init(0, 0), .init(1, 1, { u in u * u * (0.35 + 0.65 * u) }))
            let radius = stage.reach(from: lens) * 1.08 * left
            area = .circle(lens, radius)
            starts = { y in
                let d = y - Double(lens.y)
                guard abs(d) < radius else { return nil }
                let half = (radius * radius - d * d).squareRoot()
                return (Double(lens.x) - half)...(Double(lens.x) + half)
            }
        }
        f.flood = .init(host: .mina, area: area, middle: stage.floodMiddle, radius: stage.floodRadius)

        // It is ruled, like the paper it is. Never through a word.
        guard !stage.increasedContrast else { return }
        let words = [stage.title.frame, stage.line.frame].map { $0.insetBy(dx: 0, dy: -3) }, gap = 56 * stage.scale
        var rules = Path()
        for y in stride(from: Double(stage.ground.y) - 467 * stage.scale - 5 * gap, to: Double(size.height) + 20, by: gap) where y > -20 {
            guard !words.contains(where: { $0.minY < y && y < $0.maxY }), let row = starts(y) else { continue }
            rules.addRect(CGRect(x: row.lowerBound, y: y - 1, width: row.upperBound - row.lowerBound, height: 2))
        }
        f.behind.append(.shape(rules, 0xFFFFFF, 0.09))
    }

    // MARK: Mina

    static func mina(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let s = stage.scale
        var f = stage.arriverStand
        let x = Double(stage.ground.x), l = t - Beat.stops
        // Three quick steps, one too many, and back into place.
        f.x = C.keys(t, .init(Beat.walks, Double(stage.size.width) + f.height * 0.42), .init(Beat.stops, x - 10 * s, C.out), .init(Beat.stops + 0.16, x + 4 * s), .init(Beat.stops + 0.32, x))
        let walking = 1 - C.ramp(t, Beat.stops - 0.1, Beat.stops + 0.08), stride = (t - Beat.walks) * 2 * .pi / 0.36
        f.feet -= 15 * s * walking * abs(sin(stride))
        f.turn = C.keys(t, .init(Beat.walks, -13), .init(Beat.stops - 0.07, -11), .init(Beat.stops + 0.1, 7), .init(Beat.stops + 0.3, -2), .init(Beat.stops + 0.45, 0))
        var tall = 1 - C.wobble(l, 0.1, beats: 2.6, drag: 6)
        tall *= 1 + 0.008 * sin(t * 3.6) * C.ramp(l, 0.5, 0.9)
        // She holds still for the teal, and it lifts her.
        tall *= C.keys(t, .init(Beat.drains - 0.02, 1), .init(Beat.home - 0.04, 0.955), .init(Beat.home + 0.06, 1.045, C.out), .init(Beat.home + 0.22, 0.992), .init(Beat.home + 0.36, 1))
        f.stretch(tall)

        let word = C.talk(t, HandoffSpeech(stage.line.lettering, from: Beat.line).starts)
        var p = CastPose(time: t)
        p.step = walking * sin(stride)
        p.land = 0.45 * C.pulse(l, -0.04, 0.05, 0.12, 0.36)
        p.crouch = 0.3 * C.pulse(t, Beat.drains, Beat.home - 0.06, Beat.home - 0.03, Beat.home + 0.08)
        // A dip first, up to the frame, and a push.
        p.gesture = C.keys(t, .init(Beat.reaches - 0.1, 0), .init(Beat.touches - 0.03, 1), .init(Beat.home + 0.02, 1), .init(Beat.home + 0.26, 0))
        p.lookX = C.keys(t, .init(Beat.stops - 0.1, -0.8), .init(Beat.stops + 0.14, 0), .init(Beat.reaches - 0.12, 0), .init(Beat.reaches + 0.05, 0.45), .init(Beat.touches - 0.04, 0.1), .init(Beat.home + 0.1, 0))
        p.lookY = C.keys(t, .init(Beat.reaches - 0.12, 0), .init(Beat.reaches + 0.05, 0.6), .init(Beat.touches, 0), .init(Beat.home + 0.1, 0))
        p.tilt = C.keys(t, .init(Beat.stops - 0.1, 5), .init(Beat.stops + 0.1, -7, C.out), .init(Beat.stops + 0.4, 0), .init(Beat.line, 4), .init(Beat.reaches, -3), .init(Beat.touches, -5),
                        .init(Beat.home, -4), .init(Beat.home + 0.1, 4, C.out), .init(Beat.home + 0.38, 0)) + 1.3 * word * sin(t * 9)
        p.open = max(0.9 * word, 0.6 * C.pulse(l, 0.02, 0.12, 0.34, 0.5), 0.6 * C.pulse(t, Beat.home, Beat.home + 0.08, Beat.home + 0.26, Beat.home + 0.42))
        p.blink = C.blink(t, at: Beat.stops + 0.05, 4.01, Beat.reaches + 0.12, Beat.home + 0.4)
        p.smile = 0.85
        p.glint = C.keys(t, .init(Beat.touches, 0), .init(Beat.touches + 0.1, 0.7, C.out), .init(Beat.touches + 0.22, 0.25), .init(Beat.home - 0.02, 0.35), .init(Beat.home + 0.06, 1, C.out), .init(Beat.home + 0.4, 0))
        f.pose = p
        return f
    }

    // MARK: Small things

    /// Loose sheets that the page brought with it. They fall behind her and
    /// are gone before they reach a word.
    private static func papers(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard stage.hasParticles, t > Beat.walks, t < Beat.drains else { return }
        let s = stage.scale, x0 = Double(stage.ground.x), y0 = Double(stage.ground.y), low = Double(stage.title.frame.minY)
        for i in 0..<9 {
            let k = Double(i), u = C.part(t, Beat.walks + 0.05 + 0.05 * k, Beat.walks + 1.55 + 0.06 * k)
            guard u > 0, u < 1 else { continue }
            let x = x0 + (165 - u * (170 + k * 37) + 24 * sin(u * 9 + k)) * s
            let y = y0 + (Double(i * 83 % 300) - 487 + u * 430) * s
            let shown = 0.9 * sin(.pi * u) * (1 - C.ramp(y, low - 78 * s, low - 30 * s))
            guard shown > 0.01 else { continue }
            // Turning over as it goes: sometimes only its edge shows.
            let w = Double(26 + i % 3 * 7) * s, h = Double(34 + i % 3 * 9) * s, flat = cos((u * 500 + k * 40) * .pi / 180)
            let place = CGAffineTransform(translationX: x, y: y).rotated(by: (u * 300 + k * 50) * .pi / 180).scaledBy(x: max(abs(flat), 0.06), y: 1)
            f.behind.append(.shape(CastPen.box(-w / 2, -h / 2, w, h, 4 * s).applying(place), 0xFFFFFF, shown))
            var lines = Path()
            for row in 0..<3 { lines.addRect(CGRect(x: -w * 0.34, y: h * (-0.26 + 0.24 * Double(row)), width: w * (row == 2 ? 0.4 : 0.68), height: h * 0.06)) }
            f.behind.append(.shape(lines.applying(place), 0x9FD6CC, shown))
        }
    }

    /// The last of the teal jumps off the lens as it closes.
    private static func glint(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        let u = C.part(t, Beat.home - 0.1, Beat.home + 0.44)
        guard u > 0, u < 1, let mina = f.arriver else { return }
        // Where the pose has its own small glint, on the rim.
        let c = mina.prop, k = mina.height / 280, at = CGPoint(x: Double(c.x) - 13 * k, y: Double(c.y) - 13.5 * k)
        let grown = sin(.pi * C.out(u)) * k
        f.inFront.append(.star(at, 44 * grown, turn: u * 1.7, 0xFFDF87, 1))
        f.inFront.append(.star(at, 26 * grown, turn: u * 1.7, 0xFFFFFF, 1))
        guard stage.hasParticles else { return }
        for i in 0..<10 {
            let a = Double(i) * 0.628, r = mina.propRadius * 1.2 + C.out(u) * 50 * k
            f.inFront.append(.star(CGPoint(x: Double(c.x) + cos(a) * r, y: Double(c.y) + sin(a) * r), 7 * (1 - u) * k, turn: Double(i) * 0.35, i.isMultiple(of: 2) ? 0x17B39B : 0xFFC543, 1 - u * u))
        }
    }
}
