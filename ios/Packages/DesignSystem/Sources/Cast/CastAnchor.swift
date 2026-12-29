import SwiftUI

/// Where a hand or a prop is on a drawn figure, for anything that has to
/// start or end there: a spark, a flood that shrinks into a shield.
///
/// Points are in the figure's own box: a square as tall as they are, their
/// soles in the middle of its lower edge (0.5, 1). It is the box
/// `CastFigureView` draws in before it is moved, turned or stretched from
/// outside, and every joint of the pose is counted. A hand held out can be a
/// little outside it.
enum CastAnchor {
    /// The hand that throws, points or shows. Merc's is on his rig
    /// (`MercRig.hand`).
    static func hand(_ member: CastMember, _ pose: CastPose) -> UnitPoint {
        switch member {
        case .merc: return .center
        case .mina: return unit(MinaArt.hand(pose, height: 1), pose)
        case .mars: return unit(MarsArt.hand(pose, height: 1), pose)
        case .luna: return unit(LunaArt.hand(pose, height: 1), pose)
        case .sol: return unit(SolArt.tip(pose, height: 1), pose, middle: 0.5)
        }
    }

    /// Mars's shield, Mina's lens (on the viewer's left, where it glints),
    /// Luna's star, Sol's middle.
    static func prop(_ member: CastMember, _ pose: CastPose) -> UnitPoint {
        switch member {
        case .merc: return .center
        case .mina: return unit(MinaArt.lens(pose, height: 1), pose)
        case .mars: return unit(MarsArt.shield(pose, height: 1), pose)
        case .luna: return unit(LunaArt.star(pose, height: 1), pose)
        case .sol: return unit(.zero, pose, middle: 0.5)
        }
    }

    /// The prop's radius, as a share of their height.
    static func propRadius(_ member: CastMember, _ pose: CastPose = .still) -> Double {
        switch member {
        case .merc: return 0
        case .mina: return 18.9 / 280
        case .mars: return MarsArt.shieldRadius(pose) / 280
        case .luna: return (14 + 6 * pose.gesture) / 280
        case .sol: return 0.45
        }
    }

    /// A unit point of the box on the page, for someone whose soles are at
    /// `soles` and who is `height` tall.
    static func place(_ point: UnitPoint, soles: CGPoint, height: Double) -> CGPoint {
        CGPoint(x: soles.x + (point.x - 0.5) * height, y: soles.y + (point.y - 1) * height)
    }

    /// `p` is in heights, from their soles, or from `middle` of a height above
    /// them. What the pose does to the whole of them comes on top, in the
    /// order `CastFigureView` does it.
    private static func unit(_ p: CGPoint, _ pose: CastPose, middle: Double = 0) -> UnitPoint {
        let x = p.x * (1 + pose.squash), y = (p.y - middle) * (1 - pose.squash), a = pose.lean * .pi / 180
        return UnitPoint(x: 0.5 + x * cos(a) - y * sin(a), y: 1 + x * sin(a) + y * cos(a) - pose.hop / 280)
    }
}
