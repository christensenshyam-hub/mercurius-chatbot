import SwiftUI

/// Mina, Mars, Sol or Luna on a page without a `mercStage`. Decoration: it takes no
/// touch and VoiceOver doesn't stop on it, so the words beside it have to say
/// who is speaking (`CastMember.name`).
///
///     CastView(.mina, .act, visible: 60)
public struct CastView: View {
    private let member: CastMember
    private let cue: CastCue
    private let visible: CGFloat
    private let play: Int
    private let isResting: Bool
    private let isOver: Bool
    private let headOnly: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var actor = CastActor()
    @State private var isOnScreen = true
    @State private var isBusy = true
    @State private var settled = false
    @State private var hasArrived = false

    /// `visible`: how tall they are. `play`: raise it to start the same cue
    /// over. `isResting`: someone else has the page, so they are a picture:
    /// one at a time performs. `isOver`: they have played this cue already, so
    /// they arrive in the pose it ends in. `headOnly`: the page shows their
    /// head and nothing else, so the face says it all.
    public init(_ member: CastMember, _ cue: CastCue, visible: CGFloat = MercSpec.size(.asking).target, play: Int = 0,
                isResting: Bool = false, isOver: Bool = false, headOnly: Bool = false) {
        self.member = member
        self.cue = cue
        self.visible = visible
        self.play = play
        self.isResting = isResting
        self.isOver = isOver
        self.headOnly = headOnly
    }

    /// The room they take on the page. A gesture may reach a little past it.
    public static func width(visible: CGFloat, _ member: CastMember) -> CGFloat {
        visible * (member == .sol ? 0.96 : 0.64)
    }

    private var isStill: Bool {
        #if DEBUG
        if MercDebug.reduceMotion || MercDebug.motionOff { return true }
        #endif
        // Beside help lines nothing moves.
        return reduceMotion || cue == .debate(.calm)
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
                moment: actor.moment(member, isResting ? .ready : cue, play: play, now: now, isStill: isStill, rests: isResting,
                                     isOver: isOver, headOnly: headOnly)))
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

/// One of them holding a cue, as a picture: for an image that is rendered and
/// shared, where nothing moves. Drawn to the soles, like `CastView`.
public struct CastPicture: View {
    private let member: CastMember
    private let cue: CastCue
    private let visible: CGFloat

    public init(_ member: CastMember, _ cue: CastCue, visible: CGFloat) {
        self.member = member
        self.cue = cue
        self.visible = visible
    }

    public var body: some View {
        let width = CastView.width(visible: visible, member)
        CastFigureView(figure: CastFigure(member: member, x: width / 2, feet: visible, height: visible,
                                          moment: CastActing.still(member, cue)))
            .frame(width: width, height: visible, alignment: .topLeading)
    }
}

/// The still face beside an earlier line, and in small places.
public struct CastBadge: View {
    private let member: CastMember
    private let size: CGFloat
    @Environment(\.brandLook) private var look

    public init(_ member: CastMember, size: CGFloat = MercSpec.size(.history).target) {
        self.member = member
        self.size = size
    }

    /// `MercMascot` draws its disc a tenth larger all round. On white his is
    /// the size of the others'.
    private var mercSize: CGFloat { look == .white ? size / 1.2 : size }

    public var body: some View {
        if member == .merc {
            MercMascot(.idle, size: mercSize, presentation: .bust, emphasis: .badge, idleLife: false)
        } else {
            Canvas { context, _ in
                let disc = Path(ellipseIn: CGRect(x: 0, y: 0, width: size, height: size))
                context.fill(disc, with: .color(member.discColor))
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
                    SolArt.draw(pen, height: size * 0.92, pose: .still, glow: 0, isOnWhite: look == .white)
                case .luna:
                    pen.move(size * 0.46, size * 1.66)
                    LunaArt.draw(pen, height: size * 1.66, pose: .still, isOnWhite: look == .white)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

/// Who is speaking, in words: "Mars".
public struct CastLabel: View {
    private let member: CastMember

    public init(_ member: CastMember) { self.member = member }

    public var body: some View {
        Text(member.name)
            .brandType(.hostName, night: BrandFont.caption.weight(.heavy))
            .foregroundStyle(member.nameColor)
    }
}

/// One `CastFigure`, drawn.
struct CastFigureView: View, Equatable {
    let figure: CastFigure
    @Environment(\.brandLook) private var look

    nonisolated static func == (a: Self, b: Self) -> Bool { a.figure == b.figure }

    /// Room round the drawing for the glow, the glint and a reaching hand, in
    /// heights.
    private static let reach = 0.8

    var body: some View {
        let h = figure.height, side = h * (1 + 2 * Self.reach)
        Canvas { context, _ in
            var pen = CastPen(context)
            pen.move(side / 2 + h * figure.moment.shift.width, h * (1 + Self.reach) + h * figure.moment.shift.height)
            pen.cast(figure.member, height: h, pose: figure.moment.pose, glow: look == .white ? 0 : 0.7, isOnWhite: look == .white)
            if figure.member == .sol, let s = figure.moment.spark {
                pen.move(0, -h / 2)
                pen.star(h * s.x, h * s.y, h * s.size, 0xFFE58E, turned: s.turn)
            }
        }
        .frame(width: side, height: side)
        .opacity(figure.opacity)
        .position(x: figure.x, y: figure.feet - h / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension CastPen {
    /// Draws any of the four with their soles at the pen's origin, and all the
    /// pose does to them. `glow`: the light round Sol, which only shows in the
    /// dark. `isOnWhite`: on the white page, or in a scene that starts there.
    func cast(_ member: CastMember, height h: Double, pose: CastPose, glow: Double = 0, isOnWhite: Bool) {
        var pen = self
        if pose.hop != 0 { pen.move(0, -h * pose.hop / 280) }
        if pose.lean != 0 { pen.turn(pose.lean) }
        if pose.squash != 0 { pen.scale(1 + pose.squash, 1 - pose.squash) }
        switch member {
        case .merc: break
        case .mina: MinaArt.draw(pen, height: h, pose: pose)
        case .mars: MarsArt.draw(pen, height: h, pose: pose)
        case .luna: LunaArt.draw(pen, height: h, pose: pose, isOnWhite: isOnWhite)
        case .sol:
            pen.move(0, -h / 2)
            SolArt.draw(pen, height: h, pose: pose, glow: glow, isOnWhite: isOnWhite)
        }
    }
}

/// A thin light edge round someone who stands on a flood of their own colour:
/// Luna's arms are the sky's blue and Merc's are his violet, and their hands
/// came loose. `HandoffPaint` draws it, as a shadow of the whole figure.
enum CastRim {
    /// `strength`: 0 to 1.
    static func color(_ strength: Double) -> Color { .white.opacity(0.75 * strength) }
    /// How soft, for a figure this tall on the page.
    static func radius(height: Double) -> Double { height * 0.011 }
}
