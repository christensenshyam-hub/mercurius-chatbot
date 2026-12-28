import CoreGraphics
import Foundation

/// Where First Light is on a screen. The scene is written in design points,
/// on a canvas of 390 by 844; one scale and one offset put it on the phone,
/// so a small one gets the same picture.
struct FirstLightStage: Equatable, Sendable {
    /// The canvas the scene was designed on.
    static let reference = CGSize(width: 390, height: 844)
    /// The part of it that has to stay clear of the status bar and the home
    /// indicator.
    static let safe: ClosedRange<CGFloat> = 59...810
    /// Where the tagline starts.
    static let words: CGFloat = 575
    /// The letters' lower edge, and their size.
    static let baseline: CGFloat = 551
    static let lettering: CGFloat = 48

    var size: CGSize
    var scale: CGFloat
    /// The canvas's corner on the screen.
    var origin: CGPoint
    /// Where the sky's horizon is on the screen.
    var horizon: CGFloat
    /// The middle of the dot over the i, in the drawn wordmark. Design points.
    var dot: CGPoint
    /// His soles and height in the first screen's header, in points of the
    /// screen. Nil: there is no room for him there, and the scene dissolves.
    var header: Header?

    struct Header: Equatable, Sendable {
        var soles: CGPoint
        var visible: CGFloat
    }

    /// `room`: the screen without its bars. `words`: how tall the tagline is.
    /// `skip`: how much more than its usual 44 points Skip needs.
    static func scale(in room: CGSize, words: CGFloat = 20, skip: CGFloat = 0) -> CGFloat {
        let whole = min(room.width / reference.width, room.height / (safe.upperBound - safe.lowerBound), 1.35)
        // The words keep their size; the picture gives way to them.
        let left = (room.height - words - skip - 12) / (Self.words - safe.lowerBound)
        return max(min(whole, left), 0.3)
    }

    /// `screen`: all of it; `room`: the part without its bars.
    init(screen: CGSize, room: CGRect, words: CGFloat = 20, skip: CGFloat = 0, dot: CGPoint, header: Header?) {
        let s = Self.scale(in: room.size, words: words, skip: skip)
        size = screen
        scale = s
        // In the middle of the room, unless the words need its lower part.
        let middle = room.midY - s * (Self.safe.lowerBound + Self.safe.upperBound) / 2
        let lowest = room.maxY - 8 - words - s * Self.words
        origin = CGPoint(x: room.midX - s * Self.reference.width / 2, y: min(middle, lowest))
        // Under the group, and under the words where there are many.
        let wide = screen.width / Self.reference.width
        horizon = max(origin.y + 633 * s, min(origin.y + Self.words * s + words + 14 * wide, screen.height - 130 * wide))
        self.dot = dot
        self.header = header
    }

    /// A point of the canvas on this screen.
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }

    /// The night is as wide as the screen, whatever the picture's scale.
    var sky: (scale: CGFloat, top: CGFloat) {
        let wide = size.width / Self.reference.width
        return (wide, horizon - 633 * wide)
    }

    /// Him on the screen.
    func onScreen(_ figure: MercFigure) -> MercFigure {
        var f = figure
        f.x = Double(origin.x) + figure.x * Double(scale)
        f.feet = Double(origin.y) + figure.feet * Double(scale)
        f.height = figure.height * Double(scale)
        return f
    }
}

/// One frame of First Light, in design points.
struct FirstLightFrame: Equatable, Sendable {
    /// Mina, Mars (`y` is their soles) or Sol (`y` is his middle).
    struct Actor: Equatable, Sendable {
        var x: Double
        var y: Double
        var height: Double
        var opacity: Double
        /// How firmly they stand: their shadow.
        var ground = 0.0
        var pose: CastPose
    }

