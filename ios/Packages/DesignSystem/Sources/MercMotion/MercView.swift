import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Merc, drawn from a `MercMotion`. The only view that does.
///
/// On its own it is Merc in place, and a move that travels becomes a short
/// hop. Inside a `mercStage`, put a clear slot marked `.mercSpot(.home)`
/// where he belongs instead, and the stage draws him, so he can fly between
/// the real places on the screen:
///
///     ChatScreen()                         // composer: .mercSpot(.composer)
///         .mercStage(motion)               // exchange: .mercSpot(.home)
public struct MercView: View {
    private let motion: MercMotion
    private let size: CGFloat

    /// `size` is the art box's height; `MercSpec.artHeight` gives it for a
    /// part or a visible height.
    public init(_ motion: MercMotion, size: CGFloat) {
        self.motion = motion
        self.size = size
    }

    public var body: some View {
        MercLayer(motion: motion, map: .inline(size: size), margin: size * MercStageMap.inlineReach)
            .frame(width: size * 160 / 180, height: size, alignment: .topLeading)
            .modifier(MercLifecycle(motion: motion))
    }
}

/// How a mark sets his size.
public enum MercFit: Sendable {
    /// As big as his part asks for (`MercSpec.size`), up to the mark's
    /// height, his soles on its lower edge.
    case part
    /// The same, and he waits for the student here: he rests as big as he is
    /// beside a question.
    case waiting
    /// One size whatever he does here (`MercSpec.besideReply`), up to the
    /// mark's height.
    case steady
    /// His art box is exactly the mark: a picture of its own, such as the one
    /// over the empty chat.
    case fill
}

public extension View {
    /// Marks this view's bounds as one of Merc's places. `hasFloor`: a
    /// `MercGlow` lies behind it.
    func mercSpot(_ spot: MercSpot, fit: MercFit = .part, hasFloor: Bool = false) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) {
            $0.set(spot, $1, fit)
            if hasFloor { $0.floors.insert(spot) }
        }
    }

    /// Marks a part of this view, which may reach outside it.
    func mercSpot(_ spot: MercSpot, in rect: CGRect, fit: MercFit = .part) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .rect(rect)) { $0.set(spot, $1, fit) }
    }

    /// Marks it only while `isOn`: for one row out of many.
    func mercSpot(_ spot: MercSpot, when isOn: Bool) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) { marks, bounds in
            if isOn { marks.set(spot, bounds, .part) }
        }
    }

    /// Text, a bubble or a control near him: he never flies over it, and
    /// nothing that falls from him lies on it. Mark what is around his places
    /// now, not the whole page.
    func mercKeepsClear(when isOn: Bool = true) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) { marks, bounds in
            if isOn { marks.keepClear.append(bounds) }
        }
    }

    /// The same for a part of this view.
    func mercKeepsClear(in rect: CGRect, when isOn: Bool = true) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .rect(rect)) { marks, bounds in
            if isOn { marks.keepClear.append(bounds) }
        }
    }

    /// The host shows his face at these places for now: he isn't drawn there.
    func mercYields(_ spots: Set<MercSpot>, when isOn: Bool) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) { marks, _ in
            if isOn { marks.yielded.formUnion(spots) }
        }
    }

    /// The part of the page his places scroll in: he goes under its edges
    /// with them, and near the top he is no taller than what is left there.
    /// `fade`: how much of its lower end the page fades out over. `hand`: kept
    /// up to date by the page, where it can tell; without one every scroll
    /// counts as the student's.
    func mercWindow(fade: CGFloat = 0, hand: MercScrollHand? = nil) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) {
            $0.window = $1
            $0.fade = fade
            $0.hand = hand
        }
    }

    /// Draws Merc over this view, at the places marked inside it with
    /// `mercSpot(_:)`. The overlay never takes a touch. He isn't drawn while
    /// `.home` is not marked.
    func mercStage(_ motion: MercMotion) -> some View {
        environment(\.isOnMercStage, true).modifier(MercStage(motion: motion))
    }

    /// Any touch in the window (or key, on the Mac) ends a celebration. It
    /// only watches: the touch does whatever it would have done.
    func mercSkipsOnTouch(_ motion: MercMotion) -> some View {
        background(MercTouchWatcher { [weak motion] in motion?.touch() }.allowsHitTesting(false).accessibilityHidden(true))
    }
}

/// Whether the student is moving the page Merc stands on, by finger or by the
/// swing after it. His size waits for that; it follows the app's own scrolls.
@MainActor
public final class MercScrollHand {
    public var isScrolling = false

    public init() {}
}

extension EnvironmentValues {
    /// Whether this view is inside a `mercStage`.
    @Entry var isOnMercStage = false
    /// Whether Merc stands on a `MercGlow`, which on white is his shadow.
    @Entry var mercHasFloor = false
}

