import SwiftUI

/// One of Merc's arms: a shoulder, an elbow and a wrist, in the art's 160×180
/// space. Both are written as his arm on the viewer's right; the other one is
/// drawn mirrored. Angles are absolute, in degrees: 0 hangs straight down, 90
/// points away from his body, 180 straight up, negative crosses his body.
struct MercArm: Equatable, Sendable {
    /// Centre line lengths. Hanging, the arm is as long as the still
    /// drawing's.
    static let upperLength: CGFloat = 16
    static let foreLength: CGFloat = 19
    static let width: CGFloat = 13

    /// What the arm is drawn over.
    enum Depth: Int, Sendable { case behind, front, overFace }

    var shoulder = CGPoint(x: 104.5, y: 102)
    var upper = 14.0
    var fore = 5.0
    /// The hand past the forearm, in degrees.
    var wrist = 0.0
    /// 0 is the drawing's own rounded end, 1 an open palm with its thumb out.
    var open: CGFloat = 0
    var depth = Depth.behind

    var elbow: CGPoint { Self.step(shoulder, upper, Self.upperLength) }
    var hand: CGPoint { Self.step(elbow, fore, Self.foreLength) }

    private static func step(_ p: CGPoint, _ degrees: Double, _ length: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: p.x + CGFloat(sin(a)) * length, y: p.y + CGFloat(cos(a)) * length)
    }

    /// The arm whose hand is at `target`, or as near as it reaches. `bend`
    /// 1 puts the elbow below or outside the line to it, -1 the other way.
    static func reach(_ target: CGPoint, from shoulder: CGPoint, bend: CGFloat = 1, wrist: Double = 0,
                      open: CGFloat = 0, depth: Depth = .front) -> MercArm {
        let dx = target.x - shoulder.x, dy = target.y - shoulder.y
        let a = upperLength, b = foreLength
        let d = min(max(hypot(dx, dy), abs(a - b) + 0.5), a + b - 0.01)
        let line = atan2(dx, dy)
        let atShoulder = acos((a * a + d * d - b * b) / (2 * a * d))
        let atElbow = acos((a * a + b * b - d * d) / (2 * a * b))
        let upper = line - bend * atShoulder
        let fore = upper + bend * (.pi - atElbow)
        return MercArm(shoulder: shoulder, upper: Double(upper) * 180 / .pi, fore: Double(fore) * 180 / .pi,
                       wrist: wrist, open: open, depth: depth)
    }

    static func mix(_ a: MercArm, _ b: MercArm, _ u: Double) -> MercArm {
        let c = CGFloat(u)
        return MercArm(
            shoulder: CGPoint(x: a.shoulder.x + (b.shoulder.x - a.shoulder.x) * c,
                              y: a.shoulder.y + (b.shoulder.y - a.shoulder.y) * c),
            upper: a.upper + (b.upper - a.upper) * u, fore: a.fore + (b.fore - a.fore) * u,
            wrist: a.wrist + (b.wrist - a.wrist) * u, open: a.open + (b.open - a.open) * c,
            // He is over the toga as soon as he starts to reach. Coming back
            // he goes behind it on the way, where the arm moves fastest: at
            // the end of the way the drape snapped over a still arm.
            depth: u <= 0.12 ? a.depth : u >= (b.depth == .behind ? 0.5 : 0.88) ? b.depth : (a.depth.rawValue > b.depth.rawValue ? a.depth : b.depth))
    }
}

/// Where the parts of Merc's drawing sit in one frame, in the art's 160×180
/// space. Only `MercView` sets one.
///
/// Everything turns about a joint: legs at the hips, the upper body at the
/// waist, the head at the neck, arms at shoulder, elbow and wrist, wings at
/// their roots. `.rest` is the still drawing with both arms relaxed.
struct MercRig: Equatable, Sendable {
    /// The joints, in the art's space.
    static let neck = CGPoint(x: 80, y: 88)
    static let waist = CGPoint(x: 80, y: 150)
    static let soles = CGPoint(x: 80, y: 177)

