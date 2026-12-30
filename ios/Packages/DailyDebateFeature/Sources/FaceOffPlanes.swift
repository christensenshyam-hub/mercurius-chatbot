import SwiftUI
import DesignSystem

/// The two halves with the bright seam between them. On a phone Mars's is on
/// top and the seam falls from right to left under it; on a wide page they
/// stand side by side and the seam leans.
struct FaceOffPlanes<Them: View, You: View>: View {
    let page: FaceOffPage
    /// How far the seam falls across a phone.
    var drop: CGFloat = 22
    /// The least height of Mars's half on a phone, and of the words of both on
    /// a wide page.
    var minHeight: CGFloat = 0
    var verticalPadding: CGFloat = 32
    var alignment: VerticalAlignment = .top
    @ViewBuilder let them: Them
    @ViewBuilder let you: You
    @FaceOffSettings private var settings

    var body: some View {
        #if os(iOS)
        if settings.isWhite {
            // One column on the page: no halves and no seam.
            VStack(spacing: 0) {
                them
                    .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottom)
                you
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, WhiteFaceOff.margin)
        } else {
            halves
        }
        #else
        halves
        #endif
    }

    @ViewBuilder
    private var halves: some View {
        if page.isWide {
            SideBySide(gap: page.gap, minHeight: minHeight) {
                them.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                you.frame(maxWidth: .infinity, maxHeight: .infinity,
                          alignment: alignment == .center ? .leading : .topLeading)
            }
            .padding(.horizontal, page.margin)
            .padding(.top, verticalPadding)
            .padding(.bottom, min(verticalPadding, 24))
            .background {
                ZStack {
                    FaceOff.marsPlane
                    WideHalf(isLeft: false).fill(FaceOff.youPlane)
                    WideSeam().stroke(FaceOff.seam, lineWidth: 2)
                }
                .runsToTheSides()
            }
            .clipped()
        } else {
            VStack(spacing: 0) {
                them
                    .padding(.horizontal, page.margin)
                    .padding(.bottom, drop)
                    .frame(maxWidth: .infinity, minHeight: minHeight + drop, alignment: .bottom)
                    .background { FaceOff.marsPlane.runsToTheSides() }
                you
                    .padding(.horizontal, page.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background {
                        ZStack {
                            FallingHalf(drop: drop).fill(FaceOff.youPlane)
                            FallingSeam(drop: drop).stroke(FaceOff.seam, lineWidth: 2)
                        }
                        .padding(.top, -drop)
                        .runsToTheSides()
                    }
            }
        }
    }
}

extension View {
    /// Under an iPhone's or an iPad's side safe areas. Not on the Mac: its
    /// sidebar is one, and the seam would leave the middle of the page.
    @ViewBuilder
    func runsToTheSides() -> some View {
        #if os(iOS)
        ignoresSafeArea(edges: .horizontal)
        #else
        self
        #endif
    }
}

/// Two columns of the same width and height.
private struct SideBySide: Layout {
    let gap: CGFloat
    let minHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 900
        let column = ProposedViewSize(width: (width - gap) / 2, height: nil)
        let heights = subviews.map { $0.sizeThatFits(column).height }
        return CGSize(width: width, height: max(minHeight, heights.max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = (bounds.width - gap) / 2
        for (index, column) in subviews.enumerated() {
            column.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + gap), y: bounds.minY),
                         proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// The seam leans 8 degrees: this much of the height each side of the middle.
private let lean = 0.0703

/// One half of a row that the leaning seam cuts in two.
struct WideHalf: InsettableShape {
    let isLeft: Bool
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let top = rect.midX + lean * rect.height, bottom = rect.midX - lean * rect.height
        let side = isLeft ? rect.minX + inset : rect.maxX - inset
        let gap = isLeft ? -inset : inset
        return Path { path in
            path.move(to: CGPoint(x: side, y: rect.minY + inset))
            path.addLine(to: CGPoint(x: top + gap, y: rect.minY + inset))
            path.addLine(to: CGPoint(x: bottom + gap, y: rect.maxY - inset))
            path.addLine(to: CGPoint(x: side, y: rect.maxY - inset))
            path.closeSubpath()
        }
    }

    func inset(by amount: CGFloat) -> WideHalf { WideHalf(isLeft: isLeft, inset: inset + amount) }
}

struct WideSeam: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX + lean * rect.height, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX - lean * rect.height, y: rect.maxY))
        }
    }
}

private struct FallingHalf: Shape {
    let drop: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + drop))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct FallingSeam: Shape {
    let drop: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + drop))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

/// Mars on the page: his light behind him and his shadow under him, in the
/// website's proportions. Decoration, like every `CastView`.
struct MarsFigure: View {
    let beat: DebateBeat?
    /// The room he is given; he is about half as tall again.
    let slot: CGFloat
    var isOver = false

    /// The page's bottom, under his soles.
    static func height(slot: CGFloat) -> CGFloat { slot * 1.693 }

    var body: some View {
        let cue: CastCue = beat.map(CastCue.debate) ?? .ready
        Color.clear
            .frame(width: slot, height: Self.height(slot: slot))
            .overlay(alignment: .topLeading) {
                Ellipse()
                    .fill(EllipticalGradient(stops: [
                        .init(color: FaceOff.hex(0xFF7A3D).opacity(0.34), location: 0),
                        .init(color: FaceOff.hex(0xFF5A46).opacity(0.12), location: 0.6),
                        .init(color: FaceOff.hex(0xFF5A46).opacity(0), location: 1),
                    ]))
                    .frame(width: slot * 1.5, height: slot * 1.58)
                    .position(x: slot / 2, y: slot * 0.86)
                Ellipse()
                    .fill(FaceOff.hex(0x140516).opacity(0.5))
                    .frame(width: slot * 0.68, height: slot * 0.088)
                    .position(x: slot * 0.513, y: slot * 1.665)
                CastView(.mars, cue, visible: slot * 1.534, isOver: isOver)
                    .position(x: slot / 2, y: slot * (1.665 - 1.534 / 2))
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