    struct Light: Equatable, Sendable {
        var place: CGPoint
        /// From the middle to a tip. 0 while Sol is the light.
        var radius: Double
        var turn: Double
        /// Where it has just been, newest last, and how bright that is.
        var trail: [CGPoint]
        var trailOpacity: Double
    }

    /// A flash and a few sparks where it is caught, sent on or set down.
    struct Flash: Equatable, Sendable {
        var place: CGPoint
        var age: Double
        var size: Double
        /// The last one, on the i, throws its sparks upward.
        var isLast: Bool
    }

    /// The night, and the plain cover over the first screen that it goes
    /// into. The cover only starts to go once the night has.
    var scenery = 1.0
    var cover = 1.0
    var merc: MercFigure?
    /// The dark under his feet. His own shadow takes over in the header.
    var mercGround = 0.0
    var mina: Actor?
    var mars: Actor?
    var sol: Actor?
    /// The way Sol went up from Merc's hand.
    var solTrail: [CGPoint] = []
    var solTrailOpacity = 0.0
    var light: Light?
    var flashes: [Flash] = []
    var flashOpacity = 1.0
    /// The violet air and the thin ring round the four of them.
    var air = 0.0
    var wordmark = 0.0
    /// How far under its place the wordmark still is.
    var wordmarkDrop = 0.0
    var tagline = 0.0
    var taglineDrop = 0.0
}

/// First Light, the opening of a first launch. Merc catches a spark, and it
/// wakes up as Sol. Sol's light goes on to Mina's book and Mars's shield, and
/// becomes the dot over the i in Mercurius. A pure function of the time since
/// it began, so a test, a still and the phone all see the same frame.
enum FirstLight {
    /// Seconds from the first frame.
    enum Cue {
        static let mercAppears = 0.465 / flight
        static let caught = 1.96
        static let flicked = 2.644
        static let sent = 3.31
        static let onBook = 4.04
        static let offBook = 4.245
        /// Under Merc's feet, on its way across.
        static let under = 4.606
        static let onShield = 4.965
        static let offShield = 5.136
        static let dotted = 5.715
        static let winks = 6.18
        static let leaves = 7.01
        static let reveals = 7.738
        static let end = 8.0
        /// Without a place in the header the picture only fades.
        static let dissolved = 7.72
        /// Merc's way in was timed on a clock of its own.
        static let flight = 2.252 / 1.96
    }

    static func duration(_ stage: FirstLightStage) -> TimeInterval {
        stage.header == nil ? Cue.dissolved : Cue.end
    }

    static func frame(_ t: TimeInterval, _ stage: FirstLightStage) -> FirstLightFrame {
        var f = FirstLightFrame()
        if stage.header == nil {
            f.scenery = 1 - ramp(t, 7.15, 7.5)
            f.cover = 1 - ramp(t, 7.5, Cue.dissolved)
        } else {
            f.scenery = 1 - ramp(t, 7.15, 7.708)
            f.cover = 1 - ramp(t, Cue.reveals, Cue.end)
        }
        f.air = pulse(t, 2.45, 4.96, 7.03, 7.546)
        f.wordmark = pulse(t, 4.964, 5.48, 7.026, 7.42)
        f.wordmarkDrop = 12 * (1 - ramp(t, 4.966, 5.475))
        f.tagline = pulse(t, 5.737, 6.037, Cue.leaves, 7.371)
        f.taglineDrop = 7 * (1 - ramp(t, 5.737, 6.037))

        f.mina = shown(mina(t))
        f.mars = shown(mars(t))
        f.sol = shown(sol(t))
        let merc = merc(t, stage)
        f.merc = merc.figure.opacity > 0 ? merc.figure : nil
        f.mercGround = merc.ground

        f.light = light(t, stage)
        if t > Cue.flicked, t < 3.33 {
            f.solTrail = trail(t, 0.19) { s in let a = sol(max(s, Cue.flicked)); return CGPoint(x: a.x, y: a.y) }
            f.solTrailOpacity = pulse(t, 2.643, 2.704, 2.91, 3.207)
        }
        f.flashOpacity = 1 - ramp(t, 7.026, 7.42)
        for (at, size) in [(Cue.caught, 26.0), (Cue.sent, 15), (Cue.onBook, 22), (Cue.onShield, 26), (Cue.dotted, 35)]
        where t >= at && t < at + 0.64 {
            f.flashes.append(.init(place: place(at, stage), age: t - at, size: size, isLast: at == Cue.dotted))
        }
        return f
    }

