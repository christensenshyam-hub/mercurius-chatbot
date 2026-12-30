import DesignSystem
import Foundation
import Observation
import SwiftUI

/// Whether a launch opens with the violet opening (docs/white-ui/PLAN.md, Q8)
/// or with the plain launch page. Read once, at the first frame.
enum OpeningPolicy {
    struct Facts: Equatable, Sendable {
        /// The white look, which only the iPhone and iPad have.
        var isWhite = true
        /// A new install's own opening comes first.
        var playsFirstLight = false
        /// A link, a reminder or a shortcut opened the app.
        var isRouted = false
        /// The student was here moments ago: that launch has no hold to play in.
        var resumes = false
        /// The age question, the agreement or a stop comes up.
        var gateShows = false
        var reducesMotion = false
        var usesVoiceOver = false
        /// At the accessibility sizes the tip needs the title's room.
        var hasHugeText = false
    }

    static func plays(_ facts: Facts) -> Bool {
        facts.isWhite && !facts.playsFirstLight && !facts.isRouted && !facts.resumes && !facts.gateShows
            && !facts.reducesMotion && !facts.usesVoiceOver && !facts.hasHugeText
    }
}

/// One showing of the opening: its clock, and its way out. The launch never
/// waits for it: it plays inside the hold the launch screen has always had,
/// stands still for as long as the start takes, and goes when it is told.
@MainActor
@Observable
final class OpeningRun {
    struct Moment: Equatable, Sendable {
        /// Seconds since the first frame.
        var time: TimeInterval
        /// Seconds since it began to go; nil before.
        var left: TimeInterval?
        /// Where it goes: Merc's place on the page under it, if he has one.
        var home: CGPoint?
    }

    /// He waves, unless the page after this one does.
    let waves: Bool
    private(set) var isPlaying = true
    /// The page under it shows through from here on.
    private(set) var isLeaving = false
    /// Violet is behind the clock and the battery, so they are light.
    private(set) var isOnFlood = false
    /// Everything has arrived and nothing moves: no more frames until it goes.
    private(set) var isAtRest = false

    /// The middle of Merc on the page that opens, in the window. The page says
    /// so; it is read once, as the opening begins to go.
    @ObservationIgnored var home: CGPoint?
    @ObservationIgnored private var goal: CGPoint?

    @ObservationIgnored private let now: @MainActor () -> TimeInterval
    @ObservationIgnored private var startedAt: TimeInterval?
    @ObservationIgnored private var askedAt: TimeInterval?
    @ObservationIgnored private var leftAt: TimeInterval?

    /// A start this slow gets the plain launch page back: that one says
    /// "loading".
    static let longest: TimeInterval = 4

    init(waves: Bool = true, now: (@MainActor () -> TimeInterval)? = nil) {
        self.waves = waves
        self.now = now ?? Self.clock
    }

    private static func clock() -> TimeInterval {
        #if DEBUG
        // `-MercTimeScale 0.2`, as for every scene of his.
        let scale = UserDefaults.standard.double(forKey: "MercTimeScale")
        if scale > 0 { return ProcessInfo.processInfo.systemUptime * scale }
        #endif
        return ProcessInfo.processInfo.systemUptime
    }

    /// For the frame being drawn. The first one starts the clock, and the first
    /// one after `leave()` the way out: a busy launch doesn't eat either.
    func moment() -> Moment {
        let now = now()
        let start = startedAt ?? now
        startedAt = start
        if isLeaving, leftAt == nil { (leftAt, goal) = (now, home) }
        return Moment(time: max(now - start, 0), left: leftAt.map { max(now - $0, 0) }, home: goal)
    }

    /// After a frame: what the time has brought.
    func note(_ moment: Moment) {
        guard isPlaying else { return }
        if let left = moment.left {
            if left >= OpeningFrame.Cue.exit { finish() }
            return
        }
        guard !isLeaving else { return }
        let onFlood = moment.time >= OpeningFrame.Cue.drops, atRest = moment.time >= OpeningFrame.Cue.rests
        if isOnFlood != onFlood { isOnFlood = onFlood }
        if isAtRest != atRest { isAtRest = atRest }
    }

    /// What it covers is there. Once; it can't come back.
    func leave() {
        guard isPlaying, !isLeaving else { return }
        askedAt = now()
        isLeaving = true
        isOnFlood = false
        isAtRest = false
    }

    /// Gone at once: the app was left, or motion was turned off.
    func finish() {
        guard isPlaying else { return }
        isPlaying = false
        isLeaving = true
        isOnFlood = false
        isAtRest = false
    }

    /// The way out if nobody asks for it, or if the picture isn't drawn. Ends
    /// with the view's task.
    func watch(every step: Duration = .milliseconds(250), patience: Int = 8) async {
        var checks = 0
        while isPlaying {
            do { try await Task.sleep(for: step) } catch { return }
            checks += 1
            look(after: checks, patience: patience)
        }
    }

