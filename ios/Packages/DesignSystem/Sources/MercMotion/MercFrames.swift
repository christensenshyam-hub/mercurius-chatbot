import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Redraws `content` on every frame of the screen while `runs`.
///
/// Not a `TimelineView`: in the chat one stopped firing whenever nothing else
/// on the page moved, so Merc stood frozen in the middle of a gesture (and a
/// UI test waited a minute for an animation that never ended). This asks the
/// screen itself.
struct MercFrames<Content: View>: View {
    let runs: Bool
    /// Breathing is slow enough for 30 frames a second.
    var isSlow = false
    @ViewBuilder let content: () -> Content
    @State private var ticker = MercTicker()
    @Environment(\.isUnderFullScreen) private var isUnderFullScreen

    var body: some View {
        // In `body`, not in `onChange`: SwiftUI drops a change that goes and
        // comes back within one frame.
        let _ = ticker.set(runs: runs && !isUnderFullScreen, isSlow: isSlow)
        let _ = ticker.count
        content()
            .onAppear { ticker.isShown = true }
            .onDisappear { ticker.isShown = false }
            #if os(macOS)
            // A link follows the one display it came from.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                ticker.renew()
            }
            #endif
    }
}

extension EnvironmentValues {
    /// `View.underFullScreen(_:)`
    @Entry var isUnderFullScreen = false
}

public extension View {
    /// Whether a page that fills the screen stands over this one. SwiftUI keeps
    /// the page below alive and tells it nothing, so its mascots went on being
    /// drawn. It goes inside the `fullScreenCover`, which hands its environment
    /// on to the page it shows.
    func underFullScreen(_ isCovered: Bool) -> some View { environment(\.isUnderFullScreen, isCovered) }
}

@MainActor @Observable
final class MercTicker {
    /// Changes once a frame.
    private(set) var count = 0

    @ObservationIgnored private var runs = false
    @ObservationIgnored private var isSlow = false
    @ObservationIgnored var isShown = true { didSet { update() } }
    @ObservationIgnored private var link: CADisplayLink?

    /// Whether the screen is being asked for frames.
    var isRunning: Bool { link != nil }

    func set(runs: Bool, isSlow: Bool) {
        self.runs = runs
        self.isSlow = isSlow
        update()
    }

    /// The display it asked may be gone.
    func renew() {
        link?.invalidate()
        link = nil
        update()
    }

    private func update() {
        guard runs, isShown else {
            link?.invalidate()
            link = nil
            return
        }
        if link == nil {
            // The link keeps its target: a view thrown away without
            // disappearing leaves one that ends itself.
            let target = Target(self)
            #if canImport(UIKit)
            link = CADisplayLink(target: target, selector: #selector(Target.tick(_:)))
            #else
            link = NSScreen.main?.displayLink(target: target, selector: #selector(Target.tick(_:)))
            #endif
            link?.add(to: .main, forMode: .common)
        }
        let rate = isSlow ? CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30) : .default
        if link?.preferredFrameRateRange != rate { link?.preferredFrameRateRange = rate }
    }

    @MainActor
    private final class Target: NSObject {
        weak var ticker: MercTicker?

        init(_ ticker: MercTicker) { self.ticker = ticker }

        @objc func tick(_ link: CADisplayLink) {
            guard let ticker else { return link.invalidate() }
            ticker.count &+= 1
        }
    }
}
