import SwiftUI

/// Where a row stands in its `Section`, which decides the edges it draws.
public enum FormRowPlace: Sendable {
    case only, first, middle, last

    /// The place of row `index` of `count`.
    public init(_ index: Int, of count: Int) {
        switch (index <= 0, index >= count - 1) {
        case (true, true): self = .only
        case (true, false): self = .first
        case (false, true): self = .last
        case (false, false): self = .middle
        }
    }

    var opensGroup: Bool { self == .only || self == .first }
    var closesGroup: Bool { self == .only || self == .last }
}

public extension View {
    /// White iPhone look: this row's part of the hairline round its group. A
    /// `Form` draws no edge round a section, and on white its rows are the
    /// page's own colour, so each row draws its share. At night and on the Mac
    /// it changes nothing.
    ///
    /// Leave out the section's own `listRowBackground` on white: only one of
    /// the two would show. The lines between rows stay the system's.
    ///
    /// `isField`: the student types in it, so its edge is a control's.
    @ViewBuilder func whiteFormRow(_ place: FormRowPlace, isField: Bool = false) -> some View {
        #if os(iOS)
        modifier(WhiteFormRow(place: place, isField: isField))
        #else
        self
        #endif
    }
}

/// A group's outline as one of its rows sees it. The path goes on past the
/// row at an open side, so it must be clipped to the row.
struct FormRowEdge: Shape {
    let place: FormRowPlace
    var lineWidth: CGFloat = 1

    /// The system clips a group to its own corner: about 10 points before
    /// iOS 26 and about 26 since. A line that starts to curve earlier than
    /// that clip is never cut by it.
    static let radius: CGFloat = 28
    /// How far along its sides a continuous corner reaches, in radii.
    static let cornerReach: CGFloat = 1.53

    func path(in rect: CGRect) -> Path {
        // The corner has to be over before the next row starts.
        let radius = min(Self.radius, place == .only ? rect.height / 2 : rect.height / Self.cornerReach)
        let past = Self.radius * 2
        var box = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        if !place.opensGroup {
            box.origin.y -= past
            box.size.height += past
        }
        if !place.closesGroup { box.size.height += past }
        return RoundedRectangle(cornerRadius: max(0, radius - lineWidth / 2), style: .continuous).path(in: box)
    }
}

#if os(iOS)
private struct WhiteFormRow: ViewModifier {
    let place: FormRowPlace
    let isField: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.listRowBackground(
                BrandColor.surface
                    .overlay(FormRowEdge(place: place).stroke(isField ? BrandColor.controlEdge : BrandColor.border, lineWidth: 1))
                    .clipped()
            )
        } else {
            content
        }
    }
}
#endif