    // The whole figure
    /// Off the ground. The shadow stays down.
    var lift: CGFloat = 0
    /// Degrees, about his feet. Positive leans to the viewer's right.
    var tilt: Double = 0
    /// Squash and stretch, always within 10 percent of 1.
    var stretchX: CGFloat = 1
    var stretchY: CGFloat = 1

    // The upper body
    /// Degrees about the waist, over planted feet.
    var lean: Double = 0
    /// How far his knees give. Negative stands taller.
    var crouch: CGFloat = 0

    // The head
    /// Degrees about the neck. The helmet, its wings and the face go along.
    var head: Double = 0
    var headShift: CGSize = .zero
    /// The face slides on the head: he turns to look.
    var look: CGSize = .zero

    // The wings, in degrees past their resting angle. Positive opens.
    var wingLeft: Double = 0
    var wingRight: Double = 0
    /// How far the feather tips trail behind the root.
    var tipLeft: Double = 0
    var tipRight: Double = 0

    var leftArm = MercArm()
    var rightArm = MercArm()
    /// Degrees each leg swings at the hip. Only off the ground.
    var leftLeg: Double = 0
    var rightLeg: Double = 0

    // The face
    /// 1 open, 0.12 at the bottom of a blink (the art's own blink).
    var eyeOpen: CGFloat = 1
    /// How far the eyes slide on the face.
    var gaze: CGSize = .zero
    /// 1 turns the eyes into the art's happy arcs.
    var happy: CGFloat = 0
    /// 1 shuts the eye on the viewer's left into the same arc.
    var wink: CGFloat = 0
    /// Brows up, in art units, and tipped (positive raises the inner ends).
    var brow: CGFloat = 0
    var browTilt: Double = 0
    /// -1 to 1. 0 is the art's straight mouth.
    var smile: CGFloat = 0
    var mouthOpen: CGFloat = 0

    var shadowScale: CGFloat = 1
    var shadowOpacity: Double = 1

    static let rest = MercRig()

    /// The middle of a hand once every joint has moved it, in the art's
    /// space. `right`: the one on the viewer's right. In the order
    /// `RiggedPart` and `RiggedBody` draw it.
    func hand(right: Bool = true) -> CGPoint {
        let arm = right ? rightArm : leftArm
        let a = CGFloat((arm.fore + arm.wrist) * .pi / 180)
        var p = CGPoint(x: arm.hand.x + sin(a) * 4.5 * arm.open, y: arm.hand.y + cos(a) * 4.5 * arm.open)
        if !right { p.x = 160 - p.x }
        p = Self.turned(p, lean, about: Self.waist)
        p.y += crouch
        p = Self.turned(p, -1, about: CGPoint(x: 80, y: 180))
        p = CGPoint(x: 80 + (p.x - 80) * stretchX, y: 180 + (p.y - 180) * stretchY)
        p = Self.turned(p, tilt, about: CGPoint(x: 80, y: 169.2))
        p.y -= lift
        return p
    }

    /// The same, in the box `CastAnchor` uses for the others.
    func handAnchor(right: Bool = true) -> UnitPoint {
        let p = hand(right: right), tall = 180 * MercSpec.visibleShare
        return UnitPoint(x: 0.5 + (p.x - Self.soles.x) / tall, y: 1 + (p.y - Self.soles.y) / tall)
    }

    private static func turned(_ p: CGPoint, _ degrees: Double, about c: CGPoint) -> CGPoint {
        let a = degrees * .pi / 180, x = p.x - c.x, y = p.y - c.y
        return CGPoint(x: c.x + x * cos(a) - y * sin(a), y: c.y + x * sin(a) + y * cos(a))
    }

    /// The largest squash or stretch any move may use.
    static let maxStretch: CGFloat = 0.1

