import Foundation
import Observation
import SwiftUI
import os
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The time Merc runs on. Injected, so tests can step it and the gallery can
/// slow it down.
@MainActor
public struct MercClock {
    public var now: () -> TimeInterval
    var sleep: (TimeInterval) async throws -> Void

    public init(now: @escaping () -> TimeInterval,
                sleep: @escaping (TimeInterval) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }

    /// Time since the device started, not the time of day: that can be set
    /// back in the middle of a move, which would then never end.
    public static let live = MercClock(
        now: { ProcessInfo.processInfo.systemUptime },
        sleep: { try await Task.sleep(for: .seconds($0)) }
    )

    /// `scale` 0.1 runs ten times slower.
    static func scaled(_ scale: Double) -> MercClock {
        let origin = ProcessInfo.processInfo.systemUptime
        return MercClock(
            now: { origin + (ProcessInfo.processInfo.systemUptime - origin) * scale },
            sleep: { try await Task.sleep(for: .seconds($0 / scale)) }
        )
    }
}

/// Reduce Motion and Low Power Mode, read when they are needed.
@MainActor
public struct MercConditions {
    public var reduceMotion: () -> Bool
    public var lowPower: () -> Bool

    public init(reduceMotion: @escaping () -> Bool, lowPower: @escaping () -> Bool) {
        self.reduceMotion = reduceMotion
        self.lowPower = lowPower
    }

    public static let system = MercConditions(
        reduceMotion: {
            #if DEBUG
            if MercDebug.reduceMotion { return true }
            #endif
            #if canImport(UIKit)
            return UIAccessibility.isReduceMotionEnabled
            #else
            return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            #endif
        },
        lowPower: { ProcessInfo.processInfo.isLowPowerModeEnabled }
    )
}

/// Which moves have played in full since the app launched. Shared by every
/// `MercMotion`, so opening a second chat doesn't start over.
@MainActor
public final class MercSession {
    public static let shared = MercSession()
    private var played: Set<MercMove> = []

    public init() {}

    func hasPlayed(_ move: MercMove) -> Bool { played.contains(move) }
    func record(_ play: MercPlay) {
        if play.variant == .full { played.insert(play.move) }
    }

    /// The gallery's "short" and "full" switch.
    func set(_ move: MercMove, played isPlayed: Bool) {
        if isPlayed { played.insert(move) } else { played.remove(move) }
    }
}

/// Remembers which skills have had their laurel today.
@MainActor
public protocol MercLaurelStore: AnyObject {
    func hasFlown(_ skill: String, on day: String) -> Bool
    func recordFlight(_ skill: String, on day: String)
}

/// On the device, today's entries only, by skill id. "Delete everything" must
/// call `erase()`.
@MainActor
public final class MercLaurelDefaults: MercLaurelStore {
    public static let key = "merc.laurel.flownToday"
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func hasFlown(_ skill: String, on day: String) -> Bool {
        (defaults.dictionary(forKey: Self.key)?[day] as? [String])?.contains(skill) ?? false
    }

    public func recordFlight(_ skill: String, on day: String) {
        var today = (defaults.dictionary(forKey: Self.key)?[day] as? [String]) ?? []
        if !today.contains(skill) { today.append(skill) }
        defaults.set([day: today], forKey: Self.key)
    }

    public func erase() { defaults.removeObject(forKey: Self.key) }
}

/// Forgets when the app quits. For the gallery and the tests.
@MainActor
public final class MercLaurelMemory: MercLaurelStore {
    private var flown: Set<[String]> = []
    public init() {}
    public func hasFlown(_ skill: String, on day: String) -> Bool { flown.contains([day, skill]) }
    public func recordFlight(_ skill: String, on day: String) { flown.insert([day, skill]) }
}

/// The one thing that makes Merc move. The app sends it events
/// (`MercEvent`); `MercView` and the companion views draw what it says. No
/// view starts a Merc animation itself.
///
///     motion.send(.messageSent)
///     motion.send(.firstTokenWait)
///     motion.send(.streaming(tick: text.count))
///
/// It never holds anything up: `send` returns at once and nothing waits for a
/// move to finish.
@MainActor
@Observable
public final class MercMotion {
    public private(set) var state: MercMotionState
    public private(set) var reduceMotion: Bool
    public private(set) var lowPower: Bool
    /// False in the background. Nothing draws and no timer runs.
    public private(set) var isActive = true
    /// False while his view is scrolled away or covered. He stops drawing;
    /// a card that is unfolding still finishes.
    public var isVisible: Bool { isOnScreen && !isCovered }
    private var isOnScreen = true
    private var isCovered = false

