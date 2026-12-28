import CoreGraphics
import Foundation

/// What the four of them do in First Light, in design points and seconds.
extension FirstLight {
    // MARK: Merc

    /// How he holds himself, in the words of the design. `pose` turns it into
    /// his joints.
    private struct Act {
        /// -1 to 1: his head round to the viewer's right, his eyes right and
        /// down.
        var turn = 0.0, lookX = 0.0, lookY = 0.0
        /// Degrees.
        var tilt = 0.0, lean = 0.0, bank = 0.0, wingLeft = 0.0, wingRight = 0.0
        /// Design units of 280, down.
        var headY = 0.0, dip = 0.0
        var smile = 0.0, open = 0.0, wide = 0.0, wink = 0.0, blink = 0.0
        /// 1 in the air, his feet behind him.
        var fly = 0.0
        var left = arm(10, 4), right = arm(9, 3)

        static func mix(_ a: Act, _ b: Act, _ u: Double) -> Act {
            func to(_ a: Double, _ b: Double) -> Double { a + (b - a) * u }
            var r = Act()
            r.turn = to(a.turn, b.turn); r.lookX = to(a.lookX, b.lookX); r.lookY = to(a.lookY, b.lookY)
            r.tilt = to(a.tilt, b.tilt); r.lean = to(a.lean, b.lean); r.bank = to(a.bank, b.bank)
            r.wingLeft = to(a.wingLeft, b.wingLeft); r.wingRight = to(a.wingRight, b.wingRight)
            r.headY = to(a.headY, b.headY); r.dip = to(a.dip, b.dip)
            r.smile = to(a.smile, b.smile); r.open = to(a.open, b.open); r.wide = to(a.wide, b.wide)
            r.wink = to(a.wink, b.wink); r.blink = to(a.blink, b.blink); r.fly = to(a.fly, b.fly)
            r.left = .mix(a.left, b.left, u); r.right = .mix(a.right, b.right, u)
            return r
        }

        /// The design draws him 280 units tall, `Merc` 169.
        var rig: MercRig {
            let unit = 169.0 / 280
            var r = MercRig()
            r.lean = lean
            r.crouch = dip * unit
            r.head = tilt
            r.headShift = CGSize(width: 4 * unit * turn, height: unit * headY)
            // The eyes are there before the head. Further up, they would go
            // under the headband.
            r.look = CGSize(width: 2.5 * (turn + lookX), height: lookY < 0 ? 0.6 * lookY : 2.6 * lookY)
            r.gaze = CGSize(width: 1.7 * lookX, height: 1.7 * lookY)
            r.wingLeft = wingLeft
            r.wingRight = wingRight
            r.leftArm = left
            r.rightArm = right
            r.leftLeg = -36 * fly
            r.rightLeg = -44 * fly
            r.eyeOpen = CGFloat(1 - 0.88 * blink)
            r.wink = wink
            r.brow = 0.2 + 0.9 * wide + 0.9 * min(lookY, 0)
            r.smile = smile
            r.mouthOpen = open
            r.shadowOpacity = 0
            return r
        }

        /// A little life in someone who only stands.
        static func ease(_ t: Double) -> Act {
            var p = Act()
            p.dip = 1.04 * sin(t * 3.2)
            p.headY = 1.08 * sin(t * 3.22 - 0.32)
            p.wingLeft = 1.2 * sin(t * 3.5)
            p.wingRight = 1.2 * sin(t * 3.5 - 0.3)
            p.tilt = -1.8 + 1.1 * sin(t * 2.2)
            p.smile = 0.69
            return p
        }
    }

    private static func arm(_ upper: Double, _ fore: Double) -> MercArm { MercArm(upper: upper, fore: fore, depth: .front) }

    private static let onHip = MercArm.reach(CGPoint(x: 107, y: 127), from: CGPoint(x: 104.5, y: 102), bend: -1, wrist: -30)

