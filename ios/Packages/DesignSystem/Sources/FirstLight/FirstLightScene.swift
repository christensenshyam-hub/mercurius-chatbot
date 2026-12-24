import CoreGraphics
import Foundation

/// The places First Light plays between, measured from the page once it is
/// laid out. Points of the whole screen.
struct FirstLightStage: Equatable, Sendable {
    /// The canvas the scene was designed on. Sizes and paths scale from it.
    static let reference = CGSize(width: 390, height: 844)
    /// How tall Merc stands on it, wing tips to soles.
    static let standing: CGFloat = 243

    var size: CGSize
    /// Where his soles are when he has landed, and how tall he is then.
    var stand: CGPoint
    var height: CGFloat
    /// The dot over the i, in the drawn wordmark.
    var dot: CGRect
    /// His soles and height in the first screen's header. Nil: there is no
    /// room for him there, and the scene dissolves instead.
    var header: Header?

    struct Header: Equatable, Sendable {
        var soles: CGPoint
        var visible: CGFloat
    }

    /// One size for everything, so a small phone gets the same picture.
    var scale: CGFloat { height / Self.standing }

    /// A point of the reference canvas on this screen.
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: size.width / 2 + (x - Self.reference.width / 2) * size.width / Self.reference.width,
                y: y * size.height / Self.reference.height)
    }

    /// The planet: only the top of it is on the screen.
    var planet: (center: CGPoint, radius: CGFloat) {
        let radius = size.width * 1.72
        var top = point(262, 772)
        // On a wide screen the edge falls away faster than the screen is tall:
        // up, so that the sun still comes over it.
        top.y = min(top.y, size.height * 0.975 - size.width * 0.0784)
        return (CGPoint(x: top.x, y: top.y + radius), radius)
    }

    /// Where the sun is about to come up: low on the planet's left edge.
    var sunrise: CGPoint {
        let planet = planet, x = point(62, 0).x, dx = x - planet.center.x
        return CGPoint(x: x, y: planet.center.y - (planet.radius * planet.radius - dx * dx).squareRoot())
    }
}

/// One frame of First Light.
struct FirstLightFrame: Equatable, Sendable {
    struct Spark: Equatable, Sendable {
        var x: Double
        var y: Double
        /// Tip to tip.
        var size: Double
        var opacity = 1.0
        /// Where it has just been, newest first: a taper of light.
        var trail: [CGPoint] = []
    }

    var merc: MercFigure?
    var spark: Spark?
    /// The night, the planet and the stars. They cover the first screen.
    var sky = 0.0
    /// The light on the horizon, 0 to 1.
    var sunrise = 0.0
    var wordmark = 0.0
    /// The dot over the i, once the spark has become it.
    var dot = 0.0
    /// The star that flashes on it, 0 to 1 and back.
    var glint = 0.0
    var tagline = 0.0
}

/// First Light, the opening of a first launch: Merc brings the missing dot
/// over the i in Mercurius. A pure function of the time since it began, so
/// a test, a still and the phone all see the same frame.
enum FirstLight {
    // MARK: When

    /// Seconds from the first frame.
    enum Cue {
        static let mercAppears = 0.46
        static let brakes = 1.89
        static let landed = 2.55
        static let inHand = 2.25
        static let winks = 2.79
        static let flicks = 3.28
        static let dotted = 3.89
        static let fades = 5.0
        static let leaves = 5.15
        static let end = 5.8
        /// Without a place in the header the picture only fades.
        static let dissolved = 5.4
    }

    static func duration(_ stage: FirstLightStage) -> TimeInterval {
        stage.header == nil ? Cue.dissolved : Cue.end
    }

    // MARK: A frame

    static func frame(_ t: TimeInterval, _ stage: FirstLightStage) -> FirstLightFrame {
        var f = FirstLightFrame()
        // With no place for him below he goes with the lettering, and then the
        // night: the question never shows through him. Else it waits until his
        // feet are over its heading.
        f.sky = stage.header == nil ? 1 - ramp(t, 5.2, Cue.dissolved) : 1 - ramp(t, 5.62, Cue.end)
        f.sunrise = ramp(t, 0, 0.34)
        let lettering = 1 - ramp(t, Cue.fades, 5.22)
        f.wordmark = ramp(t, 2.6, 3.0) * lettering
        f.dot = t >= Cue.dotted ? lettering : 0
        f.glint = MercChoreography.bump((t - Cue.dotted) / 0.42)
        f.tagline = ramp(t, 4.05, 4.5) * lettering
        f.merc = merc(t, stage)
        if stage.header == nil { f.merc?.opacity = lettering }
        f.spark = spark(t, stage)
        return f
    }

