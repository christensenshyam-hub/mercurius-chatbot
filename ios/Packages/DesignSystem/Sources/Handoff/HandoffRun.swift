import Foundation
import Observation

/// The clock of a picture that is drawn from the time alone, and the one way
/// it ends. `FirstLightRun` and `HandoffRun` each have one.
@MainActor
@Observable
final class SceneRun<End: Sendable> {
    /// How it ended; nil while it is on the screen.
    private(set) var end: End?
    var isPlaying: Bool { end == nil }

    @ObservationIgnored let clock: MercClock
    /// When its first frame was drawn.
    @ObservationIgnored private(set) var startedAt: TimeInterval?
    @ObservationIgnored private(set) var drawnAt: TimeInterval?
    @ObservationIgnored private var onEnd: ((End) -> Void)?

    init(clock: MercClock?, onEnd: @escaping (End) -> Void) {
        #if DEBUG
        self.clock = clock ?? (MercDebug.timeScale == 1 ? .live : .scaled(MercDebug.timeScale))
        #else
        self.clock = clock ?? .live
        #endif
        self.onEnd = onEnd
    }

    /// Seconds since the first frame that was drawn: a slow launch doesn't
    /// eat the beginning. Asking for it is drawing one.
    func time() -> TimeInterval {
        let now = clock.now()
        drawnAt = now
        guard let startedAt else {
            startedAt = now
            return 0
        }
        return max(now - startedAt, 0)
    }

    /// Looks every `step` until it has ended or its view is gone.
    func watch(every step: Duration, _ look: (_ checks: Int) -> Void) async {
        var checks = 0
        while isPlaying {
            do { try await Task.sleep(for: step) } catch { return }
            checks += 1
            look(checks)
        }
    }

    /// Whichever comes first is the end; the rest do nothing.
    func finish(_ end: End) {
        guard self.end == nil else { return }
        self.end = end
        let onEnd = onEnd
        self.onEnd = nil
        onEnd?(end)
    }
}

/// One showing of a handoff.
///
///     run = HandoffRun(.toMars(.full)) { _ in run = nil }
///
/// The switch of mode starts beside it and never waits for it. If the switch
/// fails, `finish(.failed)`.
@MainActor
@Observable
public final class HandoffRun {
    public enum End: String, CaseIterable, Sendable {
        /// To its last frame.
        case played
        case skipped
        /// The app was left, a link came in, a crisis line turned up.
        case interrupted
        /// The mode didn't change after all.
        case failed
    }

    public let script: HandoffScript

    /// How it ended; nil while it is on the screen.
    public var end: End? { scene.end }
    /// While it does, the page doesn't draw the one who leaves or the one who
    /// arrives.
    public var isPlaying: Bool { scene.isPlaying }
    /// Its first frame has been drawn: together with a switch that worked,
    /// the student has seen it.
    public private(set) var hasBegun = false
    /// The page under it shows through from here on: time for the header and
    /// the composer to slide in.
    public private(set) var isLeaving = false
    /// The old page can't be seen any more. Until then it has to look as it
    /// did, whatever has become of it.
    public private(set) var hasCovered = false
    /// The new page took too long: a short scene goes, and shows the old one
    /// again with whoever has it.
    public private(set) var wentOnAlone = false
    /// It stands on its last page and only breathes: the button's turn.
    private(set) var isWaiting = false
    /// The button was pressed, and the new page isn't there yet. It goes as
    /// soon as it is: the old one must not come back for a moment.
    private(set) var isHeldUp = false

    @ObservationIgnored private let scene: SceneRun<End>
    @ObservationIgnored private var leftAt: TimeInterval?
    @ObservationIgnored private var readyAt: TimeInterval?

    /// `waitsForPage`: the page underneath is still the old one. A short scene
    /// comes in over it and nobody lands until `pageIsReady()`.
    public convenience init(_ script: HandoffScript, waitsForPage: Bool = false, onEnd: @escaping (End) -> Void = { _ in }) {
        self.init(script, clock: nil, waitsForPage: waitsForPage, onEnd: onEnd)
    }