    private static func shown(_ actor: FirstLightFrame.Actor) -> FirstLightFrame.Actor? { actor.opacity > 0.001 ? actor : nil }

    // MARK: The light

    /// Where it is: on its own way, or held on the thing that has it.
    static func place(_ t: Double, _ stage: FirstLightStage) -> CGPoint {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch t {
        case ..<Cue.caught:
            let u = t * Cue.flight
            if u < 0.8 { return curve(part(u, 0, 0.8), p(53, 634), p(54, 546), p(292, 543), p(306, 342)) }
            if u < 1.389 { return curve(part(u, 0.8, 1.389), p(306, 342), p(326, 136), p(68, 131), p(81, 318)) }
            return curve(1 - pow(1 - part(u, 1.389, 2.252), 1.28), p(81, 318), p(60, 655), p(385, 334), inHand(Cue.caught))
        case ...Cue.flicked:
            return inHand(t)
        case ...Cue.sent:
            return tip(t)
        case ..<Cue.onBook:
            return curve(part(t, Cue.sent, Cue.onBook), tip(Cue.sent), p(132, 44), p(-45, 185), book(Cue.onBook))
        case ..<Cue.offBook:
            return book(t)
        case ..<Cue.under:
            return curve(part(t, Cue.offBook, Cue.under), book(Cue.offBook), p(4, 433), p(69, 489), p(199, 489))
        case ..<Cue.onShield:
            return curve(part(t, Cue.under, Cue.onShield), p(199, 489), p(328, 489), p(381, 436), shield(Cue.onShield))
        case ..<Cue.offShield:
            return shield(t)
        case ..<Cue.dotted:
            return curve(1 - pow(1 - part(t, Cue.offShield, Cue.dotted), 1.23), shield(Cue.offShield), p(392, 472), p(334, 482), stage.dot)
        default:
            return stage.dot
        }
    }

    /// Over his drawn hand, wherever the wrist takes it.
    static func inHand(_ t: Double) -> CGPoint {
        let f = messenger(t), hand = f.point(f.rig.rightArm.hand)
        return CGPoint(x: hand.x + 6, y: hand.y - 27 + 1.55 * sin(t * Cue.flight * 11))
    }

    static func tip(_ t: Double) -> CGPoint {
        let a = sol(t), p = SolArt.tip(a.pose, height: a.height)
        return CGPoint(x: a.x + p.x, y: a.y + p.y)
    }

    static func book(_ t: Double) -> CGPoint {
        let a = mina(t), p = MinaArt.star(a.pose, height: a.height)
        return CGPoint(x: a.x + p.x, y: a.y + p.y)
    }

    static func shield(_ t: Double) -> CGPoint {
        let a = mars(t), p = MarsArt.shield(a.pose, height: a.height)
        return CGPoint(x: a.x + p.x, y: a.y + p.y)
    }

