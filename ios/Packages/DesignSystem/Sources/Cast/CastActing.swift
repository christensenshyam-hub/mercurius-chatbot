import CoreGraphics
import Foundation

/// How each helper plays each cue, as a pure function of time. `t` is seconds
/// into the cue; `now` only drives breathing and blinks.
enum CastActing {
    /// The end of the longest gesture.
    static let actLength: TimeInterval = 3.2

    /// A glint that leaves Sol for the clue. In heights, from his middle.
    struct Spark: Equatable, Sendable {
        var x: Double
        var y: Double
        /// Middle to tip.
        var size: Double
        var turn: Double
    }

    struct Moment: Equatable, Sendable {
        var pose: CastPose
        /// Off their place, in heights.
        var shift = CGSize.zero
        var spark: Spark?
    }

    static func moment(_ member: CastMember, _ cue: CastCue, t: TimeInterval, now: TimeInterval) -> Moment {
        var m: Moment
        switch member {
        case .merc: return Moment(pose: CastPose())
        case .mina: m = Moment(pose: mina(cue, t))
        case .mars: m = Moment(pose: mars(cue, t))
        case .sol: m = sol(cue, t, now)
        }
        m.pose.time = now
        m.pose.blink = max(m.pose.blink, (1 - MercChoreography.eyeOpen(at: now)) / 0.88)
        return m
    }

    /// How long Mars listens before he only waits.
    static let listening: TimeInterval = 2.7

    /// The same cue as one picture, for Reduce Motion.
    static func still(_ member: CastMember, _ cue: CastCue) -> Moment {
        let hold: TimeInterval
        switch (member, cue) {
        case (.mina, .act): hold = 0.9
        case (.mars, .act): hold = 0.75
        case (.sol, .act): hold = 1
        case (_, .pleased): hold = 0.2
        default: hold = 60
        }
        var m = moment(member, cue, t: hold, now: 0)
        m.pose.time = 0
        m.pose.blink = 0
        m.pose.open = 0
        m.shift = .zero
        return m
    }

    // MARK: Mina

    private static func mina(_ cue: CastCue, _ t: Double) -> CastPose {
        var p = CastPose(smile: 0.82)
        switch cue {
        case .act:
            // A hand to her glasses, the lens glints, her eyes go along the
            // source, and she lets the arm down.
            let scan = pulse(t, 1.15, 1.38, 2.34, 2.62)
            p.gesture = pulse(t, 0.25, 0.74, 1.14, 1.64)
            p.glint = pulse(t, 0.77, 0.93, 0.95, 1.13)
            p.tilt = -4 * pulse(t, 0.34, 0.68, 1, 1.42) + 6 * pulse(t, 1.23, 1.59, 2.45, 2.85)
            p.lookX = scan * (-1 + 1.64 * ramp(t, 1.46, 2.22))
            p.lookY = scan
            p.smile -= 0.44 * scan
        case .working:
            // Along the lines and back, for as long as it takes.
            p.tilt = 5
            p.lookX = -0.2 - 0.8 * cos(t * 2 * .pi / 2.6)
            p.lookY = 1
            p.smile = 0.4
        case .speaking:
            p.lookX = 0.6
            p.lookY = 0.7
            p.tilt = 3
            p.smile = 0.6
        case .kind: kind(&p)
        case .pleased: nod(&p, t)
        case .ready: break
        }
        return p
    }

    // MARK: Mars

    private static func mars(_ cue: CastCue, _ t: Double) -> CastPose {
        var p = CastPose(smile: 0.86)
        switch cue {
        case .act:
            // His point, an open hand, and then he cocks his head and listens.
            let listens = pulse(t, 1.62, 2.01, 2.68, 3.17)
            p.gesture = pulse(t, 0.3, 0.71, 1.48, 1.95)
            p.lookX = -0.81 * pulse(t, 0.12, 0.25, 0.84, 1.05)
            p.lookY = 0.57 * pulse(t, 0.14, 0.34, 0.82, 1.06)
            p.tilt = -5 * pulse(t, 0.19, 0.47, 0.89, 1.23) + 7 * listens
            p.smile = 0.94 - 0.26 * listens
            p.open = 0.69 * pulse(t, 0.38, 0.56, 0.84, 1.17)
        case .working:
            p.tilt = 6
            p.lookX = -0.6
            p.lookY = -0.7
            p.smile = 0.6
        case .speaking:
            p.gesture = 0.85
            p.lookX = -0.4
            p.lookY = 0.4
            p.tilt = -3
        case .ready:
            // The hand comes down and he listens; then he only waits.
            let listens = 1 - ramp(t, 2.2, listening)
            p.tilt = 1.5 + 5.5 * listens
            p.smile -= 0.18 * listens
        case .kind:
            kind(&p)
            p.gesture = 0.7
        case .pleased: nod(&p, t)
        }
        return p
    }

    // MARK: Sol