    // MARK: Merc

    static func merc(_ t: Double, _ stage: FirstLightStage) -> MercFigure? {
        guard t >= Cue.mercAppears else { return nil }
        var f = body(t, stage)
        // His eyes are on the spark, and a moment ahead of it.
        if t < 2.62 {
            watch(place(t + 0.09, stage), with: &f, by: 1 - ramp(t, 2.46, 2.62))
        } else if t >= Cue.flicks - 0.04, t < 4.3 {
            watch(t < Cue.dotted - 0.05 ? place(t + 0.05, stage) : CGPoint(x: stage.dot.midX, y: stage.dot.midY),
                  with: &f, by: ramp(t, Cue.flicks - 0.04, Cue.flicks + 0.08) * (1 - ramp(t, 4.12, 4.3)))
        }
        return f
    }

    /// Him without his eyes: the spark in his hand hangs on this, and his
    /// eyes on the spark.
    private static func body(_ t: Double, _ stage: FirstLightStage) -> MercFigure {
        let s = Double(stage.scale)
        let full = Double(stage.height) / Double(MercSpec.visibleShare)
        var f = MercFigure(x: Double(stage.stand.x), feet: Double(stage.stand.y), height: full)

        if t < Cue.brakes {
            let p = flight(t, stage)
            f.height = p.height
            f.x = p.x
            f.feet = p.y + f.height * (Double(MercSpec.solesShare) - 0.5)
            f.spin = heading(t, stage)
            f.rig = flying(t, turn: heading(t + 0.05, stage) - heading(t - 0.05, stage))
            f.opacity = ramp(t, Cue.mercAppears, Cue.mercAppears + 0.08)
        } else {
            land(t, s, full, &f)
            hold(t, &f.rig)
            if let header = stage.header, t > Cue.leaves - 0.12 { leave(t, header, &f) }
        }
        return f
    }

    /// The way up, of the middle of him: out of the sunrise to the right,
    /// round, and in to the middle. He comes nearer all the way, so he grows
    /// faster the nearer he is.
    private static func flight(_ t: Double, _ stage: FirstLightStage) -> (x: Double, y: Double, height: Double) {
        let u = clamp((t - Cue.mercAppears) / (Cue.brakes - Cue.mercAppears))
        // Off at once, and no speed left where he brakes: the spark's trail
        // had a kink there.
        let p = 1 - pow(1 - u, 1.7)
        let s = Double(stage.scale), near = 248 * s / Double(MercSpec.visibleShare), far = near * 15 / 248
        let height = far * pow(near / far, MercChoreography.ease(u * 0.92 + 0.08 * u * u))
        let end = CGPoint(x: stage.stand.x, y: stage.stand.y - CGFloat(near) * (MercSpec.solesShare - 0.5) - CGFloat(26 * s))
        let a = stage.sunrise, b = stage.point(238, 800), c = stage.point(392, 452)
        func at(_ v: Double, _ i: Double, _ j: Double, _ k: Double, _ l: Double) -> Double {
            let w = 1 - v
            return w * w * w * i + 3 * w * w * v * j + 3 * w * v * v * k + v * v * v * l
        }
        return (at(p, a.x, b.x, c.x, end.x), at(p, a.y, b.y, c.y, end.y), height)
    }

    /// Head first along his way, and upright again by the time he brakes.
    private static func heading(_ t: Double, _ stage: FirstLightStage) -> Double {
        let a = flight(max(t - 0.02, Cue.mercAppears), stage), b = flight(max(t, Cue.mercAppears) + 0.02, stage)
        let way = atan2(b.x - a.x, a.y - b.y) * 180 / .pi
        return min(max(way * 0.8, -40), 62) * (1 - ramp(t, 1.42, 1.86))
    }

