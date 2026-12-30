import SwiftUI
import DesignSystem

/// One play of the white path's opening motion. What it draws is a pure
/// function of the seconds since `start` (`PathMotion`), so a row that scrolls
/// in halfway joins where the others are.
///
/// Stops are counted from the first one of the frontier's unit. Every other
/// unit is in its end state from the first frame.
struct PathRun: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The line draws itself through the unit and Merc drops in.
        case opening
        /// Back from a lesson: only the stretch from stop `from` to the new
        /// next stop. -1 when that stop opens its unit: nothing leads there.
        case advance(from: Int)
    }

    static let openingLength = 2.1
    static let advanceLength = 0.9

    let start: Date
    let kind: Kind

    var length: Double { kind == .opening ? Self.openingLength : Self.advanceLength }

    func seconds(at date: Date) -> Double { max(date.timeIntervalSince(start), 0) }

    /// Enough of the opening has been on screen to call it played. One that a
    /// lesson covers sooner plays when the student comes back.
    func wasSeen(at date: Date) -> Bool { kind != .opening || seconds(at: date) >= Self.openingLength / 2 }

    /// What to play as the path comes up, if anything.
    ///
    /// - Parameters:
    ///   - hasOpened: this course's opening has played since the app launched.
    ///   - openedAt: the stop that was next when this path last came up; nil
    ///     when it comes up for the first time, `.some(nil)` with none left.
    ///   - frontierIndex: the next stop, counted in its unit.
    ///   - isStill: Reduce Motion, VoiceOver, or the list.
    static func kind(hasOpened: Bool, openedAt: String??, frontier: String?, frontierIndex: Int?,
                     isStill: Bool) -> Kind? {
        guard !isStill, let frontier, let frontierIndex else { return nil }
        guard hasOpened else { return .opening }
        guard let openedAt, openedAt != frontier else { return nil }
        return .advance(from: frontierIndex - 1)
    }
}

/// Which courses' paths have played their opening since the app launched. Not
/// view state: the path is built anew when the student changes course or comes
/// back from Home.
@MainActor
final class PathOpenings {
    static let shared = PathOpenings()
    var played: Set<CurriculumTrack> = []
}

/// The run's values at `t` seconds. Each is 0 before it starts and exactly 1
/// once it is over.
enum PathMotion {
    static func ease(_ u: Double) -> Double {
        let u = min(max(u, 0), 1)
        return u * u * (3 - 2 * u)
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }

    // MARK: The opening

    /// How much of `segment` (from stop `segment` to the next one) is drawn in
    /// grey, in a unit of `count` stops.
    static func line(_ t: Double, segment: Int, of count: Int) -> Double {
        unit(ease((t - 0.25) / 1.25) * Double(count - 1) - Double(segment))
    }

    /// The same in violet, over the `doneCount` segments the student has
    /// walked. Slower to start than the grey, so never ahead of it.
    static func done(_ t: Double, segment: Int, doneCount: Int) -> Double {
        unit(ease((t - 0.7) / 1) * Double(doneCount) - Double(segment))
    }

    static let springLength = 0.6

    /// A disc's scale, `u` seconds after its turn.
    static func spring(_ u: Double, length: Double = springLength) -> Double {
        if u <= 0 { return 0 }
        if u >= length { return 1 }
        return 1 - exp(-8 * u) * cos(2 * .pi * 1.8 * u)
    }

    private static func turn(_ index: Int) -> Double { 0.42 + 0.17 * Double(index) }

    static func node(_ t: Double, index: Int) -> Double { spring(t - turn(index)) }

    static func label(_ t: Double, index: Int) -> Double { unit((t - turn(index) - 0.08) / 0.2) }

    static let mercLands = 2.07

