import SwiftUI

/// Sol's way in, screen 20 of the kit, when a student asks for a hint. A star
/// falls, bounces off the hint that is already on the page and bursts; Sol
/// spins out of the gold, and it goes home into him. Nobody leaves: whoever
/// has the step stays on the page under it.
enum ToSol: HandoffScene {
    static let timing = HandoffTiming(hold: 3.72, exit: HandoffExit.length)

    static let loudest = [Beat.bursts + 0.12, Beat.comes + 0.25, Beat.line + 0.2, Beat.home - 0.08]

    /// Seconds from the tap.
    enum Beat {
        static let falls = 0.08
        static let bounces = 0.46
        static let bursts = 0.84
        static let flooded = 1.34
        /// Sol: out of the middle, and upright.
        static let comes = 0.9
        static let upright = 1.56
        static let title = 1.3
        static let line = 1.86
        /// Home into him.
        static let drains = 2.98
        static let home = 3.48
    }

    private typealias C = HandoffCurve

    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        let t = moment.time
        var f = HandoffFrame()
        // The page stays until the gold has covered it, and is white when the
        // gold goes.
        f.page = C.ramp(t, Beat.flooded - 0.12, Beat.flooded)
        star(t, stage, &f)
        flood(t, stage, &f)
        if t > Beat.comes { f.arriver = sol(t, stage) }
        sparks(t, stage, &f)