    var wings: Double {
        get { (wingLeft + wingRight) / 2 }
        set { wingLeft = newValue; wingRight = newValue }
    }

    /// How far each group of parts has come from one pose to the next: the
    /// eyes lead the head and the head leads the body.
    struct Progress: Equatable, Sendable {
        var eyes: Double
        var head: Double
        var body: Double
        var arms: Double
        /// One wing is a beat ahead of the other.
        var wingLeft: Double
        var wingRight: Double

        init(all u: Double) { eyes = u; head = u; body = u; arms = u; wingLeft = u; wingRight = u }

        /// `t` seconds into a change that takes `duration`.
        init(_ t: TimeInterval, over duration: TimeInterval) {
            func part(_ from: Double, _ to: Double) -> Double {
                let u = min(max((t / max(duration, 0.001) - from) / (to - from), 0), 1)
                // Off quickly, then a smooth stop.
                return 1 - (1 - u) * (1 - u) * (1 - u) * (1 + 0.6 * u)
            }
            eyes = part(0, 0.42)
            head = part(0.21, 0.92)
            body = part(0.16, 1)
            arms = part(0.1, 1)
            wingLeft = part(0, 0.7)
            wingRight = part(0.22, 0.92)
        }
    }

    static func mix(_ a: MercRig, _ b: MercRig, _ u: Double) -> MercRig { mix(a, b, Progress(all: u)) }

    static func mix(_ a: MercRig, _ b: MercRig, _ u: Progress) -> MercRig {
        func to(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
        func to(_ a: CGFloat, _ b: CGFloat, _ u: Double) -> CGFloat { a + (b - a) * CGFloat(u) }
        func to(_ a: CGSize, _ b: CGSize, _ u: Double) -> CGSize {
            CGSize(width: to(a.width, b.width, u), height: to(a.height, b.height, u))
        }
        var r = MercRig()
        r.lift = to(a.lift, b.lift, u.body)
        r.tilt = to(a.tilt, b.tilt, u.body)
        r.stretchX = to(a.stretchX, b.stretchX, u.body)
        r.stretchY = to(a.stretchY, b.stretchY, u.body)
        r.lean = to(a.lean, b.lean, u.body)
        r.crouch = to(a.crouch, b.crouch, u.body)
        r.head = to(a.head, b.head, u.head)
        r.headShift = to(a.headShift, b.headShift, u.head)
        r.look = to(a.look, b.look, u.head)
        r.wingLeft = to(a.wingLeft, b.wingLeft, u.wingLeft)
        r.wingRight = to(a.wingRight, b.wingRight, u.wingRight)
        r.tipLeft = to(a.tipLeft, b.tipLeft, u.wingLeft)
        r.tipRight = to(a.tipRight, b.tipRight, u.wingRight)
        r.leftArm = .mix(a.leftArm, b.leftArm, u.arms)
        r.rightArm = .mix(a.rightArm, b.rightArm, u.arms)
        r.leftLeg = to(a.leftLeg, b.leftLeg, u.body)
        r.rightLeg = to(a.rightLeg, b.rightLeg, u.body)
        r.eyeOpen = to(a.eyeOpen, b.eyeOpen, u.eyes)
        r.gaze = to(a.gaze, b.gaze, u.eyes)
        r.happy = to(a.happy, b.happy, u.eyes)
        r.wink = to(a.wink, b.wink, u.eyes)
        r.brow = to(a.brow, b.brow, u.eyes)
        r.browTilt = to(a.browTilt, b.browTilt, u.eyes)
        r.smile = to(a.smile, b.smile, u.head)
        r.mouthOpen = to(a.mouthOpen, b.mouthOpen, u.head)
        r.shadowScale = to(a.shadowScale, b.shadowScale, u.body)
        r.shadowOpacity = to(a.shadowOpacity, b.shadowOpacity, u.body)
        return r
    }
}