    /// Merc's way down: how far he is from his place, and how solid.
    static func merc(_ t: Double) -> (y: Double, opacity: Double) {
        let u = unit((t - 1.65) / (mercLands - 1.65))
        return (u >= 1 ? 0 : -170 * (1 - u) - 70 * sin(.pi * u), unit((t - 1.65) / 0.12))
    }

    static func pill(_ t: Double) -> Double { unit((t - 1.9) / 0.15) }

    // MARK: After a lesson

    /// Violet over the one new segment.
    static func newSegment(_ t: Double) -> Double { ease(t / 0.5) }
    static func newNode(_ t: Double) -> Double { spring(t - 0.45, length: PathRun.advanceLength - 0.45) }
    static func newPill(_ t: Double) -> Double { unit((t - 0.6) / 0.15) }
}

/// One stop's part in the run.
struct PathStopRun: Equatable, Sendable {
    let run: PathRun
    /// Counted in the frontier's unit.
    let index: Int

    enum Part { case disc, label, pill, merc }

    /// The new next stop as it was before this lesson: locked, or open where
    /// it is its unit's first. Nil for every other stop, and in the opening.
    var before: PathNodeStatus? {
        guard case .advance(let from) = run.kind, index == from + 1 else { return nil }
        return index == 0 ? .available : .locked
    }

    struct Look: Equatable, Sendable {
        var scale = 1.0
        var opacity = 1.0
        var y = 0.0
    }

    func look(of part: Part, at date: Date) -> Look {
        let t = run.seconds(at: date)
        switch run.kind {
        case .opening:
            switch part {
            case .disc: return Look(scale: PathMotion.node(t, index: index))
            case .label: return Look(opacity: PathMotion.label(t, index: index))
            case .pill:
                let u = PathMotion.pill(t)
                return Look(scale: 0.8 + 0.2 * u, opacity: u)
            case .merc:
                let merc = PathMotion.merc(t)
                return Look(opacity: merc.opacity, y: merc.y)
            }
        case .advance(let from):
            guard index == from + 1 else { return Look() }
            switch part {
            case .disc: return Look(scale: PathMotion.newNode(t))
            case .pill:
                let u = PathMotion.newPill(t)
                return Look(scale: 0.8 + 0.2 * u, opacity: u)
            // He is there already, and so are the words.
            case .label, .merc: return Look()
            }
        }
    }
}

/// The run through a unit's line.
struct PathLineRun: Equatable, Sendable {
    let run: PathRun
    /// Stops in the unit, and how many of them, from the first, are finished.
    let count: Int
    let doneCount: Int

    func grey(_ segment: Int, at date: Date) -> Double {
        guard run.kind == .opening else { return 1 }
        return PathMotion.line(run.seconds(at: date), segment: segment, of: count)
    }

    /// For a segment whose earlier stop is finished.
    func violet(_ segment: Int, at date: Date) -> Double {
        let t = run.seconds(at: date)
        switch run.kind {
        case .opening:
            // Past the next stop (a unit finished out of order): with the grey.
            return segment < doneCount
                ? PathMotion.done(t, segment: segment, doneCount: doneCount)
                : PathMotion.line(t, segment: segment, of: count)
        case .advance(let from):
            return segment == from ? PathMotion.newSegment(t) : 1
        }
    }
}

#if os(iOS)
/// Draws one part of a stop at the run's time. The clock is in here, round one
/// part and never round a row or the path, and stands still without a run.
struct PathRunEffect: ViewModifier {
    let stop: PathStopRun?
    let part: PathStopRun.Part

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: stop == nil)) { context in
            let look = stop?.look(of: part, at: context.date) ?? .init()
            content
                // Not 0, which has no inverse for the touch to go through.
                .scaleEffect(max(look.scale, 0.001))
                .opacity(look.opacity)
                .offset(y: look.y)
        }
    }
}

extension View {
    func pathRun(_ stop: PathStopRun?, _ part: PathStopRun.Part) -> some View {
        modifier(PathRunEffect(stop: stop, part: part))
    }
}
#endif