struct MercSpotKey: PreferenceKey {
    struct Marks {
        var spots: [MercSpot: Anchor<CGRect>] = [:]
        var fits: [MercSpot: MercFit] = [:]
        var floors: Set<MercSpot> = []
        var yielded: Set<MercSpot> = []
        var keepClear: [Anchor<CGRect>] = []
        var window: Anchor<CGRect>?
        var fade: CGFloat = 0
        var hand: MercScrollHand?

        mutating func set(_ spot: MercSpot, _ bounds: Anchor<CGRect>, _ fit: MercFit) {
            spots[spot] = bounds
            fits[spot] = fit
        }
    }

    static let defaultValue = Marks()
    static func reduce(value: inout Marks, nextValue: () -> Marks) {
        let next = nextValue()
        value.fits.merge(next.fits) { $1 }
        value.spots.merge(next.spots) { $1 }
        value.floors.formUnion(next.floors)
        value.yielded.formUnion(next.yielded)
        value.keepClear += next.keepClear
        if let window = next.window { (value.window, value.fade, value.hand) = (window, next.fade, next.hand) }
    }
}

private struct MercStage: ViewModifier {
    let motion: MercMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(MercSpotKey.self) { marks in
            GeometryReader { proxy in
                let map = MercStageMap(bounds: CGRect(origin: .zero, size: proxy.size),
                                       window: marks.window.map { proxy[$0] },
                                       rects: marks.spots.mapValues { proxy[$0] }, fits: marks.fits,
                                       keepClear: marks.keepClear.map { proxy[$0] },
                                       peeksElsewhere: marks.spots[.pill] != nil)
                let yields = marks.yielded.contains(motion.state.place)
                MercLayer(motion: motion, map: map, margin: 0, isShown: !yields && map.shows(motion.state.place),
                          yields: yields, fade: marks.window == nil ? 0 : marks.fade, hand: marks.hand)
                    .environment(\.mercHasFloor, marks.floors.contains(motion.state.place))
                    .modifier(MercLifecycle(motion: motion))
            }
            // The keyboard makes the stage shorter at once, before the page has
            // moved: over a list, the list's own lower end is where he stops.
            .clipShape(StageClip(below: marks.window == nil ? 0 : 1000))
            .allowsHitTesting(false)
        }
    }
}

/// The stage's bounds, and this much more under them.
private struct StageClip: Shape {
    let below: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + below))
    }
}

private extension MercStageMap {
    /// Whether the place he rests at is on the stage right now.
    func shows(_ place: MercSpot) -> Bool {
        guard let stand = stand(place) else { return false }
        return open.insetBy(dx: -30, dy: 0).intersects(MercFigure.body(x: stand.x, feet: stand.feet, visible: min(stand.room, 80)))
    }
}

/// Merc and his effects in one map. Redraws only while there is something to
/// move.
struct MercLayer: View {
    let motion: MercMotion
    let map: MercStageMap
    /// How far the effects may reach outside this view.
    let margin: CGFloat
    /// Whether he is in view. Worked out from the marks on every pass, never
    /// sent to `motion` with `onChange`: a mark that goes and comes back in
    /// one frame makes SwiftUI drop the second change, and he stood frozen,
    /// half faded, until the page next moved.
    var isShown = true
    /// `mercYields`
    var yields = false
    /// On a stage: he ends where the page does, over this much. Nil: nothing
    /// cuts him off.
    var fade: CGFloat?
    var hand: MercScrollHand?
    @State private var performer = MercPerformer()
    /// Where the page ended when it last stood still. The keyboard makes the
    /// stage and the list shorter at once and the screen follows, so his
    /// lower edge needs frames to get there (`MercPerformer.bottom`), even if
    /// he is at rest or his place already counts as out of view.
    @State private var settledEnd: CGFloat?
    /// A helper has just come in, or is just going (`CastStage`).
    @State private var isActing = false

    var body: some View {
        let end = map.window == nil ? nil : map.open.maxY
        let settles = end != nil && settledEnd != nil && settledEnd != end
        let runs = (motion.drawsFrames && isShown) || settles
        MercFrames(runs: runs, isSlow: isSlow) {
            let frame = frame(motion.clock.now(), runs: runs)
            Group {
                if let fade {
                    MercFrameView(frame: frame, margin: margin).mask(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: fade)
                        }
                        .frame(width: map.open.width, height: max(frame.bottom - map.open.minY, fade))
                        .offset(y: map.open.minY)
                    }
                } else {
                    MercFrameView(frame: frame, margin: margin)
                }
            }
            .opacity(yields ? 0 : 1)
            #if DEBUG
            // Who is in the picture, not who should be (`merc.motion.cast`).
            .overlay(alignment: .topTrailing) {
                if MercDebug.probe { MercProbe.element("merc.motion.drawn", (yields ? nil : frame.drawn?.rawValue) ?? "nobody") }
            }
            #endif
        }
        .task(id: end) {
            if settledEnd != nil { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { settledEnd = end }
        }
        .task(id: motion.cast) {
            guard motion.cast.previous != nil else { return isActing = false }
            isActing = true
            try? await Task.sleep(for: .seconds(CastActing.actLength))
            if !Task.isCancelled { isActing = false }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { if MercDebug.probe { MercProbe(motion: motion) } }
        #endif
    }

    private func frame(_ now: TimeInterval, runs: Bool) -> MercFrame {
        let frame = performer.frame(motion.state, cast: motion.cast, map: map, now: now,
                                    reduceMotion: motion.reduceMotion, lowPower: motion.lowPower,
                                    byHand: hand?.isScrolling ?? true, isStill: !runs)
        #if DEBUG
        if motion.hidesEffects { return MercFrame(figure: frame.figure, cast: frame.cast, bottom: frame.bottom) }
        #endif
        return frame
    }

    private var isSlow: Bool {
        let state = motion.state
        return state.reaction == nil && state.companions.isEmpty && !state.phase.isPipeline && !isActing
    }
}

