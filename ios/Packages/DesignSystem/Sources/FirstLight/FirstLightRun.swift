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
    public private(set) var end: End?
    /// Merc is on the first screen's header from here on.
    public var isPlaying: Bool { end == nil }
    /// The night sky is behind the clock and the battery, so they are light;
    /// false once the page below shows through.
    public private(set) var isNight = true

    @ObservationIgnored private let clock: MercClock
    @ObservationIgnored private var startedAt: TimeInterval?
    @ObservationIgnored private var onEnd: ((End) -> Void)?

    public convenience init(onEnd: @escaping (End) -> Void = { _ in }) {
        #if DEBUG
        self.init(clock: MercDebug.timeScale == 1 ? .live : .scaled(MercDebug.timeScale), onEnd: onEnd)
        #else
        self.init(clock: .live, onEnd: onEnd)
        #endif
    }

    init(clock: MercClock, onEnd: @escaping (End) -> Void = { _ in }) {
        self.clock = clock
        self.onEnd = onEnd
    }

    /// Seconds since the first frame that was drawn: a slow launch doesn't
    /// eat the beginning. `duration` seconds in, it is over.
    func time(of duration: TimeInterval) -> TimeInterval {
        guard isPlaying else { return duration }
        guard let startedAt else {
            startedAt = clock.now()
            return 0
        }
        return min(max(clock.now() - startedAt, 0), duration)
    }

    /// The way out if the picture isn't drawn, or stops: it must never stand
    /// between a student and the screen under it. Ends with the view's task.
    func watch(every step: Duration = .milliseconds(250), patience: Int = 8, longest: TimeInterval = FirstLight.Cue.end) async {
        var checks = 0
        while isPlaying {
            do { try await Task.sleep(for: step) } catch { return }
            checks += 1
            if let startedAt {
                if clock.now() - startedAt > longest + 0.5 { finish(.played) }
            } else if checks >= patience {
                finish(.interrupted)
            }
        }
    }

    /// The night is fading into the page below.
    func dawn() { isNight = false }

    /// Whichever comes first is the end; the rest do nothing.
    public func finish(_ end: End) {
        guard self.end == nil else { return }
        self.end = end
        isNight = false
        let onEnd = onEnd
        self.onEnd = nil
        onEnd?(end)
    }
}
