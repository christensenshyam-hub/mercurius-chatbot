import Foundation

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
    /// A glint on Mina's lens or in Luna's star, 0 to 1.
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
        return p
    }
}
