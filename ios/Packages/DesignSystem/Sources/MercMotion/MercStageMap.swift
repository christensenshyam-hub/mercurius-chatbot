import CoreGraphics
import Foundation

/// The real places on the screen Merc moves between, in one coordinate space.
struct MercStageMap: Equatable, Sendable {
    /// The whole stage.
    var bounds: CGRect
    /// What his places scroll in (`mercWindow()`). He is cut off at its top
    /// and bottom, as the page is.
    var window: CGRect?
    /// What the host marked with `mercSpot(_:)`.
    var rects: [MercSpot: CGRect]
    /// How each mark sets his size; `.part` when it isn't here.
    var fits: [MercSpot: MercFit] = [:]
    /// Text, bubbles and controls marked with `mercKeepsClear()`: he never
    /// flies over one.
    var keepClear: [CGRect] = []
    /// A `MercPeek` draws him at the pill, so the stage doesn't.
    var peeksElsewhere = false
    /// Where he last stood at places that are no longer marked. Only for
    /// setting off from one (`MercPerformer`).
    var gone: [MercSpot: Stand] = [:]
    /// How far down the page still shows. The keyboard makes the stage shorter
    /// at once, and the screen follows (`MercPerformer`).
    var end: CGFloat?
    /// Less room than the mark has: the top of the window is that near
    /// (`MercPerformer`).
    var caps: [MercSpot: Double] = [:]

    /// How far round his own frame `MercView` lets him fly, in heights.
    static let inlineReach: CGFloat = 1.4

    /// Merc alone in his own frame, with nothing marked around him.
    static func inline(size: CGFloat) -> MercStageMap {
        let frame = CGRect(x: 0, y: 0, width: size * 160 / 180, height: size)
        return MercStageMap(bounds: frame.insetBy(dx: -size * inlineReach, dy: -size * 0.7), rects: [.home: frame],
                            fits: [.home: .fill])
    }

    /// Ground to stand on: where his soles are, and what is free above.
    struct Stand: Equatable, Sendable {
        var x: Double
        var feet: Double
        /// The visible height there is room for.
        var room: Double
        var isFilled = false
        /// `MercFit.steady`
        var isSteady = false

        /// The height of his art box here, or for a helper the one he would
        /// have at the helper's size.
        func height(_ role: MercRole, of member: CastMember = .merc) -> Double {
            if isFilled { return Double(MercSpec.artHeight(visible: room)) }
            if isSteady { return Double(MercSpec.artHeight(visible: min(MercSpec.besideReply(member), max(room, 0)))) }
            return Double(MercSpec.artHeight(role, room: room))
        }
    }

    /// What can be seen of the page.
    var open: CGRect {
        guard let window else { return bounds }
        return CGRect(x: bounds.minX, y: window.minY, width: bounds.width, height: window.height)
    }

    /// The stage as it is on the screen now.
    var seen: CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(bounds.height, (end ?? bounds.maxY) - bounds.minY))
    }

    /// Where he stands for a spot, or nil when the host hasn't marked it.
    func marked(_ spot: MercSpot) -> Stand? {
        guard var stand = ground(spot) else { return nil }
        if let cap = caps[spot], !stand.isFilled { stand.room = min(stand.room, cap) }
        return stand
    }

    private func ground(_ spot: MercSpot) -> Stand? {
        func slot(_ spot: MercSpot) -> Stand? {
            rects[spot].map { rect in
                if fits[spot] == .fill {
                    return Stand(x: Double(rect.midX), feet: Double(rect.minY + rect.height * MercSpec.solesShare),
                                 room: Double(MercSpec.visibleHeight(art: rect.height)), isFilled: true)
                }
                return Stand(x: Double(rect.midX), feet: Double(rect.maxY), room: Double(rect.height),
                             isSteady: fits[spot] == .steady)
            }
        }
        /// On an edge he has the room `mercHeadroom()` keeps for him.
        func onEdge(x: CGFloat, of card: CGRect) -> Stand {
            Stand(x: Double(x), feet: Double(card.minY), room: Double(MercSpec.size(.asking).target))
        }
        switch spot {
        case .composer:
            return rects[.composer].map { Stand(x: Double($0.maxX) - 30, feet: Double($0.minY), room: .infinity) }
        case .besideCard:
            return slot(.besideCard) ?? rects[.card].map { onEdge(x: $0.minX + 30, of: $0) }
        case .perch:
            return (rects[.perch] ?? rects[.card]).map { onEdge(x: $0.maxX - 34, of: $0) }
        case .home, .panel, .pill, .retry:
            return slot(spot)
        case .card, .numbers, .skill:
            return nil
        }
    }

    /// Falls back to his home, so a missing mark never loses him.
    func stand(_ spot: MercSpot) -> Stand? { marked(spot) ?? marked(.home) }

    /// The place he is leaving, even if it has just gone from the screen.
    func left(_ spot: MercSpot) -> Stand? { marked(spot) ?? gone[spot] }
}