    /// Who stands in his place. Merc, unless the task is a helper's.
    public private(set) var cast = CastTurn()

    /// How the text is arriving. Read once a frame, never observed: a token
    /// must not redraw the screen.
    @ObservationIgnored private(set) var sway = MercSway()
    @ObservationIgnored let clock: MercClock
    @ObservationIgnored private let conditions: MercConditions
    @ObservationIgnored private let session: MercSession
    @ObservationIgnored private let laurels: MercLaurelStore
    @ObservationIgnored private let haptics: MercHaptics
    @ObservationIgnored private let today: () -> String
    @ObservationIgnored private var wake: Task<Void, Never>?

    #if DEBUG
    /// One entry per move, `move:variant`, oldest first. Never a skill or any
    /// text.
    public private(set) var log: [String] = []
    /// The gallery's switch: only Merc himself, to see whether his pose says
    /// it alone.
    var hidesEffects = false
    #endif

    /// Everything left out is the real thing: the wall clock, the system's
    /// settings, the app-wide session and the on-device store.
    ///
    /// `isOffstage`: he is off the page until his entrance is asked for with
    /// `.onboardingShown`, so nobody sees him standing there first.
    public init(isOffstage: Bool = false,
                clock: MercClock? = nil,
                conditions: MercConditions? = nil,
                session: MercSession? = nil,
                laurels: MercLaurelStore? = nil,
                haptics: MercHaptics? = nil,
                today: @escaping () -> String = { MercMotion.dayStamp(Date()) }) {
        #if DEBUG
        let clock = clock ?? (MercDebug.timeScale == 1 ? .live : .scaled(MercDebug.timeScale))
        #else
        let clock = clock ?? .live
        #endif
        let conditions = conditions ?? .system
        self.clock = clock
        self.conditions = conditions
        self.session = session ?? .shared
        self.laurels = laurels ?? MercLaurelDefaults()
        self.haptics = haptics ?? .live
        self.today = today
        let still = conditions.reduceMotion()
        reduceMotion = still
        lowPower = conditions.lowPower()
        state = MercMotionState(now: clock.now(), reduceMotion: still, isOffstage: isOffstage)
    }