    private struct Body {
        var x: Double
        var feet: Double
        var visible: Double
        var act: Act
        var figure: MercFigure {
            MercFigure(x: x, feet: feet, height: visible / Double(MercSpec.visibleShare), spin: act.bank, rig: act.rig)
        }
    }

    /// Out of the sunrise after the spark, round, and down with a hand out
    /// for it. `t` runs on his own clock, to 2.252.
    private static func arrival(_ t: Double) -> Body {
        var p = Act.ease(t)
        let rise = 1 - pow(1 - part(t, 0.465, 2.17), 2.32)
        let way = curve(rise, CGPoint(x: 53, y: 639), CGPoint(x: 316, y: 510), CGPoint(x: 45, y: 215), CGPoint(x: 190, y: 441))
        let fly = 1 - ramp(t, 1.61, 2.16), hold = pulse(t, 1.67, 2.148, 3.455, 3.94)
        let track = pulse(t, 1.46, 1.997, 2.6, 2.82), opening = 1 - ramp(t, 1.1, 1.545)
        p.wingLeft += (-14 + 11.2 * sin(t * 17)) * fly + 27 * pulse(t, 1.52, 1.884, 2.01, 2.334)
        p.wingRight += (-14 + 10.6 * sin(t * 17 - 0.48)) * fly + 23 * pulse(t, 1.58, 1.95, 2.12, 2.37)
        p.bank = 26 * pulse(t, 0.48, 0.93, 0.99, 1.58) - 23 * pulse(t, 0.928, 1.27, 1.304, 1.68) + 10 * pulse(t, 1.25, 1.92, 2, 2.24)
        p.lean = -3 * hold
        p.fly = fly
        p.dip += keys(t, [(2.05, 0), (2.22, 11), (2.35, -2), (2.55, 0)])
        p.blink = blink(t, 1.34, 2.208)
        p.smile = 0.72 - 0.3 * opening
        p.turn = 0.7 * track
        p.wide = 0.93 * track
        p.tilt += 5.5 * track
        p.lookX = keys(t, [(0.46, 0.81), (1, 0.99), (1.41, -0.83), (1.69, 0.03), (1.92, 0.95), (2.58, 0.86)])
        p.lookY = keys(t, [(0.35, -0.74), (1.36, -0.34), (1.58, 0.94), (1.94, 0.64), (2.24, 0.57)])
        p.open = 0.38 * fly + 0.69 * pulse(t, 2.17, 2.418, 2.96, 3.16)
        p.right = .mix(arm(9 + 37 * fly, 5 + 25 * fly), arm(58, 146), hold)
        p.left = .mix(arm(9 + 58 * fly, 6 + 38 * fly), onHip, pulse(t, 2.062, 2.36, 4.55, 4.9))
        return Body(x: Double(way.x) + 4 * ramp(t, 2.02, 2.376), feet: Double(way.y),
                    visible: keys(t, [(0.465, 15), (0.94, 53), (1.384, 139), (1.89, 248), (2.27, 243)]), act: p)
    }

    /// Him up to the moment he leaves for the header, in design points.
    static func messenger(_ t: Double) -> MercFigure { body(t).figure }

