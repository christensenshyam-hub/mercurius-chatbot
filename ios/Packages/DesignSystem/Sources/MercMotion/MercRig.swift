import CoreGraphics

/// Where Merc's existing layers sit in one frame, in the art's 160×180 space.
/// Only `MercView` sets one. It moves layers that are already drawn (wings,
/// arms, eyes, the whole figure, his ground shadow); it can't add a shape.
///
/// `.rest` is the still drawing, `Merc(state:size:ambient: false)`.
struct MercRig: Equatable, Sendable {
    /// The whole figure, off the ground. The shadow stays down.
    var lift: CGFloat = 0
    /// Degrees, about his feet. Positive leans to the viewer's right.
    var tilt: Double = 0
    /// Squash and stretch, always within 10 percent of 1.
    var stretchX: CGFloat = 1
    var stretchY: CGFloat = 1
    /// Degrees each wing opens past its resting angle.
    var wingLeft: Double = 0
    var wingRight: Double = 0
    /// Degrees about each shoulder; 0 hangs down, negative swings toward the
    /// viewer's right.
    var leftArm: Double = 0
    var rightArm: Double = 0
    /// 1 open, 0.12 at the bottom of a blink (the art's own blink).
    var eyeOpen: CGFloat = 1
    /// How far the eyes slide on the face.
    var gaze: CGSize = .zero
    var shadowScale: CGFloat = 1
    var shadowOpacity: Double = 1

    static let rest = MercRig()

    /// The largest squash or stretch any move may use.
    static let maxStretch: CGFloat = 0.1

    var wings: Double {
        get { (wingLeft + wingRight) / 2 }
        set { wingLeft = newValue; wingRight = newValue }
    }

    /// Between two rigs, for the short blend when one move cuts into another.
    static func mix(_ a: MercRig, _ b: MercRig, _ u: Double) -> MercRig {
        let c = CGFloat(u)
        var r = b
        r.lift = a.lift + (b.lift - a.lift) * c
        r.tilt = a.tilt + (b.tilt - a.tilt) * u
        r.stretchX = a.stretchX + (b.stretchX - a.stretchX) * c
        r.stretchY = a.stretchY + (b.stretchY - a.stretchY) * c
        r.wingLeft = a.wingLeft + (b.wingLeft - a.wingLeft) * u
        r.wingRight = a.wingRight + (b.wingRight - a.wingRight) * u
        r.leftArm = a.leftArm + (b.leftArm - a.leftArm) * u
        r.rightArm = a.rightArm + (b.rightArm - a.rightArm) * u
        r.eyeOpen = a.eyeOpen + (b.eyeOpen - a.eyeOpen) * c
        r.gaze.width = a.gaze.width + (b.gaze.width - a.gaze.width) * c
        r.gaze.height = a.gaze.height + (b.gaze.height - a.gaze.height) * c
        r.shadowScale = a.shadowScale + (b.shadowScale - a.shadowScale) * c
        r.shadowOpacity = a.shadowOpacity + (b.shadowOpacity - a.shadowOpacity) * u
        return r
    }
}