    /// The student's own day, so a laurel can fly again tomorrow.
    public nonisolated static func dayStamp(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    // MARK: In

    public func send(_ event: MercEvent) {
        #if DEBUG
        if MercDebug.motionOff { return }
        #endif
        if let haptic = MercHaptic.haptic(for: event) { haptics(haptic) }

        let now = clock.now()
        if case .streaming(let tick) = event {
            sway.feed(tick: tick, at: now)
            // Most tokens change nothing else.
            if state.phase == .streaming, state.reaction == nil { return }
        } else if event == .messageSent || event == .streamEnded || event == .errorShown {
            sway.stop()
        }
        readConditions()
        commit { $0.apply(event, context(now)) }
    }

    /// Gives his place to `member` (`CastMember.performing`). `acts`: they
    /// come in with their own gesture. `isNew`: the page has only just opened
    /// with them on it, so there is no change to show.
    public func perform(_ member: CastMember, acts: Bool = true, isNew: Bool = false) {
        guard member != cast.member else { return }
        let now = clock.now()
        cast = CastTurn(member: member, previous: isNew ? nil : cast.member, at: now, acts: acts)
    }

    /// Any touch, anywhere (`mercSkipsOnTouch`): ends a celebration.
    public func touch() {
        guard state.reaction != nil || !state.companions.isEmpty || state.pending != nil else { return }
        let context = context(clock.now())
        commit { $0.touch(context); return .init() }
    }

    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            readConditions()
            tick()
        } else {
            wake?.cancel()
            wake = nil
        }
    }

    /// Scrolled away, or back.
    public func setVisible(_ visible: Bool) {
        if visible != isOnScreen { isOnScreen = visible }
    }

    /// Under a sheet, which SwiftUI doesn't report to the views below it.
    public func setCovered(_ covered: Bool) {
        if covered != isCovered { isCovered = covered }
    }

    /// Reduce Motion or Low Power Mode may have changed.
    public func readConditions() {
        let still = conditions.reduceMotion()
        if still != reduceMotion { reduceMotion = still }
        let low = conditions.lowPower()
        if low != lowPower { lowPower = low }
    }

    #if DEBUG
    /// Back to rest, for the gallery. The log stays.
    func reset(isOffstage: Bool = false) {
        sway = MercSway()
        readConditions()
        state = MercMotionState(now: clock.now(), reduceMotion: reduceMotion, isOffstage: isOffstage)
        schedule()
    }
    #endif

    // MARK: Out

    /// The companion play to draw, if one is running. None means in place.
    public func play(_ move: MercMove) -> MercPlay? { state.companions[move] }

    /// Six seconds with no text: the host shows its one line about what is
    /// taking time.
    public var isLongWait: Bool { state.isLongWait }

    /// He is showing that an answer was right, and moves to do it.
    public var isCelebrating: Bool {
        guard let play = state.reaction, isVisible, play.variant != .reduced else { return false }
        return play.move == .wingFlare || play.move == .nod
    }

    /// Whether `MercView`'s timeline runs.
    var drawsFrames: Bool {
        #if DEBUG
        if MercDebug.motionOff { return false }
        #endif
        return isActive && isVisible && state.needsFrames(reduceMotion: reduceMotion)
    }

    /// Whether a timer is outstanding. None may be once Merc is at rest.
    var hasTimer: Bool { wake != nil }

    // MARK: Pieces

    private func context(_ now: TimeInterval) -> MercContext {
        let day = today()
        return MercContext(
            now: now, reduceMotion: reduceMotion,
            hasPlayed: { [session] in session.hasPlayed($0) },
            laurelFlown: { [laurels] in laurels.hasFlown($0, on: day) }
        )
    }

    private func commit(_ change: (inout MercMotionState) -> MercMotionState.Outcome) {
        var next = state
        let outcome = change(&next)
        if next != state { state = next }
        for play in outcome.started { didStart(play) }
        schedule()
    }

    private func didStart(_ play: MercPlay) {
        session.record(play)
        if play.move == .laurelFlight, let skill = play.skill { laurels.recordFlight(skill, on: today()) }
        #if DEBUG
        log.append("\(play.move.rawValue):\(play.variant.rawValue)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
        MercDebug.logger.debug("move=\(play.move.rawValue, privacy: .public) variant=\(play.variant.rawValue, privacy: .public)")
        #endif
    }

    private func tick() {
        let context = context(clock.now())
        commit { $0.advance(context) }
    }

    /// One sleep until the next thing the state has to do, then none.
    private func schedule() {
        wake?.cancel()
        wake = nil
        guard isActive else { return }
        let now = clock.now()
        guard let deadline = state.nextDeadline(after: now) else { return }
        let sleep = clock.sleep
        wake = Task { [weak self] in
            do { try await sleep(max(deadline - now, 0) + 0.002) } catch { return }
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }
}

/// How the text is arriving, as an energy that each token tops up and that
/// drains in a quarter of a second. Merc sways only while it lasts, so a
/// stream that stalls stops him too.
struct MercSway: Equatable, Sendable {
    private(set) var energy = 0.0
    private(set) var at: TimeInterval = 0
    private var lastTick = 0

    mutating func feed(tick: Int, at now: TimeInterval) {
        // A repeated tick is not new text.
        guard tick != lastTick || energy == 0 else { return }
        lastTick = tick
        energy = min(1, value(at: now) + 0.2)
        at = now
    }

    mutating func stop() { energy = 0 }

    func value(at now: TimeInterval) -> Double { energy * exp(-max(now - at, 0) / 0.25) }
}

#if DEBUG
/// DEBUG launch arguments. Each takes a value.
///
/// - `-MercReduceMotion YES`: as if Reduce Motion were on.
/// - `-MercMotionOff YES`: no Merc motion at all, for timing comparisons.
/// - `-MercMotionProbe YES`: adds the hidden element UI tests read
///   (`merc.motion.log`).
/// - `-MercTimeScale 0.1`: his clock, ten times slower.
public enum MercDebug {
    static let logger = Logger(subsystem: "com.mayoailiteracy.mercurius", category: "mercMotion")
    public static let reduceMotion = isOn("-MercReduceMotion")
    static let motionOff = isOn("-MercMotionOff")
    static let probe = isOn("-MercMotionProbe")
    static let timeScale = value("-MercTimeScale").flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil } ?? 1
    /// `-MercGallery YES`
    public static let gallery = isOn("-MercGallery")
    /// `-MercGalleryAutoplay YES`
    static let galleryAutoplay = isOn("-MercGalleryAutoplay")
    /// `-MercGalleryPlay delivery`: opens the gallery playing one move.
    static let galleryPlay = value("-MercGalleryPlay")

    private static func value(_ flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    private static func isOn(_ flag: String) -> Bool { value(flag) == "YES" }
}
#endif