    private static func light(_ t: Double, _ stage: FirstLightStage) -> FirstLightFrame.Light? {
        let left = 1 - ramp(t, 7.026, 7.42)
        guard left > 0 else { return nil }
        let energy = pulse(t, 1.89, 2.04, 2.55, 2.719) + pulse(t, 3.12, 3.29, 3.336, 3.48) + pulse(t, 4, 4.06, 4.11, 4.19)
            + pulse(t, 4.91, 4.991, 5.06, 5.169) + pulse(t, 5.622, 5.738, 5.802, 5.971)
        // Out while the spark has a face, and back as the light Sol sends.
        let shine = 1 - ramp(t, 2.025, 2.192) + ramp(t, 3.177, 3.301)
        let bright = 1 - ramp(t, 1.841, 2.144) + pulse(t, 3.312, 3.421, 4.026, 4.222) + pulse(t, 4.244, 4.397, 4.96, 5.1)
            + pulse(t, 5.135, 5.26, 5.666, 5.965)
        return .init(place: place(t, stage),
                     radius: (5.8 + 3.58 * ramp(t, 0.15, 0.85) + 2.7 * energy - 3.72 * ramp(t, 5.864, 6.126)) * shine,
                     turn: (1 - ramp(t, 5.52, 5.73)) * 0.187 * cos(7 * t),
                     trail: t < 5.96 && bright > 0.001 ? trail(t, t < 2.5 ? 0.29 : 0.2) { place(max($0, 0), stage) } : [],
                     trailOpacity: bright)
    }

    /// The last `delay` seconds of a way, newest last.
    private static func trail(_ t: Double, _ delay: Double, _ place: (Double) -> CGPoint) -> [CGPoint] {
        (0...46).map { place(t - (1 - Double($0) / 46) * delay) }
    }

    // MARK: Curves

    static func part(_ t: Double, _ a: Double, _ b: Double) -> Double { min(max((t - a) / (b - a), 0), 1) }

    /// 0 before `a`, 1 after `b`, smooth at both ends.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { MercChoreography.ease((t - a) / (b - a)) }

    /// Up from `a` to `b`, and down again from `c` to `d`.
    static func pulse(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        ramp(t, a, b) * (1 - ramp(t, c, d))
    }

    /// From key to key, smooth at each.
    static func keys(_ t: Double, _ keys: [(Double, Double)]) -> Double {
        for i in keys.indices.dropFirst() where t <= keys[i].0 {
            return mix(keys[i - 1].1, keys[i].1, ramp(t, keys[i - 1].0, keys[i].0))
        }
        return keys.last?.1 ?? 0
    }

    static func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }

    static func curve(_ t: Double, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGPoint {
        let u = CGFloat(t), w = 1 - u
        let i = w * w * w, j = 3 * u * w * w, k = 3 * u * u * w, l = u * u * u
        return CGPoint(x: i * a.x + j * b.x + k * c.x + l * d.x, y: i * a.y + j * b.y + k * c.y + l * d.y)
    }

    static func blink(_ t: Double, _ beats: Double...) -> Double {
        beats.map { pulse(t, $0 - 0.079, $0 - 0.006, $0 + 0.026, $0 + 0.125) }.max() ?? 0
    }
}

extension MercFigure {
    /// Where a point of his upper body is on the stage. As `Merc` draws it.
    func point(_ art: CGPoint) -> CGPoint {
        func turned(_ p: CGPoint, _ degrees: Double, about c: CGPoint) -> CGPoint {
            let a = degrees * .pi / 180, dx = p.x - c.x, dy = p.y - c.y
            return CGPoint(x: c.x + dx * CGFloat(cos(a)) - dy * CGFloat(sin(a)), y: c.y + dx * CGFloat(sin(a)) + dy * CGFloat(cos(a)))
        }
        var p = turned(art, rig.lean, about: MercRig.waist)
        p.y += rig.crouch
        p = CGPoint(x: 80 + (p.x - 80) * rig.stretchX, y: 180 + (p.y - 180) * rig.stretchY)
        p = turned(p, rig.tilt, about: CGPoint(x: 80, y: 0.94 * 180))
        p.y -= rig.lift
        p = turned(p, spin, about: CGPoint(x: 80, y: 90))
        let scale = height / 180
        return CGPoint(x: x + (Double(p.x) - 80) * scale, y: y + (Double(p.y) - 90) * scale)
    }
}