    func look(after checks: Int, patience: Int = 8) {
        guard isPlaying else { return }
        if let askedAt {
            if now() - askedAt > OpeningFrame.Cue.exit + 0.5 { finish() }
        } else if let startedAt {
            if now() - startedAt > Self.longest { leave() }
        } else if checks >= patience {
            finish()
        }
    }
}

extension EnvironmentValues {
    /// The opening over this page, which goes back into its Merc.
    @Entry var opening: OpeningRun?
}

extension CGRect {
    var middle: CGPoint { CGPoint(x: midX, y: midY) }
}

/// Where the opening happens on a screen of this size. Worked out when it is
/// laid out, not for every frame.
struct OpeningStage: Equatable, Sendable {
    /// All of it, bars included.
    let size: CGSize

    /// Merc's art box: he stands 250 points tall in it, as the kit draws him
    /// (01-opening.png), and less on a phone shorter than the kit's.
    var merc: CGFloat { 264 * min(size.height / 844, 1) }
    /// Between his soles and the title.
    static let gap: CGFloat = 28

    /// His middle, and the flood's.
    var middle: CGPoint { CGPoint(x: size.width / 2, y: soles - merc * 0.483) }
    /// Where the kit has them. Higher on a short phone, whose title and tip
    /// need the last 280 points at the largest ordinary text, and on an iPad
    /// on its side, where the violet is still pale so near the bottom.
    var soles: CGFloat { min(size.height * (size.width > size.height ? 0.6 : 0.62), size.height - 280) }
    var titleTop: CGFloat { soles + Self.gap }

    /// From the middle to the corner farthest from it.
    var reach: CGFloat { hypot(max(middle.x, size.width - middle.x), max(middle.y, size.height - middle.y)) }

    /// To the violet's last colour. As far as that corner, but no further than
    /// leaves the title on a part dark enough for it: on an iPad it would
    /// stand in the pale middle.
    func radius(_ flood: BrandFlood) -> CGFloat {
        flood.titleStart > 0 ? min(reach, (titleTop - middle.y) / flood.titleStart) : reach
    }
}

/// Everything in one frame of the opening, from the time alone.
struct OpeningFrame: Equatable, Sendable {
    /// Seconds.
    enum Cue {
        static let flooded = 0.28
        static let drops = 0.14, touches = 0.37, lowest = 0.4, settled = 0.62
        static let title = 0.38, letter = 0.04, fade = 0.12
        static let waves = 0.62
        /// Nothing changes after this, however slow the start is.
        static let rests = 0.95
        /// `leave()`: the violet goes in this long, and what is on it first.
        static let exit = 0.35, clears = 0.12
    }

    /// The white page over whatever is under it.
    var page: Double
    /// The violet's radius, and its middle.
    var flood: CGFloat
    var floodAt: CGPoint
    /// The tip on the white page, and on the violet.
    var tip: Double
    var tipOnFlood: Double
    /// How far over his place Merc is, how tall as a share of himself, and the
    /// second of his move he is at.
    var mercRise: CGFloat
    var mercTall: CGFloat
    var mercTime: TimeInterval
    /// What is on the violet: 1, and 0 once it goes.
    var shown: Double
    private let time: TimeInterval

    init(_ moment: OpeningRun.Moment, _ stage: OpeningStage) {
        let t = min(max(moment.time, 0), Cue.rests), left = moment.left
        time = t
        shown = left.map { 1 - Self.part($0, 0, Cue.clears) } ?? 1
        let goes = Self.smooth(left.map { Self.part($0, 0, Cue.exit) } ?? 0)
        // A little past the corners, so no edge of it is left in one.
        flood = stage.reach * 1.02 * Self.smooth(Self.part(t, 0, Cue.flooded)) * (1 - goes)
        let home = moment.home ?? stage.middle
        floodAt = CGPoint(x: stage.middle.x + (home.x - stage.middle.x) * goes, y: stage.middle.y + (home.y - stage.middle.y) * goes)
        // Behind a whole flood it can't be seen, and what is under it can come.
        page = left != nil && moment.time >= Cue.flooded ? 0 : shown
        tip = page
        tipOnFlood = shown

        let fall = Self.part(t, Cue.drops, Cue.touches)
        mercRise = (stage.middle.y + stage.merc) * (1 - fall * (0.6 + 0.4 * fall))
        let settles = Self.part(t, Cue.lowest, Cue.settled)
        mercTall = t < Cue.lowest
            ? 1.08 - 0.2 * Self.smooth(Self.part(t, Cue.touches, Cue.lowest))
            : 1 - 0.12 * cos(1.5 * .pi * settles) * (1 - settles) * (1 - settles)
        mercTime = t
    }

    /// The title's letter `i`: how much of it is there, and how far under its
    /// place it still is.
    func letter(_ i: Int) -> (opacity: Double, drop: CGFloat) {
        let start = Cue.title + Cue.letter * Double(i), u = Self.part(time, start, start + Cue.fade)
        return (u * shown, 8 * (1 - u) * (1 - u))
    }

    private static func part(_ t: Double, _ a: Double, _ b: Double) -> Double { min(max((t - a) / (b - a), 0), 1) }
    private static func smooth(_ u: Double) -> Double { u * u * (3 - 2 * u) }
}
