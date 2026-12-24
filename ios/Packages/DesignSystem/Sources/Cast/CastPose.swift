import Foundation

/// How Mina, Mars or Sol holds themselves in one frame.
struct CastPose: Equatable, Sendable {
    /// Seconds of their breathing, cape and motes. A still picture keeps one
    /// value.
    var time = 0.0
    /// Mina's hand to her glasses, Mars's open hand and shield, Sol's perk.
    /// 0 to 1.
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
    /// A glint on Mina's lens, 0 to 1.
    var glint = 0.0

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
        return p
    }
}
