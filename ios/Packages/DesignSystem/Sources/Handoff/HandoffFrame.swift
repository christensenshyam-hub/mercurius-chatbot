import SwiftUI

/// Everything that is drawn in one frame of a handoff, back to front.
struct HandoffFrame: Equatable, Sendable {
    /// One of the five on the page. The whole figure is stretched, squashed
    /// and turned from here, about their soles; their pose holds only limbs,
    /// face, hair and props.
    struct Figure: Equatable, Sendable {
        var member: CastMember
        /// Their soles.
        var x: Double
        var feet: Double
        /// As tall as they are seen, standing.
        var height: Double
        var turn = 0.0
        var scaleX = 1.0
        var scaleY = 1.0
        var opacity = 1.0
        /// How much of the light edge they have (`CastRim`).
        var rim = 0.0
        /// Merc's joints; everyone else's pose.
        var rig = MercRig.rest
        var pose = CastPose.still

        /// Taller and thinner, or shorter and wider: what they are made of
        /// stays the same.
        mutating func stretch(_ y: Double) {
            scaleY = y
            scaleX = 1 / max(y, 0.01).squareRoot()
        }

        /// A point of their box (`CastAnchor`) on the page.
        func point(_ unit: UnitPoint) -> CGPoint {
            let x0 = (Double(unit.x) - 0.5) * height * scaleX, y0 = (Double(unit.y) - 1) * height * scaleY
            let a = turn * .pi / 180
            return CGPoint(x: x + x0 * cos(a) - y0 * sin(a), y: feet + x0 * sin(a) + y0 * cos(a))
        }

        /// The hand they throw, point or show with, and what they carry.
        var hand: CGPoint { point(member == .merc ? rig.handAnchor() : CastAnchor.hand(member, pose)) }
        var prop: CGPoint { point(CastAnchor.prop(member, pose)) }
        var propRadius: Double { CastAnchor.propRadius(member, pose) * height * (scaleX + scaleY) / 2 }

        /// On a seat exactly, at rest.
        init(_ member: CastMember, on seat: CGRect) {
            self.init(member, x: Double(seat.midX), feet: Double(seat.maxY), height: Double(seat.height))
        }

        init(_ member: CastMember, x: Double, feet: Double, height: Double) {
            self.member = member
            self.x = x
            self.feet = feet
            self.height = height
        }
    }

    /// The soft dark on the floor under someone.
    struct Shadow: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var opacity: Double
    }

    struct Flood: Equatable, Sendable {
        /// Where it already is. Its edge turns the words it passes.
        enum Area: Equatable, Sendable {
            case circle(CGPoint, Double)
            /// Everything inside an outline.
            case path(Path)

            var path: Path {
                switch self {
                case .circle(let c, let r):
                    return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                case .path(let path): return path
                }
            }
        }

        var host: CastMember
        var area: Area
        /// The gradient's middle, and how far it goes to its last colour.
        var middle: CGPoint
        var radius: Double
        /// Slow light and dark from the middle outwards: 0 to 1, and how far
        /// they have turned, in degrees.
        var rays = 0.0
        var turn = 0.0
        var opacity = 1.0
    }

    /// A small thing that isn't somebody.
    enum Mark: Equatable, Sendable {
        /// The four-pointed spark, from its middle to a tip.
        case star(CGPoint, Double, turn: Double, UInt32, Double)
        case disc(CGPoint, Double, UInt32, Double)
        /// Light without an edge.
        case glow(CGPoint, Double, UInt32, Double)
        /// A ring on the floor: half its width and height.
        case ring(CGPoint, CGSize, width: Double, UInt32, Double)
        /// Mars's, from off the top of the page down to its tip; `down` is
        /// how much of it has struck.
        case bolt(tip: CGPoint, down: Double, scale: Double, Double)
        case shape(Path, UInt32, Double)
    }

    /// How far a letter or a word is from its place.
    struct Piece: Equatable, Sendable {
        var opacity = 0.0
        var x = 0.0
        var y = 0.0
        var scale = 1.0
        var turn = 0.0

        static let there = Piece(opacity: 1)
    }

    struct Camera: Equatable, Sendable {
        var x = 0.0
        var y = 0.0
        var zoom = 1.0
    }

    /// White over the old page and the new one.
    var page = 0.0
    /// Moves the whole picture.
    var camera = Camera()
    var leaverShadow: Shadow?
    var leaver: Figure?
    var rings: [Mark] = []
    var flood: Flood?
    /// By letter, and by word. Shown on the flood in its text colour, and in
    /// black where it isn't.
    var title: [Piece] = []
    var line: [Piece] = []
    var arriverShadow: Shadow?
    var behind: [Mark] = []
    var arriver: Figure?
    var inFront: [Mark] = []
    var name = Piece()
    var said: [Piece] = []
    /// The button and how far under its place it still is.
    var button = Piece()
    var skip = 1.0
}
