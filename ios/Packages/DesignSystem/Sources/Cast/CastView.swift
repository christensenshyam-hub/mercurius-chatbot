import SwiftUI

/// Mina, Mars or Sol on a page without a `mercStage`. Decoration: it takes no
/// touch and VoiceOver doesn't stop on it, so the words beside it have to say
/// who is speaking (`CastMember.label`).
///
///     CastView(.mina, .act, visible: 60)
public struct CastView: View {
    private let member: CastMember
    private let cue: CastCue
    private let visible: CGFloat
    private let play: Int
    private let isResting: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var actor = CastActor()
    @State private var isOnScreen = true
    @State private var isBusy = true
    @State private var settled = false
    @State private var hasArrived = false

    /// `visible`: how tall they are. `play`: raise it to start the same cue
    /// over. `isResting`: someone else has the page, so they are a picture:
    /// one at a time performs.
    public init(_ member: CastMember, _ cue: CastCue, visible: CGFloat = MercSpec.size(.asking).target, play: Int = 0,
                isResting: Bool = false) {
        self.member = member
        self.cue = cue
        self.visible = visible
        self.play = play
        self.isResting = isResting
    }

    /// The room they take on the page. A gesture may reach a little past it.
    public static func width(visible: CGFloat, _ member: CastMember) -> CGFloat {
        visible * (member == .sol ? 0.96 : 0.64)
    }

    private var isStill: Bool {
        #if DEBUG
        if MercDebug.reduceMotion || MercDebug.motionOff { return true }
        #endif
        return reduceMotion
    }

    private var isActive: Bool {
        #if os(macOS)
        return scenePhase != .background
        #else
        return scenePhase == .active
        #endif
    }

    public var body: some View {
        let width = Self.width(visible: visible, member)
        MercFrames(runs: !isStill && !settled && isOnScreen && isActive, isSlow: !isBusy) {
            let now = Self.now()
            CastFigureView(figure: CastFigure(
                member: member, x: Double(width) / 2, feet: Double(visible),
                height: actor.height(Double(visible), now: now, isStill: isStill),
                moment: actor.moment(member, isResting ? .ready : cue, play: play, now: now, isStill: isStill, rests: isResting)))
        }
        // Without a stage nobody hands the place over: they fade in, and leave
        // with their row.
        .opacity(hasArrived || isStill ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.16)) { hasArrived = true } }
        .frame(width: width, height: visible, alignment: .topLeading)
        .onGeometryChange(for: Bool.self) { proxy in
            guard let window = proxy.bounds(of: .scrollView) else { return true }
            return window.intersects(CGRect(origin: .zero, size: proxy.size))
        } action: { isOnScreen = $0 }
        .task(id: Beat(member: member, cue: cue, play: play, isResting: isResting)) {
            (isBusy, settled) = (true, false)
            // Into the resting pose first; then nothing is drawn any more.
            try? await Task.sleep(for: .seconds(isResting ? 0.5 : CastActing.actLength))
            if !Task.isCancelled { (isBusy, settled) = (false, isResting) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Beat: Equatable {
        var member: CastMember
        var cue: CastCue
        var play: Int
        var isResting: Bool
    }

    static func now() -> TimeInterval {
        #if DEBUG
        return ProcessInfo.processInfo.systemUptime * MercDebug.timeScale
        #else
        return ProcessInfo.processInfo.systemUptime
        #endif
    }
}

/// The still face beside an earlier line, and in small places.
public struct CastBadge: View {
    private let member: CastMember
    private let size: CGFloat

    public init(_ member: CastMember, size: CGFloat = MercSpec.size(.history).target) {
        self.member = member
        self.size = size
    }

    public var body: some View {
        if member == .merc {
            MercMascot(.idle, size: size, presentation: .bust, emphasis: .badge, idleLife: false)
        } else {
            Canvas { context, _ in
                let disc = Path(ellipseIn: CGRect(x: 0, y: 0, width: size, height: size))
                context.fill(disc, with: .color(member.tint.opacity(0.18)))
                context.clip(to: disc)
                var pen = CastPen(context)
                switch member {
                case .merc: break
                case .mina:
                    pen.move(size * 0.5, size * 1.66)
                    MinaArt.draw(pen, height: size * 1.66, pose: .still)
                case .mars:
                    pen.move(size * 0.48, size * 1.68)
                    MarsArt.draw(pen, height: size * 1.68, pose: .still)
                case .sol:
                    pen.move(size * 0.5, size * 0.5)
                    SolArt.draw(pen, height: size * 0.92, pose: .still, glow: 0)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

/// Who is speaking, in words: "Mars · Debate".
public struct CastLabel: View {
    private let member: CastMember

    public init(_ member: CastMember) { self.member = member }

    public var body: some View {
        Text(member.label)
            .font(BrandFont.caption.weight(.heavy))
            .foregroundStyle(member.tint)
    }
}

/// One `CastFigure`, drawn.
struct CastFigureView: View, Equatable {
    let figure: CastFigure

    /// Room round the drawing for the glow, the glint and a reaching hand, in
    /// heights.
    private static let reach = 0.8

    var body: some View {
        let h = figure.height, side = h * (1 + 2 * Self.reach)
        Canvas { context, _ in
            var pen = CastPen(context)
            pen.move(side / 2 + h * figure.moment.shift.width, h * (1 + Self.reach) + h * figure.moment.shift.height)
            let pose = figure.moment.pose
            switch figure.member {
            case .merc: break
            case .mina: MinaArt.draw(pen, height: h, pose: pose)
            case .mars: MarsArt.draw(pen, height: h, pose: pose)
            case .sol:
                pen.move(0, -h / 2)
                SolArt.draw(pen, height: h, pose: pose, glow: 0.7)
                if let s = figure.moment.spark { pen.star(h * s.x, h * s.y, h * s.size, 0xFFE58E, turned: s.turn) }
            }
        }
        .frame(width: side, height: side)
        .opacity(figure.opacity)
        .position(x: figure.x, y: figure.feet - h / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