    private static func sol(_ cue: CastCue, _ t: Double, _ now: Double) -> Moment {
        let hover = 0.013 * sin(now * 3.22)
        guard cue == .act else {
            var p = CastPose(smile: 0.8)
            if cue == .pleased { p.joy = pulse(t, 0.02, 0.14, 0.4, 0.55) }
            return Moment(pose: p, shift: CGSize(width: 0, height: -hover))
        }
        // Up, a look at the clue, one glint on its way there, and at rest.
        let perk = pulse(t, 0.12, 0.45, 0.48, 0.78), shows = pulse(t, 0.32, 0.66, 1.86, 2.36)
        var p = CastPose()
        p.gesture = perk
        p.lookX = 0.98 * pulse(t, 0.06, 0.36, 1.85, 2.11)
        p.lookY = 0.93 * shows
        p.tilt = -10 * perk + 6 * shows
        p.open = 0.62 * pulse(t, 0.28, 0.55, 0.8, 1.1)
        p.joy = 0.43 * pulse(t, 2.24, 2.37, 2.38, 2.56)
        var m = Moment(pose: p, shift: CGSize(width: 0.036 * shows - 0.041 * perk, height: -hover - 0.06 * perk))
        let glint = pulse(t, 0.465, 0.605, 0.81, 1.14), d = MercChoreography.easeOut((t - 0.465) / 0.655)
        // Down between his points, clear of the label at his side.
        if glint > 0.01 { m.spark = Spark(x: 0.32 + 0.05 * d, y: 0.04 + 0.37 * d * d, size: 0.092 * glint, turn: 0.36 * d) }
        return m
    }

    // MARK: Shared

    /// Softer eyes, lower, and no big smile.
    private static func kind(_ p: inout CastPose) {
        p.tilt = 5
        p.lookY = 0.35
        p.blink = 0.2
        p.smile = 0.55
    }

    /// One nod, over in half a second.
    private static func nod(_ p: inout CastPose, _ t: Double) {
        let down = MercChoreography.bump(t / 0.5)
        p.lookY = 0.9 * down
        p.tilt = 5 * down
        p.smile = 1
    }

    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { MercChoreography.ease((t - a) / (b - a)) }

    /// Up between `a` and `b`, down between `c` and `d`.
    static func pulse(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        ramp(t, a, b) * (1 - ramp(t, c, d))
    }
}

/// A helper in one frame, in the points of the page.
struct CastFigure: Equatable, Sendable {
    var member: CastMember
    /// Their soles; for Sol, who floats, the lowest tip.
    var x: Double
    var feet: Double
    /// The visible height.
    var height: Double
    var opacity = 1.0
    var moment: CastActing.Moment
}

/// Carries a helper from one cue to the next: always from the pose and size
/// last drawn, so nothing jumps and a newer event wins at once.
final class CastActor {
    private var member: CastMember?
    private var cue: CastCue = .ready
    private var play = 0
    private var since: TimeInterval = 0
    private var from: CastActing.Moment?
    private var last: CastActing.Moment?
    private var height: (goal: Double, from: Double, since: TimeInterval)?
    /// How far into its cue this one began.
    private var ahead: TimeInterval = 0
    /// Since when they rest, and for how long they have rested before: their
    /// breathing waits with them, and goes on from there.
    private var restsSince: TimeInterval?
    private var rested: TimeInterval = 0

    static let blend: TimeInterval = 0.24

    /// `play` goes up to start the same cue over. `rests`: someone else has
    /// the page. A gesture isn't finished first, and the picture they stop on
    /// has open eyes.
    func moment(_ member: CastMember, _ cue: CastCue, play: Int = 0, now: TimeInterval, isStill: Bool,
                rests: Bool = false) -> CastActing.Moment {
        if rests, restsSince == nil { restsSince = now }
        if !rests, let since = restsSince { (rested, restsSince) = (rested + now - since, nil) }
        if member != self.member {
            (self.member, self.cue, self.play, since) = (member, cue, play, now)
            (from, last, ahead) = (nil, nil, 0)
        } else if cue != self.cue || play != self.play {
            // A gesture that has begun is finished, unless something happens.
            let isFinishing = !rests && self.cue == .act && cue == .ready && play == self.play && now - since < CastActing.actLength
            if !isFinishing {
                // Mars's own gesture ends with listening: not twice.
                ahead = self.cue == .act && cue == .ready ? CastActing.listening : 0
                (self.cue, self.play, since, from) = (cue, play, now, last)
            }
        }
        if isStill {
            let m = CastActing.still(member, self.cue)
            (from, last) = (nil, m)
            return m
        }
        let t = max(now - since, 0)
        var m = CastActing.moment(member, self.cue, t: t + ahead, now: (restsSince ?? now) - rested)
        if rests { m.pose.blink = 0 }
        if let from, t < Self.blend + 0.05 {
            let u = MercRig.Progress(t, over: Self.blend + 0.05)
            m.pose = .mix(from.pose, m.pose, eyes: u.eyes, head: u.head, hand: u.arms)
            m.shift.width = from.shift.width + (m.shift.width - from.shift.width) * u.body
            m.shift.height = from.shift.height + (m.shift.height - from.shift.height) * u.body
        }
        last = m
        return m
    }

    /// The way from the size on the screen to `goal`.
    func height(_ goal: Double, now: TimeInterval, isStill: Bool) -> Double {
        guard let h = height, !isStill else {
            height = (goal, goal, now)
            return goal
        }
        let shown = h.from + (h.goal - h.from) * MercChoreography.resize(now - h.since)
        if h.goal != goal { height = (goal, shown, now) }
        return h.goal == goal ? shown : height.map { $0.from } ?? goal
    }

    /// Whether a gesture or a change is under way: full frame rate.
    func isBusy(now: TimeInterval) -> Bool { now - since < (cue == .act ? CastActing.actLength : 0.6) }
}