/// One `MercFrame`, drawn.
struct MercFrameView: View {
    let frame: MercFrame
    var margin: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            // Both canvases are always there, and redrawn only when an effect
            // changes: adding one mid-flight held the first dash up for a few
            // frames.
            MercTrailCanvas(trail: frame.trail, inset: margin)
                .equatable()
                .padding(-margin)
            if let figure = frame.figure {
                Merc(state: .idle, size: figure.height, rig: figure.rig)
                    .rotationEffect(.degrees(figure.spin))
                    // Faded as one picture; otherwise his layers show through
                    // each other.
                    .compositingGroup()
                    .opacity(figure.opacity)
                    .position(x: figure.x, y: figure.y)
                    .id(frame.cut)
                    .transition(.identity)
            }
            ForEach(frame.cast, id: \.member) { CastFigureView(figure: $0).equatable().transition(.identity) }
            MercEffectsCanvas(particles: frame.particles, lens: frame.lens, knot: frame.knot, inset: margin)
                .equatable()
                .padding(-margin)
        }
        .accessibilityHidden(true)
    }
}

/// Tells the motion when to stop drawing: scrolled away, off screen, or in
/// the background. Also passes on a change to Reduce Motion or Low Power.
private struct MercLifecycle: ViewModifier {
    let motion: MercMotion

    @State private var id = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear {
                motion.setVisible(true, in: id)
                motion.setActive(isActive(scenePhase))
                motion.readConditions()
            }
            .onDisappear { motion.setVisible(false, in: id) }
            .onChange(of: scenePhase) { _, phase in motion.setActive(isActive(phase)) }
            .onChange(of: reduceMotion) { _, _ in motion.readConditions() }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)) { _ in motion.readConditions() }
            .onGeometryChange(for: Bool.self) { proxy in
                // In a scroll view that keeps its rows alive, no row
                // "disappears"; its bounds leave the visible part instead.
                guard let window = proxy.bounds(of: .scrollView) else { return true }
                return window.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: { shown in
                motion.setVisible(shown, in: id)
            }
    }

    private func isActive(_ phase: ScenePhase) -> Bool {
        #if os(macOS)
        // A Mac window behind another one is `.inactive` and still in view.
        return phase != .background
        #else
        return phase == .active
        #endif
    }
}

#if DEBUG
/// What UI tests read, under `-MercMotionProbe YES`: every move so far with
/// its variant, and what Merc is doing now.
struct MercProbe: View {
    let motion: MercMotion

    var body: some View {
        VStack(spacing: 0) {
            Self.element("merc.motion.log", motion.log.joined(separator: ","))
            Self.element("merc.motion.now", "\(motion.state.phase.rawValue)/\(motion.state.current.move.rawValue)")
            Self.element("merc.motion.cast", motion.cast.member.rawValue)
            Self.element("merc.motion.visible", motion.isVisible ? "yes" : "no")
        }
    }

    static func element(_ id: String, _ value: String) -> some View {
        Color.clear.frame(width: 2, height: 2)
            .accessibilityElement()
            .accessibilityLabel("Merc motion")
            .accessibilityIdentifier(id)
            .accessibilityValue(value)
    }
}
#endif

// MARK: - Watching for a touch

#if canImport(UIKit)
/// A recognizer on the window that sees each touch begin and then fails, so
/// it never takes, delays or cancels one.
private struct MercTouchWatcher: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> WatcherView { WatcherView() }
    func updateUIView(_ view: WatcherView, context: Context) { view.spy.onTouch = onTouch }

    final class WatcherView: UIView {
        let spy = Spy()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            spy.view?.removeGestureRecognizer(spy)
            newWindow?.addGestureRecognizer(spy)
        }
    }

    final class Spy: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var onTouch: () -> Void = {}

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            onTouch()
            state = .failed
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#elseif canImport(AppKit)
private struct MercTouchWatcher: NSViewRepresentable {
    let onTouch: () -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ view: WatcherView, context: Context) { view.onTouch = onTouch }
    static func dismantleNSView(_ view: WatcherView, coordinator: ()) { view.stop() }

    final class WatcherView: NSView {
        var onTouch: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                if let self, event.window === self.window { self.onTouch() }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#endif
