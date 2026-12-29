import SwiftUI
import DesignSystem

/// The trail segment drawn between two consecutive path nodes.
///
/// It strokes a straight line from directly below the previous node's center to
/// directly above this node's center, so the serpentine reads as one continuous
/// trail even though each node sways to a different horizontal offset. Drawn
/// per-row (no global geometry) so the path reflows cleanly under Dynamic Type —
/// the connector only needs its own row width, read from a local `GeometryReader`.
///
/// `filled` paints the segment in the brand gradient once the trail has been
/// completed up to this point; otherwise it's a faint inactive track.
struct PathConnector: View {
    /// Horizontal offset (points from center) of the node above this segment.
    let fromOffset: CGFloat
    /// Horizontal offset of the node below this segment.
    let toOffset: CGFloat
    /// Whether the previous node is complete — paints the trail as "earned."
    let filled: Bool

    var body: some View {
        GeometryReader { geo in
            let cx = geo.size.width / 2
            Path { path in
                path.move(to: CGPoint(x: cx + fromOffset, y: 0))
                path.addLine(to: CGPoint(x: cx + toOffset, y: geo.size.height))
            }
            .stroke(style: StrokeStyle(lineWidth: 7, lineCap: .round))
            .foregroundStyle(strokeStyle)
        }
        .frame(height: LearningPathMetrics.connectorHeight)
        .accessibilityHidden(true)
    }

    private var strokeStyle: AnyShapeStyle {
        filled
            ? AnyShapeStyle(BrandGradient.mercHorizontal)
            : AnyShapeStyle(BrandColor.border)
    }
}

/// One half of the curve between two stops of the white path, in the row of
/// the stop it touches. In halves, because a row is drawn over the one before
/// it: a whole curve would cross its neighbour's disc.
///
/// From stop `from` to stop `to`, a row lower, with `m` halfway between:
/// `C (from, half a row) (to, half a row) (to, a row)`, cut at its middle.
struct PathLineHalf: Shape {
    enum Half { case leaving, arriving }

    /// Points from the centre.
    let from: CGFloat
    let to: CGFloat
    let half: Half

    func path(in rect: CGRect) -> Path {
        let centre = rect.midX, middle = rect.midY, eighth = rect.height / 8
        let m = (from + to) / 2
        // On past the row's edge, along the curve: the line leans there, so an
        // end cut square to it would leave a nick. The row's clip trims it.
        let over: CGFloat = 5
        let lean = (to - from) / 4 / eighth * over
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: centre + x, y: y) }
        return Path { path in
            switch half {
            case .leaving:
                path.move(to: point(from, middle))
                path.addCurve(to: point(m, rect.maxY), control1: point(from, middle + 2 * eighth),
                              control2: point((from + m) / 2, middle + 3 * eighth))
                path.addLine(to: point(m + lean, rect.maxY + over))
            case .arriving:
                path.move(to: point(m - lean, rect.minY - over))
                path.addLine(to: point(m, rect.minY))
                path.addCurve(to: point(to, middle), control1: point((m + to) / 2, rect.minY + eighth),
                              control2: point(to, rect.minY + 2 * eighth))
            }
        }
    }
}

#if os(iOS)
/// The white path's line through one row: the half that arrives at the row's
/// stop and the half that leaves it. Grey, and violet as far as the student
/// has walked.
struct WhitePathLine: View {
    struct Segment: Equatable {
        let from: CGFloat
        let to: CGFloat
        /// Counted in its unit.
        let index: Int
        /// The stop it starts from is finished.
        let isDone: Bool
    }

    /// nil where the unit starts or ends.
    let arriving: Segment?
    let leaving: Segment?
    let run: PathLineRun?

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        TimelineView(.animation(paused: run == nil)) { context in
            ZStack {
                if let arriving { half(.arriving, of: arriving, at: context.date) }
                if let leaving { half(.leaving, of: leaving, at: context.date) }
            }
        }
        // A round end belongs to its own row. A point over, so no seam shows
        // while the path scrolls.
        .clipShape(Rectangle().inset(by: -1))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func half(_ half: PathLineHalf.Half, of segment: Segment, at date: Date) -> some View {
        stroke(half, of: segment, share: run?.grey(segment.index, at: date) ?? 1,
               color: contrast == .increased ? BrandColor.border : BrandColor.surfaceElevated)
        if segment.isDone {
            // With Increase Contrast the grey ahead is dark, and the way
            // walked must not be the paler of the two.
            stroke(half, of: segment, share: run?.violet(segment.index, at: date) ?? 1,
                   color: contrast == .increased ? BrandColor.pathDoneLip : BrandColor.pathDone)
        }
    }

    /// `share`: of the whole segment.
    @ViewBuilder
    private func stroke(_ half: PathLineHalf.Half, of segment: Segment, share: Double, color: Color) -> some View {
        let drawn = min(max(half == .leaving ? share * 2 : share * 2 - 1, 0), 1)
        if drawn > 0 {
            PathLineHalf(from: segment.from, to: segment.to, half: half)
                .trim(from: 0, to: drawn)
                .stroke(color, style: StrokeStyle(lineWidth: WhitePathMetrics.lineWidth, lineCap: drawn < 1 ? .round : .butt))
        }
    }
}
#endif
