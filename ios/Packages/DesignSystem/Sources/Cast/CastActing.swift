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
        // Daily Debate's cues are Mars's alone.
        var cue = cue
        if member != .mars, case .debate = cue { cue = .ready }
        switch member {
        case .merc: return Moment(pose: CastPose())
        case .mina: m = Moment(pose: mina(cue, t))
        case .mars: m = Moment(pose: mars(cue, t))
        case .sol: m = sol(cue, t, now)
        case .luna: m = Moment(pose: luna(cue, t, now))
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
        case (.mars, .debate(.cross)): hold = 1.05
        case (.sol, .act): hold = 1
        case (.luna, .act): hold = 1.5
        case (.luna, _): hold = 60
        case (_, .pleased): hold = 0.2
        default: hold = 60
        }
        var m = moment(member, cue, t: hold, now: 0)
        m.pose.time = 0
        m.pose.blink = 0
        // In Daily Debate he laughs, or cheers, for as long as he is shown.
        if case .debate = cue {} else { m.pose.open = 0 }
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
        case .ready, .debate: break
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
        case .debate(let beat): return debate(beat, t)
        }
        return p
    }

    // MARK: Mars, in Daily Debate

    /// The website's numbers (`marketing/cast.js`). The student is below him
    /// or to his right, so that is where he looks.
    private static func debate(_ beat: DebateBeat, _ t: Double) -> CastPose {
        var p = CastPose(smile: 0.86)
        switch beat {
        case .cross:
            let a = jump(t, 0, 0.22, 13), b = jump(t, 0.24, 0.2, 8)
            p = mars(.act, t - 0.3)
            p.hop = a.hop + b.hop
            p.squash = a.squash + b.squash
        case .speaking:
            p.gesture = 0.85
            p.lookX = 0.4
            p.lookY = 0.4
            p.tilt = -3
            p.open = talk(t, 0.45, 1.9)
        case .listening:
            p.tilt = 7
            p.lookX = 0.35
            p.lookY = 0.8
            p.smile = 0.68
        case .working:
            p.tilt = 6 + 1.5 * sin(t * 1.7)
            p.lookX = -0.6 * cos(t * 1.1)
            p.lookY = -0.75
            p.smile = 0.5
        case .green:
            let up = jump(t, 0.1, 0.42, 30)
            p.hop = up.hop
            p.squash = up.squash
            p.guarding = -0.3 * ramp(t, 0.02, 0.26)
            p.gesture = 1.45 * ramp(t, 0.02, 0.26)
            p.tilt = -6 * ramp(t, 0.05, 0.3)
            p.lookX = 0.3
            p.smile = 1
            p.open = max(0.85 * ramp(t, 0.05, 0.25) - 0.1 * ramp(t, 1, 1.3), 0)
        case .yellow:
            p.guarding = ramp(t, 0.05, 0.3) + 0.12 * MercChoreography.bump((t - 0.3) / 0.22)
            p.tilt = 9 * ramp(t, 0.15, 0.5)
            p.lookX = 0.7
            p.lookY = 0.1
            p.smile = 0.45
            p.squash = 0.04 * MercChoreography.bump((t - 0.05) / 0.35)
            p.open = talk(t, 0.75, 1.9)
        case .gray:
            p.guarding = -0.15 * ramp(t, 0.05, 0.4)
            p.lean = 6 * ramp(t, 0.05, 0.5)
            p.gesture = 0.5 * ramp(t, 0.2, 0.5)
                + 0.22 * (MercChoreography.bump((t - 0.55) / 0.3) + MercChoreography.bump((t - 0.9) / 0.3))
            p.lookX = 0.55
            p.lookY = 0.9
            p.tilt = 5 * ramp(t, 0.1, 0.5)
            p.smile = 0.75
            p.open = talk(t, 0.75, 1.9)
        case .finish:
            let a = jump(t, 0.12, 0.42, 30), b = jump(t, 0.62, 0.34, 16)
            p.hop = a.hop + b.hop
            p.squash = a.squash + b.squash
            p.gesture = 1.5 * ramp(t, 0.02, 0.28)
            p.guarding = -0.45 * ramp(t, 0.05, 0.3)
            p.tilt = 4 * ramp(t, 0.05, 0.4)
            p.smile = 1
            p.open = 0.6 * ramp(t, 0.05, 0.25)
        case .calm:
            // The tilt is what makes his slanted mouth level.
            p.smile = 0.28
            p.tilt = 8
        }
        return p
    }

    /// Where only his head shows there is no arm, shield or hop to tell his
    /// reactions apart, so his face does it: green laughs, yellow looks away
    /// with a flat mouth, gray looks down at the student's box, eyes soft.
    static func headOnly(_ cue: CastCue, _ pose: CastPose) -> CastPose {
        var p = pose
        (p.hop, p.lean, p.squash, p.guarding, p.gesture) = (0, 0, 0, 0, 0)
        switch cue {
        case .debate(.yellow): (p.tilt, p.lookX, p.lookY, p.smile) = (-8, -1, -0.2, 0.3)
        case .debate(.gray): (p.tilt, p.lookX, p.lookY, p.smile, p.blink) = (8, 0.5, 1, 0.85, 0.4)
        default: break
        }
        return p
    }

    /// A mouth that is talking, from `a` to `b`.
    private static func talk(_ t: Double, _ a: Double, _ b: Double) -> Double {
        pulse(t, a, a + 0.12, b - 0.15, b) * (0.3 + 0.32 * abs(sin((t - a) * 9.5)))
    }

    /// A mouth in the middle of a line, 0 to 1: no two words open it alike.
    static func mouth(_ t: Double) -> Double { 0.15 + 0.8 * abs(sin(t * 16.4)) * (0.65 + 0.35 * sin(t * 5.8)) }

    /// Up and down again in `d` seconds, with a dip before and after.
    private static func jump(_ t: Double, _ a: Double, _ d: Double, _ high: Double) -> (hop: Double, squash: Double) {
        let u = (t - a) / d
        return (high * MercChoreography.bump(u),
                0.07 * (MercChoreography.bump((u + 0.3) / 0.3) + MercChoreography.bump((u - 1) / 0.35))
                    - 0.03 * MercChoreography.bump(u))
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
        if glint > 0.01 { m.spark = Spark(x: 0.28 + 0.04 * d, y: 0.04 + 0.37 * d * d, size: 0.092 * glint, turn: 0.36 * d) }
        return m
    }

    // MARK: Luna

    /// Her six poses, as the design times them: welcome (`act`), listening
    /// (`ready`), thinking, replying and reflection. The sixth, for an earlier
    /// line, is `CastPose.still`. No opinion is right here, so she has one
    /// quiet reflection for `kind` and `pleased`: never a cheer.
    private static func luna(_ cue: CastCue, _ t: Double, _ now: Double) -> CastPose {
        var p = CastPose()
        switch cue {
        case .debate: break
        case .act:
            // The star goes up once with a smile; then she waits a moment,
            // and listens.
            let waits = 1 - ramp(t, 2.3, 2.9), hair = pulse(t, 0.11, 0.42, 0.48, 0.8)
            p.gesture = 0.19 * waits + 0.81 * pulse(t, 0.02, 0.34, 0.43, 0.8)
            p.tilt = 2 * waits
            p.lookX = 0.25 * waits - 1.15 * pulse(t, 0, 0.11, 0.22, 0.38)
            p.lookY = 0.6 * pulse(t, 0, 0.12, 0.24, 0.4)
            p.hair = -3 * hair
            p.glint = pulse(t, 0.25, 0.39, 0.43, 0.68)
            p.open = 0.63 * pulse(t, 0.28, 0.4, 0.5, 0.72)
        case .ready:
            p.sway = sin(2.7 * now)
            p.bob = 1.55 * sin(3 * now)
            p.hair = -1.7 - 3 * sin(2 * now - 0.6)
            p.lookX = 0.27 * sin(1.6 * now)
        case .working:
            p.gesture = 0.5
            p.tilt = -4
            p.lookX = -1
            p.lookY = 0.9
            p.hair = -1.5 - pulse(t, 0.14, 0.2, 0.21, 0.28)
        case .speaking:
            p.gesture = 0.7 + 0.26 * pulse(t, 0.05, 0.17, 0.18, 0.3)
            p.tilt = 6
            p.lookX = 0.7
            p.lookY = 0.1 + 0.67 * pulse(t, 0, 0.09, 0.11, 0.21)
            p.bob = 4 * pulse(t, 0.02, 0.14, 0.15, 0.3)
            p.hair = -2.1
        case .kind, .pleased:
            p.gesture = 0.36 + 0.5 * pulse(t, 0, 0.24, 0.31, 0.64)
            p.tilt = 8 + 5 * pulse(t, 0.06, 0.32, 0.36, 0.64)
            p.lookX = 0.25
            p.hair = -1.1 - 3 * pulse(t, 0.12, 0.35, 0.4, 0.64)
            p.glint = pulse(t, 0.2, 0.34, 0.37, 0.59)
        }
        return p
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
    /// has open eyes. `isOver`: this cue has been played already, so they
    /// start in the pose it ends in. `headOnly`: only their head shows.
    func moment(_ member: CastMember, _ cue: CastCue, play: Int = 0, now: TimeInterval, isStill: Bool,
                rests: Bool = false, isOver: Bool = false, headOnly: Bool = false) -> CastActing.Moment {
        if rests, restsSince == nil { restsSince = now }
        if !rests, let since = restsSince { (rested, restsSince) = (rested + now - since, nil) }
        if member != self.member {
            (self.member, self.cue, self.play, since) = (member, cue, play, isOver ? now - 60 : now)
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
            var m = CastActing.still(member, self.cue)
            if headOnly { m.pose = CastActing.headOnly(self.cue, m.pose) }
            (from, last) = (nil, m)
            return m
        }
        let t = max(now - since, 0)
        var m = CastActing.moment(member, self.cue, t: t + ahead, now: (restsSince ?? now) - rested)
        if rests { m.pose.blink = 0 }
        if headOnly { m.pose = CastActing.headOnly(self.cue, m.pose) }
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