    private static func body(_ t: Double) -> Body {
        var f = arrival(min(t * Cue.flight, 2.252))
        guard t > Cue.caught else { return f }
        let pull = ramp(t, 2.13, 3.73), settle = ramp(t, Cue.caught, 2.18)
        // He dips with the spark, and the wrist sends it up.
        let tap = pulse(t, 2.31, 2.52, 2.53, 2.708), pitch = pulse(t, 2.49, 2.714, 2.77, 3.21)
        // To Mina, and then to Mars.
        let turn = pulse(t, 3.39, 3.82, 4.28, 4.61), point = pulse(t, 3.49, 3.96, 4.14, 4.59), right = pulse(t, 4.41, 4.95, 5.12, 5.57)
        let wink = pulse(t, 6.005, 6.112, 6.247, 6.364), bob = sin(t * 3.1)
        f.x = mix(f.x, 195, pull)
        f.visible = mix(f.visible, 213, pull)
        f.feet = mix(f.feet, 458, pull)

        var p = Act()
        p.lookX = keys(t, [(1.96, 0.86), (2.11, 0.76), (2.37, 1), (3.22, 0.97), (3.65, -0.83), (3.93, -1), (4.28, -0.92), (4.56, -0.07),
                           (4.871, 0.94), (5.25, 1), (5.69, 0.43), (5.89, 0), (6.64, 0), (7.15, -0.08), (7.5, 0)])
        p.lookY = keys(t, [(1.96, 0.57), (2.13, 0.61), (2.47, 0.25), (2.7, 0.04), (3.13, -1), (3.26, -1), (3.52, -0.96), (3.88, 0.21),
                           (4.04, 0.85), (4.51, 1), (4.91, 0.54), (5.1, 0.61), (5.64, 1), (5.82, 0.82), (6, 0), (6.8, 0), (7.01, -0.98)])
        p.turn = 0.82 * p.lookX
        p.tilt = 1.3 * sin(t * 1.85) + 5 * p.lookX - 9 * wink - 5 * pitch
        p.lean = -1.2 - 2.5 * turn + 4 * right + 3 * pitch
        p.dip = 1.45 * bob + 5 * tap - 3.7 * pitch + 5 * wink
        p.headY = 1.3 * sin(3.1 * t - 0.37)
        p.blink = blink(t, 3.43, 5.022, 6.945)
        p.smile = 0.84 + 0.16 * wink - 0.15 * turn
        p.open = 0.6 * pulse(t, 1.95, 2.28, 2.48, 2.84) + 0.39 * point + 0.54 * right + 0.65 * pulse(t, 5.72, 6, 6.36, 6.74)
        p.wide = 0.88 * pitch + 0.47 * right + 0.58 * point
        p.wink = wink
        p.wingLeft = 1.5 * bob - 16 * pitch + 11 * turn - 3 * right - 8 * wink
        p.wingRight = 1.85 * sin(3.1 * t - 0.48) - 11 * pitch - 5 * turn + 11 * right + 5 * wink
        p.left = .mix(onHip, arm(64, 104), point)
        // The elbow folds first; then the hand comes down.
        p.right = .mix(arm(59 - 28 * tap + 39 * pitch, 145 - 32 * tap + 8 * pitch), arm(38, 124), ramp(t, 2.85, 3.16))
        p.right = .mix(p.right, arm(11, 2), ramp(t, 3.06, 3.48))
        p.right = .mix(p.right, arm(48, 76), right)
        p.right = .mix(p.right, arm(33, 27), pulse(t, 5.88, 6.17, 6.49, 7.06))
        f.act = .mix(f.act, p, settle)
        return f
    }

