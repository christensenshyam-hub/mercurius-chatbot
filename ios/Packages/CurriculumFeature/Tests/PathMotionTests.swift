import Foundation
import Testing
@testable import CurriculumFeature

/// The white path's motion, which is a pure function of the seconds since it
/// began, and the numbers its rows are laid out by.
@Suite("The white path's motion")
struct PathMotionTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 0)
    private static let opening = PathRun(start: start, kind: .opening)
    /// Every hundredth of a second from before a run to after it.
    private static let times = (-10...300).map { Double($0) / 100 }

    private static func stop(_ run: PathRun, _ index: Int, _ part: PathStopRun.Part, _ t: Double) -> PathStopRun.Look {
        PathStopRun(run: run, index: index).look(of: part, at: start.addingTimeInterval(t))
    }

    @Test("Nothing shows before its turn, and everything is exactly in place when the opening is over", arguments: 0..<6)
    func startsAndEnds(index: Int) {
        #expect(Self.stop(Self.opening, index, .disc, 0.42 + 0.17 * Double(index)).scale == 0)
        #expect(Self.stop(Self.opening, index, .label, 0.5 + 0.17 * Double(index)).opacity < 1e-9)
        for part in [PathStopRun.Part.disc, .label, .pill, .merc] {
            #expect(Self.stop(Self.opening, index, part, PathRun.openingLength) == .init(), "\(part)")
        }
        #expect(Self.stop(Self.opening, index, .pill, 1.9).opacity == 0)
        #expect(Self.stop(Self.opening, index, .merc, 1.65).opacity == 0)
        for segment in 0..<5 {
            #expect(PathMotion.line(0.25, segment: segment, of: 6) == 0 && PathMotion.line(1.5, segment: segment, of: 6) == 1)
            #expect(PathMotion.done(0.7, segment: segment, doneCount: 5) == 0 && PathMotion.done(1.7, segment: segment, doneCount: 5) == 1)
        }
    }

    @Test("The line only grows, and the violet never gets ahead of the grey or past the last finished stop",
          arguments: 2...6)
    func line(count: Int) {
        for doneCount in 0..<count {
            let line = PathLineRun(run: Self.opening, count: count, doneCount: doneCount)
            var last = (grey: 0.0, violet: 0.0)
            for t in Self.times {
                let date = Self.start.addingTimeInterval(t)
                let grey = (0..<count - 1).reduce(0) { $0 + line.grey($1, at: date) }
                let violet = (0..<doneCount).reduce(0) { $0 + line.violet($1, at: date) }
                #expect(grey >= last.grey && violet >= last.violet, "back at \(t)")
                #expect(violet <= grey + 1e-9 && violet <= Double(doneCount), "\(violet) on \(grey) at \(t)")
                last = (grey, violet)
            }
            #expect(last.grey == Double(count - 1) && last.violet == Double(doneCount))
        }
    }

    @Test("A line is drawn in order: no segment starts before the one above it is whole")
    func inOrder() {
        for t in Self.times {
            for segment in 1..<5 where PathMotion.line(t, segment: segment, of: 6) > 0 {
                #expect(PathMotion.line(t, segment: segment - 1, of: 6) == 1)
            }
        }
    }

    @Test("An opening a lesson covers in its first half plays again; an advance was seen")
    func seen() {
        #expect(!Self.opening.wasSeen(at: Self.start) && !Self.opening.wasSeen(at: Self.start.addingTimeInterval(0.5)))
        #expect(Self.opening.wasSeen(at: Self.start.addingTimeInterval(1.1)))
        #expect(PathRun(start: Self.start, kind: .advance(from: 0)).wasSeen(at: Self.start))
    }

    @Test("Until the line reaches it, the new next stop is the disc it was")
    func before() {
        let run = PathRun(start: Self.start, kind: .advance(from: 1))
        #expect((0..<5).map { PathStopRun(run: run, index: $0).before } == [nil, nil, .locked, nil, nil])
        #expect(PathStopRun(run: PathRun(start: Self.start, kind: .advance(from: -1)), index: 0).before == .available)
        #expect(PathStopRun(run: Self.opening, index: 2).before == nil)
    }

    @Test("Merc comes straight down from over his place, without going under it")
    func merc() {
        for t in Self.times {
            let look = Self.stop(Self.opening, 2, .merc, t)
            #expect(look.y <= 0 && look.y >= -230, "\(look.y) at \(t)")
        }
        #expect(PathMotion.merc(1.7).y < -150)
        #expect(PathMotion.merc(PathMotion.mercLands).y == 0)
    }

    @Test("Back from a lesson only the new stretch moves, and it is over in 0.9 seconds")
    func advance() {
        let run = PathRun(start: Self.start, kind: .advance(from: 1))
        let line = PathLineRun(run: run, count: 5, doneCount: 2)
        for t in Self.times {
            let date = Self.start.addingTimeInterval(t)
            #expect(line.violet(0, at: date) == 1 && line.grey(3, at: date) == 1)
            for index in [0, 1, 3] { #expect(Self.stop(run, index, .disc, t) == .init()) }
            // He and the words are there already.
            #expect(Self.stop(run, 2, .merc, t) == .init() && Self.stop(run, 2, .label, t) == .init())
        }
        #expect(line.violet(1, at: Self.start) == 0)
        #expect(line.violet(1, at: Self.start.addingTimeInterval(0.5)) == 1)
        #expect(Self.stop(run, 2, .disc, 0.45).scale == 0)
        #expect(Self.stop(run, 2, .disc, run.length) == .init() && Self.stop(run, 2, .pill, run.length) == .init())
        #expect(run.length == 0.9 && Self.opening.length == 2.1)
        // A unit's first stop: no segment leads to it.
        let first = PathRun(start: Self.start, kind: .advance(from: -1))
        #expect(Self.stop(first, 0, .disc, 0.1).scale == 0)
        #expect(PathLineRun(run: first, count: 5, doneCount: 0).grey(0, at: Self.start) == 1)
    }

    @Test("The opening plays once; after it only a new next stop plays anything; never when the path is still")
    func whichRun() {
        func kind(opened: Bool, at: String?? = nil, now: String? = "L_3", index: Int? = 2, still: Bool = false) -> PathRun.Kind? {
            PathRun.kind(hasOpened: opened, openedAt: at, frontier: now, frontierIndex: index, isStill: still)
        }
        #expect(kind(opened: false) == .opening)
        // The other course and back, or Home and back.
        #expect(kind(opened: true) == nil)
        #expect(kind(opened: true, at: "L_3") == nil)
        #expect(kind(opened: true, at: "L_2") == .advance(from: 1))
        #expect(kind(opened: true, at: "T_1", now: "L_5", index: 0) == .advance(from: -1))
        for opened in [false, true] {
            #expect(kind(opened: opened, at: "L_2", still: true) == nil, "Reduce Motion, VoiceOver, the list")
            #expect(kind(opened: opened, at: "T_8", now: nil, index: nil) == nil, "the whole path is done")
        }
    }

    // MARK: Layout

    @Test("The words beside a disc leave 20 points at the page's side", arguments: [CGFloat(360), 375, 390, 430, 820])
    func labels(page: CGFloat) {
        let width = WhitePathMetrics.labelWidth(page: page)
        let start = -45 + WhitePathMetrics.discDiameter / 2 + WhitePathMetrics.labelGap
        #expect(start + width <= min(page, WhitePathMetrics.columnWidth) / 2 - 20)
        #expect(width >= 157 && width <= 220)
        // And Merc has room on the other side, clear of the disc's ring.
        let merc = WhitePathMetrics.mercOffset
        #expect(merc - 45 - 45 <= 45 && page / 2 - merc >= 45)
    }

    @Test("The stops sway from side to side")
    func sway() {
        #expect((0..<6).map { WhitePathMetrics.offset(for: $0) } == [-45, 45, -45, 45, -45, 45])
    }

    @Test("The path opens with its unit's title in view wherever the unit fits down to the next stop")
    func openingScroll() {
        let rows: [(id: String, isBanner: Bool)] = [
            ("H_u1", true), ("L_1", false), ("L_2", false), ("L_3", false), ("L_4", false), ("T_u1", false),
            ("H_u2", true), ("L_5", false), ("L_6", false), ("T_u2", false),
        ]
        func target(_ id: String?, visible: CGFloat) -> PathOpeningScroll {
            .onWhite(frontierID: id, rows: rows, visible: visible, pageHeader: 100, unitHeader: 70)
        }
        // A standard phone, and the smallest.
        #expect(target("L_1", visible: 620) == .top && target("L_3", visible: 620) == .top)
        #expect(target("L_4", visible: 625) == .unitBanner(id: "H_u1"), "not past the first title")
        #expect(target("T_u1", visible: 620) == .centered(id: "T_u1"))
        #expect(target("L_2", visible: 380) == .unitBanner(id: "H_u1"))
        #expect(target("L_5", visible: 620) == .unitBanner(id: "H_u2"))
        #expect(target("L_6", visible: 620) == .unitBanner(id: "H_u2"))
        // However little shows, a unit's first stop goes under its title.
        #expect(target("L_5", visible: 100) == .unitBanner(id: "H_u2"))
        #expect(target(nil, visible: 620) == .top && target("gone", visible: 620) == .top)
    }
}
