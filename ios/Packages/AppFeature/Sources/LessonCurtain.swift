import SwiftUI
import DesignSystem

/// How a lesson's window comes up on white. The window is there at once, with
/// the lesson live in it; a curtain with the old page's picture lies over it
/// and goes away. Nothing in the lesson waits for it.
enum LessonCurtain {
    enum Kind: Equatable, Sendable {
        /// A circle of the accent grows from the tapped disc (`center`, in the
        /// window), and the lesson shows through a second one inside it.
        case circle(center: CGPoint)
        /// The picture fades out.
        case fade
    }

    /// Seconds from the curtain's first frame to its last.
    static let circleLength = 0.62
    static let fadeLength = 0.2
    /// A curtain is never up longer, whatever happened to its clock.
    static let limit = 0.8

    /// - Parameters:
    ///   - isUp: a lesson is open already: the next one takes its place.
    ///   - origin: the disc, for a tap on the path. Without one (a reminder, a
    ///     link, Home, Ask) there is nowhere for the circle to start.
    ///   - isStill: Reduce Motion or VoiceOver.
    /// - Returns: nil for the system's own slide, or no change at all.
    static func kind(look: BrandLook, isUp: Bool, origin: CGRect?, isStill: Bool) -> Kind? {
        guard look == .white, !isUp else { return nil }
        guard let origin, !isStill else { return .fade }
        return .circle(center: CGPoint(x: origin.midX, y: origin.midY))
    }

    /// To the corner farthest from `center`.
    static func radius(from center: CGPoint, in size: CGSize) -> CGFloat {
        hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y))
    }

    private static func ease(_ u: Double) -> Double {
        let u = min(max(u, 0), 1)
        return u * u * (3 - 2 * u)
    }

    /// The circle and the hole in it, as shares of the radius, `t` seconds in.
    static func circle(_ t: Double) -> Double { ease(t / 0.42) }
    static func hole(_ t: Double) -> Double { ease((t - 0.15) / (circleLength - 0.15)) }
    static func fade(_ t: Double) -> Double { 1 - min(max(t / fadeLength, 0), 1) }

    static func length(_ kind: Kind) -> Double {
        switch kind {
        case .circle: circleLength
        case .fade: fadeLength
        }
    }
}

#if os(iOS)
import UIKit

/// A curtain on its way: what it does, and the old page's picture, held in
/// memory for as long as it takes.
struct LessonCurtainRun: Identifiable {
    let id = UUID()
    let kind: LessonCurtain.Kind
    let picture: UIView
}

/// The curtain, over the lesson. Every frame is drawn from the seconds since
/// its first one, so a lesson that is slow to build costs it no motion.
struct LessonCurtainView: View {
    let run: LessonCurtainRun
    let onEnd: () -> Void

    @State private var start: Date?

    var body: some View {
        TimelineView(.animation) { context in
            let t = start.map { max(context.date.timeIntervalSince($0), 0) } ?? 0
            GeometryReader { geo in
                switch run.kind {
                case .circle(let center): circle(t, center: center, size: geo.size)
                case .fade: Picture(view: run.picture).opacity(LessonCurtain.fade(t))
                }
            }
        }
        .ignoresSafeArea()
        // The second tap of a double tap lands here, not on the first screen
        // of a lesson nobody has seen yet.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityHidden(true)
        // The path is Merc's, whoever hosts the lesson.
        .brandTheme(.merc)
        .task {
            start = .now
            try? await Task.sleep(for: .seconds(LessonCurtain.length(run.kind)))
            if !Task.isCancelled { onEnd() }
        }
    }

    private func circle(_ t: Double, center: CGPoint, size: CGSize) -> some View {
        let radius = LessonCurtain.radius(from: center, in: size)
        let disc = radius * LessonCurtain.circle(t), hole = radius * LessonCurtain.hole(t)
        return ZStack {
            Picture(view: run.picture)
            Circle()
                .fill(BrandColor.accent)
                .frame(width: disc * 2, height: disc * 2)
                .position(center)
        }
        .mask { Pierced(center: center, radius: hole).fill(style: FillStyle(eoFill: true)) }
    }

    /// The page with a hole in it.
    private struct Pierced: Shape {
        let center: CGPoint
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            Path { path in
                path.addRect(rect)
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }

    private struct Picture: UIViewRepresentable {
        let view: UIView

        func makeUIView(context: Context) -> UIView { view }
        func updateUIView(_ view: UIView, context: Context) {}
    }
}

/// The window this view is in, for the picture: with two on an iPad, the first
/// scene's can be the other one.
@MainActor
final class WindowHolder {
    weak var window: UIWindow?

    /// The page as it is on screen now.
    func picture() -> UIView? { window?.snapshotView(afterScreenUpdates: false) }
}

struct WindowReader: UIViewRepresentable {
    let holder: WindowHolder

    func makeUIView(context: Context) -> UIView { Probe(holder: holder) }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Probe: UIView {
        let holder: WindowHolder

        init(holder: WindowHolder) {
            self.holder = holder
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        /// Kept when it goes away: a cover takes the shell out of its window,
        /// which is still the one.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { holder.window = window }
        }
    }
}
#endif