    /// On the screen's own points: from `leaves` on he is on his way to a
    /// place that isn't part of the picture.
    static func merc(_ t: Double, _ stage: FirstLightStage) -> (figure: MercFigure, ground: Double) {
        var f = stage.onScreen(messenger(t))
        f.opacity = ramp(t, 0.365, 0.63)
        let standing = ramp(t, 1.6, Cue.caught) * (0.34 + 0.42 * ramp(t, 1.59, 1.94)) / 0.76
        guard let header = stage.header else {
            f.opacity *= 1 - ramp(t, Cue.leaves, 7.46)
            return (f, standing)
        }
        guard t > 7.075 else { return (f, standing) }

        // Down, up and over, and the same Merc settles at the head of the
        // real screen, in the pose it has him in.
        let u = ramp(t, 7.223, 7.835), air = sin(.pi * u), s = Double(stage.scale)
        let spin = f.spin
        f.rig = .mix(f.rig, MercSpec.Pose.listening, u)
        f.rig.leftArm = .mix(f.rig.leftArm, arm(48, 29), 0.8 * air)
        f.rig.rightArm = .mix(f.rig.rightArm, arm(45, 35), 0.8 * air)
        f.rig.wingLeft += 16 * air
        f.rig.wingRight += 18 * air
        f.rig.leftLeg = -26 * air
        f.rig.rightLeg = -32 * air
        f.rig.eyeOpen *= CGFloat(1 - 0.88 * blink(t, 7.746))
        f.rig.crouch += CGFloat(0.6 * keys(t, [(7.075, 0), (7.221, 9), (7.394, 0), (7.79, 0), (7.84, 6), (Cue.end, 0)]))
        f.spin = spin * (1 - u) + 5 * air
        let feet = f.feet
        f.x = mix(f.x, Double(header.soles.x), u) + 7 * air * s
        f.feet = mix(feet, Double(header.soles.y), u) - 19 * air * s
        f.height = mix(f.height, Double(header.visible) / Double(MercSpec.visibleShare), u)
        let own = ramp(t, 7.7, 7.95)
        f.rig.shadowOpacity = own
        return (f, standing * (1 - 0.81 * air) * (1 - own))
    }

    // MARK: The others

    /// The spark opens its eyes. What leaves his left point later is only his
    /// light; he stays.
    static func sol(_ t: Double) -> FirstLightFrame.Actor {
        let grow = ramp(t, 2.007, 2.299), up = part(t, Cue.flicked, 3.26), away = ramp(t, 7.014, 7.514)
        let climb = 1 - pow(1 - up, 3)
        func born(_ t: Double) -> CGPoint {
            let p = inHand(t), k = CGFloat(ramp(t, 2.02, 2.27))
            return CGPoint(x: p.x + 16.5 * k, y: p.y - 4.2 * k)
        }
        let at = t <= Cue.flicked ? born(t)
            : curve(climb, born(Cue.flicked), CGPoint(x: 332, y: 295), CGPoint(x: 344, y: 156), CGPoint(x: 300, y: 181))
        let send = pulse(t, 3.152, 3.302, 3.339, 3.566)
        let bounce = keys(t, [(2.48, 0), (2.66, 2), (2.901, -4), (3.17, 0), (3.32, -4), (3.47, 1.7), (3.65, 0)])
        let size = keys(t, [(2, 19), (2.274, 61), (2.394, 53), (2.54, 50), (3.1, 89), (3.24, 81), (3.364, 86), (3.6, 82), (5.751, 82),
                            (5.986, 89), (6.18, 82)])
        var p = CastPose(time: t)
        p.gesture = send
        p.tilt = -9 * grow + 25 * sin(.pi * climb) - 6 * send + 12 * ramp(t, 3.67, 4.4) + 5 * ramp(t, 5.62, 6.25)
        p.joy = max(1 - ramp(t, 2.135, 2.31), pulse(t, 5.811, 5.937, 6.123, 6.233))
        p.open = 0.64 * pulse(t, 2.187, 2.34, 2.56, 2.83) + 0.72 * pulse(t, 3.08, 3.26, 3.48, 3.81) + 0.85 * pulse(t, 5.715, 5.95, 6.42, 6.78)
        p.lookX = keys(t, [(1.9, -0.7), (2.59, -0.77), (3.13, -0.16), (3.4, -0.96), (4.21, -0.96), (4.64, -0.48), (4.96, 0.54), (5.698, -0.47), (6.1, 0)])
        p.lookY = keys(t, [(2.1, -0.13), (2.55, -0.1), (3, 0.71), (3.3, -0.7), (3.97, 0.85), (5.732, 1), (6.127, 0)])
        p.blink = blink(t, 2.82, 4.65, 6.9)
        return .init(x: Double(at.x) + climb * (2.9 * sin(t * 2.29) + 4 * send) + 47 * away,
                     y: Double(at.y) + 4.1 * sin(3.46 * t) * climb + bounce - 63 * away,
                     height: size * (1 - 0.55 * away), opacity: pulse(t, 2.005, 2.136, 7.092, 7.466), pose: p)
    }