    init(_ script: HandoffScript, clock: MercClock?, waitsForPage: Bool = false, onEnd: @escaping (End) -> Void = { _ in }) {
        self.script = script
        readyAt = waitsForPage ? nil : 0
        scene = SceneRun(clock: clock, onEnd: onEnd)
    }

    public var isPageReady: Bool { readyAt != nil }

    /// The new page is underneath, and its seat is known.
    public func pageIsReady() {
        guard isPlaying, readyAt == nil else { return }
        readyAt = scene.startedAt == nil ? 0 : scene.time()
        if isHeldUp { start() }
    }

    /// The button: the picture gives way to the chat.
    public func start() {
        guard isPlaying, leftAt == nil else { return }
        guard isPageReady else { return isHeldUp = true }
        isHeldUp = false
        leftAt = moment.time
        isLeaving = true
    }

    /// Whichever comes first is the end; the rest do nothing.
    public func finish(_ end: End) {
        guard isPlaying else { return }
        isLeaving = true
        scene.finish(end)
    }

    /// Where the scene is now. Drawing a frame asks for it.
    var moment: HandoffMoment {
        let timing = script.timing
        guard isPlaying else { return HandoffMoment(timing.hold, left: timing.exit) }
        let now = scene.time()
        if let leftAt { return HandoffMoment(now, left: min(now - leftAt, timing.exit), ready: readyAt) }
        // Without a button it goes on by itself.
        guard let hold, !script.waits, now >= hold else { return HandoffMoment(now, ready: readyAt) }
        return HandoffMoment(now, left: min(now - hold, timing.exit), ready: readyAt)
    }

    /// `timing.hold`, and whatever the page took. Nil while nobody knows.
    private var hold: Double? {
        guard script.kind == .short else { return script.timing.hold }
        return readyAt.map { script.timing.hold + HandoffShort.delay(ready: $0) }
    }

    /// It has drawn everything there is.
    func isOver(_ moment: HandoffMoment) -> Bool { moment.left.map { $0 >= script.timing.exit } ?? false }

    /// After a frame, outside of drawing it: what the time has brought.
    /// `covers`: nothing of the page showed in it.
    func note(_ moment: HandoffMoment, covers: Bool = false) {
        guard isPlaying else { return }
        if !hasBegun { hasBegun = true }
        if covers, !hasCovered { hasCovered = true }
        if script.kind == .short, moment.ready == nil, moment.time > HandoffShort.longestHold {
            wentOnAlone = true
            pageIsReady()
        }
        if !isLeaving, moment.left != nil { isLeaving = true }
        let waits = script.waits && moment.left == nil && moment.time >= script.timing.hold
        if waits != isWaiting { isWaiting = waits }
        if isOver(moment) { finish(.played) }
    }

    /// The way out if the picture isn't drawn, or stops: it must never stand
    /// between a student and the chat. Ends with the view's task. While the
    /// button waits, the button and Skip are the way out.
    func watch(every step: Duration = .milliseconds(250), patience: Int = 6) async {
        let timing = script.timing
        await scene.watch(every: step) { checks in
            guard let startedAt = scene.startedAt, let drawnAt = scene.drawnAt else {
                if checks >= patience { finish(.interrupted) }
                return
            }
            let now = scene.clock.now()
            let length = script.waits ? nil : (hold ?? HandoffShort.longestHold + timing.hold) + timing.exit
            if let end = leftAt.map({ $0 + startedAt + timing.exit }) ?? length.map({ $0 + startedAt }) {
                if now > end + 0.5 { finish(.played) }
            } else if now - startedAt < timing.hold + 2, now - drawnAt > 1.5 {
                finish(.interrupted)
            }
        }
    }
}