    /// One arm out after the spark, the other along his side, his feet
    /// trailing round every bend.
    private static func flying(_ t: Double, turn: Double) -> MercRig {
        var r = MercRig()
        r.smile = 0.7
        r.brow = 1
        r.rightArm = MercArm(shoulder: CGPoint(x: 104, y: 100), upper: 146, fore: 160, open: 0.5, depth: .front)
        r.leftArm = MercArm(shoulder: CGPoint(x: 104.5, y: 102), upper: 34, fore: 22)
        let beat = (t - Cue.mercAppears) / 0.235 * 2 * .pi
        r.wings = 14 - 17 * cos(beat)
        r.tipLeft = -9 * sin(beat - 0.5)
        r.tipRight = r.tipLeft
        let trail = min(max(-turn * 0.9, -24), 24)
        r.leftLeg = trail + 9 * sin(beat / 2) - 8
        r.rightLeg = trail - 9 * sin(beat / 2) - 14
        r.head = min(max(turn * 0.35, -9), 9)
        r.shadowOpacity = 0
        return r
    }

    /// Wings out one after the other, down, and his knees give.
    private static func land(_ t: Double, _ s: Double, _ full: Double, _ f: inout MercFigure) {
        let touch = 2.13
        let fall = clamp((t - Cue.brakes) / (touch - Cue.brakes))
        f.feet -= 26 * s * (1 - fall * fall)
        f.height = full * (1 + (248.0 / 243 - 1) * (1 - ramp(t, 2.0, 2.4)))
        var r = MercRig.mix(flying(Cue.brakes, turn: 0), palm, MercRig.Progress(t - Cue.brakes, over: 0.36))
        // Behind him while he falls, under him when he touches.
        let down = 1 - ramp(t, 1.95, touch - 0.02)
        r.leftLeg = 15 * down * ramp(t, Cue.brakes - 0.1, 1.97) - 10 * (1 - ramp(t, Cue.brakes, 1.97))
        r.rightLeg = r.leftLeg + 6 * down
        r.crouch = CGFloat(11 * MercChoreography.bump((t - touch) / 0.34)) - CGFloat(1.5 * MercChoreography.bump((t - touch - 0.34) / 0.2))
        r.wingLeft += 34 * brake(t - 1.86)
        r.wingRight += 34 * brake(t - 1.94)
        r.tipLeft = 12 * MercChoreography.bump((t - 1.95) / 0.3)
        r.tipRight = 12 * MercChoreography.bump((t - 2.03) / 0.3)
        // Wide and faint under him in the air; small and dark once he stands.
        r.shadowOpacity = ramp(t, 1.95, touch)
        r.shadowScale = CGFloat(1.55 - 0.55 * ramp(t, 1.95, touch + 0.04))
        f.rig = r
    }

    private static func brake(_ t: Double) -> Double {
        t < 0.12 ? MercChoreography.easeOut(t / 0.12) : 1 - MercChoreography.spring(t - 0.2, response: 0.42, damping: 0.62)
    }

    /// The hand out with the palm up, for the spark to hang over.
    static let palm: MercRig = {
        var r = MercRig()
        r.look = CGSize(width: 0, height: 1)
        r.brow = 1
        r.smile = 0.7
        r.wings = 4
        r.head = -3
        r.rightArm = .reach(CGPoint(x: 132, y: 98), from: CGPoint(x: 104, y: 106), wrist: -28, open: 1)
        return r
    }()

    /// From the wink to the flick, and the hand down again.
    private static func hold(_ t: Double, _ r: inout MercRig) {
        // Up at the viewer, and the wink.
        let meets = ramp(t, 2.5, 2.7) * (1 - ramp(t, 3.1, 3.24))
        r.look.height -= CGFloat(1.5 * meets)
        r.head += 7 * meets
        r.smile += CGFloat(0.3 * meets)
        r.wink = CGFloat(ramp(t, Cue.winks - 0.08, Cue.winks) * (1 - ramp(t, Cue.winks + 0.14, Cue.winks + 0.24)))
        r.brow += CGFloat(1.4 * MercChoreography.bump((t - 2.7) / 0.36))

        // Down with it, then up from the wrist: the forearm leads, the hand
        // comes after it, and both run on.
        let dip = ramp(t, 3.02, 3.24)
        let throwing = MercChoreography.easeOut((t - 3.24) / 0.12)
        let after = ramp(t, 3.42, 3.7)
        r.rightArm.fore += -20 * dip + 62 * throwing - 30 * after
        r.rightArm.upper += -7 * dip + 24 * throwing - 12 * after
        r.rightArm.wrist += 16 * dip - 10 * ramp(t, 3.24, 3.29) + 44 * MercChoreography.easeOut((t - 3.28) / 0.13) - 40 * after
        r.crouch += CGFloat(3.5 * dip - 5 * throwing + 1.5 * after)
        r.lean += -2.5 * dip + 3.5 * throwing - 1 * after

        // It lands. One wing, then the other; a smile; the arm comes down.
        if t > Cue.dotted {
            let u = MercRig.Progress(t - Cue.dotted - 0.12, over: 0.5)
            r = .mix(r, MercSpec.Pose.listening, u)
            r.smile += CGFloat(0.3 * ramp(t, 3.92, 4.05) * (1 - ramp(t, 4.75, 4.95)))
            r.happy = CGFloat(ramp(t, 4.3, 4.36) * (1 - ramp(t, 4.7, 4.76)))
            r.wingLeft += 20 * perk(t - Cue.dotted)
            r.wingRight += 20 * perk(t - Cue.dotted - MercSpec.click)
            r.look.height += CGFloat(3 * MercChoreography.bump((t - 4.3) / 0.26))
        }
    }

