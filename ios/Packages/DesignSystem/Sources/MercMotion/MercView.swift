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
///         .mercStage(motion, size: 44)     // exchange: .mercSpot(.home)
public struct MercView: View {
    private let motion: MercMotion
    private let size: CGFloat

    public init(_ motion: MercMotion, size: CGFloat = 120) {
        self.motion = motion
        self.size = size
    }

    public var body: some View {
        MercLayer(motion: motion, map: .inline(size: size), margin: size)
            .frame(width: size * 160 / 180, height: size, alignment: .topLeading)
            .modifier(MercLifecycle(motion: motion))
    }
}

public extension View {
    /// Marks this view's bounds as one of Merc's places.
    func mercSpot(_ spot: MercSpot) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) { $0[spot] = $1 }
    }

    /// Marks a part of this view, which may reach outside it.
    func mercSpot(_ spot: MercSpot, in rect: CGRect) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .rect(rect)) { $0[spot] = $1 }
    }

    /// Marks it only while `isOn`: for one row out of many.
    func mercSpot(_ spot: MercSpot, when isOn: Bool) -> some View {
        transformAnchorPreference(key: MercSpotKey.self, value: .bounds) { spots, bounds in
            if isOn { spots[spot] = bounds }
        }
    }

    /// Draws Merc over this view, at the places marked inside it with
    /// `mercSpot(_:)`. The overlay never takes a touch. He isn't drawn while
    /// `.home` is not marked.
    func mercStage(_ motion: MercMotion, size: CGFloat = 44) -> some View {
        environment(\.mercStageSize, size).modifier(MercStage(motion: motion, size: size))
    }

    /// Any touch in the window (or key, on the Mac) ends a celebration. It
    /// only watches: the touch does whatever it would have done.
    func mercSkipsOnTouch(_ motion: MercMotion) -> some View {
        background(MercTouchWatcher { [weak motion] in motion?.touch() }.allowsHitTesting(false).accessibilityHidden(true))
    }
}

extension EnvironmentValues {
    /// Merc's height on the stage around this view, or 0 without one.
    @Entry var mercStageSize: CGFloat = 0
}

struct MercSpotKey: PreferenceKey {
    static let defaultValue: [MercSpot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [MercSpot: Anchor<CGRect>], nextValue: () -> [MercSpot: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct MercStage: ViewModifier {
    let motion: MercMotion
    let size: CGFloat

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(MercSpotKey.self) { anchors in
            GeometryReader { proxy in
                let map = MercStageMap(bounds: CGRect(origin: .zero, size: proxy.size),
                                       rects: anchors.mapValues { proxy[$0] }, size: size,
                                       peeksElsewhere: anchors[.pill] != nil)
                MercLayer(motion: motion, map: map, margin: 0)
                    .modifier(MercLifecycle(motion: motion, isOnStage: map.shows(motion.state.place)))
            }
            .clipped()
            .allowsHitTesting(false)
        }
    }
}

private extension MercStageMap {
    /// Whether the place he rests at is on the stage right now.
    func shows(_ place: MercSpot) -> Bool {
        guard let stand = stand(place) else { return false }
        return bounds.insetBy(dx: -stand.height / 2, dy: -stand.height / 2).contains(CGPoint(x: stand.x, y: stand.y))
    }
}

/// Merc and his effects in one map. Redraws only while there is something to
/// move.
struct MercLayer: View {
    let motion: MercMotion
    let map: MercStageMap
    /// How far the effects may reach outside this view.
    let margin: CGFloat
    @State private var memory = MercPlaceMemory()

    var body: some View {
        let runs = motion.drawsFrames
        TimelineView(.animation(minimumInterval: interval, paused: !runs)) { context in
            // A paused timeline's date is old; a still Merc is drawn settled.
            let now = runs ? motion.clock.time(context.date) : motion.clock.now()
            let frame = MercChoreography.frame(motion.state, sway: motion.sway, map: memory.recall(motion.state, map), now: now,
                                               reduceMotion: motion.reduceMotion, lowPower: motion.lowPower)
            MercFrameView(frame: frame, margin: margin)
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { if MercDebug.probe { MercProbe(motion: motion) } }
        #endif
    }

    /// The idle float is slow enough for 30 frames a second.
    private var interval: Double? {
        let state = motion.state
        return state.reaction == nil && state.companions.isEmpty && !state.phase.isPipeline ? 1.0 / 30 : nil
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
                Merc(state: figure.face, size: figure.height, rig: figure.rig)
                    .rotationEffect(.degrees(figure.spin))
                    // Faded as one picture; otherwise his layers show through
                    // each other.
                    .compositingGroup()
                    .opacity(figure.opacity)
                    .position(x: figure.x, y: figure.y)
            }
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
    var isOnStage = true

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear {
                motion.setVisible(isOnStage)
                motion.setActive(isActive(scenePhase))
                motion.readConditions()
            }
            .onDisappear { motion.setVisible(false) }
            .onChange(of: isOnStage) { _, shown in motion.setVisible(shown) }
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
                motion.setVisible(shown && isOnStage)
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
            element("merc.motion.log", motion.log.joined(separator: ","))
            element("merc.motion.now", "\(motion.state.phase.rawValue)/\(motion.state.current.move.rawValue)")
        }
    }

    private func element(_ id: String, _ value: String) -> some View {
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
