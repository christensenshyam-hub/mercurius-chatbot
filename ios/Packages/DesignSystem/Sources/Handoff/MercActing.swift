import SwiftUI

/// Merc as a whole-page performer: how he holds himself at each beat of a
/// handoff. Pure, like the poses in `MercSpec`: the same numbers always give
/// the same rig, and `MercRig.mix` goes from one to the next.
///
/// `t` is the scene's clock in seconds. It only drives what never stops:
/// breath, wing beats, the mouth. How he leaves a chat is `HandoffLeaver`'s.
/// Where he is, how big, how turned and how squashed is the scene's, and so is
/// the shadow under him.
enum MercActing {
    private static func arm(_ upper: Double, _ fore: Double, open: CGFloat = 0, depth: MercArm.Depth = .front) -> MercArm {
        MercArm(shoulder: CGPoint(x: 104, y: 104), upper: upper, fore: fore, open: open, depth: depth)
    }

    /// At ease, eyes on the student.
    static func stand(_ t: Double) -> MercRig {
        var r = MercRig()
        r.look = CGSize(width: 0, height: 1)
        r.brow = 1
        r.smile = 0.7
        r.head = 1.1 * sin(t * 2.2)
        r.headShift.height = 0.6 * sin(t * 3.2 - 0.3)
        r.crouch = 0.6 * sin(t * 3.2)
        r.wingLeft = 2 + 2 * sin(t * 3)
        r.wingRight = 2 + 2 * sin(t * 3 - 0.3)
        r.shadowOpacity = 0
        return r
    }

    /// Coming down: arms up, feet under him, wings open against the air.
    static func dropIn(_ t: Double) -> MercRig {
        var r = stand(t).beating(t, from: 26, by: 20)
        r.head = 0
        r.look = CGSize(width: 0, height: 3)
        r.gaze.height = 2
        r.smile = 0.9
        r.mouthOpen = 0.6
        r.rightArm = arm(104, 126, open: 1)
        r.leftArm = r.rightArm
        r.leftLeg = -13
        r.rightLeg = 9
        return r
    }

    /// Down on bent knees, arms out, wings thrown wide.
    static func land(_ t: Double) -> MercRig {
        var r = stand(t)
        r.crouch = 11
        r.brow = 0.5
        r.look.height = 2.6
        r.smile = 0.9
        r.mouthOpen = 0.25
        r.wings = 38
        r.rightArm = arm(66, 84, open: 1)
        r.leftArm = r.rightArm
        r.leftLeg = -12
        r.rightLeg = 12
        return r
    }

    /// His arm up beside his face, waving.
    static func wave(_ t: Double) -> MercRig {
        var r = MercSpec.Pose.waving
        r.rightArm = arm(100, 148 + 17 * sin(t * 12.5), open: 1)
        r.rightArm.wrist = 14 * sin(t * 12.5 - 0.6)
        r.head += 2 * sin(t * 6.2)
        r.wingLeft += 4 * sin(t * 6.2)
        r.wingRight += 4 * sin(t * 6.2 - 0.4)
        r.shadowOpacity = 0
        return r
    }
}

extension MercRig {
    /// His mouth moves, and a little of the rest with it. `amount` fades it in
    /// and out. `open`: the mouth to use, where the scene knows its words.
    func talking(_ t: Double, _ amount: Double = 1, open: Double? = nil) -> MercRig {
        var r = self
        r.mouthOpen = max(r.mouthOpen * CGFloat(1 - amount), CGFloat(amount * (open ?? CastActing.mouth(t))))
        r.head += 1.6 * amount * sin(t * 9.5)
        r.wings += 3 * amount * sin(t * 11)
        r.brow += CGFloat(0.5 * amount * sin(t * 4.7))
        return r
    }

    /// Eyes, face and head to a place: -1 to 1, to the viewer's right and
    /// down. Up is mostly his head: slid higher, his eyes go under the
    /// headband and he looks cross.
    func looking(_ x: Double, _ y: Double) -> MercRig {
        var r = self
        r.look = CGSize(width: 3.6 * x, height: y < 0 ? 1 + 0.8 * y : 1 + 2.4 * y)
        r.gaze = CGSize(width: 2.4 * x, height: y < 0 ? 0.9 * y : 2.2 * y)
        r.headShift = CGSize(width: headShift.width + 1.5 * x, height: headShift.height + (y < 0 ? 2 * y : y))
        r.head += 6 * x * (y < 0 ? 1 + 0.4 * y : 1)
        if y < 0 { r.brow = min(r.brow, 0.4) }
        return r
    }

    /// Wing beats about `middle` degrees open. The tips are a moment behind.
    func beating(_ t: Double, from middle: Double, by swing: Double, rate: Double = 41) -> MercRig {
        var r = self
        func wing(_ t: Double, _ lag: Double) -> Double { middle + swing * sin(t * rate - lag) }
        r.wingLeft = wing(t, 0)
        r.wingRight = wing(t, 0.35)
        r.tipLeft = MercChoreography.clamp(wing(t - 0.03, 0) - r.wingLeft, 26)
        r.tipRight = MercChoreography.clamp(wing(t - 0.03, 0.35) - r.wingRight, 26)
        return r
    }

    /// `amount` 1 is the bottom of a blink.
    func blinking(_ amount: Double) -> MercRig {
        var r = self
        r.eyeOpen *= CGFloat(1 - 0.88 * amount)
        return r
    }
}