    private static func perk(_ t: Double) -> Double {
        t <= 0 ? 0 : t < 0.09 ? MercChoreography.easeOut(t / 0.09) : 1 - MercChoreography.spring(t - 0.09, response: 0.34)
    }

    /// Up into the header, the same Merc, and still the moment he is there.
    private static func leave(_ t: Double, _ header: FirstLightStage.Header, _ f: inout MercFigure) {
        let dip = MercChoreography.bump((t - Cue.leaves + 0.12) / 0.2)
        f.rig.crouch += CGFloat(7 * dip)
        f.rig.wings -= 10 * dip
        guard t > Cue.leaves else { return }
        let u = clamp((t - Cue.leaves) / (Cue.end - Cue.leaves))
        // Quickly off, and a long soft stop.
        let p = u * u * (3 - 2 * u) * 0.25 + (1 - pow(1 - u, 3)) * 0.75
        let goal = Double(header.visible) / Double(MercSpec.visibleShare)
        f.x += (Double(header.soles.x) - f.x) * p
        f.feet += (Double(header.soles.y) - f.feet) * p
        f.height += (goal - f.height) * p
        let air = ramp(u, 0, 0.12) * (1 - ramp(u, 0.72, 0.9))
        f.rig.wings += 15 * sin(u * 5 * .pi) * MercChoreography.bump(u)
        f.rig.leftLeg = 9 * air
        f.rig.rightLeg = 15 * air
        // Up with his eyes and his head: the face can't slide under the band.
        f.rig.look.height -= CGFloat(0.8 * air)
        f.rig.gaze.height -= CGFloat(2.4 * air)
        f.rig.head -= 4 * air
        f.rig.shadowOpacity = 1 - ramp(u, 0, 0.08) * (1 - ramp(u, 0.8, 0.96))
        f.rig.crouch += CGFloat(4 * MercChoreography.bump((u - 0.82) / 0.18))
    }

    /// Turns his face to `target`.
    private static func watch(_ target: CGPoint, with f: inout MercFigure, by amount: Double) {
        let face = f.point(CGPoint(x: 80, y: 60))
        var dx = Double(target.x) - Double(face.x), dy = Double(target.y) - Double(face.y)
        let turn = -f.spin * .pi / 180
        (dx, dy) = (dx * cos(turn) - dy * sin(turn), dx * sin(turn) + dy * cos(turn))
        let far = max(hypot(dx, dy), 0.001), near = min(far / (f.height * 0.4), 1)
        let x = dx / far * near, y = dy / far * near
        f.rig.gaze = f.rig.gaze.to(CGSize(width: 3 * x, height: 2.8 * y), amount)
        f.rig.look = f.rig.look.to(CGSize(width: 4 * x, height: y < 0 ? 1.6 * y : 3.5 * y), amount)
        f.rig.head += (6 * x + (y < 0 ? -4 : 3) * abs(y)) * amount
    }

    // MARK: The spark

