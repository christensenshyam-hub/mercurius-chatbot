import Foundation
import Observation

/// One showing of First Light: its clock, and the one way it ends.
@MainActor
@Observable
public final class FirstLightRun {
    public enum End: String, Sendable {
        case played, skipped
        /// The app was left, a link came in, an access check came up, or
        /// VoiceOver or Reduce Motion was turned on.
        case interrupted
    }

    /// How it ended; nil while it is on the screen.
    public var end: End? { scene.end }
    /// Merc is on the first screen's header from here on.
    public var isPlaying: Bool { scene.isPlaying }
    /// The night sky is behind the clock and the battery, so they are light;
    /// false once the page below shows through.
    public private(set) var isNight = true

    @ObservationIgnored private let scene: SceneRun<End>

    public convenience init(onEnd: @escaping (End) -> Void = { _ in }) {
        self.init(clock: nil, onEnd: onEnd)
    }

    init(clock: MercClock?, onEnd: @escaping (End) -> Void = { _ in }) {
        scene = SceneRun(clock: clock, onEnd: onEnd)
    }

    /// Seconds since the first frame that was drawn: a slow launch doesn't
    /// eat the beginning. `duration` seconds in, it is over.
    func time(of duration: TimeInterval) -> TimeInterval {
        isPlaying ? min(scene.time(), duration) : duration
    }

    /// The way out if the picture isn't drawn, or stops: it must never stand
    /// between a student and the screen under it. Ends with the view's task.
    func watch(every step: Duration = .milliseconds(250), patience: Int = 8, longest: TimeInterval = FirstLight.Cue.end) async {
        await scene.watch(every: step) { checks in
            if let startedAt = scene.startedAt {
                if scene.clock.now() - startedAt > longest + 0.5 { finish(.played) }
            } else if checks >= patience {
                finish(.interrupted)
            }
        }
    }

    /// The night is fading into the page below.
    func dawn() { isNight = false }

    /// Whichever comes first is the end; the rest do nothing.
    public func finish(_ end: End) {
        guard isPlaying else { return }
        isNight = false
        scene.finish(end)
    }
}
