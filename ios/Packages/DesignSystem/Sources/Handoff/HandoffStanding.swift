import SwiftUI

/// Who stands on a page, and where: a handoff's seat (`HandoffSeats`).
public struct HandoffStanding: Equatable, Sendable {
    public var member: CastMember
    /// Their own box, soles on its lower edge, in global coordinates.
    public var seat: CGRect

    public init(member: CastMember, seat: CGRect) {
        self.member = member
        self.seat = seat
    }
}

public extension View {
    /// Says where whoever is on this view's `mercStage` stands at rest, each
    /// time that changes. Nil while they have no place, or most of them is out
    /// of view.
    func mercStanding(_ motion: MercMotion, _ found: @escaping (HandoffStanding?) -> Void) -> some View {
        backgroundPreferenceValue(MercSpotKey.self) { marks in
            GeometryReader { page in
                let standing = marks.standing(motion, page)
                Color.clear.onChange(of: standing, initial: true) { found(standing) }
            }
            .accessibilityHidden(true)
        }
    }

    /// The page keeps their places free and draws nobody in them. Inside the
    /// `mercStage`.
    func mercLeavesThePage(_ isOn: Bool) -> some View { mercYields(MercSpotKey.Marks.everywhere, when: isOn) }
}

extension MercSpotKey.Marks {
    static let everywhere = Set(MercSpot.allCases)

    @MainActor fileprivate func standing(_ motion: MercMotion, _ page: GeometryProxy) -> HandoffStanding? {
        let state = motion.state
        // Only their face is there (`mercYields`), unless it is a scene that
        // has taken them all.
        guard yielded == Self.everywhere || !yielded.contains(state.place) else { return nil }
        let map = MercStageMap(bounds: CGRect(origin: .zero, size: page.size), window: window.map { page[$0] },
                               rects: spots.mapValues { page[$0] }, fits: fits)
        guard let seat = map.seat(of: motion.cast.member, state) else { return nil }
        let origin = page.frame(in: .global).origin
        return HandoffStanding(member: motion.cast.member, seat: seat.offsetBy(dx: origin.x, dy: origin.y))
    }
}

extension MercStageMap {
    /// Where `member` stands once nothing moves, as `MercPerformer` fits them:
    /// no taller than what is left under the top of the window.
    func seat(of member: CastMember, _ state: MercMotionState) -> CGRect? {
        guard var stand = stand(state.place) else { return nil }
        let over = stand.feet - Double(open.minY) - 1
        if !stand.isFilled { stand.room = min(stand.room, max(over, 0)) }
        let art = stand.height(MercChoreography.role(state.current.move, state, self), of: member)
        let height = Double(MercSpec.visibleHeight(art: CGFloat(art)))
        guard height >= Double(MercSpec.size(.history).range.lowerBound) else { return nil }
        let body = MercFigure.body(x: stand.x, feet: stand.feet, visible: height)
        let seen = open.intersection(body)
        return !seen.isNull && seen.height > body.height * 0.7 ? body : nil
    }
}