    private static func spark(_ t: Double, _ stage: FirstLightStage) -> FirstLightFrame.Spark? {
        guard t < Cue.dotted else { return nil }
        let s = Double(stage.scale), p = place(t, stage)
        var size = (13 + 13 * ramp(t, 0.1, 0.5) + 8 * ramp(t, 1.5, 2.25)) * s
        // It takes the size of the dot as it comes down on it.
        size += (Double(stage.dot.width) * 1.5 - size) * ramp(t, 3.62, Cue.dotted)
        var spark = FirstLightFrame.Spark(x: p.x, y: p.y, size: size, opacity: ramp(t, 0, 0.12))
        // No longer than the spark is quick: a still one has none.
        let start = t > Cue.flicks ? Cue.flicks : 0
        spark.trail = stride(from: 0, through: 12, by: 1).map { place(max(t - Double($0) * 0.013, start), stage) }
        return spark
    }

    static func place(_ t: Double, _ stage: FirstLightStage) -> CGPoint {
        let s = Double(stage.scale)
        if t < Cue.mercAppears {
            // Off the horizon, slowly at first.
            let from = stage.sunrise, to = round(Cue.mercAppears, stage)
            let u = ramp(t, 0.06, Cue.mercAppears)
            return CGPoint(x: from.x + (to.x - from.x) * u * u, y: from.y + (to.y - from.y) * u)
        }
        if t < Cue.inHand {
            return round(t, stage).to(overPalm(t, stage), ramp(t, 2.03, Cue.inHand))
        }
        let away = 3.3
        if t < away { return overPalm(t, stage) }
        // Up and out to the right, over the top, and down on the i.
        let from = overPalm(away, stage), dot = CGPoint(x: stage.dot.midX, y: stage.dot.midY)
        let edge = Double(stage.size.width) - 26 * s
        let a = CGPoint(x: min(from.x + 62 * s, edge), y: from.y - 150 * s)
        let b = CGPoint(x: min(dot.x + 118 * s, edge + 20 * s), y: dot.y - 190 * s)
        let v = clamp((t - away) / (Cue.dotted - away))
        // It hangs a little at the top.
        let u = v + 0.07 * sin(v * 2 * .pi), w = 1 - u
        func at(_ i: CGFloat, _ j: CGFloat, _ k: CGFloat, _ l: CGFloat) -> CGFloat {
            w * w * w * i + 3 * w * w * u * j + 3 * w * u * u * k + u * u * u * l
        }
        return CGPoint(x: at(from.x, a.x, b.x, dot.x), y: at(from.y, a.y, b.y, dot.y))
    }

    /// Round Merc: ahead of him, over his head, down his other side and under
    /// his feet, never in front of him.
    private static func round(_ t: Double, _ stage: FirstLightStage) -> CGPoint {
        let s = Double(stage.scale)
        let m = t < Cue.brakes ? flight(t, stage) : { () -> (x: Double, y: Double, height: Double) in
            let f = body(t, stage)
            return (f.x, f.y, f.height)
        }()
        // Degrees, 0 to his right, -90 over his head.
        let turn = -52 - 38 * ramp(t, 0.7, 1.42) - 180 * ramp(t, 1.34, 2.0) - 75 * ramp(t, 1.9, 2.25)
        let reach = max(m.height * (0.68 + 0.14 * (1 - ramp(t, 1.2, 1.6))), 58 * s)
        let a = turn * .pi / 180
        return CGPoint(x: m.x + cos(a) * reach * 0.86, y: m.y + sin(a) * reach)
    }

    /// Just over his palm, wherever the wrist takes it.
    private static func overPalm(_ t: Double, _ stage: FirstLightStage) -> CGPoint {
        let f = body(max(t, Cue.brakes), stage)
        let arm = f.rig.rightArm, a = (arm.fore + arm.wrist) * .pi / 180
        let palm = CGPoint(x: arm.hand.x + 6 * sin(a), y: arm.hand.y + 6 * cos(a))
        let p = f.point(palm), up = f.height / 180
        return CGPoint(x: p.x + 1 * up, y: p.y - (23 + 1.6 * sin((t - Cue.inHand) * 5)) * up)
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    /// 0 before `a`, 1 after `b`, smooth at both ends.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { MercChoreography.ease((t - a) / (b - a)) }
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

private extension CGPoint {
    func to(_ other: CGPoint, _ u: Double) -> CGPoint {
        CGPoint(x: x + (other.x - x) * CGFloat(u), y: y + (other.y - y) * CGFloat(u))
    }
}

private extension CGSize {
    func to(_ other: CGSize, _ u: Double) -> CGSize {
        CGSize(width: width + (other.width - width) * CGFloat(u), height: height + (other.height - height) * CGFloat(u))
    }
}
