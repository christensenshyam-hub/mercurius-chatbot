import SwiftUI

/// How Mina, Mars, Sol or Luna holds themselves in one frame.
struct CastPose: Equatable, Sendable {
    /// Seconds of their breathing, cape and motes. A still picture keeps one
    /// value.
    var time = 0.0
    /// Mina's hand to her glasses, Mars's open hand and shield, Sol's perk,
    /// Luna's raised star. 0 to 1.
    var gesture = 0.0
    /// -1 to 1, to the viewer's right and down.
    var lookX = 0.0
    var lookY = 0.0
    /// Degrees.
    var tilt = 0.0
    /// 1 is shut.
    var blink = 0.0
    var smile = 0.8
    /// The mouth, 0 to 1.
    var open = 0.0
    /// Sol's eyes as happy arcs.
    var joy = 0.0
    /// A glint on Mina's lens, in Luna's star, or on Mars's shield, which
    /// swells with it. 0 to 1.
    var glint = 0.0
    /// Luna, listening: -1 to 1, how far she lifts (in the design's units),
    /// and how far her ponytail swings (degrees).
    var sway = 0.0
    var bob = 0.0
    var hair = 0.0
    /// Mars, in Daily Debate: up in the design's units, leaning about his
    /// soles (degrees), shorter and wider, and his shield in front of him.
    var hop = 0.0
    var lean = 0.0
    var squash = 0.0
    var guarding = 0.0

    // For someone who comes or goes over a whole page (`Handoff`). 0 draws
    // them as they stand; a member without the limb ignores it.

    /// Knees and body give, before a jump. 0 to 1.
    var crouch = 0.0
    /// Off the ground, and what trails: below 0 on the way up (cape and hair
    /// drawn out under them), above 0 coming down (they billow). -1 to 1.
    var air = 0.0
    /// The throwing arm, out and up as far as it goes. Below 0 it is wound
    /// up, behind them. -1 to 1.
    var reach = 0.0
    /// The arm out to their side, at someone. 0 to 1.
    var point = 0.0
    /// Down on bent legs after a drop, arms out. 0 to 1.
    var land = 0.0
    /// Walking: which foot is ahead, and how far. -1 to 1.
    var step = 0.0
    /// Luna's star: 0 is not there, because she has thrown it.
    var held = 1.0

    static let still = CastPose()

    /// The eyes are there first, then the head, then the hand.
    static func mix(_ a: CastPose, _ b: CastPose, _ u: Double) -> CastPose {
        mix(a, b, eyes: u, head: u, hand: u)
    }

    static func mix(_ a: CastPose, _ b: CastPose, eyes: Double, head: Double, hand: Double) -> CastPose {
        func to(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
        var p = CastPose()
        p.time = b.time
        p.gesture = to(a.gesture, b.gesture, hand)
        p.lookX = to(a.lookX, b.lookX, eyes)
        p.lookY = to(a.lookY, b.lookY, eyes)
        p.blink = to(a.blink, b.blink, eyes)
        p.tilt = to(a.tilt, b.tilt, head)
        p.smile = to(a.smile, b.smile, head)
        p.open = to(a.open, b.open, head)
        p.joy = to(a.joy, b.joy, eyes)
        p.glint = to(a.glint, b.glint, eyes)
        p.sway = to(a.sway, b.sway, head)
        p.bob = to(a.bob, b.bob, head)
        p.hair = to(a.hair, b.hair, head)
        p.hop = to(a.hop, b.hop, hand)
        p.lean = to(a.lean, b.lean, hand)
        p.squash = to(a.squash, b.squash, hand)
        p.guarding = to(a.guarding, b.guarding, hand)
        p.crouch = to(a.crouch, b.crouch, hand)
        p.air = to(a.air, b.air, hand)
        p.reach = to(a.reach, b.reach, hand)
        p.point = to(a.point, b.point, hand)
        p.land = to(a.land, b.land, hand)
        p.step = to(a.step, b.step, hand)
        p.held = to(a.held, b.held, hand)
        return p
    }
}

/// How the legs carry a body that gives, flies or walks: the same for the
/// three who have legs, in the design's units.
struct CastLegs {
    /// How far the body has come down on them.
    let drop: Double
    private let pose: CastPose
    private let spread: Double

    /// `crouch`, `land`: how far the body comes down at the most. `spread`:
    /// how far apart the feet go to land.
    init(_ pose: CastPose, crouch: Double, land: Double, spread: Double) {
        self.pose = pose
        self.spread = spread
        drop = crouch * pose.crouch * (1 - pose.land) + land * pose.land
    }

    /// Where the foot on side `s` (-1 is the viewer's left) goes from its
    /// place, and how it turns (degrees).
    func foot(_ s: Double) -> (x: Double, y: Double, turn: Double) {
        let up = abs(pose.air), stepping = max(s * pose.step, 0)
        return (s * (spread * pose.land + 3 * pose.crouch) - 5 * s * up + 4 * pose.step,
                -(s < 0 ? 13 : 5) * up - 10 * stepping,
                s * (16 * up - 7 * pose.land) + 8 * pose.step)
    }

    /// The leg on side `s`, from a hip to an ankle that are here when they
    /// stand. The knee goes outward. `isMirrored`: the pen has turned the
    /// left leg over, so both are written as the right one.
    func draw(_ pen: CastPen, _ s: Double, hip: CGPoint, ankle: CGPoint, _ width: Double, _ paint: GraphicsContext.Shading,
              isMirrored: Bool = false) {
        let f = foot(s), out = isMirrored ? 1 : s
        let a = CGPoint(x: hip.x, y: hip.y + drop), b = CGPoint(x: ankle.x + f.x * s * out, y: ankle.y + f.y)
        guard a != hip || b != ankle else { return pen.line(a.x, a.y, b.x, b.y, width, paint) }
        let long = hypot(ankle.x - hip.x, ankle.y - hip.y), now = hypot(b.x - a.x, b.y - a.y)
        let knee = max(long * long - now * now, 0).squareRoot() * 0.55
        pen.curve(a.x, a.y, (a.x + b.x) / 2 + out * knee, (a.y + b.y) / 2, b.x, b.y, width, paint)
    }
}