    /// In from the left, a hand to her glasses, and the light lands on her
    /// book.
    static func mina(_ t: Double) -> FirstLightFrame.Actor {
        let u = ramp(t, 2.91, 3.68), away = ramp(t, 7.015, 7.48)
        let land = keys(t, [(3.55, 0), (3.7, 4.7), (3.84, -0.92), (4, 0)])
        let check = pulse(t, 3.47, 3.84, 4.27, 4.72)
        var p = CastPose(time: t)
        p.gesture = check
        p.lookX = keys(t, [(2.8, 0.82), (3.54, 0.9), (3.94, -0.49), (4.25, -0.5), (4.91, 0.93), (5.54, 0.94), (6.1, 0)])
        p.lookY = keys(t, [(2.91, -0.3), (3.51, -0.91), (4, 1), (4.4, 0.94), (4.79, 0.7), (5.63, 0.99), (6.18, 0.02)])
        p.blink = blink(t, 3.64, 4.41, 6.25)
        p.tilt = 4 + 5 * sin(u * .pi) - 6 * check - 4 * ramp(t, 5.75, 6.23)
        p.open = 0.6 * pulse(t, 3.86, 4.05, 4.23, 4.66) + 0.67 * pulse(t, 5.73, 6, 6.25, 6.67)
        p.smile = 0.88
        p.glint = 0.6 * pulse(t, 3.757, 3.898, 3.938, 4.15)
        return .init(x: mix(-59, 74, u) - 34 * away, y: 442 - 35 * sin(.pi * u) + land + 7 * away,
                     height: 172 * (0.72 + 0.28 * u) * (1 - 0.31 * away), opacity: pulse(t, 2.955, 3.32, 7.006, 7.378),
                     ground: 0.71 * ramp(t, 3.3, 3.7), pose: p)
    }

    /// In from the right with his shield up. The light bounces off it.
    static func mars(_ t: Double) -> FirstLightFrame.Actor {
        let u = ramp(t, 3.72, 4.54), away = ramp(t, 7.07, 7.56)
        let hit = pulse(t, 4.918, 5.015, 5.031, 5.167), ready = pulse(t, 4.48, 4.93, 5.2, 5.64)
        let land = keys(t, [(4.33, 0), (4.54, 4.25), (4.65, -1.21), (4.76, 0)])
        var p = CastPose(time: t)
        p.gesture = 0.12 + 0.8 * ready
        p.lookX = keys(t, [(3.66, -0.82), (4.56, -0.93), (4.975, 0.7), (5.27, 0.87), (5.68, -0.65), (6.085, 0)])
        p.lookY = 0.65 + 0.31 * pulse(t, 4.3, 4.56, 5.79, 5.95) - 0.65 * ramp(t, 5.83, 6.12)
        p.blink = blink(t, 4.48, 5.1, 6.699)
        p.tilt = -4 - 6 * sin(u * .pi) + 8 * ready + 2 * ramp(t, 5.8, 6.15)
        p.open = 0.7 * pulse(t, 4.72, 4.87, 4.96, 5.1) + 0.68 * pulse(t, 5.77, 6, 6.4, 6.79)
        p.smile = 0.95
        return .init(x: mix(455, 310, u) + 45 * away + 1.12 * hit, y: 442 - 32 * sin(.pi * u) + land + 6 * away + 2.3 * hit,
                     height: 176 * (0.69 + 0.31 * u) * (1 - 0.35 * away), opacity: pulse(t, 3.748, 4.16, 7.066, 7.47),
                     ground: 0.76 * ramp(t, 4.26, 4.54), pose: p)
    }
}