/// Merc in one frame.
struct MercFigure: Equatable, Sendable {
    /// His soles, in stage points. Everything grows and leans from here.
    var x: Double
    var feet: Double
    /// The art box's height.
    var height: Double
    var opacity = 1.0
    /// Degrees about his middle, in the air.
    var spin = 0.0
    var rig = MercRig.rest

    /// The art box's centre.
    var y: Double { feet - height * (Double(MercSpec.solesShare) - 0.5) }
    var visible: Double { height * Double(MercSpec.visibleShare) }
    /// What he covers, standing.
    var body: CGRect { Self.body(x: x, feet: feet, visible: visible) }

    static func body(x: Double, feet: Double, visible: Double) -> CGRect {
        let half = visible * Double(MercSpec.halfWidth)
        return CGRect(x: x - half, y: feet - visible, width: half * 2, height: visible)
    }

    /// `t` seconds into the change from `a` to `b`: the eyes first, the body
    /// after them, and the size on one spring about his soles.
    static func mix(_ a: MercFigure, _ b: MercFigure, _ t: TimeInterval, over duration: TimeInterval) -> MercFigure {
        let u = MercRig.Progress(t, over: duration)
        let size = MercChoreography.resize(t)
        // A finished loop is upright, so it isn't unwound: the short way round.
        let turn = (a.spin - b.spin).remainder(dividingBy: 360)
        return MercFigure(x: a.x + (b.x - a.x) * u.body, feet: a.feet + (b.feet - a.feet) * u.body,
                          height: a.height + (b.height - a.height) * size,
                          opacity: a.opacity + (b.opacity - a.opacity) * u.eyes,
                          spin: b.spin + turn * (1 - u.body),
                          rig: .mix(a.rig, b.rig, u))
    }
}

struct MercParticle: Equatable, Sendable {
    enum Shape: Sendable { case spark, feather, light }
    var shape: Shape
    var x: Double
    var y: Double
    /// Its longest side, in points.
    var size: Double
    var rotation = 0.0
    var opacity: Double
}

/// The gold ribbon behind him, from its faint end to where he is now. It is
/// drawn under Merc, so it comes out from behind him.
struct MercTrail: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        /// 1 where he is, 0 where he was 300 ms ago.
        var life: Double
    }
    var points: [Point] = []
}

/// Everything drawn in one frame.
struct MercFrame: Equatable, Sendable {
    var figure: MercFigure?
    /// The helper in his place (`CastStage`).
    var cast: [CastFigure] = []
    /// Whoever there is most of.
    var drawn: CastMember? {
        let helper = cast.max { $0.opacity < $1.opacity }
        guard let figure, figure.opacity >= helper?.opacity ?? 0 else { return helper?.member }
        return .merc
    }
    var trail = MercTrail()
    var particles: [MercParticle] = []
    /// The checking lens.
    var lens: Lens?
    var knot: Knot?
    /// Goes up when a page that keeps a place for him lays itself out anew:
    /// the empty chat, for the keyboard. The page changes in one step. The
    /// system slides whatever was there before along with the keyboard, and
    /// he crossed the heading, so he is drawn as a new view.
    var cut = 0
    /// Where the page ends now, on its way to `MercStageMap.open`.
    var bottom: CGFloat = 0

    struct Lens: Equatable, Sendable {
        var x: Double
        var y: Double
        var radius: Double
    }

    struct Knot: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        /// 0 tied, 1 pulled straight.
        var pull: Double
        var opacity: Double
    }
}