        f.title = stage.title.lettering.pieces.indices.map { .bounced(t, at: Beat.title + 0.048 * Double($0), $0) }
        f.line = HandoffSpeech(stage.line.lettering, from: Beat.line).starts.map { .said(t, at: $0, from: 14, scale: 0.75) }
        f.camera.zoom = 1 + 0.03 * C.pulse(t, Beat.bursts, Beat.bursts + 0.08, Beat.bursts + 0.1, Beat.bursts + 0.5)
            + 0.02 * C.pulse(t, 1.6, 2.7, Beat.drains, Beat.home)
        if let left = moment.left { HandoffExit.apply(left, &f, stage) }
        return f
    }

    // MARK: Where he is

    /// He floats: smaller than someone who stands, his lowest tip just over
    /// where their soles would be.
    static func height(_ stage: HandoffStage) -> Double { stage.arriver * 0.81 }
    static func middle(_ stage: HandoffStage) -> CGPoint {
        CGPoint(x: stage.ground.x, y: stage.ground.y - height(stage) * 0.5 - 6 * stage.scale)
    }

    static func sol(_ t: Double, _ stage: HandoffStage) -> HandoffFrame.Figure {
        let s = stage.scale, middle = middle(stage), full = height(stage)
        let grown = C.spring(t - Beat.comes, beats: 2, drag: 6.5)
        let h = max(full * grown, 0.5), floats = 9 * s * sin((t - Beat.upright) * 3.4) * C.ramp(t, Beat.upright, Beat.upright + 0.5)
        var f = HandoffFrame.Figure(stage.script.to, x: Double(middle.x), feet: Double(middle.y) + h / 2 - floats, height: h)
        // The gold comes into him and he is a little more for a moment.
        f.stretch(C.keys(t, .init(Beat.drains + 0.1, 1), .init(Beat.home - 0.05, 0.93), .init(Beat.home + 0.06, 1.08, C.out), .init(Beat.home + 0.2, 0.985), .init(Beat.home + 0.32, 1)))

        let word = C.talk(t, HandoffSpeech(stage.line.lettering, from: Beat.line).starts)
        var p = CastPose(time: t)
        // He turns about his middle, so it is his own tilt.
        p.tilt = -300 * (1 - C.out(C.part(t, Beat.comes, Beat.upright))) + 3 * sin(t * 4.6) + 2 * word * sin(t * 10)
        p.joy = C.keys(t, .init(Beat.line - 0.16, 1), .init(Beat.line - 0.04, 0), .init(Beat.drains - 0.2, 0), .init(Beat.drains - 0.08, 1), .init(Beat.home + 0.08, 1), .init(Beat.home + 0.2, 0))
        p.open = max(0.95 * word, 0.8 * C.pulse(t, Beat.comes, Beat.comes + 0.08, Beat.line - 0.2, Beat.line - 0.04), 0.7 * C.pulse(t, Beat.drains - 0.16, Beat.drains - 0.04, Beat.home + 0.1, Beat.home + 0.24))
        p.blink = C.blink(t, at: 2.3, Beat.home + 0.24)
        p.gesture = 0.6 * (1 - C.ramp(t, Beat.home, Beat.home + 0.24))
        f.pose = p
        return f
    }

    // MARK: The star

    /// Where it bounces: on the hint, or low on the left if there is none to
    /// see.
    static func bounce(_ stage: HandoffStage) -> CGPoint {
        let room = stage.room, seat = stage.seats.to
        let x = seat?.midX ?? room.minX + room.width * 0.28, y = seat.map { $0.minY + 4 } ?? room.minY + room.height * 0.65
        return CGPoint(x: min(max(x, room.minX + 30), room.maxX - 30), y: min(max(y, room.minY + room.height * 0.3), room.maxY - 60))
    }

    static func starPlace(_ t: Double, _ stage: HandoffStage) -> CGPoint {
        let hits = bounce(stage), end = middle(stage), s = stage.scale
        guard t > Beat.bounces else {
            let u = C.part(t, Beat.falls, Beat.bounces), start = CGPoint(x: Double(hits.x) + 190 * s, y: -46 * s)
            return CGPoint(x: C.mix(Double(start.x), Double(hits.x), u), y: C.mix(Double(start.y), Double(hits.y), C.fall(u)))
        }
        let u = C.part(t, Beat.bounces, Beat.bursts)
        var p = C.mix(hits, end, u)
        // Over the top of the way there, however low or high the hint is.
        p.y -= (90 * s + max(Double(end.y - hits.y), 0) * 0.5) * sin(.pi * u)
        return p
    }

    private static func star(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        let s = stage.scale, hits = bounce(stage)
        // What it knocks loose.
        let l = t - Beat.bounces, k = C.part(l, 0, 0.32)
        if k > 0, k < 1 {
            f.inFront.append(.ring(CGPoint(x: hits.x, y: hits.y + 20 * s), CGSize(width: (12 + 40 * C.out(k)) * s, height: (4 + 12 * C.out(k)) * s), width: 5 * (1 - k) * s, 0xFFC93C, 1 - k))
            if stage.hasParticles {
                for i in 0..<7 {
                    let a = -Double.pi * (0.1 + 0.8 * Double(i) / 6), r = (14 + 46 * C.out(k)) * s
                    f.inFront.append(.star(CGPoint(x: Double(hits.x) + cos(a) * r, y: Double(hits.y) + (18 + 26 * k * k) * s + sin(a) * r * 0.8), 7 * (1 - k) * s, turn: Double(i) + l * 6, 0xFF9F1A, 1))
                }
            }
        }
        guard t > Beat.falls, t < Beat.bursts + 0.05 else { return }
        if stage.hasParticles {
            for i in stride(from: 10, through: 1, by: -1) {
                let before = t - Double(i) * 0.016, k = Double(i)
                guard before > Beat.falls else { continue }
                f.inFront.append(.star(starPlace(before, stage), (20 - k * 1.6) * s, turn: before * 15.7, 0xFFC93C, 0.6 - k * 0.05))
            }
        }
        let p = starPlace(t, stage)
        // It draws itself together before it bursts, and is lost in the gold.
        let size = C.keys(t, .init(Beat.bursts - 0.1, 1), .init(Beat.bursts - 0.02, 0.82), .init(Beat.bursts + 0.05, 1.5, C.out)) * s, shown = 1 - C.part(t, Beat.bursts + 0.02, Beat.bursts + 0.05)
        f.inFront.append(.star(p, 30 * size, turn: t * 15.7, 0xFF9F1A, shown))
        f.inFront.append(.star(p, 20 * size, turn: t * 15.7, 0xFFF1A8, shown))
    }

    // MARK: The gold

    private static func flood(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard t > Beat.bursts, t < Beat.home else { return }
        let middle = middle(stage), reach = stage.reach(from: middle), far = reach * 1.08
        // Two paler ones run ahead of it, once.
        if t < Beat.flooded {
            for (hex, start, length) in [(UInt32(0xFFF6D6), Beat.bursts, 0.34), (0xFFE38A, Beat.bursts + 0.025, 0.4)] {
                f.rings.append(.disc(middle, far * C.out(C.part(t, start, start + length)), hex, 1))
            }
        }
        // Slow to go, and gone with a snap.
        let left = 1 - C.keys(C.part(t, Beat.drains, Beat.home), .init(0, 0), .init(1, 1, { u in u * u * (0.35 + 0.65 * u) }))
        let radius = far * C.out(C.part(t, Beat.bursts + 0.05, Beat.flooded)) * left
        guard radius > 0.1 else { return }
        f.flood = .init(host: .sol, area: .circle(middle, radius), middle: middle, radius: reach, rays: C.ramp(t, Beat.bursts + 0.05, Beat.bursts + 0.4), turn: t * 14)
    }

    /// Out of the burst, and what is left of the gold as it closes.
    private static func sparks(_ t: Double, _ stage: HandoffStage, _ f: inout HandoffFrame) {
        guard stage.hasParticles else { return }
        let c = middle(stage), s = stage.scale
        for i in 0..<16 {
            let v = C.part(t, Beat.comes + 0.02, Beat.comes + 0.66 + 0.06 * Double(i % 4)), a = Double(i) / 8 * .pi
            guard v > 0, v < 1 else { continue }
            let far = 70 + C.out(v) * Double(130 + i * 31 % 60)
            f.behind.append(.star(CGPoint(x: Double(c.x) + cos(a) * far * s, y: Double(c.y) + sin(a) * far * 1.08 * s), Double(9 + i * 5 % 7) * (1 - v) * s, turn: v * 3.5 + Double(i), i.isMultiple(of: 2) ? 0xFF8A1E : 0xFFFFFF, 1 - v * v))
        }
        let u = C.part(t, Beat.home - 0.04, Beat.home + 0.42)
        guard u > 0, u < 1 else { return }
        for i in 0..<10 {
            let a = Double(i) * 0.628 + 0.3, r = height(stage) * 0.42 + C.out(u) * 54 * s
            f.behind.append(.star(CGPoint(x: Double(c.x) + cos(a) * r, y: Double(c.y) + sin(a) * r), (i.isMultiple(of: 2) ? 9 : 6) * (1 - u) * s, turn: Double(i) * 0.35 + u, i.isMultiple(of: 2) ? 0xFFC83D : 0xFF9F1A, 1 - u * u))
        }
    }
}
